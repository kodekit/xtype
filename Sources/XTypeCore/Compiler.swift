import Foundation

public struct ExportOptions: Sendable {
    public enum Outline: String, Sendable, CaseIterable { case truetype = "TrueType (.ttf)", cff = "PostScript (.otf)" }
    public var outline = Outline.truetype
    public var hinting = true
    public var removeOverlap = true
    public var glyphNames = true
    public var colorSVG = false
    public var curveError = 0.5
    public init() {}
}

public struct CompiledFont: Sendable {
    public var data: Data
    public var fileName: String
    public var warnings: [String]
    public var glyphOrder: [String]
}

/// Builds binary fonts. One code path serves static and variable fonts: a static font is a variable font with one master.
public final class Compiler {
    var font: Font
    let opt: ExportOptions
    let instance: Instance?
    let variable: Bool
    var warnings: [String] = []
    let tags: [String]
    let model: VariationModel
    /// One output glyph with its outlines at every source location.
    final class G {
        var name: String, unicodes: [UInt32]
        var model: VariationModel
        var layers: [(layer: Layer, paths: [Path])]
        var src: Glyph
        var tt = TTGlyph(), ttPts: [[Pt]] = []          // per source
        var comps: [(Int, [Affine])]?
        init(_ n: String, _ u: [UInt32], _ m: VariationModel, _ l: [(Layer, [Path])], _ s: Glyph) { name = n; unicodes = u; model = m; layers = l.map { (layer: $0.0, paths: $0.1) }; src = s }
    }
    var gs: [G] = []
    var order: [String: Int] = [:]
    struct Sub { var base: String, alt: String, ranges: [String: [Double]] }
    var alternates: [Sub] = []
    var color: [(glyph: Int, layers: [(gid: Int, fill: Int?, gradients: [Gradient]?)])] = []
    var names: [(id: Int, text: String)] = []
    var nextName = 256

    public static func variable(_ f: Font, options: ExportOptions = ExportOptions()) throws -> CompiledFont {
        guard !f.axes.isEmpty, f.masters.count > 1 else { throw FontError("A variable font needs at least one axis and two masters.") }
        for a in f.axes { guard a.tag.utf8.count == 4, a.min <= a.def, a.def <= a.max, a.min < a.max else { throw FontError("Axis “\(a.name)” needs a four-letter tag and min ≤ default ≤ max.") } }
        var o = options; o.outline = .truetype; o.removeOverlap = false
        return try Compiler(f, o, nil, true).build()
    }
    public static func instance(_ f: Font, _ i: Instance, options: ExportOptions = ExportOptions()) throws -> CompiledFont {
        try Compiler(try f.instantiate(user: i.location, name: i.name), options, i, false).build()
    }

    init(_ f: Font, _ o: ExportOptions, _ i: Instance?, _ v: Bool) throws {
        font = f; opt = o; instance = i; variable = v; font.buildIndex(); font.updateMetrics()
        font.buildIndex(); tags = f.axes.map(\.tag); model = try font.masterModel()
    }

    /// Names come from the document, so path separators and control characters are removed.
    static func safeFile(_ s: String) -> String { var t = String(s.unicodeScalars.filter { $0.value > 31 && !"/\\:".unicodeScalars.contains($0) }.map(Character.init)); while t.hasPrefix(".") { t.removeFirst() }; return t.isEmpty ? "Font" : String(t.prefix(200)) }
    /// Runs only the feature compiler; returns its warnings or throws the first error.
    static func checkFeatures(_ f: Font) throws -> [String] {
        let c = try Compiler(f, ExportOptions(), nil, f.axes.count > 0 && f.masters.count > 1); try c.collect()
        let fea = FeatureCompiler(font: c.font, order: c.gs.map(\.name), production: c.gs, store: VarStoreBuilder(axes: c.tags), model: c.model, variable: c.variable); fea.nameSink = { _ in 256 }
        do { try fea.compile(FeatureGenerator.fullSource(c.font)) } catch let e as FeaError { throw FontError("Feature code, line \(e.line): \(e.message)") }; return fea.warnings
    }
    /// Default master index within `model` order → source index.
    func def(_ g: G) -> Int { g.model.order[0] }

