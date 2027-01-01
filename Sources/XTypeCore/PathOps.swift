import Foundation

public enum PathOps {
    // MARK: Clean-up
    public static func addExtremes(_ path: inout Path, inflections: Bool = false) {
        var k = 0
        while k < path.pieces.count {
            let s = path.pieces[k].seg
            let L = s.length
            let ts = (s.extrema() + (inflections ? s.inflections() : [])).sorted().filter { s.at($0).dist(s.start) > min(4, L * 0.1) && s.at($0).dist(s.end) > min(4, L * 0.1) }
            if let t = ts.first, let n = path.insertNode(piece: k, t: t) {
                snapExtremum(&path, n)
            }
            k += 1
        }
    }
    /// Makes handles at an extremum exactly horizontal/vertical.
    static func snapExtremum(_ p: inout Path, _ i: Int) {
        let n = p.nodes.count, a = (i + n - 1) % n, b = (i + 1) % n
        guard p.nodes[a].isOff, p.nodes[b].isOff else { return }
        let d = p.nodes[b].pt - p.nodes[a].pt
        if abs(d.x) < abs(d.y) * 0.02 { p.nodes[a].x = p.nodes[i].x; p.nodes[b].x = p.nodes[i].x }
        if abs(d.y) < abs(d.x) * 0.02 { p.nodes[a].y = p.nodes[i].y; p.nodes[b].y = p.nodes[i].y }
    }
    /// Outer contours counter-clockwise, counters clockwise, ordered outside-in, lowest-left start nodes.
    public static func correctDirection(_ paths: [Path], reorder: Bool = true) -> [Path] {
        var out = paths
        for i in out.indices where out[i].closed {
            guard let s = out[i].segs.first else { continue }
            let probe = s.at(0.5)
            let depth = paths.indices.filter { $0 != i && paths[$0].closed && abs(paths[$0].area) > abs(paths[i].area) && Boolean.contains([paths[$0]], probe) }.count
            if (out[i].area > 0) != (depth % 2 == 0) { out[i].reverse() }
            if reorder, let k = out[i].nodes.indices.filter({ !out[i].nodes[$0].isOff }).min(by: {
                let a = out[i].nodes[$0], b = out[i].nodes[$1]; return (a.y, a.x) < (b.y, b.x) }) { out[i].setStart(k) }
        }
        if reorder && !out.contains(where: { $0.fill != nil || !$0.closed }) {
            out.sort { let a = $0.bounds, b = $1.bounds; return (a.x0 + a.y0, -a.width) < (b.x0 + b.y0, -b.width) }
        }
        return out
    }
    public static func round(_ paths: [Path], grid: Double) -> [Path] {
        guard grid > 0 else { return paths }
        return paths.map { var p = $0; for i in p.nodes.indices { p.nodes[i].pt = p.nodes[i].pt.rounded(grid) }; return p }
    }
    /// Removes doubled nodes, zero-length segments, retracted handle pairs and superfluous points on straight lines.
    public static func tidy(_ path: Path) -> Path {
        var segs: [Seg] = []
        for s in path.segs {
            if s.start.dist(s.end) < 0.01 && s.length < 0.5 { continue }
            var s = s
            if s.n == 4 {
                let d = s.end - s.start, l = max(d.length, 1e-9)
                let off = max(abs((s.p1 - s.p0).cross(d)), abs((s.p2 - s.p0).cross(d))) / l
                let inside = [s.p1, s.p2].allSatisfy { let k = ($0 - s.p0).dot(d) / (l * l); return k > -0.01 && k < 1.01 }
                if off < 0.25 && inside { s = Seg(s.p0, s.p3) }
            }
            if let last = segs.last, last.end.dist(s.start) > 1e-9 { s.start = last.end }
            if let last = segs.last, last.isLine, s.isLine, abs(last.tangent(0).cross(s.tangent(0))) < 0.002, last.tangent(0).dot(s.tangent(0)) > 0 {
                segs[segs.count - 1] = Seg(last.start, s.end); continue
            }
            segs.append(s)
        }
        if path.closed, segs.count > 2, let f = segs.first, let l = segs.last {
            if l.end.dist(f.start) > 1e-9 { segs[segs.count - 1].end = f.start }
            if l.isLine, f.isLine, abs(l.tangent(0).cross(f.tangent(0))) < 0.002, l.tangent(0).dot(f.tangent(0)) > 0 { segs[0] = Seg(l.start, f.end); segs.removeLast() }
        }
        guard segs.count > (path.closed ? 1 : 0) else { return path }
        var p = Path(segs: segs, closed: path.closed)
        p.stroke = path.stroke; p.fill = path.fill; p.gradient = path.gradient
        copyAttributes(from: path, to: &p)
        return p
    }
    static func copyAttributes(from a: Path, to b: inout Path) {
        for i in b.nodes.indices where !b.nodes[i].isOff {
            if let n = a.nodes.first(where: { !$0.isOff && $0.pt.dist(b.nodes[i].pt) < 0.01 }) {
                b.nodes[i].radius = n.radius; b.nodes[i].width = n.width; b.nodes[i].name = n.name
                if n.smooth { b.nodes[i].smooth = true }
            }
        }
    }
    /// Re-fits smooth runs with as few curves as the tolerance allows. Corners and extremes are kept.
    public static func simplify(_ path: Path, tolerance: Double = 1, keepExtremes: Bool = true) -> Path {
        let segs = path.segs
        guard segs.count > 1 else { return path }
        func corner(_ a: Seg, _ b: Seg) -> Bool { a.tangent(1).dot(b.tangent(0)) < 0.985 || a.isLine && a.length > 20 || b.isLine && b.length > 20 }
        var start = 0
        if path.closed { start = segs.indices.first { corner(segs[($0 + segs.count - 1) % segs.count], segs[$0]) } ?? 0 }
        let ring = Array(segs[start...] + segs[..<start])
        var runs: [[Seg]] = []
        for s in ring { if let l = runs.last?.last, !corner(l, s) { runs[runs.count - 1].append(s) } else { runs.append([s]) } }
        var out: [Seg] = []
        for run in runs {
            if run.count == 1 { out.append(run[0]); continue }
            var pts: [Pt] = [run[0].start]
            for s in run { let n = max(4, Int(s.length / 8)); for i in 1...n { pts.append(s.at(Double(i) / Double(n))) } }
            out += fitCurve(pts, error: tolerance, startTangent: run.first!.tangent(0), endTangent: run.last!.tangent(1))
        }
        if out.count >= segs.count { return path }
        var p = Path(segs: out, closed: path.closed)
        if keepExtremes { addExtremes(&p) }
        p.stroke = path.stroke; p.fill = path.fill; p.gradient = path.gradient
        return p
    }

