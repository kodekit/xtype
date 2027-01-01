import Foundation

/// Opens compiled fonts (TTF, OTF, variable TTF, TTC, WOFF, WOFF2) as editable sources.
/// Brought in: outlines, components, metrics, names, cmap, pair kerning, marks, variable masters, palettes. Feature code is not decompiled.
public enum OpenTypeImport {
    public static func read(_ data: Data) throws -> Font {
        let (_, t) = try SFNT.tables(data)
        func R(_ k: String) throws -> Reader { guard let b = t[k] else { throw FontError("The font has no “\(k)” table.") }; return Reader(bytes: b) }
        var f = Font(); f.prefix = ""
        var head = try R("head"); head.seek(18); f.upm = Double(try head.u16())
        guard (16...16384).contains(f.upm) else { throw FontError("Damaged font: impossible units per em.") }
        head.seek(4); let rev = try head.fixed(); f.versionMajor = max(0, Int(rev)); f.versionMinor = Int(((rev - Double(Int(rev))) * 1000).rounded())
        head.seek(50); let longLoca = try head.u16() == 1
        var maxp = try R("maxp"); maxp.seek(4); let n = try maxp.u16()
        guard n > 0 else { throw FontError("The font contains no glyphs.") }
        var hhea = try R("hhea"); hhea.seek(4); let asc = try hhea.i16(), desc = try hhea.i16(); hhea.seek(34); let nh = try hhea.u16()
        var hmtx = try R("hmtx"), adv: [Double] = []
        for i in 0..<n { adv.append(i < nh ? Double(try { let a = try hmtx.u16(); _ = try hmtx.i16(); return a }()) : adv.last ?? 0) }

        // names
        let names = (try? readNames(R("name"))) ?? [:]
        f.family = names[16] ?? names[1] ?? "Imported"
        for (id, k) in [(0, "copyright"), (7, "trademark"), (8, "manufacturer"), (9, "designer"), (10, "description"), (11, "manufacturerURL"), (12, "designerURL"), (13, "license"), (14, "licenseURL"), (19, "sampleText")] { if let v = names[id] { f.info[k] = v } }

        let cmap = (try? readCmap(R("cmap"))) ?? [:]
        var uni: [[UInt32]] = Array(repeating: [], count: n)
        for (u, g) in cmap.sorted(by: { $0.key < $1.key }) where g < n { uni[g].append(u) }

        let cff = try t["CFF "].map { try CFFReader($0) }
        var gnames = cff?.names ?? ((try? readPost(R("post"), n)) ?? [])
        var used = Set<String>()
        gnames = (0..<n).map { i in
            var s = i < gnames.count && !gnames[i].isEmpty && gnames[i] != ".notdef" ? gnames[i] : i == 0 ? ".notdef" : uni[i].first.map(GlyphDB.name(unicode:)) ?? "glyph\(i)"
            if i > 0, let u = uni[i].first, s.hasPrefix("uni") || s.hasPrefix("glyph") || s.hasPrefix("cid") { s = GlyphDB.name(unicode: u) }
            let base = s; var k = 1; while used.contains(s) { s = "\(base).alt\(k)"; k += 1 }
            used.insert(s); return s
        }

        // masters
        var master = Master(id: "m1", name: names[17] ?? names[2] ?? "Regular"); master.ascender = Double(asc); master.descender = Double(desc)
        if var o = try? R("OS/2") {
            let v = try o.u16(); o.seek(4); let wc = try o.u16(), wd = try o.u16(), fs = try o.u16()
            o.seek(58); f.info["vendorID"] = (try? o.tag())?.trimmingCharacters(in: .whitespaces); o.seek(62); let sel = try o.u16()
            o.seek(68); let ta = try o.i16(), td = try o.i16(), lg = try o.i16(), wa = try o.u16(), wde = try o.u16()
            master.ascender = Double(ta); master.descender = Double(td)
            f.params["typoLineGap"] = "\(lg)"; f.params["winAscent"] = "\(wa)"; f.params["winDescent"] = "\(wde)"; f.params["hheaAscender"] = "\(asc)"; f.params["hheaDescender"] = "\(desc)"; f.params["fsType"] = "\(fs)"
            if v >= 2 { o.seek(86); master.xHeight = Double(try o.i16()); master.capHeight = Double(try o.i16()) }
            var inst = Instance(name: master.name, weightClass: wc); inst.widthClass = wd; inst.bold = sel & 32 != 0; inst.italic = sel & 1 != 0; f.instances = [inst]
        } else { f.instances = [Instance(name: master.name)] }
        if var p = try? R("post") { p.seek(4); master.italicAngle = try p.fixed(); f.params["underlinePosition"] = "\(try p.i16())"; f.params["underlineThickness"] = "\(try p.i16())" }

        // outlines
        var glyf: GlyfSource?
        if cff == nil { glyf = try GlyfSource(glyf: R("glyf"), loca: R("loca"), long: longLoca, count: n) }
        var layersAt: [(id: String, kind: (Int) -> Layer.Kind?, loc: [Double])] = [(master.id, { _ in .master }, [])]
        f.masters = [master]
        var gv: GvarSource?
        if t["fvar"] != nil, glyf != nil { (gv, layersAt) = try readVariations(&f, t, names, n) }
        else if t["CFF2"] != nil { throw FontError("Variable CFF2 fonts cannot be opened. Use the TrueType version of the font.") }

        for i in 0..<n {
            var g = Glyph(gnames[i], unicodes: uni[i])
            for (id, kindOf, loc) in layersAt {
                guard let kind = kindOf(i) else { continue }
                var l = Layer(id: kind == .master ? id : Layer.newID(), master: kind == .master ? id : f.masters[0].id, kind: kind, width: adv[i])
                if let cff { let r = try cff.outline(i); l.paths = r.paths; l.hints = r.hints }
                else if let glyf {
                    var raw = try glyf.raw(i)
                    if let gv, !loc.isEmpty { l.width += try gv.apply(&raw, glyph: i, at: loc, advance: adv[i]) }
                    l.width = l.width.rounded()
                    l.paths = raw.paths; l.components = raw.components.filter { $0.0 < n }.map { Component(gnames[$0.0], $0.1, autoAlign: false) }
                }
                g.layers.append(l)
            }
            f.glyphs.append(g)
        }
        f.buildIndex()
        if let b = t["GPOS"] { try? GPOSImport.read(Reader(bytes: b), gdef: t["GDEF"], names: gnames, into: &f) }
        if f.kerning.isEmpty, let b = t["kern"] { try? readKern(Reader(bytes: b), gnames, &f) }
        if let b = t["CPAL"] { try? readCPAL(Reader(bytes: b), &f); if let c = t["COLR"] { try? readCOLR(Reader(bytes: c), gnames, &f) } }
        f.index = nil
        return f
    }

