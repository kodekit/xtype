import Foundation

/// Reading-comfort audit: measurable properties of text type that affect how smooth a page looks.
/// The targets come from common type-design practice; they are guidance, not medical or vision-science claims.
public struct ComfortReport: Sendable {
    public struct Item: Sendable, Identifiable {
        public var id: String, title: String, value: String, target: String, score: Double   // 0…1
        public var advice: String, glyphs: [String]
    }
    public var items: [Item] = []
    public var score: Double { items.isEmpty ? 0 : items.reduce(0) { $0 + $1.score } / Double(items.count) * 100 }
}

public enum Comfort {
    static let lower = Array("abcdefghijklmnopqrstuvwxyz").map(String.init)
    /// 1 inside [a, b], falling to 0 at a distance of `soft` outside.
    static func band(_ v: Double, _ a: Double, _ b: Double, _ soft: Double) -> Double { v >= a && v <= b ? 1 : max(0, 1 - (v < a ? a - v : v - b) / soft) }
    static func cv(_ v: [Double]) -> Double { guard v.count > 1 else { return 0 }; let m = v.reduce(0, +) / Double(v.count); return m == 0 ? 0 : (v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count)).squareRoot() / abs(m) }

    /// `monospaced` designs skip checks that only make sense for proportional type.
    public static func audit(_ f0: Font, master id: String) -> ComfortReport {
        var f = f0; f.buildIndex(); guard let m = f.master(id) else { return ComfortReport() }; var r = ComfortReport(); let at = f.location(ofMaster: id), xh = m.xHeight
        struct G { var name: String, paths: [Path], width: Double, b: Rect }
        func get(_ u: String) -> G? { guard let g = f.glyph(unicode: u.unicodeScalars.first!.value), let l = g.layer(id) else { return nil }; var p = f.flatten(l, at: at, expand: true); if m.italicAngle != 0 { for i in p.indices { p[i].transform(.skew(xDegrees: m.italicAngle)) } }; guard !p.isEmpty else { return nil }; return G(name: g.name, paths: p, width: l.width, b: p.map(\.bounds).reduce(.null) { $0.union($1) }) }
        let low = lower.compactMap(get), widths = Set(low.map(\.width)); let mono = low.count > 5 && widths.count == 1
        func add(_ id: String, _ t: String, _ v: String, _ tg: String, _ s: Double, _ a: String, _ g: [String] = []) { r.items.append(.init(id: id, title: t, value: v, target: tg, score: max(0, min(1, s)), advice: a, glyphs: g)) }
        guard low.count >= 8 else { add("letters", "Lowercase", "\(low.count) drawn", "at least 8", 0, "Draw the basic lowercase first; the audit compares letters with each other."); return r }
        // 1 Even colour
        if !mono { let d = low.filter { !["m", "w", "i", "l", "j", "f", "r", "t"].contains($0.name) }.map { g in (g.name, Scan(g.paths, from: 0, to: xh, step: xh / 60).ink / max(1, g.width * xh)) }, v = d.map(\.1), c = cv(v), mean = v.reduce(0, +) / Double(max(1, v.count)); let bad = d.filter { abs($0.1 / mean - 1) > 0.16 }.map(\.0)
            add("colour", "Even colour", String(format: "%.1f%% variation", c * 100), "under 11%", band(c, 0, 0.11, 0.14), bad.isEmpty ? "Letters are similarly dark." : "These letters look darker or lighter than the rest. Adjust stroke weight, counter size or spacing.", bad)
            add("density", "Text darkness", String(format: "%.0f%% ink", mean * 100), "24–42%", band(mean, 0.24, 0.42, 0.18), mean < 0.24 ? "Long text will look faint. Use a heavier master for body sizes." : mean > 0.42 ? "Long text will look heavy. Use a lighter master for body sizes." : "Comfortable for continuous text.") }
        // 2 Rhythm: counter of n against the gap between two n
        if let n = get("n"), !mono { let s = Scan(n.paths, from: xh * 0.15, to: xh * 0.55, step: xh / 40).rows.filter { $0.count == 2 }.map { $0[1].0 - $0[0].1 }.sorted(); if let counter = s.isEmpty ? nil : s[s.count / 2], counter > 0 { let gap = n.width - n.b.width + (f.kern("n", "n", master: id) ?? 0), q = gap / counter
            add("rhythm", "Rhythm", String(format: "gap is %.0f%% of the counter", q * 100), "55–95%", band(q, 0.55, 0.95, 0.4), q < 0.55 ? "Letters sit too close, so stems clump. Increase the sidebearings." : q > 0.95 ? "Letters drift apart, so words lose their shape. Reduce the sidebearings." : "Black and white alternate evenly.") } }
        // 3 Stems
        let straight = ["h", "l", "n", "u", "d", "b", "p"].compactMap(get).compactMap { g -> (String, Double)? in let e = StemFinder.stems(StemFinder.edges(g.paths, vertical: true, minLength: xh * 0.35), maxWidth: xh * 0.6).map { $0.hi.pos - $0.lo.pos }; return e.max().map { (g.name, $0) } }
        if straight.count > 2 { let v = straight.map(\.1).sorted(), med = v[v.count / 2], bad = straight.filter { abs($0.1 - med) > max(1.5, med * 0.03) }.map(\.0), c = cv(v); add("stems", "Stem consistency", String(format: "%.1f%% variation", c * 100), "under 2.5%", band(c, 0, 0.025, 0.08), bad.isEmpty ? "Straight stems match." : "These stems differ from the common width of \(fmt(med)).", bad) }
        // 4 Thinnest stroke at text size
        let hair = ["n", "e", "o", "a", "t"].compactMap(get).flatMap { g -> [Double] in var out: [Double] = []; let t = g.paths.map { p -> Path in var q = p; q.transform(Affine(0, 1, 1, 0, 0, 0)); return q }; for row in Scan(t, from: g.b.x0 + g.b.width * 0.3, to: g.b.x0 + g.b.width * 0.7, step: max(1, g.b.width / 30)).rows { out += row.map { $0.1 - $0.0 } }; return out }.filter { $0 > 1 }.sorted()
        if !hair.isEmpty { let h = hair[hair.count / 12], px = h * 16 / f.upm; add("hairline", "Thinnest strokes", String(format: "%.2f px at 16 px", px), "0.8 px or more", band(px, 0.8, 99, 0.5), px < 0.8 ? "Thin strokes will fade on ordinary screens. Thicken them or add an optical-size master." : "Thin strokes survive small sizes.") }
        // 5 x-height
        let ratio = xh / max(1, m.capHeight); add("xheight", "x-height", String(format: "%.0f%% of cap height", ratio * 100), "66–78%", band(ratio, 0.66, 0.78, 0.15), ratio < 0.66 ? "Lowercase will look small for its point size." : ratio > 0.78 ? "Ascenders are short, so h and n become harder to tell apart." : "Lowercase is large, with clear ascenders.")
        // 6 Overshoot
        if let o = get("o"), let x = get("x") ?? get("z") { let v = (o.b.y1 - x.b.y1) / f.upm * 100, w = (x.b.y0 - o.b.y0) / f.upm * 100, k = min(v, w); add("overshoot", "Overshoot", String(format: "%.1f%% of the em", k), "0.6–2.2%", band(k, 0.6, 2.2, 1), k < 0.6 ? "Round letters will look smaller than flat ones. Let them pass the line slightly." : k > 2.2 ? "Round letters stick out of the line." : "Round and flat letters look equally tall.", ["o"]) }
        // 7 Smooth curves
        var jumps = 0, smooth = 0, rough: Set<String> = []; for g in low { for p in g.paths { let ps = p.pieces; for (k, q) in ps.enumerated() where p.nodes[q.to].smooth { let n = ps[(k + 1) % ps.count].seg; if q.seg.isLine || n.isLine { continue }; smooth += 1; if PathOps.curvatureJump(q.seg, n) > 0.45 { jumps += 1; rough.insert(g.name) } } } }
        if smooth > 0 { let q = Double(jumps) / Double(smooth); add("curves", "Curve smoothness", "\(jumps) of \(smooth) nodes jump", "under 10%", band(q, 0, 0.1, 0.5), jumps == 0 ? "Curvature flows through every smooth node." : "Curvature changes abruptly in these letters. Try Harmonize.", rough.sorted()) }
        // 8 Apertures
        let ap = ["c", "e", "s", "a"].compactMap(get).compactMap { g -> (String, Double)? in openness(g.paths, g.b, left: g.name == "a").map { (g.name, $0 / xh) } }
        if !ap.isEmpty { let lowA = ap.filter { $0.1 < 0.16 }.map(\.0), mn = ap.map(\.1).min()!; add("aperture", "Open apertures", String(format: "smallest is %.0f%% of x-height", mn * 100), "16% or more", band(mn, 0.16, 1, 0.14), lowA.isEmpty ? "Openings stay clear at small sizes." : "These openings are tight; the letters may close up into o at small sizes.", lowA) }
        // 9 Confusable shapes
        var conf: [(String, Double)] = []; for (a, b) in [("I", "l"), ("l", "1"), ("I", "1"), ("O", "0"), ("I", "|"), ("5", "S"), ("8", "B"), ("c", "e"), ("a", "o"), ("u", "v")] { if let x = get(a), let y = get(b) { conf.append((a + b, similarity(x.paths, x.b, y.paths, y.b))) } }
        if let rr = get("r"), let n = get("n"), let mm = get("m") { var q = n.paths; for i in q.indices { q[i].transform(.translate(rr.width + (f.kern("r", "n", master: id) ?? 0), 0)) }; let p = rr.paths + q; conf.append(("rn m", similarity(p, p.map(\.bounds).reduce(.null) { $0.union($1) }, mm.paths, mm.b))) }
        if !conf.isEmpty { let bad = conf.filter { $0.1 > 0.86 }, w = conf.map(\.1).max()!; add("confusion", "Distinct letters", bad.isEmpty ? "all pairs differ" : bad.map { $0.0 }.joined(separator: ", "), "under 86% overlap", band(w, 0, 0.86, 0.16), bad.isEmpty ? "I l 1, O 0 and rn m can be told apart." : "These shapes overlap by \(bad.map { String(format: "%.0f%%", $0.1 * 100) }.joined(separator: ", ")). Add a tail, serif or slash, or offer alternates in a stylistic set.") }
        // 10 Collisions in common pairs
        if !mono { let t = "fi fj fl ff f) gj gy jj (j [j Ty Ta To Ve Yo AV LT rf ry tt qj Qu ij ľk ďl", hit = AutoKern.collisions(f, master: id, pairs: AutoKern.pairs(in: t, f).filter { a, b in !f.glyphs.contains { $0.name == a + "_" + b } }); add("collisions", "Clear of collisions", hit.isEmpty ? "none" : "\(hit.count) pairs", "none", 1 - Double(hit.count) / 8, hit.isEmpty ? "Common pairs keep their distance." : "These pairs touch or nearly touch. Kern them or add ligatures.", hit.map { "\($0.0) \($0.1)" }) }
        // 11 Line spacing
        let asc = Double(f.params["hheaAscender"] ?? f.params["typoAscender"] ?? "") ?? m.ascender, dsc = Double(f.params["hheaDescender"] ?? f.params["typoDescender"] ?? "") ?? m.descender, gap = Double(f.params["hheaLineGap"] ?? f.params["typoLineGap"] ?? "") ?? 0, ls = (asc - dsc + gap) / f.upm
        add("line", "Default line spacing", String(format: "%.0f%%", ls * 100), "115–145%", band(ls, 1.15, 1.45, 0.25), ls < 1.15 ? "Lines will feel crowded where apps use the default. Raise the line gap or ascender and descender." : ls > 1.45 ? "Lines will drift apart where apps use the default." : "Comfortable without extra settings."); return r
    }
    /// Height of the opening at the side of c, e, s or the upper left of a.
    static func openness(_ p: [Path], _ b: Rect, left: Bool) -> Double? {
        let rows = Scan(p, from: b.y0, to: b.y1, step: b.height / 120), edge = left ? b.x0 + b.width * 0.22 : b.x1 - b.width * 0.22; var best = 0, run = 0
        for (i, r) in rows.rows.enumerated() { guard let e = left ? r.first?.0 : r.last?.1 else { run = 0; continue }; let open = left ? e > edge : e < edge; if open && i > 6 && i < rows.rows.count - 6 { run += 1; best = max(best, run) } else { run = 0 } }
        return best == 0 ? 0 : Double(best) * b.height / 120 }
    /// Shared ink of two shapes after lining up their centres, 0…1.
    static func similarity(_ a: [Path], _ ab: Rect, _ b: [Path], _ bb: Rect) -> Double {
        let y0 = min(ab.y0, bb.y0), y1 = max(ab.y1, bb.y1), st = (y1 - y0) / 100, d = ab.center.x - bb.center.x, A = Scan(a, from: y0, to: y1, step: st), B = Scan(b, from: y0, to: y1, step: st); var both = 0.0, any = 0.0
        for (p, q) in zip(A.rows, B.rows) { let x = p.reduce(0) { $0 + $1.1 - $1.0 }, y = q.reduce(0) { $0 + $1.1 - $1.0 }; var o = 0.0; for s in p { for t in q { o += max(0, min(s.1, t.1 + d) - max(s.0, t.0 + d)) } }; both += o; any += x + y - o }; return any > 0 ? both / any : 0 }
}