    // MARK: Curve quality
    /// Equalises handle tension of one curve while keeping its area ("balance", Tunni).
    public static func balance(_ s: Seg) -> Seg {
        guard s.n == 4, let x = handleCrossing(s) else { return s }
        let a = s.p1.dist(s.p0) / max(x.dist(s.p0), 1e-9), b = s.p2.dist(s.p3) / max(x.dist(s.p3), 1e-9), t = min(1, (a + b) / 2)
        return Seg(s.p0, s.p0.lerp(x, t), s.p3.lerp(x, t), s.p3)
    }
    /// Handle tension in percent of the way to the tangent crossing.
    public static func tension(_ s: Seg) -> (Double, Double)? {
        guard s.n == 4, let x = handleCrossing(s) else { return nil }
        return (s.p1.dist(s.p0) / max(x.dist(s.p0), 1e-9), s.p2.dist(s.p3) / max(x.dist(s.p3), 1e-9))
    }
    public static func withTension(_ s: Seg, _ a: Double, _ b: Double) -> Seg {
        guard s.n == 4, let x = handleCrossing(s) else { return s }
        return Seg(s.p0, s.p0.lerp(x, a), s.p3.lerp(x, b), s.p3)
    }
    static func handleCrossing(_ s: Seg) -> Pt? {
        let d = s.p1 - s.p0, e = s.p2 - s.p3, k = d.cross(e)
        guard abs(k) > 1e-6 * max(1, d.length * e.length), d.length > 1e-6, e.length > 1e-6 else { return nil }
        let w = s.p3 - s.p0, t = w.cross(e) / k, u = w.cross(d) / k
        return t > 0 && u > 0 ? s.p0 + d * t : nil
    }
    /// Moves smooth nodes along their own handles until curvature matches on both sides (G2). Handles stay put.
    public static func harmonize(_ path: inout Path, only: Set<Int>? = nil) {
        let ps = path.pieces
        for (k, a) in ps.enumerated() where path.closed || k + 1 < ps.count {
            let b = ps[(k + 1) % ps.count], i = a.to
            guard only?.contains(i) ?? true, path.nodes[i].smooth, a.seg.n == 4, b.seg.n == 4, a.offs.count == 2, b.offs.count == 2 else { continue }
            let p1 = a.seg.p1, p2 = a.seg.p2, q1 = b.seg.p1, q2 = b.seg.p2, axis = q1 - p2, L = axis.length
            guard L > 1e-6 else { continue }
            // End curvature of a cubic = 2/3 · (distance of far handle from tangent) / (near handle length)²
            let h0 = abs((p1 - p2).cross(axis)) / L, h1 = abs((q2 - q1).cross(axis)) / L
            guard (p1 - p2).cross(axis) * (q2 - q1).cross(axis) > 0, h0 > 1e-6, h1 > 1e-6 else { continue }
            let r = (h0 / h1).squareRoot()      // near handle lengths must be in this ratio
            path.nodes[i].pt = p2 + axis * (r / (1 + r))
        }
    }
    /// Curvature jump at a smooth node, as relative difference 0…1.
    public static func curvatureJump(_ a: Seg, _ b: Seg) -> Double {
        let x = a.curvature(1), y = b.curvature(0), m = max(abs(x), abs(y))
        return m < 1e-9 ? 0 : abs(x - y) / m
    }

