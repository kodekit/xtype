import Foundation

public typealias Location = [String: Double]      // normalised, zero entries omitted

/// OpenType variation model: turns master values into deltas and back.
public struct VariationModel: Sendable {
    public struct Support: Hashable, Sendable { public var lo: Double, peak: Double, hi: Double }
    public let locations: [Location]          // sorted order
    public let order: [Int]                   // sorted index → input index
    public let supports: [[String: Support]]
    let weights: [[(Int, Double)]]

    public init(_ input: [Location], axisOrder: [String]) throws {
        let locs = input.map { $0.filter { abs($0.value) > 1e-9 } }
        guard locs.contains(where: \.isEmpty) else { throw FontError("No master sits at the default location.") }
        guard Set(locs).count == locs.count else { throw FontError("Two masters share the same location.") }
        // Masters lying on a single axis define its break points
        var onAxis: [String: Set<Double>] = [:]
        for l in locs where l.count == 1 { onAxis[l.first!.key, default: []].insert(l.first!.value) }
        func rank(_ l: Location) -> [Double] {
            let pts = l.filter { onAxis[$0.key]?.contains($0.value) ?? false }.count
            let keys = axisOrder.filter { l[$0] != nil }
            return [Double(l.count), -Double(pts)] + keys.map { Double(axisOrder.firstIndex(of: $0)!) } + keys.map { l[$0]! < 0 ? 0 : 1 } + keys.map { abs(l[$0]!) }
        }
        let ord = locs.indices.sorted { rank(locs[$0]).lexicographicallyPrecedes(rank(locs[$1])) }
        order = ord; let sorted = ord.map { locs[$0] }; locations = sorted
        var ext: [String: (Double, Double)] = [:]
        for l in sorted { for (k, v) in l { let e = ext[k] ?? (0, 0); ext[k] = (min(e.0, v), max(e.1, v)) } }
        var sup: [[String: Support]] = []
        for (i, l) in sorted.enumerated() {
            var region: [String: Support] = [:]
            for (k, v) in l { region[k] = v > 0 ? Support(lo: 0, peak: v, hi: ext[k]!.1) : Support(lo: ext[k]!.0, peak: v, hi: 0) }
            for p in sorted[..<i] where Set(p.keys) == Set(region.keys) {
                guard p.allSatisfy({ k, v in let r = region[k]!; return v == r.peak || (r.lo < v && v < r.hi) }) else { continue }
                // Shrink along the axis with the largest relative distance
                var best: [String: Support] = [:], ratio = -1.0
                for (k, v) in p {
                    let r = region[k]!; var n = r, q = 0.0
                    if v < r.peak { n.lo = v; q = (v - r.peak) / (r.lo - r.peak) }
                    else if v > r.peak { n.hi = v; q = (v - r.peak) / (r.hi - r.peak) } else { continue }
                    if q > ratio { best = [:]; ratio = q }
                    if q == ratio { best[k] = n }
                }
                for (k, n) in best { region[k] = n }
            }
            sup.append(region)
        }
        supports = sup
        weights = sorted.enumerated().map { i, l in (0..<i).compactMap { j in let s = Self.scalar(l, sup[j]); return s != 0 ? (j, s) : nil } }
    }
    public static func scalar(_ loc: Location, _ region: [String: Support]) -> Double {
        var s = 1.0
        for (k, r) in region {
            if r.peak == 0 { continue }
            let v = loc[k] ?? 0
            if v == r.peak { continue }
            if v <= r.lo || v >= r.hi { return 0 }
            s *= v < r.peak ? (v - r.lo) / (r.peak - r.lo) : (r.hi - v) / (r.hi - r.peak)
        }
        return s
    }
    /// Deltas in sorted order; `rounded` rounds early so errors cannot accumulate.
    public func deltas(_ values: [Double], rounded: Bool = false) -> [Double] {
        var out: [Double] = []
        for (i, w) in weights.enumerated() {
            var d = values[order[i]]
            for (j, s) in w { d -= out[j] * s }
            out.append(rounded ? d.rounded() : d)
        }
        return out
    }
    public func scalars(at loc: Location) -> [Double] { supports.map { Self.scalar(loc, $0) } }
    public func interpolate(_ values: [Double], at loc: Location) -> Double {
        zip(deltas(values), scalars(at: loc)).reduce(0) { $0 + $1.0 * $1.1 }
    }
    /// Contribution of every master (input order) at a location; the cheapest way to blend many values.
    public func masterWeights(at loc: Location) -> [Double] {
        let s = scalars(at: loc); var out = Array(repeating: 0.0, count: order.count)
        for m in order.indices { var v = Array(repeating: 0.0, count: order.count); v[m] = 1; out[m] = zip(deltas(v), s).reduce(0) { $0 + $1.0 * $1.1 } }
        return out
    }
}

