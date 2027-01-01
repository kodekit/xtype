import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Minimal XML tree. External entities are never loaded.
public final class XMLNode0: NSObject, XMLParserDelegate {
    public var name = "", attr: [String: String] = [:], kids: [XMLNode0] = [], text = ""
    private var stack: [XMLNode0] = [], root: XMLNode0?
    public static func parse(_ d: Data) throws -> XMLNode0 {
        let h = XMLNode0(), p = XMLParser(data: d); p.shouldResolveExternalEntities = false; p.delegate = h
        guard p.parse(), h.stack.isEmpty, let r = h.root else { throw FontError("The file is not valid XML\(p.parserError.map { ": \($0.localizedDescription)" } ?? "").") }; return r
    }
    public func parser(_ p: XMLParser, didStartElement n: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        let x = XMLNode0(); x.name = n.split(separator: ":").last.map(String.init) ?? n; x.attr = a; if let l = stack.last { l.kids.append(x) } else if root == nil { root = x }; stack.append(x) }
    public func parser(_ p: XMLParser, didEndElement n: String, namespaceURI: String?, qualifiedName: String?) { _ = stack.popLast() }
    public func parser(_ p: XMLParser, foundCharacters s: String) { stack.last?.text += s }
    public func first(_ n: String) -> XMLNode0? { kids.first { $0.name == n } }
    public func all(_ n: String) -> [XMLNode0] { kids.filter { $0.name == n } }
    func num(_ k: String, _ d: Double = 0) -> Double { attr[k].flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } ?? d }
}
func xmlEscape(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }

