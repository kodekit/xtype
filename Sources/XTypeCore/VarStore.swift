import Foundation

/// Item variation store shared by GDEF, HVAR and MVAR.
final class VarStoreBuilder {
    let axes: [String]
    var regions: [[String: VariationModel.Support]] = []
    var data: [(regions: [Int], rows: [[Int]], index: [[Int]: Int])] = []
    init(axes: [String]) { self.axes = axes }
    /// Deltas follow `model.supports[1...]`. Returns nil when nothing varies.
    func add(_ model: VariationModel, _ deltas: [Double]) -> (outer: Int, inner: Int)? {
        let d = deltas.dropFirst().map { Int($0.rounded()) }
        guard d.contains(where: { $0 != 0 }) else { return nil }
        let rs = model.supports.dropFirst().map { s -> Int in
            if let i = regions.firstIndex(of: s) { return i }; regions.append(s); return regions.count - 1
        }
        let o: Int
        if let i = data.lastIndex(where: { $0.regions == rs && $0.rows.count < 65000 }) { o = i } else { data.append((rs, [], [:])); o = data.count - 1 }
        if let i = data[o].index[d] { return (o, i) }
        data[o].rows.append(d); data[o].index[d] = data[o].rows.count - 1
        return (o, data[o].rows.count - 1)
    }
    var isEmpty: Bool { data.isEmpty }
    func build() -> [UInt8] {
        var w = Writer(); w.u16(1); let ro = w.count; w.u32(0); w.u16(data.count)
        let at = w.count; for _ in data { w.u32(0) }
        w.set32(ro, w.count)
        w.u16(axes.count); w.u16(regions.count)
        for r in regions { for a in axes { let s = r[a]; w.f2dot14(s?.lo ?? 0); w.f2dot14(s?.peak ?? 0); w.f2dot14(s?.hi ?? 0) } }
        for (i, d) in data.enumerated() {
            w.set32(at + 4 * i, w.count)
            // Wide columns first, as the format demands
            let wide = d.regions.indices.filter { c in d.rows.contains { $0[c] < -128 || $0[c] > 127 } }, cols = wide + d.regions.indices.filter { !wide.contains($0) }
            w.u16(d.rows.count); w.u16(wide.count); w.u16(cols.count); for c in cols { w.u16(d.regions[c]) }
            for r in d.rows { for (k, c) in cols.enumerated() { if k < wide.count { w.u16(r[c]) } else { w.u8(r[c]) } } }
        }
        return w.b
    }
}

