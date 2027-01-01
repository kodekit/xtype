import AppKit
import JavaScriptCore
import Observation
import XTypeCore

struct Script: Identifiable, Hashable { enum Kind: String { case script, filter, check }; var id: String { url.path }; var url: URL, name: String, kind: Kind }

/// JavaScript plugins. Scripts work on a copy of the font off the main thread; the result becomes one undo step.
@MainActor @Observable final class Scripts {
    static let shared = Scripts(); private(set) var items: [Script] = []; var output = ""; var running = false; @ObservationIgnored private var ticket = 0
    static var folder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("XType/Scripts") }
    func reload() {
        let dirs = [Bundle.main.resourceURL?.appendingPathComponent("Scripts"), Self.folder].compactMap { $0 }; var seen = Set<String>(); items = []
        for d in dirs.reversed() { for u in ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []).filter({ $0.pathExtension == "js" }) { guard seen.insert(u.lastPathComponent).inserted, let s = try? String(contentsOf: u, encoding: .utf8) else { continue }; items.append(Script(url: u, name: Self.tag("name", s) ?? u.deletingPathExtension().lastPathComponent, kind: Script.Kind(rawValue: Self.tag("kind", s) ?? "") ?? .script)) } }
        items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }; Menus.reloadScripts() }
    nonisolated static func tag(_ t: String, _ s: String) -> String? { s.split(separator: "\n").prefix(12).first { $0.hasPrefix("// @\(t) ") }.map { $0.dropFirst(t.count + 5).trimmingCharacters(in: .whitespaces) } }
    func openFolder() { try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true); NSWorkspace.shared.open(Self.folder) }
    func run(_ s: Script, on m: FontModel) { guard let t = try? String(contentsOf: s.url, encoding: .utf8) else { m.say("The script could not be read"); return }; runSource(t, on: m, name: s.name) }
    func stop() { ticket += 1; running = false; output += "Stopped waiting; changes are discarded.\n" }
    func runSource(_ src: String, on m: FontModel, name: String = "Run Script", done: (([Issue]) -> Void)? = nil) {
        guard !running else { m.say("A script is already running"); return }; running = true; ticket += 1; let id = ticket, box = Box((m.font, m.targets, m.masterID)), rev = m.revision; if done == nil { output = "" }
        DispatchQueue.global(qos: .userInitiated).async {
            let e = ScriptEngine(box.value.0, selection: box.value.1, master: box.value.2, print: { s in DispatchQueue.main.async { if self.ticket == id { self.output += s + "\n" } } }); let t0 = Date(); let error = e.run(src); let out = Box((e.font, e.issues, e.changed, e.text))
            DispatchQueue.main.async { guard self.ticket == id else { return }; self.running = false
                if let error { self.output += "Error: \(error)\n"; m.say("\(name): \(error)"); return }
                if out.value.2 { if m.revision != rev { self.output += "The font changed while the script was running, so its result was discarded. Run it again.\n"; return }; m.edit(name) { $0 = out.value.0 } }; if let t = out.value.3 { m.setText(t) }; self.output += String(format: "Finished in %.2f s\n", Date().timeIntervalSince(t0)); if done == nil { m.say("\(name) finished") }; done?(out.value.1) } } }
    /// Runs all check plugins and appends what they find.
    func runChecks(on m: FontModel, _ found: @escaping ([Issue]) -> Void) { let c = items.filter { $0.kind == .check }.compactMap { s in (try? String(contentsOf: s.url, encoding: .utf8)).map { "(function(){\($0)\n})();" } }; guard !c.isEmpty else { return }; runSource(c.joined(separator: "\n"), on: m, name: "Script Checks", done: found) }
}

