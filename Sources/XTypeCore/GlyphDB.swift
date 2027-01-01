import Foundation

public enum GlyphCategory: String, Sendable, CaseIterable { case letter, mark, number, punctuation, symbol, separator, ligature, other }

/// Glyph names, Unicode data, categories and accent recipes.
public enum GlyphDB {
    static let parsed: (toName: [UInt32: String], toCode: [String: UInt32]) = {
        var a: [UInt32: String] = [:], b: [String: UInt32] = [:]
        for (i, src) in [aglNames, aglAliases].enumerated() {
            for e in src.split(separator: " ") {
                let k = e.firstIndex(of: ":")!; let u = UInt32(e[..<k], radix: 16)!, n = String(e[e.index(after: k)...])
                if i == 0 { a[u] = n }
                if b[n] == nil { b[n] = u }
            }
        }
        for (u, n) in extraNames { a[u] = n; b[n] = u }
        return (a, b)
    }()
    /// Combining marks get the short "…comb" names used throughout type design.
    static let extraNames: [UInt32: String] = [
        0x0300: "gravecomb", 0x0301: "acutecomb", 0x0302: "circumflexcomb", 0x0303: "tildecomb", 0x0304: "macroncomb", 0x0306: "brevecomb",
        0x0307: "dotaccentcomb", 0x0308: "dieresiscomb", 0x0309: "hookabovecomb", 0x030A: "ringcomb", 0x030B: "hungarumlautcomb", 0x030C: "caroncomb",
        0x0312: "commaturnedabovecomb", 0x0326: "commaaccentcomb", 0x0323: "dotbelowcomb", 0x0327: "cedillacomb", 0x0328: "ogonekcomb", 0x031B: "horncomb",
        0x0331: "macronbelowcomb", 0x0324: "dieresisbelowcomb", 0x0325: "ringbelowcomb", 0x032D: "circumflexbelowcomb", 0x032E: "brevebelowcomb",
        0x0330: "tildebelowcomb", 0x00A0: "nbspace", 0x1E9E: "germandbls.cap", 0x20BF: "bitcoin", 0x20BA: "liraturkish", 0x20BD: "ruble", 0x20B9: "rupeeindian",
    ]
    public static func unicode(name: String) -> UInt32? {
        if let u = parsed.toCode[name] { return u }
        if name.hasPrefix("uni"), name.count == 7, let u = UInt32(name.dropFirst(3), radix: 16) { return u }
        if name.hasPrefix("u"), (5...7).contains(name.count), let u = UInt32(name.dropFirst(), radix: 16), Unicode.Scalar(u) != nil { return u }
        return nil
    }
    public static func name(unicode u: UInt32) -> String {
        parsed.toName[u] ?? (u > 0xFFFF ? String(format: "u%05X", u) : String(format: "uni%04X", u))
    }
    /// Final glyph name for the post table.
    public static func production(_ g: Glyph) -> String {
        if let p = g.productionName, !p.isEmpty { return p }
        let parts = g.name.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let suffix = parts.count > 1 ? "." + parts[1] : ""
        if g.name.hasPrefix(".") { return g.name }
        if let u = unicode(name: g.name), g.unicodes.contains(u), let n = aglSafe(u) { return n }
        if let u = g.unicodes.first { return aglSafe(u) ?? (u > 0xFFFF ? String(format: "u%05X", u) : String(format: "uni%04X", u)) }
        if let u = unicode(name: parts[0]) { return (aglSafe(u) ?? String(format: u > 0xFFFF ? "u%05X" : "uni%04X", u)) + suffix }
        let ok = g.name.unicodeScalars.map { s in s.isASCII && (s.properties.isAlphabetic || (48...57).contains(s.value) || s == "." || s == "_") ? String(s) : "_" }.joined()
        return String((ok.first?.isNumber ?? true ? "g" + ok : ok).prefix(63))
    }
    static func aglSafe(_ u: UInt32) -> String? { extraNames[u] == nil ? parsed.toName[u] : nil }