/// A self-contained proof page: the font is embedded, nothing is loaded from the network.
public enum Proof {
    public static let pangrams = ["The quick brown fox jumps over the lazy dog.", "Sphinx of black quartz, judge my vow.", "Quick zephyrs blow, vexing daft Jim.", "Zwölf Boxkämpfer jagen Viktor quer über den großen Sylter Deich.", "Portez ce vieux whisky au juge blond qui fume."]
    public static let text = "A page of text works when nobody notices it. The eye does not read letter by letter; it moves in short jumps and takes in several letters at each stop. Even spacing, steady stems and open shapes let those jumps land where they should. When one letter is darker than its neighbours, or a gap is too wide, the eye stops there for the wrong reason."
    public static let kern = "AVA AWAY AYA Ta Te To Tr Tu Ty Va Ve Vo Wa We Wo Ya Ye Yo LT LV LY PA P. F. T. V. W. Y. r. y. v. w. f) “A” ‘T’ L’ d’ 1971 2014 10:45 (f) [j] {g}"
    public static func html(_ c: CompiledFont, _ f: Font) -> String {
        let b64 = c.data.base64EncodedString(), e = xmlEscape(f.family), variable = !f.axes.isEmpty && c.fileName.contains("["); let chars = f.glyphs.filter(\.export).compactMap { $0.unicodes.first }.filter { $0 > 32 && !(0x7F...0xA0).contains($0) }.prefix(1500); let feats = Array(Set(f.features.filter(\.enabled).map(\.tag))).sorted()
        var s = "<!DOCTYPE html><html lang=\"en\"><meta charset=\"utf-8\"><title>\(e) proof</title><style>@font-face{font-family:P;src:url(data:font/\(c.fileName.hasSuffix(".otf") ? "otf" : "ttf");base64,\(b64))\(variable ? ";font-weight:1 1000;font-stretch:1% 1000%" : "")}:root{color-scheme:light dark}body{margin:2rem auto;max-width:60rem;padding:0 1.5rem;font:14px/1.5 -apple-system,system-ui,sans-serif}.p{font-family:P;overflow-wrap:anywhere}h2{font-size:13px;font-weight:600;margin:2.5rem 0 .75rem}.w{white-space:nowrap;overflow:hidden;line-height:1.25}.g{display:grid;grid-template-columns:repeat(auto-fill,minmax(3.5rem,1fr));font-size:2rem;text-align:center;line-height:1.6}.c{display:flex;flex-wrap:wrap;gap:.5rem 1.5rem;position:sticky;top:0;background:Canvas;padding:.75rem 0;z-index:1}label{display:inline-flex;align-items:center;gap:.4rem}@media print{.c{display:none}}</style><h1 class=\"p\" style=\"font-size:3rem;font-weight:inherit;margin:0\">\(e)</h1><p>Version \(f.versionString), \(f.glyphs.filter(\.export).count) glyphs</p><div class=\"c\">"
        if variable { for a in f.axes { s += "<label>\(xmlEscape(a.name)) <input type=\"range\" data-a=\"\(xmlEscape(a.tag))\" min=\"\(fmt(a.min))\" max=\"\(fmt(a.max))\" value=\"\(fmt(a.def))\" step=\"any\"><output>\(fmt(a.def))</output></label>" } }
        for t in feats { s += "<label><input type=\"checkbox\" data-f=\"\(t)\"\(["liga", "calt", "ccmp", "kern", "locl", "rlig"].contains(t) ? " checked" : "")>\(t)</label>" }
        s += "</div><h2>Sizes</h2><div class=\"p\">" + [96, 72, 48, 36, 24, 18, 16, 14, 12, 11, 10].map { "<div class=\"w\" style=\"font-size:\($0)px\">\(pangrams[0])</div>" }.joined() + "</div><h2>Text</h2><div class=\"p\">" + [20, 16, 13].map { "<p style=\"font-size:\($0)px;max-width:66ch\">\(text)</p>" }.joined() + "</div>"
        s += "<h2>Languages</h2><div class=\"p\" style=\"font-size:22px\">" + pangrams.dropFirst(3).map { "<div>\($0)</div>" }.joined() + "</div><h2>Kerning</h2><div class=\"p\" style=\"font-size:32px\">\(kern)</div><h2>Look-alikes</h2><div class=\"p\" style=\"font-size:32px\">Il1| O0 rn m cl d 5S 8B 2Z ce ao uv</div><h2>Glyphs</h2><div class=\"p g\">" + chars.map { "<span>&#\($0);</span>" }.joined() + "</div>"
        s += "<script>const q=s=>[...document.querySelectorAll(s)];function u(){const v=q('[data-a]').map(i=>{i.nextElementSibling.value=Math.round(i.value*10)/10;return`\"${i.dataset.a}\" ${i.value}`}).join(','),f=q('[data-f]').map(i=>`\"${i.dataset.f}\" ${i.checked?1:0}`).join(',');q('.p').forEach(e=>{if(v)e.style.fontVariationSettings=v;if(f)e.style.fontFeatureSettings=f})}q('input').forEach(i=>i.oninput=u);u()</script></html>"; return s
    }
}