public enum UFO {
    static func plist(_ u: URL) -> Any? { (try? Data(contentsOf: u)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } }
    static func dbl(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
    static let infoMap = [("copyright", "copyright"), ("trademark", "trademark"), ("openTypeNameDesigner", "designer"), ("openTypeNameDesignerURL", "designerURL"), ("openTypeNameManufacturer", "manufacturer"), ("openTypeNameManufacturerURL", "manufacturerURL"), ("openTypeNameLicense", "license"), ("openTypeNameLicenseURL", "licenseURL"), ("openTypeNameDescription", "description"), ("openTypeNameSampleText", "sampleText"), ("openTypeOS2VendorID", "vendorID")]
    static let paramMap = [("openTypeOS2TypoAscender", "typoAscender"), ("openTypeOS2TypoDescender", "typoDescender"), ("openTypeOS2TypoLineGap", "typoLineGap"), ("openTypeHheaAscender", "hheaAscender"), ("openTypeHheaDescender", "hheaDescender"), ("openTypeHheaLineGap", "hheaLineGap"), ("openTypeOS2WinAscent", "winAscent"), ("openTypeOS2WinDescent", "winDescent"), ("postscriptUnderlinePosition", "underlinePosition"), ("postscriptUnderlineThickness", "underlineThickness")]

    public static func read(_ url: URL) throws -> Font { var f = Font(); f.prefix = ""; f.masters = [Master(id: "m1", name: "Regular")]; try load(url, master: 0, into: &f, primary: true); f.instances = [Instance(name: f.masters[0].name)]; return f }

    static func load(_ url: URL, master mi: Int, into f: inout Font, primary: Bool) throws {
        guard let meta = plist(url.appendingPathComponent("metainfo.plist")) as? [String: Any], let v = dbl(meta["formatVersion"]), v >= 2 else { throw FontError("“\(url.lastPathComponent)” is not a UFO 2 or 3.") }
        let info = plist(url.appendingPathComponent("fontinfo.plist")) as? [String: Any] ?? [:], lib = plist(url.appendingPathComponent("lib.plist")) as? [String: Any] ?? [:], id = f.masters[mi].id
        f.masters[mi].ascender = dbl(info["ascender"]) ?? 750; f.masters[mi].descender = dbl(info["descender"]) ?? -250; f.masters[mi].xHeight = dbl(info["xHeight"]) ?? 500; f.masters[mi].capHeight = dbl(info["capHeight"]) ?? 700; f.masters[mi].italicAngle = dbl(info["italicAngle"]) ?? 0
        if let s = info["styleName"] as? String { f.masters[mi].name = s }
        let bl = (info["postscriptBlueValues"] as? [NSNumber] ?? []).map(\.doubleValue), ob = (info["postscriptOtherBlues"] as? [NSNumber] ?? []).map(\.doubleValue)
        for (k, x) in stride(from: 0, to: bl.count - 1, by: 2).enumerated() { f.masters[mi].zones.append(k == 0 ? Zone(bl[x + 1], bl[x] - bl[x + 1]) : Zone(bl[x], bl[x + 1] - bl[x])) }
        for x in stride(from: 0, to: ob.count - 1, by: 2) { f.masters[mi].zones.append(Zone(ob[x + 1], ob[x] - ob[x + 1])) }
        f.masters[mi].hStems = (info["postscriptStemSnapH"] as? [NSNumber] ?? []).map(\.doubleValue); f.masters[mi].vStems = (info["postscriptStemSnapV"] as? [NSNumber] ?? []).map(\.doubleValue)
        if primary {
            f.family = info["familyName"] as? String ?? f.family; f.upm = dbl(info["unitsPerEm"]) ?? 1000; f.versionMajor = Int(dbl(info["versionMajor"]) ?? 1); f.versionMinor = Int(dbl(info["versionMinor"]) ?? 0)
            for (a, b) in infoMap { if let s = info[a] as? String, !s.isEmpty { f.info[b] = s } }; for (a, b) in paramMap { if let x = dbl(info[a]) { f.params[b] = fmt(x) } }
            if let t = try? String(contentsOf: url.appendingPathComponent("features.fea"), encoding: .utf8) { splitFeatures(t, &f) }
        }
        // kerning and groups
        let groups = plist(url.appendingPathComponent("groups.plist")) as? [String: [String]] ?? [:]
        func short(_ s: String) -> String { for p in ["public.kern1.", "public.kern2.", "@MMK_L_", "@MMK_R_"] where s.hasPrefix(p) { return "@" + s.dropFirst(p.count) }; return s }
        if let k = plist(url.appendingPathComponent("kerning.plist")) as? [String: [String: NSNumber]] { f.kerning[id] = Dictionary(k.map { (short($0), Dictionary($1.map { (short($0), $1.doubleValue) }, uniquingKeysWith: { a, _ in a })) }, uniquingKeysWith: { $0.merging($1) { a, _ in a } }) }
        // glyphs
        var dir = url.appendingPathComponent("glyphs")
        if let lc = plist(url.appendingPathComponent("layercontents.plist")) as? [[String]], let d = lc.first(where: { $0.first == "public.default" }) ?? lc.first, d.count == 2, safe(d[1]) { dir = url.appendingPathComponent(d[1]) }
        guard let contents = plist(dir.appendingPathComponent("contents.plist")) as? [String: String] else { throw FontError("“\(url.lastPathComponent)” has no glyph list.") }
        f.buildIndex(); var pos = f.index!
        let order = lib["public.glyphOrder"] as? [String] ?? [], seen = Set(order), names = order.filter { contents[$0] != nil } + contents.keys.filter { !seen.contains($0) }.sorted(), skip = Set(lib["public.skipExportGlyphs"] as? [String] ?? []), prod = lib["public.postscriptNames"] as? [String: String] ?? [:]
        for n in names {
            guard let file = contents[n], safe(file), let d = try? Data(contentsOf: dir.appendingPathComponent(file)) else { continue }
            let (l, u, note) = try glif(d, master: id)
            if let i = pos[n] { if !f.glyphs[i].layers.contains(where: { $0.master == id && $0.kind == .master }) { f.glyphs[i].layers.append(l) } }
            else { var g = Glyph(n, unicodes: u); g.layers = [l]; g.export = !skip.contains(n); g.note = note; g.productionName = prod[n]; pos[n] = f.glyphs.count; f.glyphs.append(g) }
        }
        if primary { for (g, m) in groups { let r = g.hasPrefix("public.kern1.") || g.hasPrefix("@MMK_L_"), l = g.hasPrefix("public.kern2.") || g.hasPrefix("@MMK_R_"); guard r || l else { f.classes.append(FeaClass(name: FeatureGenerator.safe(g), glyphs: m.joined(separator: " "))); continue }; for n in m { if let i = pos[n] { if r { f.glyphs[i].kernRight = String(short(g).dropFirst()) } else { f.glyphs[i].kernLeft = String(short(g).dropFirst()) } } } } }
    }
    /// File names inside a UFO must not escape the package.
    static func safe(_ s: String) -> Bool { !s.contains("/") && !s.contains("\\") && s != ".." && !s.isEmpty }
    static func splitFeatures(_ t: String, _ f: inout Font) {
        var rest = "", i = t.startIndex; f.features = []
        // Pull out top-level "feature xxxx { … } xxxx;" blocks; everything else is prefix code.
        while let r = t.range(of: #"(?m)^[ \t]*feature\s+(\w{1,4})\s*(useExtension\s*)?\{"#, options: .regularExpression, range: i..<t.endIndex) {
            let tag = String(t[r]).replacingOccurrences(of: "{", with: " ").split(whereSeparator: \.isWhitespace)[1]
            guard let e = t.range(of: #"\}\s*"# + tag + #"\s*;"#, options: .regularExpression, range: r.upperBound..<t.endIndex) else { break }
            rest += t[i..<r.lowerBound]; let code = t[r.upperBound..<e.lowerBound].trimmingCharacters(in: .newlines)
            if let k = f.features.firstIndex(where: { $0.tag == tag }) { f.features[k].code += "\n" + code } else { f.features.append(Feature(tag: String(tag), code: code)) }; i = e.upperBound
        }
        rest += t[i...]; f.prefix = rest.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }
    static func glif(_ d: Data, master: String) throws -> (Layer, [UInt32], String?) {
        let r = try XMLNode0.parse(d); var l = Layer(id: master, master: master, width: r.first("advance")?.num("width") ?? 0); if let a = r.first("advance"), a.attr["height"] != nil { l.vertWidth = a.num("height") }
        for c in r.first("outline")?.kids ?? [] {
            if c.name == "component", let b = c.attr["base"] { l.components.append(Component(b, Affine(c.num("xScale", 1), c.num("xyScale"), c.num("yxScale"), c.num("yScale", 1), c.num("xOffset"), c.num("yOffset")), autoAlign: false)) }
            else if c.name == "contour" {
                let p = c.all("point"); if p.count == 1, let n = p[0].attr["name"], p[0].attr["type"] == "move" { l.anchors.append(Anchor(n, p[0].num("x"), p[0].num("y"))); continue }
                let open = p.first?.attr["type"] == "move"
                var n = p.map { q -> Node in let t = q.attr["type"]; var x = Node(q.num("x"), q.num("y"), t == "line" || t == "move" ? .line : t == "curve" ? .curve : t == "qcurve" ? .quad : .off, smooth: q.attr["smooth"] == "yes"); x.name = q.attr["name"]; return x }
                if n.isEmpty { continue }
                if let k = n.firstIndex(where: { !$0.isOff }) { if !open { n = Array(n[k...] + n[..<k]) } } else { n.insert(Node(n[0].pt.lerp(n.last!.pt, 0.5), .quad, smooth: true), at: 0) }
                l.paths.append(Path(n, closed: !open))
            }
        }
        for a in r.all("anchor") { l.anchors.append(Anchor(a.attr["name"] ?? "anchor", a.num("x"), a.num("y"))) }
        for g in r.all("guideline") { l.guides.append(Guide(x: g.num("x"), y: g.num("y"), angle: g.num("angle"), name: g.attr["name"])) }
        return (l, r.all("unicode").compactMap { $0.attr["hex"].flatMap { UInt32($0, radix: 16) } }, r.first("note")?.text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: Designspace
    public static func readDesignspace(_ url: URL) throws -> (Font, [String]) {
        let r = try XMLNode0.parse(try Data(contentsOf: url)), base = url.deletingLastPathComponent(); var f = Font(), notes: [String] = []; f.prefix = ""
        for a in r.first("axes")?.all("axis") ?? [] { var x = Axis(tag: a.attr["tag"] ?? "xxxx", name: a.attr["name"] ?? "Axis", min: a.num("minimum"), def: a.num("default"), max: a.num("maximum")); x.map = a.all("map").map { .init(user: $0.num("input"), design: $0.num("output")) }; x.hidden = a.attr["hidden"] == "1"; f.axes.append(x) }
        func loc(_ n: XMLNode0) -> [String: Double] { var o: [String: Double] = [:]; for a in f.axes { o[a.tag] = a.toDesign(a.def) }; for d in n.first("location")?.all("dimension") ?? [] { if let a = f.axes.first(where: { $0.name == d.attr["name"] }) { o[a.tag] = d.num("xvalue") } }; return o }
        var src = r.first("sources")?.all("source") ?? []; let d = Dictionary(f.axes.map { ($0.tag, $0.toDesign($0.def)) }, uniquingKeysWith: { a, _ in a })
        if let k = src.firstIndex(where: { loc($0) == d && $0.attr["layer"] == nil }) { src.insert(src.remove(at: k), at: 0) }
        guard !src.isEmpty else { throw FontError("The designspace lists no sources.") }
        for (k, s) in src.filter({ $0.attr["layer"] == nil }).enumerated() {
            f.masters.append(Master(id: "m\(k + 1)", name: s.attr["stylename"] ?? "Master \(k + 1)", location: loc(s))); let u = base.appendingPathComponent(s.attr["filename"] ?? ""); let nm = f.masters[k].name
            try load(u, master: k, into: &f, primary: k == 0); if let sn = s.attr["stylename"] { f.masters[k].name = sn } else if f.masters[k].name.isEmpty { f.masters[k].name = nm }
        }
        f.buildIndex()
        for s in src { guard let ln = s.attr["layer"], let fn = s.attr["filename"] else { continue }; let u = base.appendingPathComponent(fn)
            guard let lc = plist(u.appendingPathComponent("layercontents.plist")) as? [[String]], let dn = lc.first(where: { $0.first == ln })?.last, safe(dn), let c = plist(u.appendingPathComponent(dn).appendingPathComponent("contents.plist")) as? [String: String] else { notes.append("Layer “\(ln)” was not found."); continue }
            let at = loc(s), host = f.masters[0].id
            for (n, file) in c where safe(file) { if let i = f.glyphIndex(n), let dt = try? Data(contentsOf: u.appendingPathComponent(dn).appendingPathComponent(file)) { var l = try glif(dt, master: host).0; l.id = Layer.newID(); l.kind = .intermediate(at); f.glyphs[i].layers.append(l) } } }
        for i in r.first("instances")?.all("instance") ?? [] { var x = Instance(name: i.attr["stylename"] ?? "Instance"); let l = loc(i); for a in f.axes { x.location[a.tag] = (a.toUser(l[a.tag]!) * 1000).rounded() / 1000 }; if let w = x.location["wght"] { x.weightClass = Int(max(1, min(1000, w))) }; f.instances.append(x) }
        // Substitution rules become alternate layers
        for rule in r.first("rules")?.all("rule") ?? [] {
            let sets = rule.all("conditionset").isEmpty ? [rule] : rule.all("conditionset")
            for cs in sets { var rg: [String: [Double]] = [:]; for c in cs.all("condition") { if let a = f.axes.first(where: { $0.name == c.attr["name"] }) { rg[a.tag] = [c.num("minimum", min(a.toDesign(a.min), a.toDesign(a.max))), c.num("maximum", max(a.toDesign(a.min), a.toDesign(a.max)))] } }
                for s in rule.all("sub") { guard let a = s.attr["name"], let b = s.attr["with"], let i = f.glyphIndex(a), let g = f.glyph(b) else { continue }; for l in g.layers where l.kind == .master { var x = l; x.id = Layer.newID(); x.kind = .alternate(rg); x.name = b; f.glyphs[i].layers.append(x) } } } }
        f.index = nil; return (f, notes)
    }

    // MARK: Writing
    static func write(_ v: Any, _ u: URL) throws { try PropertyListSerialization.data(fromPropertyList: v, format: .xml, options: 0).write(to: u, options: .atomic) }
    static func fileName(_ n: String, _ used: inout Set<String>) -> String {
        var s = ""; for (i, c) in n.enumerated() { if i == 0 && c == "." { s += "_" } else if c.isUppercase { s += "\(c)_" } else if c.isASCII && (c.isLetter || c.isNumber || "._-".contains(c)) { s.append(c) } else { s += "_" } }
        if ["con", "prn", "aux", "nul", "com1", "lpt1"].contains(s.lowercased().split(separator: ".").first.map(String.init) ?? "") { s = "_" + s }
        s = String(s.prefix(200)); var o = s, k = 1; while !used.insert(o.lowercased()).inserted { o = s + String(format: "%03d", k); k += 1 }; return o + ".glif"
    }
    static func glifText(_ g: Glyph, _ l: Layer, _ f: Font) -> String {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<glyph name=\"\(xmlEscape(g.name))\" format=\"2\">\n  <advance width=\"\(fmt(l.width))\"\(l.vertWidth.map { " height=\"\(fmt($0))\"" } ?? "")/>\n"
        for u in g.unicodes { s += String(format: "  <unicode hex=\"%04X\"/>\n", u) }; if let n = g.note, !n.isEmpty { s += "  <note>\(xmlEscape(n))</note>\n" }
        for a in l.anchors { s += "  <anchor x=\"\(fmt(a.x))\" y=\"\(fmt(a.y))\" name=\"\(xmlEscape(a.name))\"/>\n" }; for g in l.guides { s += "  <guideline x=\"\(fmt(g.x))\" y=\"\(fmt(g.y))\" angle=\"\(fmt((g.angle.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)))\"\(g.name.map { " name=\"\(xmlEscape($0))\"" } ?? "")/>\n" }
        let paths = PathOps.expandLive(l.paths); if paths.isEmpty && l.components.isEmpty { return s + "</glyph>\n" }; s += "  <outline>\n"
        for p in paths { s += "    <contour>\n"; for (i, n) in p.nodes.enumerated() { let t = !p.closed && i == 0 ? "move" : n.type == .line ? "line" : n.type == .curve ? "curve" : n.type == .quad ? "qcurve" : nil; s += "      <point x=\"\(fmt(n.x))\" y=\"\(fmt(n.y))\"\(t.map { " type=\"\($0)\"" } ?? "")\(n.smooth && t != nil ? " smooth=\"yes\"" : "")\(n.name.map { " name=\"\(xmlEscape($0))\"" } ?? "")/>\n" }; s += "    </contour>\n" }
        for c in f.aligned(l, at: f.location(ofMaster: l.master)).components { let d = zip(["xScale", "xyScale", "yxScale", "yScale", "xOffset", "yOffset"], c.m.array).filter { $0.1 != (["xScale", "yScale"].contains($0.0) ? 1 : 0) }.map { " \($0.0)=\"\(fmt($0.1))\"" }.joined(); s += "    <component base=\"\(xmlEscape(c.base))\"\(d)/>\n" }
        return s + "  </outline>\n</glyph>\n"
    }
    public static func save(_ f: Font, master m: Master, to url: URL) throws {
        // Build beside the target, then swap, so a failed save never damages an existing UFO.
        let fm = FileManager.default, tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString.prefix(6))"); defer { try? fm.removeItem(at: tmp) }
        try fm.createDirectory(at: tmp.appendingPathComponent("glyphs"), withIntermediateDirectories: true)
        try write(["creator": "XType", "formatVersion": 3] as [String: Any], tmp.appendingPathComponent("metainfo.plist"))
        var info: [String: Any] = ["familyName": f.family, "styleName": m.name, "unitsPerEm": Int(f.upm), "versionMajor": f.versionMajor, "versionMinor": f.versionMinor, "ascender": Int(m.ascender.rounded()), "descender": Int(m.descender.rounded()), "xHeight": Int(m.xHeight.rounded()), "capHeight": Int(m.capHeight.rounded()), "italicAngle": m.italicAngle]
        for (a, b) in infoMap { if let v = f.info[b], !v.isEmpty { info[a] = v } }; for (a, b) in paramMap { if let v = f.params[b].flatMap(Double.init) { info[a] = Int(v.rounded()) } }
        let pos = m.zones.filter { $0.size > 0 || $0.pos == 0 }.map { [min($0.pos, $0.pos + $0.size), max($0.pos, $0.pos + $0.size)] }.sorted { $0[0] < $1[0] }, neg = m.zones.filter { $0.size < 0 && $0.pos != 0 }.map { [$0.pos + $0.size, $0.pos] }.sorted { $0[0] < $1[0] }
        if pos.contains(where: { $0[1] == 0 }) { info["postscriptBlueValues"] = pos.prefix(7).flatMap { $0 }.map { Int($0.rounded()) }; info["postscriptOtherBlues"] = neg.prefix(5).flatMap { $0 }.map { Int($0.rounded()) } }
        if !m.hStems.isEmpty { info["postscriptStemSnapH"] = m.hStems.prefix(12).map { Int($0.rounded()) }.sorted() }; if !m.vStems.isEmpty { info["postscriptStemSnapV"] = m.vStems.prefix(12).map { Int($0.rounded()) }.sorted() }
        try write(info, tmp.appendingPathComponent("fontinfo.plist"))
        var groups: [String: [String]] = [:]; for g in f.glyphs { if let k = g.kernRight { groups["public.kern1." + k, default: []].append(g.name) }; if let k = g.kernLeft { groups["public.kern2." + k, default: []].append(g.name) } }; if !groups.isEmpty { try write(groups, tmp.appendingPathComponent("groups.plist")) }
        if let k = f.kerning[m.id], !k.isEmpty { var o: [String: [String: Double]] = [:]; for (a, r) in k { var x: [String: Double] = [:]; for (b, v) in r { x[b.hasPrefix("@") ? "public.kern2." + b.dropFirst() : b] = v }; o[a.hasPrefix("@") ? "public.kern1." + a.dropFirst() : a] = x }; try write(o, tmp.appendingPathComponent("kerning.plist")) }
        var lib: [String: Any] = ["public.glyphOrder": f.glyphs.map(\.name)]; let sk = f.glyphs.filter { !$0.export }.map(\.name); if !sk.isEmpty { lib["public.skipExportGlyphs"] = sk }; let pn = Dictionary(f.glyphs.compactMap { g in g.productionName.map { (g.name, $0) } }, uniquingKeysWith: { a, _ in a }); if !pn.isEmpty { lib["public.postscriptNames"] = pn }; try write(lib, tmp.appendingPathComponent("lib.plist"))
        let fea = f.prefix + f.classes.map { "@\($0.name) = [\($0.glyphs)];\n" }.joined() + f.features.filter(\.enabled).map { "\nfeature \($0.tag) {\n\($0.code)\n} \($0.tag);\n" }.joined(); if !fea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { try Data(fea.utf8).write(to: tmp.appendingPathComponent("features.fea")) }
        try write([["public.default", "glyphs"]], tmp.appendingPathComponent("layercontents.plist"))
        var used = Set<String>(), c: [String: String] = [:]; var q = f; q.buildIndex()
        for g in f.glyphs { guard let l = g.layer(m.id) else { continue }; let n = fileName(g.name, &used); c[g.name] = n; try Data(glifText(g, l, q).utf8).write(to: tmp.appendingPathComponent("glyphs/" + n)) }
        try write(c, tmp.appendingPathComponent("glyphs/contents.plist"))
        guard fm.fileExists(atPath: url.path) else { try fm.moveItem(at: tmp, to: url); return }
        let old = tmp.appendingPathExtension("old"); try fm.moveItem(at: url, to: old)
        do { try fm.moveItem(at: tmp, to: url) } catch { try? fm.moveItem(at: old, to: url); throw error }
        try? fm.removeItem(at: old)
    }
    public static func saveDesignspace(_ f: Font, to url: URL) throws {
        let base = url.deletingLastPathComponent(), fam = f.family.filter { $0 != " " && $0 != "/" }; var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<designspace format=\"4.1\">\n  <axes>\n"
        for a in f.axes { s += "    <axis tag=\"\(a.tag)\" name=\"\(xmlEscape(a.name))\" minimum=\"\(fmt(a.min))\" default=\"\(fmt(a.def))\" maximum=\"\(fmt(a.max))\"\(a.hidden ? " hidden=\"1\"" : "")\(a.map.isEmpty ? "/>" : ">" + a.map.map { "\n      <map input=\"\(fmt($0.user))\" output=\"\(fmt($0.design))\"/>" }.joined() + "\n    </axis>")\n" }
        func loc(_ d: [String: Double]) -> String { "      <location>\n" + f.axes.map { "        <dimension name=\"\(xmlEscape($0.name))\" xvalue=\"\(fmt(d[$0.tag] ?? $0.toDesign($0.def)))\"/>\n" }.joined() + "      </location>\n" }
        s += "  </axes>\n  <sources>\n"; var files = Set<String>()
        for m in f.masters { var n = "\(fam)-\(m.name.filter { $0 != " " && $0 != "/" })"; if !files.insert(n).inserted { n += "-\(m.id)"; files.insert(n) }; try save(f, master: m, to: base.appendingPathComponent(n + ".ufo")); s += "    <source filename=\"\(xmlEscape(n)).ufo\" familyname=\"\(xmlEscape(f.family))\" stylename=\"\(xmlEscape(m.name))\">\n\(loc(f.designLocation(m)))    </source>\n" }
        s += "  </sources>\n  <instances>\n"; for i in f.instances { var d: [String: Double] = [:]; for a in f.axes { d[a.tag] = a.toDesign(i.location[a.tag] ?? a.def) }; s += "    <instance familyname=\"\(xmlEscape(f.family))\" stylename=\"\(xmlEscape(i.name))\">\n\(loc(d))    </instance>\n" }
        try Data((s + "  </instances>\n</designspace>\n").utf8).write(to: url, options: .atomic)
    }
}

