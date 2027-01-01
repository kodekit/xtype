import Foundation

public struct FeaError: Error, LocalizedError, Sendable { public var line: Int, message: String; public var errorDescription: String? { "Line \(line): \(message)" } }

/// Compiles AFDKO-style feature code to GSUB, GPOS and GDEF.
final class FeatureCompiler {
    struct Tok { enum K { case word, cls, num, sym, str }; var k: K, s: String, line: Int }
    let font: Font, glyphs: [String: Int], order: [String], store: VarStoreBuilder, model: VariationModel, variable: Bool
    var warnings: [String] = [], extraTables: [String: [UInt8]] = [:], maxContext = 0
    var nameSink: (String) -> Int = { _ in 0 }
    var variationRecords: [(ranges: [(Int, Double, Double)], subs: [Int: Int])] = []
    private var t: [Tok] = [], i = 0
    private var systems: [[String]] = [], classes: [String: [Int]] = [:], anchorDefs: [String: AnchorRec] = [:], valueDefs: [String: ValueRec] = [:], markClasses: [String: MarkClass] = [:]
    private var lookups: [Lookup] = [], named: [String: Lookup] = [:]
    private var feats: [String: [[String]: [Lookup]]] = [:], params: [String: [String]] = [:]
    // state inside a feature
    private var tag: String?, cur: Lookup?, inNamed: Lookup?, namedBlock: String?, flag = 0, markSet: Int?, markSets: [[Int]] = []
    private var active: [[String]] = [], preScript: [Lookup] = [], scriptDflt: [String: [Lookup]] = [:], curScript: String?, aaltRefs: [String] = [], aaltOwn: [Int: [Int]] = [:]
    private var gdefClasses: [Int: Int]?, attachClasses: [[Int]] = [], carets: [Int: [Int]] = [:], tableNames = Set<String>()
    private let evalAxes: [Axis], evalLoc: [String: Double]
    private var models: [[[String: Double]]: VariationModel] = [:], helper = Font()

    init(font: Font, order: [String], production: [Compiler.G], store: VarStoreBuilder, model: VariationModel, variable: Bool) {
        self.font = font; self.order = order; self.store = store; self.model = model; self.variable = variable
        glyphs = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        func dec<T: Decodable>(_ k: String, _ d: T) -> T { font.params[k].flatMap { try? JSONDecoder().decode(T.self, from: Data($0.utf8)) } ?? d }
        evalAxes = font.axes.isEmpty ? dec("_axes", []) : font.axes; evalLoc = dec("_location", [:]); helper.axes = evalAxes
    }

    // MARK: Lexer
    static func lex(_ s: String) throws -> [Tok] {
        var out: [Tok] = [], line = 1; let c = Array(s.unicodeScalars); var i = 0
        func word(_ u: Unicode.Scalar) -> Bool { u.value > 127 || (48...57).contains(u.value) || (65...90).contains(u.value) || (97...122).contains(u.value) || "._-+*:^~!/|$%".unicodeScalars.contains(u) }
        while i < c.count {
            let u = c[i]
            if u == "\n" || u == "\r" { if u == "\n" { line += 1 }; i += 1; continue }
            if u == " " || u == "\t" || u == "\u{FEFF}" { i += 1; continue }
            if u == "#" { while i < c.count, c[i] != "\n" { i += 1 }; continue }
            if u == "\"" { var v = ""; i += 1; while i < c.count, c[i] != "\"" { if c[i] == "\n" { line += 1 }; v.unicodeScalars.append(c[i]); i += 1 }; guard i < c.count else { throw FeaError(line: line, message: "unterminated string") }; i += 1; out.append(Tok(k: .str, s: v, line: line)); continue }
            if u == "@" || u == "\\" || word(u) {
                let cls = u == "@"; var v = ""; if cls || u == "\\" { i += 1 }
                while i < c.count, word(c[i]) { v.unicodeScalars.append(c[i]); i += 1 }
                guard !v.isEmpty else { throw FeaError(line: line, message: "stray “\(u)”") }
                out.append(Tok(k: cls ? .cls : v.contains(where: \.isNumber) && "-.0123456789".contains(v.first!) && Double(v) != nil ? .num : .word, s: v, line: line)); continue
            }
            guard "{}[]()<>;,='".unicodeScalars.contains(u) else { throw FeaError(line: line, message: "unexpected character “\(u)”") }
            out.append(Tok(k: .sym, s: String(u), line: line)); i += 1
        }
        return out
    }
    private var line: Int { t.isEmpty ? 1 : t[min(i, t.count - 1)].line }
    private func fail(_ m: String) -> FeaError { FeaError(line: i < t.count ? t[i].line : t.last?.line ?? 1, message: m) }
    private func peek(_ s: String, _ o: Int = 0) -> Bool { i + o < t.count && t[i + o].s == s && t[i + o].k != .str && t[i + o].k != .cls }
    private func take(_ s: String) -> Bool { if peek(s) { i += 1; return true }; return false }
    private func expect(_ s: String) throws { guard take(s) else { throw fail("expected “\(s)”\(i < t.count ? " before “\(t[i].s)”" : "")") } }
    private func next() throws -> Tok { guard i < t.count else { throw fail("unexpected end of feature code") }; i += 1; return t[i - 1] }
    private func ident() throws -> String { let x = try next(); guard x.k == .word || x.k == .num else { i -= 1; throw fail("expected a name") }; return x.s }
    private func skipStatement() { while i < t.count, t[i].s != ";" || t[i].k != .sym { i += 1 }; i += 1 }

