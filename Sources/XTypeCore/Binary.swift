import Foundation
import CZlib
#if canImport(Compression)
import Compression
#endif

/// Bounds-checked big-endian reader. Font files are untrusted input: every read can throw, none can crash.
public struct Reader: Sendable {
    public let b: [UInt8]
    public let base: Int
    public var pos: Int
    public init(_ d: Data) { b = [UInt8](d); base = 0; pos = 0 }
    init(_ r: Reader, at off: Int) throws {
        guard off >= 0, r.base + off <= r.b.count else { throw FontError("Damaged font: offset outside the file.") }
        b = r.b; base = r.base + off; pos = base
    }
    init(bytes: [UInt8]) { b = bytes; base = 0; pos = 0 }
    public func at(_ off: Int) throws -> Reader { try Reader(self, at: off) }
    mutating func need(_ n: Int) throws { guard n >= 0, pos >= 0, pos + n <= b.count else { throw FontError("Damaged font: unexpected end of data.") } }
    mutating func seek(_ off: Int) { pos = base + off }
    mutating func u8() throws -> Int { try need(1); pos += 1; return Int(b[pos - 1]) }
    mutating func i8() throws -> Int { Int(Int8(bitPattern: UInt8(try u8()))) }
    mutating func u16() throws -> Int { try need(2); pos += 2; return Int(b[pos - 2]) << 8 | Int(b[pos - 1]) }
    mutating func i16() throws -> Int { Int(Int16(truncatingIfNeeded: try u16())) }
    mutating func u24() throws -> Int { try u8() << 16 | u16() }
    mutating func u32() throws -> Int { try u16() << 16 | u16() }
    mutating func i32() throws -> Int { Int(Int32(truncatingIfNeeded: try u32())) }
    mutating func f2dot14() throws -> Double { Double(try i16()) / 16384 }
    mutating func fixed() throws -> Double { Double(try i32()) / 65536 }
    mutating func tag() throws -> String { let v = try bytes(4); return String(decoding: v, as: UTF8.self) }
    mutating func bytes(_ n: Int) throws -> [UInt8] { try need(n); pos += n; return Array(b[pos - n..<pos]) }
}

/// Big-endian writer with deferred 16/32-bit offsets.
public struct Writer: Sendable {
    public var b: [UInt8] = []
    public init() {}
    public var count: Int { b.count }
    mutating func u8(_ v: Int) { b.append(UInt8(truncatingIfNeeded: v)) }
    mutating func u16(_ v: Int) { b.append(UInt8(truncatingIfNeeded: v >> 8)); b.append(UInt8(truncatingIfNeeded: v)) }
    mutating func i16(_ v: Double) { u16(Int(max(-32768, min(32767, v.rounded())))) }
    mutating func u24(_ v: Int) { u8(v >> 16); u16(v) }
    mutating func u32(_ v: Int) { u16(v >> 16); u16(v) }
    mutating func f2dot14(_ v: Double) { u16(Int((v * 16384).rounded())) }
    mutating func fixed(_ v: Double) { u32(Int((v * 65536).rounded())) }
    mutating func tag(_ s: String) { var t = Array(s.utf8.prefix(4)); while t.count < 4 { t.append(32) }; b += t }
    mutating func bytes(_ v: [UInt8]) { b += v }
    mutating func pad(_ n: Int = 4) { while b.count % n != 0 { b.append(0) } }
    mutating func set16(_ at: Int, _ v: Int) { b[at] = UInt8(truncatingIfNeeded: v >> 8); b[at + 1] = UInt8(truncatingIfNeeded: v) }
    mutating func set32(_ at: Int, _ v: Int) { set16(at, v >> 16); set16(at + 2, v) }
}