/// SVG artwork → outlines.
public enum SVGImport {
    public static func paths(_ d: Data, height: Double) throws -> [Path] {
        let r = try XMLNode0.parse(d); var out: [Path] = []; let vb = (r.attr["viewBox"] ?? "").split(whereSeparator: { " ,".contains($0) }).compactMap { Double($0) }, h = vb.count == 4 && vb[3] > 0 ? vb[3] : max(r.num("height", 1000), 1), k = height / h
        let m0 = Affine.translate(vb.count == 4 ? -vb[0] : 0, vb.count == 4 ? -vb[1] : 0).then(Affine(k, 0, 0, -k, 0, height))
        func walk(_ n: XMLNode0, _ m: Affine, _ depth: Int) {
            guard depth < 64, !["defs", "clipPath", "mask", "symbol", "pattern"].contains(n.name) else { return }
            let t = n.attr["transform"].map(transform)?.then(m) ?? m; var p: [Path] = []
            switch n.name {
            case "path": p = pathData(n.attr["d"] ?? "")
            case "rect": let x = n.num("x"), y = n.num("y"), w = n.num("width"), h = n.num("height"); if w > 0 && h > 0 { p = [Shapes.rect(Rect(x, y, x + w, y + h), radius: n.num("rx", n.num("ry")))] }
            case "circle", "ellipse": let x = n.num("cx"), y = n.num("cy"), a = n.num("rx", n.num("r")), b = n.num("ry", n.num("r")); if a > 0 && b > 0 { p = [Shapes.ellipse(Rect(x - a, y - b, x + a, y + b))] }
            case "polygon", "polyline": let v = nums(n.attr["points"] ?? ""); p = [Path(stride(from: 0, to: v.count - 1, by: 2).map { Node(v[$0], v[$0 + 1]) }, closed: n.name == "polygon")]
            default: break
            }
            for var q in p { q.transform(t); out.append(q) }; for c in n.kids { walk(c, t, depth + 1) }
        }
        walk(r, m0, 0); return PathOps.correctDirection(out.filter { $0.nodes.count > 1 })
    }
    static func nums(_ s: String) -> [Double] { var out: [Double] = []; var i = Array(s.utf8)[...]; while let v = num(&i) { out.append(v) }; return out }
    static func num(_ s: inout ArraySlice<UInt8>) -> Double? {
        while let c = s.first, c == 32 || c == 44 || (9...13).contains(c) { s.removeFirst() }
        var t: [UInt8] = [], dot = false, e = false
        while let c = s.first { if (48...57).contains(c) || ((c == 43 || c == 45) && (t.isEmpty || t.last == 101)) { t.append(c) } else if c == 46, !dot, !e { dot = true; t.append(c) } else if c == 101 || c == 69, !e, !t.isEmpty { e = true; t.append(101) } else { break }; s.removeFirst() }
        return t.isEmpty ? nil : Double(String(decoding: t, as: UTF8.self))
    }
    static func transform(_ s: String) -> Affine {
        var m = Affine.identity
        for f in s.split(separator: ")") { let p = f.split(separator: "("); guard p.count == 2 else { continue }; let v = nums(String(p[1])), n = p[0].trimmingCharacters(in: CharacterSet(charactersIn: " ,\n\t")); var t = Affine.identity
            switch n { case "matrix" where v.count == 6: t = Affine(v[0], v[1], v[2], v[3], v[4], v[5]); case "translate" where !v.isEmpty: t = .translate(v[0], v.count > 1 ? v[1] : 0); case "scale" where !v.isEmpty: t = .scale(v[0], v.count > 1 ? v[1] : v[0]); case "rotate" where !v.isEmpty: t = .rotate(degrees: v[0]); if v.count == 3 { t = t.around(Pt(v[1], v[2])) }; case "skewX" where !v.isEmpty: t = .skew(xDegrees: v[0]); case "skewY" where !v.isEmpty: t = .skew(xDegrees: 0, yDegrees: v[0]); default: break }
            m = t.then(m) }
        return m
    }
    public static func pathData(_ d: String) -> [Path] {
        var s = Array(d.utf8)[...], out: [Path] = [], segs: [Seg] = [], p = Pt.zero, start = Pt.zero, cmd: UInt8 = 0, lastC: Pt?, lastQ: Pt?
        func flush(_ close: Bool) { if close, let l = segs.last, l.end.dist(start) > 1e-6 { segs.append(Seg(l.end, start)) }; if !segs.isEmpty { let c = close || segs.last!.end.dist(start) < 1e-6; out.append(Path(segs: segs, closed: c)) }; segs = [] }
        while true {
            while let c = s.first, c == 32 || c == 44 || (9...13).contains(c) { s.removeFirst() }
            guard let c = s.first else { break }; if (c | 32) >= 97, (c | 32) <= 122 { cmd = c; s.removeFirst(); if c | 32 == 122 { flush(true); p = start; continue } }
            let rel = cmd >= 97, o = rel ? p : .zero; func pt() -> Pt? { guard let x = SVGImport.num(&s), let y = SVGImport.num(&s) else { return nil }; return Pt(o.x + x, o.y + y) }
            var nc: Pt?, nq: Pt?
            switch cmd | 32 {
            case 109: guard let q = pt() else { return out }; flush(false); p = q; start = q; cmd = rel ? 108 : 76
            case 108: guard let q = pt() else { return out }; segs.append(Seg(p, q)); p = q
            case 104: guard let x = SVGImport.num(&s) else { return out }; let q = Pt(o.x + x, p.y); segs.append(Seg(p, q)); p = q
            case 118: guard let y = SVGImport.num(&s) else { return out }; let q = Pt(p.x, o.y + y); segs.append(Seg(p, q)); p = q
            case 99: guard let a = pt(), let b = pt(), let q = pt() else { return out }; segs.append(Seg(p, a, b, q)); nc = b; p = q
            case 115: guard let b = pt(), let q = pt() else { return out }; segs.append(Seg(p, lastC.map { p * 2 - $0 } ?? p, b, q)); nc = b; p = q
            case 113: guard let a = pt(), let q = pt() else { return out }; segs.append(Seg(p, a, q).cubic); nq = a; p = q
            case 116: guard let q = pt() else { return out }; let a = lastQ.map { p * 2 - $0 } ?? p; segs.append(Seg(p, a, q).cubic); nq = a; p = q
            case 97: // arc flags may be written without separators
                func flag() -> Bool? { while let c = s.first, c == 32 || c == 44 || (9...13).contains(c) { s.removeFirst() }; guard let c = s.first, c == 48 || c == 49 else { return nil }; s.removeFirst(); return c == 49 }
                guard let rx = SVGImport.num(&s), let ry = SVGImport.num(&s), let rot = SVGImport.num(&s), let la = flag(), let sw = flag(), let q = pt() else { return out }; segs += arc(p, q, abs(rx), abs(ry), rot * .pi / 180, la, sw); p = q
            default: return out
            }
            lastC = nc; lastQ = nq
        }
        flush(false); return out
    }
    static func arc(_ a: Pt, _ b: Pt, _ rx0: Double, _ ry0: Double, _ phi: Double, _ large: Bool, _ sweep: Bool) -> [Seg] {
        guard rx0 > 1e-9, ry0 > 1e-9, a.dist(b) > 1e-9 else { return [Seg(a, b)] }
        let d = ((a - b) * 0.5).rotated(-phi); var rx = rx0, ry = ry0; let l = d.x * d.x / (rx * rx) + d.y * d.y / (ry * ry); if l > 1 { rx *= l.squareRoot(); ry *= l.squareRoot() }
        let n = max(0, rx * rx * ry * ry - rx * rx * d.y * d.y - ry * ry * d.x * d.x), k = (n / (rx * rx * d.y * d.y + ry * ry * d.x * d.x)).squareRoot() * (large == sweep ? -1 : 1)
        let c1 = Pt(k * rx * d.y / ry, -k * ry * d.x / rx), c = c1.rotated(phi) + a.lerp(b, 0.5), t0 = atan2((d.y - c1.y) / ry, (d.x - c1.x) / rx); var dt = atan2((-d.y - c1.y) / ry, (-d.x - c1.x) / rx) - t0
        if sweep && dt < 0 { dt += 2 * .pi } else if !sweep && dt > 0 { dt -= 2 * .pi }
        let steps = max(1, Int((abs(dt) / (.pi / 2) - 1e-9).rounded(.up))), h = dt / Double(steps), q = 4 / 3 * tan(h / 4)
        func e(_ t: Double) -> Pt { Pt(rx * cos(t), ry * sin(t)).rotated(phi) + c }; func de(_ t: Double) -> Pt { Pt(-rx * sin(t), ry * cos(t)).rotated(phi) }
        var out: [Seg] = []; for i in 0..<steps { let u = t0 + h * Double(i), v = u + h; out.append(Seg(e(u), e(u) + de(u) * q, e(v) - de(v) * q, e(v))) }; out[0].start = a; out[steps - 1].end = b; return out
    }
}

