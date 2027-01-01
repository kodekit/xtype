import SwiftUI
import XTypeCore

struct MainView: View {
    @Bindable var model: FontModel; @State private var inspector = true; @State private var cell = 92.0
    var body: some View {
        NavigationSplitView { Sidebar(model: model).navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 260) } detail: {
            VStack(spacing: 0) { content.frame(maxWidth: .infinity, maxHeight: .infinity); StatusBar(model: model, cell: $cell) }
                .inspector(isPresented: Binding(get: { inspector && hasInspector }, set: { _ in })) { InspectorPane(model: model).inspectorColumnWidth(min: 240, ideal: 270, max: 360) }
        }
        .toolbar { ToolbarItemGroup(placement: .primaryAction) {
            if model.font.masters.count > 1 { Picker("Master", selection: $model.masterID) { ForEach(model.font.masters) { Text($0.name).tag($0.id) } }.pickerStyle(.menu).help("Master shown in the editor") }
            if model.workspace == .glyphs { Button("Add Glyphs", systemImage: "plus") { model.showAdd = true }.help("Add glyphs") }
            Button("Export", systemImage: "square.and.arrow.up") { model.showExport = true }.help("Export fonts")
            Button("Inspector", systemImage: "sidebar.trailing") { inspector.toggle() }.help("Show or hide the inspector").disabled(!hasInspector) } }
        .sheet(isPresented: $model.showExport) { ExportSheet(model: model) }.sheet(isPresented: $model.showAdd) { AddGlyphsSheet(model: model) }.sheet(isPresented: $model.showDerive) { DeriveSheet(model: model) }
        .sheet(item: $model.editFilter) { FilterSheet(model: model, kind: $0) }
    }
    private var hasInspector: Bool { [.glyphs, .edit, .spacing, .preview].contains(model.workspace) }
    @ViewBuilder private var content: some View {
        switch model.workspace {
        case .glyphs: GlyphGrid(model: model, glyphs: model.visible(), cell: cell, picked: model.picked, revision: model.revision).searchable(text: $model.search, prompt: "Name, character or U+ code")
        case .edit: EditView(model: model)
        case .spacing: SpacingView(model: model)
        case .features: FeaturesView(model: model)
        case .preview: PreviewView(model: model)
        case .check: CheckView(model: model)
        case .info: InfoView(model: model)
        case .scripts: ScriptsView(model: model) }
    }
}

struct Sidebar: View {
    @Bindable var model: FontModel
    private var scripts: [String] { var n: [String: Int] = [:]; for g in model.font.glyphs { if let s = GlyphDB.script(g)?.name { n[s, default: 0] += 1 } }; return n.keys.sorted() }
    private var tags: [String] { Array(Set(model.font.glyphs.flatMap(\.tags))).sorted() }
    var body: some View {
        List {
            Section("Workspace") { ForEach(Workspace.allCases) { w in Button { go(w) } label: { Label(w.rawValue, systemImage: w.symbol).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain).listRowBackground(row(model.workspace == w)) } }
            if model.workspace == .glyphs {
                Section("Show") { ForEach(FontModel.filters, id: \.self) { f in filter(f, f) } }
                if scripts.count > 1 { Section("Scripts") { ForEach(scripts, id: \.self) { filter("script:" + $0, $0) } } }
                if !tags.isEmpty { Section("Tags") { ForEach(tags, id: \.self) { filter($0, $0) } } }
            }
        }.listStyle(.sidebar) }
    private func filter(_ id: String, _ t: String) -> some View { Button { model.filter = id } label: { Text(t).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain).listRowBackground(row(model.filter == id)) }
    private func row(_ on: Bool) -> some View { RoundedRectangle(cornerRadius: 7).fill(on ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear)).padding(.horizontal, 8) }
    private func go(_ w: Workspace) { if w == .edit || w == .spacing, model.line.isEmpty { let p = model.font.glyphs.map(\.name).filter(model.picked.contains); model.line = p.isEmpty ? model.names("n").isEmpty ? model.font.glyphs.prefix(1).map(\.name) : model.names("n") : p; model.cursor = 0 }; model.workspace = w }
}

struct StatusBar: View {
    let model: FontModel; @Binding var cell: Double
    var body: some View { HStack(spacing: 12) {
        Text(model.status.isEmpty ? summary : model.status).lineLimit(1).truncationMode(.tail).foregroundStyle(model.status.isEmpty ? .secondary : .primary); Spacer()
        if model.workspace == .glyphs { Slider(value: $cell, in: 48...200).frame(width: 120).controlSize(.small).accessibilityLabel("Glyph size") }
    }.font(.callout).padding(.horizontal, 14).frame(height: 28).background(.bar) }
    private var summary: String { let n = model.font.glyphs.count; if model.workspace == .glyphs { return "\(n) glyphs" + (model.picked.isEmpty ? "" : ", \(model.picked.count) selected") }; if let g = model.glyph { return g.name + (g.unicodes.first.map { String(format: "  U+%04X  ", $0) + GlyphDB.unicodeName($0).capitalized } ?? "") }; return "\(n) glyphs" }
}