public enum Compress {
    public static func zlibDeflate(_ d: [UInt8]) throws -> [UInt8] {
        var n = compressBound(uLong(d.count)), out = [UInt8](repeating: 0, count: Int(n))
        guard compress2(&out, &n, d, uLong(d.count), 9) == Z_OK else { throw FontError("Compression failed.") }
        return Array(out.prefix(Int(n)))
    }
    public static func zlibInflate(_ d: [UInt8], size: Int) throws -> [UInt8] {
        guard size >= 0, size < 1 << 28 else { throw FontError("Damaged font: table too large.") }
        var n = uLong(size), out = [UInt8](repeating: 0, count: max(size, 1))
        guard uncompress(&out, &n, d, uLong(d.count)) == Z_OK, Int(n) == size else { throw FontError("Damaged font: bad compressed table.") }
        return Array(out.prefix(size))
    }
    /// Brotli via Apple's Compression framework; elsewhere a valid stream of uncompressed blocks.
    public static func brotli(_ d: [UInt8]) throws -> [UInt8] {
        #if canImport(Compression)
        var out = [UInt8](repeating: 0, count: d.count + d.count / 2 + 1024)
        let n = compression_encode_buffer(&out, out.count, d, d.count, nil, COMPRESSION_BROTLI)
        if n > 0 { return Array(out.prefix(n)) }
        #endif
        // Window bits 24 → bits 1111 with lowest bit first = 0b1111 (WBITS=24)
        var bits: [UInt8] = [], acc = 0, nb = 0
        func put(_ v: Int, _ c: Int) { acc |= v << nb; nb += c; while nb >= 8 { bits.append(UInt8(acc & 255)); acc >>= 8; nb -= 8 } }
        func align() { if nb > 0 { bits.append(UInt8(acc & 255)); acc = 0; nb = 0 } }
        put(0b1111, 4)
        var i = 0
        while i < d.count {
            let n = min(65536, d.count - i)
            put(0, 1); put(0, 2); put(n - 1, 16); put(1, 1); align()      // not last, 4 nibbles, length, uncompressed
            bits += d[i..<i + n]; i += n
        }
        put(1, 1); put(1, 1); align()
        return bits
    }
    public static func unbrotli(_ d: [UInt8], size: Int) throws -> [UInt8] {
        #if canImport(Compression)
        guard size > 0, size < 1 << 28 else { throw FontError("Damaged font.") }
        var out = [UInt8](repeating: 0, count: size)
        let n = compression_decode_buffer(&out, size, d, d.count, nil, COMPRESSION_BROTLI)
        guard n == size else { throw FontError("Damaged WOFF2 data.") }
        return out
        #else
        throw FontError("Opening WOFF2 files needs macOS.")
        #endif
    }
}

