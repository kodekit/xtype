import Foundation

/// Ink spans per horizontal scanline; the basis for spacing, kerning, colour and legibility checks.
public struct Scan: Sendable {
    public let y0: Double, step: Double
    /// Sorted, disjoint [start, end] pairs of ink per row.
    public let rows: [[(Double, Double)]]
    public init(_ paths: [Path], from y0: Double, to y1: Double, step: Double) {
        self.y0 = y0; self.step = step; let n = max(1, Int(((y1 - y0) / step).rounded(.down)) + 1); var x = [[(Double, Int)]](repeating: [], count: n)
        for p in paths { for s in p.segs { let k = s.isLine ? 1 : max(4, min(24, Int(s.controlBounds.width + s.controlBounds.height) / 25)); var a = s.start
            for i in 1...k { let b = i == k ? s.end : s.at(Double(i) / Double(k)); if a.y != b.y { let up = b.y > a.y, lo = min(a.y, b.y), hi = max(a.y, b.y); var r = max(0, Int(((lo - y0) / step).rounded(.up))); while r < n { let y = y0 + Double(r) * step; if y >= hi { break }; if y >= lo { x[r].append((a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y), up ? 1 : -1)) }; r += 1 } }; a = b } } }
        rows = x.map { r in var o: [(Double, Double)] = [], w = 0, s = 0.0; for (v, d) in r.sorted(by: { $0.0 < $1.0 }) { if w == 0 { s = v }; w += d; if w == 0, v > s { if let l = o.last, s - l.1 < 1e-6 { o[o.count - 1].1 = v } else { o.append((s, v)) } } }; return o }
    }
    public var ink: Double { rows.reduce(0) { $0 + $1.reduce(0) { $0 + $1.1 - $1.0 } } * step }
    public var left: [Double?] { rows.map { $0.first?.0 } }
    public var right: [Double?] { rows.map { $0.last?.1 } }
}

// MARK: - Spacing

