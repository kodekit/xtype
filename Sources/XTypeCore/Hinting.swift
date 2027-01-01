import Foundation

/// Finds stems and alignment edges. Used by the PostScript and the TrueType hinter.
public enum StemFinder {
    public struct Edge: Hashable, Sendable { public var pos: Double, lo: Double, hi: Double; public var up: Bool /* black lies above (right) */; public var round: Bool }
    /// Edges at right angles to the measured direction. `vertical` = vertical stems (edges along y).
    public static func edges(_ paths: [Path], vertical: Bool, minLength: Double = 15) -> [Edge] {
        let sw = Affine(0, 1, 1, 0, 0, 0); var out: [Edge] = []
        for p in paths where p.closed {
            for s0 in p.segs {
                let s = vertical ? s0.transformed(sw) : s0
                let flip = vertical         // mirroring swaps the black side
                let b = s.controlBounds
                if s.isLine || b.height <= 1.5 {
                    if b.width >= minLength, b.height <= max(1.5, b.width * 0.015) { out.append(Edge(pos: (s.start.y + s.end.y) / 2, lo: b.x0, hi: b.x1, up: (s.end.x > s.start.x) != flip, round: false)) }
                    continue
                }
                for t in [0.0, 1.0] { // extremum at a node with a flat handle
                    let d = s.tangent(t); guard abs(d.y) < 0.04 else { continue }
                    let q = s.at(t), reach = s.at(t == 0 ? 0.35 : 0.65), x0 = min(q.x, reach.x), x1 = max(q.x, reach.x)
                    if x1 - x0 > 5 { out.append(Edge(pos: q.y, lo: x0, hi: x1, up: (d.x > 0) != flip, round: true)) }
                }
            }
        }
        // merge edges on the same line
        var m: [Edge] = []
        for e in out.sorted(by: { ($0.pos, $0.lo) < ($1.pos, $1.lo) }) { if let k = m.lastIndex(where: { abs($0.pos - e.pos) < 0.6 && $0.up == e.up && e.lo <= $0.hi + 2 && $0.lo <= e.hi + 2 }) { m[k].lo = min(m[k].lo, e.lo); m[k].hi = max(m[k].hi, e.hi); m[k].round = m[k].round && e.round } else { m.append(e) } }
        return m
    }
    /// Pairs of facing edges with black between them.
    public static func stems(_ e: [Edge], maxWidth: Double) -> [(lo: Edge, hi: Edge)] {
        var out: [(lo: Edge, hi: Edge)] = []
        for a in e where a.up {
            let above = e.filter { $0.pos > a.pos + 3 && min($0.hi, a.hi) - max($0.lo, a.lo) > min(4, (a.hi - a.lo) * 0.2) }.min { $0.pos < $1.pos }
            if let b = above, !b.up, b.pos - a.pos <= maxWidth { out.append((a, b)) }
        }
        return out
    }
    /// Typical stem widths of a master, most frequent first.
    public static func measure(_ f: Font, master id: String, vertical: Bool) -> [Double] {
        var bag: [Int: Int] = [:]
        for g in f.glyphs where g.export && [.letter, .number].contains(g.cat) { for s in stems(edges(f.flatten(g.name, master: id), vertical: vertical), maxWidth: f.upm * 0.28) { bag[Int((s.hi.pos - s.lo.pos).rounded()), default: 0] += 1 } }
        // smooth over ±2 units, then pick peaks at least 10 % apart
        let score = bag.keys.map { k in (k, (-2...2).reduce(0) { $0 + (bag[k + $1] ?? 0) }) }.sorted { ($0.1, bag[$0.0]!, $1.0) > ($1.1, bag[$1.0]!, $0.0) }; var out: [Double] = []
        for (k, n) in score where n > 1 || score.count == 1 { if out.allSatisfy({ abs($0 - Double(k)) > max(4, $0 * 0.1) }) { out.append(Double(k)) }; if out.count == 6 { break } }
        return out
    }
    public static func psHints(_ paths: [Path], zones: [Zone], upm: Double) -> [Hint] {
        var out: [Hint] = []
        let h = edges(paths, vertical: false), v = edges(paths, vertical: true)
        for s in stems(h, maxWidth: upm * 0.25) { out.append(Hint(.hstem, s.lo.pos, s.hi.pos - s.lo.pos)) }
        for s in stems(v, maxWidth: upm * 0.28) { out.append(Hint(.vstem, s.lo.pos, s.hi.pos - s.lo.pos)) }
        for e in h where !out.contains(where: { $0.kind == .hstem && (abs($0.pos - e.pos) < 1 || abs($0.pos + $0.width - e.pos) < 1) }) { // lone edges in zones
            guard let z = zone(e.pos, zones), e.hi - e.lo > 15 || e.round else { continue }; if !e.up && z.size > 0 { out.append(Hint(.hghostTop, e.pos, -20)) } else if e.up && z.size < 0 { out.append(Hint(.hghostBottom, e.pos, -21)) }
        }
        var seen = Set<Hint>(); return out.map { var h = $0; h.pos.round(); h.width.round(); return h }.filter { seen.insert($0).inserted }
    }
    static func zone(_ y: Double, _ zs: [Zone]) -> Zone? { zs.first { y >= min($0.pos, $0.pos + $0.size) - 1 && y <= max($0.pos, $0.pos + $0.size) + 1 } }
}

