# 17 Files and import

| Format | Open | Save | Notes |
|---|---|---|---|
| XType `.xtype` | Yes | Yes | Keeps everything |
| UFO 2 and 3 | Yes | UFO 3 | One master. Strokes are expanded |
| Designspace 4 and 5 | Yes | 4.1 | Masters, layer sources, mappings, instances, substitution rules |
| Glyphs 2 and 3, `.glyphspackage` | Yes | No | Outlines, components, anchors, metrics, kerning, features, smart components, intermediate and alternate layers |
| TTF, OTF, TTC | Yes | Export | Variable TrueType fonts get their masters back. Collections open the first font |
| WOFF, WOFF2 | Yes | Export | |
| SVG, images | Into a glyph | SVG of a glyph | See [Paths](04-paths-and-filters.md) |

## Notes

- **Compiled fonts:** outlines, names, metrics, kerning, marks and COLR version 0 colours are read. Substitution features, hints, COLR version 1 and variable PostScript outlines (CFF2) are not. Check the licence before changing a font you did not make.
- **Glyphs files:** hints, colour layers as colours, right-to-left kerning and custom parameters beyond metrics are not read. Colour layers are kept as backups. A message tells you what was left out.
- **Designspace export:** intermediate and alternate layers, palettes and live effects exist only in the native format. Keep the `.xtype` file as your source.

## Native format

`.xtype` is one JSON file with sorted keys and one short line per node, so Git shows clear differences.

```json
{ "nodes": ["100 0 l", "100 700 l r=20", "300 750 o", "400 600 o", "400 400 cs"] }
```

A node is `x y type`, where the type is `l` line, `c` curve, `q` quadratic or `o` handle, and a trailing `s` means smooth. `r=` is a corner radius, `w=` a stroke width and `n=` a name. Coordinates keep three decimals.