    static func readNames(_ r0: Reader) throws -> [Int: String] {
        var r = r0; _ = try r.u16(); let n = try r.u16(), so = try r.u16(); var out: [Int: String] = [:], rank: [Int: Int] = [:]
        for _ in 0..<n {
            let p = try r.u16(), _ = try r.u16(), l = try r.u16(), id = try r.u16(), len = try r.u16(), off = try r.u16()
            var q = r0; q.seek(so + off); guard let b = try? q.bytes(len) else { continue }
            let score = p == 3 && l == 0x409 ? 3 : p == 0 ? 2 : p == 3 ? 1 : 0
            guard score >= rank[id] ?? 0 else { continue }
            let s = p == 1 ? String(bytes: b, encoding: .macOSRoman) : String(bytes: b, encoding: .utf16BigEndian)
            if let s, !s.isEmpty { out[id] = s; rank[id] = score }
        }
        return out
    }
    static func readCmap(_ r0: Reader) throws -> [UInt32: Int] {
        var r = r0; _ = try r.u16(); let n = try r.u16(); var best = (-1, 0)
        for _ in 0..<n { let p = try r.u16(), e = try r.u16(), o = try r.u32(); let s = p == 3 && e == 10 ? 4 : p == 0 && e != 5 ? 3 : p == 3 && e == 1 ? 2 : p == 3 && e == 0 ? 1 : 0; if s > best.0 { best = (s, o) } }
        var q = try r0.at(best.1), out: [UInt32: Int] = [:]; let fmt = try q.u16()
        switch fmt {
        case 4:
            q.seek(6); let sc = try q.u16() / 2
            func v(_ o: Int) throws -> Int { var k = q; k.seek(o); return try k.u16() }
            for s in 0..<sc {
                let e = try v(14 + 2 * s), b = try v(16 + 2 * sc + 2 * s), d = try v(16 + 4 * sc + 2 * s), ro = 16 + 6 * sc + 2 * s, o = try v(ro)
                guard b <= e, b != 0xFFFF else { continue }
                for c in b...min(e, 0xFFFE) { var g = o == 0 ? c : (try? v(ro + o + 2 * (c - b))) ?? 0; if g != 0 || o == 0 { g = (g + d) & 0xFFFF }; if g != 0 { out[UInt32(c)] = g } }
            }
        case 12:
            q.seek(12); let ng = try q.u32(); guard ng < 1 << 20 else { throw FontError("Damaged cmap.") }
            for _ in 0..<ng { let a = try q.u32(), b = try q.u32(), g = try q.u32(); guard a <= b, b <= 0x10FFFF else { continue }; for c in a...b { out[UInt32(c)] = g + c - a } }
        case 0: q.seek(6); for c in 0..<256 { let g = try q.u8(); if g != 0 { out[UInt32(c)] = g } }
        case 6: q.seek(6); let a = try q.u16(), c = try q.u16(); for i in 0..<c { let g = try q.u16(); if g != 0 { out[UInt32(a + i)] = g } }
        default: break
        }
        return out
    }
    static func readPost(_ r0: Reader, _ n: Int) throws -> [String] {
        var r = r0; let v = try r.u32(); guard v == 0x20000 else { return v == 0x10000 ? macGlyphs : [] }
        r.seek(32); let c = try r.u16(); var idx: [Int] = []; for _ in 0..<c { idx.append(try r.u16()) }
        var s: [String] = []; while r.pos < r.b.count { let l = try r.u8(); guard let b = try? r.bytes(l) else { break }; s.append(String(decoding: b, as: UTF8.self)) }
        return idx.map { $0 < 258 ? macGlyphs[$0] : $0 - 258 < s.count ? s[$0 - 258] : "" }
    }
    static func readKern(_ r0: Reader, _ names: [String], _ f: inout Font) throws {
        var r = r0; let v = try r.u16(); guard v == 0 else { return }
        let nt = try r.u16(); var k: Kerning = [:]
        for _ in 0..<nt {
            _ = try r.u16(); let len = try r.u16(), cov = try r.u16(), st = r.pos; guard cov >> 8 == 0, cov & 1 == 1 else { r.pos = st + len - 6; continue }
            let n = try r.u16(); r.pos += 6
            for _ in 0..<n { let a = try r.u16(), b = try r.u16(), x = try r.i16(); if a < names.count, b < names.count { k[names[a], default: [:]][names[b]] = Double(x) } }
        }
        f.kerning[f.masters[0].id] = k
    }
    static func readCPAL(_ r0: Reader, _ f: inout Font) throws {
        var r = r0; _ = try r.u16(); let ne = try r.u16(), np = try r.u16(); _ = try r.u16(); let off = try r.u32()
        for _ in 0..<np { let s = try r.u16(); var q = r0; q.seek(off + 4 * s); var p: [RGBA] = []; for _ in 0..<ne { let b = try q.bytes(4); p.append(RGBA(b[2], b[1], b[0], b[3])) }; f.palettes.append(p) }
    }
    static func readCOLR(_ r0: Reader, _ names: [String], _ f: inout Font) throws {
        var r = r0; _ = try r.u16(); let nb = try r.u16(), bo = try r.u32(), lo = try r.u32()
        for i in 0..<nb {
            r.seek(bo + 6 * i); let g = try r.u16(), first = try r.u16(), c = try r.u16()
            guard g < names.count, let gi = f.glyphIndex(names[g]) else { continue }
            var comps: [Component] = []
            r.seek(lo + 4 * first); for _ in 0..<c { let lg = try r.u16(), pi = try r.u16(); if lg < names.count { var k = Component(names[lg], autoAlign: false); k.fill = pi == 0xFFFF ? nil : pi; comps.append(k) } }
            for li in f.glyphs[gi].layers.indices { f.glyphs[gi].layers[li].paths = []; f.glyphs[gi].layers[li].components = comps }
        }
    }

