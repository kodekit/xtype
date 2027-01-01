import Foundation

/// Writes feature code from glyph names, anchors and kerning.
public enum FeatureGenerator {
    /// Recommended processing order of generated features.
    static let order = ["aalt", "ccmp", "locl", "rlig", "isol", "init", "medi", "fina", "sups", "subs", "sinf", "numr", "dnom", "frac", "ordn", "lnum", "pnum", "tnum", "onum", "c2sc", "smcp", "case", "zero", "dlig", "liga", "calt", "swsh", "titl", "hist", "salt"]
    static let suffixes: [String: String] = ["sc": "smcp", "smcp": "smcp", "c2sc": "c2sc", "osf": "onum", "onum": "onum", "lf": "lnum", "lnum": "lnum", "tf": "tnum", "tnum": "tnum", "tosf": "tnum", "pnum": "pnum", "pf": "pnum", "sups": "sups", "subs": "subs", "sinf": "sinf", "numr": "numr", "dnom": "dnom", "swsh": "swsh", "salt": "salt", "alt": "salt", "titl": "titl", "case": "case", "zero": "zero", "init": "init", "medi": "medi", "fina": "fina", "isol": "isol", "ordn": "ordn", "hist": "hist"]

    /// Replaces automatic features and classes with freshly generated ones; manual ones stay untouched.
    public static func update(_ f: inout Font) {
        let gen = generate(f), manual = Set(f.features.filter { !$0.auto }.map(\.tag))
        let old = Dictionary(f.features.filter(\.auto).map { ($0.tag, $0) }, uniquingKeysWith: { a, _ in a })
        let fresh = gen.filter { !manual.contains($0.tag) }.map { n -> Feature in var x = n; if let o = old[n.tag] { x.id = o.id; x.enabled = o.enabled; x.names = o.names }; return x }
        f.features = (f.features.filter { !$0.auto } + fresh).enumerated().sorted { (rank($0.element.tag), $0.offset) < (rank($1.element.tag), $1.offset) }.map(\.element)
    }
    static func rank(_ t: String) -> Int { order.firstIndex(of: t) ?? (t.hasPrefix("ss") ? 100 : t.hasPrefix("cv") ? 101 : 99) }

