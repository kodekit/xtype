import AppKit
import Observation
import XTypeCore

enum Workspace: String, CaseIterable, Identifiable { case glyphs = "Glyphs", edit = "Edit", spacing = "Spacing", features = "Features", preview = "Preview", check = "Check", info = "Font Info", scripts = "Scripts"; var id: String { rawValue }
    var symbol: String { ["square.grid.3x3", "pencil.and.outline", "arrow.left.and.right", "curlybraces", "text.magnifyingglass", "checklist", "info.circle", "applescript"][Self.allCases.firstIndex(of: self)!] } }
enum Tool: String, CaseIterable, Identifiable { case select = "Select", pen = "Pen", pencil = "Pencil", brush = "Stroke Pen", rect = "Rectangle", oval = "Oval", polygon = "Polygon", knife = "Knife", corner = "Round Corner", width = "Stroke Width", measure = "Measure", text = "Text", hand = "Hand", zoom = "Zoom"; var id: String { rawValue }
    var key: String { ["v", "p", "b", "s", "r", "o", "g", "e", "c", "w", "m", "t", "h", "z"][Self.allCases.firstIndex(of: self)!] }
    var symbol: String { ["cursorarrow", "pencil.tip", "pencil.and.scribble", "paintbrush.pointed", "rectangle", "oval", "hexagon", "scissors", "app", "line.diagonal", "ruler", "character.cursor.ibeam", "hand.raised", "magnifyingglass"][Self.allCases.firstIndex(of: self)!] } }
enum Paper: String, CaseIterable { case system = "System", warm = "Warm Paper", dim = "Dim" }

struct Ref: Hashable { var path: Int, node: Int }

/// Display switches, shared by all windows and remembered between launches.
@Observable final class ViewOptions {
    static let shared = ViewOptions()
    private static func get(_ k: String, _ d: Bool) -> Bool { UserDefaults.standard.object(forKey: "view." + k) as? Bool ?? d }
    private func put(_ k: String, _ v: Bool) { UserDefaults.standard.set(v, forKey: "view." + k) }
    var fill = get("fill", true) { didSet { put("fill", fill) } }; var nodes = get("nodes", true) { didSet { put("nodes", nodes) } }; var metrics = get("metrics", true) { didSet { put("metrics", metrics) } }
    var comb = get("comb", false) { didSet { put("comb", comb) } }; var tension = get("tension", false) { didSet { put("tension", tension) } }; var lint = get("lint", true) { didSet { put("lint", lint) } }
    var background = get("background", true) { didSet { put("background", background) } }; var masters = get("masters", false) { didSet { put("masters", masters) } }; var coords = get("coords", false) { didSet { put("coords", coords) } }
    var hints = get("hints", false) { didSet { put("hints", hints) } }; var pixels = get("pixels", false) { didSet { put("pixels", pixels) } }; var grid = get("grid", true) { didSet { put("grid", grid) } }; var snap = get("snap", true) { didSet { put("snap", snap) } }
    var order = get("order", false) { didSet { put("order", order) } }
    var paper = Paper(rawValue: UserDefaults.standard.string(forKey: "view.paper") ?? "") ?? .system { didSet { UserDefaults.standard.set(paper.rawValue, forKey: "view.paper") } }
    var ppem = 16
}

@MainActor @Observable final class FontModel {
    private(set) var font: Font
    /// Grows with every change; cheap to observe.
    private(set) var revision = 0
    var workspace = Workspace.glyphs; var tool = Tool.select
    var masterID: String { didSet { thumbs = [:]; layerID = nil; clearSelection() } }
    /// Glyphs selected in the grid.
    var picked: Set<String> = []
    var search = ""; var filter = "All"
    // Text line shown in the editor; "\n" breaks the line.
    var line: [String] = []; var cursor = 0 { didSet { if cursor != oldValue { clearSelection(); layerID = nil } } }
    /// nil = the master layer.
    var layerID: String? { didSet { clearSelection() } }
    var nodes: Set<Ref> = []; var comps: Set<Int> = []; var anchors: Set<Int> = []; var guide: Int?
    /// User-space location for previews.
    var location: [String: Double] = [:]
    var issues: [Issue] = []; var checked = -1; var checking = false
    var status = ""; var statusID = 0
    var scriptText = "// font.glyph(name), font.set(glyph) and paths(operation, …) are ready to use\nprint(font.names.length + ' glyphs');\n"
    var checkTab = 0; var infoTab = "Font"
    var editFilter: FilterKind?; var showExport = false; var showAdd = false; var showDerive = false
    @ObservationIgnored weak var undo: UndoManager?
    @ObservationIgnored private var thumbs: [String: (CGPath, Double)] = [:]
    @ObservationIgnored private var dragStart: Font?
    @ObservationIgnored var clipboard: [Path] = []
    @ObservationIgnored var onFit: (() -> Void)?

    init(_ f: Font) { var f = f; f.buildIndex(); font = f; masterID = f.defaultMaster?.id ?? ""; for a in f.axes { location[a.tag] = a.def } }

