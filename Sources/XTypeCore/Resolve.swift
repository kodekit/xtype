import Foundation

// Turns editable glyphs into plain outlines: components, smart components, anchors, metrics keys.
extension Font {
    /// Base glyph layer at a location with smart-axis values applied.
    func resolvedBase(_ name: String, smart: [String: Double], at loc: Location) -> Layer? {
        guard var g = glyph(name) else { return nil }
        if !g.smartAxes.isEmpty && !smart.isEmpty {
            for mi in masters { guard let i = g.layerIndex(mi.id) else { continue }
                var locs: [Location] = [[:]], ls = [g.layers[i]]
                for l in g.layers where l.master == mi.id { if case .smart(let v) = l.kind {
                    var n: Location = [:]; for a in g.smartAxes where a.max != a.min { let x = ((v[a.name] ?? a.min) - a.min) / (a.max - a.min); if x != 0 { n[a.name] = x } }
                    if !locs.contains(n) { locs.append(n); ls.append(l) }
                } }
                guard ls.count > 1, let model = try? VariationModel(locs, axisOrder: g.smartAxes.map(\.name)) else { continue }
                var at: Location = [:]; for a in g.smartAxes where a.max != a.min { let x = ((smart[a.name] ?? a.min) - a.min) / (a.max - a.min); if abs(x) > 1e-9 { at[a.name] = x } }
                g.layers[i] = Font.blend(ls, model.masterWeights(at: at))
            }
        }
        return interpolate(g, at: loc)
    }

    /// All outlines of a layer with components decomposed. Live strokes and corners stay live unless `expand`.
    public func flatten(_ layer: Layer, at loc: Location, expand: Bool = true, depth: Int = 0) -> [Path] {
        var out = layer.paths
        guard depth < 12 else { return out }
        for c in aligned(layer, at: loc).components {
            guard let b = resolvedBase(c.base, smart: c.smart, at: loc) else { continue }
            for var p in flatten(b, at: loc, expand: expand || !c.m.isTranslation, depth: depth + 1) {
                p.transform(c.m); if c.m.det < 0 { p.reverse() }
                if let f = c.fill { p.fill = f; p.gradient = nil }
                out.append(p)
            }
        }
        return expand ? PathOps.expandLive(out) : out
    }
    public func location(ofMaster id: String) -> Location { master(id).map { normalize(design: designLocation($0)) } ?? [:] }
    public func flatten(_ glyph: String, master id: String) -> [Path] {
        guard let l = self.glyph(glyph)?.layer(id) else { return [] }; return flatten(l, at: location(ofMaster: id))
    }

    /// Own anchors plus those inherited from components. A mark's own "top" replaces the base's, so accents stack.
    public func anchors(_ layer: Layer, at loc: Location, depth: Int = 0) -> [Anchor] {
        var out: [Anchor] = []
        if depth < 12 {
            for (i, c) in layer.components.enumerated() {
                guard let b = resolvedBase(c.base, smart: c.smart, at: loc) else { continue }
                let inner = anchors(b, at: loc, depth: depth + 1)
                for a in inner where i == 0 || !a.name.hasPrefix("_") {
                    // A mark that was attached through "_x" only hands on that same "x".
                    if i > 0, !inner.contains(where: { $0.name == "_" + a.name }) { continue }
                    let p = c.m.apply(a.pt); out.removeAll { $0.name == a.name }; out.append(Anchor(a.name, p.x, p.y))
                }
            }
        }
        // A mark built from another mark (dieresis below from dieresis) attaches only through its own "_" anchors.
        if layer.anchors.contains(where: { $0.name.hasPrefix("_") }) { out.removeAll { $0.name.hasPrefix("_") } }
        for a in layer.anchors { out.removeAll { $0.name == a.name }; out.append(a) }
        return out
    }