extension Font {
    /// Design coordinates → −1…0…1.
    public func normalize(design: [String: Double]) -> Location {
        var out: Location = [:]
        for a in axes {
            let d = a.toDesign(a.def), lo = a.toDesign(a.min), hi = a.toDesign(a.max)
            let v = max(min(lo, hi), min(max(lo, hi), design[a.tag] ?? d))
            let n = v == d ? 0 : (v < d) == (lo < d) && lo != d && (v - d) / (lo - d) > 0 ? -(v - d) / (lo - d) : hi != d ? (v - d) / (hi - d) : 0
            if abs(n) > 1e-9 { out[a.tag] = n }
        }
        return out
    }
    public func normalize(user: [String: Double]) -> Location {
        var d: [String: Double] = [:]
        for a in axes { d[a.tag] = a.toDesign(max(a.min, min(a.max, user[a.tag] ?? a.def))) }
        return normalize(design: d)
    }
    public func designLocation(_ m: Master) -> [String: Double] {
        var d: [String: Double] = [:]
        for a in axes { d[a.tag] = m.location[a.tag] ?? a.toDesign(a.def) }
        return d
    }
    public func masterModel() throws -> VariationModel {
        try VariationModel(masters.map { normalize(design: designLocation($0)) }, axisOrder: axes.map(\.tag))
    }

    /// Master layers plus intermediate layers of one glyph, with normalised locations.
    public func sources(_ g: Glyph) -> [(loc: Location, layer: Layer)] {
        var out: [(Location, Layer)] = []
        for m in masters { if let l = g.layer(m.id) { out.append((normalize(design: designLocation(m)), l)) } }
        for l in g.layers { if case .intermediate(let d) = l.kind {
            var full: [String: Double] = master(l.master).map(designLocation) ?? [:]; full.merge(d) { $1 }
            let n = normalize(design: full)
            if !out.contains(where: { $0.0 == n }) { out.append((n, l)) }
        } }
        return out.map { (loc: $0.0, layer: $0.1) }
    }

    /// Why layers cannot interpolate; empty = compatible.
    public static func incompatibilities(_ a: Layer, _ b: Layer) -> [String] {
        var out: [String] = []
        if a.paths.count != b.paths.count { out.append("\(a.paths.count) vs \(b.paths.count) paths") }
        for (i, (p, q)) in zip(a.paths, b.paths).enumerated() {
            if p.closed != q.closed { out.append("path \(i + 1): open vs closed") }
            if p.nodes.count != q.nodes.count { out.append("path \(i + 1): \(p.nodes.count) vs \(q.nodes.count) nodes") }
            else if zip(p.nodes, q.nodes).contains(where: { $0.isOff != $1.isOff }) { out.append("path \(i + 1): lines and curves differ") }
            if (p.stroke == nil) != (q.stroke == nil) { out.append("path \(i + 1): stroke only in one master") }
        }
        if a.components.map(\.base) != b.components.map(\.base) { out.append("components differ") }
        return out
    }
    public func incompatibilities(_ g: Glyph) -> [String] {
        let s = sources(g); guard let f = s.first else { return [] }
        return s.dropFirst().flatMap { x in Font.incompatibilities(f.layer, x.layer).map { "\(master(x.layer.master)?.name ?? "?"): \($0)" } }
    }