final class ScriptEngine {
    private(set) var font: Font; private(set) var changed = false, issues: [Issue] = [], text: String?; private let js = JSContext()!; private var error: String?
    init(_ f: Font, selection: [String], master: String, print: @escaping (String) -> Void) {
        font = f; if font.index == nil { font.buildIndex() }; js.exceptionHandler = { [unowned self] _, e in let l = e?.objectForKeyedSubscript("line")?.toInt32() ?? 0; error = "\(e?.toString() ?? "unknown") (line \(max(0, Int(l) - Self.offset)))" }
        func def(_ n: String, _ b: Any) { js.setObject(b, forKeyedSubscript: n as NSString) }
        let dec = JSONDecoder(), enc = JSONEncoder(); func json<T: Encodable>(_ v: T) -> String { (try? enc.encode(v)).map { String(decoding: $0, as: UTF8.self) } ?? "null" }
        let fail: (String) -> Void = { s in JSContext.current()?.exception = JSValue(newErrorFromMessage: s, in: JSContext.current()) }
        let log: @convention(block) (String) -> Void = { print($0) }; def("__log", log)
        let get: @convention(block) (String) -> String = { [unowned self] n in font.glyph(n).map(json) ?? "null" }; def("__get", get)
        let names: @convention(block) () -> [String] = { [unowned self] in font.glyphs.map(\.name) }; def("__names", names)
        let set: @convention(block) (String) -> Void = { [unowned self] s in do { let g = try dec.decode(Glyph.self, from: Data(s.utf8)); changed = true; if let i = font.glyphIndex(g.name) { let k = font.index; font.glyphs[i] = g; font.restoreIndex(k) } else { font.glyphs.append(g); font.buildIndex() } } catch { fail("Invalid glyph: \(error)") } }; def("__set", set)
        let del: @convention(block) (String) -> Void = { [unowned self] n in font.glyphs.removeAll { $0.name == n }; font.buildIndex(); changed = true }; def("__delete", del)
        let ren: @convention(block) (String, String) -> Void = { [unowned self] a, b in do { try font.rename(a, to: b); font.buildIndex(); changed = true } catch { fail(error.localizedDescription) } }; def("__rename", ren)
        let meta: @convention(block) () -> String = { [unowned self] in var f = font; f.glyphs = []; return json(f) }; def("__meta", meta)
        let setMeta: @convention(block) (String) -> Void = { [unowned self] s in do { var f = try dec.decode(Font.self, from: Data(s.utf8)); f.glyphs = font.glyphs; f.buildIndex(); font = f; changed = true } catch { fail("Invalid font data: \(error)") } }; def("__setMeta", setMeta)
        let op: @convention(block) (String, String, [Double]) -> String = { [unowned self] n, p, a in do { let q = try dec.decode([Path].self, from: Data(p.utf8)); return json(try Self.op(n, q, a, font)) } catch { fail("\(n): \(error.localizedDescription)"); return "[]" } }; def("__op", op)
        let bounds: @convention(block) (String, String) -> [Double] = { [unowned self] g, m in let b = font.flatten(g, master: m).map(\.bounds).reduce(Rect.null) { $0.union($1) }; return b.isNull ? [] : [b.x0, b.y0, b.x1, b.y1] }; def("__bounds", bounds)
        let flat: @convention(block) (String, String) -> String = { [unowned self] g, m in json(font.flatten(g, master: m)) }; def("__flat", flat)
        let kern: @convention(block) (String, String, String) -> Double = { [unowned self] a, b, m in font.kern(a, b, master: m) ?? 0 }; def("__kern", kern)
        let setKern: @convention(block) (String, String, String, Double) -> Void = { [unowned self] a, b, m, v in MainActorFree.setKern(&font, a, b, v, m); changed = true }; def("__setKern", setKern)
        let issue: @convention(block) (String, String, String) -> Void = { [unowned self] g, m, s in issues.append(Issue(check: "script", severity: s == "error" ? .error : s == "info" ? .info : .warning, glyph: g.isEmpty ? nil : g, layer: nil, at: nil, message: m, fixable: false)) }; def("__issue", issue)
        let ask: @convention(block) (String, String) -> String? = { q, d in DispatchQueue.main.sync { MainActor.assumeIsolated { Actions.ask("Script", q, d) } } }; def("__ask", ask)
        let show: @convention(block) (String) -> Void = { [unowned self] s in text = s }; def("__show", show)
        def("__selection", selection); def("__master", master); js.evaluateScript(Self.prelude) }
    private static let offset = 1
    func run(_ s: String) -> String? { let kind = Scripts.tag("kind", s); let body = kind == "filter" ? "\(s)\nfor (const n of font.selection) { const g = font.glyph(n); for (const l of g.layers) if (!l.backup) filter(l, g); font.set(g); }" : s; js.evaluateScript("(function(){\n\(body)\n})()"); return error }
    static func op(_ n: String, _ p: [Path], _ a: [Double], _ f: Font) throws -> [Path] { func v(_ i: Int, _ d: Double) -> Double { i < a.count ? a[i] : d }
        switch n { case "removeOverlap": return Boolean.removeOverlap(PathOps.expandLive(p)); case "expand": return PathOps.expandLive(p); case "extremes": return p.map { var q = $0; PathOps.addExtremes(&q); return q }; case "direction": return PathOps.correctDirection(p); case "round": return PathOps.round(p, grid: v(0, 1)); case "tidy": return p.map(PathOps.tidy); case "simplify": return p.map { PathOps.simplify($0, tolerance: v(0, 2)) }; case "harmonize": return p.map { var q = $0; PathOps.harmonize(&q); return q }; case "offset": return p.map { PathOps.offset($0, dx: v(0, 10), dy: v(1, v(0, 10))) }; case "slant": return PathOps.slant(p, angle: v(0, 10), pivotY: v(1, 0), correctCurves: true); case "roughen": return p.map { PathOps.roughen($0, segment: v(0, 15), dx: v(1, 8), dy: v(2, 8), seed: UInt64(abs(v(3, 1)))) }; case "extrude": return PathOps.extrude(p, dx: v(0, 50), dy: v(1, -50)); case "hatch": return PathOps.hatch(p, angle: v(0, 45), step: v(1, 40), width: v(2, 20)); case "quadratic": return p.map { PathOps.quadraticPath($0, tolerance: v(0, 0.5)) }; case "cubic": return p.map(PathOps.cubicPath); case "reverse": return p.map { var q = $0; q.reverse(); return q }; case "transform": guard a.count == 6 else { throw FontError("transform needs six numbers") }; return p.map { var q = $0; q.transform(Affine(a[0], a[1], a[2], a[3], a[4], a[5])); return q }; case "rect": return [Shapes.rect(Rect(v(0, 0), v(1, 0), v(2, 100), v(3, 100)), radius: v(4, 0))]; case "ellipse": return [Shapes.ellipse(Rect(v(0, 0), v(1, 0), v(2, 100), v(3, 100)))]; default: throw FontError("unknown path operation “\(n)”") } }
    static let prelude = """
    const __n = s => { const f = s.split(' '), o = { x: +f[0], y: +f[1], type: {l:'line',c:'curve',q:'quad',o:'off'}[f[2][0]], smooth: f[2].endsWith('s') }; for (const e of f.slice(3)) { if (e.startsWith('r=')) o.radius = +e.slice(2); if (e.startsWith('w=')) o.width = +e.slice(2); if (e.startsWith('n=')) o.name = decodeURIComponent(e.slice(2)); } return o; };
    const __s = n => typeof n === 'string' ? n : `${+(+n.x).toFixed(3)} ${+(+n.y).toFixed(3)} ${(n.type || 'line')[0]}${n.smooth ? 's' : ''}` + (n.radius ? ` r=${n.radius}` : '') + (n.width ? ` w=${n.width}` : '') + (n.name ? ` n=${encodeURIComponent(n.name)}` : '');
    const __in = p => { for (const q of p || []) q.nodes = q.nodes.map(__n); return p || []; };
    const __out = p => (p || []).map(q => ({ ...q, nodes: q.nodes.map(__s) }));
    const print = (...a) => __log(a.map(x => typeof x === 'string' ? x : JSON.stringify(x)).join(' ')); const console = { log: print, error: print, warn: print };
    const paths = (name, p, ...args) => __in(JSON.parse(__op(name, JSON.stringify(__out(p)), args.map(Number))));
    const font = {
      get names() { return __names(); }, get selection() { return __selection.slice(); }, get master() { return __master; },
      get info() { return JSON.parse(__meta()); }, set info(v) { __setMeta(JSON.stringify(v)); }, get masters() { return this.info.masters; },
      glyph(n) { const g = JSON.parse(__get(n)); if (!g) return null; g.unicodes = g.unicodes || []; for (const l of g.layers) { l.paths = __in(l.paths); if (l.background) l.background = __in(l.background); l.components = l.components || []; l.anchors = l.anchors || []; } Object.defineProperty(g, 'layer', { value: m => g.layers.find(l => l.id === (m || __master)), enumerable: false }); return g; },
      set(g) { __set(JSON.stringify({ ...g, layers: g.layers.map(l => ({ ...l, paths: __out(l.paths), ...(l.background ? { background: __out(l.background) } : {}) })) })); },
      create(name, unicode, width = 600) { const g = { name, unicodes: unicode ? [unicode.toString(16).toUpperCase().padStart(4, '0')] : [], layers: this.masters.map(m => ({ id: m.id, width, paths: [], components: [], anchors: [] })) }; this.set(g); return this.glyph(name); },
      remove(n) { __delete(n); }, rename(a, b) { __rename(a, b); }, bounds(n, m) { const b = __bounds(n, m || __master); return b.length ? { x0: b[0], y0: b[1], x1: b[2], y1: b[3], width: b[2] - b[0], height: b[3] - b[1] } : null; },
      outline(n, m) { return __in(JSON.parse(__flat(n, m || __master))); }, kern(a, b, m) { return __kern(a, b, m || __master); }, setKern(a, b, v, m) { __setKern(a, b, m || __master, v); }, show(t) { __show(String(t)); } };
    const ask = (q, d = '') => __ask(q, String(d)); const report = (glyph, message, severity = 'warning') => __issue(glyph || '', message, severity);
    """
}
/// Group-aware kerning setter usable from any thread.
enum MainActorFree { static func setKern(_ f: inout Font, _ a: String, _ b: String, _ v: Double, _ id: String) { let x = f.glyph(a)?.kernRight.map { "@" + $0 } ?? a, y = f.glyph(b)?.kernLeft.map { "@" + $0 } ?? b; f.kerning[id, default: [:]][x, default: [:]][y] = v == 0 ? nil : v } }
