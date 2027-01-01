import AppKit
import CoreText
import SwiftUI
import UniformTypeIdentifiers
import XTypeCore

@MainActor enum Exporter {
    private(set) static var active: URL?
    private static func panel(_ name: String, _ types: [UTType], _ done: @escaping (URL) -> Void) { let p = NSSavePanel(); p.nameFieldStringValue = name; if !types.isEmpty { p.allowedContentTypes = types }; p.canCreateDirectories = true; p.begin { if $0 == .OK, let u = p.url { done(u) } } }
    private static func report(_ m: FontModel, _ f: () throws -> Void) { do { try f() } catch { let a = NSAlert(error: error); a.messageText = "The export did not finish"; a.informativeText = error.localizedDescription; a.runModal() } }
    static func sources(_ m: FontModel) { let many = m.font.masters.count > 1, ext = many ? "designspace" : "ufo"; panel("\(m.font.family).\(ext)", []) { u in report(m) { try FontIO.save(m.font, to: u.pathExtension == ext ? u : u.appendingPathExtension(ext)); m.say("Saved \(u.lastPathComponent)") } } }
    static func proof(_ m: FontModel) { panel("\(m.font.family) Proof.html", [.html]) { u in report(m) { let c = try compile(m.font); try Data(Proof.html(c, m.font).utf8).write(to: u); NSWorkspace.shared.open(u) } } }
    static func svg(_ m: FontModel) { guard let n = m.glyphName, let l = m.layer else { return }; panel("\(n).svg", [.svg]) { u in report(m) { let ms = m.master!, h = ms.ascender - ms.descender; let d = SVGExport.pathData(m.font.flatten(l, at: m.at, expand: true), flip: true); try Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 \(num(-ms.ascender)) \(num(l.width)) \(num(h))\"><path d=\"\(d)\"/></svg>\n".utf8).write(to: u) } } }
    /// Variable when the design has axes, otherwise the first instance.
    nonisolated static func compile(_ f: Font, location: [String: Double]? = nil) throws -> CompiledFont { var o = ExportOptions(); o.hinting = false; return f.axes.isEmpty || f.masters.count < 2 ? try Compiler.instance(f, f.instances.first ?? Instance(name: "Regular"), options: o) : try Compiler.variable(f, options: o) }
    /// Registers a temporary copy for this login session, so other apps can use the unfinished font.
    static func toggleActive(_ m: FontModel) {
        if let u = active { CTFontManagerUnregisterFontsForURL(u as CFURL, .session, nil); try? FileManager.default.removeItem(at: u); active = nil; m.say("The font is no longer available in other apps"); return }
        report(m) { let c = try compile(m.font), u = FileManager.default.temporaryDirectory.appendingPathComponent("XType-\(UUID().uuidString.prefix(6))-\(c.fileName)"); try c.data.write(to: u); var e: Unmanaged<CFError>?; guard CTFontManagerRegisterFontsForURL(u as CFURL, .session, &e) else { throw FontError(e?.takeRetainedValue().localizedDescription ?? "macOS rejected the font.") }; active = u; m.say("“\(m.font.family)” is now available in other apps until you log out") } }
    static func folder(_ done: @escaping (URL) -> Void) { let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.prompt = "Export"; p.begin { if $0 == .OK, let u = p.url { done(u) } } }
}