    public static func category(name: String, unicode: UInt32?) -> GlyphCategory {
        let base = name.split(separator: ".").first.map(String.init) ?? name
        guard let u = unicode ?? self.unicode(name: base), let s = Unicode.Scalar(u) else {
            if base.contains("_") { return .ligature }
            if base.hasSuffix("comb") || base.contains("comb.") { return .mark }
            return name.hasPrefix(".") ? .other : .letter
        }
        if (0xFB00...0xFB06).contains(u) { return .ligature }
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter, .modifierLetter: return .letter
        case .nonspacingMark, .spacingMark, .enclosingMark: return .mark
        case .decimalNumber, .letterNumber, .otherNumber: return .number
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation, .otherPunctuation: return .punctuation
        case .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol: return .symbol
        case .spaceSeparator, .lineSeparator, .paragraphSeparator: return .separator
        default: return .other
        }
    }
    public static func unicodeName(_ u: UInt32) -> String { Unicode.Scalar(u)?.properties.name ?? "" }
    public static func isUpper(_ g: Glyph) -> Bool { g.unicodes.first.flatMap(Unicode.Scalar.init)?.properties.isUppercase ?? (g.name.first?.isUppercase ?? false) }
    public static func isLower(_ g: Glyph) -> Bool { g.unicodes.first.flatMap(Unicode.Scalar.init)?.properties.isLowercase ?? false }

    private static let scripts: [(ClosedRange<UInt32>, String, String)] = [
        (0x41...0x24F, "Latin", "latn"), (0x1E00...0x1EFF, "Latin", "latn"), (0x2C60...0x2C7F, "Latin", "latn"), (0xA720...0xA7FF, "Latin", "latn"), (0xFB00...0xFB06, "Latin", "latn"),
        (0x370...0x3FF, "Greek", "grek"), (0x1F00...0x1FFF, "Greek", "grek"), (0x400...0x52F, "Cyrillic", "cyrl"), (0x2DE0...0x2DFF, "Cyrillic", "cyrl"), (0xA640...0xA69F, "Cyrillic", "cyrl"),
        (0x530...0x58F, "Armenian", "armn"), (0x590...0x5FF, "Hebrew", "hebr"), (0xFB1D...0xFB4F, "Hebrew", "hebr"), (0x600...0x6FF, "Arabic", "arab"), (0x750...0x77F, "Arabic", "arab"),
        (0x8A0...0x8FF, "Arabic", "arab"), (0xFB50...0xFDFF, "Arabic", "arab"), (0xFE70...0xFEFF, "Arabic", "arab"), (0x900...0x97F, "Devanagari", "dev2"), (0x980...0x9FF, "Bengali", "bng2"),
        (0xA00...0xA7F, "Gurmukhi", "gur2"), (0xA80...0xAFF, "Gujarati", "gjr2"), (0xB80...0xBFF, "Tamil", "tml2"), (0xC00...0xC7F, "Telugu", "tel2"), (0xC80...0xCFF, "Kannada", "knd2"),
        (0xD00...0xD7F, "Malayalam", "mlm2"), (0xE00...0xE7F, "Thai", "thai"), (0xE80...0xEFF, "Lao", "lao "), (0x10A0...0x10FF, "Georgian", "geor"), (0x1200...0x137F, "Ethiopic", "ethi"),
        (0x3040...0x309F, "Hiragana", "kana"), (0x30A0...0x30FF, "Katakana", "kana"), (0x4E00...0x9FFF, "Han", "hani"), (0xAC00...0xD7AF, "Hangul", "hang"),
    ]
    public static func script(_ g: Glyph) -> (name: String, tag: String)? {
        let base = g.name.split(separator: ".").first.map(String.init) ?? g.name
        guard let u = g.unicodes.first ?? unicode(name: base) ?? base.split(separator: "_").first.flatMap({ unicode(name: String($0)) }) else { return nil }
        guard Unicode.Scalar(u)?.properties.isAlphabetic ?? false || u >= 0x370 else { return nil }
        return scripts.first { $0.0.contains(u) }.map { ($0.1, $0.2) }
    }

    /// Base + marks for an accented character, from Unicode canonical decomposition.
    public static func recipe(for g: Glyph, in font: Font) -> [String]? {
        let parts = g.name.split(separator: ".", maxSplits: 1).map(String.init)
        guard let base = parts.first else { return nil }
        let suffix = parts.count > 1 ? "." + parts[1] : ""
        func pick(_ n: String) -> String? { font.glyph(n + suffix) != nil && !suffix.isEmpty ? n + suffix : font.glyph(n) != nil ? n : nil }
        guard let u = g.unicodes.first ?? unicode(name: base), let s = Unicode.Scalar(u) else {
            let l = base.split(separator: "_").map(String.init)
            guard l.count > 1 else { return nil }
            let r = l.compactMap(pick); return r.count == l.count ? r : nil
        }
        // Spacing accents reuse the combining mark.
        let spacing: [UInt32: UInt32] = [0x60: 0x300, 0xB4: 0x301, 0x2C6: 0x302, 0x2DC: 0x303, 0xAF: 0x304, 0x2D8: 0x306, 0x2D9: 0x307, 0xA8: 0x308, 0x2DA: 0x30A, 0x2DD: 0x30B, 0x2C7: 0x30C, 0xB8: 0x327, 0x2DB: 0x328]
        if let c = spacing[u] { return pick(name(unicode: c)).map { [$0] } }
        let nfd = Array(String(Character(s)).decomposedStringWithCanonicalMapping.unicodeScalars)
        guard nfd.count > 1 else { return nil }
        var out: [String] = []
        for (i, c) in nfd.enumerated() {
            var found = glyphName(c.value, font)
            if i == 0, nfd.dropFirst().contains(where: { (0x300...0x314).contains($0.value) }) { // dotless base under top accents
                if c == "i" { found = pick("dotlessi") ?? pick("idotless") ?? found }
                if c == "j" { found = pick("dotlessj") ?? pick("uni0237") ?? found }
            }
            if i > 0, let f = found, isUpper(g), font.glyph(f + ".case") != nil { found = f + ".case" }
            guard let f = found else { return nil }
            out.append(pick(f) ?? f)
        }
        return out
    }
    static func glyphName(_ u: UInt32, _ font: Font) -> String? { font.glyph(unicode: u)?.name ?? font.glyph(name(unicode: u))?.name }

    public static let basicLatin: [String] = (0x21...0x7E).map { name(unicode: $0) }
    /// Character sets offered by Glyph ▸ Add Glyphs.
    public static let sets: [(name: String, codes: [UInt32])] = [
        ("Basic Latin", Array(0x20...0x7E)),
        ("Western European", Array(0xA1...0xFF).filter { $0 != 0xAD } + [0x131, 0x152, 0x153, 0x160, 0x161, 0x178, 0x17D, 0x17E, 0x192, 0x2C6, 0x2C7, 0x2D8, 0x2D9, 0x2DA, 0x2DB, 0x2DC, 0x2DD, 0x2013, 0x2014, 0x2018, 0x2019, 0x201A, 0x201C, 0x201D, 0x201E, 0x2020, 0x2021, 0x2022, 0x2026, 0x2030, 0x2039, 0x203A, 0x2044, 0x20AC, 0x2122, 0x2212]),
        ("Central European", Array(0x100...0x17F).filter { ![0x132, 0x133, 0x138, 0x13F, 0x140, 0x149, 0x17F].contains($0) } + [0x218, 0x219, 0x21A, 0x21B, 0x1E9E]),
        ("Vietnamese", [0x1A0, 0x1A1, 0x1AF, 0x1B0, 0x20AB] + Array(0x1EA0...0x1EF9)),
        ("Combining Marks", [0x300, 0x301, 0x302, 0x303, 0x304, 0x306, 0x307, 0x308, 0x309, 0x30A, 0x30B, 0x30C, 0x31B, 0x323, 0x326, 0x327, 0x328]),
        ("Greek", Array(0x384...0x3CE).filter { ![0x38B, 0x38D, 0x3A2].contains($0) }),
        ("Cyrillic", Array(0x400...0x45F) + [0x490, 0x491]),
        ("Hebrew", Array(0x5D0...0x5EA)), ("Arabic Letters", Array(0x621...0x63A) + Array(0x641...0x652)),
        ("Currency", [0x24, 0xA2, 0xA3, 0xA4, 0xA5, 0x192, 0x20A6, 0x20A9, 0x20AA, 0x20AB, 0x20AC, 0x20B1, 0x20B4, 0x20B9, 0x20BA, 0x20BD, 0x20BF]),
        ("Fractions & Math", [0xBC, 0xBD, 0xBE, 0x2044, 0x215B, 0x215C, 0x215D, 0x215E, 0x2202, 0x2206, 0x220F, 0x2211, 0x221A, 0x221E, 0x222B, 0x2248, 0x2260, 0x2264, 0x2265, 0x25CA]),
        ("Arrows", Array(0x2190...0x2199)), ("Spaces", [0x20, 0xA0, 0x2002, 0x2003, 0x2009, 0x200A, 0x200B, 0x200C, 0x200D]),
        ("Box Drawing", Array(0x2500...0x259F)),
    ]
}