    func compile(_ source: String) throws {
        t = try Self.lex(source)
        while i < t.count { try statement() }
        if let b = feats["aalt"] ?? (aaltRefs.isEmpty && aaltOwn.isEmpty ? nil : [:]) { _ = b; buildAalt() }
        // Lookups used only from rules still need an index; keep definition order.
        let used = lookups; var n = [0, 0]
        for l in used { l.index = n[l.kind.isPos ? 1 : 0]; n[l.kind.isPos ? 1 : 0] += 1 }
        maxContext = lookups.map(\.context).max() ?? 0
    }

    private func statement() throws {
        let x = try next()
        if x.k == .cls { try expect("="); classes[x.s] = try glyphClass(); try expect(";"); return }
        switch x.s {
        case "languagesystem": let s = try ident(), l = try ident(); try expect(";"); systems.append([pad(s), pad(l)])
        case "markClass": try markClass()
        case "anchorDef": try anchorDef()
        case "valueRecordDef": let v = try value(); valueDefs[try ident()] = v; try expect(";")
        case "include": throw FeaError(line: x.line, message: "include() is not supported; paste the code into the font")
        case "lookup": try lookupBlock()
        case "feature": try featureBlock()
        case "table": try table()
        case ";": break
        default: throw FeaError(line: x.line, message: "“\(x.s)” is not allowed here")
        }
    }
    private func pad(_ s: String) -> String { s.count < 4 ? s + String(repeating: " ", count: 4 - s.count) : s }