// MARK: - Fields

/// Number field that commits on Return or when focus leaves.
struct Num: View { let title: String, value: Double?; var width: CGFloat = 64; let set: (Double) -> Void; @State private var text = ""; @FocusState private var on: Bool
    var body: some View { TextField(title, text: $text, prompt: Text(value == nil ? "–" : "")).labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit().multilineTextAlignment(.trailing).frame(width: width).focused($on).onAppear { text = value.map(num) ?? "" }.onChange(of: value) { text = value.map(num) ?? "" }.onSubmit(commit).onChange(of: on) { if !on { commit() } }.accessibilityLabel(title) }
    /// Accepts simple sums such as "120+15".
    private func commit() { let t = text.replacingOccurrences(of: ",", with: "."); let ok = !t.isEmpty && t.allSatisfy { "0123456789.+-*/() ".contains($0) }; guard let v = Double(t) ?? (ok ? Self.eval(t) : nil), v.isFinite else { text = value.map(num) ?? ""; return }; if v != value { set(v) }; text = num(v) }
    static func eval(_ s: String) -> Double? { var c = Array(s.filter { $0 != " " }), i = 0; c.append("\n"); func atom() -> Double? { if c[i] == "-" { i += 1; return atom().map { -$0 } }; if c[i] == "(" { i += 1; let v = sum(); guard c[i] == ")" else { return nil }; i += 1; return v }; var t = ""; while c[i].isNumber || c[i] == "." { t.append(c[i]); i += 1 }; return Double(t) }; func prod() -> Double? { guard var v = atom() else { return nil }; while c[i] == "*" || c[i] == "/" { let o = c[i]; i += 1; guard let w = atom() else { return nil }; v = o == "*" ? v * w : v / w }; return v }; func sum() -> Double? { guard var v = prod() else { return nil }; while c[i] == "+" || c[i] == "-" { let o = c[i]; i += 1; guard let w = prod() else { return nil }; v = o == "+" ? v + w : v - w }; return v }; let v = sum(); return c[i] == "\n" ? v : nil }
}
struct Str: View { let title: String, value: String; var prompt = ""; let set: (String) -> Void; @State private var text = ""; @FocusState private var on: Bool
    var body: some View { TextField(title, text: $text, prompt: Text(prompt)).labelsHidden().textFieldStyle(.roundedBorder).focused($on).onAppear { text = value }.onChange(of: value) { text = value }.onSubmit(commit).onChange(of: on) { if !on { commit() } }.accessibilityLabel(title) }
    private func commit() { if text != value { set(text) } } }
struct Row<C: View>: View { let title: String; @ViewBuilder let content: C; var body: some View { HStack(spacing: 6) { Text(title).foregroundStyle(.secondary).frame(width: 74, alignment: .leading); content; Spacer(minLength: 0) } } }
struct Group0<C: View>: View { let title: String; @ViewBuilder let content: C; var body: some View { VStack(alignment: .leading, spacing: 8) { Text(title).font(.headline); content }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10) } }

// MARK: - Inspector

struct InspectorPane: View {
    @Bindable var model: FontModel
    var body: some View { ScrollView { VStack(alignment: .leading, spacing: 0) { switch model.workspace { case .glyphs: GridInspector(model: model); case .edit: EditInspector(model: model); case .spacing: SpacingInspector(model: model); case .preview: PreviewInspector(model: model); default: EmptyView() } }.padding(.horizontal, 14).controlSize(.small) }.onAppear { InspectorProbe.shown = true }.onDisappear { InspectorProbe.shown = false } }
}