    func build() throws -> CompiledFont {
        try collect()
        let m = font.defaultMaster!
        var t: [String: [UInt8]] = [:]
        let family = familyName, style = styleName
        names = baseNames(family, style)
        if opt.outline == .truetype { try prepareTT() }
        let advances = gs.map { max(0, $0.layers[def($0)].layer.width.rounded()) }
        // Layout first: it may add names
        let axisStore = VarStoreBuilder(axes: tags)
        let fea = FeatureCompiler(font: font, order: gs.map(\.name), production: gs, store: axisStore, model: model, variable: variable)
        fea.nameSink = { [unowned self] s in addName(s) }
        let source = FeatureGenerator.fullSource(font)
        do { try fea.compile(source) } catch let e as FeaError { throw FontError("Feature code, line \(e.line): \(e.message)") }
        warnings += fea.warnings
        if variable, !alternates.isEmpty { addRvrn(fea) }
        if let b = fea.buildGSUB() { t["GSUB"] = b }
        if let b = fea.buildGPOS() { t["GPOS"] = b }
        if let b = fea.buildGDEF() { t["GDEF"] = b }
        for (k, b) in fea.extraTables { t[k] = b }

        var boxes: [Rect] = []
        if opt.outline == .truetype {
            let hint = opt.hinting ? TTAutoHinter(self) : nil
            if let hint { t["fpgm"] = hint.fpgm; t["prep"] = hint.prep; t["cvt "] = hint.cvt; if variable, let c = hint.cvar() { t["cvar"] = c } }
            else { t["prep"] = [0xB8, 0x01, 0xFF, 0x85, 0xB0, 0x04, 0x8D] }   // dropout control on
            t["gasp"] = gasp(hinted: hint != nil)
            let r = try glyf(hint); t["glyf"] = r.glyf; t["loca"] = r.loca; boxes = r.boxes; t["maxp"] = r.maxp
            if variable { t["gvar"] = gvar() }
        } else {
            let c = CFFWriter(self, family: family, style: style, psName: psName(family, style)); t["CFF "] = c.build(); boxes = c.boxes
            var w = Writer(); w.u32(0x5000); w.u16(gs.count); t["maxp"] = w.b
        }
        // hmtx / hhea
        var hm = Writer(); for (i, a) in advances.enumerated() { hm.i16(a); hm.i16(boxes[i].isNull ? 0 : boxes[i].x0) }
        t["hmtx"] = hm.b
        let full = boxes.filter { !$0.isNull }.reduce(Rect.null) { $0.union($1) }
        func num(_ k: String, _ d: Double) -> Double { Double(font.params[k] ?? "") ?? d }
        let vm = (ta: num("typoAscender", m.ascender), td: num("typoDescender", m.descender), tg: num("typoLineGap", 0))
        let hha = num("hheaAscender", vm.ta), hhd = num("hheaDescender", vm.td), hhg = num("hheaLineGap", vm.tg)
        let ink = zip(boxes, advances).filter { !$0.0.isNull }
        var hh = Writer(); hh.u32(0x10000); hh.i16(hha); hh.i16(hhd); hh.i16(hhg); hh.i16(advances.max() ?? 0)
        hh.i16(ink.map { $0.0.x0 }.min() ?? 0); hh.i16(ink.map { $0.1 - $0.0.x1 }.min() ?? 0); hh.i16(ink.map { $0.0.x1 }.max() ?? 0)
        let ital = m.italicAngle
        hh.i16(ital == 0 ? 1 : 1000); hh.i16(ital == 0 ? 0 : tan(-ital * .pi / 180) * 1000); hh.i16(0); for _ in 0..<5 { hh.u16(0) }; hh.u16(gs.count)
        t["hhea"] = hh.b
        if font.params["vertical"] == "1" { verticalTables(&t, boxes) }
        // head
        var hd = Writer(); hd.u32(0x10000); hd.fixed(Double(font.versionMajor) + Double(font.versionMinor) / 1000); hd.u32(0); hd.u32(0x5F0F3CF5)
        hd.u16(0b11 | (opt.outline == .truetype && opt.hinting ? 0b1000 : 0)); hd.i16(font.upm)
        let stamp = 2082844800 + Int(font.params["created"] ?? "") .orZero(Int(Date().timeIntervalSince1970)); hd.u32(stamp >> 32); hd.u32(stamp); hd.u32(stamp >> 32); hd.u32(stamp)
        hd.i16((full.isNull ? 0 : full.x0).rounded(.down)); hd.i16((full.isNull ? 0 : full.y0).rounded(.down)); hd.i16((full.isNull ? 0 : full.x1).rounded(.up)); hd.i16((full.isNull ? 0 : full.y1).rounded(.up))
        let bold = instance?.bold ?? false, italic = instance?.italic ?? (ital != 0)
        hd.u16((bold ? 1 : 0) | (italic ? 2 : 0)); hd.u16(6); hd.u16(2); hd.u16(1); hd.u16(0); t["head"] = hd.b
        t["cmap"] = cmap(); t["OS/2"] = os2(m, vm, full, advances, boxes, bold, italic, fea.maxContext, num)
        // post
        var po = Writer(); po.u32(opt.glyphNames && opt.outline == .truetype ? 0x20000 : 0x30000); po.fixed(ital)
        po.i16(num("underlinePosition", -font.upm / 10)); po.i16(num("underlineThickness", font.upm / 20)); po.u32(Set(ink.map(\.1)).count == 1 && ink.count > 1 ? 1 : 0); for _ in 0..<4 { po.u32(0) }
        if opt.glyphNames && opt.outline == .truetype {
            let pn = productionNames(); var extra: [String] = []; po.u16(gs.count)
            for n in pn { if let i = macGlyphs.firstIndex(of: n) { po.u16(i) } else { po.u16(258 + extra.count); extra.append(n) } }
            for n in extra { po.u8(n.utf8.count); po.bytes(Array(n.utf8)) }
        }
        t["post"] = po.b
        if variable { variationTables(&t, m, axisStore) }
        colorTables(&t, advances, vm.ta)
        t["name"] = nameTable()
        let data = SFNT.pack(t, cff: opt.outline == .cff)
        let file = instance?.params["fileName"] ?? (variable ? "\(family.replacingOccurrences(of: " ", with: ""))[\(tags.joined(separator: ","))]" : psName(family, style))
        return CompiledFont(data: Data(data), fileName: Self.safeFile(file) + (opt.outline == .cff ? ".otf" : ".ttf"), warnings: warnings, glyphOrder: gs.map(\.name))
    }