public enum Shapes {
    public static func rect(_ r: Rect, radius: Double = 0) -> Path {
        var p = Path([Node(r.x0, r.y0), Node(r.x1, r.y0), Node(r.x1, r.y1), Node(r.x0, r.y1)]); let k = min(radius, r.width / 2, r.height / 2); if k > 0 { p = PathOps.roundCorners(p) { _, _ in k } }; return p
    }
    /// `tension` 0.5523 = circle; higher values give superellipses.
    public static func ellipse(_ r: Rect, tension k: Double = 0.5522847498) -> Path {
        let c = r.center, a = r.width / 2, b = r.height / 2
        return Path(segs: [Seg(Pt(c.x, r.y0), Pt(c.x + a * k, r.y0), Pt(r.x1, c.y - b * k), Pt(r.x1, c.y)), Seg(Pt(r.x1, c.y), Pt(r.x1, c.y + b * k), Pt(c.x + a * k, r.y1), Pt(c.x, r.y1)), Seg(Pt(c.x, r.y1), Pt(c.x - a * k, r.y1), Pt(r.x0, c.y + b * k), Pt(r.x0, c.y)), Seg(Pt(r.x0, c.y), Pt(r.x0, c.y - b * k), Pt(c.x - a * k, r.y0), Pt(c.x, r.y0))])
    }
    public static func polygon(_ r: Rect, sides: Int, star: Double = 1) -> Path {
        let c = r.center, n = max(3, sides) * (star < 1 ? 2 : 1); return Path((0..<n).map { i in let a = .pi / 2 + 2 * .pi * Double(i) / Double(n), k = star < 1 && i % 2 == 1 ? star : 1; return Node(c.x + cos(a) * r.width / 2 * k, c.y + sin(a) * r.height / 2 * k) })
    }
}