    // MARK: Live corners and strokes
    /// Replaces sharp corners by curves. Each corner always yields the same structure, so masters stay compatible.
    public static func roundCorners(_ path: Path, radius: ((Int, Node) -> Double)? = nil) -> Path {
        let ps = path.pieces
        guard ps.count > 1 else { return path }
        let rad: (Int) -> Double = { i in radius?(i, path.nodes[i]) ?? path.nodes[i].radius }
        guard ps.contains(where: { rad($0.from) > 0 || rad($0.to) > 0 }) else { return path }
        var cut: [(Double, Double)] = ps.map { _ in (0, 1) }
        // How far along each segment the rounding starts
        for (k, p) in ps.enumerated() {
            let L = p.seg.length
            let hasPrev = path.closed || k > 0, hasNext = path.closed || k + 1 < ps.count
            let r0 = hasPrev ? rad(p.from) : 0, r1 = hasNext ? rad(p.to) : 0
            func reach(_ r: Double, _ a: Seg, _ b: Seg) -> Double {
                guard r > 0 else { return 0 }
                let c = max(-1, min(1, a.tangent(1).dot(b.tangent(0)))), turn = acos(c)
                return turn < 0.02 ? 0 : r * tan(min(turn, 3.0) / 2)
            }
            var d0 = hasPrev ? reach(r0, ps[(k + ps.count - 1) % ps.count].seg, p.seg) : 0
            var d1 = hasNext ? reach(r1, p.seg, ps[(k + 1) % ps.count].seg) : 0
            let sum = d0 + d1
            if sum > L * 0.98, sum > 0 { d0 *= L * 0.98 / sum; d1 *= L * 0.98 / sum }
            cut[k] = (paramAt(p.seg, length: d0), paramAt(p.seg, length: L - d1))
        }
        var out: [Seg] = []
        for (k, p) in ps.enumerated() {
            let (a, b) = cut[k]
            out.append(a > 0 || b < 1 ? p.seg.sub(a, b) : p.seg)
            guard path.closed || k + 1 < ps.count, rad(p.to) > 0 else { continue }
            let next = ps[(k + 1) % ps.count].seg, n0 = cut[(k + 1) % ps.count].0
            let s = out.last!.end, e = next.at(n0)
            if s.dist(e) < 1e-6 { continue }
            let t0 = p.seg.tangent(b), t1 = next.tangent(n0)
            let turn = acos(max(-1, min(1, t0.dot(t1)))), chord = s.dist(e)
            // Circular-arc handles for the given turn
            let h = turn < 1e-3 ? chord / 3 : chord / (2 * sin(turn / 2)) * (4 / 3) * tan(turn / 4)
            out.append(Seg(s, s + t0 * h, e - t1 * h, e))
        }
        var r = Path(segs: out, closed: path.closed)
        r.fill = path.fill; r.gradient = path.gradient; r.stroke = path.stroke
        return r
    }
    static func paramAt(_ s: Seg, length target: Double) -> Double {
        if target <= 0 { return 0 }
        let L = s.length; if target >= L { return 1 }
        if s.isLine { return target / L }
        var lo = 0.0, hi = 1.0
        for _ in 0..<30 { let m = (lo + hi) / 2; if s.sub(0, m).length < target { lo = m } else { hi = m } }
        return (lo + hi) / 2
    }