struct ExportSheet: View {
    let model: FontModel; @Environment(\.dismiss) private var dismiss
    @State private var ttf = true; @State private var otf = false; @State private var woff2 = false; @State private var woff = false; @State private var variable = false; @State private var instances = true; @State private var hint = true; @State private var overlap = true; @State private var names = true; @State private var svg = false; @State private var chosen: Set<String> = []; @State private var busy = false; @State private var log: [String] = []; @State private var failed = false
    private var canVary: Bool { !model.font.axes.isEmpty && model.font.masters.count > 1 }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section("Fonts") { Toggle("Variable font", isOn: $variable).disabled(!canVary); Toggle("Instances", isOn: $instances); if instances { ForEach(model.font.instances) { i in Toggle(i.name, isOn: Binding(get: { chosen.contains(i.id) }, set: { if $0 { chosen.insert(i.id) } else { chosen.remove(i.id) } })).padding(.leading, 16) } } }
                Section("Formats") { Toggle("TrueType (.ttf)", isOn: $ttf); Toggle("PostScript outlines (.otf)", isOn: $otf); Toggle("WOFF2 for the web", isOn: $woff2); Toggle("WOFF for older browsers", isOn: $woff) }
                Section("Options") { Toggle("Automatic hinting", isOn: $hint); Toggle("Remove overlap in instances", isOn: $overlap); Toggle("Include glyph names", isOn: $names); if !model.font.palettes.isEmpty { Toggle("Add SVG table for colour glyphs", isOn: $svg) } }
                if !log.isEmpty { Section(failed ? "Problem" : "Result") { ForEach(log.indices, id: \.self) { Text(log[$0]).font(.callout).foregroundStyle(failed ? .red : .primary).textSelection(.enabled) } } }
            }.formStyle(.grouped)
            HStack { if busy { ProgressView().controlSize(.small); Text("Exporting…").foregroundStyle(.secondary) }; Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction); Button("Export…") { Exporter.folder(go) }.keyboardShortcut(.defaultAction).disabled(busy || !(ttf || otf) || !((variable && canVary) || (instances && !chosen.isEmpty))) }.padding()
        }.frame(width: 460, height: 620).onAppear { chosen = Set(model.font.instances.filter(\.export).map(\.id)); variable = canVary; if canVary { instances = false } } }
    private func go(_ dir: URL) {
        busy = true; failed = false; log = []; let f = Box(model.font), ids = chosen; var base = ExportOptions(); base.hinting = hint; base.removeOverlap = overlap; base.glyphNames = names; base.colorSVG = svg; let (t, o, w2, w, v, ins) = (ttf, otf, woff2, woff, variable && canVary, instances); let opt = base
        Task.detached(priority: .userInitiated) { var out: [String] = [], bad = false
            do { let fm = FileManager.default; func save(_ c: CompiledFont) throws { let u = dir.appendingPathComponent(c.fileName); try c.data.write(to: u, options: .atomic); out.append(c.fileName); let b = u.deletingPathExtension(); if w2 { try Data(SFNT.woff2([UInt8](c.data))).write(to: b.appendingPathExtension("woff2"), options: .atomic) }; if w { try Data(SFNT.woff([UInt8](c.data))).write(to: b.appendingPathExtension("woff"), options: .atomic) }; for x in c.warnings where !out.contains(x) { out.append(x) } }; _ = fm
                if v { try save(try Compiler.variable(f.value, options: opt)) }
                if ins { for i in f.value.instances where ids.contains(i.id) { for k in [(t, ExportOptions.Outline.truetype), (o, .cff)] where k.0 { var q = opt; q.outline = k.1; try save(try Compiler.instance(f.value, i, options: q)) } } } } catch { bad = true; out = [error.localizedDescription] }
            let r = (out, bad); await MainActor.run { log = r.0; failed = r.1; busy = false; if !r.1 { NSWorkspace.shared.activateFileViewerSelecting([dir]) } } } }
}

// MARK: - Live preview