    // MARK: Changes
    /// Every document change goes through here: one undo step, one notification.
    func edit(_ name: String, _ body: (inout Font) -> Void) { let old = font; body(&font); commit(old, name) }
    private func commit(_ old: Font, _ name: String) {
        if font.index == nil { font.buildIndex() }; thumbs = [:]; revision += 1; if font.master(masterID) == nil { masterID = font.defaultMaster?.id ?? "" }; for a in font.axes { location[a.tag] = min(a.max, max(a.min, location[a.tag] ?? a.def)) }; trimSelection()
        guard let undo else { return }; undo.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { let now = m.font; m.font = old; m.commit(now, name) } }; if !undo.isUndoing && !undo.isRedoing { undo.setActionName(name) }
    }
    func beginDrag() { dragStart = font }
    func endDrag(_ name: String) { guard let d = dragStart else { return }; dragStart = nil; if d.glyphs != font.glyphs || d.kerning != font.kerning { commit(d, name) } }
    func cancelDrag() { if let d = dragStart { font = d; dragStart = nil; revision += 1 } }
    /// Live change inside a drag; undo is registered when the drag ends.
    func live(_ body: (inout Font) -> Void) { body(&font); if font.index == nil { font.buildIndex() }; revision += 1 }
    func say(_ s: String) { status = s; statusID += 1; let id = statusID; DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in if self?.statusID == id { self?.status = "" } } }

    // MARK: Current glyph
    var master: Master? { font.master(masterID) }
    var at: Location { font.location(ofMaster: masterID) }
    var glyphName: String? { line.indices.contains(cursor) && line[cursor] != "\n" ? line[cursor] : nil }
    var gi: Int? { glyphName.flatMap { font.glyphIndex($0) } }
    var glyph: Glyph? { gi.map { font.glyphs[$0] } }
    var li: Int? { guard let g = glyph else { return nil }; return layerID.flatMap { id in g.layers.firstIndex { $0.id == id } } ?? g.layerIndex(masterID) }
    var layer: Layer? { guard let gi, let li else { return nil }; return font.glyphs[gi].layers[li] }
    func editLayer(_ name: String, _ body: (inout Layer) -> Void) { guard let gi, let li else { return }; var l = font.glyphs[gi].layers[li]; body(&l); guard l != font.glyphs[gi].layers[li] else { return }; edit(name) { $0.setLayer(gi, li, l) } }
    func liveLayer(_ body: (inout Layer) -> Void) { guard let gi, let li else { return }; var l = font.glyphs[gi].layers[li]; body(&l); font.setLayer(gi, li, l); revision += 1 }
    /// Glyphs that commands act on: the grid selection, or the glyph being edited.
    var targets: [String] { workspace == .glyphs ? font.glyphs.map(\.name).filter(picked.contains) : glyphName.map { [$0] } ?? [] }
    /// Runs a layer operation on the current layer, or on all masters of the grid selection.
    func eachLayer(_ name: String, allMasters: Bool = false, _ body: (inout Layer) -> Void) {
        if workspace != .glyphs && !allMasters { editLayer(name, body); return }; let t = targets; guard !t.isEmpty else { return }
        edit(name) { f in for n in t { if let i = f.glyphIndex(n) { for k in f.glyphs[i].layers.indices where f.glyphs[i].layers[k].kind != .backup { var l = f.glyphs[i].layers[k]; body(&l); if l != f.glyphs[i].layers[k] { f.setLayer(i, k, l) } } } } }; say("\(name): \(t.count) glyph\(t.count == 1 ? "" : "s")")
    }
    /// Path operation on the selected contours, or on all of them.
    func eachPaths(_ name: String, _ body: @escaping ([Path]) -> [Path]) { let sel = workspace == .glyphs ? [] : Set(nodes.map(\.path)); eachLayer(name) { l in if sel.isEmpty { l.paths = body(l.paths) } else { let a = l.paths.indices.filter(sel.contains).map { l.paths[$0] }, b = l.paths.indices.filter { !sel.contains($0) }.map { l.paths[$0] }; l.paths = b + body(a) } }; if workspace != .glyphs { nodes = [] } }
    func clearSelection() { nodes = []; comps = []; anchors = []; guide = nil }
    private func trimSelection() { guard let l = layer else { clearSelection(); return }; nodes = nodes.filter { l.paths.indices.contains($0.path) && l.paths[$0.path].nodes.indices.contains($0.node) }; comps = comps.filter { l.components.indices.contains($0) }; anchors = anchors.filter { l.anchors.indices.contains($0) }; if let g = guide, !l.guides.indices.contains(g) { guide = nil }; if cursor >= line.count { cursor = max(0, line.count - 1) } }
    func open(_ names: [String]) { guard !names.isEmpty else { return }; line = names; cursor = 0; layerID = nil; clearSelection(); workspace = .edit; DispatchQueue.main.async { self.onFit?() } }
    func setText(_ s: String) { let n = names(s); guard !n.isEmpty else { return }; line = n; cursor = min(cursor, n.count - 1); layerID = nil }
    /// Turns typed text into glyph names; "/name" picks any glyph.
    func names(_ s: String) -> [String] {
        var out: [String] = [], map: [UInt32: String] = [:]; for g in font.glyphs { for u in g.unicodes { map[u] = g.name } }; var it = s.unicodeScalars.makeIterator(), c = it.next()
        while let u = c { if u == "/" { var n = ""; c = it.next(); while let v = c, v != " ", v != "/", v != "\n" { n.unicodeScalars.append(v); c = it.next() }; if c == " " { c = it.next() }; if font.glyphIndex(n) != nil { out.append(n) } else if n.isEmpty, let s = map[47] { out.append(s) }; continue }; if u == "\n" { out.append("\n") } else if let n = map[u.value] { out.append(n) }; c = it.next() }
        return out }
    var text: String { line.map { n in if n == "\n" { return "\n" }; if let u = font.glyph(n)?.unicodes.first, let s = Unicode.Scalar(u), u != 47 { return String(Character(s)) }; return "/\(n) " }.joined() }

    /// Outline of a glyph at the current master, cached until the next change.
    func thumb(_ name: String) -> (CGPath, Double) {
        if let t = thumbs[name] { return t }; guard let g = font.glyph(name), let l = g.layer(masterID) ?? font.interpolate(g, at: at) else { return (CGMutablePath(), 0) }
        let t = (cgPath(font.flatten(l, at: at, expand: true)), font.aligned(l, at: at).width); thumbs[name] = t; return t }
    /// Glyph outline and width for text lines, including the layer being edited.
    func shape(_ i: Int) -> (CGPath, Double) { if i == cursor, let l = layer, layerID != nil { return (cgPath(font.flatten(l, at: at, expand: true)), l.width) }; if i == cursor, dragStart != nil, let l = layer { return (cgPath(font.flatten(l, at: at, expand: true)), l.width) }; return thumb(line[i]) }
    func invalidate() { thumbs = [:]; revision += 1 }

    // MARK: Filtered glyph list
    static let filters = ["All", "Uppercase", "Lowercase", "Figures", "Punctuation", "Symbols", "Marks", "Composites", "Ligatures", "Empty", "Not Exported", "Incompatible", "Has Kerning Groups"]
    func visible() -> [Glyph] {
        let q = search.lowercased(); let hex = UInt32(q.hasPrefix("u+") ? String(q.dropFirst(2)) : "", radix: 16), one = search.unicodeScalars.count == 1 ? search.unicodeScalars.first!.value : nil
        return font.glyphs.filter { g in (q.isEmpty || g.name.lowercased().contains(q) || hex.map(g.unicodes.contains) ?? false || one.map(g.unicodes.contains) ?? false || g.tags.contains { $0.lowercased().contains(q) }) && matches(g) }
    }
    private func matches(_ g: Glyph) -> Bool {
        switch filter { case "All": return true; case "Uppercase": return GlyphDB.isUpper(g); case "Lowercase": return GlyphDB.isLower(g); case "Figures": return g.cat == .number; case "Punctuation": return g.cat == .punctuation; case "Symbols": return g.cat == .symbol; case "Marks": return g.cat == .mark
        case "Composites": return !(g.layers.first?.components.isEmpty ?? true); case "Ligatures": return g.name.contains("_"); case "Empty": return g.layers.allSatisfy(\.isEmpty); case "Not Exported": return !g.export; case "Incompatible": return font.masters.count > 1 && !font.incompatibilities(g).isEmpty; case "Has Kerning Groups": return g.kernLeft != nil || g.kernRight != nil
        default: return filter.hasPrefix("script:") ? GlyphDB.script(g)?.name == String(filter.dropFirst(7)) : g.tags.contains(filter) } }
    func runChecks() {
        guard !checking else { return }; checking = true; let f = font, r = revision; let box = Box(f)
        Task.detached(priority: .userInitiated) { let i = Lint.run(box.value); await MainActor.run { self.issues = i; self.checked = r; self.checking = false } } }
}
struct Box<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }

func cgPath(_ paths: [Path]) -> CGPath {
    let c = CGMutablePath(); for p in paths { let s = p.segs; guard let f = s.first else { continue }; c.move(to: f.start.cg); for q in s { switch q.n { case 2: c.addLine(to: q.p1.cg); case 3: c.addQuadCurve(to: q.p2.cg, control: q.p1.cg); default: c.addCurve(to: q.p3.cg, control1: q.p1.cg, control2: q.p2.cg) } }; if p.closed { c.closeSubpath() } }; return c }
extension Pt { var cg: CGPoint { CGPoint(x: x, y: y) }; init(_ p: CGPoint) { self.init(Double(p.x), Double(p.y)) } }
extension Rect { var cg: CGRect { isNull ? .null : CGRect(x: x0, y: y0, width: width, height: height) } }
func num(_ v: Double) -> String { let r = (v * 100).rounded() / 100; return r == r.rounded() ? String(Int(r)) : String(r) }