    /// Outline of a live stroke. One curve in gives one curve per side, so variable fonts keep working.
    public static func expandStroke(_ path: Path) -> [Path] {
        guard let st = path.stroke else { return [path] }
        let ps = path.pieces
        guard !ps.isEmpty else { return [] }
        func half(_ node: Int, _ dir: Pt) -> (Double, Double) {
            var w = path.nodes[node].width ?? st.width
            if st.contrast > 0 {
                let a = dir.angle - st.angle * .pi / 180
                let thin = 1 - st.contrast
                w *= ((sin(a) * sin(a)) + (cos(a) * cos(a)) * thin * thin).squareRoot()
            }
            return (w * st.position, w * (1 - st.position))
        }
        func side(_ left: Bool) -> [Seg] {
            var out: [Seg] = []
            for (k, p) in ps.enumerated() {
                let a = half(p.from, p.seg.tangent(0)), b = half(p.to, p.seg.tangent(1))
                let s = left ? offsetSegment(p.seg, a.0, b.0) : offsetSegment(p.seg, -a.1, -b.1)
                if k > 0 { join(&out, s, corner: ps[k - 1].seg.end, prev: ps[k - 1].seg, next: p.seg) }
                out.append(s)
            }
            if path.closed, let f = out.first {
                join(&out, f, corner: ps[0].seg.start, prev: ps.last!.seg, next: ps[0].seg)
                if let l = out.last { out[0].start = l.end }
            }
            return out
        }
        func join(_ out: inout [Seg], _ s: Seg, corner: Pt, prev: Seg, next: Seg) {
            guard let l = out.last else { return }
            if l.end.dist(s.start) < 1e-6 { return }
            let t0 = prev.tangent(1), t1 = next.tangent(0)
            if t0.dot(t1) > 0.9995 { out.append(Seg(l.end, s.start)); return }
            let k = t0.cross(t1), w = s.start - l.end
            let u = abs(k) < 1e-9 ? 0 : w.cross(t1) / k
            // Mitre on the outside (limit 4), straight link through the corner on the inside.
            let mitre = u > 0 && u < 4 * max(l.end.dist(corner), 1) ? l.end + t0 * u : (u > 0 ? l.end.lerp(s.start, 0.5) : corner)
            out.append(Seg(l.end, mitre)); out.append(Seg(mitre, s.start))
        }
        func finish(_ segs: [Seg]) -> Path { var p = Path(segs: segs); p.fill = path.fill; p.gradient = path.gradient; return p }
        let l = side(true), r = side(false)
        if path.closed {
            let outer = finish(l.reversed().map(\.reversed)), inner = finish(r)
            // Right side is the outside for counter-clockwise paths.
            return [inner, outer]
        }
        func cap(_ a: Pt, _ b: Pt, _ dir: Pt) -> [Seg] {
            let w = a.dist(b) / 2
            switch st.cap {
            case .butt: return [Seg(a, b)]
            case .square: return [Seg(a, a + dir * w), Seg(a + dir * w, b + dir * w), Seg(b + dir * w, b)]
            case .round:
                let k = 0.5522847498, m = a.lerp(b, 0.5) + dir * w, v = (b - a).unit
                return [Seg(a, a + dir * (w * k), m - v * (w * k), m), Seg(m, m + v * (w * k), b + dir * (w * k), b)]
            }
        }
        let rs = r, ls = l.reversed().map(\.reversed)
        let end = cap(rs.last!.end, ls.first!.start, ps.last!.seg.tangent(1))
        let start = cap(ls.last!.end, rs.first!.start, -ps.first!.seg.tangent(0))
        return [finish(rs + end + ls + start)]
    }