    static func blend(_ layers: [Layer], _ w: [Double]) -> Layer {
        var out = layers[0]
        func mix(_ f: (Layer) -> Double) -> Double { var s = 0.0; for (l, k) in zip(layers, w) where k != 0 { s += f(l) * k }; return s }
        out.width = mix(\.width)
        if layers.allSatisfy({ $0.vertWidth != nil }) { out.vertWidth = mix { $0.vertWidth! } }
        if layers.allSatisfy({ $0.vertOrigin != nil }) { out.vertOrigin = mix { $0.vertOrigin! } }
        if layers.dropFirst().allSatisfy({ incompatibilities(layers[0], $0).isEmpty }) {
            for i in out.paths.indices {
                for j in out.paths[i].nodes.indices {
                    out.paths[i].nodes[j].x = mix { $0.paths[i].nodes[j].x }; out.paths[i].nodes[j].y = mix { $0.paths[i].nodes[j].y }
                    if layers.contains(where: { $0.paths[i].nodes[j].radius != 0 }) { out.paths[i].nodes[j].radius = max(0, mix { $0.paths[i].nodes[j].radius }) }
                    if let s0 = out.paths[i].stroke, layers.contains(where: { $0.paths[i].nodes[j].width != nil }) {
                        out.paths[i].nodes[j].width = mix { $0.paths[i].nodes[j].width ?? $0.paths[i].stroke?.width ?? s0.width }
                    }
                }
                if out.paths[i].stroke != nil {
                    out.paths[i].stroke!.width = mix { $0.paths[i].stroke!.width }; out.paths[i].stroke!.position = mix { $0.paths[i].stroke!.position }
                    out.paths[i].stroke!.contrast = mix { $0.paths[i].stroke!.contrast }; out.paths[i].stroke!.angle = mix { $0.paths[i].stroke!.angle }
                }
                if out.paths[i].gradient != nil, layers.allSatisfy({ $0.paths[i].gradient != nil }) {
                    out.paths[i].gradient!.x0 = mix { $0.paths[i].gradient!.x0 }; out.paths[i].gradient!.y0 = mix { $0.paths[i].gradient!.y0 }
                    out.paths[i].gradient!.x1 = mix { $0.paths[i].gradient!.x1 }; out.paths[i].gradient!.y1 = mix { $0.paths[i].gradient!.y1 }
                }
            }
            for i in out.components.indices {
                let v = (0..<6).map { k in mix { $0.components[i].m.array[k] } }
                out.components[i].m = Affine(v[0], v[1], v[2], v[3], v[4], v[5])
                for k in Set(layers.flatMap { $0.components[i].smart.keys }) { out.components[i].smart[k] = mix { $0.components[i].smart[k] ?? 0 } }
            }
        }
        out.anchors = layers[0].anchors.compactMap { a in
            guard layers.allSatisfy({ $0.anchor(a.name) != nil }) else { return nil }
            return Anchor(a.name, mix { $0.anchor(a.name)!.x }, mix { $0.anchor(a.name)!.y })
        }
        if layers.dropFirst().allSatisfy({ $0.hints.map(\.kind) == layers[0].hints.map(\.kind) }) {
            for i in out.hints.indices { out.hints[i].pos = mix { $0.hints[i].pos }; out.hints[i].width = mix { $0.hints[i].width } }
        } else { out.hints = [] }
        return out
    }