/// Writes CFF (PostScript) outlines with stem hints and hint replacement.
final class CFFWriter {
    let c: Compiler, family: String, style: String, psName: String; var boxes: [Rect] = []
    init(_ c: Compiler, family: String, style: String, psName: String) { self.c = c; self.family = family; self.style = style; self.psName = psName }
    static func num(_ v: Double) -> [UInt8] {
        let r = v.rounded(); if abs(v - r) > 1e-4 { var w = Writer(); w.u8(255); w.fixed(v); return w.b }
        return int(Int(r))
    }
    static func int(_ i: Int) -> [UInt8] {
        if i >= -107 && i <= 107 { return [UInt8(i + 139)] }
        if i >= 108 && i <= 1131 { let k = i - 108; return [UInt8(247 + (k >> 8)), UInt8(k & 255)] }
        if i <= -108 && i >= -1131 { let k = -i - 108; return [UInt8(251 + (k >> 8)), UInt8(k & 255)] }
        return [28, UInt8(truncatingIfNeeded: i >> 8), UInt8(truncatingIfNeeded: i)]
    }
    static func dictNum(_ v: Double) -> [UInt8] {
        if v == v.rounded() {
            let i = Int(v); if abs(i) <= 32767 { return int(i) }; return long(i)
        }
        var nib: [UInt8] = []
        for ch in "\(v)" { // real number, packed decimal
            if ch == "." { nib.append(10) } else if ch == "-" { if nib.last == 11 { nib[nib.count - 1] = 12 } else { nib.append(14) } } else if ch == "e" { nib.append(11) } else { nib.append(UInt8(ch.wholeNumberValue ?? 0)) }
        }
        nib.append(15); if nib.count % 2 == 1 { nib.append(15) }
        var out: [UInt8] = [30]
        for k in stride(from: 0, to: nib.count, by: 2) { out.append(nib[k] << 4 | nib[k + 1]) }
        return out
    }
    static func long(_ i: Int) -> [UInt8] { var w = Writer(); w.u8(29); w.u32(i); return w.b }
    static func index(_ x: [[UInt8]]) -> [UInt8] {
        var w = Writer(); w.u16(x.count); if x.isEmpty { return w.b }; let total = x.reduce(1) { $0 + $1.count }, z = total < 256 ? 1 : total < 65536 ? 2 : total < 1 << 24 ? 3 : 4; w.u8(z)
        func off(_ v: Int) { for k in stride(from: z - 1, through: 0, by: -1) { w.u8(v >> (8 * k)) } }; var o = 1; off(o); for e in x { o += e.count; off(o) }; for e in x { w.bytes(e) }; return w.b
    }
    func build() -> [UInt8] {
        let m = c.font.defaultMaster!, widths = c.gs.map { max(0, $0.layers[0].layer.width.rounded()) }
        var freq: [Double: Int] = [:]; for w in widths { freq[w, default: 0] += 1 }; let defW = freq.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? 0, nomW = (widths.reduce(0, +) / Double(max(1, widths.count))).rounded()
        var cs: [[UInt8]] = []
        for (g, w) in zip(c.gs, widths) { cs.append(charstring(g, w == defW ? nil : w - nomW, m)) }
        // strings
        var strs: [String] = []; func sid(_ s: String) -> Int { if let i = cffStd.firstIndex(of: s) { return i }; if let i = lookup[s] { return i }; strs.append(s); lookup[s] = 390 + strs.count; return 390 + strs.count }; var lookup: [String: Int] = [:]
        let gn = c.opt.glyphNames ? c.productionNames() : c.gs.indices.map { $0 == 0 ? ".notdef" : "g\($0)" }
        var charset = Writer(); charset.u8(0); for n in gn.dropFirst() { charset.u16(sid(n)) }
        func op(_ v: [Double], _ o: [UInt8]) -> [UInt8] { v.flatMap(CFFWriter.dictNum) + o }
        var top: [UInt8] = []; top += op([Double(sid(c.font.versionString))], [0]); if let n = c.font.info["copyright"], !n.isEmpty { top += op([Double(sid(n))], [12, 0]) }; top += op([Double(sid("\(family) \(style)"))], [2]); top += op([Double(sid(family))], [3]); top += op([Double(sid(style))], [4])
        if m.italicAngle != 0 { top += op([m.italicAngle], [12, 2]) }; top += op([-c.font.upm / 10], [12, 3]); top += op([c.font.upm / 20], [12, 4]); if c.font.upm != 1000 { let k = 1 / c.font.upm; top += op([k, 0, 0, k, 0, 0], [12, 7]) }
        let bb = boxes.filter { !$0.isNull }.reduce(Rect.null) { $0.union($1) }; if !bb.isNull { top += op([bb.x0.rounded(.down), bb.y0.rounded(.down), bb.x1.rounded(.up), bb.y1.rounded(.up)], [5]) }
        // Private
        var priv: [UInt8] = []; func delta(_ v: [Double], _ o: [UInt8]) { if v.isEmpty { return }; var p = 0.0, d: [Double] = []; for x in v { d.append(x - p); p = x }; priv += op(d, o) }
        if c.opt.hinting {
            let zs = m.zones.map { (min($0.pos, $0.pos + $0.size).rounded(), max($0.pos, $0.pos + $0.size).rounded(), $0) }.sorted { $0.0 < $1.0 }
            var blue: [(Double, Double)] = [], other: [(Double, Double)] = []
            for z in zs { if z.2.size < 0 && z.2.pos < 0 { if other.last.map({ z.0 >= $0.1 + 3 }) ?? true, other.count < 5 { other.append((z.0, z.1)) } } else if blue.last.map({ z.0 >= $0.1 + 3 }) ?? true, blue.count < 7 { if z.2.size < 0 && z.2.pos == 0 { blue.insert((z.0, z.1), at: 0) } else { blue.append((z.0, z.1)) } } }
            delta(blue.sorted { $0.0 < $1.0 }.flatMap { [$0.0, $0.1] }, [6]); delta(other.flatMap { [$0.0, $0.1] }, [7])
            let big = (blue + other).map { $0.1 - $0.0 }.max() ?? 0; if big > 0 { let s = min(0.039625, 0.9 / big); priv += op([(s * 1e6).rounded() / 1e6], [12, 9]) }
            let h = m.hStems.isEmpty ? StemFinder.measure(c.font, master: m.id, vertical: false) : m.hStems, v = m.vStems.isEmpty ? StemFinder.measure(c.font, master: m.id, vertical: true) : m.vStems
            if let s = h.first { priv += op([s.rounded()], [10]); delta(Array(Set(h.map { $0.rounded() })).sorted(), [12, 12]) }; if let s = v.first { priv += op([s.rounded()], [11]); delta(Array(Set(v.map { $0.rounded() })).sorted(), [12, 13]) }
        }
        priv += op([defW], [20]); priv += op([nomW], [21])
        let hdr: [UInt8] = [1, 0, 4, 4], ni = CFFWriter.index([Array(psName.utf8)]), ci = CFFWriter.index(cs), gi = CFFWriter.index([])
        func tail(_ a: Int, _ b: Int, _ d: Int) -> [UInt8] {
            var w = Writer()
            w.bytes(CFFWriter.long(a)); w.u8(15); w.bytes(CFFWriter.long(b)); w.u8(17); w.bytes(CFFWriter.long(priv.count)); w.bytes(CFFWriter.long(d)); w.u8(18)
            return w.b
        }
        let si = CFFWriter.index(strs.map { Array($0.utf8) }), base = hdr.count + ni.count + CFFWriter.index([top + tail(0, 0, 0)]).count + si.count + gi.count
        let t = CFFWriter.index([top + tail(base, base + charset.count, base + charset.count + ci.count)])
        return hdr + ni + t + si + gi + charset.b + ci + priv
    }
    private func charstring(_ g: Compiler.G, _ width: Double?, _ m: Master) -> [UInt8] {
        var ps = g.layers[0].paths.filter(\.closed); if c.opt.removeOverlap { ps = Boolean.removeOverlap(ps) }; ps = PathOps.round(ps, grid: c.font.grid == 0 ? 0.01 : 1).map(PathOps.cubicPath)
        boxes.append(ps.reduce(Rect.null) { $0.union($1.bounds) })
        var out: [UInt8] = [], st: [Double] = []; func op(_ o: [UInt8]) { for v in st { out += CFFWriter.num(v) }; out += o; st = [] }
        if let w = width { st.append(w) }
        // hints
        var masks: [(Path, [UInt8])] = []
        if c.opt.hinting, !ps.isEmpty {
            let manual = g.layers[0].layer.hints, all = manual.isEmpty ? StemFinder.psHints(ps, zones: m.zones, upm: c.font.upm) : manual
            func span(_ h: Hint) -> (Double, Double) { h.kind == .hghostBottom ? (h.pos + 21, -21) : h.kind == .hghostTop ? (h.pos, -20) : h.width < 0 ? (h.pos + h.width, -h.width) : (h.pos, h.width) }
            func lim(_ h: Hint) -> (Double, Double) { let s = span(h); return (min(s.0, s.0 + s.1), max(s.0, s.0 + s.1)) }
            let hs = all.filter { $0.kind != .vstem }.sorted { lim($0) < lim($1) }.prefix(40), vs = all.filter { $0.kind == .vstem }.sorted { lim($0) < lim($1) }.prefix(40)
            func clash(_ l: [Hint]) -> Bool { for i in l.indices.dropLast() { if lim(l[i + 1]).0 <= lim(l[i]).1 { return true } }; return false }
            let need = clash(Array(hs)) || clash(Array(vs))
            for (k, l) in [Array(hs), Array(vs)].enumerated() where !l.isEmpty { var p = 0.0; for h in l { let s = span(h); st += [s.0 - p, s.1]; p = s.0 + s.1 }
                if need { op([k == 0 ? 18 : 23]) } else { op([k == 0 ? 1 : 3]) } }
            if need { // one mask per contour: stems touching it, longest contact first
                let list = Array(hs) + Array(vs)
                for p in ps { let pts = p.nodes.filter { !$0.isOff }; var on: [Int] = []
                    func touch(_ h: Hint) -> Int { let s = lim(h), v = h.kind == .vstem; return pts.filter { let q = v ? $0.x : $0.y; return abs(q - s.0) < 1 || abs(q - s.1) < 1 }.count }
                    for i in list.indices.map({ ($0, touch(list[$0])) }).filter({ $0.1 > 0 }).sorted(by: { ($0.1, $1.0) > ($1.1, $0.0) }).map(\.0) { let a = lim(list[i]), v = list[i].kind == .vstem; if on.allSatisfy({ j in (list[j].kind == .vstem) != v || lim(list[j]).0 > a.1 || lim(list[j]).1 < a.0 }) { on.append(i) } }
                    var b = [UInt8](repeating: 0, count: (list.count + 7) / 8); for i in on { b[i >> 3] |= 0x80 >> UInt8(i & 7) }; masks.append((p, b)) }
            }
        }
        var cur = Pt.zero
        for (i, p) in ps.enumerated() {
            let segs = p.segs; guard let f = segs.first else { continue }
            if i < masks.count, i == 0 || masks[i].1 != masks[i - 1].1 { op([19] + masks[i].1) }
            let d = f.start - cur; if d.y == 0 { st.append(d.x); op([22]) } else if d.x == 0 { st.append(d.y); op([4]) } else { st += [d.x, d.y]; op([21]) }; cur = f.start
            var k = 0; let last = segs.count - 1
            while k < segs.count {
                let s = segs[k]
                if s.isLine { if k == last { break } // closing line is implicit
                    var d = s.end - cur; if d.x == 0 || d.y == 0 { // alternating h/v run
                        let h = d.y == 0; var hv = h; st.append(h ? d.x : d.y); cur = s.end; k += 1; hv.toggle()
                        while k < last, segs[k].isLine, st.count < 44 { d = segs[k].end - cur; guard hv ? d.y == 0 : d.x == 0 else { break }; st.append(hv ? d.x : d.y); cur = segs[k].end; k += 1; hv.toggle() }
                        op([h ? 6 : 7])
                    } else { st += [d.x, d.y]; cur = s.end; k += 1; while k < last, segs[k].isLine, st.count < 44 { d = segs[k].end - cur; if d.x == 0 || d.y == 0 { break }; st += [d.x, d.y]; cur = segs[k].end; k += 1 }; op([5]) }
                } else {
                    let a = s.p1 - s.p0, b = s.p2 - s.p1, e = s.p3 - s.p2
                    if a.y == 0 && e.x == 0 { st += [a.x, b.x, b.y, e.y]; op([31]) } else if a.x == 0 && e.y == 0 { st += [a.y, b.x, b.y, e.x]; op([30]) }
                    else if a.y == 0 && e.y == 0 { st += [a.x, b.x, b.y, e.x]; op([27]) } else if a.x == 0 && e.x == 0 { st += [a.y, b.x, b.y, e.y]; op([26]) }
                    else { st += [a.x, a.y, b.x, b.y, e.x, e.y]; op([8]) }
                    cur = s.end; k += 1
                }
            }
        }
        op([14]); return out
    }
}