    /// fvar/avar/gvar → axes, masters and intermediate layers.
    private static func readVariations(_ f: inout Font, _ t: [String: [UInt8]], _ names: [Int: String], _ n: Int) throws -> (GvarSource, [(id: String, kind: (Int) -> Layer.Kind?, loc: [Double])]) {
        var r = Reader(bytes: t["fvar"]!); r.seek(4); let ao = try r.u16(); _ = try r.u16(); let na = try r.u16(), az = try r.u16(), ni = try r.u16(), iz = try r.u16()
        var avar: [[(Double, Double)]] = []
        if let b = t["avar"] { var q = Reader(bytes: b); q.seek(6); let c = try q.u16(); for _ in 0..<c { var m: [(Double, Double)] = []; for _ in 0..<(try q.u16()) { m.append((try q.f2dot14(), try q.f2dot14())) }; avar.append(m) } }
        for i in 0..<na {
            r.seek(ao + i * az); let tag = try r.tag(), lo = try r.fixed(), d = try r.fixed(), hi = try r.fixed(), fl = try r.u16(), nm = try r.u16()
            var a = Axis(tag: tag, name: names[nm] ?? tag, min: lo, def: d, max: hi); a.hidden = fl & 1 != 0
            // Design space = user space after avar, expressed on the user scale so ends and default stay put.
            if i < avar.count {
                func back(_ v: Double) -> Double { v < 0 ? d + v * (d - lo) : d + v * (hi - d) }
                let m = avar[i].map { Axis.Mapping(user: back($0.0), design: back($0.1)) }
                if m.contains(where: { abs($0.user - $0.design) > 0.01 }) { a.map = Dictionary(m.map { ($0.user, $0) }, uniquingKeysWith: { x, _ in x }).values.sorted { $0.user < $1.user } }
            }
            f.axes.append(a)
        }
        f.instances = []
        for i in 0..<ni {
            r.seek(ao + na * az + i * iz); let nm = try r.u16(); _ = try r.u16(); var inst = Instance(name: names[nm] ?? "Instance \(i + 1)")
            for a in f.axes { inst.location[a.tag] = (try r.fixed() * 1000).rounded() / 1000 }
            if let w = inst.location["wght"] { inst.weightClass = Int(w) }; f.instances.append(inst)
        }
        let gv = try GvarSource(t["gvar"] ?? [], axes: na, glyphs: n)
        var count: [[Double]: Int] = [:], per: [Set<[Double]>] = []
        for i in 0..<n { let p = try gv.peaks(i); per.append(p); for x in p { count[x, default: 0] += 1 } }
        // A location becomes a full master when it sits on an axis end or many glyphs use it; otherwise it stays glyph-specific.
        let limit = max(1, per.filter { !$0.isEmpty }.count / 2)
        let order = count.keys.sorted { a, b in (a.filter { $0 != 0 }.count, a.map { -$0 }.description) < (b.filter { $0 != 0 }.count, b.map { -$0 }.description) }
        let ranges = f.axes.map { (tag: $0.tag, lo: $0.toDesign($0.min), d: $0.toDesign($0.def), hi: $0.toDesign($0.max)) }
        func design(_ p: [Double]) -> [String: Double] {
            var out: [String: Double] = [:]
            for (a, v) in zip(ranges, p) { let span: Double = v < 0 ? a.d - a.lo : a.hi - a.d; out[a.tag] = a.d + v * span }
            return out
        }
        let zero = Array(repeating: 0.0, count: na)
        let base = f.masters[0]; f.masters[0].location = design(zero)
        var out: [(id: String, kind: (Int) -> Layer.Kind?, loc: [Double])] = [(base.id, { _ in .master }, [])]
        for p in order {
            if count[p]! >= limit || p.filter({ $0 != 0 }).allSatisfy({ abs($0) == 1 }) {
                var m = base; m.id = "m\(f.masters.count + 1)"; m.location = design(p)
                m.name = zip(f.axes, p).filter { $0.1 != 0 }.map { a, _ in "\(a.name) \(fmt((a.toUser(m.location[a.tag]!) * 10).rounded() / 10))" }.joined(separator: " ")
                f.masters.append(m); out.append((m.id, { _ in .master }, p))
            } else { let d = design(p); out.append((base.id, { per[$0].contains(p) ? .intermediate(d) : nil }, p)) }
        }
        return (gv, out)
    }
}

