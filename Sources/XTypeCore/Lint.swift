import Foundation

public struct Issue: Hashable, Sendable, Identifiable {
    public enum Severity: Int, Sendable, Comparable, CaseIterable { case error, warning, info; public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
        public var title: String { ["Error", "Warning", "Note"][rawValue] } }
    public var check: String, severity: Severity, glyph: String?, layer: String?, at: Pt?, message: String, fixable: Bool
    public var id: String { "\(check)|\(glyph ?? "")|\(layer ?? "")|\(at.map { "\($0.x),\($0.y)" } ?? "")|\(message)" }
    public init(check: String, severity: Severity, glyph: String?, layer: String?, at: Pt?, message: String, fixable: Bool) { self.check = check; self.severity = severity; self.glyph = glyph; self.layer = layer; self.at = at; self.message = message; self.fixable = fixable }
}

/// Quality checks for outlines, metrics, interpolation and font data, with safe automatic fixes.
public enum Lint {
    public struct Check: Sendable { public let id: String, title: String, help: String, fix: Bool }
    public static let checks: [Check] = [
        ("extremes", "Missing extremes", "Curves need nodes at their outermost points for hinting and exact bounds.", true),
        ("fractional", "Fractional coordinates", "Coordinates off the grid move on export.", true),
        ("kink", "Nearly smooth connection", "Two segments meet at an angle of less than 8° but not smoothly.", true),
        ("empty-segment", "Zero-length segment", "Two nodes sit on the same spot.", true),
        ("short-segment", "Very short segment", "Segments shorter than 0.4% of the em are usually leftovers.", false),
        ("collinear", "Redundant node", "A node in the middle of a straight line has no effect.", true),
        ("semi-straight", "Almost straight line", "A line misses horizontal or vertical by 1–3 units.", true),
        ("zero-handle", "Retracted handle", "One handle sits on its node; the curve has uneven curvature.", true),
        ("crossed-handles", "Handles cross", "Handles longer than their meeting point make the curve bulge.", true),
        ("inflection", "Inflection in a segment", "An S-curve in one segment is hard to control and hint.", false),
        ("curvature", "Curvature jump", "Curvature changes abruptly at a smooth node. The eye sees this as a bump.", true),
        ("spike", "Spike", "A very sharp point that overshoots when rendered.", false),
        ("open-path", "Open path", "Open paths without a stroke are not exported.", true),
        ("direction", "Path direction", "Outer contours should run counter-clockwise, counters clockwise.", true),
        ("duplicate-path", "Duplicate path", "Two identical contours lie on top of each other.", true),
        ("stray", "Stray node", "A path with fewer than two on-curve nodes.", true),
        ("zone", "Outside the alignment zone", "A horizontal extreme misses a zone by a few units.", false),
        ("stem", "Stem differs from the standard", "A stem is close to, but not at, the master's standard stem.", false),
        ("component", "Broken component", "The component's base glyph is missing or refers back to itself.", true),
        ("anchor", "Missing anchor", "Accented composites need matching anchors.", false),
        ("interpolation", "Incompatible masters", "The layers cannot interpolate.", false),
        ("direction-kink", "Interpolation kink", "A smooth node does not stay smooth between masters.", false),
        ("unicode", "Unicode value", "Missing, duplicate or unexpected code points.", true),
        ("name", "Glyph name", "Names must be valid in OpenType feature code.", false),
        ("space", "Space glyphs", "Space and no-break space should exist and match.", true),
        ("notdef", ".notdef", "A visible .notdef shows readers that a character is missing.", false),
        ("mark-width", "Mark with width", "Non-spacing marks should have zero advance after positioning.", false),
        ("figure-width", "Figure widths", "Default figures have different advance widths.", false),
        ("paired-width", "Paired punctuation", "Opening and closing forms differ in width.", false),
        ("negative-width", "Negative width", "Advance widths cannot be negative.", true),
        ("metrics-keys", "Metrics out of date", "Sidebearings no longer match their metrics keys.", true),
        ("vertical-metrics", "Vertical metrics", "Glyphs are taller than the clipping height.", false),
        ("kern-orphan", "Orphaned kerning", "Kerning refers to glyphs or groups that do not exist.", true),
        ("kern-size", "Extreme kerning", "The value is larger than a third of the em.", false),
        ("axis", "Axes and masters", "Axis ranges, defaults and masters must agree.", false),
        ("instance", "Instances", "Names and locations of instances.", false),
        ("feature", "Feature code", "The code does not compile.", false),
        ("info", "Font information", "Names and legal data shown to users.", false),
    ].map { Check(id: $0.0, title: $0.1, help: $0.2, fix: $0.3) }
    static let fixables = Set(checks.filter(\.fix).map(\.id))
    public static func title(_ id: String) -> String { checks.first { $0.id == id }?.title ?? id }

