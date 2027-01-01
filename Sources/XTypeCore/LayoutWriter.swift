import Foundation

/// A table fragment with 16-bit offsets to other fragments; identical fragments are written once.
final class Block {
    var w = Writer(); var links: [(at: Int, to: Block)] = []
    init() {}
    convenience init(_ b: [UInt8]) { self.init(); w.b = b }
    func link(_ b: Block?) { if let b { links.append((w.count, b)) }; w.u16(0) }
    /// nil when an offset does not fit, so callers can split.
    func pack() -> [UInt8]? {
        var out: [UInt8] = [], placed: [[UInt8]: Int] = [:], ok = true
        func bytes(_ b: Block) -> [UInt8]? { b.pack() }
        out = w.b
        for l in links {
            guard let c = bytes(l.to) else { return nil }
            let at: Int; if let p = placed[c] { at = p } else { if out.count % 2 == 1 { out.append(0) }; at = out.count; placed[c] = at; out += c }
            if at > 0xFFFF { ok = false; break }
            out[l.at] = UInt8(at >> 8); out[l.at + 1] = UInt8(at & 255)
        }
        return ok ? out : nil
    }
}

struct VarVal: Hashable { var v = 0; var idx: [Int]? }   // idx = [outer, inner]
struct ValueRec: Hashable {
    var xp = VarVal(), yp = VarVal(), xa = VarVal(), ya = VarVal()
    var all: [VarVal] { [xp, yp, xa, ya] }
    var isZero: Bool { all.allSatisfy { $0.v == 0 && $0.idx == nil } }
    var format: Int { var f = 0; for (i, x) in all.enumerated() { if x.v != 0 || x.idx != nil { f |= 1 << i }; if x.idx != nil { f |= 16 << i } }; return f }
    func write(_ b: Block, _ f: Int) {
        for (i, x) in all.enumerated() where f >> i & 1 == 1 { b.w.u16(x.v) }
        for (i, x) in all.enumerated() where f >> (i + 4) & 1 == 1 { b.link(x.idx.map(OT.varIndex)) }
    }
}
struct AnchorRec: Hashable {
    var x = VarVal(), y = VarVal()
    var block: Block {
        let b = Block(), v = x.idx != nil || y.idx != nil; b.w.u16(v ? 3 : 1); b.w.u16(x.v); b.w.u16(y.v)
        if v { b.link(x.idx.map(OT.varIndex)); b.link(y.idx.map(OT.varIndex)) }; return b
    }
}

enum OT {
    static func varIndex(_ i: [Int]) -> Block { let b = Block(); b.w.u16(i[0]); b.w.u16(i[1]); b.w.u16(0x8000); return b }
    static func ranges(_ g: [Int]) -> [(Int, Int)] { var r: [(Int, Int)] = []; for x in g { if let l = r.last, l.1 == x - 1 { r[r.count - 1].1 = x } else { r.append((x, x)) } }; return r }
    static func coverage(_ gl: [Int]) -> Block {
        let g = Array(Set(gl)).sorted(), r = ranges(g), b = Block()
        if r.count * 6 < g.count * 2 { b.w.u16(2); b.w.u16(r.count); var i = 0; for x in r { b.w.u16(x.0); b.w.u16(x.1); b.w.u16(i); i += x.1 - x.0 + 1 } }
        else { b.w.u16(1); b.w.u16(g.count); for x in g { b.w.u16(x) } }
        return b
    }
    static func classDef(_ m: [Int: Int]) -> Block {
        let g = m.filter { $0.value != 0 }.sorted { $0.key < $1.key }; var r: [(Int, Int, Int)] = []
        for (x, c) in g { if let l = r.last, l.1 == x - 1, l.2 == c { r[r.count - 1].1 = x } else { r.append((x, x, c)) } }
        let b = Block(); b.w.u16(2); b.w.u16(r.count); for x in r { b.w.u16(x.0); b.w.u16(x.1); b.w.u16(x.2) }; return b
    }
}

struct ChainRule { var back: [[Int]] = [], input: [[Int]] = [], ahead: [[Int]] = []; var recs: [(pos: Int, lookup: Lookup)] = [] }
struct MarkClass: Hashable { var name: String; var marks: [Int: AnchorRec] = [:] }