/// Table container: TTF/OTF, TTC (first font), WOFF, WOFF2.
public enum SFNT {
    public static func tables(_ d: Data) throws -> (flavor: Int, tables: [String: [UInt8]]) {
        var r = Reader(d); let sig = try r.u32()
        switch sig {
        case 0x774F4646: return try woff(d)
        case 0x774F4632: return try woff2(d)
        case 0x74746366: // ttcf
            r.seek(12); let off = try r.u32(); return try plain(r, off)
        case 0x00010000, 0x4F54544F, 0x74727565: return try plain(r, 0)
        default: throw FontError("This is not a font file XType can read.")
        }
    }
    private static func plain(_ r0: Reader, _ off: Int) throws -> (Int, [String: [UInt8]]) {
        var r = r0; r.seek(off); let fl = try r.u32(), n = try r.u16(); r.pos += 6
        var t: [String: [UInt8]] = [:]
        for _ in 0..<n {
            let tag = try r.tag(); _ = try r.u32(); let o = try r.u32(), l = try r.u32()
            var q = r0; q.seek(o); t[tag] = try q.bytes(l)
        }
        return (fl, t)
    }
    private static func woff(_ d: Data) throws -> (Int, [String: [UInt8]]) {
        var r = Reader(d); r.seek(4); let fl = try r.u32(); r.seek(12); let n = try r.u16(); r.seek(44)
        var t: [String: [UInt8]] = [:]
        for _ in 0..<n {
            let tag = try r.tag(), o = try r.u32(), c = try r.u32(), l = try r.u32(); _ = try r.u32()
            var q = Reader(d); q.seek(o); let raw = try q.bytes(c)
            t[tag] = c < l ? try Compress.zlibInflate(raw, size: l) : raw
        }
        return (fl, t)
    }
    static let woff2Tags = ["cmap", "head", "hhea", "hmtx", "maxp", "name", "OS/2", "post", "cvt ", "fpgm", "glyf", "loca", "prep", "CFF ", "VORG", "EBDT", "EBLC", "gasp", "hdmx", "kern", "LTSH", "PCLT", "VDMX", "vhea", "vmtx", "BASE", "GDEF", "GPOS", "GSUB", "EBSC", "JSTF", "MATH", "CBDT", "CBLC", "COLR", "CPAL", "SVG ", "sbix", "acnt", "avar", "bdat", "bloc", "bsln", "cvar", "fdsc", "feat", "fmtx", "fvar", "gvar", "hsty", "just", "lcar", "mort", "morx", "opbd", "prop", "trak", "Zapf", "Silf", "Glat", "Gloc", "Feat", "Sill"]
    private static func woff2(_ d: Data) throws -> (Int, [String: [UInt8]]) {
        var r = Reader(d); r.seek(4); let fl = try r.u32(); r.seek(12); let n = try r.u16(); r.seek(20); let comp = try r.u32(); r.seek(48)
        guard fl != 0x74746366 else { throw FontError("WOFF2 collections are not supported.") }
        func b128() throws -> Int { var v = 0; for _ in 0..<5 { let c = try r.u8(); v = v << 7 | c & 127; if c & 128 == 0 { return v } }; throw FontError("Damaged WOFF2 data.") }
        var dir: [(String, Int, Bool)] = []
        for _ in 0..<n {
            let f = try r.u8(), tag = f & 63 == 63 ? try r.tag() : woff2Tags[f & 63], orig = try b128(), v = f >> 6
            let transformed = tag == "glyf" || tag == "loca" ? v != 3 : v != 0
            dir.append((tag, transformed ? try b128() : orig, transformed))
        }
        let raw = try Compress.unbrotli(try r.bytes(comp), size: dir.reduce(0) { $0 + $1.1 })
        var t: [String: [UInt8]] = [:], p = 0, glyfT: [UInt8]?
        for (tag, len, tr) in dir {
            let s = Array(raw[p..<p + len]); p += len
            if tr { if tag == "glyf" { glyfT = s } else if tag == "hmtx" { throw FontError("This WOFF2 uses a transformed hmtx table, which XType cannot read.") } } else { t[tag] = s }
        }
        if let g = glyfT { let (a, b, fmt) = try untransformGlyf(g); t["glyf"] = a; t["loca"] = b; if var h = t["head"], h.count > 51 { h[50] = 0; h[51] = UInt8(fmt); t["head"] = h } }
        return (fl, t)
    }
    private static func untransformGlyf(_ g: [UInt8]) throws -> ([UInt8], [UInt8], Int) {
        var h = Reader(bytes: g); _ = try h.u16(); let opt = try h.u16(), n = try h.u16(); _ = try h.u16()
        var sizes: [Int] = []; for _ in 0..<7 { sizes.append(try h.u32()) }
        var s: [Reader] = [], o = h.pos; for z in sizes { var q = h; q.seek(o); s.append(q); o += z }
        let bboxMap = try s[5].bytes(4 * ((n + 31) / 32)); var overlap: [UInt8] = []
        if opt & 1 != 0 { var q = h; q.seek(o); overlap = try q.bytes((n + 7) / 8) }
        func u255(_ k: Int) throws -> Int { let c = try s[k].u8(); return c == 253 ? try s[k].u16() : c == 255 ? try s[k].u8() + 253 : c == 254 ? try s[k].u8() + 506 : c }
        var out = Writer(), loca = Writer()
        for i in 0..<n {
            loca.u32(out.count)
            let nc = try s[0].i16(), hasBox = bboxMap[i >> 3] & (0x80 >> UInt8(i & 7)) != 0
            if nc == 0 { continue }
            if nc < 0 {
                out.u16(0xFFFF); out.bytes(try s[5].bytes(8))
                var more = true, instr = false
                while more {
                    let f = try s[4].u16(); var len = 2 + (f & 1 != 0 ? 4 : 2)
                    if f & 8 != 0 { len += 2 } else if f & 0x40 != 0 { len += 4 } else if f & 0x80 != 0 { len += 8 }
                    out.u16(f); out.bytes(try s[4].bytes(len)); more = f & 0x20 != 0; if f & 0x100 != 0 { instr = true }
                }
                if instr { let k = try u255(3); out.u16(k); out.bytes(try s[6].bytes(k)) }
            } else {
                var ends: [Int] = [], e = -1; for _ in 0..<nc { e += try u255(1); ends.append(e) }
                var pts: [(Int, Int, Bool)] = [], x = 0, y = 0
                for _ in 0...max(e, 0) {
                    let f = try s[2].u8(), c = f & 127
                    func sg(_ k: Int, _ v: Int) -> Int { k & 1 != 0 ? v : -v }
                    var dx = 0, dy = 0
                    if c < 10 { dy = sg(c, ((c & 14) << 7) + (try s[3].u8())) }
                    else if c < 20 { dx = sg(c, (((c - 10) & 14) << 7) + (try s[3].u8())) }
                    else if c < 84 { let b0 = c - 20, b1 = try s[3].u8(); dx = sg(c, 1 + (b0 & 0x30) + (b1 >> 4)); dy = sg(c >> 1, 1 + ((b0 & 0xC) << 2) + (b1 & 15)) }
                    else if c < 120 { let b0 = c - 84, a = try s[3].u8(), b = try s[3].u8(); dx = sg(c, 1 + ((b0 / 12) << 8) + a); dy = sg(c >> 1, 1 + (((b0 % 12) >> 2) << 8) + b) }
                    else if c < 124 { let a = try s[3].u8(), b = try s[3].u8(), k = try s[3].u8(); dx = sg(c, (a << 4) + (b >> 4)); dy = sg(c >> 1, ((b & 15) << 8) + k) }
                    else { dx = sg(c, try s[3].u16()); dy = sg(c >> 1, try s[3].u16()) }
                    x += dx; y += dy; pts.append((x, y, f & 128 == 0))
                }
                let il = try u255(3); let ins = try s[6].bytes(il)
                out.u16(nc)
                if hasBox { out.bytes(try s[5].bytes(8)) } else {
                    for v in [pts.map(\.0).min()!, pts.map(\.1).min()!, pts.map(\.0).max()!, pts.map(\.1).max()!] { out.u16(v) }
                }
                for v in ends { out.u16(v) }; out.u16(il); out.bytes(ins)
                let ov = !overlap.isEmpty && overlap[i >> 3] & (0x80 >> UInt8(i & 7)) != 0
                for (k, p) in pts.enumerated() { out.u8((p.2 ? 1 : 0) | (k == 0 && ov ? 0x40 : 0)) }
                var px = 0; for p in pts { out.u16(p.0 - px); px = p.0 }
                px = 0; for p in pts { out.u16(p.1 - px); px = p.1 }
            }
            out.pad(4)
        }
        loca.u32(out.count)
        return (out.b, loca.b, 1)
    }

