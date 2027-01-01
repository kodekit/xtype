import Foundation

// Native ".xtype" format: one JSON file with sorted keys and one short string per node, so Git diffs stay readable.

func fmt(_ v: Double) -> String {
    let r = (v * 1000).rounded() / 1000
    return r == r.rounded() && abs(r) < 1e15 ? String(Int(r)) : String(r)
}

extension Node: Codable {
    public init(from d: Decoder) throws {
        let s = try d.singleValueContainer().decode(String.self)
        let f = s.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard f.count >= 3, let x = Double(f[0]), let y = Double(f[1]), x.isFinite, y.isFinite, let t = NodeType(rawValue: String(f[2].prefix(1)))
        else { throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "Bad node “\(s)”")) }
        self.init(x, y, t, smooth: f[2].hasSuffix("s"))
        for e in f.dropFirst(3) {
            if e.hasPrefix("r=") { radius = Double(e.dropFirst(2)) ?? 0 }
            else if e.hasPrefix("w=") { width = Double(e.dropFirst(2)) }
            else if e.hasPrefix("n=") { name = String(e.dropFirst(2)).removingPercentEncoding }
        }
    }
    public func encode(to e: Encoder) throws {
        var s = "\(fmt(x)) \(fmt(y)) \(type.rawValue)\(smooth ? "s" : "")"
        if radius != 0 { s += " r=\(fmt(radius))" }
        if let width { s += " w=\(fmt(width))" }
        if let name { s += " n=\(name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }
        var c = e.singleValueContainer(); try c.encode(s)
    }
}

/// Small helper: encode only values that differ from the default.
struct AnyKey: CodingKey {
    var stringValue: String; var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}
extension KeyedEncodingContainer where K == AnyKey {
    mutating func put<T: Encodable & Equatable>(_ k: String, _ v: T, unless d: T) throws { if v != d { try encode(v, forKey: AnyKey(k)) } }
    mutating func put<T: Encodable>(_ k: String, _ v: T?) throws { try encodeIfPresent(v, forKey: AnyKey(k)) }
}
extension KeyedDecodingContainer where K == AnyKey {
    func get<T: Decodable>(_ k: String, _ d: T) throws -> T { try decodeIfPresent(T.self, forKey: AnyKey(k)) ?? d }
    func opt<T: Decodable>(_ k: String) throws -> T? { try decodeIfPresent(T.self, forKey: AnyKey(k)) }
}

extension Path: Codable {
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: AnyKey.self)
        self.init(try c.get("nodes", []), closed: try c.get("closed", true))
        stroke = try c.opt("stroke"); fill = try c.opt("fill"); gradient = try c.opt("gradient")
        if closed, let f = nodes.first, f.isOff, let k = nodes.firstIndex(where: { !$0.isOff }) { nodes = Array(nodes[k...] + nodes[..<k]) }
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: AnyKey.self)
        try c.encode(nodes, forKey: AnyKey("nodes")); try c.put("closed", closed, unless: true)
        try c.put("stroke", stroke); try c.put("fill", fill); try c.put("gradient", gradient)
    }
}
extension Affine: Codable {
    public init(from d: Decoder) throws {
        let v = try d.singleValueContainer().decode([Double].self)
        guard v.count == 6 else { throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "Transform needs 6 numbers")) }
        self.init(v[0], v[1], v[2], v[3], v[4], v[5])
    }
    public func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(array) }
}
extension Component: Codable {
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: AnyKey.self)
        self.init(try c.decode(String.self, forKey: AnyKey("base")), try c.get("transform", .identity), autoAlign: try c.get("auto", true))
        smart = try c.get("smart", [:]); fill = try c.opt("fill")
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: AnyKey.self)
        try c.encode(base, forKey: AnyKey("base")); try c.put("transform", m, unless: .identity); try c.put("auto", autoAlign, unless: true)
        try c.put("smart", smart, unless: [:]); try c.put("fill", fill)
    }
}