    public static func run(_ f0: Font, glyphs only: Set<String>? = nil, disabled: Set<String> = []) -> [Issue] {
        var f = f0; f.buildIndex(); let glyphs = f.glyphs.filter { only?.contains($0.name) ?? true }; var per = [[Issue]](repeating: [], count: glyphs.count); let ff = f
        per.withUnsafeMutableBufferPointer { b in let p = UncheckedBox(b); DispatchQueue.concurrentPerform(iterations: glyphs.count) { i in p.value[i] = glyph(ff, glyphs[i]) } }
        var out = per.flatMap { $0 }; if only == nil { out += font(f) }; return out.filter { !disabled.contains($0.check) }.sorted { ($0.severity, $0.check, $0.glyph ?? "") < ($1.severity, $1.check, $1.glyph ?? "") }
    }

    /// Checks one layer's outlines; used live in the editor.
    public static func outline(_ paths: [Path], master m: Master?, upm: Double, grid: Double, glyph: String? = nil, layer: String? = nil) -> [Issue] {
        var out: [Issue] = []; func add(_ c: String, _ s: Issue.Severity, _ p: Pt?, _ t: String) { out.append(Issue(check: c, severity: s, glyph: glyph, layer: layer, at: p, message: t, fixable: fixables.contains(c))) }
        var seen = Set<Path>()
        for p in paths {
            let on = p.nodes.filter { !$0.isOff }; if on.count < 2 { add("stray", .warning, on.first?.pt ?? p.nodes.first?.pt, "Path with \(on.count) on-curve node"); continue }
            if !p.closed && p.stroke == nil { add("open-path", .error, on[0].pt, "Open path without a stroke") }; if !seen.insert(p).inserted { add("duplicate-path", .error, on[0].pt, "Path drawn twice") }
            if grid > 0 { for n in p.nodes where abs(n.x / grid - (n.x / grid).rounded()) > 1e-4 || abs(n.y / grid - (n.y / grid).rounded()) > 1e-4 { add("fractional", .info, n.pt, "\(fmt(n.x)), \(fmt(n.y)) is off the grid") } }
            let ps = p.pieces
            for (k, q) in ps.enumerated() {
                let s = q.seg, len = s.start.dist(s.end)
                if len < 1e-6 && s.controlBounds.width < 1 && s.controlBounds.height < 1 { add("empty-segment", .warning, s.end, "Zero-length segment"); continue }; if len < upm * 0.004 && s.length < upm * 0.006 { add("short-segment", .warning, s.at(0.5), String(format: "Segment is only %.1f units long", s.length)) }
                if s.isLine { let d = s.end - s.start; if p.stroke == nil, abs(d.y) >= 1, abs(d.y) <= 3, abs(d.x) > 40 { add("semi-straight", .warning, s.at(0.5), "Line misses horizontal by \(fmt(abs(d.y)))") }; if p.stroke == nil, abs(d.x) >= 1, abs(d.x) <= 3, abs(d.y) > 40, (m?.italicAngle ?? 0) == 0 { add("semi-straight", .warning, s.at(0.5), "Line misses vertical by \(fmt(abs(d.x)))") } }
                else {
                    for t in s.extrema(x: true) + s.extrema(x: false) where t > 0.02 && t < 0.98 { let e = s.at(t); let over = max(min(s.start.x, s.end.x) - e.x, e.x - max(s.start.x, s.end.x), min(s.start.y, s.end.y) - e.y, e.y - max(s.start.y, s.end.y)); if over > 1 { add("extremes", .warning, e, "Curve needs a node at this extreme") } }
                    if s.n == 4 { let a = s.p0.dist(s.p1) < 0.5, b = s.p2.dist(s.p3) < 0.5; if a != b { add("zero-handle", .warning, a ? s.p0 : s.p3, "Handle sits on its node") }
                        for t in s.inflections() where t > 0.05 && t < 0.95 { add("inflection", .info, s.at(t), "Inflection inside the segment") }
                        if let (x, y) = PathOps.tension(s), x > 1.02 || y > 1.02, s.inflections().isEmpty { add("crossed-handles", .warning, x > y ? s.p1 : s.p2, "Handles run past each other") } }
                }
                guard k + 1 < ps.count || p.closed else { continue }; let r = ps[(k + 1) % ps.count].seg, node = p.nodes[q.to]; if r.start.dist(r.end) < 1e-6 { continue }; let a = s.tangent(1), b = r.tangent(0), c = a.cross(b), d = a.dot(b), ang = abs(atan2(c, d)) * 180 / .pi
                if s.isLine && r.isLine { if ang < 0.3, p.stroke == nil || node.width == nil { add("collinear", .info, node.pt, "Node on a straight line") } }
                else if ang > 1.2 && ang < 8 { add("kink", .warning, node.pt, String(format: "Direction changes by %.1f°", ang)) }
                else if node.smooth, ang <= 1.2, !s.isLine, !r.isLine { let j = PathOps.curvatureJump(s, r); if j > 0.45 { add("curvature", .info, node.pt, String(format: "Curvature jumps by %.0f%%", min(j, 9.99) * 100)) } }
                if ang > 168, p.stroke == nil { add("spike", .warning, node.pt, String(format: "Point of %.0f°", 180 - ang)) }
            }
        }
        if let m, m.zones.isEmpty == false { var flagged = Set<Int>(); for p in paths where p.stroke == nil { let b = p.bounds; for (v, top) in [(b.y1, true), (b.y0, false)] { for z in m.zones where (z.size > 0) == top { let lo = min(z.pos, z.pos + z.size), hi = max(z.pos, z.pos + z.size), d = max(lo - v, v - hi); if d > 0.5, d <= 6, flagged.insert(Int(v)).inserted { let inOther = m.zones.contains { min($0.pos, $0.pos + $0.size) - 0.5 <= v && v <= max($0.pos, $0.pos + $0.size) + 0.5 }; if !inOther { add("zone", .info, Pt(b.center.x, v), "\(fmt(v)) misses the zone at \(fmt(z.pos)) by \(fmt(d))") } } } } } }
        return out
    }
    static func glyph(_ f: Font, _ g: Glyph) -> [Issue] {
        var out: [Issue] = []
        for l in g.layers where l.kind != .backup {
            guard let m = f.master(l.master) else { continue }; func add(_ c: String, _ s: Issue.Severity, _ p: Pt?, _ t: String) { out.append(Issue(check: c, severity: s, glyph: g.name, layer: l.id, at: p, message: t, fixable: fixables.contains(c))) }
            out += outline(l.paths, master: m, upm: f.upm, grid: f.grid, glyph: g.name, layer: l.id)
            if l.width < 0 { add("negative-width", .error, nil, "Width is \(fmt(l.width))") }
            let closed = l.paths.filter { $0.closed && $0.stroke == nil }; if !closed.isEmpty, PathOps.correctDirection(closed, reorder: false) != closed { add("direction", .warning, closed[0].nodes.first?.pt, "Path direction is inconsistent") }
            for c in l.components { if f.glyphIndex(c.base) == nil { add("component", .error, Pt(c.m.e, c.m.f), "“\(c.base)” does not exist") } else if cyclic(f, c.base, g.name, 0) { add("component", .error, Pt(c.m.e, c.m.f), "“\(c.base)” refers back to this glyph") } }
            if l.kind == .master, !l.paths.isEmpty, l.components.isEmpty, [.letter].contains(g.cat), let std = m.vStems.first { for s in StemFinder.stems(StemFinder.edges(l.paths, vertical: true, minLength: m.xHeight * 0.4), maxWidth: std * 1.5) { let w = s.hi.pos - s.lo.pos, d = abs(w - std); if d >= 1, d <= max(3, std * 0.06), !m.vStems.contains(where: { abs($0 - w) < 1 }) { add("stem", .info, Pt((s.lo.pos + s.hi.pos) / 2, m.xHeight / 2), "Stem is \(fmt(w)), standard is \(fmt(std))") } } }
            if g.cat == .mark, l.kind == .master, !l.isEmpty, !l.anchors.contains(where: { $0.name.hasPrefix("_") }) { add("anchor", .warning, nil, "Mark has no attaching anchor such as “_top”") }
            if l.kind == .master, l.components.count > 1, let b = l.components.first.flatMap({ f.glyph($0.base) }), b.cat == .letter { for c in l.components.dropFirst() where c.autoAlign { if let q = f.glyph(c.base), q.cat == .mark, let ml = q.layer(l.master), let bl = b.layer(l.master) { let need = ml.anchors.filter { $0.name.hasPrefix("_") }.map { String($0.name.dropFirst()) }; if !need.isEmpty, !need.contains(where: { n in f.anchors(bl, at: f.location(ofMaster: m.id)).contains { $0.name == n } }) { add("anchor", .warning, nil, "“\(b.name)” has no anchor for “\(c.base)”") } } } }
        }
        func add(_ c: String, _ s: Issue.Severity, _ t: String) { out.append(Issue(check: c, severity: s, glyph: g.name, layer: nil, at: nil, message: t, fixable: fixables.contains(c))) }
        if f.masters.count > 1 { let inc = f.incompatibilities(g); for t in inc.prefix(3) { add("interpolation", .error, t) }; if inc.isEmpty { out += kinks(f, g) } }
        if g.name.range(of: #"^(\.notdef|\.null|[A-Za-z_][A-Za-z0-9_.\-]*)$"#, options: .regularExpression) == nil || g.name.count > 63 { add("name", .error, "“\(g.name)” is not a valid glyph name") }
        if g.unicodes.isEmpty, let u = GlyphDB.unicode(name: g.name) { add("unicode", .warning, String(format: "Name suggests U+%04X", u)) }
        return out
    }
    static func cyclic(_ f: Font, _ n: String, _ target: String, _ d: Int) -> Bool { if n == target { return true }; guard d < 16, let g = f.glyph(n) else { return d >= 16 }; return g.layers.flatMap(\.components).contains { cyclic(f, $0.base, target, d + 1) } }
    /// Smooth nodes whose handles turn at different ratios between two masters form a corner in between.
    static func kinks(_ f: Font, _ g: Glyph) -> [Issue] {
        let ls = f.sources(g).map(\.layer); guard ls.count > 1, let a = ls.first else { return [] }; var out: [Issue] = []
        for b in ls.dropFirst() { for (p, q) in zip(a.paths, b.paths) where p.nodes.count == q.nodes.count { let n = p.nodes.count; for i in 0..<n where p.nodes[i].smooth && q.nodes[i].smooth && !p.nodes[i].isOff { guard p.closed || (i > 0 && i < n - 1) else { continue }; let j = (i + n - 1) % n, k = (i + 1) % n; func mid(_ x: Int) -> Pt { p.nodes[x].pt.lerp(q.nodes[x].pt, 0.5) }
            let u = mid(i) - mid(j), v = mid(k) - mid(i), w = abs(atan2(u.cross(v), u.dot(v))) * 180 / .pi, w0 = { (r: Path) -> Double in let u = r.nodes[i].pt - r.nodes[j].pt, v = r.nodes[k].pt - r.nodes[i].pt; return abs(atan2(u.cross(v), u.dot(v))) * 180 / .pi }; if min(u.length, v.length) > 4, w > 1.5, w0(p) < 1, w0(q) < 1 { out.append(Issue(check: "direction-kink", severity: .warning, glyph: g.name, layer: a.id, at: p.nodes[i].pt, message: String(format: "Turns into a %.1f° corner halfway to “%@”", w, f.master(b.master)?.name ?? ""), fixable: false)) } } } }
        return out
    }
    static func font(_ f: Font) -> [Issue] {
        var out: [Issue] = []; func add(_ c: String, _ s: Issue.Severity, _ t: String, _ g: String? = nil) { out.append(Issue(check: c, severity: s, glyph: g, layer: nil, at: nil, message: t, fixable: fixables.contains(c))) }
        var owner: [UInt32: String] = [:], names = Set<String>(); for g in f.glyphs { if !names.insert(g.name).inserted { add("name", .error, "Two glyphs are called “\(g.name)”", g.name) }; for u in g.unicodes { if let o = owner[u] { add("unicode", .error, String(format: "U+%04X is also used by “%@”", u, o), g.name) } else { owner[u] = g.name } } }
        if let n = f.glyph(".notdef") { if n.layers.first?.isEmpty ?? true { add("notdef", .warning, ".notdef is empty", ".notdef") } } else { add("notdef", .info, ".notdef is missing; XType adds a box on export") }
        if owner[32] == nil { add("space", .error, "The font has no space") } else if let nb = owner[0xA0], let sp = owner[32] { for m in f.masters where f.glyph(nb)?.layer(m.id)?.width != f.glyph(sp)?.layer(m.id)?.width && f.glyph(nb)?.layer(m.id)?.components.isEmpty == true { add("space", .warning, "No-break space and space differ in “\(m.name)”", nb) } }
        for m in f.masters {
            let fig = (0x30...0x39).compactMap { owner[UInt32($0)] }.compactMap { f.glyph($0)?.layer(m.id)?.width }; if fig.count == 10, Set(fig).count > 1, Set(fig).count <= 4 { add("figure-width", .info, "Figures use \(Set(fig).count) different widths in “\(m.name)”") }
            for (a, b) in [("(", ")"), ("[", "]"), ("{", "}"), ("‹", "›"), ("«", "»"), ("<", ">")] { if let x = owner[a.unicodeScalars.first!.value], let y = owner[b.unicodeScalars.first!.value], let p = f.glyph(x)?.layer(m.id), let q = f.glyph(y)?.layer(m.id), !p.isEmpty, !q.isEmpty, abs(p.width - q.width) > 0.5 { add("paired-width", .warning, "“\(a)” and “\(b)” differ by \(fmt(abs(p.width - q.width))) in “\(m.name)”", x) } }
            let kern = f.kerning[m.id] ?? [:], g1 = Set(f.glyphs.compactMap(\.kernRight)), g2 = Set(f.glyphs.compactMap(\.kernLeft)); var orphan = 0
            for (a, r) in kern { let ok = a.hasPrefix("@") ? g1.contains(String(a.dropFirst())) : names.contains(a); for (b, v) in r { if !ok || !(b.hasPrefix("@") ? g2.contains(String(b.dropFirst())) : names.contains(b)) { orphan += 1 }; if abs(v) > f.upm / 3 { add("kern-size", .warning, "\(a) \(b) is kerned by \(fmt(v)) in “\(m.name)”") } } }; if orphan > 0 { add("kern-orphan", .warning, "\(orphan) pair\(orphan == 1 ? "" : "s") in “\(m.name)” refer to missing glyphs or groups") }
        }
        var q = f; q.updateMetrics(); let ch = q.glyphs == f.glyphs ? [] : zip(f.glyphs, q.glyphs).filter { $0 != $1 }.map(\.0.name); if !ch.isEmpty { add("metrics-keys", .warning, "Out of date: " + ch.prefix(12).joined(separator: ", ") + (ch.count > 12 ? " and \(ch.count - 12) more" : "")) }
        if let w = f.params["winAscent"].flatMap(Double.init) { let top = f.glyphs.filter(\.export).compactMap { g in g.layers.first.map { (g.name, $0.paths.map(\.bounds.y1).max() ?? -.infinity) } }.max { $0.1 < $1.1 }; if let t = top, t.1 > w { add("vertical-metrics", .warning, "“\(t.0)” reaches \(fmt(t.1)), above winAscent \(fmt(w))", t.0) } }
        for a in f.axes { if a.tag.count != 4 { add("axis", .error, "Axis tag “\(a.tag)” must have four characters") }; if !(a.min <= a.def && a.def <= a.max) || a.min == a.max { add("axis", .error, "“\(a.name)” needs minimum ≤ default ≤ maximum and a range") }; let d = f.masters.map { f.designLocation($0)[a.tag] ?? 0 }; for e in [a.min, a.max] where !d.contains(where: { abs(a.toUser($0) - e) < 0.01 }) { add("axis", .warning, "No master sits at \(a.name) \(fmt(e))") } }
        if !f.axes.isEmpty, !f.masters.contains(where: { m in f.axes.allSatisfy { a in abs((f.designLocation(m)[a.tag] ?? 0) - a.toDesign(a.def)) < 0.01 } }) { add("axis", .error, "No master sits at the default of all axes") }
        if f.axes.isEmpty && f.masters.count > 1 { add("axis", .error, "The font has several masters but no axis") }
        if f.instances.isEmpty { add("instance", .warning, "There is no instance to export") }; var inst = Set<String>(); for i in f.instances { if !inst.insert(i.name).inserted { add("instance", .error, "Two instances are called “\(i.name)”") }; for a in f.axes { if let v = i.location[a.tag], v < a.min || v > a.max { add("instance", .warning, "“\(i.name)” lies outside \(a.name)") } } }
        do { _ = try FeatureCheck.compile(f) } catch { add("feature", .error, error.localizedDescription) }
        for (k, t) in [("designer", "designer"), ("copyright", "copyright notice"), ("license", "licence text"), ("vendorID", "vendor ID")] where (f.info[k] ?? "").isEmpty { add("info", .info, "No \(t)") }
        if f.family.trimmingCharacters(in: .whitespaces).isEmpty || f.family == "New Font" { add("info", .warning, "The family still needs a name") }; if f.family.count > 27 { add("info", .info, "Family names over 27 characters can fail in older apps") }
        return out
    }
    /// Applies the fix for one issue. Returns false when the issue needs a human decision.
    @discardableResult public static func fix(_ i: Issue, in f: inout Font) -> Bool {
        if let n = i.glyph, let gi = f.glyphIndex(n), let li = f.glyphs[gi].layers.firstIndex(where: { $0.id == i.layer }) {
            var l = f.glyphs[gi].layers[li]; let old = l; defer { if l != old { f.glyphs[gi].layers[li] = l } }
            func near(_ t: (inout Path, Int) -> Void) { guard let p = i.at else { return }; for k in l.paths.indices { if let j = l.paths[k].nodes.firstIndex(where: { !$0.isOff && $0.pt.dist(p) < 0.01 }) { t(&l.paths[k], j); return } } }
            func seg(_ t: (inout Path, Path.Piece) -> Void) { guard let p = i.at else { return }; var best: (Int, Path.Piece)?, d = 0.6; for k in l.paths.indices { for q in l.paths[k].pieces { let e = q.seg.nearest(p).dist; if e < d { d = e; best = (k, q) } } }; if let (k, q) = best { t(&l.paths[k], q) } }
            switch i.check {
            case "extremes": for k in l.paths.indices { PathOps.addExtremes(&l.paths[k]) }
            case "fractional": l.paths = PathOps.round(l.paths, grid: f.grid)
            case "empty-segment", "collinear": near { p, j in let n = p.nodes[j]; if n.radius == 0 { if i.check == "collinear" { p.removeNode(j) } else { p = PathOps.tidy(p) } } }
            case "semi-straight": seg { p, q in let a = p.nodes[q.from].pt, b = p.nodes[q.to].pt; let h = abs(a.y - b.y) < abs(a.x - b.x); func mv(_ j: Int, _ d: Pt) { p.nodes[j].pt = p.nodes[j].pt + d; let n = p.nodes.count; for o in [(j + 1) % n, (j + n - 1) % n] where p.nodes[o].isOff { p.nodes[o].pt = p.nodes[o].pt + d } }; mv(q.to, h ? Pt(0, a.y - b.y) : Pt(a.x - b.x, 0)) }
            case "zero-handle", "crossed-handles": if let at = i.at { for k in l.paths.indices { for q in l.paths[k].pieces where q.offs.count == 2 && q.seg.points.contains(where: { $0.dist(at) < 0.6 }) { var s = q.seg; if i.check == "zero-handle" { if s.p0.dist(s.p1) < 0.5 { s.p1 = s.p0.lerp(s.p2, 0.35) } else if s.p2.dist(s.p3) < 0.5 { s.p2 = s.p3.lerp(s.p1, 0.35) } else { continue } } else { guard let (a, b) = PathOps.tension(s), a > 1 || b > 1 else { continue }; s = PathOps.withTension(s, min(a, 0.95), min(b, 0.95)) }; l.paths[k].nodes[q.offs[0]].pt = s.p1; l.paths[k].nodes[q.offs[1]].pt = s.p2 } } }
            case "kink": near { p, j in let n = p.nodes.count, a = (j + n - 1) % n, b = (j + 1) % n; let o = p.nodes[j].pt, u = o - p.nodes[a].pt, v = p.nodes[b].pt - o; let d: Pt = !p.nodes[a].isOff ? u.unit : !p.nodes[b].isOff ? v.unit : (u.unit + v.unit).unit
                let axis: Pt? = abs(d.x) > 0.99 ? Pt(d.x > 0 ? 1 : -1, 0) : abs(d.y) > 0.99 ? Pt(0, d.y > 0 ? 1 : -1) : nil, e = p.nodes[a].isOff && p.nodes[b].isOff ? axis ?? d : d; if p.nodes[a].isOff { p.nodes[a].pt = o - e * u.length }; if p.nodes[b].isOff { p.nodes[b].pt = o + e * v.length }; p.nodes[j].smooth = true }
            case "curvature": near { p, j in PathOps.harmonize(&p, only: [j]) }
            case "open-path": near { p, _ in if p.nodes.first!.pt.dist(p.nodes.last!.pt) < 1, p.nodes.count > 2 { let t = p.nodes.removeLast().type; p.nodes[0].type = t }; p.closed = true }
            case "direction": l.paths = PathOps.correctDirection(l.paths, reorder: false)
            case "duplicate-path": var s = Set<Path>(); l.paths = l.paths.filter { s.insert($0).inserted }
            case "stray": l.paths.removeAll { $0.nodes.filter { !$0.isOff }.count < 2 }
            case "component": l.components.removeAll { c in f.glyphIndex(c.base) == nil || cyclic(f, c.base, n, 0) }
            case "negative-width": l.width = 0
            default: return false
            }
            return l != old
        }
        switch i.check {
        case "unicode": guard let n = i.glyph, let gi = f.glyphIndex(n) else { return false }; if f.glyphs[gi].unicodes.isEmpty, let u = GlyphDB.unicode(name: n), f.glyph(unicode: u) == nil { f.glyphs[gi].unicodes = [u]; return true }; let dup = f.glyphs[gi].unicodes.filter { u in f.glyphs.contains { $0.name != n && $0.unicodes.contains(u) } }.filter { GlyphDB.unicode(name: n) != $0 }; f.glyphs[gi].unicodes.removeAll(where: dup.contains); return !dup.isEmpty
        case "space": if f.glyph(unicode: 32) == nil { guard f.glyphIndex("space") == nil else { return false }; var g = Glyph("space", unicodes: [32]); g.layers = f.masters.map { Layer(id: $0.id, master: $0.id, width: (f.upm / 4).rounded()) }; f.glyphs.append(g); return true }; guard let s = f.glyph(unicode: 32), let nb = f.glyph(unicode: 0xA0), let k = f.glyphIndex(nb.name) else { return false }; for j in f.glyphs[k].layers.indices { if let w = s.layer(f.glyphs[k].layers[j].master)?.width { f.glyphs[k].layers[j].width = w } }; return true
        case "metrics-keys": let b = f.glyphs; f.updateMetrics(); return b != f.glyphs
        case "kern-orphan": let n = Set(f.glyphs.map(\.name)), a = Set(f.glyphs.compactMap(\.kernRight)), b = Set(f.glyphs.compactMap(\.kernLeft)); for (m, k) in f.kerning { var o: Kerning = [:]; for (x, r) in k where x.hasPrefix("@") ? a.contains(String(x.dropFirst())) : n.contains(x) { let v = r.filter { $0.key.hasPrefix("@") ? b.contains(String($0.key.dropFirst())) : n.contains($0.key) }; if !v.isEmpty { o[x] = v } }; f.kerning[m] = o }; return true
        default: return false
        }
    }
    /// Fixes everything fixable, repeating while new fixes appear. Returns the number of applied fixes.
    public static func fixAll(_ f: inout Font, checks only: Set<String>? = nil, glyphs: Set<String>? = nil) -> Int {
        var n = 0; for _ in 0..<4 { var k = 0; for i in run(f, glyphs: glyphs) where i.fixable && (only?.contains(i.check) ?? true) { if fix(i, in: &f) { k += 1 } }; n += k; if k == 0 { break } }; return n }
}
struct UncheckedBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }

public enum FeatureCheck {
    /// Compiles the font's feature code without exporting; throws the first error.
    public static func compile(_ f: Font) throws -> [String] { var g = f; g.buildIndex(); return try Compiler.checkFeatures(g) }
}