    /// Positions auto-aligned components by matching "_name" with "name" anchors.
    public func aligned(_ layer: Layer, at loc: Location) -> Layer {
        guard layer.components.contains(where: \.autoAlign) else { return layer }
        var l = layer, have: [Anchor] = [], x = 0.0
        // Side-by-side components (ligature style) advance only when nothing attaches.
        for i in l.components.indices {
            guard let b = resolvedBase(l.components[i].base, smart: l.components[i].smart, at: loc) else { continue }
            let inner = anchors(b, at: loc)
            if i > 0, l.components[i].autoAlign {
                if let (m, t) = inner.compactMap({ a in a.name.hasPrefix("_") ? have.last { $0.name == String(a.name.dropFirst()) }.map { (a, $0) } : nil }).first {
                    var k = l.components[i].m; k.e = 0; k.f = 0
                    let p = k.apply(m.pt); k.e = t.x - p.x; k.f = t.y - p.y; l.components[i].m = k
                } else if l.components[i].m.isTranslation, !(glyph(l.components[i].base)?.cat == .mark) { l.components[i].m = .translate(x, 0) }
            }
            for a in inner where i == 0 || (!a.name.hasPrefix("_") && (inner.contains { $0.name == "_" + a.name } || glyph(l.components[i].base)?.cat != .mark)) {
                let p = l.components[i].m.apply(a.pt); have.removeAll { $0.name == a.name }; have.append(Anchor(a.name, p.x, p.y))
            }
            if b.width > 0, glyph(l.components[i].base)?.cat != .mark { x = l.components[i].m.e + b.width }
        }
        return l
    }

    /// Builds accented and ligature glyphs from components. Returns false when no recipe exists.
    public mutating func compose(_ name: String, masters ids: [String]? = nil) -> Bool {
        guard let gi = glyphIndex(name), let r = GlyphDB.recipe(for: glyphs[gi], in: self) else { return false }
        for m in masters where ids?.contains(m.id) ?? true {
            var l = glyphs[gi].layer(m.id) ?? Layer(id: m.id, master: m.id)
            l.paths = []; l.components = r.map { Component($0) }
            let loc = location(ofMaster: m.id)
            l = aligned(l, at: loc); l.width = naturalWidth(l, at: loc) ?? l.width
            if let i = glyphs[gi].layerIndex(m.id) { glyphs[gi].layers[i] = l } else { glyphs[gi].layers.append(l) }
        }
        return true
    }
    /// Advance width implied by auto-aligned components.
    public func naturalWidth(_ l: Layer, at loc: Location) -> Double? {
        guard let f = l.components.first, f.autoAlign, l.paths.isEmpty else { return nil }
        let bases = l.components.filter { glyph($0.base)?.cat != .mark }
        if bases.isEmpty { return resolvedBase(f.base, smart: f.smart, at: loc)?.width }
        return bases.compactMap { c in resolvedBase(c.base, smart: c.smart, at: loc).map { c.m.e + $0.width } }.max()
    }

