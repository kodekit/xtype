#!/usr/bin/env python3
"""Compares filled shapes of two builds of the same font (with and without overlaps) pixel by pixel, every glyph."""
import sys, freetype, numpy as np
N = 400
def img(face, g, mono):
    face.load_glyph(g, freetype.FT_LOAD_NO_HINTING | freetype.FT_LOAD_NO_BITMAP); c = len(face.glyph.outline.contours)
    face.load_glyph(g, freetype.FT_LOAD_NO_HINTING | freetype.FT_LOAD_RENDER | (freetype.FT_LOAD_TARGET_MONO if mono else 0))
    b = face.glyph.bitmap; out = np.zeros((N, N), bool)
    if b.rows:
        m = np.array(b.buffer, np.uint8).reshape(b.rows, b.pitch); m = np.unpackbits(m, axis=1)[:, :b.width].astype(bool) if mono else m[:, :b.width] > 127
        y, x = N * 3 // 4 - face.glyph.bitmap_top, 120 + face.glyph.bitmap_left; y0, x0 = max(0, y), max(0, x)
        m = m[y0 - y:, x0 - x:][:N - y0, :N - x0]; out[y0:y0 + m.shape[0], x0:x0 + m.shape[1]] = m
    return out, c
a, b = freetype.Face(sys.argv[1]), freetype.Face(sys.argv[2]); a.set_pixel_sizes(0, 120); b.set_pixel_sizes(0, 120); bad = []; changed = 0
def differs(g, mono):
    """Solid 3x3 blobs or many pixels are real differences; a one-pixel rim is rounding."""
    global changed
    p, c = img(a, g, mono); q, d = img(b, g, mono); x = p ^ q; k = int(x.sum())
    if mono: changed += c != d
    blob = x.copy()
    for ax in (0, 1): blob = blob & np.roll(blob, 1, ax) & np.roll(blob, -1, ax)
    return (k, int(p.sum())) if blob.any() or k > max(14, p.sum() * 0.03) else None
for g in range(a.num_glyphs):
    # Each FreeType rasteriser has its own quirks with overlapping outlines: only a difference in both counts.
    r = differs(g, True)
    if r and differs(g, False): bad.append((a.get_glyph_name(g).decode(), *r))
print(a.num_glyphs, 'glyphs,', changed, 'changed contour count,', len(bad), 'differ', bad[:12]); sys.exit(bool(bad))