    // MARK: Glyphs, classes, values
    private func gid(_ n: String, _ line: Int) throws -> Int? {
        if let g = glyphs[n] { return g }
        if let g = font.glyph(n) { if g.export { return nil }; return nil }
        throw FeaError(line: line, message: "glyph “\(n)” is not in the font")
    }
    private func names(in w: String, _ line: Int) throws -> [Int] {
        if glyphs[w] != nil || font.glyph(w) != nil { return try gid(w, line).map { [$0] } ?? [] }
        // a-z style ranges
        for k in w.indices where w[k] == "-" && k > w.startIndex { let a = String(w[..<k]), b = String(w[w.index(after: k)...]); if let r = range(a, b) { return try r.compactMap { try gid($0, line) } } }
        throw FeaError(line: line, message: "glyph “\(w)” is not in the font")
    }
    private func range(_ a: String, _ b: String) -> [String]? {
        guard a.count == b.count, !a.isEmpty else { return nil }
        let x = Array(a.unicodeScalars), y = Array(b.unicodeScalars); guard let p = x.indices.first(where: { x[$0] != y[$0] }) else { return [a] }
        var q = x.count - 1; while q > p, x[q] == y[q] { q -= 1 }
        let pre = String(String.UnicodeScalarView(x[..<p])), suf = String(String.UnicodeScalarView(x[(q + 1)...])), m = String(String.UnicodeScalarView(x[p...q])), n = String(String.UnicodeScalarView(y[p...q]))
        if let u = Int(m), let v = Int(n), u <= v, v - u < 70000 { return (u...v).map { pre + String(repeating: "0", count: max(0, m.count - String($0).count)) + String($0) + suf } }
        guard p == q, x[p].value < y[p].value, x[p].properties.isAlphabetic, y[p].properties.isAlphabetic, x[p].properties.isUppercase == y[p].properties.isUppercase else { return nil }
        return (x[p].value...y[p].value).compactMap { Unicode.Scalar($0).map { pre + String($0) + suf } }
    }
    private func glyphClass() throws -> [Int] {
        let x = try next()
        if x.k == .cls { guard let c = classes[x.s] ?? markClasses[x.s].map({ $0.marks.keys.sorted() }) else { throw FeaError(line: x.line, message: "class @\(x.s) is not defined") }; return c }
        if x.s == "[" {
            var out: [Int] = []
            while !peek("]") {
                let y = try next()
                if y.k == .cls { i -= 1; out += try glyphClass() }
                else if y.k == .word, i + 1 < t.count, t[i].s == "-" { let b = t[i + 1].s; guard let r = range(y.s, b) else { throw FeaError(line: y.line, message: "bad range \(y.s) - \(b)") }; i += 2; out += try r.compactMap { try gid($0, y.line) } }
                else if y.k == .word { out += try names(in: y.s, y.line) } else { i -= 1; throw fail("expected a glyph name or “]”") }
            }
            i += 1; var s = Set<Int>(); return out.filter { s.insert($0).inserted }
        }
        guard x.k == .word else { i -= 1; throw fail("expected a glyph or class") }
        return try gid(x.s, x.line).map { [$0] } ?? []
    }
    /// "10" or "(wght=100:10 wght=900:20)" with user-space coordinates.
    private func scalar() throws -> VarVal {
        if take("(") {
            var locs: [[String: Double]] = [], vals: [Double] = []
            while !take(")") {
                var l: [String: Double] = [:], v = 0.0
                while true {
                    let a = try ident(); try expect("="); let n = try ident(), p = n.split(separator: ":").map(String.init)
                    guard let d = Double(p[0]) else { throw fail("bad axis value “\(n)”") }; l[a] = d
                    if p.count > 1 { guard let q = Double(p[1]) else { throw fail("bad value “\(n)”") }; v = q; break }; if !take(",") { throw fail("expected “axis=position:value”") }
                }
                locs.append(l); vals.append(v)
            }
            let m: VariationModel
            do { if let c = models[locs] { m = c } else { m = try VariationModel(locs.map { helper.normalize(user: $0) }, axisOrder: evalAxes.map(\.tag)); models[locs] = m } } catch { throw fail("variable value: \(error.localizedDescription)") }
            if !variable { return VarVal(v: Int(m.interpolate(vals, at: helper.normalize(user: evalLoc)).rounded())) }
            let d = m.deltas(vals, rounded: true); return VarVal(v: Int(d[0]), idx: store.add(m, d).map { [$0.outer, $0.inner] })
        }
        let x = try next(); guard let v = Double(x.s), x.k == .num else { i -= 1; throw fail("expected a number") }; return VarVal(v: Int(v.rounded()))
    }
    private var atValue: Bool { i < t.count && (t[i].k == .num || peek("(") || (peek("<") && !peek("anchor", 1))) }
    private func value() throws -> ValueRec {
        if !peek("<") { return ValueRec(xa: try scalar()) }
        i += 1
        if take("NULL") { try expect(">"); return ValueRec() }
        if i < t.count, t[i].k == .word { let n = try ident(); try expect(">"); guard let v = valueDefs[n] else { throw fail("value record “\(n)” is not defined") }; return v }
        let v = ValueRec(xp: try scalar(), yp: try scalar(), xa: try scalar(), ya: try scalar())
        while take("<") { while !take(">") { i += 1; if i >= t.count { throw fail("expected “>”") } } } // device tables are obsolete
        try expect(">"); return v
    }
    private func anchor() throws -> AnchorRec? {
        try expect("<"); try expect("anchor"); if take("NULL") { try expect(">"); return nil }
        if i < t.count, t[i].k == .word { let n = try ident(); try expect(">"); guard let a = anchorDefs[n] else { throw fail("anchor “\(n)” is not defined") }; return a }
        let a = AnchorRec(x: try scalar(), y: try scalar()); if take("contourpoint") { _ = try next() }; try expect(">"); return a
    }
    private func anchorDef() throws { let a = AnchorRec(x: try scalar(), y: try scalar()); if take("contourpoint") { _ = try next() }; anchorDefs[try ident()] = a; try expect(";") }
    private func markClass() throws {
        let g = try glyphClass(); guard let a = try anchor() else { throw fail("a mark class needs a real anchor") }
        let n = try next(); guard n.k == .cls else { throw fail("expected a class name") }; try expect(";")
        var c = markClasses[n.s] ?? MarkClass(name: n.s); for x in g { c.marks[x] = a }; markClasses[n.s] = c
    }

