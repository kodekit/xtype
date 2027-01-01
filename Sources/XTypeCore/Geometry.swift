import Foundation

/// A point or vector in font units (y grows upward).
public struct Pt: Hashable, Sendable {
    public var x: Double, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public static let zero = Pt(0, 0)
    public static func + (a: Pt, b: Pt) -> Pt { Pt(a.x + b.x, a.y + b.y) }
    public static func - (a: Pt, b: Pt) -> Pt { Pt(a.x - b.x, a.y - b.y) }
    public static func * (a: Pt, s: Double) -> Pt { Pt(a.x * s, a.y * s) }
    public static prefix func - (a: Pt) -> Pt { Pt(-a.x, -a.y) }
    public static func += (a: inout Pt, b: Pt) { a = a + b }
    public var length: Double { (x * x + y * y).squareRoot() }
    public var unit: Pt { let l = length; return l < 1e-12 ? .zero : Pt(x / l, y / l) }
    /// Rotated 90° counter-clockwise: points to the left of a direction.
    public var left: Pt { Pt(-y, x) }
    public var angle: Double { atan2(y, x) }
    public func dot(_ b: Pt) -> Double { x * b.x + y * b.y }
    public func cross(_ b: Pt) -> Double { x * b.y - y * b.x }
    public func dist(_ b: Pt) -> Double { (self - b).length }
    public func lerp(_ b: Pt, _ t: Double) -> Pt { Pt(x + (b.x - x) * t, y + (b.y - y) * t) }
    public func rounded(_ grid: Double = 1) -> Pt {
        grid <= 0 ? self : Pt((x / grid).rounded() * grid, (y / grid).rounded() * grid)
    }
    public func rotated(_ rad: Double) -> Pt {
        let c = cos(rad), s = sin(rad); return Pt(x * c - y * s, x * s + y * c)
    }
}

public struct Rect: Hashable, Sendable {
    public var x0: Double, y0: Double, x1: Double, y1: Double
    public init(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) { self.x0 = x0; self.y0 = y0; self.x1 = x1; self.y1 = y1 }
    public static let null = Rect(.infinity, .infinity, -.infinity, -.infinity)
    public var isNull: Bool { x0 > x1 || y0 > y1 }
    public var width: Double { isNull ? 0 : x1 - x0 }
    public var height: Double { isNull ? 0 : y1 - y0 }
    public var center: Pt { Pt((x0 + x1) / 2, (y0 + y1) / 2) }
    public mutating func add(_ p: Pt) { x0 = min(x0, p.x); y0 = min(y0, p.y); x1 = max(x1, p.x); y1 = max(y1, p.y) }
    public func union(_ r: Rect) -> Rect { Rect(min(x0, r.x0), min(y0, r.y0), max(x1, r.x1), max(y1, r.y1)) }
    public func intersects(_ r: Rect, pad: Double = 0) -> Bool {
        x0 <= r.x1 + pad && r.x0 <= x1 + pad && y0 <= r.y1 + pad && r.y0 <= y1 + pad
    }
    public func contains(_ p: Pt) -> Bool { p.x >= x0 && p.x <= x1 && p.y >= y0 && p.y <= y1 }
}