    /// The glyph at any normalised location. Falls back to the nearest master when outlines are incompatible.
    public func interpolate(_ g: Glyph, at loc: Location) -> Layer? {
        let src = sources(g)
        guard let f = src.first else { return nil }
        if src.count == 1 { return f.layer }
        if let hit = src.first(where: { s in Set(s.loc.keys).union(loc.keys).allSatisfy { abs((s.loc[$0] ?? 0) - (loc[$0] ?? 0)) < 1e-9 } }) { return hit.layer }
        guard let model = try? VariationModel(src.map(\.loc), axisOrder: axes.map(\.tag)) else { return f.layer }
        var l = Font.blend(src.map(\.layer), model.masterWeights(at: loc)); l.kind = .master
        return l
    }
    /// Alternate layer whose range covers a design-space location.
    public func alternate(_ g: Glyph, design: [String: Double]) -> [Layer] {
        g.layers.filter { l in
            if case .alternate(let r) = l.kind { return !r.isEmpty && r.allSatisfy { k, v in let x = design[k] ?? 0; return x >= v[0] - 1e-9 && x <= v[1] + 1e-9 } }
            return false
        }
    }

    /// A complete static font at a user-space location.
    public func instantiate(user: [String: Double], name: String? = nil) throws -> Font {
        var out = self
        let loc = normalize(user: user); var design: [String: Double] = [:]
        for a in axes { design[a.tag] = a.toDesign(max(a.min, min(a.max, user[a.tag] ?? a.def))) }
        let model = try masterModel(), w = model.masterWeights(at: loc)
        func mix(_ f: (Master) -> Double) -> Double { zip(masters, w).reduce(0) { $0 + f($1.0) * $1.1 } }
        guard var m = defaultMaster else { throw FontError("The font has no masters.") }
        m.ascender = mix(\.ascender); m.capHeight = mix(\.capHeight); m.xHeight = mix(\.xHeight); m.descender = mix(\.descender); m.italicAngle = mix(\.italicAngle)
        if masters.allSatisfy({ $0.zones.count == m.zones.count }) { for i in m.zones.indices { m.zones[i] = Zone(mix { $0.zones[i].pos }, mix { $0.zones[i].size }) } }
        if masters.allSatisfy({ $0.hStems.count == m.hStems.count }) { for i in m.hStems.indices { m.hStems[i] = mix { $0.hStems[i] } } }
        if masters.allSatisfy({ $0.vStems.count == m.vStems.count }) { for i in m.vStems.indices { m.vStems[i] = mix { $0.vStems[i] } } }
        for k in m.numbers.keys { m.numbers[k] = mix { $0.numbers[k] ?? 0 } }
        m.name = name ?? m.name; m.location = [:]
        for i in glyphs.indices {
            var g = glyphs[i]
            let alts = alternate(g, design: design)
            if !alts.isEmpty { // blend alternates like masters
                var h = g; h.layers = alts.map { var l = $0; l.kind = .master; return l }
                for mm in masters where !h.layers.contains(where: { $0.master == mm.id }) { if let l = g.layer(mm.id) { h.layers.append(l) } }
                if !incompatibilities(h).isEmpty { h.layers.removeAll { l in !alts.contains { $0.id == l.id } } }
                g.layers = h.layers
            }
            guard var l = interpolate(g, at: loc) else { continue }
            l.id = m.id; l.master = m.id; l.kind = .master; l.background = []
            g.layers = [l] + glyphs[i].layers.filter { if case .smart = $0.kind { return $0.master == m.id }; return false }
            out.glyphs[i] = g
        }
        var kern: Kerning = [:]
        for (id, k) in zip(masters.map(\.id), w) { for (a, r) in kerning[id] ?? [:] { for (b, v) in r { kern[a, default: [:]][b, default: 0] += v * k } } }
        out.kerning = [m.id: kern]; out.masters = [m]; out.axes = []
        // Feature code with variable values is resolved by the compiler at this location.
        out.params["_location"] = (try? String(data: JSONEncoder().encode(user), encoding: .utf8)) ?? ""
        out.params["_axes"] = (try? String(data: JSONEncoder().encode(axes), encoding: .utf8)) ?? ""
        out.params["_axes"] = (try? String(data: JSONEncoder().encode(axes), encoding: .utf8)) ?? ""
        return out
    }
}