/// Raw glyf access; keeps original points so gvar deltas can be applied.
struct GlyfSource {
    struct Raw {
        var g = TTGlyph(); var pts: [Pt] = []
        var comps: [(Int, Affine)] = []
        var paths: [Path] {
            var out: [Path] = [], s = 0
            for e in g.ends { if e >= s { let c = (s...e).map { (pts[$0], g.points[$0].on) }; if var p = Raw.contour(c) { p.reverse(); out.append(p) } }; s = e + 1 }
            return out
        }
        var components: [(Int, Affine)] { comps.enumerated().map { i, c in var m = c.1; m.e = pts[i].x; m.f = pts[i].y; return (c.0, m) } }
        static func contour(_ c: [(Pt, Bool)]) -> Path? {
            guard c.count > 1 else { return nil }
            var c = c
            if let k = c.firstIndex(where: { $0.1 }) { c = Array(c[k...] + c[..<k]) } else { c.insert((c[0].0.lerp(c[c.count - 1].0, 0.5), true), at: 0) }
            var nodes: [Node] = [], off = 0
            for (p, on) in c {
                if !on, off > 0 { nodes.append(Node(nodes.last!.pt.lerp(p, 0.5), .quad, smooth: true)); off = 0 } // implied on-curve made explicit
                nodes.append(Node(p, on ? (off > 0 ? .quad : .line) : .off)); off = on ? 0 : off + 1
            }
            nodes[0].type = off > 0 ? .quad : .line
            var p = Path(nodes); p.markSmooth(); return p
        }
    }
    let glyf: Reader, offs: [Int]
    init(glyf: Reader, loca: Reader, long: Bool, count: Int) throws {
        self.glyf = glyf; var l = loca, o: [Int] = []
        for _ in 0...count { o.append(long ? try l.u32() : try l.u16() * 2) }; offs = o
    }
    func raw(_ i: Int) throws -> Raw {
        var out = Raw(); guard offs[i + 1] > offs[i] else { return out }
        var r = glyf; r.seek(offs[i]); let nc = try r.i16(); r.pos += 8
        if nc >= 0 { out.g = try TTGlyph.parseSimple(&r, contours: nc); out.pts = out.g.points.map { Pt(Double($0.x), Double($0.y)) }; return out }
        var more = true
        while more {
            let fl = try r.u16(), gi = try r.u16(); var m = Affine.identity
            let a = fl & 1 != 0 ? try r.i16() : try r.i8(), b = fl & 1 != 0 ? try r.i16() : try r.i8()
            if fl & 8 != 0 { m.a = try r.f2dot14(); m.d = m.a } else if fl & 0x40 != 0 { m.a = try r.f2dot14(); m.d = try r.f2dot14() }
            else if fl & 0x80 != 0 { m.a = try r.f2dot14(); m.b = try r.f2dot14(); m.c = try r.f2dot14(); m.d = try r.f2dot14() }
            out.comps.append((gi, m)); out.pts.append(fl & 2 != 0 ? Pt(Double(a), Double(b)) : .zero); more = fl & 0x20 != 0
        }
        return out
    }
}

struct GvarSource {
    let r: Reader, axes: Int, shared: [[Double]], offs: [Int], dataAt: Int
    init(_ b: [UInt8], axes: Int, glyphs: Int) throws {
        var r = Reader(bytes: b); self.axes = axes; self.r = r
        guard !b.isEmpty else { shared = []; offs = Array(repeating: 0, count: glyphs + 1); dataAt = 0; return }
        r.seek(6); let ns = try r.u16(), so = try r.u32(), ng = try r.u16(), fl = try r.u16(); dataAt = try r.u32()
        guard ng == glyphs else { throw FontError("Damaged gvar table.") }
        var o: [Int] = []; for _ in 0...ng { o.append(fl & 1 != 0 ? try r.u32() : try r.u16() * 2) }; offs = o
        r.seek(so); var s: [[Double]] = []; for _ in 0..<ns { var t: [Double] = []; for _ in 0..<axes { t.append(try r.f2dot14()) }; s.append(t) }; shared = s
    }
    struct Tuple { var peak: [Double], lo: [Double], hi: [Double], data: Reader, size: Int, privatePts: Bool }
    func tuples(_ i: Int) throws -> ([Tuple], [Int]?, Bool) {
        guard offs[i + 1] > offs[i] else { return ([], nil, false) }
        var q = try r.at(dataAt + offs[i]); let c = try q.u16(), dof = try q.u16()
        var d = q; d.seek(dof); var sharedPts: [Int]?; if c & 0x8000 != 0 { sharedPts = try Self.points(&d) }
        var out: [Tuple] = []
        for _ in 0..<(c & 0xFFF) {
            let size = try q.u16(), ti = try q.u16(); func tup() throws -> [Double] { var t: [Double] = []; for _ in 0..<axes { t.append(try q.f2dot14()) }; return t }
            var peak: [Double]; if ti & 0x8000 != 0 { peak = try tup() } else { guard ti & 0xFFF < shared.count else { throw FontError("Damaged gvar table.") }; peak = shared[ti & 0xFFF] }
            var lo = peak.map { min($0, 0) }, hi = peak.map { max($0, 0) }; if ti & 0x4000 != 0 { lo = try tup(); hi = try tup() }
            peak = peak.map { ($0 * 16384).rounded() / 16384 }
            out.append(Tuple(peak: peak, lo: lo, hi: hi, data: d, size: size, privatePts: ti & 0x2000 != 0)); d.pos += size
        }
        return (out, sharedPts, c & 0x8000 != 0)
    }
    func peaks(_ i: Int) throws -> Set<[Double]> { Set(try tuples(i).0.map(\.peak)) }
    static func points(_ r: inout Reader) throws -> [Int]? {
        var n = try r.u8(); if n == 0 { return nil }; if n & 128 != 0 { n = (n & 127) << 8 | (try r.u8()) }
        var out: [Int] = [], v = 0
        while out.count < n { let c = try r.u8(); for _ in 0...(c & 127) { v += c & 128 != 0 ? try r.u16() : try r.u8(); out.append(v) } }
        return Array(out.prefix(n))
    }
    static func deltas(_ r: inout Reader, _ n: Int) throws -> [Double] {
        var out: [Double] = []
        while out.count < n { let c = try r.u8(), k = c & 63; for _ in 0...k { out.append(c & 128 != 0 ? 0 : Double(c & 64 != 0 ? try r.i16() : try r.i8())) } }
        return Array(out.prefix(n))
    }
    /// Adds all deltas at a normalised location; returns the change in advance width.
    func apply(_ raw: inout GlyfSource.Raw, glyph i: Int, at loc: [Double], advance: Double) throws -> Double {
        let (ts, sharedPts, _) = try tuples(i); let n = raw.pts.count + 4, orig = raw.pts
        var sum = Array(repeating: Pt.zero, count: n)
        for t in ts {
            var s = 1.0
            for a in 0..<axes where t.peak[a] != 0 {
                let v = loc[a], p = t.peak[a]; if v == p { continue }
                if v <= t.lo[a] || v >= t.hi[a] { s = 0; break }
                s *= v < p ? (v - t.lo[a]) / (p - t.lo[a]) : (t.hi[a] - v) / (t.hi[a] - p)
            }
            if s == 0 { continue }
            var d = t.data; let pts = t.privatePts ? try Self.points(&d) : sharedPts
            let c = pts?.count ?? n, xs = try Self.deltas(&d, c), ys = try Self.deltas(&d, c)
            if let pts {
                var got: [Int: Pt] = [:]; for (k, p) in pts.enumerated() where p < n { got[p] = Pt(xs[k], ys[k]) }
                let full = IUP.fill(orig, raw.g.ends, got, total: n); for k in 0..<n { sum[k] += full[k] * s }
            } else { for k in 0..<n { sum[k] += Pt(xs[k], ys[k]) * s } }
        }
        for k in raw.pts.indices { raw.pts[k] = (raw.pts[k] + sum[k]).rounded() }
        return sum[n - 3].x - sum[n - 4].x
    }
}