final class Lookup {
    enum Kind { case single, multiple, alternate, ligature, reverse, subChain, posSingle, pair, cursive, markBase, markLig, markMark, posChain
        var isPos: Bool { switch self { case .posSingle, .pair, .cursive, .markBase, .markLig, .markMark, .posChain: return true; default: return false } }
        var type: Int { switch self { case .single, .posSingle: return 1; case .multiple, .pair: return 2; case .alternate, .cursive: return 3; case .ligature, .markBase: return 4; case .markLig: return 5; case .markMark, .subChain: return 6; case .reverse, .posChain: return 8 } } }
    let kind: Kind; var flag = 0, markSet: Int?
    var index = -1, name: String?
    var single: [Int: Int] = [:], multiple: [Int: [Int]] = [:], ligature: [[Int]: Int] = [:], reverse: [(back: [[Int]], ahead: [[Int]], map: [Int: Int])] = []
    var chains: [ChainRule] = []
    var posSingle: [Int: ValueRec] = [:], pairs: [Int: [Int: (ValueRec, ValueRec)]] = [:], classPairs: [[(a: Set<Int>, b: Set<Int>, v: ValueRec, w: ValueRec)]] = [[]]
    var cursive: [Int: (AnchorRec?, AnchorRec?)] = [:]
    var marks: [MarkClass] = [], bases: [Int: [String: AnchorRec]] = [:], ligs: [Int: [[String: AnchorRec]]] = [:]
    init(_ k: Kind) { kind = k }

    func addClassPair(_ a: Set<Int>, _ b: Set<Int>, _ v: ValueRec, _ w: ValueRec) { classPairs[classPairs.count - 1].append((a, b, v, w)) }
    /// Splits overlapping classes into disjoint ones, so a glyph in two classes still gets every rule that names it.
    static func disjoint(_ rules: [(a: Set<Int>, b: Set<Int>, v: ValueRec, w: ValueRec)]) -> [(a: Set<Int>, b: Set<Int>, v: ValueRec, w: ValueRec)] {
        var A: [Set<Int>: Int] = [:], B: [Set<Int>: Int] = [:], byPair: [[Int]: Int] = [:]
        for (i, r) in rules.enumerated() { let x = A[r.a] ?? A.count; A[r.a] = x; let y = B[r.b] ?? B.count; B[r.b] = y; if byPair[[x, y]] == nil { byPair[[x, y]] = i } }
        func atoms(_ m: [Set<Int>: Int]) -> [[Int]: Set<Int>] {
            var sig: [Int: [Int]] = [:]; for (s, i) in m.sorted(by: { $0.value < $1.value }) { for g in s { sig[g, default: []].append(i) } }
            var o: [[Int]: Set<Int>] = [:]; for (g, k) in sig { o[k, default: []].insert(g) }; return o
        }
        let pa = atoms(A), pb = atoms(B)
        if pa.count == A.count, pb.count == B.count, pa.keys.allSatisfy({ $0.count == 1 }), pb.keys.allSatisfy({ $0.count == 1 }) { return rules }
        var out: [(Int, (a: Set<Int>, b: Set<Int>, v: ValueRec, w: ValueRec))] = []
        for (ka, ga) in pa { for (kb, gb) in pb {
            var best = Int.max; for x in ka { for y in kb { if let i = byPair[[x, y]] { best = min(best, i) } } }
            if best != .max { out.append((best, (ga, gb, rules[best].v, rules[best].w))) }
        } }
        return out.sorted { ($0.0, $0.1.a.min()!, $0.1.b.min()!) < ($1.0, $1.1.a.min()!, $1.1.b.min()!) }.map(\.1)
    }

