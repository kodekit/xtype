import Foundation
import XTypeCore

// xtype — command-line companion for builds, checks and CI.
let args = Array(CommandLine.arguments.dropFirst())
func die(_ m: String) -> Never { FileHandle.standardError.write(Data((m + "\n").utf8)); exit(1) }
func opt(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
func has(_ n: String) -> Bool { args.contains(n) }

do {
    guard args.count >= 2 || args.first == "help" else {
        print("usage: xtype convert in out.xtype | export in outdir [--variable|--instances] [--otf] [--no-hint] [--keep-overlap] [--woff] [--woff2] [--svg]"); exit(args.isEmpty ? 0 : 1)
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
    default: die("unknown command “\(args[0])”")
    }
    if has("--time") { print(String(format: "%.2f s", Date().timeIntervalSince(t0))) }
} catch { die("error: \(error.localizedDescription)") }
