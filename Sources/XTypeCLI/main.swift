import Foundation
import XTypeCore

// xtype — command-line companion for builds, checks and CI.
let args = Array(CommandLine.arguments.dropFirst())
func die(_ m: String) -> Never { FileHandle.standardError.write(Data((m + "\n").utf8)); exit(1) }
func opt(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
func has(_ n: String) -> Bool { args.contains(n) }

do {
    guard args.count >= 2 || args.first == "help" else {
        print("usage: xtype convert in out.xtype | export in outdir [--variable|--instances] [--otf] [--no-hint] [--keep-overlap] [--woff] [--woff2] [--svg]\n       xtype lint in [--fix out] | comfort in | space in out | kern in out [--text FILE] | proof in out.html"); exit(args.isEmpty ? 0 : 1)
    }
    let t0 = Date(), f = try FontIO.open(URL(fileURLWithPath: args[1])).font
    switch args[0] {
    case "convert":
        guard args.count > 2 else { die("missing output file") }
        try FontIO.save(f, to: URL(fileURLWithPath: args[2]))
    case "export":
        guard args.count > 2 else { die("missing output folder") }
        var o = ExportOptions(); if has("--otf") { o.outline = .cff }; o.hinting = !has("--no-hint"); o.removeOverlap = !has("--keep-overlap"); o.colorSVG = has("--svg")
        let dir = URL(fileURLWithPath: args[2]); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var fonts: [CompiledFont] = []
        if has("--variable") { fonts.append(try Compiler.variable(f, options: o)) }
        if has("--instances") || !has("--variable") { for i in f.instances where i.export && (opt("--only").map { $0 == i.name } ?? true) { fonts.append(try Compiler.instance(f, i, options: o)) } }
        for c in fonts {
            for w in c.warnings { print("warning: \(w)") }
            let u = dir.appendingPathComponent(c.fileName); try c.data.write(to: u); let base = u.deletingPathExtension()
            if has("--woff") { try Data(SFNT.woff([UInt8](c.data))).write(to: base.appendingPathExtension("woff")) }
            if has("--woff2") { try Data(SFNT.woff2([UInt8](c.data))).write(to: base.appendingPathExtension("woff2")) }
            print("\(c.fileName) \(c.data.count) bytes")
        }
    case "lint":
        let t = Lint.run(f); for i in t { print("\(i.severity.title): \([i.glyph, i.layer.flatMap { f.master($0)?.name }].compactMap { $0 }.joined(separator: " / "))\(i.glyph == nil ? "" : ": ")\(i.message) [\(i.check)]") }
        if let o = opt("--fix") { var g = f; let n = Lint.fixAll(&g); try FontIO.save(g, to: URL(fileURLWithPath: o)); print("\(n) fixed, \(Lint.run(g).count) left") } else if t.contains(where: { $0.severity == .error }) { exit(2) }
    case "comfort":
        for m in f.masters { let r = Comfort.audit(f, master: m.id); print(String(format: "%@: %.0f / 100", m.name, r.score)); for i in r.items { print("  \(i.score >= 0.99 ? "ok  " : String(format: "%3.0f%%", i.score * 100)) \(i.title): \(i.value) (target \(i.target)). \(i.advice)\(i.glyphs.isEmpty ? "" : " [\(i.glyphs.joined(separator: " "))]")") } }
    case "space", "kern":
        guard args.count > 2 else { die("missing output file") }; var g = f
        if args[0] == "space" { for m in f.masters { print("\(m.name): \(Spacing.apply(&g, glyphs: g.glyphs.map(\.name), master: m.id)) glyphs") } }
        else { print("\(AutoKern.makeGroups(&g)) sides grouped"); for m in f.masters { print("\(m.name): \(AutoKern.run(&g, master: m.id)) pairs") } }
        try FontIO.save(g, to: URL(fileURLWithPath: args[2]))
    case "proof":
        guard args.count > 2 else { die("missing output file") }; var o = ExportOptions(); o.hinting = false
        let c = f.axes.isEmpty || f.masters.count < 2 ? try Compiler.instance(f, f.instances.first ?? Instance(name: "Regular"), options: o) : try Compiler.variable(f, options: o); try Data(Proof.html(c, f).utf8).write(to: URL(fileURLWithPath: args[2]))
    default: die("unknown command “\(args[0])”")
    }
    if has("--time") { print(String(format: "%.2f s", Date().timeIntervalSince(t0))) }
} catch { die("error: \(error.localizedDescription)") }