/// Interpolation of untouched points, shared by the gvar reader and optimiser.
enum IUP {
    static func fill(_ orig: [Pt], _ ends: [Int], _ got: [Int: Pt], total: Int) -> [Pt] {
        var out = Array(repeating: Pt.zero, count: total); for (k, v) in got where k < total { out[k] = v }
        var s = 0
        for e in ends {
            defer { s = e + 1 }
            let t = (s...max(s, e)).filter { got[$0] != nil }; if t.isEmpty || e < s { continue }
            for (k, a) in t.enumerated() {
                let b = t[(k + 1) % t.count]; var i = a == e ? s : a + 1
                while i != b { out[i] = Pt(one(orig[i].x, orig[a].x, orig[b].x, got[a]!.x, got[b]!.x), one(orig[i].y, orig[a].y, orig[b].y, got[a]!.y, got[b]!.y)); i = i == e ? s : i + 1; if t.count == 1 && i == a { break } }
            }
        }
        return out
    }
    static func one(_ v: Double, _ a: Double, _ b: Double, _ da: Double, _ db: Double) -> Double {
        if a == b { return da == db ? da : 0 }
        let (lo, hi, dl, dh) = a < b ? (a, b, da, db) : (b, a, db, da)
        return v <= lo ? dl : v >= hi ? dh : dl + (dh - dl) * (v - lo) / (hi - lo)
    }
}