/// Lets the tour confirm that the inspector is really on screen.
@MainActor enum InspectorProbe { static var shown = false }
struct GridInspector: View {
    let model: FontModel
    private func all(_ k: (Glyph) -> String?) -> String { let v = Set(model.targets.compactMap { model.font.glyph($0) }.map { k($0) ?? "" }); return v.count == 1 ? v.first! : "" }
    private func set(_ name: String, _ body: @escaping (inout Glyph) -> Void) { let t = Set(model.targets); model.edit(name) { f in for i in f.glyphs.indices where t.contains(f.glyphs[i].name) { body(&f.glyphs[i]) } } }
    var body: some View {
        if model.picked.isEmpty { Text("Select a glyph to see its details. Double-click to edit it.").foregroundStyle(.secondary).padding(.top, 20) } else {
            let one = model.picked.count == 1 ? model.font.glyph(model.picked.first!) : nil
            Group0(title: one?.name ?? "\(model.picked.count) Glyphs") {
                if let g = one { let (p, w) = model.thumb(g.name); GlyphShape(path: p, width: w, master: model.master).fill(.primary).frame(height: 150).frame(maxWidth: .infinity); Row(title: "Unicode") { Str(title: "Unicode", value: g.unicodes.map { String(format: "%04X", $0) }.joined(separator: ", "), prompt: "None") { s in let u = s.split(whereSeparator: { ", ".contains($0) }).compactMap { UInt32($0.replacingOccurrences(of: "U+", with: ""), radix: 16) }.filter { Unicode.Scalar($0) != nil }; set("Unicode") { $0.unicodes = u } } } }
                Toggle("Export", isOn: Binding(get: { model.targets.allSatisfy { model.font.glyph($0)?.export ?? true } }, set: { v in set("Export") { $0.export = v } }))
                Row(title: "Category") { Picker("Category", selection: Binding(get: { all { $0.category } }, set: { v in set("Category") { $0.category = v.isEmpty ? nil : v } })) { Text("Automatic").tag(""); ForEach(GlyphCategory.allCases, id: \.rawValue) { Text($0.rawValue.capitalized).tag($0.rawValue) } }.labelsHidden() } }
            Divider()
            Group0(title: "Spacing Keys") { Row(title: "Left") { Str(title: "Left key", value: all(\.leftKey), prompt: "H, =n+5, =|o") { s in set("Metrics Key") { $0.leftKey = s.isEmpty ? nil : s } } }; Row(title: "Right") { Str(title: "Right key", value: all(\.rightKey)) { s in set("Metrics Key") { $0.rightKey = s.isEmpty ? nil : s } } }; Row(title: "Width") { Str(title: "Width key", value: all(\.widthKey)) { s in set("Metrics Key") { $0.widthKey = s.isEmpty ? nil : s } } }; Button("Update Metrics") { Actions.metrics(model) } }
            Divider()
            Group0(title: "Kerning Groups") { Row(title: "Left side") { Str(title: "Left group", value: all(\.kernLeft)) { s in set("Kerning Group") { $0.kernLeft = s.isEmpty ? nil : s } } }; Row(title: "Right side") { Str(title: "Right group", value: all(\.kernRight)) { s in set("Kerning Group") { $0.kernRight = s.isEmpty ? nil : s } } } }
            Divider()
            Group0(title: "Note") { Str(title: "Note", value: all(\.note)) { s in set("Note") { $0.note = s.isEmpty ? nil : s } } }
        } }
}
struct GlyphShape: Shape { let path: CGPath, width: Double, master: Master?
    func path(in r: CGRect) -> SwiftUI.Path { guard let m = master else { return .init() }; let top = max(m.ascender, m.capHeight) * 1.08, bot = m.descender * 1.08, b = path.boundingBoxOfPath, w = max(width, b.isNull ? 1 : b.width, 1), s = min(r.height / (top - bot), r.width / w); var t = CGAffineTransform(a: s, b: 0, c: 0, d: -s, tx: r.midX - (width > 0 ? width / 2 : b.isNull ? 0 : b.midX) * s, ty: r.minY + top * s); return path.copy(using: &t).map { SwiftUI.Path($0) } ?? .init() } }