@MainActor @Observable final class PreviewStore {
    var font: CTFontDescriptor?; var error: String?; var building = false; var features: [String] = []; @ObservationIgnored private var key = -1
    func update(_ m: FontModel) { guard key != m.revision else { return }; key = m.revision; let k = key, f = Box(m.font); building = true; features = Array(Set(m.font.features.filter(\.enabled).map(\.tag))).sorted()
        Task.detached(priority: .userInitiated) { try? await Task.sleep(for: .milliseconds(250)); guard await self.current(k) else { return }; let r = Result { try Exporter.compile(f.value) }; let d = Box(r.map { CTFontManagerCreateFontDescriptorFromData($0.data as CFData) })
            await MainActor.run { guard self.key == k else { return }; self.building = false; switch d.value { case .success(let x): self.font = x; self.error = x == nil ? "macOS could not read the compiled font." : nil; case .failure(let e): self.error = e.localizedDescription } } } }
    private func current(_ k: Int) -> Bool { key == k }
}
final class PreviewText: NSView {
    struct Spec: Equatable { var text = "", size = 48.0, location: [String: Double] = [:], features: [String: Bool] = [:], dark = false, blur = 0.0, waterfall = false, leading = 1.3, tracking = 0.0, center = false }
    var spec = Spec() { didSet { if spec != oldValue { rebuild() }; if spec.blur != oldValue.blur { wantsLayer = true; layerUsesCoreImageFilters = true; contentFilters = spec.blur > 0 ? [CIFilter(name: "CIGaussianBlur", parameters: ["inputRadius": spec.blur])!] : [] } } }; private var descriptor: CTFontDescriptor? { didSet { rebuild() } }; private var blocks: [(NSAttributedString, CGFloat, String?)] = []
    override var isFlipped: Bool { true }
    static func tag(_ s: String) -> Int { s.utf8.reduce(0) { $0 << 8 | Int($1) } }
    func font(_ size: Double) -> CTFont? { guard let d = descriptor else { return nil }; var a: [CFString: Any] = [:]; if !spec.location.isEmpty { a[kCTFontVariationAttribute] = Dictionary(uniqueKeysWithValues: spec.location.map { (NSNumber(value: Self.tag($0.key)), NSNumber(value: $0.value)) }) }; let f = spec.features.map { [kCTFontOpenTypeFeatureTag: $0.key, kCTFontOpenTypeFeatureValue: $0.value ? 1 : 0] as [CFString: Any] }; if !f.isEmpty { a[kCTFontFeatureSettingsAttribute] = f }; return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(d, a as CFDictionary), size, nil) }
    private func rebuild() {
        let sizes = spec.waterfall ? [96, 72, 60, 48, 36, 28, 24, 20, 18, 16, 14, 13, 12, 11, 10, 9].map(Double.init) : [spec.size]; let ink = spec.dark ? NSColor(white: 0.92, alpha: 1) : NSColor(white: 0.08, alpha: 1)
        blocks = sizes.compactMap { s in guard let f = font(s) else { return nil }; let p = NSMutableParagraphStyle(); p.lineHeightMultiple = 1; p.minimumLineHeight = s * spec.leading; p.maximumLineHeight = s * spec.leading; p.alignment = spec.center ? .center : .natural; if spec.waterfall { p.lineBreakMode = .byClipping }; return (NSAttributedString(string: spec.waterfall ? String(spec.text.split(separator: "\n").first ?? "") : spec.text, attributes: [.font: f as NSFont, .foregroundColor: ink, .paragraphStyle: p, .kern: spec.tracking * s / 1000]), CGFloat(s), spec.waterfall ? num(s) : nil) }
        layout2(); needsDisplay = true }
    private func height(_ b: (NSAttributedString, CGFloat, String?), _ w: CGFloat) -> CGFloat { b.2 != nil ? b.1 * 1.35 : ceil(b.0.boundingRect(with: NSSize(width: w, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height) + 8 }
    private func layout2() { let w = max(50, bounds.width - 80), h = blocks.reduce(60) { $0 + height($1, w) }, H = max(h, enclosingScrollView?.contentSize.height ?? 0); if abs(frame.height - H) > 1 { super.setFrameSize(NSSize(width: frame.width, height: H)) } }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); layout2(); needsDisplay = true }
    override func draw(_ r: NSRect) {
        (spec.dark ? NSColor(white: 0.09, alpha: 1) : NSColor.white).setFill(); bounds.fill(); var y: CGFloat = 30; let w = max(50, bounds.width - 80)
        for b in blocks { let h = height(b, w); if y < r.maxY && y + h > r.minY { if let t = b.2 { (t as NSString).draw(at: NSPoint(x: 12, y: y + b.1 * 0.5), withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular), .foregroundColor: NSColor.gray]) }; b.0.draw(with: NSRect(x: 40, y: y, width: w, height: h), options: [.usesLineFragmentOrigin]) }; y += h } }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { spec.text }
}
struct PreviewCanvas: NSViewRepresentable { let spec: PreviewText.Spec, font: CTFontDescriptor?
    func makeNSView(context: Context) -> NSScrollView { let s = NSScrollView(), v = PreviewText(); v.autoresizingMask = [.width]; s.documentView = v; s.hasVerticalScroller = true; return s }
    func updateNSView(_ s: NSScrollView, context: Context) { guard let v = s.documentView as? PreviewText else { return }; if v.descriptor !== font { v.descriptor = font }; v.spec = spec; s.backgroundColor = spec.dark ? NSColor(white: 0.09, alpha: 1) : .white }
}
