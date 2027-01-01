import Foundation

// The whole document is made of value types: undo is "put the previous value back".

public enum NodeType: String, Sendable, Codable { case line = "l", curve = "c", quad = "q", off = "o" }

public struct Node: Hashable, Sendable {
    public var x: Double, y: Double
    public var type: NodeType
    public var smooth = false
    /// Live corner radius (0 = sharp). Expanded only on export or with "Expand Live Effects".
    public var radius = 0.0
    /// Stroke width at this node for live strokes (nil = path default).
    public var width: Double?
    public var name: String?
    public init(_ x: Double, _ y: Double, _ type: NodeType = .line, smooth: Bool = false) {
        self.x = x; self.y = y; self.type = type; self.smooth = smooth
    }
    public init(_ p: Pt, _ type: NodeType = .line, smooth: Bool = false) { self.init(p.x, p.y, type, smooth: smooth) }
    public var pt: Pt { get { Pt(x, y) } set { x = newValue.x; y = newValue.y } }
    public var isOff: Bool { type == .off }
}

public enum LineCap: String, Codable, Sendable, CaseIterable { case butt, round, square }

/// Live stroke on a skeleton path.
public struct Stroke: Hashable, Sendable, Codable {
    public var width = 80.0
    public var cap = LineCap.butt
    /// Share of the width on the left of the path: 0.5 = centred.
    public var position = 0.5
    /// Broad-nib pen: when > 0, width shrinks to `contrast`×width along the pen angle.
    public var contrast = 0.0
    public var angle = 30.0
    public init(width: Double = 80, cap: LineCap = .butt, position: Double = 0.5, contrast: Double = 0, angle: Double = 30) {
        self.width = width; self.cap = cap; self.position = position; self.contrast = contrast; self.angle = angle
    }
}

public struct Gradient: Hashable, Sendable, Codable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case linear, radial }
    public struct Stop: Hashable, Sendable, Codable {
        public var offset: Double, color: Int
        public init(offset: Double, color: Int) { self.offset = offset; self.color = color }
    }
    public var kind: Kind
    public var x0: Double, y0: Double, x1: Double, y1: Double   // radial: centre and a point on the edge
    public var stops: [Stop]
    public init(kind: Kind, from: Pt, to: Pt, stops: [Stop]) {
        self.kind = kind; x0 = from.x; y0 = from.y; x1 = to.x; y1 = to.y; self.stops = stops
    }
}

/// A contour. For closed paths `nodes[0]` is always on-curve and off-curves belonging to the closing
/// segment sit at the end of the array. An on-curve node's type describes the segment arriving at it.
public struct Path: Hashable, Sendable {
    public var nodes: [Node]
    public var closed: Bool
    public var stroke: Stroke?
    /// Palette index for colour fonts; nil = text colour.
    public var fill: Int?
    public var gradient: Gradient?
    public init(_ nodes: [Node] = [], closed: Bool = true) { self.nodes = nodes; self.closed = closed }

    public struct Piece: Sendable {
        public var seg: Seg
        public var from: Int, to: Int        // on-curve node indices
        public var offs: [Int]               // off-curve node indices between them
    }
    /// Segments with their node indices. TrueType runs with several off-curves are split at implied points.
    public var pieces: [Piece] {
        guard nodes.count > 1, let first = nodes.firstIndex(where: { !$0.isOff }) else { return [] }
        var out: [Piece] = [], prev = first, offs: [Int] = []
        let n = nodes.count
        for k in 1...n {
            if !closed && first + k >= n { break }
            let i = (first + k) % n
            if nodes[i].isOff { offs.append(i); continue }
            let a = nodes[prev].pt, b = nodes[i].pt
            switch offs.count {
            case 0: out.append(Piece(seg: Seg(a, b), from: prev, to: i, offs: []))
            case 2 where nodes[i].type != .quad:
                out.append(Piece(seg: Seg(a, nodes[offs[0]].pt, nodes[offs[1]].pt, b), from: prev, to: i, offs: offs))
            default:
                var s = a
                for (j, o) in offs.enumerated() {
                    let c = nodes[o].pt, e = j + 1 < offs.count ? c.lerp(nodes[offs[j + 1]].pt, 0.5) : b
                    out.append(Piece(seg: Seg(s, c, e), from: prev, to: i, offs: [o])); s = e
                }
            }
            prev = i; offs = []
        }
        return out
    }
    public var segs: [Seg] { pieces.map(\.seg) }