/// TrueType instructions in the vertical direction: crisp baselines, x-heights and crossbars; horizontal positions stay
/// untouched, which is what every current rasteriser (DirectWrite, FreeType, Chrome) honours.
final class TTAutoHinter {
    let c: Compiler, m: Master; var cvtVals: [[Double]] = []       // per master, default first index = def
    var zoneIdx: [(zone: Int, flat: Int, over: Int)] = []; var stemIdx: [(w: Double, i: Int)] = []; var stack = 32; let storage = 0, functions = 1
    let fpgm: [UInt8] = [0xB0, 0x00, 0x2C, 0x2D], def: Int        // one empty function keeps old rasterisers happy
    init(_ c: Compiler) {
        self.c = c; m = c.font.defaultMaster!; let ms = c.font.masters; def = ms.firstIndex { $0.id == c.font.defaultMaster!.id }!; cvtVals = ms.map { _ in [] }
        for (z, zn) in m.zones.enumerated() where abs(zn.size) > 0 { let a = cvtVals[0].count
            for (k, x) in ms.enumerated() { let q = x.zones.count == m.zones.count ? x.zones[z] : zn; cvtVals[k] += [q.pos.rounded(), (q.pos + q.size).rounded()] }; zoneIdx.append((z, a, a + 1)) }
        let st = m.hStems.isEmpty ? StemFinder.measure(c.font, master: m.id, vertical: false) : m.hStems
        for (i, w) in st.prefix(4).enumerated() { stemIdx.append((w, cvtVals[0].count)); for (k, x) in ms.enumerated() { var alt = w
                if x.hStems.count == m.hStems.count, !x.hStems.isEmpty { alt = x.hStems[i] } else if k != def { let o = StemFinder.measure(c.font, master: x.id, vertical: false); if i < o.count { alt = o[i] } }
                cvtVals[k].append(alt.rounded()) } }
    }
    private static func push(_ v: [Int]) -> [UInt8] {
        var out: [UInt8] = [], i = 0
        while i < v.count {
            let n = min(8, v.count - i), part = Array(v[i..<i + n]); i += n
            let small = part.allSatisfy { $0 >= 0 && $0 <= 255 }
            out.append(UInt8((small ? 0xB0 : 0xB8) + n - 1))
            for x in part { if !small { out.append(UInt8(truncatingIfNeeded: x >> 8)) }; out.append(UInt8(truncatingIfNeeded: x)) }
        }
        return out
    }
    var cvt: [UInt8] { var w = Writer(); for v in cvtVals[def] { w.i16(v) }; if w.count == 0 { w.u16(0) }; return w.b }
    func cvar() -> [UInt8]? {
        let n = cvtVals[def].count; guard n > 0 else { return nil }; var ts: [TupleVar.T] = []
        let cols = (0..<n).map { i in c.model.deltas(cvtVals.map { $0[i] }, rounded: true).map { Int($0) } }
        for s in 1..<c.model.supports.count { let d = cols.map { $0[s] }, p = d.indices.filter { d[$0] != 0 }; if !p.isEmpty { ts.append(.init(region: c.model.supports[s], points: p.count == n ? nil : p, deltas: [p.map { d[$0] }])) } }
        guard !ts.isEmpty else { return nil }
        var w = Writer(); w.u32(0x10000); w.bytes(TupleVar.pack(ts, axes: c.tags, shared: [:], headerOffset: 4)); return w.b
    }
    var prep: [UInt8] {
        var p: [UInt8] = []
        func emit(_ v: [Int], _ ops: UInt8...) { p += TTAutoHinter.push(v); p += ops }
        emit([511], 0x85); emit([4], 0x8D)      // SCANCTRL, SCANTYPE: dropout control always on
        // Below this size overshoots collapse onto the flat line, so o and x look equally tall.
        for z in zoneIdx {
            let over = max(1, abs(m.zones[z.zone].size)), limit = min(200, Int((c.font.upm * 0.6 / over).rounded()))
            p.append(0x4B); emit([limit], 0x50, 0x58); emit([z.over, z.flat], 0x45, 0x44, 0x59)   // if MPPEM < limit: cvt[over] = cvt[flat]
        }
        // Text sizes: lean towards a taller x-height.
        if let x = zoneIdx.first(where: { abs(m.zones[$0.zone].pos - m.xHeight) < 1 && m.zones[$0.zone].size > 0 }) {
            p.append(0x4B); emit([21], 0x50, 0x58)
            for i in [x.over, x.flat] { emit([i, i], 0x45); emit([10], 0x60, 0x44) }
            p.append(0x59)
        }
        return p
    }
    /// cvt index of the flat or overshoot edge when `y` lies in the zone.
    private func pick(_ z: (zone: Int, flat: Int, over: Int), _ y: Double) -> Int? {
        let a = m.zones[z.zone].pos, b = a + m.zones[z.zone].size
        guard y >= min(a, b) - 1, y <= max(a, b) + 1 else { return nil }
        return abs(y - a) <= abs(y - b) ? z.flat : z.over
    }
    func program(_ g: Compiler.G) -> [UInt8] {
        let d = c.def(g), pts = g.ttPts[d]; guard !pts.isEmpty else { return [] }
        let manual = g.layers[d].layer.ttHints; if !manual.isEmpty { return self.manual(g, manual, pts) }
        let e = StemFinder.edges(g.layers[d].paths.count == 0 ? [] : contours(g, pts), vertical: false), stems = StemFinder.stems(e, maxWidth: c.font.upm * 0.25)
        func on(_ x: StemFinder.Edge) -> [Int] { pts.indices.filter { g.tt.points[$0].on && abs(pts[$0].y - x.pos) < 0.6 && pts[$0].x >= x.lo - 1 && pts[$0].x <= x.hi + 1 } }
        func zone(_ x: StemFinder.Edge) -> Int? { for z in zoneIdx where x.up == (m.zones[z.zone].size < 0) { if let i = pick(z, x.pos) { return i } }; return nil }
        var out: [UInt8] = [0x00], touched: [Int: Double] = [:]; typealias S = TTAutoHinter     // SVTCA[y]
        func emit(_ v: [Int], _ op: UInt8) { out += S.push(v); out.append(op) }
        func miap(_ x: StemFinder.Edge, _ cv: Int) { for p in on(x) where touched[p] == nil { emit([p, cv], 0x3F); touched[p] = x.pos } }
        func width(_ a: StemFinder.Edge, _ b: StemFinder.Edge) { // a is placed: set b at a rounded distance
            guard let r = on(a).first(where: { touched[$0] != nil }) else { return }; let w = abs(a.pos - b.pos), t = on(b).filter { touched[$0] == nil }; guard let f = t.first else { return }
            emit([r], 0x10); if let s = stemIdx.min(by: { abs($0.w - w) < abs($1.w - w) }), abs(s.w - w) < max(6, w * 0.25) { emit([f, s.i], 0xED) } else { emit([f], 0xCD) }; touched[f] = b.pos; align(f, t.dropFirst(), b)
        }
        func align(_ r: Int, _ rest: ArraySlice<Int>, _ x: StemFinder.Edge) { if rest.isEmpty { return }; emit([r], 0x10); for p in rest { emit([p], 0xC0); touched[p] = x.pos } }
        for x in e { if let z = zone(x) { miap(x, z) } }
        for s in stems { let a = zone(s.lo) != nil, b = zone(s.hi) != nil; if a && !b { width(s.lo, s.hi) } else if b && !a { width(s.hi, s.lo) } }
        for s in stems.sorted(by: { $0.lo.pos < $1.lo.pos }) where zone(s.lo) == nil && zone(s.hi) == nil {
            guard let f = on(s.lo).first(where: { touched[$0] == nil }) else { continue }
            let lo = touched.filter { $0.value < s.lo.pos }.max { ($0.value, $1.key) < ($1.value, $0.key) }, hi = touched.filter { $0.value > s.hi.pos }.min { ($0.value, $0.key) < ($1.value, $1.key) }
            if let lo, let hi { emit([lo.key], 0x11); emit([hi.key], 0x12); emit([f], 0x39) }
            emit([f], 0x2F); touched[f] = s.lo.pos; align(f, on(s.lo).filter { touched[$0] == nil }[...], s.lo); width(s.lo, s.hi)
        }
        if touched.isEmpty { return [] }; return out + [0x30]
    }
    private func contours(_ g: Compiler.G, _ pts: [Pt]) -> [Path] { // back to drawing direction
        var o: [Path] = [], s = 0; for e in g.tt.ends { if var p = GlyfSource.Raw.contour((s...e).map { (pts[$0], g.tt.points[$0].on) }) { p.reverse(); o.append(p) }; s = e + 1 }; return o
    }
    private func manual(_ g: Compiler.G, _ h: [TTHint], _ pts: [Pt]) -> [UInt8] {
        typealias S = TTAutoHinter; let src = g.layers[c.def(g)].layer.paths
        func idx(_ r: String?) -> Int? { guard let f = r?.split(separator: ":").compactMap({ Int($0) }), f.count == 2, src.indices.contains(f[0]), src[f[0]].nodes.indices.contains(f[1]) else { return nil }; let q = src[f[0]].nodes[f[1]].pt; return pts.indices.filter { g.tt.points[$0].on }.min { pts[$0].dist(q) < pts[$1].dist(q) }.flatMap { pts[$0].dist(q) < 2 ? $0 : nil } }
        var out: [UInt8] = []
        func emit(_ v: [Int], _ op: UInt8) { out += S.push(v); out.append(op) }
        for hor in [false, true] { let l = h.filter { $0.horizontal == hor }; if l.isEmpty { continue }; out.append(hor ? 0x01 : 0x00)
            for x in l { guard let a = idx(x.a) else { c.warnings.append("“\(g.name)”: a TrueType hint points at a missing node."); continue }; let b = idx(x.b)
                switch x.kind {
                case .snap: let y = pts[a].y; if !hor, let z = zoneIdx.compactMap({ pick($0, y) }).first { emit([a, z], 0x3F) } else { emit([a], 0x2F) }
                case .stem: if let b { emit([a], 0x10); emit([b], 0xCD) }
                case .shift: if let b { emit([a], 0x10); emit([b], 0xC0) }
                case .interpolate: if let b, let k = idx(x.c) { emit([b], 0x11); emit([k], 0x12); emit([a], 0x39) }
                case .delta: let p = (x.ppem ?? 0) - 9, s = max(-8, min(8, x.steps ?? 0)); if (0..<48).contains(p), s != 0 { let ops: [UInt8] = [0x5D, 0x71, 0x72], arg = (p % 16) << 4 | (s < 0 ? s + 8 : s + 7); out += S.push([arg, a, 1]); out.append(ops[p / 16]) }
                } } ; out.append(hor ? 0x31 : 0x30) }
        return out
    }
}