/// 2×3 affine matrix in PostScript order: x' = a·x + c·y + e, y' = b·x + d·y + f.
public struct Affine: Hashable, Sendable {
    public var a = 1.0, b = 0.0, c = 0.0, d = 1.0, e = 0.0, f = 0.0
    public init() {}
    public init(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double) {
        self.a = a; self.b = b; self.c = c; self.d = d; self.e = e; self.f = f
    }
    public static let identity = Affine()
    public static func translate(_ x: Double, _ y: Double) -> Affine { Affine(1, 0, 0, 1, x, y) }
    public static func scale(_ x: Double, _ y: Double) -> Affine { Affine(x, 0, 0, y, 0, 0) }
    public static func rotate(degrees: Double) -> Affine {
        let r = degrees * .pi / 180; return Affine(cos(r), sin(r), -sin(r), cos(r), 0, 0)
    }
    public static func skew(xDegrees: Double, yDegrees: Double = 0) -> Affine {
        Affine(1, tan(yDegrees * .pi / 180), tan(xDegrees * .pi / 180), 1, 0, 0)
    }
    public func apply(_ p: Pt) -> Pt { Pt(a * p.x + c * p.y + e, b * p.x + d * p.y + f) }
    /// The transform that applies `self` first and `next` second.
    public func then(_ n: Affine) -> Affine {
        Affine(a * n.a + b * n.c, a * n.b + b * n.d, c * n.a + d * n.c, c * n.b + d * n.d,
               e * n.a + f * n.c + n.e, e * n.b + f * n.d + n.f)
    }
    public func around(_ p: Pt) -> Affine { Affine.translate(-p.x, -p.y).then(self).then(.translate(p.x, p.y)) }
    public var det: Double { a * d - b * c }
    public var inverse: Affine? {
        let k = det; guard abs(k) > 1e-12 else { return nil }
        return Affine(d / k, -b / k, -c / k, a / k, (c * f - d * e) / k, (b * e - a * f) / k)
    }
    public var isTranslation: Bool { abs(a - 1) < 1e-9 && abs(d - 1) < 1e-9 && abs(b) < 1e-9 && abs(c) < 1e-9 }
    public var array: [Double] { [a, b, c, d, e, f] }
}