    /// Builds a path from connected segments; marks nodes smooth where tangents agree.
    public init(segs input: [Seg], closed: Bool = true) {
        self.closed = closed; nodes = []
        let segs = input.filter { !($0.isLine && $0.p0.dist($0.p1) < 1e-9) }
        guard let f = segs.first else { return }
        nodes.append(Node(f.p0, .line))
        for (i, s) in segs.enumerated() {
            let last = closed && i == segs.count - 1
            switch s.n {
            case 3: nodes.append(Node(s.p1, .off))
            case 4: nodes.append(Node(s.p1, .off)); nodes.append(Node(s.p2, .off))
            default: break
            }
            let type: NodeType = s.n == 2 ? .line : s.n == 3 ? .quad : .curve
            if last { nodes[0].type = type } else { nodes.append(Node(s.end, type)) }
        }
        markSmooth()
    }
    public mutating func markSmooth(tolerance: Double = 0.03) {
        let ps = pieces
        for i in nodes.indices { nodes[i].smooth = false }
        for (k, p) in ps.enumerated() {
            guard k + 1 < ps.count || closed else { break }
            let q = ps[(k + 1) % ps.count]
            guard p.to == q.from, !(p.seg.isLine && q.seg.isLine) else { continue }
            let a = p.seg.tangent(1), b = q.seg.tangent(0)
            if a.dot(b) > 0 && abs(a.cross(b)) < tolerance { nodes[p.to].smooth = true }
        }
    }
    public var bounds: Rect {
        var r = Rect.null
        for s in segs { r = r.union(s.bounds) }
        if r.isNull, let n = nodes.first { r.add(n.pt) }
        return r
    }
    /// Signed area (positive = counter-clockwise), exact for Béziers.
    public var area: Double {
        var a = 0.0
        for s in segs {
            let c = s.cubic
            a += 0.15 * (2 * c.p0.cross(c.p1) + c.p0.cross(c.p2) + c.p1.cross(c.p2) + c.p1.cross(c.p3) + 2 * c.p2.cross(c.p3))
                + 0.05 * c.p0.cross(c.p3)
        }
        if !closed, let f = nodes.first, let l = nodes.last { a += l.pt.cross(f.pt) / 2 }
        return a
    }
    public mutating func transform(_ m: Affine) {
        for i in nodes.indices { nodes[i].pt = m.apply(nodes[i].pt) }
        if var g = gradient {
            let a = m.apply(Pt(g.x0, g.y0)), b = m.apply(Pt(g.x1, g.y1))
            g.x0 = a.x; g.y0 = a.y; g.x1 = b.x; g.y1 = b.y; gradient = g
        }
    }
    public mutating func reverse() {
        guard nodes.count > 1 else { return }
        // The type of each on-curve must follow its segment to the other end.
        var out = Array(nodes.reversed())
        if closed { out.insert(out.removeLast(), at: 0) }   // keep the same start node
        let on = out.indices.filter { !out[$0].isOff }
        let old = on.map { out[$0].type }
        for (k, i) in on.enumerated() {
            out[i].type = closed ? old[(k + on.count - 1) % on.count] : (k == 0 ? .line : old[k - 1])
        }
        nodes = out
    }
    /// Makes the on-curve node at `index` the start node.
    public mutating func setStart(_ index: Int) {
        guard closed, nodes.indices.contains(index), !nodes[index].isOff else { return }
        nodes = Array(nodes[index...] + nodes[..<index])
    }
    /// Inserts a node on piece `k` at parameter `t` without changing the shape. Returns the new index.
    @discardableResult public mutating func insertNode(piece k: Int, t: Double) -> Int? {
        let ps = pieces
        guard ps.indices.contains(k), t > 0, t < 1 else { return nil }
        let p = ps[k], (a, b) = p.seg.split(t)
        let type: NodeType = p.seg.isLine ? .line : p.seg.n == 3 ? .quad : .curve
        var mid = Node(a.end, type, smooth: !p.seg.isLine)
        if let w0 = nodes[p.from].width ?? stroke?.width, let w1 = nodes[p.to].width ?? stroke?.width, stroke != nil { mid.width = w0 + (w1 - w0) * t }
        if p.seg.isLine { nodes.insert(mid, at: p.from + 1); return p.from + 1 }
        if p.seg.n == 3 {
            let i = p.offs[0]
            nodes[i].pt = a.p1; nodes.insert(contentsOf: [mid, Node(b.p1, .off)], at: i + 1); return i + 1
        }
        let i = p.offs[0]
        nodes[i].pt = a.p1; nodes[i + 1].pt = b.p2
        nodes.insert(contentsOf: [Node(a.p2, .off), mid, Node(b.p1, .off)], at: i + 1)
        return i + 2
    }
    /// Removes an on-curve node, refitting a single segment through the gap so the shape barely moves.
    public mutating func removeNode(_ index: Int) {
        guard nodes.indices.contains(index) else { return }
        if nodes[index].isOff { retract(index); return }
        let ps = pieces
        let inn = ps.first { $0.to == index }, out = ps.first { $0.from == index }
        guard let inn, let out, inn.from != index, out.to != inn.from || ps.count > 2 else {
            if !closed, nodes.count > 1 { // end of an open path
                if index == 0 { let k = nodes.indices.dropFirst().first { !nodes[$0].isOff } ?? nodes.count; nodes.removeFirst(k); if !nodes.isEmpty { nodes[0].type = .line } }
                else { let k = nodes.indices.dropLast().last { !nodes[$0].isOff } ?? -1; nodes.removeLast(nodes.count - 1 - k) }
            } else { nodes = [] }
            return
        }
        var merged: [Node] = []
        if inn.seg.isLine && out.seg.isLine { merged = [Node(nodes[out.to].pt, .line)] }
        else {
            var pts: [Pt] = []
            for i in 0...12 { pts.append(inn.seg.at(Double(i) / 12)) }
            for i in 1...12 { pts.append(out.seg.at(Double(i) / 12)) }
            let s = fitCubic(pts, startTangent: inn.seg.tangent(0), endTangent: out.seg.tangent(1))
            merged = [Node(s.p1, .off), Node(s.p2, .off), Node(nodes[out.to].pt, .curve)]
        }
        var end = nodes[out.to]; end.type = merged.last!.type; merged[merged.count - 1] = end
        var result: [Node] = [], i = out.to
        // Walk from the far end round to the near end, then append the merged segment.
        if closed {
            repeat { result.append(nodes[i]); i = (i + 1) % nodes.count } while i != (inn.from + 1) % nodes.count
            result[0].type = end.type
            result += merged.dropLast()
        } else {
            result = Array(nodes[...inn.from]) + merged + Array(nodes[(out.to + 1)...])
        }
        let start = nodes[0]
        nodes = result
        if closed, let k = nodes.firstIndex(where: { !$0.isOff && $0.pt == start.pt }) { setStart(k) }
    }
    /// Turns the curve owning this handle into a line.
    public mutating func retract(_ off: Int) {
        guard let p = pieces.first(where: { $0.offs.contains(off) }) else { return }
        nodes[p.to].type = .line; nodes[p.to].smooth = false; nodes[p.from].smooth = false
        let all = offRun(containing: off)
        for i in all.sorted(by: >) { nodes.remove(at: i) }
    }
    func offRun(containing i: Int) -> [Int] {
        var r = [i], a = i - 1, b = i + 1
        while a >= 0, nodes[a].isOff { r.append(a); a -= 1 }
        while b < nodes.count, nodes[b].isOff { r.append(b); b += 1 }
        return r
    }
}

