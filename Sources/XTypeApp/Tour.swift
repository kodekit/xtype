import AppKit
import XTypeCore

/// Drives the real app through its workspaces and takes screenshots. Started only with XTYPE_TOUR=<folder>.
@MainActor enum Tour {
    static func run(_ dir: String) {
        let out = URL(fileURLWithPath: dir), env = ProcessInfo.processInfo.environment; try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        @Sendable func log(_ s: String) { FileHandle.standardError.write(Data(("tour: " + s + "\n").utf8)) }
        func open(_ done: @escaping @MainActor (FontDocument) -> Void) { if let p = env["XTYPE_FONT"] { NSDocumentController.shared.openDocument(withContentsOf: URL(fileURLWithPath: p), display: true) { d, _, e in if let d = d as? FontDocument { done(d) } else { log("FAILED open \(e?.localizedDescription ?? "")"); exit(1) } } } else { let d = FontDocument(); NSDocumentController.shared.addDocument(d); d.makeWindowControllers(); d.showWindows(); done(d) } }
        NSApp.activate(); open { d in let m = d.model, w = d.windowControllers[0].window!, o = ViewOptions.shared; w.setFrame(NSRect(x: 40, y: 40, width: 1360, height: 860), display: true)
            @MainActor func outline() { o.fill = true; o.nodes = true; o.comb = false; o.tension = false; o.masters = false; o.pixels = false; o.hints = false; o.paper = .system; m.layerID = nil; m.clearSelection() }
            var steps: [(String, Double, () -> Void)] = [
                ("01-glyphs", 2, { m.picked = ["a", "b", "c"] }),
                ("02-edit", 1, { outline(); m.open(m.names("Regular")); m.cursor = 2 }),
                ("03-selection", 1, { m.open(["g"]); if let l = m.layer, let p = l.paths.first { m.nodes = Set(p.nodes.indices.prefix(8).map { Ref(path: 0, node: $0) }) } }),
                ("04-curvature", 1, { outline(); m.open(["s"]); o.comb = true; o.tension = true }),
                ("05-warm-paper", 1, { outline(); m.open(["e"]); o.paper = .warm; o.masters = true }),
                ("06-pixels", 1, { outline(); m.open(["R"]); o.pixels = true; o.fill = false }),
                ("07-components", 1, { outline(); m.open(["adieresis"]); m.comps = [1] }),
                ("08-spacing", 1.2, { outline(); m.line = m.names("AVAWAYTo"); m.cursor = 1; m.workspace = .spacing }),
                ("09-features", 1, { m.edit("Update Features") { FeatureGenerator.update(&$0) }; m.workspace = .features }),
                ("10-preview", 4, { m.workspace = .preview }), ("11-ladder", 1.5, { PreviewOptions.shared.spec.waterfall = true; PreviewOptions.shared.spec.dark = true }),
                ("12-check", 3, { PreviewOptions.shared.spec.waterfall = false; PreviewOptions.shared.spec.dark = false; m.workspace = .check }), ("12b-comfort", 1.5, { m.checkTab = 1 }), ("13-info", 1, { m.checkTab = 0; m.workspace = .info }), ("13b-axes", 1, { m.infoTab = "Axes" }), ("13c-instances", 1, { m.infoTab = "Instances" }),
                ("14-scripts", 2, { m.workspace = .scripts; m.scriptText = (Scripts.shared.items.first { $0.name == "Kerning Report" }).flatMap { try? String(contentsOf: $0.url, encoding: .utf8) } ?? "print(font.names.length)"; Scripts.shared.runSource(m.scriptText, on: m) }),
                ("15-filter", 1.2, { m.open(["a"]); m.editFilter = .offset }), ("16-export", 1.2, { m.editFilter = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { m.showExport = true } }),
                ("17-add-glyphs", 1.5, { m.showExport = false; m.workspace = .glyphs; DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { m.showAdd = true } }),
                ("18-dark", 1.2, { m.showAdd = false; NSApp.appearance = NSAppearance(named: .darkAqua); m.open(["a"]) })]
            @MainActor func next() { guard !steps.isEmpty else { selfTest(m, log); d.updateChangeCount(.changeCleared); exit(0) }; let s = steps.removeFirst(); s.2(); DispatchQueue.main.asyncAfter(deadline: .now() + s.1) { shot(w, out.appendingPathComponent(s.0 + ".png")); log(s.0 + (m.status.isEmpty ? "" : " — " + m.status)); next() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { next() } } }
    static func shot(_ w: NSWindow, _ u: URL) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(w.windowNumber)", u.path]; try? p.run(); p.waitUntilExit() }
    /// Exercises undo and the tools through real events on the live canvas.
    static func selfTest(_ m: FontModel, _ log: (String) -> Void) {
        func check(_ n: String, _ ok: Bool) { log((ok ? "ok " : "FAILED ") + n) }
        let n = m.layer?.paths.count ?? 0; m.editLayer("Test") { $0.paths.append(Shapes.rect(Rect(0, 0, 100, 100))) }; check("edit adds a path", m.layer?.paths.count == n + 1); m.undo?.undo(); check("undo restores", m.layer?.paths.count == n); m.undo?.redo(); check("redo repeats", m.layer?.paths.count == n + 1); m.undo?.undo()
        check("preview compiled", PreviewOptions.shared.store.font != nil); check("inspector returns", InspectorProbe.shown); check("script ran", Scripts.shared.output.contains("Finished")) }
}