    // MARK: Glyph collection
    private func collect() throws {
        var list = font.glyphs.filter { $0.export }
        if !list.contains(where: { $0.name == ".notdef" }) {
            var g = Glyph(".notdef"); g.layers = font.masters.map { var l = Layer(id: $0.id, master: $0.id, width: font.upm / 2); l.paths = notdefPaths(width: font.upm / 2, height: $0.capHeight); return l }; list.insert(g, at: 0)
        } else if let i = list.firstIndex(where: { $0.name == ".notdef" }), i > 0 { list.insert(list.remove(at: i), at: 0) }
        guard list.count <= 65535 else { throw FontError("OpenType fonts can hold at most 65,535 glyphs.") }
        var problems: [String] = [], seen: [UInt32: String] = [:]
        for g in list { for u in g.unicodes { if let o = seen[u] { throw FontError(String(format: "U+%04X is assigned to both “%@” and “%@”.", u, o as NSString, g.name as NSString)) }; seen[u] = g.name } }
        // Locations any component needs must also exist in the composite.
        for g in list {
            var src = font.sources(g)
            guard !src.isEmpty else { warnings.append("“\(g.name)” has no layers and was skipped."); continue }
            if variable {
                if src.count < font.masters.count { // sparse glyph: allowed when the default exists
                    guard src.contains(where: { $0.loc.isEmpty }) else { problems.append("“\(g.name)” is missing its default master layer"); continue }
                }
                for l in nestedLocations(g, 0) where !src.contains(where: { $0.loc == l }) { if var x = font.interpolate(g, at: l) { x.components = font.interpolate(g, at: l)!.components; src.append((loc: l, layer: x)) } }
                let bad = font.incompatibilities(g); if !bad.isEmpty { problems.append("“\(g.name)”: " + bad.joined(separator: ", ")); continue }
            }
            let m = src.count == font.masters.count ? model : try VariationModel(src.map(\.loc), axisOrder: tags)
            let m2 = src.map(\.loc) == font.masters.map({ font.normalize(design: font.designLocation($0)) }) ? model : try VariationModel(src.map(\.loc), axisOrder: tags); _ = m
            let out = G(g.name, g.unicodes, m2, src.map { s in (font.aligned(s.layer, at: s.loc), font.flatten(s.layer, at: s.loc)) }, g)
            if variable, out.layers.contains(where: { l in l.paths.map(\.nodes.count) != out.layers[0].paths.map(\.nodes.count) }) { problems.append("“\(g.name)”: components or live effects differ between masters"); continue }
            gs.append(out)
            if variable { try collectAlternates(g) }
        }
        if !problems.isEmpty { throw FontError("These glyphs cannot interpolate:\n" + problems.prefix(25).joined(separator: "\n") + (problems.count > 25 ? "\n…and \(problems.count - 25) more" : "")) }
        splitColors()
        order = Dictionary(gs.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
        if gs.count > 1, !gs.contains(where: { $0.unicodes.contains(0x20) }) { warnings.append("The font has no space glyph.") }
    }
    private func nestedLocations(_ g: Glyph, _ depth: Int) -> [Location] {
        guard depth < 8 else { return [] }; var out: [Location] = []
        for n in Set(g.layers.flatMap { $0.components.map(\.base) }) { guard let b = font.glyph(n) else { continue }
            out += font.sources(b).map(\.loc) + nestedLocations(b, depth + 1) }
        let masters = Set(font.masters.map { font.normalize(design: font.designLocation($0)) })
        return Array(Set(out.filter { !masters.contains($0) }))
    }
    private func collectAlternates(_ g: Glyph) throws {
        var groups: [[String: [Double]]: [Layer]] = [:], keys: [[String: [Double]]] = []
        for l in g.layers { if case .alternate(let r) = l.kind, !r.isEmpty { if groups[r] == nil { keys.append(r) }; groups[r, default: []].append(l) } }
        for (i, r) in keys.enumerated() {
            var h = g; h.name = "\(g.name).rvrn\(i + 1)"; h.unicodes = []
            h.layers = font.masters.compactMap { m in (groups[r]!.first { $0.master == m.id } ?? g.layer(m.id)).map { var l = $0; l.kind = .master; l.master = m.id; return l } }
            let src = font.sources(h)
            guard font.incompatibilities(h).isEmpty else { warnings.append("Alternate layers of “\(g.name)” need to exist in every master; they were skipped."); continue }
            gs.append(G(h.name, [], model, src.map { s in (font.aligned(s.layer, at: s.loc), font.flatten(s.layer, at: s.loc)) }, h))
            alternates.append(Sub(base: g.name, alt: h.name, ranges: r))
        }
    }
    /// Splits coloured glyphs into one helper glyph per colour run.
    private func splitColors() {
        guard !font.palettes.isEmpty else { return }
        for i in gs.indices {
            let g = gs[i], p0 = g.layers[def(g)].paths
            guard p0.contains(where: { $0.fill != nil || $0.gradient != nil }) else { continue }
            var runs: [[Int]] = []
            for (k, p) in p0.enumerated() { if let l = runs.last?.last, p0[l].fill == p.fill, (p0[l].gradient == nil) == (p.gradient == nil), p0[l].gradient?.stops == p.gradient?.stops { runs[runs.count - 1].append(k) } else { runs.append([k]) } }
            var entry: [(gid: Int, fill: Int?, gradients: [Gradient]?)] = []
            for (n, r) in runs.enumerated() {
                let h = G("\(g.name).color\(n)", [], g.model, g.layers.map { l in var x = l.layer; x.components = []; x.paths = r.map { l.paths[$0] }; x.anchors = []; return (x, x.paths) }, Glyph("\(g.name).color\(n)"))
                entry.append((gs.count, p0[r[0]].fill, p0[r[0]].gradient.map { _ in g.layers.compactMap { $0.paths[r[0]].gradient } })); gs.append(h)
            }
            color.append((i, entry))
        }
    }

    // MARK: TrueType outlines
    private func prepareTT() throws {
        for g in gs {
            let d = def(g)
            // Keep composites when every part is a plain, exported, unscaled component
            let L = g.layers[d].layer
            if L.paths.isEmpty, !L.components.isEmpty, L.components.allSatisfy({ c in order[c.base] != nil && c.smart.isEmpty && c.fill == nil && c.m.isTranslation }),
               !L.components.contains(where: { c in gs[order[c.base]!].layers[0].paths.isEmpty && !(font.glyph(c.base)?.layers.first?.isEmpty ?? true) }),
               g.layers.allSatisfy({ l in l.layer.components.count == L.components.count && l.layer.components.allSatisfy { $0.m.isTranslation } }),
               variable || !opt.removeOverlap || !overlapping(L) {
                g.comps = L.components.indices.map { i in (order[L.components[i].base]!, g.layers.map { $0.layer.components[i].m }) }
                g.ttPts = g.layers.map { l in l.layer.components.map { Pt($0.m.e.rounded(), $0.m.f.rounded()) } }
                continue
            }
            var paths = g.layers.map { $0.paths.filter(\.closed) }
            if !variable && opt.removeOverlap { paths[0] = Boolean.removeOverlap(paths[0]) }
            if !variable { paths = paths.map { PathOps.round($0, grid: font.grid == 0 ? 0 : 1) } }
            g.ttPts = paths.map { _ in [] }
            for pi in paths[d].indices {
                // TrueType fills to the right: reverse a correctly drawn (counter-clockwise) outer contour
                let pcs = paths.map { ps -> [Path.Piece] in var q = ps[pi]; q.reverse(); return q.pieces }
                guard let c0 = pcs[d].first, pcs.allSatisfy({ $0.count == pcs[d].count }) else { continue }
                _ = c0; let first = g.tt.points.count
                for k in pcs[d].indices {
                    func put(_ pts: [Pt], _ on: Bool) { for (s, p) in pts.enumerated() { g.ttPts[s].append(p.rounded()) }; g.tt.points.append(.init(x: 0, y: 0, on: on)) }
                    put(pcs.map { $0[k].seg.start }, true)
                    switch pcs[d][k].seg.n {
                    case 2: break
                    case 3: put(pcs.map { $0[k].seg.p1 }, false)
                    default:
                        let q = PathOps.toQuadratics(pcs.map { $0[k].seg }, tolerance: opt.curveError * font.upm / 1000)!
                        for j in q[0].indices { put(q.map { $0[j] }, false) }
                    }
                }
                g.tt.ends.append(g.tt.points.count - 1)
                if g.tt.points.count - first < 3 { g.tt.ends.removeLast(); g.tt.points.removeLast(g.tt.points.count - first); for s in g.ttPts.indices { g.ttPts[s].removeLast(g.ttPts[s].count - first) } }
            }
            for (i, p) in g.ttPts[d].enumerated() { g.tt.points[i].x = Int(p.x); g.tt.points[i].y = Int(p.y) }
            g.tt.overlap = variable
        }
        // A composite of a composite is legal, but hinting and some rasterisers prefer one level.
        for g in gs { guard let c = g.comps, c.contains(where: { gs[$0.0].comps != nil }) else { continue }
            var flat: [(Int, [Affine])] = []
            func walk(_ x: [(Int, [Affine])], _ off: [Pt]) -> Bool { for (i, m) in x { let o = zip(off, m).map { $0 + Pt($1.e, $1.f) }; if let inner = gs[i].comps { guard inner[0].1.count == off.count, walk(inner, o) else { return false } } else { flat.append((i, o.map { .translate($0.x, $0.y) })) } }; return true }
            if walk(c, g.layers.map { _ in .zero }) { g.comps = flat; g.ttPts = g.layers.indices.map { s in flat.map { Pt($0.1[s].e.rounded(), $0.1[s].f.rounded()) } } }
        }
    }
    private func overlapping(_ l: Layer) -> Bool {
        let b = l.components.map { c in gs[order[c.base]!].layers[0].paths.map { var p = $0; p.transform(c.m); return p.bounds }.reduce(Rect.null) { $0.union($1) } }
        for i in b.indices { for j in b.indices where j > i && b[i].intersects(b[j]) { return true } }; return false
    }
    private func glyf(_ hint: TTAutoHinter?) throws -> (glyf: [UInt8], loca: [UInt8], boxes: [Rect], maxp: [UInt8]) {
        var out = Writer(), loca = [0], boxes = Array(repeating: Rect.null, count: gs.count), mp = (pts: 0, con: 0, cpts: 0, ccon: 0, ins: 0, el: 0, depth: 0)
        for (i, g) in gs.enumerated() where g.comps == nil { for p in g.tt.points { boxes[i].add(Pt(Double(p.x), Double(p.y))) } }
        for (i, g) in gs.enumerated() { if let c = g.comps { for (k, x) in c.enumerated() { let b = boxes[x.0], o = g.ttPts[def(g)][k]; if !b.isNull { boxes[i] = boxes[i].union(Rect(b.x0 + o.x, b.y0 + o.y, b.x1 + o.x, b.y1 + o.y)) } } } }
        for (i, g) in gs.enumerated() {
            let b = boxes[i]
            if let c = g.comps, !b.isNull {
                out.u16(0xFFFF); for v in [b.x0, b.y0, b.x1, b.y1] { out.i16(v) }
                var np = 0, nc = 0
                for (k, x) in c.enumerated() {
                    let p = g.ttPts[def(g)][k], small = (-128...127).contains(p.x) && (-128...127).contains(p.y)
                    out.u16(0x0002 | 0x0004 | (small ? 0 : 1) | (k + 1 < c.count ? 0x20 : 0) | (variable && k == 0 ? 0x400 : 0)); out.u16(x.0)
                    if small { out.u8(Int(p.x)); out.u8(Int(p.y)) } else { out.i16(p.x); out.i16(p.y) }
                    np += gs[x.0].tt.points.count; nc += gs[x.0].tt.ends.count
                }
                mp.cpts = max(mp.cpts, np); mp.ccon = max(mp.ccon, nc); mp.el = max(mp.el, c.count); mp.depth = 1
            } else if !g.tt.points.isEmpty {
                let ins = hint?.program(g) ?? []
                out.u16(g.tt.ends.count); for v in [b.x0, b.y0, b.x1, b.y1] { out.i16(v) }
                for e in g.tt.ends { out.u16(e) }; out.u16(ins.count); out.bytes(ins)
                var fl: [UInt8] = [], xs = Writer(), ys = Writer(), px = 0, py = 0
                for (k, p) in g.tt.points.enumerated() {
                    var f: UInt8 = p.on ? 1 : 0; if k == 0, g.tt.overlap { f |= 0x40 }
                    let dx = p.x - px, dy = p.y - py; px = p.x; py = p.y
                    if dx == 0 { f |= 16 } else if abs(dx) < 256 { f |= 2 | (dx > 0 ? 16 : 0); xs.u8(abs(dx)) } else { xs.u16(dx) }
                    if dy == 0 { f |= 32 } else if abs(dy) < 256 { f |= 4 | (dy > 0 ? 32 : 0); ys.u8(abs(dy)) } else { ys.u16(dy) }
                    fl.append(f)
                }
                var k = 0; while k < fl.count { var n = 1; while k + n < fl.count, n < 256, fl[k + n] == fl[k] { n += 1 }; if n > 1 { out.u8(Int(fl[k]) | 8); out.u8(n - 1) } else { out.u8(Int(fl[k])) }; k += n }
                out.bytes(xs.b); out.bytes(ys.b)
                mp.pts = max(mp.pts, g.tt.points.count); mp.con = max(mp.con, g.tt.ends.count); mp.ins = max(mp.ins, ins.count)
            }
            out.pad(4); loca.append(out.count)
        }
        if out.count == 0 { out.u32(0) }
        var l = Writer(); for o in loca { l.u32(o) }
        var m = Writer(); m.u32(0x10000); m.u16(gs.count); for v in [mp.pts, mp.con, mp.cpts, mp.ccon, 2, 0, hint?.storage ?? 0, hint?.functions ?? 0, 0, hint?.stack ?? 16, max(mp.ins, hint?.prep.count ?? 0), mp.el, mp.depth] { m.u16(v) }
        return (out.b, l.b, boxes, m.b)
    }
    private func gasp(hinted: Bool) -> [UInt8] {
        var w = Writer(); w.u16(1)
        if hinted { w.u16(2); w.u16(8); w.u16(0x000A); w.u16(0xFFFF); w.u16(0x000F) } else { w.u16(1); w.u16(0xFFFF); w.u16(0x000F) }
        return w.b
    }

    // MARK: Variation tables
    private func gvar() -> [UInt8] {
        var all: [[TupleVar.T]] = [], freq: [[Int]: Int] = [:]
        for g in gs {
            let n = g.ttPts.first?.count ?? 0, d = def(g); var ts: [TupleVar.T] = []
            let adv = g.layers.map { $0.layer.width.rounded() }
            // Columns: every point's x and y, then the advance
            var dx: [[Double]] = [], dy: [[Double]] = []
            for p in 0..<n { dx.append(g.model.deltas(g.ttPts.map { $0[p].x }, rounded: true)); dy.append(g.model.deltas(g.ttPts.map { $0[p].y }, rounded: true)) }
            let da = g.model.deltas(adv, rounded: true)
            for s in 1..<max(1, g.model.supports.count) {
                var v = (0..<n).map { Pt(dx[$0][s], dy[$0][s]) }; v += [.zero, Pt(da[s], 0), .zero, .zero]
                if v.allSatisfy({ $0 == .zero }) { continue }
                let ends = g.comps == nil ? g.tt.ends : []
                let keep: [Int]? = g.comps == nil ? TupleVar.optimize(g.ttPts[d], ends, v) : { let k = v.indices.filter { v[$0] != .zero }; return k.count < v.count ? k : nil }()
                let q = keep?.map { v[$0] } ?? v
                ts.append(.init(region: g.model.supports[s], points: keep, deltas: [q.map { Int($0.x) }, q.map { Int($0.y) }]))
                freq[tags.map { Int(((g.model.supports[s][$0]?.peak ?? 0) * 16384).rounded()) }, default: 0] += 1
            }
            all.append(ts)
        }
        let sharedList = freq.filter { $0.value > 1 }.sorted { ($0.value, $1.key.description) > ($1.value, $0.key.description) }.prefix(4095).map(\.key)
        let shared = Dictionary(uniqueKeysWithValues: sharedList.enumerated().map { ($1, $0) })
        var body = Writer(), offs = [0]
        for t in all { body.bytes(TupleVar.pack(t, axes: tags, shared: shared)); body.pad(2); offs.append(body.count) }
        var w = Writer(); w.u32(0x10000); w.u16(tags.count); w.u16(sharedList.count); let so = w.count; w.u32(0); w.u16(gs.count); w.u16(1); let da = w.count; w.u32(0)
        for o in offs { w.u32(o) }; w.set32(so, w.count); for t in sharedList { for v in t { w.u16(v) } }; w.set32(da, w.count); w.bytes(body.b)
        return w.b
    }
    private func variationTables(_ t: inout [String: [UInt8]], _ m: Master, _ layout: VarStoreBuilder) {
        // fvar
        let insts = font.instances.filter(\.export)
        let axisNames = font.axes.map { addName($0.name) }
        var w = Writer(); w.u32(0x10000); w.u16(16); w.u16(2); w.u16(tags.count); w.u16(20); w.u16(insts.count); w.u16(4 + 4 * tags.count + 2)
        for (a, n) in zip(font.axes, axisNames) { w.tag(a.tag); w.fixed(a.min); w.fixed(a.def); w.fixed(a.max); w.u16(a.hidden ? 1 : 0); w.u16(n) }
        for i in insts { w.u16(addName(i.name)); w.u16(0); for a in font.axes { w.fixed(max(a.min, min(a.max, i.location[a.tag] ?? a.def))) }; w.u16(addName(familyName.filter { $0 != " " } + "-" + i.name.filter { $0 != " " })) }
        t["fvar"] = w.b
        // avar
        if font.axes.contains(where: { !$0.map.isEmpty }) {
            var v = Writer(); v.u32(0x10000); v.u16(0); v.u16(tags.count)
            for a in font.axes {
                func nu(_ x: Double) -> Double { x < a.def ? -(a.def - x) / max(1e-9, a.def - a.min) : x > a.def ? (x - a.def) / max(1e-9, a.max - a.def) : 0 }
                var p: [Int: Double] = [-16384: -1, 0: 0, 16384: 1]
                for k in a.map where k.user >= a.min && k.user <= a.max { p[Int((nu(k.user) * 16384).rounded())] = font.normalize(design: [a.tag: k.design])[a.tag] ?? 0 }
                p[-16384] = -1; p[0] = 0; p[16384] = 1
                v.u16(p.count); for k in p.keys.sorted() { v.u16(k); v.f2dot14(p[k]!) }
            }
            t["avar"] = v.b
        }
        // HVAR
        let hs = VarStoreBuilder(axes: tags); var map: [(Int, Int)?] = []
        for g in gs { map.append(hs.add(g.model, g.model.deltas(g.layers.map { $0.layer.width.rounded() }, rounded: true))) }
        var h = Writer(); h.u32(0x10000); h.u32(20); let mo = h.count; h.u32(0); h.u32(0); h.u32(0)
        if hs.isEmpty { _ = hs.add(model, model.deltas(font.masters.indices.map { Double($0) })) }   // the table must hold at least one set
        let zero = hs.data.count; hs.data.append(([], [[]], [:])); h.bytes(hs.build()); h.set32(mo, h.count)
        h.u8(0); h.u8(0x3F); h.u16(gs.count); for e in map { h.u16(e?.0 ?? zero); h.u16(e?.1 ?? 0) }
        t["HVAR"] = h.b
        // MVAR
        let ms = VarStoreBuilder(axes: tags); var recs: [(String, Int, Int)] = []
        func rec(_ tag: String, _ f: (Master) -> Double) { if let r = ms.add(model, model.deltas(font.masters.map { f($0).rounded() }, rounded: true)) { recs.append((tag, r.outer, r.inner)) } }
        rec("cpht", \.capHeight); rec("xhgt", \.xHeight)
        if !recs.isEmpty { var v = Writer(); v.u32(0x10000); v.u16(0); v.u16(8); v.u16(recs.count); v.u16(12 + 8 * recs.count); for r in recs.sorted(by: { $0.0 < $1.0 }) { v.tag(r.0); v.u16(r.1); v.u16(r.2) }; v.bytes(ms.build()); t["MVAR"] = v.b }
        // STAT
        var vals: [(Int, Double, Int, Bool, Double?)] = []
        for (ai, a) in font.axes.enumerated() {
            var seen = Set<Double>()
            for i in insts where font.axes.allSatisfy({ $0.tag == a.tag || abs((i.location[$0.tag] ?? $0.def) - $0.def) < 1e-6 }) {
                let v = i.location[a.tag] ?? a.def; guard seen.insert(v).inserted else { continue }
                let isDef = v == a.def, n = isDef && (a.tag != "wght" || i.name.isEmpty) ? (a.tag == "wght" ? "Regular" : "Normal") : i.name
                vals.append((ai, v, addName(n.isEmpty ? "Regular" : n), isDef && ["Regular", "Normal", "Roman", "Book"].contains(n), a.tag == "wght" && v == 400 && a.max >= 700 ? 700 : nil))
            }
            if seen.isEmpty { vals.append((ai, a.def, addName(a.tag == "wght" ? "Regular" : "Normal"), true, nil)) }
        }
        if font.axes.allSatisfy({ $0.tag != "ital" }) && m.italicAngle == 0 { /* upright: no italic axis value needed */ }
        var s = Writer(); s.u16(1); s.u16(2); s.u16(8); s.u16(tags.count); s.u32(20); s.u16(vals.count); let vo = 20 + 8 * tags.count; s.u32(vals.isEmpty ? 0 : vo); s.u16(2)
        for (i, a) in font.axes.enumerated() { s.tag(a.tag); s.u16(axisNames[i]); s.u16(i) }
        var o = 2 * vals.count; for v in vals { s.u16(o); o += v.4 == nil ? 12 : 16 }
        for v in vals { s.u16(v.4 == nil ? 1 : 3); s.u16(v.0); s.u16(v.3 ? 2 : 0); s.u16(v.2); s.fixed(v.1); if let l = v.4 { s.fixed(l) } }
        t["STAT"] = s.b
    }
    private func addRvrn(_ f: FeatureCompiler) {
        // Every cell of overlapping ranges gets its own record, most specific first.
        struct Box: Hashable { var r: [String: [Double]] }
        func norm(_ r: [String: [Double]]) -> [String: [Double]] {
            var o: [String: [Double]] = [:]
            for (k, v) in r { guard let a = font.axes.first(where: { $0.tag == k }) else { continue }
                let lo = font.normalize(design: [k: v[0]])[k] ?? 0, hi = font.normalize(design: [k: v[1]])[k] ?? 0
                o[k] = [v[0] <= Swift.min(a.toDesign(a.min), a.toDesign(a.max)) ? -1 : lo, v[1] >= Swift.max(a.toDesign(a.min), a.toDesign(a.max)) ? 1 : hi] }
            return o
        }
        var boxes: [[String: [Double]]] = [], frontier = alternates.map { norm($0.ranges) }
        boxes = Array(Set(frontier.map { Box(r: $0) })).map(\.r)
        for _ in 0..<4 { // intersections
            var new: [[String: [Double]]] = []
            for a in frontier { for b in boxes { var c = a, ok = true; for (k, v) in b { let x = c[k] ?? [-1, 1], n = [Swift.max(x[0], v[0]), Swift.min(x[1], v[1])]; if n[0] >= n[1] { ok = false; break }; c[k] = n }; if ok, !boxes.contains(c), !new.contains(c) { new.append(c) } } }
            if new.isEmpty || boxes.count > 200 { break }; boxes += new; frontier = new
        }
        func vol(_ b: [String: [Double]]) -> Double { b.values.reduce(1) { $0 * ($1[1] - $1[0]) / 2 } }
        for b in boxes.sorted(by: { (vol($0), $0.description) < (vol($1), $1.description) }) {
            var subs: [Int: Int] = [:]
            for a in alternates { let n = norm(a.ranges); if n.allSatisfy({ k, v in let x = b[k] ?? [-1, 1]; return x[0] >= v[0] && x[1] <= v[1] }) { subs[order[a.base]!] = order[a.alt]! } }
            f.variationRecords.append((tags.enumerated().compactMap { i, t in b[t].map { (i, $0[0], $0[1]) } }, subs))
        }
    }

    // MARK: Names, cmap, OS/2
    func addName(_ s: String) -> Int {
        if let n = names.first(where: { $0.id >= 256 && $0.text == s }) { return n.id }
        if s == styleName, let n = names.first(where: { $0.id == 17 }) ?? names.first(where: { $0.id == 2 && $0.text == s }) { return n.id }
        names.append((nextName, s)); nextName += 1; return nextName - 1
    }
    var familyName: String { instance?.params["family"] ?? font.family }
    var styleName: String { instance?.name ?? font.instances.first { i in font.axes.allSatisfy { abs((i.location[$0.tag] ?? $0.def) - $0.def) < 1e-6 } }?.name ?? "Regular" }
    func psName(_ f: String, _ s: String) -> String {
        if let p = instance?.params["postscriptName"] { return p }
        func clean(_ x: String) -> String { String(x.unicodeScalars.filter { $0.value > 32 && $0.value < 127 && !"[](){}<>/%".unicodeScalars.contains($0) }) }
        return String((clean(f) + "-" + clean(s)).prefix(63))
    }
    private func baseNames(_ f: String, _ s: String) -> [(Int, String)] {
        // RIBBI compatibility: only four styles fit in name IDs 1/2.
        let b = instance?.bold ?? false, i = instance?.italic ?? false
        let ribbi = b && i ? "Bold Italic" : b ? "Bold" : i ? "Italic" : "Regular"
        let base = s == ribbi ? f : (f + " " + s.replacingOccurrences(of: " Italic", with: "")).trimmingCharacters(in: .whitespaces)
        var n: [(Int, String)] = []
        func add(_ id: Int, _ v: String?) { if let v, !v.isEmpty { n.append((id, v)) } }
        add(0, font.info["copyright"]); add(1, variable ? f : base); add(2, variable ? "Regular" : ribbi)
        add(3, "\(font.versionString);\(font.info["vendorID"] ?? "NONE");\(psName(f, s))"); add(4, s == "Regular" && variable ? "\(f) Regular" : "\(f) \(s)"); add(5, "Version \(font.versionString)"); add(6, psName(f, s))
        for (id, k) in [(7, "trademark"), (8, "manufacturer"), (9, "designer"), (10, "description"), (11, "manufacturerURL"), (12, "designerURL"), (13, "license"), (14, "licenseURL")] { add(id, font.info[k]) }
        if !variable && base != f { add(16, f); add(17, s) }
        add(19, font.info["sampleText"]); if variable { add(25, String(psName(f, "").dropLast())) }
        return n
    }
    private func nameTable() -> [UInt8] {
        let recs = names.sorted { $0.id < $1.id }; var w = Writer(), s = Writer(); w.u16(0); w.u16(recs.count); w.u16(6 + 12 * recs.count)
        for r in recs { var b: [UInt8] = []; for u in r.text.utf16 { b += [UInt8(u >> 8), UInt8(u & 255)] }; for v in [3, 1, 0x409, r.id, b.count, s.count] { w.u16(v) }; s.bytes(b) }
        w.bytes(s.b); return w.b
    }
    func productionNames() -> [String] {
        var used = Set<String>()
        return gs.map { g in
            var h = g.src; h.name = g.name; h.unicodes = g.unicodes; if g.name != g.src.name { h.productionName = nil }
            var n = GlyphDB.production(h); let b = n; var k = 1; while !used.insert(n).inserted { n = "\(b).\(k)"; k += 1 }; return n
        }
    }
    private func cmap() -> [UInt8] {
        let m = gs.enumerated().flatMap { i, g in g.unicodes.map { (Int($0), i) } }.sorted { $0.0 < $1.0 }
        func runs(_ m: [(Int, Int)]) -> [(Int, Int, Int)] { var r: [(Int, Int, Int)] = []; for (u, g) in m { if let l = r.last, l.1 == u - 1, l.2 + u - l.0 == g { r[r.count - 1].1 = u } else { r.append((u, u, g)) } }; return r }
        let bmp = runs(m.filter { $0.0 < 0xFFFF }) + [(0xFFFF, 0xFFFF, 0)], n = bmp.count, e = Int(log2(Double(n))), sr = 2 << e
        var f4 = Writer(); f4.u16(4); f4.u16(16 + 8 * n); f4.u16(0); f4.u16(n * 2); f4.u16(sr); f4.u16(e); f4.u16(n * 2 - sr)
        for r in bmp { f4.u16(r.1) }; f4.u16(0); for r in bmp { f4.u16(r.0) }; for r in bmp { f4.u16(r.0 == 0xFFFF ? 1 : (r.2 - r.0) & 0xFFFF) }; for _ in bmp { f4.u16(0) }
        let big = m.contains { $0.0 > 0xFFFF }
        var w = Writer(); w.u16(0); w.u16(big ? 4 : 2); let o = 4 + 8 * (big ? 4 : 2)
        w.u16(0); w.u16(3); w.u32(o); if big { w.u16(0); w.u16(4); w.u32(o + f4.count) }; w.u16(3); w.u16(1); w.u32(o); if big { w.u16(3); w.u16(10); w.u32(o + f4.count) }
        w.bytes(f4.b)
        if big { let r = runs(m); w.u16(12); w.u16(0); w.u32(16 + 12 * r.count); w.u32(0); w.u32(r.count); for x in r { w.u32(x.0); w.u32(x.1); w.u32(x.2) } }
        return w.b
    }
    static let uniBits: [(Int, ClosedRange<Int>)] = [(0, 0x20...0x7E), (1, 0xA0...0xFF), (2, 0x100...0x17F), (3, 0x180...0x24F), (4, 0x250...0x2AF), (5, 0x2B0...0x2FF), (6, 0x300...0x36F), (7, 0x370...0x3FF), (9, 0x400...0x52F), (10, 0x530...0x58F), (11, 0x590...0x5FF), (13, 0x600...0x6FF), (15, 0x900...0x97F), (16, 0x980...0x9FF), (17, 0xA00...0xA7F), (18, 0xA80...0xAFF), (20, 0xB80...0xBFF), (21, 0xC00...0xC7F), (22, 0xC80...0xCFF), (23, 0xD00...0xD7F), (24, 0xE00...0xE7F), (25, 0xE80...0xEFF), (26, 0x10A0...0x10FF), (28, 0x1100...0x11FF), (29, 0x1E00...0x1EFF), (30, 0x1F00...0x1FFF), (31, 0x2000...0x206F), (32, 0x2070...0x209F), (33, 0x20A0...0x20CF), (35, 0x2100...0x214F), (36, 0x2150...0x218F), (37, 0x2190...0x21FF), (38, 0x2200...0x22FF), (39, 0x2300...0x23FF), (43, 0x2500...0x257F), (44, 0x2580...0x259F), (45, 0x25A0...0x25FF), (46, 0x2600...0x26FF), (47, 0x2700...0x27BF), (48, 0x3000...0x303F), (49, 0x3040...0x309F), (50, 0x30A0...0x30FF), (56, 0xAC00...0xD7AF), (57, 0x10000...0x10FFFF), (59, 0x4E00...0x9FFF), (60, 0xE000...0xF8FF), (62, 0xFB00...0xFB4F), (63, 0xFB50...0xFDFF), (67, 0xFE70...0xFEFE), (75, 0x1200...0x137F)]
    private func os2(_ m: Master, _ vm: (ta: Double, td: Double, tg: Double), _ full: Rect, _ adv: [Double], _ boxes: [Rect], _ bold: Bool, _ italic: Bool, _ ctx: Int, _ num: (String, Double) -> Double) -> [UInt8] {
        var bits = [0, 0, 0, 0], us = Set(gs.flatMap { $0.unicodes.map(Int.init) })
        for (b, r) in Compiler.uniBits where us.contains(where: { r.contains($0) }) { bits[b / 32] |= 1 << (b % 32) }
        func has(_ s: [Int]) -> Bool { s.allSatisfy(us.contains) }
        var cp = 0; if has([0x41, 0xE9]) { cp |= 1 }; if has([0x10D, 0x159]) { cp |= 2 }; if has([0x431, 0x44F]) { cp |= 4 }; if has([0x3B1, 0x3C9]) { cp |= 8 }; if has([0x130, 0x131, 0x11E]) { cp |= 16 }
        if has([0x5D0]) { cp |= 32 }; if has([0x628]) { cp |= 64 }; if has([0x117, 0x173]) { cp |= 128 }; if has([0x1EA1, 0x1B0, 0x20AB]) { cp |= 256 }; if has([0xE01]) { cp |= 1 << 16 }; if cp == 0 { cp = 1 }
        let nz = adv.filter { $0 > 0 }, u = font.upm
        let wc = instance?.weightClass ?? font.instances.first { $0.name == styleName }?.weightClass ?? 400
        var w = Writer(); w.u16(4); w.i16(nz.isEmpty ? 0 : nz.reduce(0, +) / Double(nz.count)); w.u16(max(1, min(1000, wc))); w.u16(instance?.widthClass ?? 5); w.u16(Int(num("fsType", 0)))
        for v in [0.65, 0.6, 0, 0.075, 0.65, 0.6, 0, 0.35] { w.i16(v * u) }; w.i16(num("strikeoutSize", u / 20)); w.i16(num("strikeoutPosition", m.xHeight * 0.6)); w.u16(0)
        w.bytes([2, 0, UInt8(max(2, min(11, wc / 100 + 1))), 0, 0, 0, 0, 0, 0, 0]); for b in bits { w.u32(b) }; w.tag(String((font.info["vendorID"] ?? "NONE").prefix(4)))
        w.u16((italic ? 1 : 0) | (bold ? 32 : 0) | (!bold && !italic ? 64 : 0) | (font.params["useTypoMetrics"] == "0" ? 0 : 128))
        us = us.filter { $0 > 0 }; w.u16(min(us.min() ?? 0, 0xFFFF)); w.u16(min(us.max() ?? 0, 0xFFFF))
        w.i16(vm.ta); w.i16(vm.td); w.i16(vm.tg); w.i16(num("winAscent", max(0, full.isNull ? 0 : full.y1).rounded(.up))); w.i16(num("winDescent", max(0, full.isNull ? 0 : -full.y0).rounded(.up)))
        w.u32(cp); w.u32(0); w.i16(m.xHeight); w.i16(m.capHeight); w.u16(0); w.u16(32); w.u16(ctx)
        return w.b
    }
    private func verticalTables(_ t: inout [String: [UInt8]], _ boxes: [Rect]) {
        let m = font.defaultMaster!; var mt = Writer(), maxA = 0.0, tsb = Double.infinity, bsb = Double.infinity, ext = -Double.infinity
        for (i, g) in gs.enumerated() { let l = g.layers[def(g)].layer, h = l.vertWidth ?? font.upm, top = l.vertOrigin ?? m.ascender, s = boxes[i].isNull ? 0 : top - boxes[i].y1; mt.i16(h); mt.i16(s); maxA = max(maxA, h); if !boxes[i].isNull { tsb = min(tsb, s); bsb = min(bsb, h - s - boxes[i].height); ext = max(ext, s + boxes[i].height) } }
        var w = Writer(); w.u32(0x11000); w.i16(font.upm / 2); w.i16(-font.upm / 2); w.i16(0); w.i16(maxA); w.i16(tsb.isFinite ? tsb : 0); w.i16(bsb.isFinite ? bsb : 0); w.i16(ext.isFinite ? ext : 0); w.i16(0); w.i16(1); w.i16(0); for _ in 0..<5 { w.u16(0) }; w.u16(gs.count)
        t["vhea"] = w.b; t["vmtx"] = mt.b
    }

    // MARK: Colour
    private func colorTables(_ t: inout [String: [UInt8]], _ adv: [Double], _ asc: Double) {
        guard !color.isEmpty, let n = font.palettes.map(\.count).max(), n > 0 else { return }
        let col = color.sorted { $0.glyph < $1.glyph }
        for (g, ls) in col { for l in ls { if let f = l.fill, f >= n { warnings.append("“\(gs[g].name)” uses palette colour \(f), which does not exist.") } } }
        func ci(_ f: Int?) -> Int { f.map { $0 < n ? $0 : 0xFFFF } ?? 0xFFFF }
        var p = Writer(); p.u16(0); p.u16(n); p.u16(font.palettes.count); p.u16(n * font.palettes.count); p.u32(12 + 2 * font.palettes.count); for i in font.palettes.indices { p.u16(i * n) }
        for q in font.palettes { for i in 0..<n { let c = i < q.count ? q[i] : RGBA(0, 0, 0); p.bytes([c.b, c.g, c.r, c.a]) } }
        t["CPAL"] = p.b
        let v1 = col.contains { $0.layers.contains { $0.gradients != nil } }
        let flat = col.filter { !$0.layers.contains { $0.gradients != nil } }, grad = col.filter { $0.layers.contains { $0.gradients != nil } }
        var w = Writer(); w.u16(v1 ? 1 : 0); w.u16(flat.count); let h = v1 ? 34 : 14; w.u32(flat.isEmpty ? 0 : h); w.u32(flat.isEmpty ? 0 : h + 6 * flat.count); w.u16(flat.reduce(0) { $0 + $1.layers.count })
        let at = w.count; if v1 { for _ in 0..<5 { w.u32(0) } }
        var k = 0; for c in flat { w.u16(c.glyph); w.u16(k); w.u16(c.layers.count); k += c.layers.count }
        for c in flat { for l in c.layers { w.u16(l.gid); w.u16(ci(l.fill)) } }
        if v1 {
            var list = Writer(), layers: [[UInt8]] = []
            w.set32(at, w.count); list.u32(grad.count); var paints = Writer()
            for c in grad {
                list.u16(c.glyph); list.u32(4 + 6 * grad.count + paints.count); paints.u8(1); paints.u8(c.layers.count); paints.u32(layers.count)
                for l in c.layers {
                    var g = Writer(); g.u8(10); g.u24(6); g.u16(l.gid)
                    if let gr = l.gradients?.first {
                        g.u8(gr.kind == .linear ? 4 : 6); g.u24(gr.kind == .linear ? 16 : 16)
                        if gr.kind == .linear { let d = Pt(gr.x1 - gr.x0, gr.y1 - gr.y0).left; for v in [gr.x0, gr.y0, gr.x1, gr.y1, gr.x0 + d.x, gr.y0 + d.y] { g.i16(v) } }
                        else { let r = Pt(gr.x0, gr.y0).dist(Pt(gr.x1, gr.y1)); for v in [gr.x0, gr.y0, 0, gr.x0, gr.y0, r] { g.i16(v) } }
                        g.u8(0); g.u16(gr.stops.count); for s in gr.stops.sorted(by: { $0.offset < $1.offset }) { g.f2dot14(s.offset); g.u16(ci(s.color)); g.f2dot14(1) }
                    } else { g.u8(2); g.u16(ci(l.fill)); g.f2dot14(1) }
                    layers.append(g.b)
                }
            }
            w.bytes(list.b); w.bytes(paints.b); w.set32(at + 4, w.count)
            w.u32(layers.count); var o = 4 + 4 * layers.count; for l in layers { w.u32(o); o += l.count }; for l in layers { w.bytes(l) }
        }
        t["COLR"] = w.b
        if opt.colorSVG, let pal = font.palettes.first {
            var docs: [(Int, [UInt8])] = []
            for c in col { let g = gs[c.glyph]; docs.append((c.glyph, Array(SVGExport.document(g.layers[def(g)].paths, palette: pal, id: "glyph\(c.glyph)").utf8))) }
            var s = Writer(); s.u16(0); s.u32(10); s.u32(0); s.u16(docs.count); var o = 2 + 12 * docs.count
            for d in docs { s.u16(d.0); s.u16(d.0); s.u32(o); s.u32(d.1.count); o += d.1.count }; for d in docs { s.bytes(d.1) }
            t["SVG "] = s.b
        }
    }
}
extension Optional where Wrapped == Int { func orZero(_ d: Int) -> Int { self ?? d } }

public enum SVGExport {
    /// SVG path data; `flip` maps font coordinates (y up) to SVG (y down).
    public static func pathData(_ paths: [Path], flip: Bool = true) -> String {
        func p(_ v: Pt) -> String { "\(fmt((v.x * 100).rounded() / 100)) \(fmt(((flip ? -v.y : v.y) * 100).rounded() / 100))" }
        var out = ""
        for path in paths {
            let segs = path.segs; guard let f = segs.first else { continue }
            out += "M" + p(f.start)
            for s in segs {
                switch s.n {
                case 2: out += "L" + p(s.end)
                case 3: out += "Q" + p(s.p1) + " " + p(s.p2)
                default: out += "C" + p(s.p1) + " " + p(s.p2) + " " + p(s.p3)
                }
            }
            if path.closed { out += "Z" }
        }
        return out
    }
    static func document(_ paths: [Path], palette: [RGBA], id: String) -> String {
        var defs = "", body = ""; var i = 0
        while i < paths.count {
            var j = i; while j < paths.count, paths[j].fill == paths[i].fill, paths[j].gradient?.stops == paths[i].gradient?.stops { j += 1 }
            func css(_ k: Int) -> String { k < palette.count ? String(palette[k].hex.prefix(7)) : "#000" }
            var fill = paths[i].fill.map(css) ?? "currentColor"
            if let g = paths[i].gradient {
                let gid = "\(id)g\(i)", stops = g.stops.map { "<stop offset=\"\($0.offset)\" stop-color=\"\(css($0.color))\"/>" }.joined(); fill = "url(#\(gid))"
                defs += g.kind == .linear ? "<linearGradient id=\"\(gid)\" gradientUnits=\"userSpaceOnUse\" x1=\"\(fmt(g.x0))\" y1=\"\(fmt(-g.y0))\" x2=\"\(fmt(g.x1))\" y2=\"\(fmt(-g.y1))\">\(stops)</linearGradient>"
                    : "<radialGradient id=\"\(gid)\" gradientUnits=\"userSpaceOnUse\" cx=\"\(fmt(g.x0))\" cy=\"\(fmt(-g.y0))\" r=\"\(fmt(Pt(g.x0, g.y0).dist(Pt(g.x1, g.y1))))\">\(stops)</radialGradient>"
            }
            body += "<path fill=\"\(fill)\" d=\"\(pathData(Array(paths[i..<j])))\"/>"; i = j
        }
        return "<svg xmlns=\"http://www.w3.org/2000/svg\"><defs>\(defs)</defs><g id=\"\(id)\">\(body)</g></svg>"
    }
}