    // MARK: Side bearings and metrics keys
    public func bounds(_ l: Layer, at loc: Location) -> Rect { flatten(l, at: loc).reduce(Rect.null) { $0.union($1.bounds) } }
    public func sidebearings(_ l: Layer, at loc: Location) -> (left: Double, right: Double)? {
        let b = bounds(l, at: loc); return b.isNull ? nil : (b.x0, l.width - b.x1)
    }
    /// Evaluates "H", "=H*0.9+5", "=|n" (opposite side), "=60".
    func metric(_ key: String, side: Int, master id: String, depth: Int = 0) -> Double? {
        guard depth < 8 else { return nil }
        var s = key.trimmingCharacters(in: .whitespaces); if s.hasPrefix("=") { s.removeFirst() }
        var terms: [String] = [], ops: [Character] = [], rest = Substring(s)
        while true {
            rest = rest.drop { $0 == " " }
            let bar = rest.hasPrefix("|"); if bar { rest = rest.dropFirst() }
            // Names may contain hyphens ("alef-ar"): take the longest run that is a glyph, else stop at the hyphen.
            var t = String(rest.prefix { $0.isLetter || $0.isNumber || "._-".contains($0) })
            if Double(t) == nil { while t.contains("-"), glyph(t) == nil { t = String(t[..<t.lastIndex(of: "-")!]) } }
            guard !t.isEmpty else { return nil }
            terms.append((bar ? "|" : "") + t); rest = rest.dropFirst(t.count).drop { $0 == " " }
            guard let o = rest.first else { break }
            guard "+-*/".contains(o) else { return nil }
            ops.append(o); rest = rest.dropFirst()
        }
        func value(_ t: String) -> Double? {
            var t = t.trimmingCharacters(in: .whitespaces); if let v = Double(t) { return v }
            var sd = side; if t.hasPrefix("|") { t.removeFirst(); sd = side == 2 ? 2 : 1 - side }
            guard let g = glyph(t), let l = g.layer(id) else { return nil }
            let k = sd == 0 ? g.leftKey : sd == 1 ? g.rightKey : g.widthKey
            if let k, k != key || t != key, let v = metric(k, side: sd, master: id, depth: depth + 1) { return v }
            if sd == 2 { return l.width }
            guard let sb = sidebearings(l, at: location(ofMaster: id)) else { return nil }
            return sd == 0 ? sb.left : sb.right
        }
        guard var acc = value(terms[0]) else { return nil }
        // × and ÷ bind tighter than + and −
        var sum = 0.0, sign = 1.0
        for (o, t) in zip(ops, terms.dropFirst()) {
            guard let v = value(t) else { return nil }
            switch o { case "*": acc *= v; case "/": acc = v == 0 ? 0 : acc / v; case "+": sum += sign * acc; sign = 1; acc = v; default: sum += sign * acc; sign = -1; acc = v }
        }
        return sum + sign * acc
    }
    /// Applies metrics keys (and component widths). Returns names whose keys could not be resolved.
    @discardableResult public mutating func updateMetrics(_ names: [String]? = nil) -> [String] {
        var bad: [String] = []
        let idx = names.map { $0.compactMap { glyphIndex($0) } } ?? Array(glyphs.indices)
        for gi in idx {
            let g = glyphs[gi]
            for m in masters {
                guard let li = g.layerIndex(m.id) else { continue }
                let loc = location(ofMaster: m.id); var l = g.layers[li]
                if l.components.contains(where: \.autoAlign) { l = aligned(l, at: loc); if let w = naturalWidth(l, at: loc), g.widthKey == nil { l.width = w } }
                if let k = g.leftKey { if let v = metric(k, side: 0, master: m.id), let sb = sidebearings(l, at: loc) { let d = (v - sb.left).rounded(); if d != 0 { l.transform(.translate(d, 0)); l.width += d } } else if !l.isEmpty { bad.append(g.name) } }
                if let k = g.rightKey { if let v = metric(k, side: 1, master: m.id), let sb = sidebearings(l, at: loc) { l.width += (v - sb.right).rounded() } else if !l.isEmpty { bad.append(g.name) } }
                if let k = g.widthKey { if let v = metric(k, side: 2, master: m.id) { l.width = v.rounded() } else { bad.append(g.name) } }
                if l != glyphs[gi].layers[li] { glyphs[gi].layers[li] = l }
            }
        }
        return Array(Set(bad)).sorted()
    }
    /// Scales every measurement to a new em size.
    public mutating func rescale(to v: Double) {
        let k = v / upm; guard k.isFinite, k > 0, k != 1 else { return }; func r(_ x: Double) -> Double { grid > 0 ? (x * k / grid).rounded() * grid : x * k }; let m = Affine.scale(k, k)
        for g in glyphs.indices { for l in glyphs[g].layers.indices { var x = glyphs[g].layers[l]; for p in x.paths.indices { x.paths[p].transform(m); x.paths[p].stroke?.width *= k; for n in x.paths[p].nodes.indices { x.paths[p].nodes[n].radius *= k; x.paths[p].nodes[n].width = x.paths[p].nodes[n].width.map { $0 * k } } }; x.paths = PathOps.round(x.paths, grid: grid)
            for c in x.components.indices { x.components[c].m.e = r(x.components[c].m.e); x.components[c].m.f = r(x.components[c].m.f) }; for a in x.anchors.indices { x.anchors[a].pt = Pt(r(x.anchors[a].x), r(x.anchors[a].y)) }; for a in x.guides.indices { x.guides[a].x *= k; x.guides[a].y *= k }; for a in x.hints.indices { x.hints[a].pos = r(x.hints[a].pos); if x.hints[a].width != -20, x.hints[a].width != -21 { x.hints[a].width = r(x.hints[a].width) } }; for p in x.background.indices { x.background[p].transform(m) }; x.width = r(x.width); x.vertWidth = x.vertWidth.map(r); x.vertOrigin = x.vertOrigin.map(r); glyphs[g].layers[l] = x } }
        for i in masters.indices { masters[i].ascender = r(masters[i].ascender); masters[i].capHeight = r(masters[i].capHeight); masters[i].xHeight = r(masters[i].xHeight); masters[i].descender = r(masters[i].descender); masters[i].zones = masters[i].zones.map { Zone(r($0.pos), r($0.size)) }; masters[i].hStems = masters[i].hStems.map(r); masters[i].vStems = masters[i].vStems.map(r); for a in masters[i].guides.indices { masters[i].guides[a].x *= k; masters[i].guides[a].y *= k } }
        for (id, t) in kerning { kerning[id] = t.mapValues { $0.mapValues(r) } }
        for p in ["typoAscender", "typoDescender", "typoLineGap", "hheaAscender", "hheaDescender", "hheaLineGap", "winAscent", "winDescent", "underlinePosition", "underlineThickness"] { if let x = params[p].flatMap(Double.init) { params[p] = fmt(r(x)) } }; upm = v
    }
    /// Kerning between two glyphs: exceptions first, then groups.
    public func kern(_ a: String, _ b: String, master id: String) -> Double? {
        guard let k = kerning[id] else { return nil }
        let ga = glyph(a)?.kernRight.map { "@" + $0 }, gb = glyph(b)?.kernLeft.map { "@" + $0 }
        for (x, y) in [(a, b), (a, gb), (ga, b), (ga, gb)] as [(String?, String?)] { if let x, let y, let v = k[x]?[y] { return v } }
        return nil
    }
    /// Renames a glyph everywhere it is used.
    public mutating func rename(_ old: String, to new: String) throws {
        guard old != new, let i = glyphIndex(old) else { return }
        guard !new.isEmpty, !new.contains(where: { $0.isWhitespace || "@;{}[]()'\"#".contains($0) }) else { throw FontError("“\(new)” is not a usable glyph name.") }
        guard glyphIndex(new) == nil else { throw FontError("A glyph named “\(new)” already exists.") }
        glyphs[i].name = new
        for g in glyphs.indices { for l in glyphs[g].layers.indices { for c in glyphs[g].layers[l].components.indices where glyphs[g].layers[l].components[c].base == old { glyphs[g].layers[l].components[c].base = new } } }
        for (m, k) in kerning { var n: Kerning = [:]; for (a, r) in k { var q: [String: Double] = [:]; for (b, v) in r { q[b == old ? new : b] = v }; n[a == old ? new : a] = q }; kerning[m] = n }
        func fix(_ s: String) -> String {
            let set = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-")); var out = "", cur = ""
            func flush() { out += cur == old ? new : cur; cur = "" }
            for ch in s { if ch.unicodeScalars.allSatisfy(set.contains) { cur.append(ch) } else { flush(); out.append(ch) } }; flush(); return out
        }
        for c in classes.indices { classes[c].glyphs = fix(classes[c].glyphs) }
        for f in features.indices { features[f].code = fix(features[f].code) }
    }
    public func usedAsComponent(_ name: String) -> [String] { glyphs.filter { $0.layers.contains { $0.components.contains { $0.base == name } } }.map(\.name) }
}