struct EditInspector: View {
    @Bindable var model: FontModel; private let opt = ViewOptions.shared
    var body: some View {
        if let g = model.glyph, let l = model.layer {
            let sb = model.font.sidebearings(l, at: model.at), n = g.name, id = model.masterID
            Group0(title: n) {
                Row(title: "Sides") { Num(title: "Left sidebearing", value: sb?.left) { v in let k = model.li; model.edit("Left Sidebearing") { f in if model.layerID == nil { Spacing.setSidebearings(&f, n, master: id, left: v, right: nil) } else if let i = f.glyphIndex(n), let k, let sb { f.glyphs[i].layers[k].transform(.translate(v - sb.left, 0)); f.glyphs[i].layers[k].width += v - sb.left } } }; Num(title: "Right sidebearing", value: sb?.right) { v in model.editLayer("Right Sidebearing") { $0.width += v - (sb?.right ?? v) } } }
                Row(title: "Width") { Num(title: "Width", value: l.width) { v in model.editLayer("Width") { $0.width = v } }; if g.leftKey != nil || g.rightKey != nil || g.widthKey != nil { Text([g.leftKey, g.widthKey, g.rightKey].map { $0 ?? "–" }.joined(separator: " | ")).foregroundStyle(.secondary).lineLimit(1) } } }
            Divider(); selection(l); layers(g); Divider(); components(l); Divider(); anchors(l); hinting(l, g); Divider()
            Group0(title: "View") { let o = Bindable(opt); LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 6) { Toggle("Fill", isOn: o.fill); Toggle("Nodes", isOn: o.nodes); Toggle("Curvature", isOn: o.comb); Toggle("Tension", isOn: o.tension); Toggle("Problems", isOn: o.lint); Toggle("Other layers", isOn: o.masters); Toggle("Background", isOn: o.background); Toggle("Hints", isOn: o.hints); Toggle("Coordinates", isOn: o.coords); Toggle("Pixels", isOn: o.pixels) }; if opt.pixels { Row(title: "Pixel size") { Stepper("\(opt.ppem) px", value: o.ppem, in: 6...96) } } }
        } else { Text("No glyph is open.").foregroundStyle(.secondary).padding(.top, 20) } }
    @ViewBuilder private func selection(_ l: Layer) -> some View {
        if !model.nodes.isEmpty {
            let p = model.nodes.compactMap { r in l.paths.indices.contains(r.path) && l.paths[r.path].nodes.indices.contains(r.node) ? l.paths[r.path].nodes[r.node] : nil }, xs = p.map(\.x), ys = p.map(\.y), x = xs.min() ?? 0, y = ys.min() ?? 0, w = (xs.max() ?? 0) - x, h = (ys.max() ?? 0) - y
            Group0(title: p.count == 1 ? "Node" : "\(p.count) Nodes") {
                Row(title: "Position") { Num(title: "x", value: x) { v in move(Pt(v - x, 0)) }; Num(title: "y", value: y) { v in move(Pt(0, v - y)) } }
                if p.count > 1 { Row(title: "Size") { Num(title: "Width", value: w) { v in scale(w > 0 ? v / w : 1, 1, Pt(x, y)) }; Num(title: "Height", value: h) { v in scale(1, h > 0 ? v / h : 1, Pt(x, y)) } }; HStack(spacing: 4) { ForEach(Array(["align.horizontal.left", "align.horizontal.center", "align.horizontal.right", "align.vertical.top", "align.vertical.center", "align.vertical.bottom"].enumerated()), id: \.offset) { i, s in Button("Align", systemImage: s) { Actions.alignNodes(model, i) }.labelStyle(.iconOnly) } } }
                if let f = p.first, !f.isOff { Row(title: "Corner") { Num(title: "Corner radius", value: f.radius) { v in each("Round Corner") { $0.radius = max(0, v) } }; Toggle("Smooth", isOn: Binding(get: { f.smooth }, set: { _ in Actions.toggleSmooth(model) })) }; Row(title: "Name") { Str(title: "Node name", value: f.name ?? "") { s in each("Node Name") { $0.name = s.isEmpty ? nil : s } } } } }
            Divider()
            if let pi = Set(model.nodes.map(\.path)).first, l.paths.indices.contains(pi) { let q = l.paths[pi]
                Group0(title: "Contour") {
                    Toggle("Stroke", isOn: Binding(get: { q.stroke != nil }, set: { on in path("Stroke") { $0.stroke = on ? Stroke(width: model.master?.vStems.first ?? 80) : nil } }))
                    if let s = q.stroke { Row(title: "Width") { Num(title: "Stroke width", value: s.width) { v in path("Stroke Width") { $0.stroke?.width = max(1, v) } }; Picker("Ends", selection: Binding(get: { s.cap }, set: { v in path("Stroke Ends") { $0.stroke?.cap = v } })) { ForEach(LineCap.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }.labelsHidden() }; Row(title: "Position") { Slider(value: Binding(get: { s.position }, set: { v in path("Stroke Position") { $0.stroke?.position = (v * 20).rounded() / 20 } }), in: 0...1) }; Row(title: "Pen") { Num(title: "Pen contrast in percent", value: s.contrast * 100) { v in path("Pen Contrast") { $0.stroke?.contrast = max(0, min(1, v / 100)) } }; Text("%"); Num(title: "Pen angle", value: s.angle) { v in path("Pen Angle") { $0.stroke?.angle = v } }; Text("°") } }
                    if !model.font.palettes.isEmpty { Row(title: "Fill") { Picker("Fill", selection: Binding(get: { q.fill ?? -1 }, set: { v in path("Fill") { $0.fill = v < 0 ? nil : v; $0.gradient = nil } })) { Text("Text colour").tag(-1); ForEach(model.font.palettes[0].indices, id: \.self) { Text("Colour \($0 + 1)").tag($0) } }.labelsHidden() }; if model.font.palettes[0].count > 1 { Toggle("Gradient", isOn: Binding(get: { q.gradient != nil }, set: { on in path("Gradient") { p in let b = p.bounds, a = p.fill ?? 0; p.gradient = on ? Gradient(kind: .linear, from: Pt(b.x0, b.center.y), to: Pt(b.x1, b.center.y), stops: [.init(offset: 0, color: a), .init(offset: 1, color: a == 0 ? 1 : 0)]) : nil } })); if let g = q.gradient { Picker("Type", selection: Binding(get: { g.kind }, set: { v in path("Gradient") { $0.gradient?.kind = v } })) { ForEach(Gradient.Kind.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } } } } } }
                Divider() } } }
    private func move(_ d: Pt) { let s = model.nodes; model.editLayer("Move") { CanvasView.move(&$0, s, d, alone: false) } }
    private func scale(_ x: Double, _ y: Double, _ o: Pt) { let s = model.nodes, m = Affine.scale(x, y).around(o), g = model.font.grid; model.editLayer("Resize") { l in for r in s { l.paths[r.path].nodes[r.node].pt = m.apply(l.paths[r.path].nodes[r.node].pt).rounded(max(g, 0.001)) } } }
    private func each(_ n: String, _ f: @escaping (inout Node) -> Void) { let s = model.nodes; model.editLayer(n) { l in for r in s where !l.paths[r.path].nodes[r.node].isOff { f(&l.paths[r.path].nodes[r.node]) } } }
    private func path(_ n: String, _ f: @escaping (inout Path) -> Void) { let s = Set(model.nodes.map(\.path)); model.editLayer(n) { l in for i in s { f(&l.paths[i]) } } }
    private func layers(_ g: Glyph) -> some View {
        Group0(title: "Layers") {
            ForEach(g.layers.filter { $0.master == model.masterID }) { l in let on = model.layer?.id == l.id
                Button { model.layerID = l.kind == .master ? nil : l.id } label: { HStack { Text(title(l)).lineLimit(1); Spacer(); Text(kind(l)).foregroundStyle(.secondary).lineLimit(1) }.padding(.horizontal, 8).padding(.vertical, 4).background(RoundedRectangle(cornerRadius: 6).fill(on ? AnyShapeStyle(.selection) : AnyShapeStyle(.quaternary.opacity(0.5)))).contentShape(.rect) }.buttonStyle(.plain) }
            let bad = model.font.masters.count > 1 ? model.font.incompatibilities(g) : []; if !bad.isEmpty { Text("Masters do not match: " + bad.prefix(2).joined(separator: ", ")).foregroundStyle(.red).font(.callout) }
            HStack { Menu("Layer") { Button("Backup of This Layer") { Actions.addLayer(model, .backup, "Backup " + Date().formatted(date: .abbreviated, time: .shortened)) }; if !model.font.axes.isEmpty { Button("Intermediate at Preview Location") { Actions.addLayer(model, .intermediate(design()), "Intermediate") }; Button("Alternate above Preview Location") { var r: [String: [Double]] = [:]; if let a = model.font.axes.first(where: { !$0.hidden }) { r[a.tag] = [a.toDesign(model.location[a.tag] ?? a.def), a.toDesign(a.max)] }; Actions.addLayer(model, .alternate(r), "Alternate") } }; ForEach(g.smartAxes, id: \.name) { a in Button("Smart: \(a.name) at Maximum") { Actions.addLayer(model, .smart([a.name: a.max]), a.name) } }; Divider(); Button("Re-interpolate This Layer") { Actions.reinterpolate(model) }.disabled(model.font.masters.count < 2); Button("New Smart Axis…") { guard let n = Actions.ask("Smart Axis", "Name of a property such as Height or Width", "Height"), let gi = model.gi else { return }; model.edit("Add Smart Axis") { $0.glyphs[gi].smartAxes.append(SmartAxis(name: n)) } } }.fixedSize(); Button("Delete") { Actions.deleteLayer(model) }.disabled(model.layerID == nil) }
            if !model.font.axes.isEmpty { AxisSliders(model: model) } } }
    private func design() -> [String: Double] { Dictionary(uniqueKeysWithValues: model.font.axes.map { ($0.tag, ($0.toDesign(model.location[$0.tag] ?? $0.def) * 10).rounded() / 10) }) }
    private func title(_ l: Layer) -> String { l.kind == .master ? model.font.master(l.master)?.name ?? "" : l.name.isEmpty ? "Layer" : l.name }
    private func kind(_ l: Layer) -> String { func d(_ v: [String: Double]) -> String { v.sorted { $0.key < $1.key }.map { "\($0.key) \(num($0.value))" }.joined(separator: " ") }; switch l.kind { case .master: return "Master"; case .backup: return "Backup"; case .intermediate(let v): return d(v); case .smart(let v): return d(v); case .alternate(let v): return v.map { "\($0.key) \(num($0.value[0]))–\(num($0.value[1]))" }.joined(separator: " ") } }
    @ViewBuilder private func components(_ l: Layer) -> some View {
        Group0(title: "Components") {
            if l.components.isEmpty { Text("None").foregroundStyle(.secondary) }
            ForEach(l.components.indices, id: \.self) { i in let c = l.components[i]; VStack(alignment: .leading, spacing: 5) {
                HStack { Button(c.base) { model.clearSelection(); model.comps = [i] }.buttonStyle(.link); Spacer(); Toggle("Align", isOn: Binding(get: { c.autoAlign }, set: { v in model.editLayer("Align Component") { $0.components[i].autoAlign = v } })).help("Keep the position tied to matching anchors") }
                if model.comps.contains(i) { Row(title: "Position") { Num(title: "x", value: c.m.e) { v in comp(i) { $0.m.e = v } }; Num(title: "y", value: c.m.f) { v in comp(i) { $0.m.f = v } } }; Row(title: "Scale %") { Num(title: "Scale x", value: c.m.a * 100) { v in comp(i) { $0.m.a = v / 100 } }; Num(title: "Scale y", value: c.m.d * 100) { v in comp(i) { $0.m.d = v / 100 } } } }
                ForEach(model.font.glyph(c.base)?.smartAxes ?? [], id: \.name) { a in Row(title: a.name) { Slider(value: Binding(get: { c.smart[a.name] ?? a.min }, set: { v in comp(i, false) { $0.smart[a.name] = v.rounded() } }), in: a.min...max(a.max, a.min + 1)) } } } } } }
    private func comp(_ i: Int, _ free: Bool = true, _ f: @escaping (inout Component) -> Void) { model.editLayer("Edit Component") { f(&$0.components[i]); if free { $0.components[i].autoAlign = false } } }
    @ViewBuilder private func anchors(_ l: Layer) -> some View {
        Group0(title: "Anchors") { if l.anchors.isEmpty { Text("None").foregroundStyle(.secondary) }; ForEach(l.anchors.indices, id: \.self) { i in let a = l.anchors[i]; HStack(spacing: 6) { Str(title: "Anchor name", value: a.name) { s in model.editLayer("Rename Anchor") { $0.anchors[i].name = s } }; Num(title: "x", value: a.x, width: 52) { v in model.editLayer("Move Anchor") { $0.anchors[i].x = v } }; Num(title: "y", value: a.y, width: 52) { v in model.editLayer("Move Anchor") { $0.anchors[i].y = v } } } } } }
    @ViewBuilder private func hinting(_ l: Layer, _ g: Glyph) -> some View {
        if !l.hints.isEmpty || !l.ttHints.isEmpty { Divider(); Group0(title: "Hints") {
            ForEach(l.hints.indices, id: \.self) { i in HStack { Text(l.hints[i].kind == .vstem ? "Vertical" : "Horizontal"); Num(title: "Position", value: l.hints[i].pos, width: 52) { v in model.editLayer("Edit Hint") { $0.hints[i].pos = v } }; Num(title: "Width", value: l.hints[i].width, width: 52) { v in model.editLayer("Edit Hint") { $0.hints[i].width = v } }; Button("Delete", systemImage: "minus.circle") { model.editLayer("Delete Hint") { $0.hints.remove(at: i) } }.labelStyle(.iconOnly).buttonStyle(.borderless) } }
            ForEach(l.ttHints.indices, id: \.self) { i in let h = l.ttHints[i]; HStack { Text("TrueType \(h.kind.rawValue)"); Text([h.a, h.b, h.c].compactMap { $0 }.joined(separator: " ")).foregroundStyle(.secondary).monospacedDigit(); Spacer(); Button("Delete", systemImage: "minus.circle") { guard let gi = model.gi else { return }; model.edit("Delete Hint") { f in for k in f.glyphs[gi].layers.indices where f.glyphs[gi].layers[k].ttHints.indices.contains(i) { f.glyphs[gi].layers[k].ttHints.remove(at: i) } } }.labelStyle(.iconOnly).buttonStyle(.borderless) } } } } }
}
struct AxisSliders: View { @Bindable var model: FontModel
    var body: some View { ForEach(model.font.axes, id: \.tag) { a in HStack { Text(a.name).foregroundStyle(.secondary).lineLimit(1).frame(width: 74, alignment: .leading); Slider(value: Binding(get: { model.location[a.tag] ?? a.def }, set: { model.location[a.tag] = ($0 * 10).rounded() / 10 }), in: a.min...max(a.max, a.min + 0.001)).accessibilityLabel(a.name); Text(num((model.location[a.tag] ?? a.def).rounded())).monospacedDigit().frame(width: 36, alignment: .trailing) } } } }

