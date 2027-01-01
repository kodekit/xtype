#!/usr/bin/env python3
"""Independent checks of fonts written by XType: OTS, fontTools, FreeType, HarfBuzz.
usage: check.py new.ttf [original.ttf] [--loc wght=700,...] [--kern]"""
import sys, subprocess, random
from fontTools.ttLib import TTFont
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.pens.areaPen import AreaPen
from fontTools.pens.boundsPen import BoundsPen
import ots, freetype, uharfbuzz as hb

def glyph_stats(path, loc):
    f = TTFont(path); gs = f.getGlyphSet(location=loc or None); cm = f.getBestCmap(); out = {}
    for u, n in cm.items():
        g = gs[n]; b = BoundsPen(gs); g.draw(b); out[u] = (g.width, b.bounds)
    return f, out

def raster(path, text, size, loc=None):
    face = freetype.Face(path)
    if loc:
        ax = [a.tag for a in face.get_variation_info().axes]; d = {a.tag: a.default for a in face.get_variation_info().axes}; d.update(loc)
        face.set_var_design_coords([d[t] for t in ax])
    face.set_char_size(size * 64); out = {}
    for u in text:
        face.load_char(chr(u), freetype.FT_LOAD_NO_HINTING | freetype.FT_LOAD_RENDER if size > 60 else freetype.FT_LOAD_RENDER)
        m = face.glyph.bitmap; out[u] = (sum(m.buffer) / 255, m.width, m.rows)
    return out

def shape(path, text, loc=None, feats=None):
    face = hb.Face(hb.Blob.from_file_path(path)); font = hb.Font(face)
    if loc: font.set_variations(loc)
    b = hb.Buffer(); b.add_str(text); b.guess_segment_properties(); hb.shape(font, b, feats or {})
    return [(font.glyph_to_string(i.codepoint), p.x_advance, p.x_offset, p.y_offset) for i, p in zip(b.glyph_infos, b.glyph_positions)]

def main():
    a = [x for x in sys.argv[1:] if not x.startswith('--')]; loc = {}
    if '--loc' in sys.argv:
        v = sys.argv[sys.argv.index('--loc') + 1]; a.remove(v); loc = {k: float(x) for k, x in (p.split('=') for p in v.split(','))}
    new = a[0]; r = ots.sanitize(new, capture_output=True); ok = r.returncode == 0
    print('OTS', 'PASS' if ok else 'FAIL', (r.stderr + r.stdout).decode()[:600] if not ok else '')
    f = TTFont(new, lazy=False)
    for t in f.keys():
        if t != 'GlyphOrder': f[t]; f[t].compile(f) if hasattr(f[t], 'compile') and t not in ('loca',) else None
    print('fontTools PASS', len(f.getGlyphOrder()), 'glyphs', ' '.join(t for t in f.keys() if t != 'GlyphOrder'))
    if len(a) > 1:
        _, n = glyph_stats(new, loc); _, o = glyph_stats(a[1], loc); bad = []
        for u in o:
            if u not in n: bad.append((hex(u), 'missing')); continue
            if abs(n[u][0] - o[u][0]) > 1.01: bad.append((hex(u), 'width', n[u][0], o[u][0]))
            x, y = n[u][1], o[u][1]
            if (x is None) != (y is None) or (x and max(abs(p - q) for p, q in zip(x, y)) > 2.6): bad.append((hex(u), 'bounds', x, y))
        ck = [u for u in o if u in n and u > 32]; random.Random(1).shuffle(ck); ck = ck[:400]
        p, q = raster(new, ck, 200, loc), raster(a[1], ck, 200, loc); ink = []
        for u in ck:
            if abs(p[u][0] - q[u][0]) > max(25, q[u][0] * 0.02): ink.append((hex(u), round(p[u][0]), round(q[u][0])))
        print('bounds/width mismatches', len(bad), bad[:6]); print('ink mismatches', len(ink), 'of', len(ck), ink[:8])
        if '--kern' in sys.argv:
            diff = []; L = 'AVTWYLPFaotevwyrnH.,-'
            for x in L:
                for y in L:
                    s, t = shape(new, x + y, loc, {'liga': False, 'calt': False}), shape(a[1], x + y, loc, {'liga': False, 'calt': False})
                    if abs(s[0][1] - t[0][1]) > 1.01: diff.append((x + y, s[0][1], t[0][1]))
            print('kerning mismatches', len(diff), 'of', len(L) ** 2, diff[:6])
    ok or sys.exit(1)
if __name__ == '__main__': main()
