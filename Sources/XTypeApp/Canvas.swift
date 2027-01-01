import AppKit
import SwiftUI
import XTypeCore

/// The drawing canvas: outlines, tools, overlays and the surrounding text line.
final class CanvasView: NSView {
    var model: FontModel!, spacing = false
    private let opt = ViewOptions.shared
    private(set) var scale: CGFloat = 1; private var origin = CGPoint(x: 100, y: 200)
    private enum Drag { case none, pan(CGPoint), marquee(Pt, Pt, Set<Ref>), move(Pt, Layer, Ref?), handle(Pt, Layer, Ref), segment(Layer, Int, Int, Double, Pt), anchor(Pt, Layer), comp(Pt, Layer), guide(Int, Layer), shape(Pt, Pt), penHandle(Int, Int), pencil([Pt]), knife(Pt, Pt), measure(Pt, Pt), corner(Pt, Layer, Ref), width(Pt, Layer, Ref), side(Bool, Pt, Font, Double), zoomBox(Pt, Pt) }
    private var drag = Drag.none, dragged = false, spaceDown = false, mouse = Pt.zero, snapX: Double?, snapY: Double?, penPath: Int?, measured: (Pt, Pt)?
    private var lintCache: ([Path], String, [Issue]) = ([], "", [])
    var onTool: ((Tool) -> Void)?

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseMoved, .cursorUpdate, .inVisibleRect], owner: self)); window?.makeFirstResponder(self); DispatchQueue.main.async { [weak self] in self?.fit() } }
    private func v(_ p: Pt) -> CGPoint { CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale) }
    private func g(_ p: CGPoint) -> Pt { Pt(Double((p.x - origin.x) / scale), Double((p.y - origin.y) / scale)) }
    private func at(_ e: NSEvent) -> Pt { g(convert(e.locationInWindow, from: nil)) }
    private var tol: Double { Double(7 / scale) }
    private var tool: Tool { spaceDown ? .hand : spacing ? .text : model.tool }

    // MARK: Zoom
    func fit() {
        guard let m = model.master, bounds.width > 50 else { return }; let top = max(m.ascender, m.capHeight) + 60, bot = m.descender - 60; var x0 = 0.0, x1 = model.layer?.width ?? 600
        if spacing { let p = positions(); x0 = p.map(\.x).min() ?? 0; x1 = zip(p, model.line.indices).map { $0.0.x + ($0.1 < model.line.count && model.line[$0.1] != "\n" ? model.shape($0.1).1 : 0) }.max() ?? 600 }
        let s = min((bounds.width - 80) / CGFloat(max(x1 - x0, 100) + (spacing ? 0 : 160)), (bounds.height - 40) / CGFloat(top - bot)); scale = max(0.02, min(s, 40)); origin = CGPoint(x: bounds.midX - CGFloat((x0 + x1) / 2) * scale, y: bounds.midY - CGFloat((top + bot) / 2) * scale); needsDisplay = true }
    func zoom(_ k: CGFloat, at p: CGPoint? = nil) { let c = p ?? CGPoint(x: bounds.midX, y: bounds.midY), q = g(c); scale = max(0.02, min(100, scale * k)); origin = CGPoint(x: c.x - q.x * scale, y: c.y - q.y * scale); needsDisplay = true }
    override func scrollWheel(with e: NSEvent) { if e.modifierFlags.contains(.command) || e.modifierFlags.contains(.option) { zoom(1 + e.scrollingDeltaY * 0.01, at: convert(e.locationInWindow, from: nil)) } else { let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 12; origin.x += e.scrollingDeltaX * k; origin.y -= e.scrollingDeltaY * k; needsDisplay = true } }
    override func magnify(with e: NSEvent) { zoom(1 + e.magnification, at: convert(e.locationInWindow, from: nil)) }
    override func smartMagnify(with e: NSEvent) { fit() }

    // MARK: Text line
    /// Origins of all glyphs in the line, relative to the current glyph.
    private func positions() -> [Pt] {
        var out: [Pt] = [], x = 0.0, y = 0.0; let m = model.master, lead = ((m?.ascender ?? 750) - (m?.descender ?? -250)) * 1.15; var prev: String?
        for (i, n) in model.line.enumerated() { if n == "\n" { out.append(Pt(x, y)); x = 0; y -= lead; prev = nil; continue }; if let p = prev { x += model.font.kern(p, n, master: model.masterID) ?? 0 }; out.append(Pt(x, y)); x += model.shape(i).1; prev = n }
        guard out.indices.contains(model.cursor) else { return out }; let o = out[model.cursor]; return out.map { $0 - o } }

    // MARK: Drawing
    private struct Theme { var back: NSColor, ink: NSColor, line: NSColor }
    private var theme: Theme { switch opt.paper { case .system: return Theme(back: .textBackgroundColor, ink: .labelColor, line: .separatorColor); case .warm: return Theme(back: NSColor(srgbRed: 0.975, green: 0.955, blue: 0.915, alpha: 1), ink: NSColor(srgbRed: 0.13, green: 0.12, blue: 0.11, alpha: 1), line: NSColor(srgbRed: 0.6, green: 0.55, blue: 0.48, alpha: 0.45)); case .dim: return Theme(back: NSColor(srgbRed: 0.17, green: 0.175, blue: 0.19, alpha: 1), ink: NSColor(srgbRed: 0.86, green: 0.86, blue: 0.84, alpha: 1), line: NSColor(white: 1, alpha: 0.16)) } }
    override func draw(_ dirty: NSRect) {
        let th = theme; th.back.setFill(); bounds.fill(); guard let c = NSGraphicsContext.current?.cgContext, let m = model.master else { return }
        let ps = positions(), cur = model.cursor
        func space(_ p: Pt, _ f: () -> Void) { c.saveGState(); c.translateBy(x: origin.x + p.x * scale, y: origin.y + p.y * scale); c.scaleBy(x: scale, y: scale); f(); c.restoreGState() }
        // neighbours
        for (i, p) in ps.enumerated() where (i != cur || spacing) && model.line[i] != "\n" { space(p) { c.addPath(model.shape(i).0); c.setFillColor(th.ink.withAlphaComponent(spacing ? 1 : 0.28).cgColor); c.fillPath() } }
        guard let l = model.layer, model.glyphName != nil else { hint("Type or double-click a glyph to start", th); return }
        if spacing { drawSpacing(c, ps, th); return }
        if opt.metrics { metrics(c, m, l, th) }
        if opt.pixels { pixels(c, l, th) }
        if let r = l.image { if let im = NSImage(contentsOfFile: r.path), let cg = im.cgImage(forProposedRect: nil, context: nil, hints: nil), r.m.count == 6 { space(.zero) { c.concatenate(CGAffineTransform(a: r.m[0], b: r.m[1], c: r.m[2], d: r.m[3], tx: r.m[4], ty: r.m[5])); c.setAlpha(r.alpha); c.draw(cg, in: CGRect(x: 0, y: 0, width: im.size.width, height: im.size.height)) } } }
        if opt.background, !l.background.isEmpty { space(.zero) { c.addPath(cgPath(PathOps.expandLive(l.background))); c.setStrokeColor(NSColor.systemOrange.withAlphaComponent(0.8).cgColor); c.setLineWidth(1 / scale); c.strokePath() } }
        if opt.masters, let gl = model.glyph { for o in gl.layers where o.id != l.id && o.kind != .backup { space(.zero) { c.addPath(cgPath(model.font.flatten(o, at: model.font.location(ofMaster: o.master), expand: true))); c.setStrokeColor(NSColor.systemPurple.withAlphaComponent(0.35).cgColor); c.setLineWidth(1 / scale); c.strokePath() } } }
        // fill
        let al = model.font.aligned(l, at: model.at); var q = l; q.components = []; let colored = l.paths.contains { $0.fill != nil || $0.gradient != nil } && !model.font.palettes.isEmpty
        if opt.fill { space(.zero) {
            if colored { for p in l.paths { c.addPath(cgPath(PathOps.expandLive([p]))); let col = p.fill.flatMap { model.font.palettes[0].indices.contains($0) ? model.font.palettes[0][$0] : nil }
                if let gr = p.gradient, let cg = gradient(gr) { c.saveGState(); c.clip(); let a = Pt(gr.x0, gr.y0), b = Pt(gr.x1, gr.y1); if gr.kind == .linear { c.drawLinearGradient(cg, start: a.cg, end: b.cg, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) } else { c.drawRadialGradient(cg, startCenter: a.cg, startRadius: 0, endCenter: a.cg, endRadius: a.dist(b), options: .drawsAfterEndLocation) }; c.restoreGState() } else { c.setFillColor((col.map(nsColor) ?? th.ink).cgColor); c.fillPath() } } }
            else { c.addPath(cgPath(model.font.flatten(q, at: model.at, expand: true))); c.setFillColor(th.ink.withAlphaComponent(0.18).cgColor); c.fillPath() } } }
        for (i, co) in al.components.enumerated() { var one = l; one.paths = []; var k = co; k.autoAlign = false; one.components = [k]; space(.zero) { c.addPath(cgPath(model.font.flatten(one, at: model.at, expand: true))); c.setFillColor((model.comps.contains(i) ? NSColor.controlAccentColor.withAlphaComponent(0.5) : NSColor.systemTeal.withAlphaComponent(0.38)).cgColor); c.fillPath() } }
        space(.zero) { c.addPath(cgPath(l.paths)); c.setStrokeColor(th.ink.cgColor); c.setLineWidth(1.25 / scale); c.strokePath() }
        if opt.hints { for h in l.hints.isEmpty ? StemFinder.psHints(model.font.flatten(q, at: model.at, expand: true), zones: m.zones, upm: model.font.upm) : l.hints { NSColor.systemBlue.withAlphaComponent(0.14).setFill(); if h.kind == .vstem { NSRect(x: v(Pt(h.pos, 0)).x, y: 0, width: h.width * scale, height: bounds.height).fill() } else { let a = h.width < 0 ? h.pos - 8 : h.pos, w = h.width < 0 ? 8 : h.width; NSRect(x: 0, y: v(Pt(0, a)).y, width: bounds.width, height: w * scale).fill() } } }
        if opt.comb { comb(c, l) }
        if opt.nodes { drawNodes(c, l, th) }
        for (i, a) in l.anchors.enumerated() { let p = v(a.pt), on = model.anchors.contains(i); (on ? NSColor.controlAccentColor : NSColor.systemRed).setFill(); let d = NSBezierPath(); d.move(to: CGPoint(x: p.x, y: p.y + 5)); d.line(to: CGPoint(x: p.x + 5, y: p.y)); d.line(to: CGPoint(x: p.x, y: p.y - 5)); d.line(to: CGPoint(x: p.x - 5, y: p.y)); d.close(); d.fill(); label(a.name, CGPoint(x: p.x + 8, y: p.y - 6), on ? .controlAccentColor : .systemRed) }
        for a in l.annotations { label(a.text, v(Pt(a.x, a.y)), .systemIndigo, size: 12) }
        if opt.lint { if lintCache.0 != l.paths || lintCache.1 != l.master { lintCache = (l.paths, l.master, Lint.outline(l.paths, master: m, upm: model.font.upm, grid: model.font.grid).filter { $0.check != "fractional" }) }; for i in lintCache.2 { if let p = i.at { arrow(v(p), i.severity == .info ? .systemYellow : .systemRed) } }; let near = lintCache.2.filter { $0.at.map { $0.dist(mouse) < tol * 2 } ?? false }.prefix(3); for (k, n) in near.enumerated() { tag(n.message, CGPoint(x: v(n.at!).x + 16, y: v(n.at!).y + 18 + CGFloat(k) * 20)) } }
        overlay(c, l, th)
    }
    private func nsColor(_ c: RGBA) -> NSColor { NSColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: CGFloat(c.a) / 255) }
    private func gradient(_ g: Gradient) -> CGGradient? { let p = model.font.palettes[0]; return CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: g.stops.map { (p.indices.contains($0.color) ? nsColor(p[$0.color]) : .black).cgColor } as CFArray, locations: g.stops.map { CGFloat($0.offset) }) }
    private func stroke(_ a: CGPoint, _ b: CGPoint, _ c: NSColor, _ w: CGFloat = 1, dash: [CGFloat] = []) { let p = NSBezierPath(); p.move(to: a); p.line(to: b); p.lineWidth = w; if !dash.isEmpty { p.setLineDash(dash, count: dash.count, phase: 0) }; c.setStroke(); p.stroke() }
    private func label(_ s: String, _ p: CGPoint, _ c: NSColor, size: CGFloat = 10) { (s as NSString).draw(at: p, withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular), .foregroundColor: c]) }
    private func tag(_ s: String, _ p: CGPoint) { let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor]), z = a.size(), r = NSRect(x: min(p.x, bounds.maxX - z.width - 14), y: p.y, width: z.width + 12, height: z.height + 6); NSColor.windowBackgroundColor.setFill(); let b = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5); b.fill(); NSColor.separatorColor.setStroke(); b.stroke(); a.draw(at: NSPoint(x: r.minX + 6, y: r.minY + 3)) }
    private func hint(_ s: String, _ t: Theme) { let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: t.ink.withAlphaComponent(0.55)]), z = a.size(); a.draw(at: NSPoint(x: bounds.midX - z.width / 2, y: bounds.midY)) }
    private func arrow(_ p: CGPoint, _ c: NSColor) { let b = NSBezierPath(); b.move(to: CGPoint(x: p.x + 4, y: p.y + 4)); b.line(to: CGPoint(x: p.x + 14, y: p.y + 9)); b.line(to: CGPoint(x: p.x + 9, y: p.y + 14)); b.close(); c.setFill(); b.fill(); b.move(to: CGPoint(x: p.x + 11, y: p.y + 11)); b.line(to: CGPoint(x: p.x + 19, y: p.y + 19)); b.lineWidth = 2; c.setStroke(); b.stroke() }
    private func metrics(_ c: CGContext, _ m: Master, _ l: Layer, _ t: Theme) {
        if opt.grid, scale > 6 { let st = max(1, model.font.grid), a = g(.zero), b = g(CGPoint(x: bounds.maxX, y: bounds.maxY)); let p = NSBezierPath(); for x in stride(from: (a.x / st).rounded(.down) * st, through: b.x, by: st) { let q = v(Pt(x, 0)).x; p.move(to: CGPoint(x: q, y: 0)); p.line(to: CGPoint(x: q, y: bounds.maxY)) }; for y in stride(from: (a.y / st).rounded(.down) * st, through: b.y, by: st) { let q = v(Pt(0, y)).y; p.move(to: CGPoint(x: 0, y: q)); p.line(to: CGPoint(x: bounds.maxX, y: q)) }; p.lineWidth = 0.5; t.line.withAlphaComponent(0.25).setStroke(); p.stroke() }
        for z in m.zones { NSColor.systemYellow.withAlphaComponent(0.13).setFill(); let a = v(Pt(0, z.pos)).y, b = v(Pt(0, z.pos + z.size)).y; NSRect(x: 0, y: min(a, b), width: bounds.width, height: abs(b - a)).fill() }
        let sl = CGFloat(tan(-m.italicAngle * .pi / 180))
        for (n, y) in [("Ascender", m.ascender), ("Cap height", m.capHeight), ("x-height", m.xHeight), ("Baseline", 0), ("Descender", m.descender)] { let q = v(Pt(0, y)).y; stroke(CGPoint(x: 0, y: q), CGPoint(x: bounds.maxX, y: q), y == 0 ? t.ink.withAlphaComponent(0.45) : t.line); let x = bounds.maxX - 62; label(n, CGPoint(x: x, y: q + 2), t.ink.withAlphaComponent(0.5), size: 9); label(num(y), CGPoint(x: x, y: q - 12), t.ink.withAlphaComponent(0.35), size: 9) }
        for x in [0, l.width] { let p = v(Pt(x, 0)); stroke(CGPoint(x: p.x + sl * (0 - p.y), y: 0), CGPoint(x: p.x + sl * (bounds.maxY - p.y), y: bounds.maxY), t.ink.withAlphaComponent(0.45)) }
        for (i, gd) in (m.guides.map { (-1, $0) } + l.guides.enumerated().map { ($0, $1) }) { let p = v(Pt(gd.x, gd.y)), r = gd.angle * .pi / 180, d = CGPoint(x: cos(r) * 9000, y: sin(r) * 9000); let on = i >= 0 && model.guide == i; stroke(CGPoint(x: p.x - d.x, y: p.y - d.y), CGPoint(x: p.x + d.x, y: p.y + d.y), on ? .controlAccentColor : i < 0 ? NSColor.systemRed.withAlphaComponent(0.5) : NSColor.systemBlue.withAlphaComponent(0.6)); if i >= 0 { let b = NSBezierPath(ovalIn: NSRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)); (on ? NSColor.controlAccentColor : NSColor.systemBlue).setFill(); b.fill() } }
        if let sb = model.font.sidebearings(l, at: model.at) { let y = v(Pt(0, m.descender)).y - 26; label("LSB \(num(sb.left))", CGPoint(x: v(.zero).x + 4, y: y), t.ink.withAlphaComponent(0.6)); let r = "RSB \(num(sb.right))"; let w = (r as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)]).width; label(r, CGPoint(x: max(v(.zero).x + 64, v(Pt(l.width, 0)).x - w - 4), y: y), t.ink.withAlphaComponent(0.6)) }
    }
    /// What the outline looks like as grey pixels at a text size.
    private func pixels(_ c: CGContext, _ l: Layer, _ t: Theme) {
        let px = model.font.upm / Double(opt.ppem), m = model.master!, x0 = Int((-px / px).rounded(.down)) - 1, x1 = Int((l.width / px).rounded(.up)) + 2, y0 = Int((m.descender / px).rounded(.down)) - 1, y1 = Int((max(m.ascender, m.capHeight) / px).rounded(.up)) + 2, w = x1 - x0, h = y1 - y0
        guard w > 0, h > 0, w < 4000, h < 4000, let b = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        b.setFillColor(gray: 0, alpha: 1); b.fill(CGRect(x: 0, y: 0, width: w, height: h)); b.scaleBy(x: 1 / px, y: 1 / px); b.translateBy(x: -Double(x0) * px, y: -Double(y0) * px); b.addPath(cgPath(model.font.flatten(l, at: model.at, expand: true))); b.setFillColor(gray: 1, alpha: 1); b.fillPath(); guard let d = b.data else { return }; let u = d.assumingMemoryBound(to: UInt8.self), s = px * scale
        for y in 0..<h { for x in 0..<w { let a = CGFloat(u[(h - 1 - y) * b.bytesPerRow + x]) / 255; if a > 0.01 { t.ink.withAlphaComponent(a * 0.45).setFill(); let p = v(Pt(Double(x + x0) * px, Double(y + y0) * px)); NSRect(x: p.x, y: p.y, width: s, height: s).insetBy(dx: 0.5, dy: 0.5).fill() } } } }
    /// Curvature comb: long teeth mean tight curves; steps between teeth are visible bumps.
    private func comb(_ c: CGContext, _ l: Layer) { let k = 9000.0 * model.font.upm / 1000
        for p in l.paths { for s in p.segs where !s.isLine { let e = NSBezierPath(); var prev: CGPoint?; for i in 0...24 { let t = Double(i) / 24, a = s.at(t), n = s.tangent(t).left, d = -max(-180, min(180, s.curvature(t) * k)), q = v(a + n * d); let z = NSBezierPath(); z.move(to: v(a)); z.line(to: q); z.lineWidth = 0.5; NSColor.systemPink.withAlphaComponent(0.35).setStroke(); z.stroke(); if prev == nil { e.move(to: q) } else { e.line(to: q) }; prev = q }; e.lineWidth = 1; NSColor.systemPink.setStroke(); e.stroke() } } }
    private func drawNodes(_ c: CGContext, _ l: Layer, _ t: Theme) {
        let acc = NSColor.controlAccentColor
        for (pi, p) in l.paths.enumerated() {
            for q in p.pieces where !q.offs.isEmpty { let a = v(q.seg.start), b = v(q.seg.end); if q.seg.n == 4 { stroke(a, v(q.seg.p1), t.ink.withAlphaComponent(0.4)); stroke(b, v(q.seg.p2), t.ink.withAlphaComponent(0.4)); if opt.tension, let (x, y) = PathOps.tension(q.seg) { stroke(v(q.seg.p1), v(q.seg.p2), NSColor.systemGreen.withAlphaComponent(0.7)); label(String(format: "%.0f / %.0f", x * 100, y * 100), v(q.seg.p1.lerp(q.seg.p2, 0.5)), .systemGreen, size: 9) } } else { stroke(a, v(q.seg.p1), t.ink.withAlphaComponent(0.4)); stroke(b, v(q.seg.p1), t.ink.withAlphaComponent(0.4)) } }
            for (ni, n) in p.nodes.enumerated() { let q = v(n.pt), on = model.nodes.contains(Ref(path: pi, node: ni)), r: CGFloat = n.isOff ? 3 : on ? 4.5 : 3.75, box = NSRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r), col: NSColor = n.isOff ? .systemGray : n.smooth ? .systemGreen : .systemBlue; let b = n.isOff || n.smooth ? NSBezierPath(ovalIn: box) : NSBezierPath(rect: box); (on ? acc : theme.back).setFill(); b.fill(); b.lineWidth = 1.5; (on ? acc : col).setStroke(); b.stroke()
                if ni == 0, p.closed, p.nodes.count > 1 { let d = (p.pieces.first?.seg.tangent(0) ?? Pt(1, 0)), a = CGPoint(x: q.x + d.x * 15, y: q.y + d.y * 15); stroke(CGPoint(x: q.x + d.x * 6, y: q.y + d.y * 6), a, .systemBlue, 1.5); let nrm = CGPoint(x: -d.y * 3, y: d.x * 3), base = CGPoint(x: a.x - d.x * 4, y: a.y - d.y * 4), tip = NSBezierPath(); tip.move(to: a); tip.line(to: CGPoint(x: base.x + nrm.x, y: base.y + nrm.y)); tip.line(to: CGPoint(x: base.x - nrm.x, y: base.y - nrm.y)); tip.close(); NSColor.systemBlue.setFill(); tip.fill(); if opt.order { label("\(pi + 1)", CGPoint(x: q.x - 16, y: q.y - 16), .systemBlue, size: 12) } }
                if n.radius > 0 { b.lineWidth = 1; NSBezierPath(ovalIn: box.insetBy(dx: -4, dy: -4)).stroke() }; if opt.coords || (on && model.nodes.count <= 4) { label("\(num(n.x)), \(num(n.y))", CGPoint(x: q.x + 7, y: q.y + 5), t.ink.withAlphaComponent(0.75)) } } } }
    private func overlay(_ c: CGContext, _ l: Layer, _ t: Theme) {
        let acc = NSColor.controlAccentColor
        if let x = snapX { stroke(CGPoint(x: v(Pt(x, 0)).x, y: 0), CGPoint(x: v(Pt(x, 0)).x, y: bounds.maxY), .systemPink, 0.5) }; if let y = snapY { stroke(CGPoint(x: 0, y: v(Pt(0, y)).y), CGPoint(x: bounds.maxX, y: v(Pt(0, y)).y), .systemPink, 0.5) }
        switch drag {
        case .marquee(let a, let b, _), .zoomBox(let a, let b): let r = box(a, b); acc.withAlphaComponent(0.12).setFill(); r.fill(); acc.setStroke(); NSBezierPath(rect: r).stroke()
        case .shape(let a, let b): let p = newShape(a, b); c.saveGState(); c.translateBy(x: origin.x, y: origin.y); c.scaleBy(x: scale, y: scale); c.addPath(cgPath([p])); c.setStrokeColor(acc.cgColor); c.setLineWidth(1.5 / scale); c.strokePath(); c.restoreGState(); let z = p.bounds; tag("\(num(z.width)) × \(num(z.height))", CGPoint(x: v(b).x + 12, y: v(b).y - 24))
        case .pencil(let p): let b = NSBezierPath(); for (i, q) in p.enumerated() { i == 0 ? b.move(to: v(q)) : b.line(to: v(q)) }; acc.setStroke(); b.lineWidth = 1.5; b.stroke()
        case .knife(let a, let b): stroke(v(a), v(b), .systemRed, 1.5, dash: [5, 3])
        case .measure(let a, let b): measure(l, a, b); default: if let (a, b) = measured, tool == .measure { measure(l, a, b) }
        }
        if tool == .pen || tool == .brush, let k = penPath, l.paths.indices.contains(k), let n = l.paths[k].nodes.last(where: { !$0.isOff }), case .none = drag { stroke(v(n.pt), v(mouse), acc.withAlphaComponent(0.5), 1, dash: [4, 3]) }
        if model.nodes.count > 1, tool == .select { let b = selBounds(l); if b.width > 0 || b.height > 0 { let r = box(Pt(b.x0, b.y0), Pt(b.x1, b.y1)).insetBy(dx: -10, dy: -10); let p = NSBezierPath(rect: r); p.setLineDash([3, 3], count: 2, phase: 0); acc.withAlphaComponent(0.5).setStroke(); p.stroke(); label("\(num(b.width)) × \(num(b.height))", CGPoint(x: r.minX, y: r.maxY + 3), acc) } }
    }
    private func measure(_ l: Layer, _ a: Pt, _ b: Pt) { stroke(v(a), v(b), .systemIndigo, 1); let s = Seg(a, b), d = b - a, L = max(d.dot(d), 1e-9); var ts = model.font.flatten(l, at: model.at, expand: true).flatMap { $0.segs.flatMap { q in intersections(q, s).map { q.at($0.0) } } }.map { ($0 - a).dot(d) / L }.sorted(); ts = ts.reduce(into: []) { a, v in if a.isEmpty || v - a[a.count - 1] > 1e-4 { a.append(v) } }; for (x, y) in zip(ts, ts.dropFirst()) { let p = a + d * ((x + y) / 2); tag(num(((y - x) * d.length * 10).rounded() / 10), CGPoint(x: v(p).x, y: v(p).y + 4)) }; for x in ts { let p = v(a + d * x); NSColor.systemIndigo.setFill(); NSBezierPath(ovalIn: NSRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)).fill() }; tag("\(num((d.length * 10).rounded() / 10)), \(num((atan2(d.y, d.x) * 1800 / .pi).rounded() / 10))°", CGPoint(x: v(b).x + 12, y: v(b).y + 8)) }
    private func box(_ a: Pt, _ b: Pt) -> NSRect { let p = v(a), q = v(b); return NSRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(p.x - q.x), height: abs(p.y - q.y)) }
    private func selBounds(_ l: Layer) -> Rect { model.nodes.reduce(Rect.null) { var r = $0; r.add(l.paths[$1.path].nodes[$1.node].pt); return r } }
    private func drawSpacing(_ c: CGContext, _ ps: [Pt], _ t: Theme) {
        guard let m = model.master else { return }; let lo = m.descender, hi = max(m.ascender, m.capHeight)
        for (i, p) in ps.enumerated() where model.line[i] != "\n" { let n = model.line[i], w = model.shape(i).1, on = i == model.cursor, x = v(p).x, y = v(Pt(0, p.y + lo)).y
            stroke(CGPoint(x: x, y: y), CGPoint(x: x, y: v(Pt(0, p.y + hi)).y), on ? .controlAccentColor : t.line)
            if on { stroke(CGPoint(x: x + w * scale, y: y), CGPoint(x: x + w * scale, y: v(Pt(0, p.y + hi)).y), .controlAccentColor) }
            if let k = model.font.glyph(n).flatMap({ model.font.kern(i > 0 ? model.line[i - 1] : "", $0.name, master: model.masterID) }), k != 0, i > 0 { let r = NSRect(x: min(x, x - k * scale), y: y, width: abs(k) * scale, height: (hi - lo) * scale); (k < 0 ? NSColor.systemBlue : NSColor.systemOrange).withAlphaComponent(0.16).setFill(); r.fill(); label(num(k), CGPoint(x: x - 8, y: y - 30), k < 0 ? .systemBlue : .systemOrange) }
            if w * scale > 26, let g = model.font.glyph(n), let l = g.layer(model.masterID), let s = model.font.sidebearings(l, at: model.at) { label(num(s.left), CGPoint(x: x + 2, y: y - 14), t.ink.withAlphaComponent(on ? 0.9 : 0.45), size: 9); let r = num(s.right) as NSString, z = r.size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)]).width; label(r as String, CGPoint(x: x + w * scale - z - 2, y: y - 14), t.ink.withAlphaComponent(on ? 0.9 : 0.45), size: 9) } } }

    // MARK: Hit testing
    private func hitNode(_ l: Layer, _ p: Pt) -> Ref? { var best: Ref?, d = tol; for (i, q) in l.paths.enumerated() { for (j, n) in q.nodes.enumerated() { let e = n.pt.dist(p) - (model.nodes.contains(Ref(path: i, node: j)) ? tol * 0.2 : 0) - (n.isOff ? 0 : tol * 0.1); if e < d { d = e; best = Ref(path: i, node: j) } } }; return best }
    private func hitSeg(_ l: Layer, _ p: Pt) -> (Int, Int, Double)? { var best: (Int, Int, Double)?, d = tol; for (i, q) in l.paths.enumerated() { for (k, s) in q.pieces.enumerated() where s.seg.controlBounds.intersects(Rect(p.x - tol, p.y - tol, p.x + tol, p.y + tol), pad: 0) { let n = s.seg.nearest(p); if n.dist < d { d = n.dist; best = (i, k, n.t) } } }; return best }
    private func hitComp(_ l: Layer, _ p: Pt) -> Int? { let a = model.font.aligned(l, at: model.at); return a.components.indices.last { i in var o = l; o.paths = []; var c = a.components[i]; c.autoAlign = false; o.components = [c]; return cgPath(model.font.flatten(o, at: model.at, expand: true)).contains(p.cg) } }
    private func hitGlyph(_ p: Pt) -> Int? { let m = model.master; return zip(positions(), model.line.indices).first { o, i in model.line[i] != "\n" && p.x >= o.x && p.x < o.x + max(model.shape(i).1, 20) && p.y > o.y + (m?.descender ?? -250) - 60 && p.y < o.y + (m?.ascender ?? 750) + 60 }?.1 }
    private func snapped(_ p: Pt, _ l: Layer, skip: Set<Ref>, _ e: NSEvent) -> Pt {
        snapX = nil; snapY = nil; var q = p; let gr = model.font.grid; func round(_ v: Double) -> Double { gr > 0 ? (v / gr).rounded() * gr : v }; guard opt.snap, !e.modifierFlags.contains(.command), let m = model.master else { return Pt(round(p.x), round(p.y)) }
        let t = Double(4 / scale); var xs: [Double] = [0, l.width]; var ys: [Double] = [0, m.xHeight, m.capHeight, m.ascender, m.descender] + m.zones.flatMap { [$0.pos, $0.pos + $0.size] }; for (i, a) in l.paths.enumerated() { for (j, n) in a.nodes.enumerated() where !n.isOff && !skip.contains(Ref(path: i, node: j)) { xs.append(n.x); ys.append(n.y) } }; for d in l.guides + m.guides { if abs(d.angle).truncatingRemainder(dividingBy: 180) == 0 { ys.append(d.y) } else if abs(d.angle).truncatingRemainder(dividingBy: 180) == 90 { xs.append(d.x) } }
        if let x = xs.min(by: { abs($0 - p.x) < abs($1 - p.x) }), abs(x - p.x) < t { q.x = x; snapX = x } else { q.x = round(p.x) }; if let y = ys.min(by: { abs($0 - p.y) < abs($1 - p.y) }), abs(y - p.y) < t { q.y = y; snapY = y } else { q.y = round(p.y) }; return q }
    private func axisLock(_ d: Pt, _ e: NSEvent) -> Pt { e.modifierFlags.contains(.shift) ? (abs(d.x) > abs(d.y) ? Pt(d.x, 0) : Pt(0, d.y)) : d }

    // MARK: Mouse
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self); let p = at(e); mouse = p; dragged = false; measured = nil; let vp = convert(e.locationInWindow, from: nil)
        if tool == .hand { drag = .pan(vp); NSCursor.closedHand.set(); return }; if tool == .zoom { drag = .zoomBox(p, p); return }
        if tool == .text || model.layer == nil { if let i = hitGlyph(p) { if i != model.cursor { select(i) }; if spacing { let q = positions()[model.cursor], edge = min(Double(14 / scale), model.shape(model.cursor).1 / 4); if abs(p.x - q.x) < edge || abs(p.x - q.x - model.shape(model.cursor).1) < edge { model.beginDrag(); drag = .side(abs(p.x - q.x) < edge, Pt(Double(vp.x / scale), 0), model.font, 0) } } }; if e.clickCount == 2, let n = model.glyphName { model.open([n]) }; needsDisplay = true; return }
        guard let l = model.layer else { return }; let shift = e.modifierFlags.contains(.shift)
        switch tool {
        case .select:
            if e.clickCount == 2 { doubleClick(l, p); return }
            if let i = l.anchors.firstIndex(where: { $0.pt.dist(p) < tol * 1.2 }) { if !shift && !model.anchors.contains(i) { model.clearSelection() }; model.anchors.insert(i); model.beginDrag(); drag = .anchor(p, l) }
            else if let r = hitNode(l, p) { let off = l.paths[r.path].nodes[r.node].isOff; if shift { if model.nodes.contains(r) { model.nodes.remove(r) } else { model.nodes.insert(r) } } else if !model.nodes.contains(r) { model.clearSelection(); model.nodes = [r] }; model.beginDrag(); drag = off && model.nodes.count == 1 ? .handle(p, l, r) : .move(p, l, r) }
            else if let s = hitSeg(l, p) { let q = l.paths[s.0].pieces[s.1], a = Ref(path: s.0, node: q.from), b = Ref(path: s.0, node: q.to); if e.modifierFlags.contains(.option), q.seg.isLine { model.editLayer("Convert to Curve") { x in Actions.toCurve(&x.paths[s.0], piece: s.1) }; needsDisplay = true; return }
                let had = model.nodes.contains(a) && model.nodes.contains(b); if !shift && !had { model.clearSelection() }; if had || q.seg.isLine || shift { model.nodes.formUnion([a, b]); model.nodes.formUnion(q.offs.map { Ref(path: s.0, node: $0) }); model.beginDrag(); drag = .move(p, l, a) } else { model.beginDrag(); drag = .segment(l, s.0, s.1, s.2, p) } }
            else if let i = l.guides.firstIndex(where: { gd in let r = gd.angle * .pi / 180; return abs((p - Pt(gd.x, gd.y)).cross(Pt(cos(r), sin(r)))) < tol * 0.7 }), l.guides[i].locked != true { model.clearSelection(); model.guide = i; model.beginDrag(); drag = .guide(i, l) }
            else if let i = hitComp(l, p) { if !shift && !model.comps.contains(i) { model.clearSelection() }; model.comps.insert(i); model.beginDrag(); drag = .comp(p, l) }
            else { if !shift { model.clearSelection() }; if !shift, let i = hitGlyph(p), i != model.cursor { select(i); return }; drag = .marquee(p, p, model.nodes) }
        case .pen, .brush: pen(l, snapped(p, l, skip: [], e), raw: p, e)
        case .rect, .oval, .polygon: let q = snapped(p, l, skip: [], e); drag = .shape(q, q)
        case .pencil: drag = .pencil([p])
        case .knife: drag = .knife(p, p)
        case .measure: drag = .measure(p, p)
        case .corner: if let r = hitNode(l, p), !l.paths[r.path].nodes[r.node].isOff { model.nodes = [r]; model.beginDrag(); drag = .corner(p, l, r) }
        case .width: if let r = hitNode(l, p), !l.paths[r.path].nodes[r.node].isOff { if l.paths[r.path].stroke == nil { model.say("Stroke Width works on paths with a stroke") } else { model.nodes = [r]; model.beginDrag(); drag = .width(p, l, r) } }
        default: break }
        needsDisplay = true }
    override func mouseDragged(with e: NSEvent) {
        let p = at(e); mouse = p; dragged = true; let vp = convert(e.locationInWindow, from: nil)
        switch drag {
        case .pan(let a): origin.x += vp.x - a.x; origin.y += vp.y - a.y; drag = .pan(vp)
        case .marquee(let a, _, let base): drag = .marquee(a, p, base); if let l = model.layer { let r = Rect(min(a.x, p.x), min(a.y, p.y), max(a.x, p.x), max(a.y, p.y)); var s = base; for (i, q) in l.paths.enumerated() { for (j, n) in q.nodes.enumerated() where r.contains(n.pt) && (!n.isOff || e.modifierFlags.contains(.option)) { s.insert(Ref(path: i, node: j)) } }; model.nodes = s; model.anchors = Set(l.anchors.indices.filter { r.contains(l.anchors[$0].pt) }) }
        case .zoomBox(let a, _): drag = .zoomBox(a, p)
        case .move(let a, let l, let ref): var d = axisLock(p - a, e); if let r = ref { let o = l.paths[r.path].nodes[r.node].pt; d = snapped(o + d, l, skip: model.nodes, e) - o; if e.modifierFlags.contains(.shift) { d = axisLock(d, e) } }; let sel = model.nodes, comps = model.comps, an = model.anchors; model.liveLayer { x in x = l; CanvasView.move(&x, sel, d, alone: e.modifierFlags.contains(.option)); for i in comps { x.components[i].m = x.components[i].m.then(.translate(d.x, d.y)); x.components[i].autoAlign = false }; for i in an { x.anchors[i].pt = x.anchors[i].pt + d } }
        case .handle(let a, let l, let r): let o = l.paths[r.path].nodes[r.node].pt; var q = snapped(o + p - a, l, skip: [r], e); if e.modifierFlags.contains(.shift) { let (c, _) = CanvasView.owner(l.paths[r.path], r.node); if let c { let b = l.paths[r.path].nodes[c].pt, d = q - b; q = abs(d.x) > abs(d.y) ? Pt(q.x, b.y) : Pt(b.x, q.y) } }; model.liveLayer { x in x = l; CanvasView.moveHandle(&x.paths[r.path], r.node, to: q, free: e.modifierFlags.contains(.option)) }
        case .segment(let l, let pi, let k, let t, let a): let d = p - a; model.liveLayer { x in x = l; let q = l.paths[pi].pieces[k]; guard q.offs.count == 2 else { return }; let w = max(0.1, min(0.9, t)), u = 1 - w, f = 1 / (3 * u * u * u * w + 3 * u * w * w * w); var c = q.seg; c.p1 = c.p1 + d * (u * f); c.p2 = c.p2 + d * (w * f); x.paths[pi].nodes[q.offs[0]].pt = self.keepDir(l.paths[pi], q.from, q.seg.p0, q.seg.p1, c.p1); x.paths[pi].nodes[q.offs[1]].pt = self.keepDir(l.paths[pi], q.to, q.seg.p3, q.seg.p2, c.p2) }
        case .anchor(let a, let l): var d = axisLock(p - a, e); let sel = model.anchors; if let i = sel.first { d = snapped(l.anchors[i].pt + d, l, skip: [], e) - l.anchors[i].pt }; model.liveLayer { x in x = l; for i in sel { x.anchors[i].pt = x.anchors[i].pt + d } }
        case .comp(let a, let l): let d = axisLock(p - a, e).rounded(1); let sel = model.comps, al = model.font.aligned(l, at: model.at); model.liveLayer { x in x = l; for i in sel { x.components[i].m = al.components[i].m.then(.translate(d.x, d.y)); x.components[i].autoAlign = false } }
        case .guide(let i, let l): let q = snapped(p, l, skip: [], e); model.liveLayer { x in x = l; if e.modifierFlags.contains(.option) { let d = p - Pt(l.guides[i].x, l.guides[i].y); x.guides[i].angle = (atan2(d.y, d.x) * 180 / .pi).rounded() } else { x.guides[i].x = q.x; x.guides[i].y = q.y } }
        case .shape(let a, _): var q = model.layer.map { snapped(p, $0, skip: [], e) } ?? p; if e.modifierFlags.contains(.shift) { let s = max(abs(q.x - a.x), abs(q.y - a.y)); q = Pt(a.x + (q.x < a.x ? -s : s), a.y + (q.y < a.y ? -s : s)) }; drag = .shape(a, q)
        case .penHandle(let pi, let ni): var moved = 0; let q = model.layer.map { snapped(p, $0, skip: [], e) } ?? p; model.liveLayer { l in guard l.paths.indices.contains(pi), l.paths[pi].nodes.indices.contains(ni) else { return }; let o = l.paths[pi].nodes[ni].pt, d = q - o; l.paths[pi].nodes[ni].smooth = true; if ni > 0, l.paths[pi].nodes[ni].type == .line, d.length > 1 { let a = l.paths[pi].nodes[ni - 1].pt; l.paths[pi].nodes[ni].type = .curve; l.paths[pi].nodes.insert(contentsOf: [Node(a.lerp(o, 1 / 3), .off), Node(o - d, .off)], at: ni); moved = 2 } else if ni > 1, l.paths[pi].nodes[ni].type == .curve, l.paths[pi].nodes[ni - 1].isOff { l.paths[pi].nodes[ni - 1].pt = o - d }; self.pendingHandle = q }; drag = .penHandle(pi, ni + moved)
        case .pencil(var a): if a.last!.dist(p) > Double(2 / scale) { a.append(p); drag = .pencil(a) }
        case .knife(let a, _): drag = .knife(a, a + lock45(p - a, e)); case .measure(let a, _): drag = .measure(a, a + lock45(p - a, e))
        case .corner(let a, let l, let r): model.liveLayer { x in x = l; x.paths[r.path].nodes[r.node].radius = max(0, (l.paths[r.path].nodes[r.node].radius + (p.x - a.x)).rounded()) }
        case .width(let a, let l, let r): model.liveLayer { x in x = l; let n = l.paths[r.path].nodes[r.node]; x.paths[r.path].nodes[r.node].width = max(1, ((n.width ?? l.paths[r.path].stroke?.width ?? 80) + 2 * (p.x - a.x)).rounded()) }
        case .side(let left, let a, let f, _): guard let n = model.glyphName else { break }; let d = (Double(vp.x / scale) - a.x).rounded(), id = model.masterID; model.live { x in x = f; if left { Spacing.shift(&x, n, master: id, by: -d) } else if let i = x.glyphIndex(n), let k = x.glyphs[i].layerIndex(id) { x.glyphs[i].layers[k].width += d } }; model.invalidate()
        case .none: break }
        needsDisplay = true }
    private var pendingHandle: Pt?
    private func lock45(_ d: Pt, _ e: NSEvent) -> Pt { guard e.modifierFlags.contains(.shift) else { return d }; let a = (d.angle / (.pi / 4)).rounded() * .pi / 4; return Pt(cos(a), sin(a)) * d.length }
    /// Smooth nodes keep their handle direction while a curve segment is pulled.
    private func keepDir(_ p: Path, _ node: Int, _ on: Pt, _ old: Pt, _ new: Pt) -> Pt { guard p.nodes[node].smooth, old.dist(on) > 0.5 else { return new.rounded(model.font.grid) }; let d = (old - on).unit; return (on + d * max(1, (new - on).dot(d))).rounded(model.font.grid) }
    override func mouseUp(with e: NSEvent) {
        let p = at(e), d = drag; drag = .none; snapX = nil; snapY = nil
        switch d {
        case .pan: window?.invalidateCursorRects(for: self)
        case .zoomBox(let a, let b): let r = Rect(min(a.x, b.x), min(a.y, b.y), max(a.x, b.x), max(a.y, b.y)); if r.width * scale < 8 { zoom(e.modifierFlags.contains(.option) ? 0.5 : 2, at: v(p)) } else { scale = min(100, min(bounds.width / r.width, bounds.height / r.height)); origin = CGPoint(x: bounds.midX - r.center.x * scale, y: bounds.midY - r.center.y * scale) }
        case .move: model.endDrag("Move"); case .handle: model.endDrag("Move Handle"); case .segment(let l, let pi, let k, _, _): if !dragged { model.cancelDrag(); let q = l.paths[pi].pieces[k]; model.nodes = [Ref(path: pi, node: q.from), Ref(path: pi, node: q.to)] } else { model.endDrag("Shape Curve") }
        case .anchor: model.endDrag("Move Anchor"); case .comp: model.endDrag("Move Component"); case .guide: model.endDrag("Move Guide"); case .corner: model.endDrag("Round Corner"); case .width: model.endDrag("Stroke Width"); case .side: model.endDrag("Spacing")
        case .shape(let a, let b): if a.dist(b) > 2 { let s = newShape(a, b); model.editLayer("Add Shape") { $0.paths.append(s) }; if let l = model.layer { model.nodes = Set(s.nodes.indices.map { Ref(path: l.paths.count - 1, node: $0) }) }; onTool?(.select) }
        case .penHandle: model.endDrag("Add Node")
        case .pencil(let a): guard a.count > 3 else { break }; var q = a; let close = q.first!.dist(q.last!) < tol * 2; if close { q[q.count - 1] = q[0] }; let s = fitCurve(q, error: max(2, tol * 0.5)); guard !s.isEmpty else { break }; var n = Path(segs: s, closed: close); PathOps.addExtremes(&n); n = PathOps.round([n], grid: model.font.grid)[0]; if close && n.area < 0 { n.reverse() }; if !close { n.stroke = Stroke(width: model.master?.vStems.first ?? 80, cap: .round) }; model.editLayer("Draw") { $0.paths.append(n) }
        case .knife(let a, let b): let n = model.layer?.paths.count ?? 0, gr = model.font.grid; model.editLayer("Cut") { $0.paths = PathOps.round(PathOps.knife($0.paths, a, b), grid: gr) }; if model.layer?.paths.count == n { model.say("The knife must cross a closed contour completely") }
        case .measure(let a, let b): measured = a.dist(b) > 1 ? (a, b) : nil
        default: break }
        dragged = false; needsDisplay = true }
    override func mouseMoved(with e: NSEvent) { mouse = at(e); if opt.lint || penPath != nil { needsDisplay = true } }
    override func cursorUpdate(with e: NSEvent) { switch tool { case .hand: NSCursor.openHand.set(); case .select: NSCursor.arrow.set(); case .text: NSCursor.iBeam.set(); default: NSCursor.crosshair.set() } }
    private func select(_ i: Int) { let q = positions(); if q.indices.contains(i) { origin.x += q[i].x * scale; origin.y += q[i].y * scale }; model.cursor = i; penPath = nil; needsDisplay = true }
    private func doubleClick(_ l: Layer, _ p: Pt) {
        if let r = hitNode(l, p), !l.paths[r.path].nodes[r.node].isOff { model.nodes = [r]; Actions.toggleSmooth(model) } else if let s = hitSeg(l, p) { model.nodes = Set(l.paths[s.0].nodes.indices.map { Ref(path: s.0, node: $0) }) } else if let i = hitComp(l, p) { let b = l.components[i].base; model.line.insert(b, at: model.cursor + 1); select(model.cursor + 1) } else if let i = hitGlyph(p), i != model.cursor { select(i) } else if let i = l.paths.lastIndex(where: { cgPath([$0]).contains(p.cg) }) { model.nodes = Set(l.paths[i].nodes.indices.map { Ref(path: i, node: $0) }) }; needsDisplay = true }
    private func newShape(_ a: Pt, _ b: Pt) -> Path { let r = Rect(min(a.x, b.x), min(a.y, b.y), max(a.x, b.x), max(a.y, b.y)); return PathOps.round([tool == .oval ? Shapes.ellipse(r) : tool == .polygon ? Shapes.polygon(r, sides: 6) : Shapes.rect(r)], grid: model.font.grid)[0] }
    private func pen(_ l: Layer, _ p: Pt, raw: Pt, _ e: NSEvent) {
        let brush = tool == .brush; if let k = penPath, l.paths.indices.contains(k), !l.paths[k].closed {
            if let f = l.paths[k].nodes.first, f.pt.dist(raw) < tol, l.paths[k].nodes.filter({ !$0.isOff }).count > 1 { let h = pendingHandle; model.editLayer("Close Path") { x in let last = x.paths[k].nodes.last!; if let h { x.paths[k].nodes += [Node(h, .off), Node(f.pt.lerp(last.pt, 1 / 3), .off)]; x.paths[k].nodes[0].type = .curve } else { x.paths[k].nodes[0].type = .line }; x.paths[k].closed = true; if !brush { x.paths = PathOps.correctDirection(x.paths, reorder: false) } }; penPath = nil; pendingHandle = nil; return }
            model.beginDrag(); let h = pendingHandle; pendingHandle = nil; var idx = 0; model.liveLayer { x in if let h { let a = x.paths[k].nodes.last!.pt; _ = a; x.paths[k].nodes += [Node(h, .off), Node(h.lerp(p, 0.6), .off), Node(p, .curve)] } else { x.paths[k].nodes.append(Node(p, .line)) }; idx = x.paths[k].nodes.count - 1 }; drag = .penHandle(k, idx); return }
        // continue an open path, insert into a segment, or start a new path
        for (i, q) in l.paths.enumerated() where !q.closed && q.nodes.count > 0 { if q.nodes.last!.pt.dist(raw) < tol { penPath = i; return }; if q.nodes.first!.pt.dist(raw) < tol { model.editLayer("Reverse Path") { $0.paths[i].reverse() }; penPath = i; return } }
        if !brush, let s = hitSeg(l, raw) { model.editLayer("Insert Node") { $0.paths[s.0].insertNode(piece: s.1, t: s.2) }; return }
        model.beginDrag(); let w = model.master?.vStems.first ?? 80; model.liveLayer { x in var n = Path([Node(p, .line)], closed: false); if brush { n.stroke = Stroke(width: w, cap: .round) }; x.paths.append(n) }; penPath = (model.layer?.paths.count ?? 1) - 1; pendingHandle = nil; drag = .penHandle(penPath!, 0) }

    // MARK: Node movement
    /// On-curve node owning a handle, and the handle on its other side.
    static func owner(_ p: Path, _ i: Int) -> (Int?, Int?) { guard let q = p.pieces.first(where: { $0.offs.contains(i) }), q.offs.count == 2 else { return (nil, nil) }; let n = p.nodes.count, on = i == q.offs[0] ? q.from : q.to, o = i == q.offs[0] ? (on + n - 1) % n : (on + 1) % n; return (on, p.nodes[o].isOff && (p.closed || (o < n && abs(o - on) == 1)) ? o : nil) }
    static func moveHandle(_ p: inout Path, _ i: Int, to q: Pt, free: Bool) {
        let (on, other) = owner(p, i); guard let on, p.nodes[on].smooth, !free else { p.nodes[i].pt = q; if free, let on { p.nodes[on].smooth = false }; return }; let c = p.nodes[on].pt
        if let o = other { p.nodes[i].pt = q; let d = (c - q).unit; if d.length > 0 { p.nodes[o].pt = (c + d * p.nodes[o].pt.dist(c)).rounded(1) } }
        else { let n = p.nodes.count, j = i == (on + 1) % n ? (on + n - 1) % n : (on + 1) % n, d = (c - p.nodes[j].pt).unit; p.nodes[i].pt = d.length > 0 ? (c + d * max(1, (q - c).dot(d))).rounded(1) : q } }
    /// Moves nodes; handles follow their on-curve node unless `alone` is set.
    static func move(_ l: inout Layer, _ sel: Set<Ref>, _ d: Pt, alone: Bool) {
        var all = sel; if !alone { for r in sel { let p = l.paths[r.path]; guard !p.nodes[r.node].isOff else { continue }; let n = p.nodes.count; for j in [r.node - 1, r.node + 1] { let k = p.closed ? (j + n) % n : j; if k >= 0, k < n, p.nodes[k].isOff { all.insert(Ref(path: r.path, node: k)) } } } }; for r in all { l.paths[r.path].nodes[r.node].pt = l.paths[r.path].nodes[r.node].pt + d } }

    // MARK: Keyboard
    override func keyDown(with e: NSEvent) {
        let f = e.modifierFlags, step: Double = f.contains(.shift) ? (f.contains(.command) ? 100 : 10) : 1
        if e.keyCode == 49, tool != .text || spaceDown { if !spaceDown { spaceDown = true; NSCursor.openHand.set() }; return }
        if spacing || tool == .text { if textKey(e, step) { needsDisplay = true; return } }
        switch e.keyCode {
        case 123: nudge(Pt(-step, 0), e); case 124: nudge(Pt(step, 0), e); case 125: nudge(Pt(0, -step), e); case 126: nudge(Pt(0, step), e)
        case 51, 117: Actions.deleteSelection(model)
        case 48: cycle(f.contains(.shift) ? -1 : 1)
        case 36, 76: Actions.toggleSmooth(model)
        case 53: if penPath != nil { penPath = nil; pendingHandle = nil } else if !model.nodes.isEmpty || !model.comps.isEmpty || !model.anchors.isEmpty { model.clearSelection() } else { model.workspace = .glyphs }
        default: if f.intersection([.command, .control, .option]).isEmpty, let c = e.charactersIgnoringModifiers?.lowercased(), let t = Tool.allCases.first(where: { $0.key == c }) { penPath = nil; onTool?(t) } else { super.keyDown(with: e) } }
        needsDisplay = true }
    override func keyUp(with e: NSEvent) { if e.keyCode == 49 { spaceDown = false; NSCursor.arrow.set() } }
    private func textKey(_ e: NSEvent, _ step: Double) -> Bool {
        let opt = e.modifierFlags.contains(.option), ctl = e.modifierFlags.contains(.control); let id = model.masterID
        switch e.keyCode {
        case 123, 124: let s = e.keyCode == 124 ? step : -step
            if opt { // kern the pair before the cursor
                guard model.cursor > 0, let b = model.glyphName, model.line[model.cursor - 1] != "\n" else { return true }; let a = model.line[model.cursor - 1]; model.edit("Kern \(a) \(b)") { Actions.addKern(&$0, a, b, s, id) }; return true }
            if ctl { guard let n = model.glyphName else { return true }; model.edit("Spacing") { Spacing.shift(&$0, n, master: id, by: s) }; return true }
            select(max(0, min(model.line.count - 1, model.cursor + (e.keyCode == 124 ? 1 : -1)))); return true
        case 125, 126: return true
        case 51: guard !model.line.isEmpty else { return true }; let c = model.cursor; model.line.remove(at: c); model.cursor = max(0, c - 1); model.layerID = nil; return true
        case 53: if !spacing { onTool?(.select) }; return true
        default: guard e.modifierFlags.intersection([.command, .control]).isEmpty, let c = e.characters, !c.isEmpty else { return false }; let n = model.names(c == "\r" ? "\n" : c); guard !n.isEmpty else { NSSound.beep(); return true }; let i = model.line.isEmpty ? 0 : model.cursor + 1; model.line.insert(contentsOf: n, at: i); select(i + n.count - 1); return true } }
    private func nudge(_ d: Pt, _ e: NSEvent) { let n = model.nodes, a = model.anchors, c = model.comps; if let g = model.guide { model.editLayer("Move Guide") { $0.guides[g].x += d.x; $0.guides[g].y += d.y }; return }; guard !(n.isEmpty && a.isEmpty && c.isEmpty) else { return }; let al = model.layer.map { model.font.aligned($0, at: model.at) }; model.editLayer("Move") { l in CanvasView.move(&l, n, d, alone: e.modifierFlags.contains(.option)); for i in a { l.anchors[i].pt = l.anchors[i].pt + d }; for i in c { if let m = al?.components[i].m { l.components[i].m = m }; l.components[i].autoAlign = false; l.components[i].m = l.components[i].m.then(.translate(d.x, d.y)) } } }
    private func cycle(_ d: Int) { guard let l = model.layer else { return }; let all = l.paths.enumerated().flatMap { i, p in p.nodes.indices.filter { !p.nodes[$0].isOff }.map { Ref(path: i, node: $0) } }; guard !all.isEmpty else { return }; let i = model.nodes.first.flatMap { all.firstIndex(of: $0) } ?? (d > 0 ? -1 : 0); model.nodes = [all[(i + d + all.count) % all.count]] }

    // MARK: Edit menu
    override func selectAll(_ sender: Any?) { guard let l = model.layer else { return }; model.nodes = Set(l.paths.enumerated().flatMap { i, p in p.nodes.indices.map { Ref(path: i, node: $0) } }); model.comps = Set(l.components.indices); needsDisplay = true }
    @objc func copy(_ sender: Any?) { Actions.copyPaths(model) }
    @objc func cut(_ sender: Any?) { Actions.copyPaths(model); Actions.deleteSelection(model) }
    @objc func paste(_ sender: Any?) { Actions.pastePaths(model) }
    @objc func delete(_ sender: Any?) { Actions.deleteSelection(model) }
    override func menu(for e: NSEvent) -> NSMenu? { guard !spacing, let l = model.layer else { return nil }; let p = at(e).rounded(1); if let r = hitNode(l, at(e)), !model.nodes.contains(r) { model.nodes = [r]; needsDisplay = true }; return Menus.canvasContext(model, p) }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .layoutArea }
    override func accessibilityLabel() -> String? { "Canvas, \(model?.glyphName ?? "no glyph")" }
}

struct Canvas: NSViewRepresentable {
    let model: FontModel; var spacing = false; let revision: Int; let token: Int
    func makeNSView(context: Context) -> CanvasView { let v = CanvasView(); v.model = model; v.spacing = spacing; v.onTool = { model.tool = $0 }; model.onFit = { [weak v] in v?.fit() }; return v }
    func updateNSView(_ v: CanvasView, context: Context) { v.needsDisplay = true }
}
extension NSView { /// Finds the canvas of the front window for zoom commands.
    func find<T: NSView>(_ t: T.Type) -> T? { if let s = self as? T { return s }; for v in subviews { if let r = v.find(t) { return r } }; return nil } }