// MARK: - Edit workspace

struct EditView: View {
    @Bindable var model: FontModel; @State private var text = ""; private let opt = ViewOptions.shared
    private var token: Int { var h = Hasher(); h.combine(model.nodes); h.combine(model.comps); h.combine(model.anchors); h.combine(model.cursor); h.combine(model.line); h.combine(model.layerID); h.combine(model.masterID); h.combine(model.tool); h.combine(model.guide); for v in [opt.fill, opt.nodes, opt.metrics, opt.comb, opt.tension, opt.lint, opt.background, opt.masters, opt.coords, opt.hints, opt.pixels, opt.grid, opt.order] { h.combine(v) }; h.combine(opt.paper); h.combine(opt.ppem); return h.finalize() }
    var body: some View {
        ZStack(alignment: .leading) {
            Canvas(model: model, revision: model.revision, token: token)
            VStack(spacing: 2) { ForEach(Tool.allCases) { t in Button { model.tool = t } label: { Image(systemName: t.symbol).font(.system(size: 14)).frame(width: 30, height: 28).background(RoundedRectangle(cornerRadius: 7).fill(model.tool == t ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear))).contentShape(.rect) }.buttonStyle(.plain).help("\(t.rawValue) (\(t.key.uppercased()))").accessibilityLabel(t.rawValue) } }.padding(5).glassEffect(.regular, in: .rect(cornerRadius: 12)).padding(.leading, 12)
        }.safeAreaInset(edge: .top, spacing: 0) { LineField(model: model) } }
}
struct LineField: View { @Bindable var model: FontModel; @State private var text = ""; @FocusState private var on: Bool
    var body: some View { HStack { TextField("Text", text: $text, prompt: Text("Type text or /glyphname")).textFieldStyle(.roundedBorder).focused($on).onAppear { text = model.text }.onChange(of: model.line) { if !on { text = model.text } }.onChange(of: text) { if on { model.setText(text) } }; if let g = model.glyph, let i = model.font.glyphIndex(g.name) { ControlGroup { Button("Previous Glyph", systemImage: "chevron.left") { step(i, -1) }.keyboardShortcut("[", modifiers: .command); Button("Next Glyph", systemImage: "chevron.right") { step(i, 1) }.keyboardShortcut("]", modifiers: .command) }.labelStyle(.iconOnly).fixedSize() } }.padding(.horizontal, 12).padding(.vertical, 7).background(.bar) }
    private func step(_ i: Int, _ d: Int) { let n = model.font.glyphs.count; model.line[model.cursor] = model.font.glyphs[(i + d + n) % n].name; model.layerID = nil; model.clearSelection() } }

