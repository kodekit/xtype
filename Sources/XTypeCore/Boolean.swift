import Foundation

public enum BoolOp: String, Sendable, CaseIterable { case union, subtract, intersect, exclude }

/// Curve-preserving Boolean operations. Every curve is cut at real intersections only; surviving neighbours
/// from the same original curve are merged again, so untouched curves come back node for node.
public enum Boolean {
    public static func removeOverlap(_ paths: [Path]) -> [Path] { apply(.union, paths, []) }

    public static func apply(_ op: BoolOp, _ a: [Path], _ b: [Path]) -> [Path] {
        let open = (a + b).filter { !$0.closed }
        // Degenerate input (hairline backtracks, near-coincident curves) can leave a contour unclosed at one
        // tolerance. Try others, and as a last resort hand back the input rather than lose a shape.
        for k in [1.0, 10, 0.2, 40] { let (out, complete) = run(op, a, b, k); if complete { return out + open } }
        return op == .union ? a + b : a
    }

    struct Item { var seg: Seg; var set: Int; var orig: Int; var t0: Double; var t1: Double; var box: Rect }

    static func run(_ op: BoolOp, _ a: [Path], _ b: [Path], _ k: Double) -> ([Path], Bool) {
        var origs: [Seg] = [], mono: [Item] = []
        for (set, group) in [a, b].enumerated() {
            for p in group where p.closed {
                for s in p.segs where !(s.isLine && s.p0.dist(s.p1) < 1e-9) {
                    let id = origs.count; origs.append(s)
                    // x/y-monotone, inflection-free parts cannot self-intersect and make winding tests exact.
                    var ts = [0.0] + (s.extrema() + s.inflections()).sorted() + [1.0]
                    ts = ts.reduce(into: []) { r, t in if r.last.map({ t - $0 > 1e-6 }) ?? true { r.append(t) } else if t == 1 { r[r.count - 1] = 1 } }
                    for (t0, t1) in zip(ts, ts.dropFirst()) {
                        let q = s.sub(t0, t1); mono.append(Item(seg: q, set: set, orig: id, t0: t0, t1: t1, box: q.controlBounds))
                    }
                }
            }
        }
        guard !mono.isEmpty else { return ([], true) }

        // 1. cut at intersections (sweep over x keeps this near-linear for real glyphs)
        var cuts = Array(repeating: [Double](), count: mono.count)
        let order = mono.indices.sorted { mono[$0].box.x0 < mono[$1].box.x0 }
        var active: [Int] = []
        for i in order {
            active.removeAll { mono[$0].box.x1 < mono[i].box.x0 - 1e-3 * k }
            for j in active where mono[i].box.intersects(mono[j].box, pad: 1e-3 * k) {
                for (t, u) in intersections(mono[i].seg, mono[j].seg, tol: 1e-3 * k) { cuts[i].append(t); cuts[j].append(u) }
            }
            active.append(i)
        }
        var items: [Item] = []
        for (i, m) in mono.enumerated() {
            var ts = [0.0]
            for t in cuts[i].sorted() where t > 0 && t < 1 && m.seg.at(t).dist(m.seg.at(ts.last!)) > 2e-3 * k && m.seg.at(t).dist(m.seg.end) > 2e-3 * k { ts.append(t) }
            ts.append(1)
            for (t0, t1) in zip(ts, ts.dropFirst()) {
                let q = m.seg.sub(t0, t1), span = m.t1 - m.t0
                items.append(Item(seg: q, set: m.set, orig: m.orig, t0: m.t0 + span * t0, t1: m.t0 + span * t1, box: q.controlBounds))
            }
        }

        // 2. snap end points to shared vertices
        let snap = 5e-3 * k
        var grid: [Int64: [Int]] = [:], verts: [Pt] = []
        func key(_ x: Int64, _ y: Int64) -> Int64 { x &* 1_000_003 &+ y }
        func vertex(_ p: Pt) -> Int {
            let gx = Int64((p.x / snap / 2).rounded(.down)), gy = Int64((p.y / snap / 2).rounded(.down))
            for dx in -1...1 { for dy in -1...1 { for v in grid[key(gx + Int64(dx), gy + Int64(dy))] ?? [] where verts[v].dist(p) < snap { return v } } }
            verts.append(p); grid[key(gx, gy), default: []].append(verts.count - 1); return verts.count - 1
        }
        struct Edge { var item: Item; var a: Int; var b: Int }
        var edges: [Edge] = []
        for var it in items {
            let u = vertex(it.seg.start), v = vertex(it.seg.end)
            if u == v && it.seg.length < 10 * snap { continue }
            it.seg.start = verts[u]; it.seg.end = verts[v]; it.box = it.seg.controlBounds
            edges.append(Edge(item: it, a: u, b: v))
        }

        // 3. winding numbers on both sides; y-monotone edges make each test a single root find
        func winding(_ p: Pt) -> (Int, Int) {
            var w = (0, 0)
            for e in edges {
                let s = e.item.seg, y0 = s.start.y, y1 = s.end.y
                guard (y0 <= p.y) != (y1 <= p.y), e.item.box.x1 >= p.x else { continue }
                var right = e.item.box.x0 > p.x
                if !right {
                    var lo = 0.0, hi = 1.0
                    if s.isLine { lo = (p.y - y0) / (y1 - y0) } else {
                        for _ in 0..<48 { let m = (lo + hi) / 2; if (s.at(m).y <= p.y) == (y0 <= p.y) { lo = m } else { hi = m } }
                    }
                    right = s.at(lo).x > p.x
                }
                if right { let d = y1 > y0 ? 1 : -1; if e.item.set == 0 { w.0 += d } else { w.1 += d } }
            }
            return w
        }
        func inside(_ w: (Int, Int)) -> Bool {
            switch op {
            case .union: return w.0 != 0 || w.1 != 0
            case .subtract: return w.0 != 0 && w.1 == 0
            case .intersect: return w.0 != 0 && w.1 != 0
            case .exclude: return (w.0 != 0) != (w.1 != 0)
            }
        }
        var kept: [Edge] = [], seen: [Int64: [Int]] = [:]
        for e in edges {
            // Sample where the edge is clearly away from horizontal so the offset changes sides cleanly.
            let s = e.item.seg, n = s.tangent(0.47).left, m = s.at(0.47)
            let d = min(8e-3 * k, max(1e-4, s.length * 0.02))
            let l = inside(winding(m + n * d)), r = inside(winding(m - n * d))
            guard l != r else { continue }
            var k = e
            if !l { k.item.seg = s.reversed; swap(&k.a, &k.b); swap(&k.item.t0, &k.item.t1) }
            let h = key(Int64(k.a), Int64(k.b)), mid = k.item.seg.at(0.5)
            if let dup = seen[h], dup.contains(where: { kept[$0].item.seg.at(0.5).dist(mid) < 0.02 || coincident(kept[$0].item.seg, k.item.seg, 0.02) }) { continue }
            seen[h, default: []].append(kept.count); kept.append(k)
        }

        // 4. stitch; at shared vertices turn so that separate shapes stay separate
        var from: [Int: [Int]] = [:]
        for (i, e) in kept.enumerated() { from[e.a, default: []].append(i) }
        var used = Array(repeating: false, count: kept.count), result: [Path] = [], lost = 0.0
        for s in kept.indices where !used[s] {
            var chain = [s]; used[s] = true
            while kept[chain.last!].b != kept[s].a {
                let cur = kept[chain.last!]
                let back = -cur.item.seg.tangent(1)
                let options = (from[cur.b] ?? []).filter { !used[$0] }
                guard let next = options.min(by: { turn(back, kept[$0].item.seg) < turn(back, kept[$1].item.seg) }) else { break }
                used[next] = true; chain.append(next)
            }
            guard kept[chain.last!].b == kept[s].a else { lost += chain.reduce(0) { $0 + kept[$1].item.seg.length }; continue }
            result.append(contentsOf: build(chain.map { kept[$0].item }, origs))
        }
        return (result.filter { abs($0.area) > 0.5 }, lost < 0.5)
    }

