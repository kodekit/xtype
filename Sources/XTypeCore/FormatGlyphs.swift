import Foundation

/// Reads Glyphs 2 and 3 source files (.glyphs and .glyphspackage).
public enum GlyphsImport {
    public indirect enum P { case s(String), a([P]), d([String: P])
        var str: String? { if case .s(let v) = self { return v }; return nil }
        var arr: [P] { if case .a(let v) = self { return v }; return [] }
        subscript(_ k: String) -> P? { if case .d(let v) = self { return v[k] }; return nil }
        var dict: [String: P] { if case .d(let v) = self { return v }; return [:] }
        var num: Double? { str.flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } }
        /// "{1, 2}" strings and (1,2) arrays alike.
        var nums: [Double] { switch self { case .s(let v): return v.split(whereSeparator: { "{}, ".contains($0) }).compactMap { Double($0) }; case .a(let v): return v.compactMap(\.num); default: return [] } }
    }
    /// OpenStep property list reader.
    struct Reader0 {
        let b: [UInt8]; var i = 0
        init(_ d: Data) { b = [UInt8](d) }
        mutating func ws() { while i < b.count { if b[i] <= 32 { i += 1 } else if b[i] == 47, i + 1 < b.count, b[i + 1] == 47 { while i < b.count, b[i] != 10 { i += 1 } } else if b[i] == 47, i + 1 < b.count, b[i + 1] == 42 { i += 2; while i + 1 < b.count, !(b[i] == 42 && b[i + 1] == 47) { i += 1 }; i += 2 } else { break } } }
        mutating func expect(_ c: Character) throws { ws(); guard i < b.count, b[i] == c.asciiValue! else { throw bad() }; i += 1 }
        func bad() -> FontError { FontError("The Glyphs file is damaged near line \(b.prefix(i).reduce(1) { $0 + ($1 == 10 ? 1 : 0) }).") }
        mutating func value(_ depth: Int = 0) throws -> P {
            guard depth < 100 else { throw bad() }; ws(); guard i < b.count else { throw bad() }
            switch b[i] {
            case 123: i += 1; var d: [String: P] = [:]; while true { ws(); guard i < b.count else { throw bad() }; if b[i] == 125 { i += 1; return .d(d) }; guard let k = try string() else { throw bad() }; try expect("="); d[k] = try value(depth + 1); try expect(";") }
            case 40: i += 1; var a: [P] = []; while true { ws(); guard i < b.count else { throw bad() }; if b[i] == 41 { i += 1; return .a(a) }; a.append(try value(depth + 1)); ws(); if i < b.count, b[i] == 44 { i += 1 } else if i < b.count, b[i] != 41 { throw bad() } }
            case 60: var s = ""; while i < b.count, b[i] != 62 { s.append(Character(UnicodeScalar(b[i]))); i += 1 }; i += 1; return .s(s)
            default: guard let s = try string() else { throw bad() }; return .s(s)
            }
        }
        mutating func string() throws -> String? {
            ws(); guard i < b.count else { return nil }
            if b[i] != 34 { let s = i; while i < b.count, b[i] > 32, !"=;,(){}\"".utf8.contains(b[i]) { i += 1 }; return i > s ? String(decoding: b[s..<i], as: UTF8.self) : nil }
            i += 1; var o: [UInt8] = []
            while true { guard i < b.count else { throw bad() }; let c = b[i]; i += 1
                if c == 34 { return String(decoding: o, as: UTF8.self) }; if c != 92 { o.append(c); continue }
                guard i < b.count else { throw bad() }; let e = b[i]; i += 1
                switch e { case 110: o.append(10); case 116: o.append(9); case 114: o.append(13)
                case 85, 117: let h = String(decoding: b[i..<min(i + 4, b.count)], as: UTF8.self); if let u = UInt32(h, radix: 16), let sc = UnicodeScalar(u) { o += Array(String(Character(sc)).utf8) }; i = min(i + 4, b.count)
                case 48...55: var v = Int(e - 48), n = 1; while n < 3, i < b.count, (48...55).contains(b[i]) { v = v * 8 + Int(b[i] - 48); i += 1; n += 1 }; o.append(UInt8(truncatingIfNeeded: v))
                default: o.append(e) } }
        }
    }
    public static func read(_ url: URL) throws -> (Font, [String]) {
        if url.pathExtension.lowercased() == "glyphspackage" {
            var r = Reader0(try Data(contentsOf: url.appendingPathComponent("fontinfo.plist"))), d = try r.value().dict
            let o = (try? Data(contentsOf: url.appendingPathComponent("order.plist"))).flatMap { x -> [String]? in var q = Reader0(x); return (try? q.value())?.arr.compactMap(\.str) } ?? []
            let fs = try FileManager.default.contentsOfDirectory(at: url.appendingPathComponent("glyphs"), includingPropertiesForKeys: nil).filter { $0.pathExtension == "glyph" }
            let rank = Dictionary(o.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a }); var g: [(Int, String, P)] = []
            for u in fs { var q = Reader0(try Data(contentsOf: u)); let p = try q.value(), n = p["glyphname"]?.str ?? ""; g.append((rank[n] ?? Int.max, n, p)) }
            g.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }; d["glyphs"] = .a(g.map { $0.2 }); return try build(.d(d))
        }
        return try read(Data(contentsOf: url))
    }
    public static func read(_ d: Data) throws -> (Font, [String]) { var r = Reader0(d); return try build(try r.value()) }

    static func params(_ p: P?) -> [String: P] { Dictionary((p?["customParameters"]?.arr ?? []).compactMap { c in c["name"]?.str.flatMap { n in c["value"].map { (n, $0) } } }, uniquingKeysWith: { a, _ in a }) }

    static func build(_ r: P) throws -> (Font, [String]) {
        guard let ms = r["fontMaster"]?.arr, !ms.isEmpty, let gs = r["glyphs"]?.arr else { throw FontError("This is not a Glyphs source file.") }
        let v3 = (r[".formatVersion"]?.num ?? 2) >= 3; var f = Font(), notes = Set<String>(); f.prefix = ""
        f.family = r["familyName"]?.str ?? "Untitled"; f.upm = r["unitsPerEm"]?.num ?? 1000; f.versionMajor = Int(r["versionMajor"]?.num ?? 1); f.versionMinor = Int(r["versionMinor"]?.num ?? 0); let gl = r["gridLength"]?.num ?? 1, sub = r["gridSubDivision"]?.num ?? 1; f.grid = gl == 0 ? 0 : gl / max(1, sub)
        for k in ["copyright", "designer", "designerURL", "manufacturer", "manufacturerURL"] { if let v = r[k]?.str { f.info[k] = v } }
        let pm = ["copyrights": "copyright", "designers": "designer", "manufacturers": "manufacturer", "trademarks": "trademark", "licenses": "license", "descriptions": "description", "sampleTexts": "sampleText", "vendorID": "vendorID", "designerURL": "designerURL", "manufacturerURL": "manufacturerURL", "licenseURL": "licenseURL"]
        for p in r["properties"]?.arr ?? [] { if let k = p["key"]?.str, let t = pm[k], let v = p["value"]?.str ?? p["values"]?.arr.first(where: { ["dflt", "ENG"].contains($0["language"]?.str ?? "") })?["value"]?.str ?? p["values"]?.arr.first?["value"]?.str { f.info[t] = v } }
        let fp = params(r); for k in ["trademark", "license", "licenseURL", "description", "sampleText", "vendorID"] { if let v = fp[k]?.str { f.info[k] = v } }
        // Axes. Glyphs 2 stored weight/width/custom values by position.
        var axes: [(String, String)] = (r["axes"]?.arr ?? []).map { ($0["tag"]?.str ?? "xxxx", $0["name"]?.str ?? "Axis") }
        if axes.isEmpty { axes = (fp["Axes"]?.arr ?? []).map { ($0["Tag"]?.str ?? "xxxx", $0["Name"]?.str ?? "Axis") } }
        let old = ["weightValue", "widthValue", "customValue", "customValue1", "customValue2", "customValue3"], dfl = [100.0, 100, 0, 0, 0, 0]; func vals(_ m: P) -> [Double] { if let a = m["axesValues"] { return a.nums }; return old.indices.map { m[old[$0]]?.num ?? dfl[$0] } }
        if axes.isEmpty && !v3 { let v = ms.map(vals), std = [("wght", "Weight"), ("wdth", "Width"), ("XXXX", "Custom")]; var last = -1
            for i in 0..<3 { let used = Set(v.map { $0[i] }); if used.count > 1 { last = i } }; if last >= 0 { axes = Array(std[...last]) } }
        func loc(_ v: [Double]) -> [String: Double] { Dictionary(axes.enumerated().map { ($1.0, $0 < v.count ? v[$0] : 0) }, uniquingKeysWith: { a, _ in a }) }
        let mets = (r["metrics"]?.arr ?? []).map { $0["type"]?.str ?? "" }, stemsH = (r["stems"]?.arr ?? []).map { $0["horizontal"]?.num == 1 }
        for (i, m) in ms.enumerated() {
            var x = Master(id: m["id"]?.str ?? "m\(i + 1)", name: m["name"]?.str ?? params(m)["Master Name"]?.str ?? { let a = [m["weight"]?.str, m["width"]?.str, m["custom"]?.str].compactMap { $0 }.filter { !$0.isEmpty }; return a.isEmpty ? "Regular" : a.joined(separator: " ") }(), location: loc(vals(m)))
            x.ascender = m["ascender"]?.num ?? x.ascender; x.capHeight = m["capHeight"]?.num ?? x.capHeight; x.xHeight = m["xHeight"]?.num ?? x.xHeight; x.descender = m["descender"]?.num ?? x.descender; x.italicAngle = -(m["italicAngle"]?.num ?? 0)
            x.zones = (m["alignmentZones"]?.arr ?? []).compactMap { let n = $0.nums; return n.count == 2 ? Zone(n[0], n[1]) : nil }; x.hStems = m["horizontalStems"]?.nums ?? []; x.vStems = m["verticalStems"]?.nums ?? []
            for (t, v) in zip(mets, m["metricValues"]?.arr ?? []) { let p = v["pos"]?.num ?? 0, o = v["over"]?.num ?? 0
                switch t { case "ascender": x.ascender = p; case "cap height": x.capHeight = p; case "x-height": x.xHeight = p; case "descender": x.descender = p; case "italic angle": x.italicAngle = -p; default: break }; if o != 0, t != "italic angle" { x.zones.append(Zone(p, o)) } }
            for (h, v) in zip(stemsH, m["stemValues"]?.nums ?? []) { if h { x.hStems.append(v) } else { x.vStems.append(v) } }
            x.guides = (m["guides"] ?? m["guideLines"])?.arr.map(guide) ?? []; f.masters.append(x); let p = params(m); f.kerning[x.id] = [:]
            if i == 0 { for k in ["typoAscender", "typoDescender", "typoLineGap", "hheaAscender", "hheaDescender", "hheaLineGap", "winAscent", "winDescent", "underlinePosition", "underlineThickness"] { if let v = p[k]?.num ?? fp[k]?.num { f.params[k] = fmt(v) } } }
        }
        // Axis ranges; "Axis Location" gives user coordinates.
        let origin = fp["Variable Font Origin"]?.str; if let o = origin, let k = f.masters.firstIndex(where: { $0.id == o }) { f.masters.insert(f.masters.remove(at: k), at: 0) }
        let al = ms.map { m in Dictionary((params(m)["Axis Location"]?.arr ?? []).compactMap { e in e["Axis"]?.str.flatMap { n in e["Location"]?.num.map { (n, $0) } } }, uniquingKeysWith: { a, _ in a }) }
        for (t, n) in axes {
            var map: [Axis.Mapping] = []; let ids = ms.map { $0["id"]?.str ?? "" }
            if al.allSatisfy({ $0[n] != nil }) { for (k, a) in al.enumerated() { let d = f.masters.first { $0.id == ids[k] }?.location[t] ?? 0; if !map.contains(where: { $0.design == d || $0.user == a[n]! }) { map.append(.init(user: a[n]!, design: d)) } } }
            for e in (fp["Axis Mappings"]?[t]?.dict ?? [:]) { if let u = Double(e.key), let d = e.value.num, !map.contains(where: { $0.user == u || $0.design == d }) { map.append(.init(user: u, design: d)) } }
            map.sort { $0.user < $1.user }; if map.allSatisfy({ $0.user == $0.design }) { map = [] }
            var a = Axis(tag: t, name: n, min: 0, def: 0, max: 0, map: map); let v = f.masters.map { a.toUser($0.location[t] ?? 0) }; a.min = v.min()!; a.max = v.max()!; a.def = v[0]; if a.max > a.min { f.axes.append(a) } else { for i in f.masters.indices { f.masters[i].location[t] = nil } }
        }
        let wc = ["Thin": 100, "ExtraLight": 200, "UltraLight": 200, "Light": 300, "Regular": 400, "Normal": 400, "Medium": 500, "DemiBold": 600, "SemiBold": 600, "Bold": 700, "UltraBold": 800, "ExtraBold": 800, "Black": 900, "Heavy": 900]
        for i in r["instances"]?.arr ?? [] where i["type"]?.str != "variable" { var x = Instance(name: i["name"]?.str ?? "Regular"); let v = i["axesValues"]?.nums ?? ["interpolationWeight", "interpolationWidth", "interpolationCustom", "interpolationCustom1", "interpolationCustom2", "interpolationCustom3"].enumerated().map { i[$1]?.num ?? dfl[$0] }, d = loc(v); for a in f.axes { x.location[a.tag] = (a.toUser(d[a.tag]!) * 100).rounded() / 100 }
            x.weightClass = i["weightClass"]?.num.map { Int($0) } ?? wc[i["weightClass"]?.str ?? "Regular"] ?? 400; if let w = i["widthClass"]?.num { x.widthClass = Int(max(1, min(9, w))) }; x.export = (i["exports"]?.num ?? i["export"]?.num ?? 1) != 0; x.bold = i["isBold"]?.num == 1; x.italic = i["isItalic"]?.num == 1; f.instances.append(x) }
        for g in gs { if let x = glyph(g, f, v3, axes.map(\.0), &notes) { f.glyphs.append(x) } }
        f.buildIndex()
        // Keep alignment live only where it reproduces the stored position.
        var fixed = f; for (i, g) in f.glyphs.enumerated() { for (j, l) in g.layers.enumerated() where l.components.contains(where: \.autoAlign) { let a = f.aligned(l, at: f.location(ofMaster: l.master)); for k in l.components.indices where a.components[k].m.array != l.components[k].m.array { for q in fixed.glyphs[i].layers[j].components.indices { fixed.glyphs[i].layers[j].components[q].autoAlign = false } } } }; f = fixed
        let kern = r["kerningLTR"] ?? r["kerning"]; func sh(_ s: String) -> String { for p in ["@MMK_L_", "@MMK_R_"] where s.hasPrefix(p) { return "@" + s.dropFirst(7) }; return s }
        for (m, k) in kern?.dict ?? [:] where f.master(m) != nil { var o: Kerning = [:]; for (a, row) in k.dict { for (b, v) in row.dict { if let n = v.num, n != 0 { o[sh(a), default: [:]][sh(b)] = n } } }; f.kerning[m] = o }
        if r["kerningRTL"] != nil { notes.insert("Right-to-left kerning was skipped.") }
        f.prefix = (r["featurePrefixes"]?.arr ?? []).filter { $0["disabled"]?.num != 1 }.compactMap { $0["code"]?.str }.joined(separator: "\n") + "\n"
        f.classes = (r["classes"]?.arr ?? []).filter { $0["disabled"]?.num != 1 }.compactMap { c in c["name"]?.str.map { FeaClass(name: $0, glyphs: (c["code"]?.str ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " "), auto: c["automatic"]?.num == 1) } }
        for x in r["features"]?.arr ?? [] { guard let t = x["tag"]?.str ?? x["name"]?.str else { continue }; var n = Feature(tag: t, code: x["code"]?.str ?? "", auto: x["automatic"]?.num == 1); n.enabled = x["disabled"]?.num != 1; n.names = x["labels"]?.arr.first?["value"]?.str; f.features.append(n) }
        f.index = nil; return (f, notes.sorted())
    }
    static func guide(_ g: P) -> Guide { let p = (g["pos"] ?? g["position"])?.nums ?? []; return Guide(x: p.first ?? 0, y: p.count > 1 ? p[1] : 0, angle: g["angle"]?.num ?? 0, name: g["name"]?.str) }
    static func path(_ p: P, _ v3: Bool) -> Path? {
        var n: [Node] = []
        for q in p["nodes"]?.arr ?? [] {
            var x = 0.0, y = 0.0, t = "l"
            if case .a(let v) = q { guard v.count > 2, let a = v[0].num, let b = v[1].num else { return nil }; x = a; y = b; t = v[2].str ?? "l" }
            else if let s = q.str { let w = s.split(separator: " "); guard w.count > 2, let a = Double(w[0]), let b = Double(w[1]) else { return nil }; x = a; y = b; t = ["LINE": "l", "CURVE": "c", "QCURVE": "q", "OFFCURVE": "o"][String(w[2])] ?? "l"; if w.count > 3, w[3] == "SMOOTH" { t += "s" } }
            guard x.isFinite, y.isFinite else { return nil }; n.append(Node(x, y, t.hasPrefix("l") ? .line : t.hasPrefix("c") ? .curve : t.hasPrefix("q") ? .quad : .off, smooth: t.hasSuffix("s")))
        }
        guard !n.isEmpty else { return nil }; let closed = (p["closed"]?.num ?? 1) != 0
        if closed { if let k = n.lastIndex(where: { !$0.isOff }) { n = Array(n[k...] + n[..<k]) } else { n.insert(Node(n[0].pt.lerp(n.last!.pt, 0.5), .quad, smooth: true), at: 0) } }
        var o = Path(n, closed: closed); if let a = p["attr"], let w = a["strokeWidth"]?.num, w > 0 { let c = a["lineCapStart"]?.num ?? 0; o.stroke = Stroke(width: w, cap: c == 1 ? .round : c == 2 ? .square : .butt, position: a["strokePos"]?.num == 1 ? 1 : a["strokePos"]?.num == 0 ? 0 : 0.5) }; return o
    }
    static func glyph(_ g: P, _ f: Font, _ v3: Bool, _ tags: [String], _ notes: inout Set<String>) -> Glyph? {
        guard let n = g["glyphname"]?.str else { return nil }; var o = Glyph(n)
        if let u = g["unicode"] { let p = u.arr.isEmpty ? (u.str ?? "").split(separator: ",").map(String.init) : u.arr.compactMap(\.str); o.unicodes = p.compactMap { UInt32($0.trimmingCharacters(in: .whitespaces), radix: v3 ? 10 : 16) } }
        o.export = (g["export"]?.num ?? 1) != 0; o.leftKey = (g["metricLeft"] ?? g["leftMetricsKey"])?.str; o.rightKey = (g["metricRight"] ?? g["rightMetricsKey"])?.str; o.widthKey = (g["metricWidth"] ?? g["widthMetricsKey"])?.str
        o.kernLeft = (g["kernLeft"] ?? g["leftKerningGroup"])?.str; o.kernRight = (g["kernRight"] ?? g["rightKerningGroup"])?.str; o.note = g["note"]?.str; o.productionName = g["production"]?.str; o.color = g["color"]?.num.map { Int($0) }; o.tags = g["tags"]?.arr.compactMap(\.str) ?? []
        o.smartAxes = (g["partsSettings"]?.arr ?? []).map { SmartAxis(name: $0["name"]?.str ?? "Axis", min: $0["bottomValue"]?.num ?? 0, max: $0["topValue"]?.num ?? 100) }
        for l in g["layers"]?.arr ?? [] {
            let id = l["layerId"]?.str ?? Layer.newID(), assoc = l["associatedMasterId"]?.str, isM = f.master(id) != nil; guard isM || assoc.map({ f.master($0) != nil }) == true else { continue }
            var x = Layer(id: id, master: isM ? id : assoc!, kind: isM ? .master : .backup, name: l["name"]?.str ?? "", width: l["width"]?.num ?? 600); x.vertWidth = l["vertWidth"]?.num; x.vertOrigin = l["vertOrigin"]?.num
            func content(_ q: P) -> ([Path], [Component]) { var ps: [Path] = [], cs: [Component] = []
                for s in (q["shapes"]?.arr ?? []) + (q["paths"]?.arr ?? []) + (q["components"]?.arr ?? []) {
                    guard let b = s["ref"]?.str ?? s["name"]?.str, s["nodes"] == nil else { if let p = path(s, v3) { ps.append(p) }; continue }
                    var m = Affine.identity; if let t = s["transform"]?.nums, t.count == 6 { m = Affine(t[0], t[1], t[2], t[3], t[4], t[5]) } else { let sc = s["scale"]?.nums ?? [1, 1], p = s["pos"]?.nums ?? [0, 0]; if let sl = s["slant"]?.nums, sl.count == 2 { m = .skew(xDegrees: sl[0], yDegrees: sl[1]) }; m = m.then(.scale(sc.first ?? 1, sc.count > 1 ? sc[1] : 1)).then(.rotate(degrees: s["angle"]?.num ?? 0)).then(.translate(p.first ?? 0, p.count > 1 ? p[1] : 0)) }
                    var c = Component(b, m, autoAlign: (s["alignment"]?.num ?? 0) >= 0 && s["disableAlignment"]?.num != 1); c.smart = (s["piece"]?.dict ?? [:]).compactMapValues(\.num); cs.append(c) }
                return (ps, cs) }
            (x.paths, x.components) = content(l); if let b = l["background"] { x.background = content(b).0 }
            x.anchors = (l["anchors"]?.arr ?? []).map { let p = ($0["pos"] ?? $0["position"])?.nums ?? []; return Anchor($0["name"]?.str ?? "anchor", p.first ?? 0, p.count > 1 ? p[1] : 0) }
            x.guides = ((l["guides"] ?? l["guideLines"])?.arr ?? []).map(guide); if l["hints"] != nil { notes.insert("Hints were not imported; XType's automatic hinting covers them.") }
            if !isM {
                let nm = x.name; func inside(_ a: Character, _ b: Character) -> [Double]? { guard let i = nm.firstIndex(of: a), let j = nm.lastIndex(of: b), i < j else { return nil }; return nm[nm.index(after: i)..<j].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) } }
                let base = f.master(x.master)!.location
                if let ps = l["partSelection"]?.dict, !ps.isEmpty { x.kind = .smart(Dictionary(ps.compactMap { k, v in o.smartAxes.first { $0.name == k }.map { (k, v.num == 2 ? $0.max : $0.min) } }, uniquingKeysWith: { a, _ in a })) }
                else if let v = l["attr"]?["coordinates"]?.nums ?? inside("{", "}"), !v.isEmpty { var d = base; for (t, q) in zip(tags, v) where f.axes.contains(where: { $0.tag == t }) { d[t] = q }; x.kind = .intermediate(d) }
                else if let ar = l["attr"]?["axisRules"]?.arr { var d: [String: [Double]] = [:]; for (t, q) in zip(tags, ar) where q["min"] != nil || q["max"] != nil { if let a = f.axes.first(where: { $0.tag == t }) { d[t] = [q["min"]?.num ?? a.toDesign(a.min), q["max"]?.num ?? a.toDesign(a.max)] } }; if !d.isEmpty { x.kind = .alternate(d) } }
                else if let v = inside("[", "]"), let a = f.axes.first, let q = v.first { x.kind = nm.contains("]") && nm.hasPrefix("]") ? .alternate([a.tag: [a.toDesign(a.min), q]]) : .alternate([a.tag: [q, a.toDesign(a.max)]]) }
                if nm.hasPrefix("Color ") || l["attr"]?["color"] != nil || nm == "svg" || nm.hasPrefix("iColor") { notes.insert("Colour layers were kept as backup layers.") }
            }
            o.layers.append(x)
        }
        return o
    }
}