    // MARK: Blocks
    private func lookupBlock() throws {
        let n = try ident()
        if take(";") { guard let l = named[n] else { throw fail("lookup “\(n)” is not defined") }; register(l); cur = nil; return }
        _ = take("useExtension"); try expect("{")
        let (f, m, c) = (flag, markSet, cur); if tag == nil { flag = 0; markSet = nil }; cur = nil; namedBlock = n; inNamed = nil
        while !take("}") { try rule() }
        guard try ident() == n else { throw fail("lookup block “\(n)” closes with a different name") }; try expect(";")
        if let l = inNamed { named[n] = l } else { named[n] = Lookup(.single); lookups.append(named[n]!) }
        namedBlock = nil; inNamed = nil; cur = nil; _ = c; if tag == nil { flag = f; markSet = m }
    }
    private func featureBlock() throws {
        let n = pad(try ident()); _ = take("useExtension"); try expect("{")
        tag = n; flag = 0; markSet = nil; cur = nil; curScript = nil; preScript = []; scriptDflt = [:]
        active = systems.isEmpty ? [["DFLT", "dflt"]] : systems
        if feats[n] == nil { feats[n] = [:] }
        while !take("}") { try rule() }
        guard pad(try ident()) == n else { throw fail("feature “\(n)” closes with a different tag") }; try expect(";"); tag = nil; cur = nil
    }
    private func register(_ l: Lookup) {
        guard let tag else { return }
        for s in active where !(feats[tag]![s] ?? []).contains(where: { $0 === l }) { feats[tag]![s, default: []].append(l) }
        if curScript == nil { if !preScript.contains(where: { $0 === l }) { preScript.append(l) } } else if active.first?[1] == "dflt", !scriptDflt[curScript!, default: []].contains(where: { $0 === l }) { scriptDflt[curScript!, default: []].append(l) }
    }
    private func lookup(_ k: Lookup.Kind) throws -> Lookup {
        if let l = inNamed {
            if l.kind == k { return l }
            throw fail("a lookup block can hold only one rule type")
        }
        if let l = cur, l.kind == k, l.flag == flag, l.markSet == markSet { return l }
        let l = Lookup(k); l.flag = flag; l.markSet = markSet; lookups.append(l)
        if let n = namedBlock { l.name = n; inNamed = l } else { cur = l }
        register(l); return l
    }
    private func rule() throws {
        let x = try next()
        if x.k == .cls { try expect("="); classes[x.s] = try glyphClass(); try expect(";"); return }
        switch x.s {
        case "script": let s = pad(try ident()); try expect(";"); curScript = s; active = [[s, "dflt"]]; cur = nil; flag = 0; markSet = nil; for l in preScript { register(l) }
        case "language":
            let l = pad(try ident()); var inc = true; while !peek(";") { let w = try ident(); if w == "exclude_dflt" || w == "excludeDFLT" { inc = false } }; try expect(";")
            let s = curScript ?? "DFLT"; active = [[s, l]]; cur = nil
            if inc { for k in preScript + (scriptDflt[s] ?? []) where l != "dflt" { register(k) } } else if l != "dflt" { feats[tag!]![[s, l]] = feats[tag!]![[s, l]] ?? [] }
        case "lookupflag": try lookupflag(); cur = nil
        case "lookup": guard namedBlock == nil else { throw fail("lookup blocks cannot be nested") }; try lookupBlock()
        case "feature": aaltRefs.append(pad(try ident())); try expect(";")
        case "sub", "substitute", "rsub", "reversesub": try sub(x.s.hasPrefix("r"))
        case "pos", "position": try pos(false)
        case "enum", "enumerate": guard take("pos") || take("position") else { throw fail("expected “pos”") }; try pos(true)
        case "ignore": let p = try next().s.hasPrefix("p"); try ignore(p)
        case "subtable": try expect(";"); (inNamed ?? cur)?.classPairs.append([])
        case "markClass": try markClass()
        case "anchorDef": try anchorDef()
        case "parameters", "sizemenuname": skipStatement()
        case "featureNames", "cvParameters": try featureNames()
        case ";": break
        default: throw FeaError(line: x.line, message: "“\(x.s)” is not a feature statement")
        }
    }
    private func featureNames() throws {
        try expect("{"); var depth = 1, label = ""
        while depth > 0 { let x = try next(); if x.k == .str { if label.isEmpty { label = decode(x.s) } } else if x.s == "{" { depth += 1 } else if x.s == "}" { depth -= 1 } }
        if i < t.count, t[i].k == .word { i += 1 }; try expect(";"); if let tag, !label.isEmpty { params[tag] = [label] }
    }
    private func decode(_ s: String) -> String { // \XXXX escapes
        var out: [UInt16] = [], it = Array(s.utf16)[...]
        while let c = it.first { if c == 92, it.count >= 5, let h = String(decoding: it.dropFirst().prefix(4), as: UTF16.self) as String?, let v = UInt16(h, radix: 16) { out.append(v); it = it.dropFirst(5) } else { out.append(c); it = it.dropFirst() } }
        return String(decoding: out, as: UTF16.self)
    }
    private func lookupflag() throws {
        flag = 0; markSet = nil
        while !take(";") {
            let x = try next()
            switch x.s {
            case "RightToLeft": flag |= 1; case "IgnoreBaseGlyphs": flag |= 2; case "IgnoreLigatures": flag |= 4; case "IgnoreMarks": flag |= 8
            case "MarkAttachmentType": let g = try glyphClass().sorted(); let k = attachClasses.firstIndex(of: g) ?? { attachClasses.append(g); return attachClasses.count - 1 }(); flag |= (k + 1) << 8
            case "UseMarkFilteringSet": let g = try glyphClass().sorted(); markSet = markSets.firstIndex(of: g) ?? { markSets.append(g); return markSets.count - 1 }(); flag |= 16
            default: if let v = Int(x.s), v >= 0, v < 65536 { flag |= v } else { throw FeaError(line: x.line, message: "unknown lookup flag “\(x.s)”") }
            }
        }
    }