/// A line (n=2), quadratic (n=3) or cubic (n=4) Bézier segment.
public struct Seg: Hashable, Sendable {
    public var n: Int
    public var p0: Pt, p1: Pt, p2: Pt, p3: Pt   // unused trailing points repeat the end point
    public init(_ a: Pt, _ b: Pt) { n = 2; p0 = a; p1 = b; p2 = b; p3 = b }
    public init(_ a: Pt, _ b: Pt, _ c: Pt) { n = 3; p0 = a; p1 = b; p2 = c; p3 = c }
    public init(_ a: Pt, _ b: Pt, _ c: Pt, _ d: Pt) { n = 4; p0 = a; p1 = b; p2 = c; p3 = d }
    public var start: Pt { get { p0 } set { p0 = newValue } }
    public var end: Pt {
        get { p3 }
        set { p3 = newValue; if n <= 3 { p2 = newValue }; if n == 2 { p1 = newValue } }
    }
    public var points: [Pt] { n == 2 ? [p0, p1] : n == 3 ? [p0, p1, p2] : [p0, p1, p2, p3] }
    public var isLine: Bool { n == 2 }
    public var cubic: Seg {
        switch n {
        case 2: return Seg(p0, p0.lerp(p1, 1 / 3), p0.lerp(p1, 2 / 3), p1)
        case 3: return Seg(p0, p0.lerp(p1, 2 / 3), p2.lerp(p1, 2 / 3), p2)
        default: return self
        }
    }
    public func at(_ t: Double) -> Pt {
        let u = 1 - t
        switch n {
        case 2: return Pt(u * p0.x + t * p1.x, u * p0.y + t * p1.y)
        case 3:
            let a = u * u, b = 2 * u * t, c = t * t
            return Pt(a * p0.x + b * p1.x + c * p2.x, a * p0.y + b * p1.y + c * p2.y)
        default:
            let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
            return Pt(a * p0.x + b * p1.x + c * p2.x + d * p3.x, a * p0.y + b * p1.y + c * p2.y + d * p3.y)
        }
    }
    public func d1(_ t: Double) -> Pt {
        let u = 1 - t
        switch n {
        case 2: return p1 - p0
        case 3: return (p1 - p0) * (2 * u) + (p2 - p1) * (2 * t)
        default: return (p1 - p0) * (3 * u * u) + (p2 - p1) * (6 * u * t) + (p3 - p2) * (3 * t * t)
        }
    }
    public func d2(_ t: Double) -> Pt {
        switch n {
        case 2: return .zero
        case 3: return (p2 - p1 * 2 + p0) * 2
        default: return (p2 - p1 * 2 + p0) * (6 * (1 - t)) + (p3 - p2 * 2 + p1) * (6 * t)
        }
    }
    /// Unit tangent, robust when handles are retracted.
    public func tangent(_ t: Double) -> Pt {
        let d = d1(t)
        if d.length > 1e-7 { return d.unit }
        if t < 0.5 { for q in [p1, p2, p3] where q.dist(p0) > 1e-7 { return (q - p0).unit } }
        else { for q in [n == 4 ? p2 : p1, p1, p0] where q.dist(end) > 1e-7 { return (end - q).unit } }
        return .zero
    }
    /// Signed curvature (1/radius); positive turns left.
    public func curvature(_ t: Double) -> Double {
        let a = d1(t), b = d2(t), l = a.length
        return l < 1e-7 ? 0 : a.cross(b) / (l * l * l)
    }
    public func split(_ t: Double) -> (Seg, Seg) {
        switch n {
        case 2: let m = at(t); return (Seg(p0, m), Seg(m, p1))
        case 3:
            let a = p0.lerp(p1, t), b = p1.lerp(p2, t), m = a.lerp(b, t)
            return (Seg(p0, a, m), Seg(m, b, p2))
        default:
            let a = p0.lerp(p1, t), b = p1.lerp(p2, t), c = p2.lerp(p3, t)
            let d = a.lerp(b, t), e = b.lerp(c, t), m = d.lerp(e, t)
            return (Seg(p0, a, d, m), Seg(m, e, c, p3))
        }
    }
    public func sub(_ t0: Double, _ t1: Double) -> Seg {
        if t0 > t1 { return sub(t1, t0).reversed }
        var s = self
        if t1 < 1 { s = s.split(t1).0 }
        if t0 > 0 { s = s.split(t1 > 0 ? t0 / t1 : 0).1 }
        return s
    }
    public var reversed: Seg {
        n == 2 ? Seg(p1, p0) : n == 3 ? Seg(p2, p1, p0) : Seg(p3, p2, p1, p0)
    }
    public func transformed(_ m: Affine) -> Seg {
        n == 2 ? Seg(m.apply(p0), m.apply(p1)) : n == 3 ? Seg(m.apply(p0), m.apply(p1), m.apply(p2))
            : Seg(m.apply(p0), m.apply(p1), m.apply(p2), m.apply(p3))
    }
    public var controlBounds: Rect { var r = Rect.null; r.add(p0); r.add(p1); r.add(p2); r.add(p3); return r }
    /// Parameters in (0,1) where the curve is horizontal or vertical.
    public func extrema(x: Bool = true, y: Bool = true) -> [Double] {
        guard n > 2 else { return [] }
        var out: [Double] = []
        func solve(_ a: Double, _ b: Double, _ c: Double, _ d: Double) {
            if n == 3 { let k = a - 2 * b + c; if abs(k) > 1e-12 { out.append((a - b) / k) } }
            else { out += solveQuadratic(-a + 3 * b - 3 * c + d, 2 * (a - 2 * b + c), b - a) }
        }
        if x { solve(p0.x, p1.x, p2.x, p3.x) }
        if y { solve(p0.y, p1.y, p2.y, p3.y) }
        return out.filter { $0 > 1e-6 && $0 < 1 - 1e-6 }.sorted()
    }
    public func inflections() -> [Double] {
        guard n == 4 else { return [] }
        let a = p1 - p0, b = p2 - p1 - a, c = p3 - p2 - a - b * 2
        return solveQuadratic(b.cross(c), a.cross(c), a.cross(b)).filter { $0 > 1e-4 && $0 < 1 - 1e-4 }.sorted()
    }
    public var bounds: Rect {
        var r = Rect.null; r.add(p0); r.add(end)
        for t in extrema() { r.add(at(t)) }
        return r
    }
    public var length: Double {
        if n == 2 { return p0.dist(p1) }
        // 16-point Gauss–Legendre on two halves
        var s = 0.0
        for h in 0..<2 { for (x, w) in gauss { let t = (Double(h) + (x + 1) / 2) / 2; s += w * d1(t).length } }
        return s / 4
    }
    /// Closest parameter and distance to a point.
    public func nearest(_ q: Pt) -> (t: Double, dist: Double) {
        if n == 2 {
            let d = p1 - p0, l = d.dot(d)
            let t = l < 1e-12 ? 0 : max(0, min(1, (q - p0).dot(d) / l))
            return (t, at(t).dist(q))
        }
        var best = (0.0, p0.dist(q))
        let steps = 24
        for i in 1...steps { let t = Double(i) / Double(steps), d = at(t).dist(q); if d < best.1 { best = (t, d) } }
        var lo = max(0, best.0 - 1 / Double(steps)), hi = min(1, best.0 + 1 / Double(steps))
        for _ in 0..<40 {
            let a = lo + (hi - lo) / 3, b = hi - (hi - lo) / 3
            if at(a).dist(q) < at(b).dist(q) { hi = b } else { lo = a }
        }
        let t = (lo + hi) / 2, d = at(t).dist(q)
        return d < best.1 ? (t, d) : best
    }
}