/// Optical spacing: white space beside a glyph is measured as an area and matched to reference letters.
public enum Spacing {
    public struct Options: Sendable {
        /// Share of the x-height white may reach into an open side before it stops counting.
        public var depth = 0.15
        /// Extra tracking in units added to every side.
        public var tracking = 0.0
        /// Reference letters, whose present spacing defines the target.
        public var lower = "n", upper = "H", figure = "zero"
        public init() {}
    }
    static func zone(_ g: Glyph, _ m: Master) -> (Double, Double) {
        let n = g.name.split(separator: ".").first.map(String.init) ?? g.name; if n.hasSuffix("sc") || g.name.hasSuffix(".sc") || g.name.hasSuffix(".smcp") { return (0, m.xHeight) }
        if GlyphDB.isLower(g) { return (0, m.xHeight) }; if GlyphDB.isUpper(g) || g.cat == .number { return (0, m.capHeight) }; return (0, m.xHeight) }
    /// Mean distance from the outermost ink to the clamped contour, in units.
    static func inset(_ p: [Path], _ z: (Double, Double), _ depth: Double, left: Bool) -> Double? {
        let s = Scan(p, from: z.0 + 2, to: z.1 - 2, step: max(4, (z.1 - z.0) / 80)), e = left ? s.left : s.right.map { $0.map { -$0 } }; guard let m = e.compactMap({ $0 }).min() else { return nil }
        return e.reduce(0) { $0 + min(depth, ($1 ?? .infinity) - m) } / Double(e.count) }
    static func upright(_ f: Font, _ l: Layer, _ m: Master) -> [Path] { let p = f.flatten(l, at: f.location(ofMaster: m.id), expand: true); return m.italicAngle == 0 ? p : p.map { q in var q = q; q.transform(.skew(xDegrees: m.italicAngle)); return q } }
    /// Optical white on one side of a reference glyph.
    static func white(_ f: Font, _ name: String, _ m: Master, _ o: Options) -> Double? {
        guard let g = f.glyph(name), let l = g.layer(m.id) else { return nil }; let p = upright(f, l, m); guard let b = p.filter({ !$0.nodes.isEmpty }).map(\.bounds).reduce(nil as Rect?, { $0?.union($1) ?? $1 }) else { return nil }
        let z = zone(g, m), d = o.depth * m.xHeight; guard let a = inset(p, z, d, left: true), let c = inset(p, z, d, left: false) else { return nil }; return (b.x0 + a + l.width - b.x1 + c) / 2 }
    /// Suggested sidebearings, or nil for empty glyphs, marks and glyphs spaced by metrics keys.
    public static func suggest(_ f: Font, _ name: String, master id: String, options o: Options = Options()) -> (left: Double, right: Double)? {
        guard let g = f.glyph(name), let m = f.master(id), let l = g.layer(id), g.cat != .mark else { return nil }; let p = upright(f, l, m); guard !p.isEmpty else { return nil }
        let ref = g.cat == .number ? o.figure : GlyphDB.isUpper(g) ? o.upper : o.lower; guard let t = white(f, ref, m, o) ?? white(f, o.lower, m, o) ?? white(f, o.upper, m, o) else { return nil }
        let z = zone(g, m), d = o.depth * m.xHeight; guard let a = inset(p, z, d, left: true), let b = inset(p, z, d, left: false) else { return nil }
        // The ink outside the zone (ascenders, tails) must not stick out past the sidebearing by itself.
        let all = p.map(\.bounds).reduce(Rect.null) { $0.union($1) }, s = Scan(p, from: z.0 + 2, to: z.1 - 2, step: max(4, (z.1 - z.0) / 80)); guard let zx0 = s.left.compactMap({ $0 }).min(), let zx1 = s.right.compactMap({ $0 }).max() else { return nil }
        let lo = -0.25 * m.xHeight, k = o.tracking; return (max(lo, t - a + k - (zx0 - all.x0)).rounded(), max(lo, t - b + k - (all.x1 - zx1)).rounded())
    }
    /// Applies the suggestion. Components keep their look because the base's shift is undone in users of the base.
    public static func apply(_ f: inout Font, glyphs: [String], master id: String, options o: Options = Options()) -> Int {
        var q = f; q.buildIndex(); let s = glyphs.compactMap { n -> (String, Double, Double)? in guard let g = q.glyph(n), g.leftKey == nil, g.rightKey == nil, g.widthKey == nil, n != o.lower, n != o.upper, n != o.figure, let l = g.layer(id), l.components.isEmpty, let v = suggest(q, n, master: id, options: o) else { return nil }; return (n, v.left, v.right) }
        for (n, a, b) in s { setSidebearings(&f, n, master: id, left: a, right: b) }; f.updateMetrics(); return s.count }
    public static func setSidebearings(_ f: inout Font, _ n: String, master id: String, left: Double?, right: Double?) {
        guard let i = f.glyphIndex(n), let k = f.glyphs[i].layerIndex(id) else { return }; let at = f.location(ofMaster: id); guard let sb = f.sidebearings(f.glyphs[i].layers[k], at: at) else { return }
        if let left { let d = left - sb.left; if d != 0 { shift(&f, n, master: id, by: d) } }
        if let right { f.glyphs[i].layers[k].width += right - sb.right }
    }
    /// Moves the contents and advance; composites that use the glyph stay visually unchanged.
    public static func shift(_ f: inout Font, _ n: String, master id: String, by d: Double) {
        guard let i = f.glyphIndex(n), let k = f.glyphs[i].layerIndex(id) else { return }; f.glyphs[i].layers[k].transform(.translate(d, 0)); f.glyphs[i].layers[k].width += d
        for u in f.usedAsComponent(n) { guard let j = f.glyphIndex(u), let q = f.glyphs[j].layerIndex(id) else { continue }; for c in f.glyphs[j].layers[q].components.indices where f.glyphs[j].layers[q].components[c].base == n && !f.glyphs[j].layers[q].components[c].autoAlign { let m = f.glyphs[j].layers[q].components[c].m; f.glyphs[j].layers[q].components[c].m.e -= d * m.a; f.glyphs[j].layers[q].components[c].m.f -= d * m.b } }
    }
}

// MARK: - Kerning