    /// Live corners and strokes turned into plain outlines.
    public static func expandLive(_ paths: [Path]) -> [Path] {
        paths.flatMap { p -> [Path] in
            var q = p
            if p.nodes.contains(where: { $0.radius > 0 }) { q = roundCorners(p) }
            return q.stroke != nil ? expandStroke(q) : [q]
        }
    }

    // MARK: Filters
    /// Grows (positive) or shrinks outlines. Node structure is unchanged.
    public static func offset(_ path: Path, dx: Double, dy: Double) -> Path {
        guard path.closed else { return path }
        let ps = path.pieces
        guard ps.count > 1 else { return path }
        let sx = dx == 0 ? 1e-6 : dx, sy = dy == 0 ? 1e-6 : dy
        // Work in a space where the offset is uniform, then scale back.
        let k = Affine.scale(1, sx / sy), inv = Affine.scale(1, sy / sx)
        let src = ps.map { $0.seg.transformed(k) }
        var segs = src.map { offsetSegment($0, -sx, -sx) }     // outside is on the right of a CCW contour
        for i in segs.indices {
            let j = (i + 1) % segs.count, t0 = src[i].tangent(1), t1 = src[j].tangent(0), c = t0.cross(t1)
            var v = segs[i].end.lerp(segs[j].start, 0.5)
            if abs(c) > 0.02 {
                let u = (segs[j].start - segs[i].end).cross(t1) / c
                let m = segs[i].end + t0 * u
                if m.dist(src[i].end) < abs(sx) * 4 { v = m }
            }
            let da = v - segs[i].end, db = v - segs[j].start
            if segs[i].n == 4 { segs[i].p2 += da }; segs[i].end = v
            if segs[j].n == 4 { segs[j].p1 += db }; segs[j].start = v
        }
        var out = path
        for (i, p) in ps.enumerated() {
            let s = segs[i].transformed(inv)
            out.nodes[p.from].pt = s.start
            if p.offs.count == 2 && s.n == 4 { out.nodes[p.offs[0]].pt = s.p1; out.nodes[p.offs[1]].pt = s.p2 }
            else if p.offs.count == 1, s.n == 4 { out.nodes[p.offs[0]].pt = (s.p1 * 3 - s.p0 + s.p2 * 3 - s.p3) * 0.25 }
        }
        return out
    }
    /// Slants with optional curve correction so round stems do not look pinched ("cursivy").
    public static func slant(_ paths: [Path], angle: Double, pivotY: Double, correctCurves: Bool) -> [Path] {
        let m = Affine.skew(xDegrees: angle).around(Pt(0, pivotY))
        return paths.map { p in
            var q = p; q.transform(m)
            guard correctCurves, p.closed else { return q }
            // Extremes drift when sheared; re-seat them on the true extreme of the slanted curve.
            addExtremes(&q)
            let keep = Set(p.nodes.filter { !$0.isOff && !$0.smooth }.map { m.apply($0.pt) })
            for i in q.nodes.indices.reversed() where i < q.nodes.count && !q.nodes[i].isOff && q.nodes[i].smooth && !keep.contains(q.nodes[i].pt) {
                let n = q.nodes.count, a = q.nodes[(i + n - 1) % n], b = q.nodes[(i + 1) % n]
                guard a.isOff, b.isOff, n > 9 else { continue }
                let d = (b.pt - a.pt).unit
                if min(abs(d.x), abs(d.y)) > 0.05 { q.removeNode(i) }
            }
            q.markSmooth(); return q
        }
    }
    public static func roughen(_ path: Path, segment: Double, dx: Double, dy: Double, seed: UInt64) -> Path {
        var rng = SplitMix(seed), pts: [Node] = []
        for s in path.segs {
            let n = max(1, Int(s.length / max(segment, 2)))
            for i in 0..<n { let p = s.at(Double(i) / Double(n)); pts.append(Node(p.x + (rng.unit() * 2 - 1) * dx, p.y + (rng.unit() * 2 - 1) * dy)) }
        }
        var q = Path(pts, closed: path.closed); q.fill = path.fill; return q
    }
    public static func extrude(_ paths: [Path], dx: Double, dy: Double, keepFront: Bool = true) -> [Path] {
        var parts: [Path] = []
        let d = Pt(dx, dy)
        for s in paths.filter(\.closed).flatMap(\.segs) {
            // Split where the curve runs parallel to the extrusion so every swept patch is simple.
            var ts = [0.0]
            if !s.isLine { for i in 1..<32 { let a = s.d1(Double(i - 1) / 32).cross(d), b = s.d1(Double(i) / 32).cross(d); if a * b < 0 { ts.append((Double(i) - 0.5) / 32) } } }
            ts.append(1)
            for (a, b) in zip(ts, ts.dropFirst()) {
                let q = s.sub(a, b), back = q.transformed(.translate(dx, dy)).reversed
                var p = Path(segs: [q, Seg(q.end, back.start), back, Seg(back.end, q.start)]); if p.area < 0 { p.reverse() }
                if abs(p.area) > 0.5 { parts.append(p) }
            }
        }
        let body = Boolean.apply(.union, paths + parts + paths.map { var p = $0; p.transform(.translate(dx, dy)); return p }, [])
        return keepFront ? body : Boolean.apply(.subtract, body, paths)
    }
    public static func hatch(_ paths: [Path], angle: Double, step: Double, width: Double) -> [Path] {
        let b = paths.reduce(Rect.null) { $0.union($1.bounds) }; guard !b.isNull, step > 1 else { return paths }
        let R = (b.width + b.height), c = b.center, rot = Affine.rotate(degrees: angle).then(.translate(c.x, c.y))
        var bars: [Path] = [], y = -(R / step).rounded(.up) * step
        while y <= R { var p = Path([Node(-R, y - width / 2), Node(R, y - width / 2), Node(R, y + width / 2), Node(-R, y + width / 2)]); p.transform(rot); bars.append(p); y += step }
        return Boolean.apply(.intersect, paths, bars)
    }