    // MARK: Writing
    static func checksum(_ b: [UInt8]) -> UInt32 {
        var s: UInt32 = 0, i = 0
        while i < b.count { var v: UInt32 = 0; for k in 0..<4 { v = v << 8 | (i + k < b.count ? UInt32(b[i + k]) : 0) }; s = s &+ v; i += 4 }
        return s
    }
    public static func pack(_ tables: [String: [UInt8]], cff: Bool) -> [UInt8] {
        var t = tables
        if var h = t["head"] { for i in 8..<12 { h[i] = 0 }; t["head"] = h }
        let tags = t.keys.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
        let n = tags.count, e = Int(log2(Double(n))), sr = 16 << e
        var w = Writer(); w.u32(cff ? 0x4F54544F : 0x00010000); w.u16(n); w.u16(sr); w.u16(e); w.u16(n * 16 - sr)
        var off = 12 + 16 * n
        for k in tags { let d = t[k]!; w.tag(k); w.u32(Int(checksum(d))); w.u32(off); w.u32(d.count); off += (d.count + 3) & ~3 }
        var headAt = 0
        for k in tags { if k == "head" { headAt = w.count }; w.bytes(t[k]!); w.pad() }
        w.set32(headAt + 8, Int(0xB1B0AFBA &- checksum(w.b)))
        return w.b
    }
    public static func woff(_ sfnt: [UInt8]) throws -> [UInt8] {
        var r = Reader(bytes: sfnt); let fl = try r.u32(), n = try r.u16(); r.seek(12)
        var w = Writer(); w.tag("wOFF"); w.u32(fl); w.u32(0); w.u16(n); w.u16(0); w.u32(sfnt.count); w.u16(1); w.u16(0); for _ in 0..<5 { w.u32(0) }
        var body = Writer(); let start = 44 + 20 * n
        for _ in 0..<n {
            let tag = try r.tag(), ck = try r.u32(), o = try r.u32(), l = try r.u32()
            let raw = Array(sfnt[o..<o + l]), z = try Compress.zlibDeflate(raw), c = z.count < l ? z : raw
            w.tag(tag); w.u32(start + body.count); w.u32(c.count); w.u32(l); w.u32(ck)
            body.bytes(c); body.pad()
        }
        w.bytes(body.b); w.set32(8, w.count); return w.b
    }
    /// WOFF2 with the standard glyf/loca transform.
    public static func woff2(_ sfnt: [UInt8]) throws -> [UInt8] {
        var r = Reader(bytes: sfnt); let fl = try r.u32(), n = try r.u16(); r.seek(12)
        var dir: [(String, [UInt8])] = []
        for _ in 0..<n { let tag = try r.tag(); _ = try r.u32(); let o = try r.u32(), l = try r.u32(); dir.append((tag, Array(sfnt[o..<o + l]))) }
        if let i = dir.firstIndex(where: { $0.0 == "loca" }) { let l = dir.remove(at: i); dir.insert(l, at: dir.firstIndex { $0.0 == "glyf" }! + 1) } // loca must follow glyf
        if let i = dir.firstIndex(where: { $0.0 == "head" }), dir[i].1.count > 16 { dir[i].1[16] |= 0x08 }   // flag bit 11: lossless transform applied
        let t = Dictionary(uniqueKeysWithValues: dir)
        var w = Writer(), data = Writer()
        func b128(_ v: Int) { var s = [v & 127], k = v >> 7; while k > 0 { s.append(k & 127 | 128); k >>= 7 }; for c in s.reversed() { w.u8(c) } }
        w.tag("wOF2"); w.u32(fl); w.u32(0); w.u16(n); w.u16(0); w.u32(sfnt.count); w.u32(0); w.u16(1); w.u16(0); for _ in 0..<5 { w.u32(0) }
        for (tag, d) in dir {
            let k = woff2Tags.firstIndex(of: tag) ?? 63
            w.u8(k); if k == 63 { w.tag(tag) }
            b128(d.count)
            if tag == "glyf", let loca = t["loca"], let head = t["head"], let mx = t["maxp"] {
                let g = try transformGlyf(d, loca, long: head[51] == 1, count: Int(mx[4]) << 8 | Int(mx[5])); b128(g.count); data.bytes(g)
            } else if tag == "loca" { b128(0) } else { data.bytes(d) }
        }
        let z = try Compress.brotli(data.b)
        w.bytes(z); w.set32(20, z.count); w.pad(); w.set32(8, w.count)
        return w.b
    }
    private static func transformGlyf(_ glyf: [UInt8], _ loca: [UInt8], long: Bool, count n: Int) throws -> [UInt8] {
        var s = Array(repeating: Writer(), count: 7)   // nContour nPoints flag glyph composite bbox instruction
        var map = [UInt8](repeating: 0, count: 4 * ((n + 31) / 32)), ov = [UInt8](repeating: 0, count: (n + 7) / 8), anyOv = false
        func u255(_ k: Int, _ v: Int) { if v < 253 { s[k].u8(v) } else if v < 506 { s[k].u8(255); s[k].u8(v - 253) } else if v < 762 { s[k].u8(254); s[k].u8(v - 506) } else { s[k].u8(253); s[k].u16(v) } }
        let L = Reader(bytes: loca)
        func off(_ i: Int) throws -> Int { var q = L; q.seek(long ? i * 4 : i * 2); return long ? try q.u32() : try q.u16() * 2 }
        for i in 0..<n {
            let a = try off(i), b = try off(i + 1)
            if a == b { s[0].u16(0); continue }
            var r = Reader(bytes: glyf); r.seek(a); let nc = try r.i16(), box = try r.bytes(8); s[0].u16(nc)
            if nc < 0 {
                map[i >> 3] |= 0x80 >> UInt8(i & 7); s[5].bytes(box)
                var more = true, instr = false
                while more {
                    let f = try r.u16(); var len = 2 + (f & 1 != 0 ? 4 : 2)
                    if f & 8 != 0 { len += 2 } else if f & 0x40 != 0 { len += 4 } else if f & 0x80 != 0 { len += 8 }
                    s[4].u16(f); s[4].bytes(try r.bytes(len)); more = f & 0x20 != 0; if f & 0x100 != 0 { instr = true }
                }
                if instr { let k = try r.u16(); u255(3, k); s[6].bytes(try r.bytes(k)) }
                continue
            }
            let g = try TTGlyph.parseSimple(&r, contours: nc)
            var prev = -1; for e in g.ends { u255(1, e - prev); prev = e }
            if g.overlap { ov[i >> 3] |= 0x80 >> UInt8(i & 7); anyOv = true }
            var px = 0, py = 0
            for p in g.points {
                let dx = p.x - px, dy = p.y - py, ax = abs(dx), ay = abs(dy), on = p.on ? 0 : 128, xs = dx < 0 ? 0 : 1, ys = dy < 0 ? 0 : 1, xy = xs + 2 * ys; px = p.x; py = p.y
                if dx == 0 && ay < 1280 { s[2].u8(on + ((ay & 0xF00) >> 7) + ys); s[3].u8(ay & 255) }
                else if dy == 0 && ax < 1280 { s[2].u8(on + 10 + ((ax & 0xF00) >> 7) + xs); s[3].u8(ax & 255) }
                else if ax < 65 && ay < 65 && ax > 0 && ay > 0 { s[2].u8(on + 20 + ((ax - 1) & 0x30) + (((ay - 1) & 0x30) >> 2) + xy); s[3].u8(((ax - 1) & 15) << 4 | (ay - 1) & 15) }
                else if ax < 769 && ay < 769 && ax > 0 && ay > 0 { s[2].u8(on + 84 + 12 * (((ax - 1) & 0x300) >> 8) + (((ay - 1) & 0x300) >> 6) + xy); s[3].u8((ax - 1) & 255); s[3].u8((ay - 1) & 255) }
                else if ax < 4096 && ay < 4096 { s[2].u8(on + 120 + xy); s[3].u8(ax >> 4); s[3].u8((ax & 15) << 4 | ay >> 8); s[3].u8(ay & 255) }
                else { s[2].u8(on + 124 + xy); s[3].u16(ax); s[3].u16(ay) }
            }
            u255(3, g.instructions.count); s[6].bytes(g.instructions)
        }
        s[5].b = map + s[5].b
        var w = Writer(); w.u16(0); w.u16(anyOv ? 1 : 0); w.u16(n); w.u16(long ? 1 : 0)
        for x in s { w.u32(x.count) }; for x in s { w.bytes(x.b) }; if anyOv { w.bytes(ov) }
        return w.b
    }
}