    func subtables() throws -> [[UInt8]] {
        func must(_ b: Block) throws -> [UInt8] { guard let p = b.pack() else { throw FontError("A feature lookup is too large; split it with “subtable” or several lookups.") }; return p }
        switch kind {
        case .single:
            let g = single.keys.sorted(), d = Set(g.map { (single[$0]! - $0) & 0xFFFF }), b = Block()
            if g.isEmpty { return [] }
            b.w.u16(d.count == 1 ? 1 : 2); b.link(OT.coverage(g)); if d.count == 1 { b.w.u16(d.first!) } else { b.w.u16(g.count); for x in g { b.w.u16(single[x]!) } }
            return [try must(b)]
        case .multiple, .alternate:
            let g = multiple.keys.sorted(), b = Block(); if g.isEmpty { return [] }
            b.w.u16(1); b.link(OT.coverage(g)); b.w.u16(g.count); for x in g { let s = Block(); s.w.u16(multiple[x]!.count); for y in multiple[x]! { s.w.u16(y) }; b.link(s) }
            return [try must(b)]
        case .ligature:
            var sets: [Int: [([Int], Int)]] = [:]; for (k, v) in ligature { sets[k[0], default: []].append((k, v)) }
            let g = sets.keys.sorted(), b = Block(); if g.isEmpty { return [] }
            b.w.u16(1); b.link(OT.coverage(g)); b.w.u16(g.count)
            for x in g { let s = Block(), l = sets[x]!.sorted { $0.0.count != $1.0.count ? $0.0.count > $1.0.count : $0.0.lexicographicallyPrecedes($1.0) }; s.w.u16(l.count); for (k, v) in l { let t = Block(); t.w.u16(v); t.w.u16(k.count); for c in k.dropFirst() { t.w.u16(c) }; s.link(t) }; b.link(s) }
            return [try must(b)]
        case .reverse:
            return try reverse.map { r in let b = Block(), g = r.map.keys.sorted(); b.w.u16(1); b.link(OT.coverage(g)); b.w.u16(r.back.count); for c in r.back.reversed() { b.link(OT.coverage(c)) }; b.w.u16(r.ahead.count); for c in r.ahead { b.link(OT.coverage(c)) }; b.w.u16(g.count); for x in g { b.w.u16(r.map[x]!) }; return try must(b) }
        case .subChain, .posChain:
            return try chains.map { r in
                let b = Block(); b.w.u16(3)
                for (cs, rev) in [(r.back, true), (r.input, false), (r.ahead, false)] { b.w.u16(cs.count); for c in rev ? cs.reversed() : cs { b.link(OT.coverage(c)) } }
                b.w.u16(r.recs.count); for x in r.recs { b.w.u16(x.pos); b.w.u16(x.lookup.index) }
                return try must(b)
            }
        case .posSingle:
            let g = posSingle.keys.sorted(); if g.isEmpty { return [] }
            let b = Block(), f = g.reduce(0) { $0 | posSingle[$1]!.format }, same = Set(g.map { posSingle[$0]! }).count == 1
            b.w.u16(same ? 1 : 2); b.link(OT.coverage(g)); b.w.u16(f); if !same { b.w.u16(g.count) }; for x in same ? [g[0]] : g { posSingle[x]!.write(b, f) }
            return [try must(b)]
        case .pair:
            var out: [[UInt8]] = []
            func specific(_ g: [Int]) throws {
                if g.isEmpty { return }
                let f1 = g.reduce(0) { pairs[$1]!.values.reduce($0) { $0 | $1.0.format } } | (g.allSatisfy { pairs[$0]!.values.allSatisfy { $0.1.isZero } } ? 4 : 0), f2 = g.reduce(0) { pairs[$1]!.values.reduce($0) { $0 | $1.1.format } }
                let b = Block(); b.w.u16(1); b.link(OT.coverage(g)); b.w.u16(f1); b.w.u16(f2); b.w.u16(g.count)
                for x in g { let s = Block(), r = pairs[x]!.sorted { $0.key < $1.key }; s.w.u16(r.count); for (y, v) in r { s.w.u16(y); v.0.write(s, f1); v.1.write(s, f2) }; b.link(s) }
                if let p = b.pack() { out.append(p) } else if g.count > 1 { try specific(Array(g[..<(g.count / 2)])); try specific(Array(g[(g.count / 2)...])) } else { _ = try must(b) }
            }
            try specific(pairs.keys.sorted())
            func classes(_ rules: [(a: Set<Int>, b: Set<Int>, v: ValueRec, w: ValueRec)]) throws {
                if rules.isEmpty { return }
                var A: [Set<Int>] = [], B: [Set<Int>] = []
                for r in rules { if !A.contains(r.a) { A.append(r.a) }; if !B.contains(r.b) { B.append(r.b) } }
                A.sort { $0.count != $1.count ? $0.count > $1.count : $0.min()! < $1.min()! }; B.sort { $0.min()! < $1.min()! }
                let ia = Dictionary(uniqueKeysWithValues: A.enumerated().map { ($1, $0) }), ib = Dictionary(uniqueKeysWithValues: B.enumerated().map { ($1, $0 + 1) })
                var m: [[Int]: (ValueRec, ValueRec)] = [:]; for r in rules { let k = [ia[r.a]!, ib[r.b]!]; if m[k] == nil { m[k] = (r.v, r.w) } }
                let f1 = rules.reduce(0) { $0 | $1.v.format } | 4, f2 = rules.reduce(0) { $0 | $1.w.format }, z = (ValueRec(), ValueRec())
                let b = Block(); b.w.u16(2); b.link(OT.coverage(A.flatMap { $0 })); b.w.u16(f1); b.w.u16(f2)
                b.link(OT.classDef(Dictionary(A.enumerated().flatMap { i, s in s.map { ($0, i) } }, uniquingKeysWith: { x, _ in x }))); b.link(OT.classDef(Dictionary(B.enumerated().flatMap { i, s in s.map { ($0, i + 1) } }, uniquingKeysWith: { x, _ in x })))
                b.w.u16(A.count); b.w.u16(B.count + 1)
                for i in A.indices { for j in 0...B.count { let v = m[[i, j]] ?? z; v.0.write(b, f1); v.1.write(b, f2) } }
                if let p = b.pack() { out.append(p) } else if A.count > 1 { let h = Set(A[..<(A.count / 2)]); try classes(rules.filter { h.contains($0.a) }); try classes(rules.filter { !h.contains($0.a) }) } else { _ = try must(b) }
            }
            for s in classPairs { try classes(Lookup.disjoint(s)) }
            return out
        case .cursive:
            let g = cursive.keys.sorted(), b = Block(); if g.isEmpty { return [] }
            b.w.u16(1); b.link(OT.coverage(g)); b.w.u16(g.count); for x in g { b.link(cursive[x]!.0?.block); b.link(cursive[x]!.1?.block) }
            return [try must(b)]
        case .markBase, .markMark, .markLig:
            let cls = marks.filter { !$0.marks.isEmpty }; if cls.isEmpty { return [] }
            var mk: [Int: (Int, AnchorRec)] = [:]; for (i, c) in cls.enumerated() { for (g, a) in c.marks { mk[g] = (i, a) } }
            let b = Block(), g = kind == .markLig ? ligs.keys.sorted() : bases.keys.sorted(), ms = mk.keys.sorted(); if g.isEmpty { return [] }
            b.w.u16(1); b.link(OT.coverage(ms)); b.link(OT.coverage(g)); b.w.u16(cls.count)
            let ma = Block(); ma.w.u16(ms.count); for m in ms { ma.w.u16(mk[m]!.0); ma.link(mk[m]!.1.block) }; b.link(ma)
            let ba = Block(); ba.w.u16(g.count)
            for x in g {
                if kind == .markLig { let l = Block(); l.w.u16(ligs[x]!.count); for c in ligs[x]! { for k in cls { l.link(c[k.name]?.block) } }; ba.link(l) }
                else { for c in cls { ba.link(bases[x]![c.name]?.block) } }
            }
            b.link(ba); return [try must(b)]
        }
    }
    var context: Int {
        switch kind { case .pair, .cursive, .markBase, .markLig, .markMark: return 2; case .ligature: return ligature.keys.map(\.count).max() ?? 1; case .subChain, .posChain: return chains.map { $0.input.count + $0.ahead.count }.max() ?? 1; case .reverse: return reverse.map { 1 + $0.ahead.count }.max() ?? 1; default: return 1 }
    }
}