// MARK: - Spacing workspace

struct SpacingView: View { @Bindable var model: FontModel
    static let samples = ["nnanno nnoooo", "HHAHHO HHOOOO", "AVAWAYATATo", "Typography Kerning", "“Wow,” Yves. Try. Lot’s", "0011223344556677"]
    private var token: Int { var h = Hasher(); h.combine(model.line); h.combine(model.cursor); h.combine(model.masterID); h.combine(ViewOptions.shared.paper); return h.finalize() }
    var body: some View { Canvas(model: model, spacing: true, revision: model.revision, token: token).safeAreaInset(edge: .top, spacing: 0) { VStack(spacing: 0) { LineField(model: model); HStack { ForEach(Self.samples, id: \.self) { s in Button(s) { model.setText(s); model.cursor = 0; model.onFit?() }.lineLimit(1) }; Spacer() }.buttonStyle(.borderless).padding(.horizontal, 12).padding(.bottom, 6).background(.bar) } } } }
struct SpacingInspector: View { @Bindable var model: FontModel; @State private var q = ""; @State private var depth = 15.0; @State private var track = 0.0; @State private var strict = 10.0; @State private var strength = 100.0; @State private var replace = false; @State private var models = ""
    private var pairs: [(String, String, Double)] { let k = model.font.kerning[model.masterID] ?? [:]; return k.flatMap { a, r in r.map { (a, $0.key, $0.value) } }.filter { q.isEmpty || $0.0.localizedCaseInsensitiveContains(q) || $0.1.localizedCaseInsensitiveContains(q) }.sorted { ($0.0, $0.1) < ($1.0, $1.1) } }
    var body: some View {
        if let b = model.glyphName, let g = model.glyph { let a = model.cursor > 0 && model.line[model.cursor - 1] != "\n" ? model.line[model.cursor - 1] : nil, id = model.masterID
            if let a { let v = model.font.kern(a, b, master: id) ?? 0; Group0(title: "\(a)  \(b)") { Row(title: "Kerning") { Num(title: "Kerning", value: v) { x in model.edit("Kerning") { Actions.setKern(&$0, a, b, x, id) } } }; HStack { Button("Exception") { model.edit("Kerning Exception") { Actions.setKern(&$0, a, b, v, id, exception: true) } }.help("Store this pair separately from its groups"); Button("Suggest") { let r = AutoKern.values(model.font, pairs: [(a, b)], master: id, options: options).first?.2 ?? 0; model.edit("Suggested Kerning") { Actions.setKern(&$0, a, b, r, id) } } }; Text("Option with the arrow keys kerns; Control with the arrow keys moves the glyph.").font(.callout).foregroundStyle(.secondary) }; Divider() }
            Group0(title: "Groups of \(b)") { Row(title: "Left side") { Str(title: "Left group", value: g.kernLeft ?? "") { s in set(b) { $0.kernLeft = s.isEmpty ? nil : s } } }; Row(title: "Right side") { Str(title: "Right group", value: g.kernRight ?? "") { s in set(b) { $0.kernRight = s.isEmpty ? nil : s } } } }; Divider() }
        Group0(title: "Optical Spacing") { Row(title: "Depth %") { Slider(value: $depth, in: 5...40) }; Row(title: "Tracking") { Num(title: "Tracking", value: track) { track = $0 } }; Button("Space This Line") { let n = Array(Set(model.line.filter { $0 != "\n" })); run("Optical Spacing") { f in var o = Spacing.Options(); o.depth = depth / 100; o.tracking = track; return Spacing.apply(&f, glyphs: n, master: model.masterID, options: o) } }; Text("n, H and zero set the target and stay as they are.").font(.callout).foregroundStyle(.secondary) }
        Divider()
        Group0(title: "Auto Kerning") { Row(title: "Models") { Str(title: "Model pairs", value: models, prompt: "To AV r.") { models = $0 } }; Row(title: "Ignore below") { Num(title: "Smallest value", value: strict) { strict = max(0, $0) } }; Row(title: "Strength %") { Slider(value: $strength, in: 40...180); Text("\(Int(strength))").monospacedDigit().frame(width: 30) }; Toggle("Replace existing pairs", isOn: $replace); HStack { Button("Group by Shape") { run("Kerning Groups") { AutoKern.makeGroups(&$0) } }; Button("Kern All") { let o = options, r = replace, id = model.masterID; run("Auto Kerning") { AutoKern.run(&$0, master: id, options: o, replace: r) } } }; Text("Model pairs are pairs you have kerned by hand. Similar pairs follow them.").font(.callout).foregroundStyle(.secondary) }
        Divider()
        let p = pairs
        Group0(title: "\(p.count) Pairs") { TextField("Filter", text: $q).textFieldStyle(.roundedBorder); LazyVStack(spacing: 2) { ForEach(p.prefix(400).map { Pair(a: $0.0, b: $0.1, v: $0.2) }) { k in let x = (k.a, k.b, k.v); HStack { Button("\(x.0)  \(x.1)") { show(x.0, x.1) }.buttonStyle(.link).lineLimit(1); Spacer(); Num(title: "Value", value: x.2, width: 52) { v in let id = model.masterID; model.edit("Kerning") { $0.kerning[id]?[x.0]?[x.1] = v == 0 ? nil : v } } } } }; if p.count > 400 { Text("Showing the first 400. Use the filter to find others.").font(.callout).foregroundStyle(.secondary) } } }
    private var options: AutoKern.Options { var o = AutoKern.Options(); o.threshold = strict; o.strength = strength / 100; o.models = models.split(separator: " ").compactMap { let n = model.names(String($0)); return n.count == 2 ? (n[0], n[1]) : nil }; return o }
    private func set(_ n: String, _ f: @escaping (inout Glyph) -> Void) { model.edit("Kerning Group") { x in if let i = x.glyphIndex(n) { f(&x.glyphs[i]) } } }
    private func run(_ t: String, _ f: @escaping (inout Font) -> Int) { var n = 0; model.edit(t) { n = f(&$0) }; model.say("\(t): \(n) changes") }
    private func rep(_ s: String, _ right: Bool) -> String? { guard s.hasPrefix("@") else { return s }; let k = String(s.dropFirst()); let m = model.font.glyphs.filter { (right ? $0.kernRight : $0.kernLeft) == k }; return (m.first { $0.name == k } ?? m.first)?.name }
    private func show(_ a: String, _ b: String) { guard let x = rep(a, true), let y = rep(b, false) else { return }; let n = GlyphDB.isUpper(model.font.glyph(x)!) ? "H" : "n"; model.line = [n, x, y, n].filter { model.font.glyphIndex($0) != nil }; model.cursor = model.line.lastIndex(of: y) ?? 0; model.onFit?() }
}
private struct Pair: Identifiable { var a: String, b: String, v: Double; var id: String { a + " " + b } }