    public static func generate(_ f0: Font) -> [Feature] {
        var f = f0; f.buildIndex(); let gl = f.glyphs.filter(\.export), have = Set(gl.map(\.name)); var out: [Feature] = []
        func add(_ t: String, _ c: String) { if !c.isEmpty { out.append(Feature(tag: t, code: c, auto: true)) } }
        var by: [String: [(String, String)]] = [:], locl: [String: [(String, String)]] = [:], ligs: [String: [([String], String)]] = [:]
        for g in gl {
            let p = g.name.split(separator: ".").map(String.init); guard let base = p.first, !g.name.hasPrefix(".") else { continue }
            if base.contains("_") {
                let parts = base.split(separator: "_").map(String.init), suf = p.dropFirst().joined(separator: ".")
                let comps = parts.map { have.contains($0 + "." + suf) && !suf.isEmpty && suffixes[suf] != nil ? $0 + "." + suf : $0 }
                if comps.allSatisfy(have.contains), comps.count > 1 {
                    let sc = GlyphDB.script(f.glyph(comps[0])!)?.tag
                    ligs[suf == "dlig" ? "dlig" : suf == "rlig" || sc == "arab" ? "rlig" : "liga", default: []].append((comps, g.name))
                }
                if suf.isEmpty || suf == "dlig" || suf == "rlig" { continue }
            }
            guard p.count > 1, let last = p.last else { continue }
            let root = p.dropLast().joined(separator: "."); guard have.contains(root) else { continue }
            if last.hasPrefix("locl"), last.count == 7 { locl[String(last.dropFirst(4)).uppercased(), default: []].append((root, g.name)); continue }
            if (last.hasPrefix("ss") || last.hasPrefix("cv")), last.count == 4, Int(last.dropFirst(2)) != nil { by[last, default: []].append((root, g.name)); continue }
            guard let t = suffixes[last] else { continue }
            if t == "smcp", let r = f.glyph(root), GlyphDB.isUpper(r) { // A.sc serves c2sc directly and smcp through its lowercase
                by["c2sc", default: []].append((root, g.name))
                if let u = r.unicodes.first, let l = Unicode.Scalar(u)?.properties.lowercaseMapping.unicodeScalars.first, let lg = f.glyph(unicode: l.value), have.contains(lg.name), !have.contains(lg.name + "." + last) { by["smcp", default: []].append((lg.name, g.name)) }
            } else {
                by[t, default: []].append((root, g.name))
                if t == "smcp", let r = f.glyph(root), let u = r.unicodes.first, let c = Unicode.Scalar(u)?.properties.uppercaseMapping.unicodeScalars, c.count == 1, c.first!.value != u, let ug = f.glyph(unicode: c.first!.value), have.contains(ug.name), !have.contains(ug.name + ".sc"), !have.contains(ug.name + ".c2sc") { by["c2sc", default: []].append((ug.name, g.name)) }
            }
        }
        let lines: ([(String, String)]) -> String = { $0.map { "sub \($0.0) by \($0.1);" }.joined(separator: "\n") }
        // ccmp: dotless forms under top accents
        let tops = gl.filter { g in g.cat == .mark && g.layers.first?.anchors.contains { $0.name == "_top" } ?? false }.map(\.name)
        let dots = [("i", ["dotlessi", "idotless"]), ("j", ["dotlessj", "uni0237", "jdotless"])].compactMap { b, c in have.contains(b) ? c.first(where: have.contains).map { (b, $0) } : nil }
        if !tops.isEmpty, !dots.isEmpty { add("ccmp", dots.map { "sub \($0.0)' [\(tops.joined(separator: " "))] by \($0.1);" }.joined(separator: "\n")) }
        var loc = ""
        for (l, s) in locl.sorted(by: { $0.key < $1.key }) { let sc = f.glyph(s[0].0).flatMap(GlyphDB.script)?.tag ?? "latn"; loc += "script \(sc);\nlanguage \(l);\n\(lines(s))\n" }
        add("locl", loc)
        for (t, r) in by where t != "ordn" && t != "numr" && t != "dnom" { add(t, lines(r)) }
        for t in ["numr", "dnom"] { if let r = by[t] { add(t, lines(r)) } }
        if let n = by["numr"], let d = by["dnom"], have.contains("fraction"), have.contains("slash") {
            add("frac", "lookup FRAC {\n  sub slash by fraction;\n} FRAC;\nlookup UP {\n\(n.map { "  sub \($0.0) by \($0.1);" }.joined(separator: "\n"))\n} UP;\nlookup DOWN {\n  sub [fraction \(d.map(\.1).joined(separator: " "))] [\(n.map(\.1).joined(separator: " "))]' by [\(d.sorted { $0.0 < $1.0 }.map(\.1).joined(separator: " "))];\n} DOWN;".replacingOccurrences(of: "[\(n.map(\.1).joined(separator: " "))]'", with: "[\(n.filter { x in d.contains { $0.0 == x.0 } }.sorted { $0.0 < $1.0 }.map(\.1).joined(separator: " "))]'"))
        }
        if let o = by["ordn"], !o.isEmpty { let d = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"].filter(have.contains); if !d.isEmpty { add("ordn", o.map { "sub [\(d.joined(separator: " "))] \($0.0)' by \($0.1);" }.joined(separator: "\n")) } }
        for (t, l) in ligs { add(t, l.sorted { $0.0.count != $1.0.count ? $0.0.count > $1.0.count : $0.1 < $1.1 }.map { "sub \($0.0.joined(separator: " ")) by \($0.1);" }.joined(separator: "\n")) }
        let alts = out.map(\.tag).filter { $0 != "ccmp" && $0 != "locl" && $0 != "frac" && !["init", "medi", "fina", "isol", "liga", "rlig", "dlig", "ordn"].contains($0) }.sorted { (rank($0), $0) < (rank($1), $1) }
        if !alts.isEmpty { add("aalt", alts.map { "feature \($0);" }.joined(separator: "\n")) }
        return out.sorted { (rank($0.tag), $0.tag) < (rank($1.tag), $1.tag) }
    }

    /// Complete source handed to the compiler, including kerning and mark positioning.
    public static func fullSource(_ f: Font) -> String {
        var g = f; g.buildIndex(); let tags = Set(f.features.filter(\.enabled).map(\.tag)); var s = f.prefix + "\n"
        for c in f.classes { s += "@\(c.name) = [\(c.glyphs)];\n" }
        for x in f.features where x.enabled { s += "feature \(x.tag) {\n" + (x.names.map { $0.isEmpty ? "" : "featureNames { name \"\($0.replacingOccurrences(of: "\"", with: ""))\"; };\n" } ?? "") + "\(x.code)\n} \(x.tag);\n" }
        if !tags.contains("kern") { s += kern(g) }
        s += marks(g, skip: tags)
        return s
    }
    static func safe(_ s: String) -> String { String(s.unicodeScalars.map { $0.isASCII && ($0.properties.isAlphabetic || (48...57).contains($0.value) || "._".unicodeScalars.contains($0)) ? Character($0) : "_" }) }
    /// One number, or a variable value listing every master.
    static func scalar(_ f: Font, _ v: [Double]) -> String {
        let r = v.map { Int($0.rounded()) }; if Set(r).count == 1 { return "\(r[0])" }
        return "(" + zip(f.masters, r).map { m, x in let d = f.designLocation(m); return f.axes.map { "\($0.tag)=\(fmt($0.toUser(d[$0.tag]!)))" }.joined(separator: ",") + ":\(x)" }.joined(separator: " ") + ")"
    }

    public static func kern(_ f: Font) -> String {
        let order = Dictionary(f.glyphs.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a }), exp = Set(f.glyphs.filter(\.export).map(\.name))
        var R: [String: [String]] = [:], L: [String: [String]] = [:]; for g in f.glyphs where g.export { if let k = g.kernRight { R["@" + k, default: []].append(g.name) }; if let k = g.kernLeft { L["@" + k, default: []].append(g.name) } }
        var pairs = Set<[String]>(); for k in f.kerning.values { for (a, r) in k { for b in r.keys { pairs.insert([a, b]) } } }
        func members(_ s: String, _ m: [String: [String]]) -> [String] { s.hasPrefix("@") ? m[s] ?? [] : exp.contains(s) ? [s] : [] }
        func value(_ a: String, _ b: String, _ id: String) -> Double {
            if let v = f.kerning[id]?[a]?[b] { return v }
            let x = members(a, R).first, y = members(b, L).first; return x != nil && y != nil ? f.kern(x!, y!, master: id) ?? 0 : 0
        }
        func rtl(_ s: String, _ m: [String: [String]]) -> Bool { members(s, m).first.flatMap { f.glyph($0) }.flatMap(GlyphDB.script).map { ["hebr", "arab"].contains($0.tag) } ?? false }
        var gg: [String] = [], ex: [String] = [], cl: [String] = [], rt: [[String]] = [[], [], []], cls = ""
        for (k, v) in R.sorted(by: { $0.key < $1.key }) where pairs.contains(where: { $0[0] == k }) { cls += "@KR.\(safe(String(k.dropFirst()))) = [\(v.joined(separator: " "))];\n" }
        for (k, v) in L.sorted(by: { $0.key < $1.key }) where pairs.contains(where: { $0[1] == k }) { cls += "@KL.\(safe(String(k.dropFirst()))) = [\(v.joined(separator: " "))];\n" }
        func key(_ p: [String]) -> (Int, String, Int, String) { (order[p[0]] ?? 1 << 20, p[0], order[p[1]] ?? 1 << 20, p[1]) }
        for p in pairs.sorted(by: { key($0) < key($1) }) {
            guard !members(p[0], R).isEmpty, !members(p[1], L).isEmpty else { continue }
            let vals = f.masters.map { value(p[0], p[1], $0.id) }, ca = p[0].hasPrefix("@"), cb = p[1].hasPrefix("@")
            if ca && cb && vals.allSatisfy({ $0 == 0 }) { continue }
            let r = rtl(p[0], R), sv = scalar(f, vals), v = r ? "<\(sv) 0 \(sv) 0>" : sv
            let a = ca ? "@KR.\(safe(String(p[0].dropFirst())))" : p[0], b = cb ? "@KL.\(safe(String(p[1].dropFirst())))" : p[1]
            let line = "  \(ca != cb ? "enum " : "")pos \(a) \(b) \(v);", kind = !ca && !cb ? 0 : ca && cb ? 2 : 1
            if r { rt[kind].append(line) } else if kind == 0 { gg.append(line) } else if kind == 1 { // glyph+group beats group+glyph
                if ca { ex.append(line) } else { ex.insert(line, at: 0) } } else { cl.append(line) }
        }
        let a = gg + ex + cl, b = rt[0] + rt[1] + rt[2]; if a.isEmpty && b.isEmpty { return "" }
        return cls + "feature kern {\n" + [("KERN", a), ("KERN_RTL", b)].filter { !$0.1.isEmpty }.map { "lookup \($0.0) {\n  lookupflag IgnoreMarks;\n\($0.1.joined(separator: "\n"))\n} \($0.0);\n" }.joined() + "} kern;\n"
    }

    static func marks(_ f: Font, skip: Set<String>) -> String {
        let locs = f.masters.map { f.location(ofMaster: $0.id) }
        // anchor name → per-master points
        func all(_ g: Glyph) -> [String: [Pt]] {
            let per = zip(f.masters, locs).map { m, l in g.layer(m.id).map { f.anchors(f.aligned($0, at: l), at: l) } ?? [] }; var o: [String: [Pt]] = [:]
            for a in per.first ?? [] { let p = per.compactMap { $0.first { $0.name == a.name }?.pt }; if p.count == per.count { o[a.name] = p } }; return o
        }
        func code(_ p: [Pt]) -> String { "<anchor \(scalar(f, p.map(\.x))) \(scalar(f, p.map(\.y)))>" }
        var marks: [(String, [String: [Pt]])] = [], bases = marks, ligs = marks, curs = marks
        for g in f.glyphs where g.export { let a = all(g); if a.isEmpty { continue }
            if g.cat == .mark, a.keys.contains(where: { $0.hasPrefix("_") }) { marks.append((g.name, a)) } else if a.keys.contains(where: { $0.hasSuffix("_1") }) { ligs.append((g.name, a)) } else { bases.append((g.name, a)) }
            if a["entry"] != nil || a["exit"] != nil { curs.append((g.name, a)) } }
        let names = Set(marks.flatMap { $0.1.keys.filter { $0.hasPrefix("_") }.map { String($0.dropFirst()) } }).sorted(); var s = "", mk = "", mm = ""
        for n in names { for (g, a) in marks { if let p = a["_" + n] { s += "markClass \(g) \(code(p)) @MC_\(safe(n));\n" } } }
        for n in names { let c = "@MC_\(safe(n))"
            let b = bases.compactMap { g, a in a[n].map { "  pos base \(g) \(code($0)) mark \(c);" } }; if !b.isEmpty { mk += "lookup MARK_\(safe(n)) {\n\(b.joined(separator: "\n"))\n} MARK_\(safe(n));\n" }
            let l = ligs.compactMap { g, a -> String? in let k = (1...9).prefix { i in a.keys.contains { $0.hasSuffix("_\(i)") } }; guard k.contains(where: { a["\(n)_\($0)"] != nil }) else { return nil }; return "  pos ligature \(g) " + k.map { i in a["\(n)_\(i)"].map { "\(code($0)) mark \(c)" } ?? "<anchor NULL>" }.joined(separator: " ligComponent ") + ";" }
            if !l.isEmpty { mk += "lookup LIGA_\(safe(n)) {\n\(l.joined(separator: "\n"))\n} LIGA_\(safe(n));\n" }
            let m = marks.compactMap { g, a in a["_" + n] != nil ? a[n].map { "  pos mark \(g) \(code($0)) mark \(c);" } : nil }; if !m.isEmpty { mm += "lookup MKMK_\(safe(n)) {\n  lookupflag UseMarkFilteringSet \(c);\n\(m.joined(separator: "\n"))\n} MKMK_\(safe(n));\n" }
        }
        if !mk.isEmpty, !skip.contains("mark") { s += "feature mark {\n\(mk)} mark;\n" }; if !mm.isEmpty, !skip.contains("mkmk") { s += "feature mkmk {\n\(mm)} mkmk;\n" }
        if !curs.isEmpty, !skip.contains("curs") { s += "feature curs {\n  lookupflag RightToLeft IgnoreMarks;\n" + curs.map { g, a in "  pos cursive \(g) \(a["entry"].map(code) ?? "<anchor NULL>") \(a["exit"].map(code) ?? "<anchor NULL>");\n" }.joined() + "} curs;\n" }
        return s
    }
}