public struct Component: Hashable, Sendable {
    public var base: String
    public var m = Affine.identity
    /// Values for the base glyph's smart axes.
    public var smart: [String: Double] = [:]
    /// Keep the position tied to matching anchors.
    public var autoAlign = true
    public var fill: Int?
    public init(_ base: String, _ m: Affine = .identity, autoAlign: Bool = true) { self.base = base; self.m = m; self.autoAlign = autoAlign }
}

public struct Anchor: Hashable, Sendable, Codable {
    public var name: String, x: Double, y: Double
    public init(_ name: String, _ x: Double, _ y: Double) { self.name = name; self.x = x; self.y = y }
    public var pt: Pt { get { Pt(x, y) } set { x = newValue.x; y = newValue.y } }
}

public struct Guide: Hashable, Sendable, Codable {
    public var x: Double, y: Double, angle: Double
    public var name: String?, locked: Bool?
    public init(x: Double, y: Double, angle: Double, name: String? = nil) { self.x = x; self.y = y; self.angle = angle; self.name = name }
}

public struct Hint: Hashable, Sendable, Codable {
    public enum Kind: String, Codable, Sendable { case hstem, vstem, hghostTop, hghostBottom }
    public var kind: Kind
    public var pos: Double, width: Double
    public init(_ kind: Kind, _ pos: Double, _ width: Double) { self.kind = kind; self.pos = pos; self.width = width }
}