    // MARK: Cubic → quadratic
    /// Approximates the same segment in every master with the same number of quadratics.
    public static func toQuadratics(_ segs: [Seg], tolerance: Double) -> [[Pt]]? {
        for n in 1...16 {
            var all: [[Pt]] = [], ok = true
            for s in segs {
                guard let q = quadSpline(s.cubic, n), splineError(s.cubic, q) <= tolerance else { ok = false; break }
                all.append(q)
            }
            if ok { return all }
        }
        return segs.compactMap { quadSpline($0.cubic, 16) }
    }
    /// Off-curve points of an n-piece TrueType spline (on-curves between them are implied).
    static func quadSpline(_ s: Seg, _ n: Int) -> [Pt]? {
        if n == 1 {
            if let x = handleCrossing(s) { return [x] }
            return [(s.p1 + s.p2) * 0.5]
        }
        var out: [Pt] = []
        for i in 0..<n {
            let q = s.sub(Double(i) / Double(n), Double(i + 1) / Double(n))
            if i == 0 { out.append(q.p0 + (q.p1 - q.p0) * 1.5) }
            else if i == n - 1 { out.append(q.p3 + (q.p2 - q.p3) * 1.5) }
            else { out.append((q.p1 * 3 + q.p2 * 3 - q.p0 - q.p3) * 0.25) }
        }
        return out
    }
    static func splineError(_ s: Seg, _ off: [Pt]) -> Double {
        var worst = 0.0, a = s.p0
        for (i, c) in off.enumerated() {
            let e = i + 1 < off.count ? c.lerp(off[i + 1], 0.5) : s.p3, q = Seg(a, c, e); a = e
            for k in [0.25, 0.5, 0.75, 1] {
                let t = (Double(i) + k) / Double(off.count)
                // Same-parameter distance bounds the true distance from above; refine only when it matters.
                var d = q.at(k).dist(s.at(t))
                if d > worst { d = min(d, s.nearest(q.at(k)).dist) }
                worst = max(worst, d)
            }
        }
        return worst
    }
    public static func quadraticPath(_ path: Path, tolerance: Double = 1) -> Path {
        var out: [Node] = []
        let ps = path.pieces; guard let f = ps.first else { return path }
        out.append(path.nodes[f.from])
        for (k, p) in ps.enumerated() {
            var end = path.nodes[p.to]
            if p.seg.n == 4, let q = toQuadratics([p.seg], tolerance: tolerance)?.first { out += q.map { Node($0, .off) }; end.type = .quad }
            else if p.seg.n == 3 { out.append(Node(p.seg.p1, .off)); end = Node(p.seg.end, .quad, smooth: end.smooth) }
            if path.closed && k == ps.count - 1 { out[0].type = end.type } else { out.append(end) }
        }
        var q = path; q.nodes = out; return q
    }
    public static func cubicPath(_ path: Path) -> Path {
        var p = Path(segs: path.segs.map { $0.n == 3 ? $0.cubic : $0 }, closed: path.closed)
        p.fill = path.fill; p.gradient = path.gradient; p.stroke = path.stroke; return p
    }
}