private let gauss: [(Double, Double)] = {
    let h: [(Double, Double)] = [(0.0950125098376374, 0.1894506104550685), (0.2816035507792589, 0.1826034150449236),
        (0.4580167776572274, 0.1691565193950025), (0.6178762444026438, 0.1495959888165767),
        (0.7554044083550030, 0.1246289712555339), (0.8656312023878318, 0.0951585116824928),
        (0.9445750230732326, 0.0622535239386479), (0.9894009349916499, 0.0271524594117541)]
    return h + h.map { (-$0.0, $0.1) }
}()

public func solveQuadratic(_ a: Double, _ b: Double, _ c: Double) -> [Double] {
    let scale = max(abs(a), abs(b), abs(c))
    guard scale > 1e-14 else { return [] }
    if abs(a) < 1e-10 * scale { return abs(b) < 1e-12 * scale ? [] : [-c / b] }
    let disc = b * b - 4 * a * c
    if disc < 0 { return [] }
    let q = -0.5 * (b + (b < 0 ? -1 : 1) * disc.squareRoot())
    return abs(q) < 1e-300 ? [0] : [q / a, c / q]
}

// MARK: Intersections

/// All (t, u) parameter pairs where two segments meet. Coincident stretches report their end points.
public func intersections(_ a: Seg, _ b: Seg, tol: Double = 1e-4) -> [(Double, Double)] {
    guard a.controlBounds.intersects(b.controlBounds, pad: tol) else { return [] }
    var out: [(Double, Double)] = []
    func add(_ t: Double, _ u: Double) {
        let t = t < 1e-7 ? 0 : t > 1 - 1e-7 ? 1 : t, u = u < 1e-7 ? 0 : u > 1 - 1e-7 ? 1 : u
        let p = a.at(t)
        if !out.contains(where: { a.at($0.0).dist(p) < tol * 2 && abs($0.0 - t) < 0.01 && abs($0.1 - u) < 0.01 }) { out.append((t, u)) }
    }
    // End points lying on the other segment (covers touching, T-junctions and coincident runs)
    for t in [0.0, 1.0] { let r = b.nearest(a.at(t)); if r.dist < tol { add(t, r.t) } }
    for u in [0.0, 1.0] { let r = a.nearest(b.at(u)); if r.dist < tol { add(r.t, u) } }
    if a.isLine && b.isLine {
        let d = a.p1 - a.p0, e = b.p1 - b.p0, k = d.cross(e)
        if abs(k) > 1e-9 * max(1, d.length * e.length) {
            let w = b.p0 - a.p0, t = w.cross(e) / k, u = w.cross(d) / k
            if t >= 0, t <= 1, u >= 0, u <= 1 { add(t, u) }
        }
        return out
    }
    if coincident(a, b, tol) { return out }
    var budget = 6000
    func rec(_ p: Seg, _ q: Seg, _ t0: Double, _ t1: Double, _ u0: Double, _ u1: Double) {
        budget -= 1
        guard budget > 0, p.controlBounds.intersects(q.controlBounds) else { return }
        let fp = flatness(p), fq = flatness(q)
        if fp < 0.02 && fq < 0.02 || (t1 - t0 < 1e-7 && u1 - u0 < 1e-7) {
            // Solve chords, then polish on the true curves with Newton
            let d = p.end - p.p0, e = q.end - q.p0, k = d.cross(e)
            guard abs(k) > 1e-14 else { return }
            let w = q.p0 - p.p0, s = w.cross(e) / k, v = w.cross(d) / k
            guard s > -0.1, s < 1.1, v > -0.1, v < 1.1 else { return }
            var t = t0 + (t1 - t0) * s, u = u0 + (u1 - u0) * v
            for _ in 0..<8 {
                let f = b.at(u) - a.at(t), da = a.d1(t), db = b.d1(u), j = da.cross(db)
                if f.length < 1e-10 || abs(j) < 1e-9 { break }
                t += f.cross(db) / j; u += f.cross(da) / j
            }
            if t >= -1e-7, t <= 1 + 1e-7, u >= -1e-7, u <= 1 + 1e-7, a.at(t).dist(b.at(u)) < tol { add(t, u) }
            return
        }
        if fp >= fq {
            let (l, r) = p.split(0.5), m = (t0 + t1) / 2
            rec(l, q, t0, m, u0, u1); rec(r, q, m, t1, u0, u1)
        } else {
            let (l, r) = q.split(0.5), m = (u0 + u1) / 2
            rec(p, l, t0, t1, u0, m); rec(p, r, t0, t1, m, u1)
        }
    }
    rec(a, b, 0, 1, 0, 1)
    return out
}