/// Kerning by comparison: pairs you kerned by hand (models) teach the engine how much optical white you want.
public enum AutoKern {
    public struct Options: Sendable {
        /// Ignore results smaller than this, in thousandths of the em.
        public var threshold = 10.0
        /// Least allowed distance between two outlines, as a share of the x-height.
        public var minGap = 0.06
        /// Limits a correction, as a share of the em.
        public var limit = 0.165
        /// 1 follows the average strength of well-known text fonts.
        public var strength = 1.0
        /// Rounds results to multiples of this.
        public var roundTo = 1.0
        public var models: [(String, String)] = []
        public init() {}
    }
    /// Where a punctuation mark sits; each place is kerned with its own strength.
    enum Place { case letter, low, middle, high }
    /// Distances to the outline per row, in thousandths of the em.
    struct Side { var e: [Double?]; var upper: Bool; var place: Place }
    // Fitted against the kerning of six text fonts and checked on six others. See docs/08-kerning.md.
    private static let power = 1.65, depth = 0.61, outside = 0.57, most = 1.45, mostMark = 1.87, least = 0.74, mix = 0.36
    private static func gain(_ a: Side, _ b: Side) -> Double {
        switch a.place == .letter ? b.place : a.place { case .low: return 0.33; case .middle: return 0.31; case .high: return 0.28; case .letter: return !a.upper && b.upper ? 0.47 : 0.65 } }
    final class Measure {
        let f: Font, m: Master, y0: Double, step: Double, rows = 65, k: Double, cap: Double, lo: Int, hiLower: Int, hiUpper: Int; private var cache: [String: (Side, Side)?] = [:]
        init(_ f: Font, _ m: Master) { var q = f; q.buildIndex(); self.f = q; self.m = m; y0 = m.descender; step = max(1e-6, (max(m.ascender, m.capHeight) - m.descender) / 64); k = 1000 / f.upm; cap = max(20, m.xHeight * k * AutoKern.depth)
            let base = y0, st = step; func row(_ y: Double) -> Int { max(0, min(64, Int(((y - base) / st).rounded()))) }; lo = row(0); hiLower = row(m.xHeight); hiUpper = row(m.capHeight) }
        func sides(_ n: String) -> (l: Side, r: Side)? {
            if let c = cache[n] { return c }; guard let g = f.glyph(n), let l = g.layer(m.id) else { cache[n] = .some(nil); return nil }
            let s = Scan(Spacing.upright(f, l, m), from: y0, to: y0 + step * Double(rows - 1), step: step), ink = s.rows.indices.filter { !s.rows[$0].isEmpty }
            guard let first = ink.first, let last = ink.last else { cache[n] = .some(nil); return nil }
            var place = Place.letter; if g.cat == .punctuation { let x = Double(hiLower - lo); place = Double(first - lo) < x * 0.15 ? .low : Double(first - lo) > x * 0.6 ? .high : Double(last - first) < x * 0.6 ? .middle : .low }
            // Corners are softened by looking one row up and down.
            func soft(_ v: [Double?]) -> [Double?] { v.indices.map { i in let a = [i > 0 ? v[i - 1].map { $0 + 13 } : nil, v[i], i + 1 < v.count ? v[i + 1].map { $0 + 13 } : nil].compactMap { $0 }; return a.min() } }
            let up = GlyphDB.isUpper(g) || g.cat == .number, L = soft(s.left.map { $0.map { $0 * k } }), R = soft(s.right.map { $0.map { (l.width - $0) * k } })
            let r = (Side(e: L, upper: up, place: place), Side(e: R, upper: up, place: place)); cache[n] = .some(r); return r }
        /// Optical white between two glyphs at a kerning value: a power mean, so near points weigh more than far ones.
        func white(_ a: Side, _ b: Side, _ kern: Double) -> Double {
            var s = 0.0, n = 0.0; let hi = a.upper && b.upper ? hiUpper : hiLower
            for i in 0..<rows { let g = a.e[i].flatMap { x in b.e[i].map { x + $0 + kern } }; let core = i >= lo && i <= hi; if g == nil && !core { continue }; let w = core ? 1.0 : AutoKern.outside, v = max(4, min(cap, g ?? cap)); s += w * pow(v, -AutoKern.power); n += w }
            return n == 0 ? cap : pow(s / n, -1 / AutoKern.power) }
        func gap(_ a: Side, _ b: Side) -> Double { var g = Double.infinity; for i in 0..<rows { if let x = a.e[i], let y = b.e[i] { g = min(g, x + y) } }; return g }
        /// Tightens until the white matches the target. Pairs that are already tight stay as spaced.
        func solve(_ a: Side, _ b: Side, _ t: Double, _ limit: Double) -> Double { if white(a, b, 0) <= t { return 0 }; var lo = -limit, hi = 0.0; if white(a, b, lo) > t { return lo }; for _ in 0..<12 { let c = (lo + hi) / 2; if white(a, b, c) < t { lo = c } else { hi = c } }; return hi }
        func distance(_ a: Side, _ b: Side) -> Double { var s = 0.0; for i in 0..<rows { let d = (max(0, min(cap, a.e[i] ?? cap)) - max(0, min(cap, b.e[i] ?? cap))) / cap; s += d * d }; return s / Double(rows) }
    }
    /// Optical kerning for the pairs given, without touching the font.
    public static func values(_ f: Font, pairs: [(String, String)], master id: String, options o: Options = Options()) -> [(String, String, Double)] {
        guard let m = f.master(id) else { return [] }; let q = Measure(f, m)
        // The present spacing against straight letters is the designer's intent; kerning only repairs what spacing cannot.
        func first(_ n: [String]) -> (l: Side, r: Side)? { for x in n { if let s = q.sides(x) { return s } }; return nil }
        guard let ls = first(["n", "u", "H"]), let us = first(["H", "I", "n"]) else { return [] }
        let L = q.white(ls.r, ls.l, 0), U = q.white(us.r, us.l, 0); var ra: [String: Double] = [:], rb: [String: Double] = [:]
        func ratio(_ n: String, _ s: (l: Side, r: Side), right: Bool) -> Double {
            if let v = right ? ra[n] : rb[n] { return v }; let up = s.l.upper, r = up ? us : ls, w = right ? q.white(s.r, r.l, 0) : q.white(r.r, s.l, 0)
            let v = max(least, min(s.l.place == .letter ? most : mostMark, w / (up ? U : L))); if right { ra[n] = v } else { rb[n] = v }; return v }
        func raw(_ a: String, _ b: String, _ x: (l: Side, r: Side), _ y: (l: Side, r: Side)) -> Double {
            let p = ratio(a, x, right: true), r = ratio(b, y, right: false); var c = p * r; if p > 1, r > 1 { c = max(p, r) + (c - max(p, r)) * mix }
            let mixed = x.r.upper != y.l.upper && x.r.place == .letter && y.l.place == .letter; let base = x.r.upper && y.l.upper ? U : mixed ? (L + U) / 2 : L
            return q.solve(x.r, y.l, base * c, o.limit * 1000) * gain(x.r, y.l) }
        // Hand-kerned pairs set the overall strength and pull similar pairs towards their own correction.
        struct Model { var x: Side, y: Side, k: Double, want: Double }
        let models = o.models.compactMap { a, b -> Model? in guard let x = q.sides(a), let y = q.sides(b), let w = f.kern(a, b, master: id) else { return nil }; return Model(x: x.r, y: y.l, k: raw(a, b, x, y), want: w * q.k) }
        var sx = 1000.0, sy = 1000.0; for c in models { sx += c.k * c.k; sy += c.k * c.want }; let scale = max(0.3, min(2.5, sy / sx)) * o.strength, unit = max(1, o.roundTo)
        return pairs.compactMap { a, b in
            guard let x = q.sides(a), let y = q.sides(b) else { return nil }; var k = raw(a, b, x, y) * scale
            if !models.isEmpty { var s = 0.0, w = 1.0; for c in models { let e = 4 * exp(-100 * (q.distance(c.x, x.r) + q.distance(c.y, y.l))); s += e * (c.want - scale * c.k); w += e }; k += s / w }
            let g = q.gap(x.r, y.l); if g.isFinite { k = max(k, o.minGap * m.xHeight * q.k - g) }; if abs(k) < o.threshold { return nil }
            k = (max(-o.limit * 1000, min(o.limit * 1000, k)) / q.k / unit).rounded() * unit; return k == 0 ? nil : (a, b, k) }
    }
    /// Puts glyphs with the same outer shape into kerning groups. Existing groups are kept.
    public static func makeGroups(_ f: inout Font) -> Int {
        guard let m = f.defaultMaster else { return 0 }; let q = Measure(f, m); var n = 0; var reps: [(Bool, String, Side)] = []; let tol = 14.0
        func same(_ a: Side, _ b: Side) -> Bool { a.upper == b.upper && zip(a.e, b.e).allSatisfy { x, y in abs(min(q.cap, x ?? q.cap) - min(q.cap, y ?? q.cap)) < tol } }
        for i in f.glyphs.indices.sorted(by: { (f.glyphs[$0].unicodes.min() ?? .max, $0) < (f.glyphs[$1].unicodes.min() ?? .max, $1) }) { let g = f.glyphs[i]; guard g.export, [.letter, .number, .punctuation].contains(g.cat) else { continue }
            let root = g.layers.first?.components.first.map(\.base); guard let s = q.sides(g.name) else { continue }
            for left in [true, false] { if (left ? g.kernLeft : g.kernRight) != nil { continue }; let side = left ? s.l : s.r; var name: String?
                if let r = root, let b = q.f.glyph(r), b.cat == g.cat { name = (left ? f.glyph(r)?.kernLeft : f.glyph(r)?.kernRight) ?? r }
                if name == nil { name = reps.first { $0.0 == left && same($0.2, side) }?.1 }; if name == nil { name = g.name; reps.append((left, g.name, side)) }
                if left { f.glyphs[i].kernLeft = name } else { f.glyphs[i].kernRight = name }; n += 1 } }
        return n
    }
    /// Kerns letters, figures and punctuation group against group. Pairs kerned by hand are kept unless `replace` is set.
    public static func run(_ f: inout Font, master id: String, options o: Options = Options(), replace: Bool = false) -> Int {
        // One entry per group: its key, its most basic letter and all scripts of its members.
        struct Rep { var key: String, glyph: Glyph, scripts: Set<String> }
        func reps(_ k: (Glyph) -> String?) -> [Rep] {
            var at: [String: Int] = [:], out: [Rep] = []; func rank(_ g: Glyph) -> UInt32 { g.unicodes.min() ?? .max }
            for x in f.glyphs where x.export && [.letter, .number, .punctuation].contains(x.cat) {
                let n = k(x).map { "@" + $0 } ?? x.name, s = x.cat == .letter ? GlyphDB.script(x)?.tag : nil
                if let i = at[n] { if let s { out[i].scripts.insert(s) }; if rank(x) < rank(out[i].glyph) { out[i].glyph = x } } else { at[n] = out.count; out.append(Rep(key: n, glyph: x, scripts: s.map { [$0] } ?? [])) } }
            return out }
        func ok(_ a: Rep, _ b: Rep) -> Bool {
            let x = a.glyph.cat, y = b.glyph.cat; if x == .punctuation && y == .punctuation { return false }; if x == .number && y != .punctuation || y == .number && x != .punctuation { return false }
            return a.scripts.isEmpty || b.scripts.isEmpty || !a.scripts.isDisjoint(with: b.scripts) }
        let A = reps(\.kernRight), B = reps(\.kernLeft); var key: [String: String] = [:], key2: [String: String] = [:]; for a in A { key[a.glyph.name] = a.key }; for b in B { key2[b.glyph.name] = b.key }
        var n = 0, pairs: [(String, String)] = []; for a in A { for b in B where ok(a, b) { if !replace, f.kerning[id]?[a.key]?[b.key] != nil || f.kern(a.glyph.name, b.glyph.name, master: id) != nil { continue }; pairs.append((a.glyph.name, b.glyph.name)) } }
        var clean = f; if replace { clean.kerning[id] = [:]; for (a, b) in o.models { if let k = f.kern(a, b, master: id) { clean.kerning[id, default: [:]][a, default: [:]][b] = k } } }; let keep = Set(o.models.map { "\($0.0) \($0.1)" })
        let v = values(clean, pairs: pairs, master: id, options: o); if replace { f.kerning[id] = clean.kerning[id] }
        for (a, b, k) in v where !keep.contains("\(a) \(b)") { f.kerning[id, default: [:]][key[a]!, default: [:]][key2[b]!] = k; n += 1 }; return n
    }
    /// Pairs whose outlines touch or nearly touch with the present kerning.
    public static func collisions(_ f: Font, master id: String, pairs: [(String, String)], minGap: Double = 0.03) -> [(String, String, Double)] {
        guard let m = f.master(id) else { return [] }; let q = Measure(f, m); return pairs.compactMap { a, b in guard let x = q.sides(a), let y = q.sides(b) else { return nil }; let g = q.gap(x.r, y.l) / q.k + (q.f.kern(a, b, master: id) ?? 0); return g < minGap * m.xHeight ? (a, b, g) : nil } }
    /// Letter pairs in running text, most frequent first.
    public static func pairs(in text: String, _ f: Font) -> [(String, String)] {
        var names: [UInt32: String] = [:]; for g in f.glyphs { for u in g.unicodes { names[u] = g.name } }; var n: [String: Int] = [:]; let u = Array(text.unicodeScalars); for (a, b) in zip(u, u.dropFirst()) { if let x = names[a.value], let y = names[b.value], a != " ", b != " " { n["\(x) \(y)", default: 0] += 1 } }
        return n.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { let p = $0.key.split(separator: " "); return (String(p[0]), String(p[1])) } }
}