enum GPOSImport {
    static func coverage(_ r0: Reader) throws -> [Int] {
        var r = r0; let f = try r.u16(), n = try r.u16(); var o: [Int] = []
        for _ in 0..<n { if f == 1 { o.append(try r.u16()) } else { let a = try r.u16(), b = try r.u16(); _ = try r.u16(); if a <= b { o += Array(a...b) } } }
        return o
    }
    static func classes(_ r0: Reader) throws -> [Int: Int] {
        var r = r0; let f = try r.u16(); var o: [Int: Int] = [:]
        if f == 1 { let s = try r.u16(), n = try r.u16(); for i in 0..<n { o[s + i] = try r.u16() } }
        else { let n = try r.u16(); for _ in 0..<n { let a = try r.u16(), b = try r.u16(), c = try r.u16(); if a <= b { for g in a...b { o[g] = c } } } }
        return o
    }
    /// Reads the kern feature's pair lookups and mark anchors at the default location.
    static func read(_ g: Reader, gdef: [UInt8]?, names: [String], into f: inout Font) throws {
        // Variable fonts store differences per region; evaluate them at every master.
        var store: VarStoreReader?
        if let b = gdef, !f.axes.isEmpty { let d = Reader(bytes: b); var q = d; if (try? q.u32()) == 0x10003 { q.seek(14); if let o = try? q.u32(), o > 0 { store = try? VarStoreReader(try d.at(o), axes: f.axes.map(\.tag)) } } }
        let locs = f.masters.map { f.location(ofMaster: $0.id) }, scal = locs.map { l in store?.regions.map { VariationModel.scalar(l, $0) } ?? [] }, nm = f.masters.count
        /// Base value plus the variation the device offset points to.
        func vary(_ v: Int, _ parent: Int, _ off: Int) -> [Double] {
            guard off != 0, let store, var q = try? g.at(parent + off), let o = try? q.u16(), let i = try? q.u16(), (try? q.u16()) == 0x8000 else { return Array(repeating: Double(v), count: nm) }
            return scal.map { (Double(v) + store.delta(o, i, $0)).rounded() }
        }
        var r = g; r.seek(4); _ = try r.u16(); let fo = try r.u16(), lo = try r.u16()
        var fl = try g.at(fo); let nf = try fl.u16(); var kern = Set<Int>(), mark = Set<Int>()
        for _ in 0..<nf { let t = try fl.tag(), o = try fl.u16(); guard ["kern", "mark", "mkmk"].contains(t) else { continue }; var q = try g.at(fo + o); _ = try q.u16(); for _ in 0..<(try q.u16()) { let i = try q.u16(); if t == "kern" { kern.insert(i) } else { mark.insert(i) } } }
        var k: [String: [String: [Double]]] = [:], groupN = 0, done = Set<[Int]>(), anchors: [Int: [String: [Pt]]] = [:], markN = 0
        func anchor(_ at: Int) throws -> [Pt] {
            var q = try g.at(at); let fm = try q.u16(), x = try q.i16(), y = try q.i16(); let dx = fm == 3 ? try q.u16() : 0, dy = fm == 3 ? try q.u16() : 0
            return zip(vary(x, at, dx), vary(y, at, dy)).map { Pt($0, $1) }
        }
        for li in kern.union(mark).sorted() {
            var l = try g.at(lo + 2 + 2 * li); let base = lo + (try l.u16()); var L = try g.at(base); let type = try L.u16(); _ = try L.u16(); let ns = try L.u16()
            var seen = Set<[Int]>()
            for s in 0..<ns {
                L.seek(6 + 2 * s); var at = base + (try L.u16()), ty = type; var q = try g.at(at)
                if ty == 9 { _ = try q.u16(); ty = try q.u16(); at += try q.u32(); q = try g.at(at) }
                if ty == 2, kern.contains(li) {
                    let fm = try q.u16(), cov = try coverage(try g.at(at + (try q.u16()))), v1 = try q.u16(), v2 = try q.u16(); let z1 = v1.nonzeroBitCount, z2 = v2.nonzeroBitCount
                    func val(_ parent: Int) throws -> [Double] {
                        var x = 0, dev = 0; for b in 0..<8 where v1 >> b & 1 == 1 { let v = try q.i16(); if b == 2 { x = v }; if b == 6 { dev = v & 0xFFFF } }
                        q.pos += 2 * z2; return vary(x, parent, dev)
                    }
                    if fm == 1 {
                        let c = try q.u16(); var po: [Int] = []; for _ in 0..<c { po.append(try q.u16()) }
                        for (i, o) in po.enumerated() where i < cov.count { q = try g.at(at + o); for _ in 0..<(try q.u16()) { let b = try q.u16(), v = try val(at + o); if cov[i] < names.count, b < names.count, seen.insert([cov[i], b]).inserted { k[names[cov[i]], default: [:]][names[b]] = v } } }
                    } else {
                        let c1 = try classes(try g.at(at + (try q.u16()))), c2 = try classes(try g.at(at + (try q.u16()))), n1 = try q.u16(), n2 = try q.u16(); _ = z1
                        var A: [Int: [Int]] = [:], B: [Int: [Int]] = [:]; for x in cov { A[c1[x] ?? 0, default: []].append(x) }; for (x, c) in c2 where c > 0 { B[c, default: []].append(x) }
                        // First class subtable keeps groups; later ones only add what is not covered.
                        func name(_ gs: [Int], _ right: Bool) -> [String] {
                            let free = gs.filter { $0 < names.count }
                            if free.count == 1 { return [names[free[0]]] }
                            let idx = free.compactMap { f.glyphIndex(names[$0]) }
                            let cur = Set(idx.map { right ? f.glyphs[$0].kernRight : f.glyphs[$0].kernLeft })
                            if cur.count == 1, let c = cur.first!, f.glyphs.filter({ (right ? $0.kernRight : $0.kernLeft) == c }).count == free.count { return ["@" + c] }
                            guard cur == [nil] else { return free.map { names[$0] } }
                            let lead = names[free.min { a, b in let x = f.glyph(names[a])?.unicodes.min() ?? .max, y = f.glyph(names[b])?.unicodes.min() ?? .max; return (x, a) < (y, b) }!]
                            let n = lead + (groupN > 0 && f.glyphs.contains { (right ? $0.kernRight : $0.kernLeft) == lead } ? ".\(groupN)" : ""); groupN += 1
                            for i in idx { if right { f.glyphs[i].kernRight = n } else { f.glyphs[i].kernLeft = n } }
                            return ["@" + n]
                        }
                        var NB: [Int: [String]] = [:]
                        for a in 0..<n1 { let na = A[a].map { name($0, true) } ?? []
                            for b in 0..<n2 { let v = try val(at); guard v.contains(where: { $0 != 0 }), !na.isEmpty, let gb = B[b] else { continue }; if NB[b] == nil { NB[b] = name(gb, false) }
                                for x in na { for y in NB[b]! where k[x]?[y] == nil { k[x, default: [:]][y] = v } } } }
                    }
                } else if (ty == 4 || ty == 6), mark.contains(li), !done.contains([at]) {
                    done.insert([at]); _ = try q.u16(); let mc = try coverage(try g.at(at + (try q.u16()))), bc = try coverage(try g.at(at + (try q.u16()))), nc = try q.u16(), ma = at + (try q.u16()), ba = at + (try q.u16())
                    var m = try g.at(ma); _ = try m.u16(); let n0 = markN; markN += nc; var cn: [Int: String] = [:]
                    var marks: [(Int, Int, Int)] = []; for x in mc { let c = try m.u16(), o = try m.u16(); if x < names.count { marks.append((x, c, o)) } }
                    var marksAt: [(Int, Int, [Pt])] = [], basesAt: [(Int, Int, [Pt])] = []
                    for (x, c, o) in marks { marksAt.append((x, c, try anchor(ma + o))) }
                    var b = try g.at(ba); _ = try b.u16(); for x in bc { for c in 0..<nc { let o = try b.u16(); if o != 0, x < names.count { basesAt.append((x, c, try anchor(ba + o))) } } }
                    // A class is named after its first standard mark. Lookups share a name only where all positions agree.
                    for c in Set(marks.map(\.1)).sorted() {
                        let mine = marksAt.filter { $0.1 == c }, bases = basesAt.filter { $0.1 == c }
                        func clash(_ n: String) -> Bool { cn.values.contains(n) || mine.contains { (anchors[$0.0]?["_" + n] ?? $0.2) != $0.2 } || bases.contains { (anchors[$0.0]?[n] ?? $0.2) != $0.2 } }
                        var n = mine.lazy.compactMap { anchorName(names[$0.0]) }.first ?? "mark\(n0 + c)"; while clash(n) { n += "Alt" }; cn[c] = n
                        for x in mine { anchors[x.0, default: [:]]["_" + n] = x.2 }; for x in bases { anchors[x.0, default: [:]][n] = x.2 }
                    }
                }
            }
        }
        if !k.isEmpty { for (i, m) in f.masters.enumerated() { f.kerning[m.id] = k.mapValues { $0.mapValues { $0[i] } } } }
        for (x, a) in anchors { if let i = f.glyphIndex(names[x]) { for l in f.glyphs[i].layers.indices { let mi = f.masters.firstIndex { $0.id == f.glyphs[i].layers[l].master } ?? 0; f.glyphs[i].layers[l].anchors = a.sorted { $0.key < $1.key }.map { Anchor($0.key, $0.value[mi].x, $0.value[mi].y) } } } }
    }
    static func anchorName(_ g: String) -> String? {
        if let u = GlyphDB.unicode(name: g), let c = Unicode.Scalar(u)?.properties.canonicalCombiningClass {
            switch c.rawValue { case 230: return "top"; case 220: return "bottom"; case 202: return g.contains("ogonek") || u == 0x328 ? "ogonek" : "bottom"; case 216: return "horn"; default: break }
        }
        return nil
    }
}