/// One step of a manual TrueType instruction list. Points are "path:node" references on the master layer.
public struct TTHint: Hashable, Sendable, Codable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case snap, stem, shift, interpolate, delta }
    public var kind: Kind
    public var a: String, b: String?, c: String?
    public var horizontal = false       // true = works along x
    public var ppem: Int?, steps: Int?  // delta: eighths of a pixel at one size
    public init(_ kind: Kind, a: String, b: String? = nil, c: String? = nil) { self.kind = kind; self.a = a; self.b = b; self.c = c }
}

public struct Annotation: Hashable, Sendable, Codable {
    public var x: Double, y: Double, text: String
    public init(x: Double, y: Double, text: String) { self.x = x; self.y = y; self.text = text }
}

public struct ImageRef: Hashable, Sendable, Codable {
    public var path: String
    public var m: [Double]
    public var alpha: Double
    public init(path: String, m: [Double] = [1, 0, 0, 1, 0, 0], alpha: Double = 0.4) { self.path = path; self.m = m; self.alpha = alpha }
}

public struct Layer: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        case master
        /// Extra master for this glyph only, at a design-space location ("brace layer").
        case intermediate([String: Double])
        /// Replacement outline inside an axis range in design units ("bracket layer").
        case alternate([String: [Double]])
        /// Extreme of smart axes; missing axes sit at their minimum.
        case smart([String: Double])
        case backup
    }
    public var id: String
    public var master: String
    public var kind: Kind
    public var name: String
    public var width: Double
    public var vertWidth: Double?, vertOrigin: Double?
    public var paths: [Path] = []
    public var components: [Component] = []
    public var anchors: [Anchor] = []
    public var guides: [Guide] = []
    public var hints: [Hint] = []
    public var ttHints: [TTHint] = []
    public var background: [Path] = []
    public var annotations: [Annotation] = []
    public var image: ImageRef?
    public init(id: String = Layer.newID(), master: String, kind: Kind = .master, name: String = "", width: Double = 600) {
        self.id = id; self.master = master; self.kind = kind; self.name = name; self.width = width
    }
    public static func newID() -> String { String(UUID().uuidString.prefix(8)) }
    public var isEmpty: Bool { paths.isEmpty && components.isEmpty }
    public func anchor(_ n: String) -> Pt? { anchors.first { $0.name == n }?.pt }
    public mutating func transform(_ m: Affine) {
        for i in paths.indices { paths[i].transform(m) }
        for i in components.indices { components[i].m = components[i].m.then(m) }
        for i in anchors.indices { anchors[i].pt = m.apply(anchors[i].pt) }
        for i in hints.indices {
            let h = hints[i].kind != .vstem
            hints[i].pos = (h ? m.d * hints[i].pos + m.f : m.a * hints[i].pos + m.e)
            hints[i].width *= h ? m.d : m.a
        }
    }
}

public struct SmartAxis: Hashable, Sendable, Codable {
    public var name: String, min: Double, max: Double
    public init(name: String, min: Double = 0, max: Double = 100) { self.name = name; self.min = min; self.max = max }
}

public struct Glyph: Hashable, Sendable, Identifiable {
    public var name: String
    public var unicodes: [UInt32] = []
    public var export = true
    public var layers: [Layer] = []
    /// Metrics keys such as "H", "=o*0.9", "=|n+5", "=60".
    public var leftKey: String?, rightKey: String?, widthKey: String?
    /// Kerning group of the glyph's left and right *side*.
    public var kernLeft: String?, kernRight: String?
    public var category: String?, note: String?, productionName: String?
    public var color: Int?
    public var tags: [String] = []
    public var smartAxes: [SmartAxis] = []
    public init(_ name: String, unicodes: [UInt32] = []) { self.name = name; self.unicodes = unicodes }
    public var id: String { name }
    public func layer(_ master: String) -> Layer? { layers.first { $0.master == master && $0.kind == .master } }
    public func layerIndex(_ master: String) -> Int? { layers.firstIndex { $0.master == master && $0.kind == .master } }
    /// Resolved category: explicit override or database value.
    public var cat: GlyphCategory { category.flatMap(GlyphCategory.init(rawValue:)) ?? GlyphDB.category(name: name, unicode: unicodes.first) }
}