private func flatness(_ s: Seg) -> Double {
    if s.isLine { return 0 }
    let d = s.end - s.p0, l = d.length
    if l < 1e-9 { return max(s.p1.dist(s.p0), s.p2.dist(s.p0)) }
    return max(abs((s.p1 - s.p0).cross(d)), abs((s.p2 - s.p0).cross(d))) / l
}

/// True when the overlapping stretch of two segments runs along the same curve.
func coincident(_ a: Seg, _ b: Seg, _ tol: Double) -> Bool {
    var hits = 0
    for i in 1...5 { if b.nearest(a.at(Double(i) / 6)).dist < tol { hits += 1 } }
    if hits == 5 { return true }
    hits = 0
    for i in 1...5 { if a.nearest(b.at(Double(i) / 6)).dist < tol { hits += 1 } }
    return hits == 5
}

// MARK: Curve fitting

/// Least-squares cubic through samples with fixed end points and tangent directions.
public func fitCubic(_ pts: [Pt], startTangent t0: Pt, endTangent t1: Pt, params: [Double]? = nil) -> Seg {
    let p0 = pts.first!, p3 = pts.last!
    let u = params ?? chordParams(pts)
    var c00 = 0.0, c01 = 0.0, c11 = 0.0, x0 = 0.0, x1 = 0.0
    for (p, t) in zip(pts, u) {
        let s = 1 - t, b0 = s * s * s, b1 = 3 * s * s * t, b2 = 3 * s * t * t, b3 = t * t * t
        let a0 = t0 * b1, a1 = t1 * -b2
        c00 += a0.dot(a0); c01 += a0.dot(a1); c11 += a1.dot(a1)
        let r = p - (p0 * (b0 + b1) + p3 * (b2 + b3))
        x0 += a0.dot(r); x1 += a1.dot(r)
    }
    let det = c00 * c11 - c01 * c01, chord = p0.dist(p3)
    var l = abs(det) > 1e-12 ? (x0 * c11 - x1 * c01) / det : 0
    var r = abs(det) > 1e-12 ? (c00 * x1 - c01 * x0) / det : 0
    if l < chord * 1e-4 || r < chord * 1e-4 || !l.isFinite || !r.isFinite { l = chord / 3; r = chord / 3 }
    return Seg(p0, p0 + t0 * l, p3 - t1 * r, p3)
}

