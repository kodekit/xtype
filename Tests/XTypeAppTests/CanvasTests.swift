import XCTest
import XTypeCore
@testable import XTypeApp

/// Drives the canvas with real mouse and key events.
@MainActor final class CanvasTests: XCTestCase {
    private var m: FontModel!, c: CanvasView!, w: NSWindow!, u: UndoManager!
    override func setUp() async throws { await MainActor.run {
        var f = XTypeCore.Font.starter(); let i = f.glyphIndex("o")!; f.glyphs[i].layers[0].paths = [Shapes.rect(XTypeCore.Rect(100, 0, 500, 400))]
        let n = f.glyphIndex("n")!; f.glyphs[n].layers[0].paths = [Shapes.ellipse(XTypeCore.Rect(50, 0, 550, 500))]
        m = FontModel(f); u = UndoManager(); u.groupsByEvent = false; m.undo = u; m.open(["a"]); ViewOptions.shared.snap = false
        w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        c = CanvasView(frame: NSRect(x: 0, y: 0, width: 900, height: 700)); c.model = m; c.onTool = { [weak self] in self?.m.tool = $0 }; w.contentView = c; c.fit() } }
    override func tearDown() async throws { await MainActor.run { ViewOptions.shared.snap = true; w.close() } }
    private func step(_ f: () -> Void) { m.undo?.beginUndoGrouping(); f(); m.undo?.endUndoGrouping() }
    private func mouse(_ t: NSEvent.EventType, _ p: Pt, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) -> NSEvent { NSEvent.mouseEvent(with: t, location: c.convert(c.v(p), to: nil), modifierFlags: flags, timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)! }
    private func drag(_ p: [Pt], _ flags: NSEvent.ModifierFlags = []) { step { c.mouseDown(with: mouse(.leftMouseDown, p[0], flags)); for q in p.dropFirst() { c.mouseDragged(with: mouse(.leftMouseDragged, q, flags)) }; c.mouseUp(with: mouse(.leftMouseUp, p.last!, flags)) } }
    private func click(_ x: Double, _ y: Double, _ f: NSEvent.ModifierFlags = []) { drag([Pt(x, y)], f) }
    private func key(_ s: String, _ code: UInt16, _ f: NSEvent.ModifierFlags = []) { step { c.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!) } }
    private var paths: [XTypeCore.Path] { m.layer!.paths }

    func testPenDrawsClosedTriangle() { m.tool = .pen; click(100, 0); click(500, 0); click(300, 600); click(100, 0); XCTAssertEqual(paths.count, 1); XCTAssertTrue(paths[0].closed); XCTAssertEqual(paths[0].nodes.count, 3); XCTAssertEqual(abs(paths[0].area), 120_000, accuracy: 1500); XCTAssertGreaterThan(paths[0].area, 0) }
    func testPenDragMakesCurves() { m.tool = .pen; drag([Pt(100, 100), Pt(150, 200), Pt(100, 300)]); drag([Pt(500, 300), Pt(500, 200), Pt(500, 100)]); click(100, 100); XCTAssertEqual(paths.count, 1); XCTAssertTrue(paths[0].closed); XCTAssertEqual(paths[0].nodes.filter(\.isOff).count, 4); XCTAssertEqual(paths[0].nodes.filter { !$0.isOff }.count, 2) }
    func testPenInsertsNodeOnSegment() { m.open(["o"]); m.tool = .pen; click(300, 0); XCTAssertEqual(paths.count, 1); XCTAssertEqual(paths[0].nodes.count, 5) }
    func testDragNodeAndUndo() { m.open(["o"]); m.tool = .select; drag([Pt(100, 0), Pt(80, -10), Pt(60, -40)]); XCTAssertTrue(paths[0].nodes.contains { $0.pt.dist(Pt(60, -40)) < 2 }); XCTAssertEqual(paths[0].nodes.count, 4); m.undo?.undo(); XCTAssertEqual(paths[0].bounds, XTypeCore.Rect(100, 0, 500, 400)) }
    func testMarqueeMoveAndDelete() { m.open(["o"]); m.tool = .select; drag([Pt(50, -50), Pt(300, 200), Pt(550, 450)]); XCTAssertEqual(m.nodes.count, 4); key(String(UnicodeScalar(NSRightArrowFunctionKey)!), 124, .shift); XCTAssertEqual(paths[0].bounds.x0, 110); key("\u{7F}", 51); XCTAssertTrue(paths.isEmpty) }
    func testDragCurveSegment() { m.open(["n"]); m.tool = .select; let s = paths[0].pieces[0].seg, p = s.at(0.5), b = paths[0].nodes.filter { !$0.isOff }.map(\.pt); drag([p, p + Pt(30, 30)]); XCTAssertNotEqual(paths[0].pieces[0].seg.p1, s.p1); XCTAssertEqual(paths[0].nodes.filter { !$0.isOff }.map(\.pt), b) }
    func testShapeTools() { for (t, n) in [(Tool.rect, 4), (.oval, 12), (.polygon, 6)] { m.open(["a"]); let k = paths.count; m.tool = t; drag([Pt(100, 100), Pt(300, 300), Pt(400, 500)]); XCTAssertEqual(paths.count, k + 1, t.rawValue); XCTAssertEqual(paths.last!.nodes.count, n, t.rawValue); XCTAssertEqual(m.tool, .select) } }
    func testPencilFitsCircle() { m.tool = .pencil; drag((0...90).map { let a = Double($0) * .pi / 45; return Pt(300 + 200 * cos(a), 300 + 200 * sin(a)) }); XCTAssertEqual(paths.count, 1); XCTAssertTrue(paths[0].closed); XCTAssertLessThan(paths[0].nodes.count, 30); XCTAssertEqual(paths[0].area, .pi * 40_000, accuracy: 2500) }
    func testKnifeCutsInTwo() { m.open(["o"]); m.tool = .knife; drag([Pt(50, 200), Pt(300, 200), Pt(550, 200)]); XCTAssertEqual(paths.count, 2); XCTAssertEqual(paths.map { abs($0.area) }.reduce(0, +), 160_000, accuracy: 500) }
    func testKeysTabReturnAndTools() { m.open(["n"]); key("\t", 48); XCTAssertEqual(m.nodes.count, 1); XCTAssertTrue(paths[0].nodes[m.nodes.first!.node].smooth); key("\r", 36); XCTAssertFalse(paths[0].nodes[m.nodes.first!.node].smooth); key("p", 35); XCTAssertEqual(m.tool, .pen); key("v", 9); XCTAssertEqual(m.tool, .select) }
    func testTypingAndKerningInSpacing() { c.spacing = true; m.setText("n"); m.cursor = 0; key("o", 31); XCTAssertEqual(m.line, ["n", "o"]); key(String(UnicodeScalar(NSLeftArrowFunctionKey)!), 123, [.option, .shift]); XCTAssertEqual(m.font.kern("n", "o", master: m.masterID), -10); let width = m.layer!.width; key(String(UnicodeScalar(NSRightArrowFunctionKey)!), 124, .control); XCTAssertEqual(m.layer!.width, width + 1) }
    func testCopyPaste() { m.open(["o"]); c.selectAll(nil); c.copy(nil); m.open(["a"]); step { c.paste(nil) }; XCTAssertEqual(paths.count, 1); XCTAssertEqual(paths[0].bounds, XTypeCore.Rect(100, 0, 500, 400)) }
    func testEveryOverlayDraws() throws { m.open(["n"]); let o = ViewOptions.shared, k: [ReferenceWritableKeyPath<ViewOptions, Bool>] = [\.comb, \.tension, \.masters, \.coords, \.hints, \.pixels, \.order], old = k.map { o[keyPath: $0] }; defer { for (a, b) in zip(k, old) { o[keyPath: a] = b } }; m.step0 { $0.hints = [Hint(.hstem, 0, 60)]; $0.guides = [Guide(x: 0, y: 200, angle: 30)]; $0.anchors = [Anchor("top", 300, 500)]; $0.paths[0].stroke = nil }
        for p in k { o[keyPath: p] = true }; let r = try XCTUnwrap(c.bitmapImageRepForCachingDisplay(in: c.bounds)); c.cacheDisplay(in: c.bounds, to: r); var seen = Set<Int>(); for x in stride(from: 0, to: r.pixelsWide, by: 9) { for y in stride(from: 0, to: r.pixelsHigh, by: 9) { if let q = r.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) { seen.insert(Int(q.redComponent * 20) * 441 + Int(q.greenComponent * 20) * 21 + Int(q.blueComponent * 20)) } } }; XCTAssertGreaterThan(seen.count, 6) }
}
private extension FontModel { func step0(_ f: @escaping (inout XTypeCore.Layer) -> Void) { undo?.beginUndoGrouping(); editLayer("Setup", f); undo?.endUndoGrouping() } }