public struct Axis: Hashable, Sendable, Codable {
    public struct Mapping: Hashable, Sendable, Codable {
        public var user: Double, design: Double
        public init(user: Double, design: Double) { self.user = user; self.design = design }
    }
    public var tag: String, name: String
    /// User-space range (what CSS and apps see).
    public var min: Double, def: Double, max: Double
    /// User→design mapping; empty = identity.
    public var map: [Mapping] = []
    public var hidden = false
    public init(tag: String, name: String, min: Double, def: Double, max: Double, map: [Mapping] = []) {
        self.tag = tag; self.name = name; self.min = min; self.def = def; self.max = max; self.map = map
    }
    public func toDesign(_ u: Double) -> Double { piecewise(u, map.map { ($0.user, $0.design) }) }
    public func toUser(_ d: Double) -> Double { piecewise(d, map.map { ($0.design, $0.user) }) }
}

/// Piecewise linear mapping; shifts beyond the ends.
func piecewise(_ v: Double, _ m: [(Double, Double)]) -> Double {
    let m = m.sorted { $0.0 < $1.0 }
    guard let f = m.first, let l = m.last else { return v }
    if v <= f.0 { return v + f.1 - f.0 }
    if v >= l.0 { return v + l.1 - l.0 }
    for (a, b) in zip(m, m.dropFirst()) where v <= b.0 {
        return b.0 == a.0 ? a.1 : a.1 + (b.1 - a.1) * (v - a.0) / (b.0 - a.0)
    }
    return v
}

public struct Zone: Hashable, Sendable, Codable {
    public var pos: Double, size: Double   // size is signed: positive = overshoot above
    public init(_ pos: Double, _ size: Double) { self.pos = pos; self.size = size }
}

public struct Master: Hashable, Sendable, Codable, Identifiable {
    public var id: String
    public var name: String
    /// Design-space coordinates by axis tag.
    public var location: [String: Double] = [:]
    public var ascender = 750.0, capHeight = 700.0, xHeight = 500.0, descender = -250.0
    public var italicAngle = 0.0
    public var zones: [Zone] = []
    public var hStems: [Double] = [], vStems: [Double] = []
    public var guides: [Guide] = []
    public var numbers: [String: Double] = [:]
    public init(id: String = Layer.newID(), name: String, location: [String: Double] = [:]) { self.id = id; self.name = name; self.location = location }
}

public struct Instance: Hashable, Sendable, Codable, Identifiable {
    public var id = Layer.newID()
    public var name: String
    /// User-space coordinates by axis tag.
    public var location: [String: Double] = [:]
    public var export = true
    public var weightClass = 400, widthClass = 5
    public var bold = false, italic = false
    public var params: [String: String] = [:]
    public init(name: String, location: [String: Double] = [:], weightClass: Int = 400) { self.name = name; self.location = location; self.weightClass = weightClass }
}

public struct Feature: Hashable, Sendable, Codable, Identifiable {
    public var id = Layer.newID()
    public var tag: String, code: String
    public var auto = false, enabled = true
    public var names: String?          // stylistic set name
    public init(tag: String, code: String, auto: Bool = false) { self.tag = tag; self.code = code; self.auto = auto }
}

public struct FeaClass: Hashable, Sendable, Codable, Identifiable {
    public var id = Layer.newID()
    public var name: String, glyphs: String
    public var auto = false
    public init(name: String, glyphs: String, auto: Bool = false) { self.name = name; self.glyphs = glyphs; self.auto = auto }
}

public struct RGBA: Hashable, Sendable, Codable {
    public var r: UInt8, g: UInt8, b: UInt8, a: UInt8
    public init(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8 = 255) { self.r = r; self.g = g; self.b = b; self.a = a }
    public var hex: String { String(format: "#%02X%02X%02X%02X", r, g, b, a) }
    public init?(hex: String) {
        var h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        if h.count == 6 { h += "FF" }
        guard h.count == 8, let v = UInt32(h, radix: 16) else { return nil }
        self.init(UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255))
    }
}

public typealias Kerning = [String: [String: Double]]   // first → second → value; groups are "@name"