/// A TrueType outline as stored in the glyf table.
struct TTGlyph {
    struct P { var x: Int, y: Int, on: Bool }
    var points: [P] = [], ends: [Int] = [], instructions: [UInt8] = [], overlap = false
    static func parseSimple(_ r: inout Reader, contours n: Int) throws -> TTGlyph {
        var g = TTGlyph()
        for _ in 0..<n { g.ends.append(try r.u16()) }
        g.instructions = try r.bytes(try r.u16())
        let count = (g.ends.last ?? -1) + 1
        guard g.ends == g.ends.sorted() else { throw FontError("Damaged glyph outline.") }
        var fl: [Int] = []
        while fl.count < count { let f = try r.u8(); fl.append(f); if f & 8 != 0 { for _ in 0..<(try r.u8()) { fl.append(f) } } }
        fl = Array(fl.prefix(count)); g.overlap = (fl.first ?? 0) & 0x40 != 0
        var xs: [Int] = [], ys: [Int] = [], v = 0
        for f in fl { if f & 2 != 0 { let d = try r.u8(); v += f & 16 != 0 ? d : -d } else if f & 16 == 0 { v += try r.i16() }; xs.append(v) }
        v = 0
        for f in fl { if f & 4 != 0 { let d = try r.u8(); v += f & 32 != 0 ? d : -d } else if f & 32 == 0 { v += try r.i16() }; ys.append(v) }
        for i in 0..<count { g.points.append(P(x: xs[i], y: ys[i], on: fl[i] & 1 != 0)) }
        return g
    }
}