/// Packed tuple variations for gvar and cvar.
enum TupleVar {
    struct T { var region: [String: VariationModel.Support]; var points: [Int]?; var deltas: [[Int]] }   // nil points = all
    static func packPoints(_ p: [Int]?) -> [UInt8] {
        guard let p else { return [0] }
        var w = Writer(); if p.count < 128 { w.u8(p.count) } else { w.u16(p.count | 0x8000) }
        var i = 0, last = 0
        while i < p.count {
            var run: [Int] = [], l = last; let wide = p[i] - last > 255
            while i < p.count, run.count < 128, (p[i] - l > 255) == wide { run.append(p[i] - l); l = p[i]; i += 1 }
            last = l; w.u8(run.count - 1 | (wide ? 128 : 0)); for v in run { if wide { w.u16(v) } else { w.u8(v) } }
        }
        return w.b
    }
    static func packDeltas(_ d: [Int]) -> [UInt8] {
        var w = Writer(), i = 0
        while i < d.count {
            var j = i
            if d[i] == 0 { while j < d.count, j - i < 64, d[j] == 0 { j += 1 }; w.u8(0x80 | (j - i - 1)) }
            else if (-128...127).contains(d[i]) {
                while j < d.count, j - i < 64, (-128...127).contains(d[j]), !(d[j] == 0 && j + 1 < d.count && d[j + 1] == 0) { j += 1 }
                w.u8(j - i - 1); for v in d[i..<j] { w.u8(v) }
            } else {
                while j < d.count, j - i < 64, !(-128...127).contains(d[j]) || (d[j] != 0 && j + 1 < d.count && !(-128...127).contains(d[j + 1])) { j += 1 }
                w.u8(0x40 | (j - i - 1)); for v in d[i..<j] { w.u16(v) }
            }
            i = j
        }
        return w.b
    }
    /// Header + data, offsets relative to the start of the returned block plus `headerOffset`.
    static func pack(_ ts: [T], axes: [String], shared: [[Int]: Int], headerOffset: Int = 0) -> [UInt8] {
        guard !ts.isEmpty else { return [] }
        var head = Writer(), body = Writer()
        // Share the most common point set
        var freq: [[UInt8]: Int] = [:]; let pts = ts.map { packPoints($0.points) }; for p in pts { freq[p, default: 0] += 1 }
        let best = freq.max { ($0.value * $0.key.count, $1.key.count) < ($1.value * $1.key.count, $0.key.count) }!.key, useShared = freq[best]! > 1
        if useShared { body.bytes(best) }
        for (t, p) in zip(ts, pts) {
            var d = Writer(); let priv = !useShared || p != best
            if priv { d.bytes(p) }; for c in t.deltas { d.bytes(packDeltas(c)) }
            func f(_ v: Double) -> Int { Int((v * 16384).rounded()) }
            let peak = axes.map { f(t.region[$0]?.peak ?? 0) }
            let inter = axes.contains { a in t.region[a].map { s in s.lo != min(s.peak, 0) || s.hi != max(s.peak, 0) } ?? false }
            head.u16(d.count); let si = shared[peak]
            head.u16((si ?? 0x8000) | (inter ? 0x4000 : 0) | (priv ? 0x2000 : 0))
            if si == nil { for v in peak { head.u16(v) } }
            if inter { for a in axes { head.u16(f(t.region[a]?.lo ?? 0)) }; for a in axes { head.u16(f(t.region[a]?.hi ?? 0)) } }
            body.bytes(d.b)
        }
        var w = Writer(); w.u16(ts.count | (useShared ? 0x8000 : 0)); w.u16(4 + head.count + headerOffset); w.bytes(head.b); w.bytes(body.b)
        return w.b
    }
    /// Drops points whose delta can be inferred from neighbours within half a unit.
    static func optimize(_ orig: [Pt], _ ends: [Int], _ d: [Pt]) -> [Int]? {
        let n = d.count; var keep = Set<Int>()
        for i in orig.count..<n where d[i] != .zero { keep.insert(i) }
        var s = 0
        for e in ends {
            defer { s = e + 1 }; guard e >= s else { continue }
            let idx = Array(s...e)
            if idx.allSatisfy({ d[$0] == .zero }) { continue }
            if idx.allSatisfy({ d[$0] == d[s] }) { keep.insert(s); continue }
            // Points that no pair of neighbours can explain must stay
            let c = idx.count
            func ok(_ a: Int, _ b: Int) -> Bool { // all points strictly between a and b (ring positions) inferred?
                var k = (a + 1) % c
                while k != b % c {
                    let i = idx[k], A = idx[a % c], B = idx[b % c]
                    let x = IUP.one(orig[i].x, orig[A].x, orig[B].x, d[A].x, d[B].x), y = IUP.one(orig[i].y, orig[A].y, orig[B].y, d[A].y, d[B].y)
                    if abs(x - d[i].x) > 0.5 || abs(y - d[i].y) > 0.5 { return false }
                    k = (k + 1) % c
                }
                return true
            }
            let start = (0..<c).first { !ok(($0 + c - 1) % c, ($0 + 1) % c) } ?? 0
            var cur = start; keep.insert(idx[start])
            while true { // greedy longest jump
                var step = 1
                for t in stride(from: min(c - 1, 24), to: 1, by: -1) where (cur - start) + t <= c && ok(cur % c, (cur + t) % c) && (cur + t) % c != cur % c { step = t; break }
                cur += step; if cur - start >= c { break }; keep.insert(idx[cur % c])
            }
        }
        if keep.count == n { return nil }
        // Writing all points is smaller when few can be dropped
        return keep.count > n * 9 / 10 ? nil : keep.sorted()
    }
}

/// Reads an item variation store: delta for (outer, inner) at a location.
struct VarStoreReader {
    var regions: [[String: VariationModel.Support]] = [], data: [(regions: [Int], rows: [[Double]])] = []
    init(_ r0: Reader, axes: [String]) throws {
        var r = r0; _ = try r.u16(); let ro = try r.u32(), n = try r.u16(); var offs: [Int] = []; for _ in 0..<n { offs.append(try r.u32()) }
        var q = try r0.at(ro); let na = try q.u16(), nr = try q.u16(); guard na == axes.count else { throw FontError("Damaged variation store.") }
        for _ in 0..<nr { var d: [String: VariationModel.Support] = [:]; for a in axes { let lo = try q.f2dot14(), pk = try q.f2dot14(), hi = try q.f2dot14(); if pk != 0 { d[a] = .init(lo: lo, peak: pk, hi: hi) } }; regions.append(d) }
        for o in offs {
            var q = try r0.at(o); let rows = try q.u16(), wf = try q.u16(), c = try q.u16(); var ri: [Int] = []; for _ in 0..<c { ri.append(try q.u16()) }
            let long = wf & 0x8000 != 0, w = wf & 0x7FFF; var t: [[Double]] = []
            for _ in 0..<rows { var x: [Double] = []; for k in 0..<c { x.append(Double(k < w ? (long ? try q.i32() : try q.i16()) : (long ? try q.i16() : try q.i8()))) }; t.append(x) }
            data.append((ri, t))
        }
    }
    func delta(_ o: Int, _ i: Int, _ scalars: [Double]) -> Double {
        guard data.indices.contains(o), data[o].rows.indices.contains(i) else { return 0 }
        return zip(data[o].regions, data[o].rows[i]).reduce(0) { $0 + (scalars.indices.contains($1.0) ? scalars[$1.0] : 0) * $1.1 }
    }
}