// MARK: - Scaling with constant stems

public enum Scaler {
    /// Scales outlines and restores the stems by offsetting, so derived glyphs keep the weight of the originals.
    /// `keep` 1 = full stem compensation, 0 = plain scaling.
    public static func scale(_ paths: [Path], sx: Double, sy: Double, stemV: Double, stemH: Double, keep: Double = 1) -> [Path] {
        var p = Boolean.removeOverlap(PathOps.expandLive(paths)); guard let box = p.map(\.bounds).reduce(nil as Rect?, { $0?.union($1) ?? $1 }) else { return [] }
        // Scale slightly further than asked, so that growing the stems back lands on the requested size
        func inner(_ s: Double, _ size: Double, _ stem: Double) -> Double { let k = stem * keep; return size - k > size * 0.1 ? max(s * 0.3, (size * s - k) / (size - k)) : s }
        let ix = inner(sx, box.width, stemV), iy = inner(sy, box.height, stemH), a = Rect(box.x0 * sx, box.y0 * sy, box.x1 * sx, box.y1 * sy), dx = stemV * (1 - ix) * keep / 2, dy = stemH * (1 - iy) * keep / 2
        for i in p.indices { p[i].transform(.scale(ix, iy)) }; let q = abs(dx) > 0.01 || abs(dy) > 0.01 ? p.map { PathOps.offset($0, dx: dx, dy: dy) } : p
        guard let b = q.map(\.bounds).reduce(nil as Rect?, { $0?.union($1) ?? $1 }), b.width > 0, b.height > 0 else { return p }
        // Back into the scaled box, so heights stay exact
        let fit = Affine.translate(-b.x0, -b.y0).then(.scale(a.width / b.width, a.height / b.height)).then(.translate(a.x0, a.y0)); return q.map { var r = $0; r.transform(fit); return PathOps.tidy(r) } }
    public enum Derived: String, CaseIterable, Sendable { case smallCaps = "Small caps", superior = "Superiors", inferior = "Inferiors", numerator = "Numerators", denominator = "Denominators"
        public var suffix: String { switch self { case .smallCaps: return "sc"; case .superior: return "sups"; case .inferior: return "subs"; case .numerator: return "numr"; case .denominator: return "dnom" } } }
    /// Creates e.g. `a.sc` from `A` or `one.sups` from `one` in every master. Existing glyphs are never replaced.
    public static func derive(_ f: inout Font, _ kind: Derived, from names: [String], keep: Double = 0.85) -> [String] {
        var made: [String] = []; var q = f; q.buildIndex()
        for n in names { guard let g = q.glyph(n) else { continue }; var base = n; if kind == .smallCaps { guard GlyphDB.isUpper(g), let u = g.unicodes.first.flatMap(UnicodeScalar.init) else { continue }; let low = u.properties.lowercaseMapping.unicodeScalars; guard low.count == 1 else { continue }; base = f.glyph(unicode: low.first!.value)?.name ?? GlyphDB.name(unicode: low.first!.value) }
            let nn = base + "." + kind.suffix; guard q.glyph(nn) == nil, !made.contains(nn) else { continue }; var o = Glyph(nn)
            for m in f.masters { guard let l = g.layer(m.id) else { continue }; let sy = kind == .smallCaps ? m.xHeight * 1.04 / m.capHeight : 0.6, sx = kind == .smallCaps ? min(1, sy * 1.08) : 0.64, v = StemFinder.measure(f, master: m.id, vertical: true).first ?? m.vStems.first ?? 80, h = StemFinder.measure(f, master: m.id, vertical: false).first ?? m.hStems.first ?? 70
                let y = kind == .superior ? m.capHeight * 0.45 : kind == .numerator ? m.capHeight * 0.4 : kind == .inferior ? -m.capHeight * 0.15 : 0; var x = Layer(id: m.id, master: m.id, width: (l.width * sx * (kind == .smallCaps ? 1.03 : 1)).rounded()); x.paths = PathOps.round(scale(f.flatten(l, at: f.location(ofMaster: m.id), expand: true), sx: sx, sy: sy, stemV: v, stemH: h, keep: keep).map { var p = $0; p.transform(.translate((x.width - l.width * sx) / 2, y)); return p }, grid: f.grid); o.layers.append(x) }
            f.glyphs.append(o); made.append(nn) }
        return made
    }
    /// Gives every glyph the same advance; shapes that are too wide are condensed with their stems kept.
    public static func monospace(_ f: inout Font, glyphs names: [String], width w: Double, master id: String) -> Int {
        var n = 0; let v = StemFinder.measure(f, master: id, vertical: true).first ?? 80, h = StemFinder.measure(f, master: id, vertical: false).first ?? 70
        let simple = names.filter { f.glyph($0)?.layer(id)?.components.isEmpty ?? false }, rest = names.filter { !simple.contains($0) }
        for name in simple + rest { guard let i = f.glyphIndex(name), let k = f.glyphs[i].layerIndex(id), f.glyphs[i].cat != .mark, !f.glyphs[i].layers[k].isEmpty else { continue }; var l = f.glyphs[i].layers[k]
            if !l.components.isEmpty { l = f.aligned(l, at: f.location(ofMaster: id)); let b = f.bounds(l, at: f.location(ofMaster: id)); l.width = w; if !l.components.allSatisfy(\.autoAlign) || b.x0 < 0 || b.x1 > w { for c in l.components.indices { l.components[c].autoAlign = false }; l.transform(.translate(((w - b.width) / 2 - b.x0).rounded(), 0)) }; if l != f.glyphs[i].layers[k] { f.glyphs[i].layers[k] = l; n += 1 }; continue }
            if l.width == w { continue }
            let b = f.bounds(l, at: f.location(ofMaster: id)), side = w * 0.05, room = w - 2 * side; if b.width > room, b.width > 0 { let c = b.width, s = max(0.4, room / c); l.paths = scale(l.paths, sx: s, sy: 1, stemV: v, stemH: h); for a in l.anchors.indices { l.anchors[a].x *= s } }
            let q = l.paths.map(\.bounds).reduce(Rect.null) { $0.union($1) }, d = (w - q.width) / 2 - q.x0; l.transform(.translate(d.rounded(), 0)); l.paths = PathOps.round(l.paths, grid: f.grid); l.width = w; f.glyphs[i].layers[k] = l; n += 1 }
        return n
    }
}