/// CFF 1 parser and Type 2 charstring interpreter.
struct CFFReader {
    let r: Reader, gsubrs: [[UInt8]], chars: [[UInt8]]; let names: [String]; var lsubrs: [[[UInt8]]] = []; var fdsel: [Int] = []
    var matrixScale = 1.0
    init(_ b: [UInt8]) throws {
        let src = Reader(bytes: b); r = src; var q = src; q.seek(2); let hs = try q.u8(); q.seek(hs)
        func index() throws -> [[UInt8]] {
            let n = try q.u16(); if n == 0 { return [] }; let z = try q.u8(); guard (1...4).contains(z) else { throw FontError("Damaged CFF table.") }
            var o: [Int] = []; for _ in 0...n { var v = 0; for _ in 0..<z { v = v << 8 | (try q.u8()) }; o.append(v) }
            let s = q.pos - 1; var out: [[UInt8]] = []; for i in 0..<n { q.pos = s + o[i]; out.append(try q.bytes(o[i + 1] - o[i])) }; q.pos = s + o[n]; return out
        }
        _ = try index(); let tops = try index(), strs = try index(); gsubrs = try index()
        guard let t0 = tops.first else { throw FontError("Damaged CFF table.") }
        let top = try CFFReader.dict(t0)
        q.seek(Int(top[17]?.first ?? 0)); chars = try index(); let n = chars.count
        func subrs(_ d: [Int: [Double]]) throws -> [[UInt8]] {
            guard let p = d[18], p.count == 2 else { return [] }; var k = src; k.seek(Int(p[1])); let pd = try CFFReader.dict(try k.bytes(Int(p[0])))
            guard let s = pd[19]?.first else { return [] }; q.seek(Int(p[1] + s)); return try index()
        }
        func str(_ i: Int) -> String { i < 391 ? (i < cffStd.count ? cffStd[i] : "") : i - 391 < strs.count ? String(decoding: strs[i - 391], as: UTF8.self) : "" }
        if top[1230] != nil {
            q.seek(Int(top[1236]?.first ?? 0)); for fd in try index() { lsubrs.append(try subrs(try CFFReader.dict(fd))) }
            q.seek(Int(top[1237]?.first ?? 0)); let f = try q.u8()
            if f == 0 { for _ in 0..<n { fdsel.append(try q.u8()) } } else { let nr = try q.u16(); var a = try q.u16(); for _ in 0..<nr { let fd = try q.u8(), b = try q.u16(); guard b >= a, b <= n else { break }; fdsel += Array(repeating: fd, count: b - a); a = b } }
        } else { lsubrs = [try subrs(top)] }
        var cs = [0]; let co = Int(top[15]?.first ?? 0)
        if co <= 2 { cs = Array(0..<max(n, 1)) } else {
            q.seek(co); let f = try q.u8()
            while cs.count < n { let s = try q.u16(); if f == 0 { cs.append(s) } else { let c = f == 1 ? try q.u8() : try q.u16(); cs += Array(s...(s + c)) } }
        }
        names = top[1230] != nil ? cs.prefix(n).map { $0 == 0 ? ".notdef" : "cid\($0)" } : cs.prefix(n).map(str)
        if let m = top[1207], m.count == 6, m[0] > 0 { matrixScale = m[0] * 1000 }
    }
    static func dict(_ b: [UInt8]) throws -> [Int: [Double]] {
        var r = Reader(bytes: b), out: [Int: [Double]] = [:], st: [Double] = []
        while r.pos < b.count {
            let c = try r.u8()
            switch c {
            case 0...21: var k = c; if c == 12 { k = 1200 + (try r.u8()) }; out[k] = st; st = []
            case 28: st.append(Double(try r.i16())); case 29: st.append(Double(try r.i32()))
            case 30: var s = ""; l: while true { let v = try r.u8(); for h in [v >> 4, v & 15] { switch h { case 0...9: s += "\(h)"; case 10: s += "."; case 11: s += "E"; case 12: s += "E-"; case 14: s += "-"; default: break l } } }; st.append(Double(s) ?? 0)
            case 32...246: st.append(Double(c - 139)); case 247...250: st.append(Double((c - 247) * 256 + (try r.u8()) + 108)); case 251...254: st.append(Double(-(c - 251) * 256 - (try r.u8()) - 108))
            default: break
            }
        }
        return out
    }
    func outline(_ gid: Int) throws -> (paths: [Path], hints: [Hint]) {
        let ls = lsubrs.isEmpty ? [] : lsubrs[fdsel.indices.contains(gid) ? min(fdsel[gid], lsubrs.count - 1) : 0]
        var st: [Double] = [], p = Pt.zero, paths: [[Seg]] = [], start = Pt.zero, stems = 0, first = true, hints: [Hint] = [], trans = Array(repeating: 0.0, count: 32), steps = 0
        func close() { if let l = paths.last, let e = l.last?.end, e.dist(start) > 1e-6 { paths[paths.count - 1].append(Seg(e, start)) } }
        func move(_ d: Pt) { close(); p += d; start = p; paths.append([]) }
        func add(_ s: Seg) { if paths.isEmpty { paths.append([]); start = s.start }; paths[paths.count - 1].append(s) }
        func line(_ dx: Double, _ dy: Double) { let q = p + Pt(dx, dy); add(Seg(p, q)); p = q }
        func curve(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double) { let x = p + Pt(a, b), y = x + Pt(c, d), z = y + Pt(e, f); add(Seg(p, x, y, z)); p = z }
        func stem(_ v: Bool) { if first, st.count % 2 == 1 { st.removeFirst() }; first = false; var x = 0.0; var i = 0; while i + 1 < st.count { x += st[i]; hints.append(Hint(v ? .vstem : .hstem, x, st[i + 1])); x += st[i + 1]; stems += 1; i += 2 }; st = [] }
        func width(_ n: Int) { if first, st.count > n { st.removeFirst() }; first = false }
        func run(_ code: [UInt8], _ depth: Int) throws -> Bool {
            guard depth < 12 else { throw FontError("Damaged glyph program.") }
            var r = Reader(bytes: code)
            while r.pos < code.count {
                steps += 1; guard steps < 2_000_000 else { throw FontError("Damaged glyph program.") }
                let c = try r.u8()
                func pop() -> Double { st.popLast() ?? 0 }
                switch c {
                case 1, 18: stem(false); case 3, 23: stem(true)
                case 19, 20: stem(true); r.pos += (stems + 7) / 8
                case 21: width(2); if st.count >= 2 { move(Pt(st[0], st[1])) }; st = []
                case 22: width(1); if st.count >= 1 { move(Pt(st[0], 0)) }; st = []
                case 4: width(1); if st.count >= 1 { move(Pt(0, st[0])) }; st = []
                case 5: var i = 0; while i + 1 < st.count { line(st[i], st[i + 1]); i += 2 }; st = []
                case 6, 7: var h = c == 6; for v in st { h ? line(v, 0) : line(0, v); h.toggle() }; st = []
                case 8: var i = 0; while i + 5 < st.count { curve(st[i], st[i + 1], st[i + 2], st[i + 3], st[i + 4], st[i + 5]); i += 6 }; st = []
                case 24: var i = 0; while i + 7 < st.count { curve(st[i], st[i + 1], st[i + 2], st[i + 3], st[i + 4], st[i + 5]); i += 6 }; if i + 1 < st.count { line(st[i], st[i + 1]) }; st = []
                case 25: var i = 0; while i + 7 < st.count { line(st[i], st[i + 1]); i += 2 }; if i + 5 < st.count { curve(st[i], st[i + 1], st[i + 2], st[i + 3], st[i + 4], st[i + 5]) }; st = []
                case 26: var i = 0, dx = 0.0; if st.count % 4 == 1 { dx = st[0]; i = 1 }; while i + 3 < st.count { curve(dx, st[i], st[i + 1], st[i + 2], 0, st[i + 3]); dx = 0; i += 4 }; st = []
                case 27: var i = 0, dy = 0.0; if st.count % 4 == 1 { dy = st[0]; i = 1 }; while i + 3 < st.count { curve(st[i], dy, st[i + 1], st[i + 2], st[i + 3], 0); dy = 0; i += 4 }; st = []
                case 30, 31: var i = 0, h = c == 31
                    while i + 3 < st.count { let l = st.count - i == 5 ? st[i + 4] : 0; h ? curve(st[i], 0, st[i + 1], st[i + 2], l, st[i + 3]) : curve(0, st[i], st[i + 1], st[i + 2], st[i + 3], l); h.toggle(); i += 4 }; st = []
                case 10, 29: let s = c == 10 ? ls : gsubrs, i = Int(pop()) + (s.count < 1240 ? 107 : s.count < 33900 ? 1131 : 32768); guard s.indices.contains(i) else { throw FontError("Damaged glyph program.") }; if try run(s[i], depth + 1) { return true }
                case 11: return false
                case 14: width(st.count == 5 || st.count == 4 ? 4 : 0); close(); return true
                case 28: st.append(Double(try r.i16())); case 255: st.append(try r.fixed())
                case 32...246: st.append(Double(c - 139)); case 247...250: st.append(Double((c - 247) * 256 + (try r.u8()) + 108)); case 251...254: st.append(Double(-(c - 251) * 256 - (try r.u8()) - 108))
                case 12:
                    let e = try r.u8()
                    switch e {
                    case 35 where st.count >= 12: curve(st[0], st[1], st[2], st[3], st[4], st[5]); curve(st[6], st[7], st[8], st[9], st[10], st[11]); st = []
                    case 34 where st.count >= 7: curve(st[0], 0, st[1], st[2], st[3], 0); curve(st[4], 0, st[5], -st[2], st[6], 0); st = []
                    case 36 where st.count >= 9: let dy = st[1] + st[3] + st[7]; curve(st[0], st[1], st[2], st[3], st[4], 0); curve(st[5], 0, st[6], st[7], st[8], -dy); st = []
                    case 37 where st.count >= 11: let dx = st[0] + st[2] + st[4] + st[6] + st[8], dy = st[1] + st[3] + st[5] + st[7] + st[9], h = abs(dx) > abs(dy)
                        curve(st[0], st[1], st[2], st[3], st[4], st[5]); curve(st[6], st[7], st[8], st[9], h ? st[10] : -dx, h ? -dy : st[10]); st = []
                    case 9: st.append(abs(pop())); case 10: let b = pop(); st.append(pop() + b); case 11: let b = pop(); st.append(pop() - b); case 12: let b = pop(); st.append(b == 0 ? 0 : pop() / b)
                    case 14: st.append(-pop()); case 18: _ = pop(); case 20: let i = Int(pop()), v = pop(); if trans.indices.contains(i) { trans[i] = v }; case 21: let i = Int(pop()); st.append(trans.indices.contains(i) ? trans[i] : 0)
                    case 24: let b = pop(); st.append(pop() * b); case 26: st.append(max(0, pop()).squareRoot()); case 27: let v = pop(); st += [v, v]; case 28: let b = pop(), a = pop(); st += [b, a]
                    default: break
                    }
                default: break
                }
            }
            return false
        }
        if !(try run(chars[gid], 0)) { close() }
        let out = paths.filter { !$0.isEmpty }.map { s -> Path in
            var s = s; if s.count > 1, let l = s.last, l.isLine, l.p0.dist(l.p1) < 1e-6 { s.removeLast() }
            return Path(segs: s)
        }
        return (out, hints.filter { $0.width != 0 })
    }
}