    // MARK: Rules
    private struct Item { var g: [Int]; var marked = false; var lookups: [Lookup] = []; var value: ValueRec?; var isClass = false }
    private func pattern(_ values: Bool) throws -> [Item] {
        var out: [Item] = []
        while i < t.count, t[i].k == .cls || t[i].s == "[" || (t[i].k == .word && !["by", "from", "lookup"].contains(t[i].s)) {
            let c = t[i].k == .cls || t[i].s == "["; var it = Item(g: try glyphClass(), isClass: c); if take("'") { it.marked = true }
            while it.marked, take("lookup") { let n = try ident(); guard let l = named[n] else { throw fail("lookup “\(n)” is not defined") }; it.lookups.append(l) }
            if values, atValue { it.value = try value() }
            out.append(it)
        }
        return out
    }
    private func split(_ p: [Item]) throws -> (back: [[Int]], input: [Item], ahead: [[Int]])? {
        guard let a = p.firstIndex(where: \.marked), let b = p.lastIndex(where: \.marked) else { return nil }
        guard p[a...b].allSatisfy(\.marked) else { throw fail("marked glyphs must be next to each other") }
        return (p[..<a].map(\.g), Array(p[a...b]), p[(b + 1)...].map(\.g))
    }
    private func anon(_ k: Lookup.Kind, _ host: Lookup, _ canAdd: (Lookup) -> Bool, _ add: (Lookup) -> Void) -> Lookup {
        if let l = lookups.last(where: { $0.name == "anon\(ObjectIdentifier(host).hashValue)" && $0.kind == k }), canAdd(l) { add(l); return l }
        let l = Lookup(k); l.name = "anon\(ObjectIdentifier(host).hashValue)"; l.flag = host.flag; l.markSet = host.markSet; lookups.append(l); add(l); return l
    }
    private func sub(_ reverse: Bool) throws {
        let p = try pattern(false), ln = line; guard !p.isEmpty else { throw fail("empty substitution") }
        let ctx = try split(p), input = ctx?.input ?? p
        var out: [Item] = [], alt = false
        if take("by") { if take("NULL") { out = [] } else { out = try pattern(false) } }
        else if take("from") { alt = true; out = [Item(g: try glyphClass(), isClass: true)] }
        else if ctx == nil { throw fail("expected “by” or “from”") }
        else { try expect(";"); let h = try lookup(.subChain); h.chains.append(chain(ctx!, input)); return }
        try expect(";")
        if input.contains(where: \.g.isEmpty) || out.contains(where: \.g.isEmpty) { return } // refers to non-exported glyphs only
        func single() throws -> [Int: Int] {
            let a = input[0].g, b = out[0].g; guard b.count == 1 || a.count == b.count else { throw FeaError(line: ln, message: "classes have different sizes (\(a.count) and \(b.count))") }
            return Dictionary(a.enumerated().map { ($1, b.count == 1 ? b[0] : b[$0]) }, uniquingKeysWith: { x, _ in x })
        }
        if reverse { guard input.count == 1, out.count == 1 else { throw FeaError(line: ln, message: "rsub replaces exactly one glyph") }; try lookup(.reverse).reverse.append((ctx?.back ?? [], ctx?.ahead ?? [], try single())); return }
        let kind: Lookup.Kind = alt ? .alternate : input.count > 1 ? .ligature : out.count == 1 ? .single : .multiple
        if kind == .ligature, out.count != 1 { throw FeaError(line: ln, message: "a ligature rule produces exactly one glyph") }
        var ligs: [[Int]: Int] = [:]
        if kind == .ligature { var seqs: [[Int]] = [[]]; for x in input { seqs = seqs.flatMap { s in x.g.map { s + [$0] } } }; for s in seqs { ligs[s] = out[0].g[0] } }
        let sing = kind == .single ? try single() : [:]
        if kind == .multiple, out.contains(where: { $0.g.count != 1 }) { throw FeaError(line: ln, message: "multiple substitution needs single glyphs on the right") }
        let mult = alt ? out[0].g : out.map { $0.g[0] }
        func fits(_ l: Lookup) -> Bool { switch kind { case .single: return sing.allSatisfy { l.single[$0.key] == nil || l.single[$0.key] == $0.value }; case .ligature: return ligs.allSatisfy { l.ligature[$0.key] == nil || l.ligature[$0.key] == $0.value }; default: return input[0].g.allSatisfy { l.multiple[$0] == nil || l.multiple[$0] == mult } } }
        func add(_ l: Lookup) { switch kind { case .single: l.single.merge(sing) { a, _ in a }; case .ligature: l.ligature.merge(ligs) { a, _ in a }; default: for g in input[0].g where l.multiple[g] == nil { l.multiple[g] = mult } } }
        if let c = ctx { let h = try lookup(.subChain); let a = anon(kind, h, fits, add); var r = ChainRule(back: c.back, input: input.map(\.g), ahead: c.ahead); r.recs = [(0, a)]; h.chains.append(r); return }
        if tag == "aalt", namedBlock == nil { for g in input[0].g { aaltOwn[g, default: []] += kind == .single ? [sing[g]!] : mult }; return }
        let l = try lookup(kind); if !fits(l) { warnings.append("Feature code line \(ln): a glyph already has a substitution in this lookup; the first rule wins.") }; add(l)
    }
    private func chain(_ c: (back: [[Int]], input: [Item], ahead: [[Int]]), _ input: [Item]) -> ChainRule {
        var r = ChainRule(back: c.back, input: input.map(\.g), ahead: c.ahead); for (k, x) in input.enumerated() { for l in x.lookups { r.recs.append((k, l)) } }; return r
    }
    private func ignore(_ isPos: Bool) throws {
        repeat {
            var p = try pattern(false); guard !p.isEmpty else { throw fail("empty ignore rule") }; if !p.contains(where: \.marked) { p[0].marked = true }
            let c = try split(p)!; if p.contains(where: \.g.isEmpty) { continue }; try lookup(isPos ? .posChain : .subChain).chains.append(ChainRule(back: c.back, input: c.input.map(\.g), ahead: c.ahead))
        } while take(",")
        try expect(";")
    }
    private func markTargets(_ l: Lookup) throws -> [String: AnchorRec] {
        var out: [String: AnchorRec] = [:]
        while peek("<") { let a = try anchor(); if !take("mark") { if a == nil { break }; throw fail("expected “mark @class”") }; let n = try next(); guard n.k == .cls, let c = markClasses[n.s] else { throw fail("mark class @\(n.s) is not defined") }
            if let k = l.marks.firstIndex(where: { $0.name == n.s }) { l.marks[k] = c } else {
                if l.marks.contains(where: { !Set($0.marks.keys).isDisjoint(with: c.marks.keys) }) { throw fail("mark class @\(n.s) shares glyphs with another class in this lookup; use separate lookups") }; l.marks.append(c) }
            out[n.s] = a }
        return out
    }
    private func pos(_ enumerate: Bool) throws {
        if peek("cursive") { i += 1; let g = try glyphClass(), a = try anchor(), b = try anchor(); try expect(";"); let l = try lookup(.cursive); for x in g { l.cursive[x] = (a, b) }; return }
        for (w, k) in [("base", Lookup.Kind.markBase), ("mark", .markMark)] where peek(w) { i += 1; let g = try glyphClass(), l = try lookup(k), m = try markTargets(l); try expect(";"); for x in g { l.bases[x, default: [:]].merge(m) { $1 } }; return }
        if peek("ligature") { i += 1; let g = try glyphClass(), l = try lookup(.markLig); var c = [try markTargets(l)]; while take("ligComponent") { c.append(try markTargets(l)) }; try expect(";"); for x in g { l.ligs[x] = c }; return }
        let ln = line; var p = try pattern(true); guard !p.isEmpty else { throw fail("empty positioning rule") }
        if let c = try split(p) {
            if let v = p.last?.value, !(p.last!.marked), c.input.last?.value == nil { p[p.lastIndex(where: \.marked)!].value = v } // "pos a' b 10"
            try expect(";"); if p.contains(where: \.g.isEmpty) { return }
            let h = try lookup(.posChain), input = p.filter(\.marked); var r = chain(c, input)
            for (k, x) in input.enumerated() { if let v = x.value { r.recs.append((k, anon(.posSingle, h, { l in x.g.allSatisfy { l.posSingle[$0] == nil || l.posSingle[$0] == v } }, { l in for g in x.g { l.posSingle[g] = v } }))) } }
            r.recs.sort { $0.pos < $1.pos }; h.chains.append(r); return
        }
        try expect(";"); if p.contains(where: \.g.isEmpty) { return }
        if p.count == 1 { guard let v = p[0].value else { throw FeaError(line: ln, message: "missing value") }; let l = try lookup(.posSingle); for g in p[0].g { l.posSingle[g] = v }; return }
        guard p.count == 2 else { throw FeaError(line: ln, message: "pair positioning takes two glyphs; mark glyphs with ' for contextual rules") }
        let (v, w): (ValueRec, ValueRec) = p[0].value != nil ? (p[0].value!, p[1].value ?? ValueRec()) : (p[1].value ?? ValueRec(), ValueRec())
        guard p[0].value != nil || p[1].value != nil else { throw FeaError(line: ln, message: "missing value") }
        let l = try lookup(.pair)
        if enumerate || (!p[0].isClass && !p[1].isClass) { for a in p[0].g { for b in p[1].g where l.pairs[a]?[b] == nil { l.pairs[a, default: [:]][b] = (v, w) } } }
        else { l.addClassPair(Set(p[0].g), Set(p[1].g), v, w) }
    }
    private func table() throws {
        let n = try ident(); try expect("{"); tableNames.insert(n)
        while !peek("}") {
            if n == "GDEF", take("GlyphClassDef") {
                var m: [Int: Int] = [:]; for k in 1...4 { if peek(";") { break }; if !peek(",") { for g in try glyphClass() { m[g] = k } }; _ = take(",") }; try expect(";"); gdefClasses = m
            } else if n == "GDEF", take("LigatureCaretByPos") { let g = try glyphClass(); var c: [Int] = []; while !take(";") { c.append(try scalar().v) }; for x in g { carets[x] = c } }
            else { if i >= t.count { throw fail("table \(n) is not closed") }; skipStatement(); if n != "GDEF", !warnings.contains(where: { $0.contains("table \(n)") }) { warnings.append("Feature code: table \(n) is set in Font Info; the block was ignored.") } }
        }
        i += 1; guard try ident() == n else { throw fail("table block closes with a different tag") }; try expect(";")
    }
    private func buildAalt() {
        var m = aaltOwn
        for r in aaltRefs { for l in (feats[r]?.values.flatMap { $0 } ?? []).sorted(by: { a, b in lookups.firstIndex { $0 === a }! < lookups.firstIndex { $0 === b }! }) { if l.kind == .single { for (a, b) in l.single where !m[a, default: []].contains(b) { m[a, default: []].append(b) } } else if l.kind == .alternate { for (a, b) in l.multiple { for x in b where !m[a, default: []].contains(x) { m[a, default: []].append(x) } } } } }
        let s = Lookup(.single), a = Lookup(.alternate); for (g, v) in m { if v.count == 1 { s.single[g] = v[0] } else { a.multiple[g] = v } }
        let ls = [s, a].filter { !$0.single.isEmpty || !$0.multiple.isEmpty }; lookups.insert(contentsOf: ls, at: 0)
        for sys in systems.isEmpty ? [["DFLT", "dflt"]] : systems { feats["aalt", default: [:]][sys] = ls }
    }