public struct Font: Hashable, Sendable {
    public var family = "New Font"
    public var versionMajor = 1, versionMinor = 0
    public var upm = 1000.0
    /// Coordinate rounding; 0 keeps fractions.
    public var grid = 1.0
    public var axes: [Axis] = []
    public var masters: [Master] = []
    public var instances: [Instance] = []
    public var glyphs: [Glyph] = [] { didSet { index = nil } }
    public var kerning: [String: Kerning] = [:]
    public var features: [Feature] = []
    public var classes: [FeaClass] = []
    public var prefix = "languagesystem DFLT dflt;\nlanguagesystem latn dflt;\n"
    public var palettes: [[RGBA]] = []
    /// designer, designerURL, manufacturer, manufacturerURL, copyright, trademark, license, licenseURL, description, vendorID, sampleText…
    public var info: [String: String] = [:]
    /// Export overrides, documented in docs/12-export.md.
    public var params: [String: String] = [:]
    /// Arbitrary script/plugin storage.
    public var userData: [String: String] = [:]
    public internal(set) var index: [String: Int]?

    public init() {}
    public static func == (a: Font, b: Font) -> Bool {
        a.family == b.family && a.versionMajor == b.versionMajor && a.versionMinor == b.versionMinor && a.upm == b.upm && a.grid == b.grid
            && a.axes == b.axes && a.masters == b.masters && a.instances == b.instances && a.glyphs == b.glyphs && a.kerning == b.kerning
            && a.features == b.features && a.classes == b.classes && a.prefix == b.prefix && a.palettes == b.palettes && a.info == b.info
            && a.params == b.params && a.userData == b.userData
    }
    public func hash(into h: inout Hasher) { h.combine(family); h.combine(glyphs.count) }

    /// Call once before many lookups on an unchanging font.
    public mutating func buildIndex() {
        index = Dictionary(glyphs.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
    }
    public func glyphIndex(_ name: String) -> Int? {
        if let index { return index[name] }
        return glyphs.firstIndex { $0.name == name }
    }
    /// Restores a name index saved before a change that kept all names.
    public mutating func restoreIndex(_ i: [String: Int]?) { index = i }
    /// Replaces one layer and keeps the name index, so dragging stays fast in large fonts.
    public mutating func setLayer(_ g: Int, _ l: Int, _ layer: Layer) { let i = index; glyphs[g].layers[l] = layer; index = i }
    public func glyph(_ name: String) -> Glyph? { glyphIndex(name).map { glyphs[$0] } }
    public func glyph(unicode u: UInt32) -> Glyph? { glyphs.first { $0.unicodes.contains(u) } }
    public func master(_ id: String) -> Master? { masters.first { $0.id == id } }
    /// The master sitting at every axis default, else the first.
    public var defaultMaster: Master? {
        masters.first { m in axes.allSatisfy { a in abs((m.location[a.tag] ?? a.toDesign(a.def)) - a.toDesign(a.def)) < 1e-6 } } ?? masters.first
    }
    public var versionString: String { "\(versionMajor).\(String(format: "%03d", versionMinor))" }

    /// A new document with one master and a basic Latin set of empty glyphs.
    public static func starter(family: String = "New Font", latin: Bool = true) -> Font {
        var f = Font(); f.family = family
        var m = Master(id: "m1", name: "Regular")
        m.zones = [Zone(750, 15), Zone(700, 15), Zone(500, 15), Zone(0, -15), Zone(-250, -15)]
        f.masters = [m]; f.instances = [Instance(name: "Regular")]
        var names = [".notdef", "space"]
        if latin { names += GlyphDB.basicLatin }
        for n in names {
            var g = Glyph(n, unicodes: GlyphDB.unicode(name: n).map { [$0] } ?? [])
            var l = Layer(id: "m1", master: "m1", width: n == "space" ? 250 : 600)
            if n == ".notdef" { l.paths = notdefPaths(width: 500, height: 700); l.width = 500 }
            g.layers = [l]; f.glyphs.append(g)
        }
        return f
    }
}

func notdefPaths(width w: Double, height h: Double) -> [Path] {
    func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ ccw: Bool) -> Path {
        var p = Path([Node(x0, y0), Node(x1, y0), Node(x1, y1), Node(x0, y1)]); if !ccw { p.reverse() }; return p
    }
    return [box(50, 0, w - 50, h, true), box(100, 50, w - 100, h - 50, false)]
}
