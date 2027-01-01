import Foundation

/// Opens and saves every supported source format by file extension.
public enum FontIO {
    public static let readable = ["xtype", "ufo", "designspace", "glyphs", "glyphspackage", "ttf", "otf", "ttc", "woff", "woff2"]
    public static func open(_ url: URL) throws -> (font: Font, notes: [String]) {
        switch url.pathExtension.lowercased() {
        case "xtype": return (try Font(data: Data(contentsOf: url)), [])
        case "ttf", "otf", "ttc", "woff", "woff2": return (try OpenTypeImport.read(Data(contentsOf: url)), ["Opened from a compiled font: OpenType substitution code and hints are not part of the import."])
        case "ufo": return (try UFO.read(url), [])
        case "designspace": return try UFO.readDesignspace(url)
        case "glyphs", "glyphspackage": return try GlyphsImport.read(url)
        default: throw FontError("XType cannot open “.\(url.pathExtension)” files.")
        }
    }
    public static func save(_ f: Font, to url: URL) throws {
        switch url.pathExtension.lowercased() {
        case "xtype": try f.data().write(to: url, options: .atomic)
        case "ufo": guard let m = f.defaultMaster else { throw FontError("The font has no master.") }; try UFO.save(f, master: m, to: url)
        case "designspace": try UFO.saveDesignspace(f, to: url)
        default: throw FontError("XType cannot save “.\(url.pathExtension)” files.")
        }
    }
}