    // MARK: Tables
    func buildGSUB() -> [UInt8]? { build(false) }
    func buildGPOS() -> [UInt8]? { build(true) }
    private func build(_ isPos: Bool) -> [UInt8]? {
        var ls = lookups.filter { $0.kind.isPos == isPos }
        let vr = isPos ? [] : variationRecords.filter { !$0.subs.isEmpty }
        var vl: [Lookup] = []; for r in vr { let l = Lookup(.single); l.single = r.subs; l.index = ls.count + vl.count; vl.append(l) }
        ls += vl; guard !ls.isEmpty else { return nil }
        var subs: [[[UInt8]]] = []; for l in ls { do { subs.append(try l.subtables()) } catch { warnings.append(error.localizedDescription); subs.append([]) } }
        // features: unique (tag, lookups)
        var fl: [(tag: String, l: [Int])] = [], sys: [[String]: [Int]] = [:]
        for (tg, m) in feats.sorted(by: { $0.key < $1.key }) {
            for (s, x) in m.sorted(by: { $0.key.lexicographicallyPrecedes($1.key) }) {
                let idx = x.filter { $0.kind.isPos == isPos }.map(\.index).sorted(); if idx.isEmpty { continue }
                let k = fl.firstIndex { $0.tag == tg && $0.l == idx } ?? { fl.append((tg, idx)); return fl.count - 1 }(); sys[s, default: []].append(k)
            }
        }
        for s in systems + (sys.isEmpty ? [["DFLT", "dflt"]] : []) where sys[s] == nil { sys[s] = [] }
        // Every language must list the script default's features it does not override
        if !vr.isEmpty { fl.append(("rvrn", [])); for s in sys.keys { sys[s]!.append(fl.count - 1) } }
        let order = fl.indices.sorted { ($0 < fl.count ? fl[$0].tag : "", $0) < (fl[$1].tag, $1) }; var inv = Array(repeating: 0, count: fl.count); for (n, o) in order.enumerated() { inv[o] = n }
        let scripts = Set(sys.keys.map { $0[0] }).sorted(), sl = Block(); sl.w.u16(scripts.count)
        for s in scripts { sl.w.tag(s); let sb = Block(); let langs = sys.keys.filter { $0[0] == s }.map { $0[1] }.sorted()
            func ls(_ l: String) -> Block { let b = Block(); b.w.u16(0); b.w.u16(0xFFFF); let f = Set(sys[[s, l]]!.map { inv[$0] }).sorted(); b.w.u16(f.count); for x in f { b.w.u16(x) }; return b }
            sb.link(langs.contains("dflt") ? ls("dflt") : nil); let o = langs.filter { $0 != "dflt" }; sb.w.u16(o.count); for l in o { sb.w.tag(l); sb.link(ls(l)) }; sl.link(sb) }
        func feat(_ tg: String, _ l: [Int]) -> Block { let b = Block()
            if let n = params[tg]?.first, !isPos { let p = Block(); p.w.u16(0); let id = nameSink(n); p.w.u16(id); if tg.hasPrefix("cv") { for _ in 0..<6 { p.w.u16(0) } }; b.link(p) } else { b.w.u16(0) }
            b.w.u16(l.count); for x in l { b.w.u16(x) }; return b }
        let fb = Block(); fb.w.u16(fl.count); for o in order { fb.w.tag(fl[o].tag); fb.link(feat(fl[o].tag, fl[o].l)) }
        guard let sbytes = sl.pack(), let fbytes = fb.pack() else { warnings.append("The feature list is too large."); return nil }
        // lookup list, with extension subtables when 16-bit offsets would overflow
        let ext = subs.reduce(0) { $0 + $1.reduce(0) { $0 + $1.count } } > 48000
        var heads: [Writer] = [], body = Writer(), fix: [(Int, Int, Int)] = []
        for (k, l) in ls.enumerated() { var h = Writer(); h.u16(ext ? (isPos ? 9 : 7) : l.kind.type); h.u16(l.flag); h.u16(subs[k].count); for _ in subs[k] { h.u16(0) }; if let m = l.markSet { h.u16(m) }; heads.append(h) }
        var lw = Writer(); lw.u16(ls.count); var o = 2 + 2 * ls.count, starts: [Int] = []; for h in heads { lw.u16(o); starts.append(o); o += h.count }
        for h in heads { lw.bytes(h.b) }
        if ext {
            for (k, s) in subs.enumerated() { for (j, d) in s.enumerated() { let at = lw.count; lw.set16(starts[k] + 6 + 2 * j, at - starts[k]); lw.u16(1); lw.u16(ls[k].kind.type); lw.u32(0); fix.append((at, body.count, 0)); body.bytes(d); body.pad(2) } }
            let b0 = lw.count; for f in fix { lw.set32(f.0 + 4, b0 + f.1 - f.0) }; lw.bytes(body.b)
        } else { for (k, s) in subs.enumerated() { for (j, d) in s.enumerated() { lw.set16(starts[k] + 6 + 2 * j, lw.count - starts[k]); lw.bytes(d); lw.pad(2) } } }
        var w = Writer(); w.u16(1); w.u16(vr.isEmpty ? 0 : 1); let h = vr.isEmpty ? 10 : 14; w.u16(h); w.u16(h + sbytes.count); w.u16(h + sbytes.count + fbytes.count); if !vr.isEmpty { w.u32(0) }
        w.bytes(sbytes); w.bytes(fbytes); w.bytes(lw.b)
        if !vr.isEmpty {
            w.pad(4); w.set32(10, w.count); let fi = inv[fl.count - 1]; var v = Writer(); v.u16(1); v.u16(0); v.u32(vr.count); var off = 8 + 8 * vr.count, bod = Writer()
            for (r, l) in zip(vr, vl) {
                var c = Writer(); c.u16(r.ranges.count); for k in r.ranges.indices { c.u32(2 + 4 * r.ranges.count + 8 * k) }; for x in r.ranges { c.u16(1); c.u16(x.0); c.f2dot14(x.1); c.f2dot14(x.2) }
                var s = Writer(); s.u16(1); s.u16(0); s.u16(1); s.u16(fi); s.u32(12); s.u16(0); s.u16(1); s.u16(l.index)
                v.u32(off); v.u32(off + c.count); off += c.count + s.count; bod.bytes(c.b); bod.bytes(s.b)
            }
            w.bytes(v.b); w.bytes(bod.b)
        }
        return w.b
    }
    func buildGDEF() -> [UInt8]? {
        var cls = gdefClasses ?? [:]
        if gdefClasses == nil {
            let marks = Set(markClasses.values.flatMap { $0.marks.keys })
            for (n, g) in glyphs { guard let x = font.glyph(n) else { continue }; cls[g] = marks.contains(g) || (x.cat == .mark && x.layers.first?.width == 0) ? 3 : x.cat == .ligature ? 2 : 1 }
        }
        for g in font.glyphs { if let i = glyphs[g.name], carets[i] == nil, let l = g.layer(font.defaultMaster!.id) { let c = l.anchors.filter { $0.name.hasPrefix("caret") }.map { Int($0.x.rounded()) }.sorted(); if !c.isEmpty { carets[i] = c } } }
        guard !cls.isEmpty || !store.isEmpty else { return nil }
        let vs = variable && !store.isEmpty, b = Block(); b.w.u16(1); b.w.u16(vs ? 3 : markSets.isEmpty ? 0 : 2)
        b.link(OT.classDef(cls)); b.w.u16(0)
        if carets.isEmpty { b.w.u16(0) } else { let c = Block(), g = carets.keys.sorted(); c.link(OT.coverage(g)); c.w.u16(g.count); for x in g { let l = Block(); l.w.u16(carets[x]!.count); for v in carets[x]! { let k = Block(); k.w.u16(1); k.w.u16(v); l.link(k) }; c.link(l) }; b.link(c) }
        if attachClasses.isEmpty { b.w.u16(0) } else { b.link(OT.classDef(Dictionary(attachClasses.enumerated().flatMap { i, s in s.map { ($0, i + 1) } }, uniquingKeysWith: { a, _ in a }))) }
        if vs || !markSets.isEmpty { if markSets.isEmpty { b.w.u16(0) } else { // mark sets use 32-bit offsets
            let m = Block(); m.w.u16(1); m.w.u16(markSets.count); let cov = markSets.map { OT.coverage($0).pack()! }; var o = 4 + 4 * markSets.count; for c in cov { m.w.u32(o); o += c.count }; for c in cov { m.w.bytes(c) }; b.link(m) } }
        let vsAt = b.w.count; if vs { b.w.u32(0) }
        guard var out = b.pack() else { return nil }
        if vs { while out.count % 4 != 0 { out.append(0) }; var w = Writer(); w.b = out; w.set32(vsAt, w.count); w.bytes(store.build()); out = w.b }
        return out
    }
}
