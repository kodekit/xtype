import AppKit
import SwiftUI
import UniformTypeIdentifiers
import XTypeCore

@main enum Main { @MainActor static func main() { let app = NSApplication.shared, d = AppDelegate(); _ = DocumentController(); app.delegate = d; app.setActivationPolicy(.regular); Menus.install(); withExtendedLifetime(d) { app.run() } } }

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { Scripts.shared.reload(); if let dir = ProcessInfo.processInfo.environment["XTYPE_TOUR"] { Tour.run(dir) } }
    func applicationShouldOpenUntitledFile(_ s: NSApplication) -> Bool { ProcessInfo.processInfo.environment["XTYPE_TOUR"] == nil }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}

/// Opens native documents in place; every other format is imported into a new, unsaved document.
final class DocumentController: NSDocumentController {
    static let native = UTType(exportedAs: "com.xtype.font", conformingTo: .json)
    override var defaultType: String? { Self.native.identifier }
    override func documentClass(forType t: String) -> AnyClass? { FontDocument.self }
    override func typeForContents(of url: URL) throws -> String { url.pathExtension.lowercased() == "xtype" ? Self.native.identifier : "public.data" }
    override func beginOpenPanel(_ p: NSOpenPanel, forTypes t: [String]?) async -> Int { p.allowedContentTypes = []; p.canChooseDirectories = false; p.treatsFilePackagesAsDirectories = false; p.canChooseDirectories = true; p.message = "XType, UFO, designspace, Glyphs, OpenType, TrueType, WOFF and WOFF2"; return await super.beginOpenPanel(p, forTypes: nil) }
    override func openDocument(withContentsOf url: URL, display: Bool, completionHandler done: @escaping (NSDocument?, Bool, Error?) -> Void) {
        if url.pathExtension.lowercased() == "xtype" { super.openDocument(withContentsOf: url, display: display, completionHandler: done); return }
        do { let (f, notes) = try FontIO.open(url), d = FontDocument(f); d.fileType = Self.native.identifier; d.displayName = url.deletingPathExtension().lastPathComponent; addDocument(d); d.makeWindowControllers(); if display { d.showWindows() }; d.updateChangeCount(.changeDone); if !notes.isEmpty { d.model.say(notes.joined(separator: " ")) }; noteNewRecentDocumentURL(url); done(d, false, nil) } catch { done(nil, false, error) } }
}

final class FontDocument: NSDocument {
    private(set) var model: FontModel
    override init() { model = MainActor.assumeIsolated { FontModel(.starter()) }; super.init(); attach() }
    convenience init(_ f: Font) { self.init(); replace(f) }
    private func attach() { MainActor.assumeIsolated { model.undo = undoManager } }
    private func replace(_ f: Font) { model = MainActor.assumeIsolated { FontModel(f) }; attach() }
    override class var autosavesInPlace: Bool { true }
    override class var readableTypes: [String] { [DocumentController.native.identifier, "public.data"] }
    override class var writableTypes: [String] { [DocumentController.native.identifier] }
    override class func isNativeType(_ t: String) -> Bool { t == DocumentController.native.identifier }
    override func fileNameExtension(forType t: String, saveOperation: NSDocument.SaveOperationType) -> String? { "xtype" }
    override func read(from data: Data, ofType t: String) throws { let f = try Font(data: data); if Thread.isMainThread { replace(f); for w in windowControllers { (w.window?.contentViewController as? NSHostingController<MainView>)?.rootView = MainView(model: model) } } }
    override func data(ofType t: String) throws -> Data { try MainActor.assumeIsolated { model.font }.data() }
    override func makeWindowControllers() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 840), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        let host = NSHostingController(rootView: MainView(model: model)); host.sizingOptions = []; w.contentViewController = host; w.setContentSize(NSSize(width: 1320, height: 840)); w.minSize = NSSize(width: 900, height: 560); w.toolbarStyle = .unified; w.tabbingMode = .preferred; w.center(); let c = NSWindowController(window: w); c.shouldCascadeWindows = true; addWindowController(c) }
}

extension NSDocument { @MainActor static var front: FontModel? { (NSDocumentController.shared.currentDocument as? FontDocument ?? NSApp.orderedDocuments.first as? FontDocument)?.model } }
