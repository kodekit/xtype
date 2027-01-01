import AppKit
import SwiftUI
import XTypeCore

/// Draws only the visible cells, so fonts with tens of thousands of glyphs scroll smoothly.
final class GlyphGridView: NSView {
    var model: FontModel!, glyphs: [Glyph] = [], cell: CGFloat = 92; private var anchor: Int?, seen = -1, typed = "", typedAt = Date.distantPast
    override var isFlipped: Bool { true }; override var acceptsFirstResponder: Bool { true }
    private var cols: Int { max(1, Int((bounds.width - 16) / cell)) }; private var w: CGFloat { (bounds.width - 16) / CGFloat(cols) }; private var h: CGFloat { cell + 20 }
    private func rect(_ i: Int) -> NSRect { NSRect(x: 8 + CGFloat(i % cols) * w, y: 8 + CGFloat(i / cols) * h, width: w, height: h) }
    private func hit(_ e: NSEvent) -> Int? { let p = convert(e.locationInWindow, from: nil), c = Int((p.x - 8) / w), r = Int((p.y - 8) / h), i = r * cols + c; return p.x >= 8 && c < cols && p.y >= 8 && glyphs.indices.contains(i) ? i : nil }
    func refresh() { resize(); needsDisplay = true }
    private func resize() { let rows = (glyphs.count + cols - 1) / cols, H = max(enclosingScrollView?.contentSize.height ?? 0, CGFloat(rows) * h + 16); if abs(frame.height - H) > 0.5 { setFrameSize(NSSize(width: frame.width, height: H)) } }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); let rows = (glyphs.count + cols - 1) / cols, H = max(enclosingScrollView?.contentSize.height ?? 0, CGFloat(rows) * h + 16); if abs(s.height - H) > 0.5 { super.setFrameSize(NSSize(width: s.width, height: H)) } }
    static let tags: [NSColor] = [.systemRed, .systemOrange, .systemBrown, .systemYellow, .systemGreen, .systemMint, .systemTeal, .systemBlue, .systemIndigo, .systemPurple, .systemPink, .systemGray]
    override func draw(_ dirty: NSRect) {
        NSColor.textBackgroundColor.setFill(); dirty.fill(); guard !glyphs.isEmpty, let ctx = NSGraphicsContext.current?.cgContext, let m = model.master else { return }
        let r0 = max(0, Int((dirty.minY - 8) / h)), r1 = Int((dirty.maxY - 8) / h); let top = max(m.ascender, m.capHeight) * 1.12, bot = min(m.descender, 0) * 1.12, s = (cell - 16) / (top - bot); let para = NSMutableParagraphStyle(); para.alignment = .center; para.lineBreakMode = .byTruncatingMiddle
        for i in r0 * cols..<min(glyphs.count, (r1 + 1) * cols) {
            let g = glyphs[i], r = rect(i).insetBy(dx: 3, dy: 3), on = model.picked.contains(g.name), box = NSRect(x: r.minX, y: r.minY, width: r.width, height: cell - 6)
            (on ? NSColor.selectedContentBackgroundColor : NSColor.quaternarySystemFill).setFill(); NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7).fill()
            if let c = g.color, Self.tags.indices.contains(c) { Self.tags[c].setFill(); NSBezierPath(roundedRect: NSRect(x: r.minX + 6, y: r.maxY - 3, width: r.width - 12, height: 2), xRadius: 1, yRadius: 1).fill() }
            let (p, adv) = model.thumb(g.name); let empty = p.isEmpty
            if empty, let u = g.unicodes.first, let sc = Unicode.Scalar(u), u > 32, !(0x300...0x36F).contains(u) { // placeholder until the glyph is drawn
                let a = NSAttributedString(string: String(Character(sc)), attributes: [.font: NSFont.systemFont(ofSize: cell * 0.42, weight: .light), .foregroundColor: on ? NSColor.white.withAlphaComponent(0.5) : NSColor.quaternaryLabelColor]), z = a.size(); a.draw(at: NSPoint(x: box.midX - z.width / 2, y: box.midY - z.height / 2))
            } else { ctx.saveGState(); ctx.clip(to: box); let fit = min(s, (box.width - 8) / max(1, p.boundingBoxOfPath.isNull ? 1 : p.boundingBoxOfPath.width)); let x = adv > 0 ? box.midX - adv * fit / 2 : box.midX - p.boundingBoxOfPath.midX * fit; ctx.translateBy(x: x, y: box.minY + 5 + top * s); ctx.scaleBy(x: fit, y: -fit); ctx.addPath(p); ctx.setFillColor((on ? NSColor.white : g.export ? NSColor.labelColor : NSColor.tertiaryLabelColor).cgColor); ctx.fillPath(); ctx.restoreGState() }
            (g.name as NSString).draw(in: NSRect(x: r.minX + 4, y: r.maxY - 18, width: r.width - 8, height: 14), withAttributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: on ? NSColor.white : NSColor.secondaryLabelColor, .paragraphStyle: para])
        }
    }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self); guard let i = hit(e) else { model.picked = []; needsDisplay = true; return }; let n = glyphs[i].name
        if e.clickCount == 2 { model.open([n]); return }
        if e.modifierFlags.contains(.command) { if model.picked.contains(n) { model.picked.remove(n) } else { model.picked.insert(n) }; anchor = i } else if e.modifierFlags.contains(.shift), let a = anchor { model.picked.formUnion(glyphs[min(a, i)...max(a, i)].map(\.name)) } else { model.picked = [n]; anchor = i }; needsDisplay = true }
    override func mouseDragged(with e: NSEvent) { guard let a = anchor, let i = hit(e), glyphs.indices.contains(a) else { return }; model.picked = Set(glyphs[min(a, i)...max(a, i)].map(\.name)); autoscroll(with: e); needsDisplay = true }
    override func rightMouseDown(with e: NSEvent) { if let i = hit(e), !model.picked.contains(glyphs[i].name) { model.picked = [glyphs[i].name]; anchor = i; needsDisplay = true }; super.rightMouseDown(with: e) }
    override func menu(for event: NSEvent) -> NSMenu? { Menus.glyphContext() }
    override func selectAll(_ sender: Any?) { model.picked = Set(glyphs.map(\.name)); needsDisplay = true }
    @objc func copy(_ sender: Any?) { Actions.copyGlyphs(model) }
    @objc func paste(_ sender: Any?) { Actions.pasteGlyphs(model) }
    @objc func delete(_ sender: Any?) { Actions.deleteGlyphs(model) }
    override func keyDown(with e: NSEvent) {
        let cur = anchor ?? glyphs.firstIndex { model.picked.contains($0.name) } ?? 0; var n = cur
        switch e.keyCode { case 123: n -= 1; case 124: n += 1; case 125: n += cols; case 126: n -= cols; case 36, 76: model.open(glyphs.map(\.name).filter(model.picked.contains)); return; case 51, 117: Actions.deleteGlyphs(model); return
        default: // type to find
            guard let c = e.characters, !c.isEmpty, e.modifierFlags.intersection([.command, .control]).isEmpty, c.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 }) else { super.keyDown(with: e); return }
            typed = Date().timeIntervalSince(typedAt) < 0.8 ? typed + c : c; typedAt = Date(); let one = typed.unicodeScalars.count == 1 ? typed.unicodeScalars.first!.value : 0; if let i = glyphs.firstIndex(where: { $0.unicodes.contains(one) }) ?? glyphs.firstIndex(where: { $0.name.hasPrefix(typed) }) { n = i } else { return } }
        guard glyphs.indices.contains(n) else { return }; if e.modifierFlags.contains(.shift) { model.picked.insert(glyphs[n].name) } else { model.picked = [glyphs[n].name] }; anchor = n; scrollToVisible(rect(n)); needsDisplay = true }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .grid }
    override func accessibilityLabel() -> String? { "Glyphs" }
    override func accessibilityValue() -> Any? { "\(glyphs.count) glyphs, selected: " + (model.picked.isEmpty ? "none" : model.picked.sorted().prefix(10).joined(separator: ", ")) }
}
struct GlyphGrid: NSViewRepresentable {
    let model: FontModel; let glyphs: [Glyph]; let cell: CGFloat; let picked: Set<String>; let revision: Int
    func makeNSView(context: Context) -> NSScrollView { let s = NSScrollView(), g = GlyphGridView(); g.model = model; g.autoresizingMask = [.width]; s.documentView = g; s.hasVerticalScroller = true; s.drawsBackground = true; s.backgroundColor = .textBackgroundColor; DispatchQueue.main.async { g.window?.makeFirstResponder(g) }; return s }
    func updateNSView(_ s: NSScrollView, context: Context) { guard let g = s.documentView as? GlyphGridView else { return }; g.glyphs = glyphs; g.cell = cell; g.refresh() }
}