extension Layer: Codable {
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: AnyKey.self)
        let id: String = try c.decode(String.self, forKey: AnyKey("id"))
        var kind = Kind.master
        if let l: [String: Double] = try c.opt("intermediate") { kind = .intermediate(l) }
        else if let r: [String: [Double]] = try c.opt("alternate") { kind = .alternate(r.filter { $0.value.count == 2 }) }
        else if let s: [String: Double] = try c.opt("smart") { kind = .smart(s) }
        else if try c.get("backup", false) { kind = .backup }
        self.init(id: id, master: try c.get("master", id), kind: kind, name: try c.get("name", ""), width: try c.get("width", 600))
        vertWidth = try c.opt("vertWidth"); vertOrigin = try c.opt("vertOrigin")
        paths = try c.get("paths", []); components = try c.get("components", []); anchors = try c.get("anchors", [])
        guides = try c.get("guides", []); hints = try c.get("hints", []); ttHints = try c.get("ttHints", [])
        background = try c.get("background", []); annotations = try c.get("annotations", []); image = try c.opt("image")
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: AnyKey.self)
        try c.encode(id, forKey: AnyKey("id")); try c.put("master", master, unless: id); try c.put("name", name, unless: "")
        try c.encode(width, forKey: AnyKey("width")); try c.put("vertWidth", vertWidth); try c.put("vertOrigin", vertOrigin)
        switch kind {
        case .master: break
        case .intermediate(let l): try c.encode(l, forKey: AnyKey("intermediate"))
        case .alternate(let r): try c.encode(r, forKey: AnyKey("alternate"))
        case .smart(let s): try c.encode(s, forKey: AnyKey("smart"))
        case .backup: try c.encode(true, forKey: AnyKey("backup"))
        }
        try c.put("paths", paths, unless: []); try c.put("components", components, unless: []); try c.put("anchors", anchors, unless: [])
        try c.put("guides", guides, unless: []); try c.put("hints", hints, unless: []); try c.put("ttHints", ttHints, unless: [])
        try c.put("background", background, unless: []); try c.put("annotations", annotations, unless: []); try c.put("image", image)
    }
}
extension Glyph: Codable {
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: AnyKey.self)
        self.init(try c.decode(String.self, forKey: AnyKey("name")))
        unicodes = (try c.get("unicodes", [String]())).compactMap { UInt32($0, radix: 16) }
        export = try c.get("export", true); layers = try c.get("layers", [])
        leftKey = try c.opt("leftKey"); rightKey = try c.opt("rightKey"); widthKey = try c.opt("widthKey")
        kernLeft = try c.opt("kernLeft"); kernRight = try c.opt("kernRight"); category = try c.opt("category"); note = try c.opt("note")
        productionName = try c.opt("productionName"); color = try c.opt("color"); tags = try c.get("tags", []); smartAxes = try c.get("smartAxes", [])
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: AnyKey.self)
        try c.encode(name, forKey: AnyKey("name")); try c.put("unicodes", unicodes.map { String(format: "%04X", $0) }, unless: [])
        try c.put("export", export, unless: true); try c.encode(layers, forKey: AnyKey("layers"))
        try c.put("leftKey", leftKey); try c.put("rightKey", rightKey); try c.put("widthKey", widthKey)
        try c.put("kernLeft", kernLeft); try c.put("kernRight", kernRight); try c.put("category", category); try c.put("note", note)
        try c.put("productionName", productionName); try c.put("color", color); try c.put("tags", tags, unless: []); try c.put("smartAxes", smartAxes, unless: [])
    }
}
extension Font: Codable {
    public static let formatVersion = 1
    public init(from d: Decoder) throws {
        self.init()
        let c = try d.container(keyedBy: AnyKey.self)
        let v: Int = try c.get("format", 1)
        guard v <= Font.formatVersion else { throw FontError("This file was saved by a newer version of XType (format \(v)).") }
        family = try c.get("family", family); versionMajor = try c.get("versionMajor", 1); versionMinor = try c.get("versionMinor", 0)
        upm = try c.get("upm", 1000); grid = try c.get("grid", 1); axes = try c.get("axes", []); masters = try c.get("masters", [])
        instances = try c.get("instances", []); glyphs = try c.get("glyphs", []); kerning = try c.get("kerning", [:])
        features = try c.get("features", []); classes = try c.get("classes", []); prefix = try c.get("prefix", "")
        palettes = (try c.get("palettes", [[String]]())).map { $0.compactMap(RGBA.init(hex:)) }
        info = try c.get("info", [:]); params = try c.get("params", [:]); userData = try c.get("userData", [:])
        guard !masters.isEmpty else { throw FontError("The file contains no masters.") }
        guard (16...16384).contains(upm) else { throw FontError("Units per em must be between 16 and 16384.") }
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: AnyKey.self)
        try c.encode(Font.formatVersion, forKey: AnyKey("format")); try c.encode(family, forKey: AnyKey("family"))
        try c.encode(versionMajor, forKey: AnyKey("versionMajor")); try c.encode(versionMinor, forKey: AnyKey("versionMinor"))
        try c.encode(upm, forKey: AnyKey("upm")); try c.put("grid", grid, unless: 1); try c.put("axes", axes, unless: [])
        try c.encode(masters, forKey: AnyKey("masters")); try c.put("instances", instances, unless: []); try c.encode(glyphs, forKey: AnyKey("glyphs"))
        try c.put("kerning", kerning, unless: [:]); try c.put("features", features, unless: []); try c.put("classes", classes, unless: [])
        try c.put("prefix", prefix, unless: ""); try c.put("palettes", palettes.map { $0.map(\.hex) }, unless: [])
        try c.put("info", info, unless: [:]); try c.put("params", params, unless: [:]); try c.put("userData", userData, unless: [:])
    }
    public func data() throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try e.encode(self)
    }
    public init(data: Data) throws {
        do { self = try JSONDecoder().decode(Font.self, from: data) } catch let e as DecodingError {
            let c: DecodingError.Context; var what = "has an unexpected value"
            switch e { case .keyNotFound(let k, let x): c = x; what = "lacks “\(k.stringValue)”"; case .valueNotFound(_, let x), .typeMismatch(_, let x), .dataCorrupted(let x): c = x; @unknown default: throw e }
            let at = c.codingPath.map { $0.intValue.map { "\($0 + 1)" } ?? $0.stringValue }.joined(separator: " › "); throw FontError(at.isEmpty ? "This is not a readable XType file." : "The XType file is damaged: \(at) \(what).") }
    }
}

public struct FontError: Error, LocalizedError, CustomStringConvertible, Sendable {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
    public var description: String { message }
}