    /// Clockwise angle from `back` to the start of `s`.
    private static func turn(_ back: Pt, _ s: Seg) -> Double {
        let t = s.at(0.02) - s.start
        var a = atan2(back.cross(t.unit), back.dot(t.unit)); if a >= -1e-9 { a -= 2 * .pi }
        return -a
    }

    private static func build(_ chain: [Item], _ origs: [Seg]) -> [Path] {
        // Merge consecutive pieces of the same source curve back into one exact sub-curve.
        var runs: [Item] = []
        func joins(_ a: Item, _ b: Item) -> Bool {
            a.orig == b.orig && abs(a.t1 - b.t0) < 1e-3 && (a.t1 > a.t0) == (b.t1 > b.t0)
        }
        func merge(_ a: Item, _ b: Item) -> Item {
            var m = a; m.t1 = b.t1
            var s = origs[a.orig].sub(m.t0, m.t1)
            s.start = a.seg.start; s.end = b.seg.end; m.seg = s; return m
        }
        for it in chain { if let l = runs.last, joins(l, it) { runs[runs.count - 1] = merge(l, it) } else { runs.append(it) } }
        while runs.count > 2, joins(runs.last!, runs[0]) { runs[0] = merge(runs.removeLast(), runs[0]) }
        // Collinear neighbours become one line.
        var segs = runs.map(\.seg), i = 0
        while segs.count > 3, i < segs.count {
            let j = (i + 1) % segs.count
            if segs[i].isLine, segs[j].isLine, abs(segs[i].tangent(0).cross(segs[j].tangent(0))) * min(segs[i].length, segs[j].length) < 5e-3, segs[i].tangent(0).dot(segs[j].tangent(0)) > 0 {
                segs[i] = Seg(segs[i].start, segs[j].end); segs.remove(at: j); if j < i { i -= 1 }
            } else { i += 1 }
        }
        return segs.isEmpty ? [] : [Path(segs: segs)]
    }

    /// Even/odd-safe point test on closed contours, nonzero rule.
    public static func contains(_ paths: [Path], _ p: Pt) -> Bool {
        var w = 0
        for path in paths where path.closed { for s in path.segs { w += crossing(s, p) } }
        return w != 0
    }
    static func crossing(_ s: Seg, _ p: Pt) -> Int {
        let b = s.controlBounds
        guard b.y0 <= p.y, b.y1 > p.y, b.x1 >= p.x else { return 0 }
        var w = 0, t0 = 0.0
        for t1 in s.extrema(x: false) + [1] {
            let q = s.sub(t0, t1), y0 = q.start.y, y1 = q.end.y; t0 = t1
            guard (y0 <= p.y) != (y1 <= p.y) else { continue }
            var lo = 0.0, hi = 1.0
            for _ in 0..<40 { let m = (lo + hi) / 2; if (q.at(m).y <= p.y) == (y0 <= p.y) { lo = m } else { hi = m } }
            if q.at(lo).x > p.x { w += y1 > y0 ? 1 : -1 }
        }
        return w
    }
}