/// Bitmap → outlines with corner detection and smooth curve fitting.
public enum Tracer {
    /// `gray` is row-major from the top, 0 = black.
    public static func trace(gray: [UInt8], width w: Int, height h: Int, threshold: Double = 128, smoothness: Double = 1, minArea: Double = 12) -> [Path] {
        guard w > 1, h > 1, gray.count >= w * h else { return [] }
        func v(_ x: Int, _ y: Int) -> Double { x < 0 || y < 0 || x >= w || y >= h ? 255 : Double(gray[y * w + x]) }
        // Marching squares with sub-pixel positions; black lies on the left.
        struct K: Hashable { var x: Int, y: Int, v: Bool }; var next: [K: K] = [:], pos: [K: Pt] = [:]
        func edge(_ x: Int, _ y: Int, _ vert: Bool) -> K { let k = K(x: x, y: y, v: vert); if pos[k] == nil { let a = v(x, y), b = vert ? v(x, y + 1) : v(x + 1, y), t = a == b ? 0.5 : (threshold - a) / (b - a); pos[k] = Pt(Double(x) + (vert ? 0 : t), Double(h) - 1 - Double(y) - (vert ? t : 0)) }; return k }
        for y in -1..<h { for x in -1..<w {
            let a = v(x, y) < threshold, b = v(x + 1, y) < threshold, c = v(x + 1, y + 1) < threshold, d = v(x, y + 1) < threshold; if a == b && b == c && c == d { continue }
            let T = { edge(x, y, false) }, R = { edge(x + 1, y, true) }, B = { edge(x, y + 1, false) }, L = { edge(x, y, true) }
            func link(_ p: K, _ q: K) { next[p] = q }
            switch (a, b, c, d) {
            case (true, false, false, false): link(L(), T()) ; case (false, true, false, false): link(T(), R()); case (false, false, true, false): link(R(), B()); case (false, false, false, true): link(B(), L())
            case (true, true, false, false): link(L(), R()); case (false, true, true, false): link(T(), B()); case (false, false, true, true): link(R(), L()); case (true, false, false, true): link(B(), T())
            case (true, true, true, false): link(L(), B()); case (false, true, true, true): link(T(), L()); case (true, false, true, true): link(R(), T()); case (true, true, false, true): link(B(), R())
            case (true, false, true, false): link(L(), T()); link(R(), B()); default: link(T(), R()); link(B(), L())
            }
        } }
        var out: [Path] = []
        for s in next.keys.sorted(by: { ($0.y, $0.x, $0.v ? 1 : 0) < ($1.y, $1.x, $1.v ? 1 : 0) }) where next[s] != nil {
            var pts: [Pt] = [], k = s; while let n = next.removeValue(forKey: k) { pts.append(pos[k]!); k = n }
            guard pts.count > 7 else { continue }; let n = pts.count
            let area = (0..<n).reduce(0.0) { $0 + pts[$1].cross(pts[($1 + 1) % n]) } / 2; if abs(area) < minArea { continue }
            // Corners: the direction changes sharply over a few pixels and peaks there
            let r = max(3, Int(3 * smoothness) + 1); let turn = (0..<n).map { i -> Double in let a = (pts[i] - pts[(i + n - r) % n]).unit, b = (pts[(i + r) % n] - pts[i]).unit; return acos(max(-1, min(1, a.dot(b)))) }
            var cs = (0..<n).filter { i in turn[i] > 0.75 && (1...r).allSatisfy { turn[i] >= turn[(i + $0) % n] && turn[i] > turn[(i + n - $0) % n] - 1e-9 } }; cs = cs.reduce(into: [Int]()) { o, c in if o.isEmpty || c - o[o.count - 1] > r { o.append(c) } }
            let smooth = cs.isEmpty; if smooth { let m = pts.indices.min { pts[$0].x < pts[$1].x }!; cs = [m] }
            var segs: [Seg] = []
            for (j, c) in cs.enumerated() { let e = cs[(j + 1) % cs.count]; var run = [pts[c]], i = (c + 1) % n; while i != e { run.append(pts[i]); i = (i + 1) % n }; run.append(pts[e]); if run.count < 2 { continue }
                let chord = Seg(run[0], run.last!); if !smooth, run.allSatisfy({ chord.nearest($0).dist < 0.6 * smoothness }) { segs.append(chord); continue }
                let t = smooth ? (pts[(c + 2) % n] - pts[(c + n - 2) % n]).unit : nil; segs += fitCurve(run, error: 0.45 * smoothness, startTangent: t, endTangent: t) }
            if segs.count > 1 { var p = Path(segs: segs); PathOps.addExtremes(&p); out.append(p) }
        }
        return PathOps.correctDirection(out)
    }
}