func chordParams(_ pts: [Pt]) -> [Double] {
    var acc = [0.0]
    for i in 1..<pts.count { acc.append(acc[i - 1] + pts[i].dist(pts[i - 1])) }
    let total = acc.last!
    return total < 1e-12 ? acc : acc.map { $0 / total }
}

/// Fits as few cubics as possible through a point run, staying within `error` units.
public func fitCurve(_ input: [Pt], error: Double, startTangent: Pt? = nil, endTangent: Pt? = nil) -> [Seg] {
    var pts: [Pt] = []
    for p in input where pts.last.map({ $0.dist(p) > 1e-6 }) ?? true { pts.append(p) }
    guard pts.count > 1 else { return [] }
    func run(_ a: Int, _ b: Int, _ t0: Pt, _ t1: Pt, _ depth: Int) -> [Seg] {
        if b - a == 1 { let d = pts[a].dist(pts[b]) / 3; return [Seg(pts[a], pts[a] + t0 * d, pts[b] - t1 * d, pts[b])] }
        let slice = Array(pts[a...b]); var u = chordParams(slice)
        var worst = (0.0, (b - a) / 2), seg = fitCubic(slice, startTangent: t0, endTangent: t1, params: u)
        for _ in 0..<6 {
            worst = (0, (b - a) / 2)
            for i in 1..<slice.count - 1 { let d = seg.at(u[i]).dist(slice[i]); if d > worst.0 { worst = (d, i) } }
            if worst.0 <= error { return [seg] }
            if worst.0 > error * 6 { break }
            for i in 1..<slice.count - 1 { // Newton reparametrisation
                let d = seg.at(u[i]) - slice[i], q1 = seg.d1(u[i]), q2 = seg.d2(u[i])
                let den = q1.dot(q1) + d.dot(q2)
                if abs(den) > 1e-12 { u[i] = max(0, min(1, u[i] - d.dot(q1) / den)) }
            }
            seg = fitCubic(slice, startTangent: t0, endTangent: t1, params: u)
        }
        guard depth < 24 else { return [seg] }
        let m = a + max(1, min(b - a - 1, worst.1))
        let t = (pts[min(b, m + 1)] - pts[max(a, m - 1)]).unit
        return run(a, m, t0, t, depth + 1) + run(m, b, t, t1, depth + 1)
    }
    let k = min(2, pts.count - 1)
    return run(0, pts.count - 1, startTangent ?? (pts[k] - pts[0]).unit,
               endTangent ?? (pts[pts.count - 1] - pts[pts.count - 1 - k]).unit, 0)
}

/// Offsets one segment by `d0`→`d1` to its left, keeping exactly one segment (so masters stay compatible).
public func offsetSegment(_ s: Seg, _ d0: Double, _ d1: Double) -> Seg {
    let t0 = s.tangent(0), t1 = s.tangent(1)
    let a = s.p0 + t0.left * d0, b = s.end + t1.left * d1
    if s.isLine { return Seg(a, b) }
    let c = s.cubic
    // Handle direction changes slightly when the width varies along the stroke.
    let len = max(c.length, 1e-6), slope = (d1 - d0) / len
    let u0 = (t0 + t0.left * slope).unit, u1 = (t1 + t1.left * slope).unit
    var pts: [Pt] = []
    let n = 16
    for i in 0...n {
        let t = Double(i) / Double(n)
        pts.append(c.at(t) + c.tangent(t).left * (d0 + (d1 - d0) * t))
    }
    pts[0] = a; pts[n] = b
    var u = chordParams(pts), seg = fitCubic(pts, startTangent: u0, endTangent: u1, params: u)
    for _ in 0..<3 {
        for i in 1..<n {
            let d = seg.at(u[i]) - pts[i], q1 = seg.d1(u[i]), q2 = seg.d2(u[i]), den = q1.dot(q1) + d.dot(q2)
            if abs(den) > 1e-12 { u[i] = max(0, min(1, u[i] - d.dot(q1) / den)) }
        }
        seg = fitCubic(pts, startTangent: u0, endTangent: u1, params: u)
    }
    return seg
}