/// Small deterministic generator so filters give the same result every time.
public extension PathOps {
    /// Cuts the closed contours crossed by the line a–b into separate shapes.
    static func knife(_ paths: [Path], _ a: Pt, _ b: Pt) -> [Path] {
        guard a.dist(b) > 1 else { return paths }; let cut = Seg(a, b)
        let hit = paths.indices.filter { i in paths[i].closed && paths[i].stroke == nil && paths[i].segs.reduce(0) { $0 + intersections($1, cut).count } >= 2 }; guard !hit.isEmpty else { return paths }
        let group = hit.map { paths[$0] }, d = (b - a).unit, n = d.left, far = 20000.0, mid = a.lerp(b, 0.5)
        func half(_ s: Double) -> Path { var p = Path([mid - d * far, mid + d * far, mid + d * far + n * (far * s), mid - d * far + n * (far * s)].map { Node($0) }); if p.area < 0 { p.reverse() }; return p }
        let parts = Boolean.apply(.intersect, group, [half(1)]) + Boolean.apply(.intersect, group, [half(-1)])
        return paths.indices.filter { !hit.contains($0) }.map { paths[$0] } + parts
    }
}

public struct SplitMix: Sendable {
    var s: UInt64
    public init(_ seed: UInt64) { s = seed }
    public mutating func next() -> UInt64 {
        s &+= 0x9E3779B97F4A7C15; var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31)
    }
    public mutating func unit() -> Double { Double(next() >> 11) / 9007199254740992 }
}
