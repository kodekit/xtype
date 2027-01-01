# 19 Comparison

Based on the public documentation, menus and bundled resources of Glyphs 4.1.1 and FontLab 9.2 in December 2026. “Partly” means a smaller version of the feature.

## Glyphs 4

| Glyphs | XType |
|---|---|
| Draw, Pencil, Primitives, Knife, Text, Hand, Zoom, Measurement, Annotation, Transform | Yes |
| Extra nodes, live corners, strokes, backgrounds | Yes |
| Components, automatic alignment, smart components | Yes |
| Masters, intermediate and alternate layers, instances, variable export | Yes |
| Metrics keys, kerning groups, exceptions | Yes |
| Automatic feature code, feature editor | Yes, without `include()` |
| Filters: Extrude, Hatch, Offset, Roughen, Round Corner, Simplify, Slant, Transform, Trace | Yes |
| PostScript and TrueType hinting | Automatic and manual. No hinted preview |
| COLR/CPAL and SVG colour | Yes |
| sbix colour bitmaps | No |
| Pixel tool, higher-order interpolation | No |
| Custom parameters | Partly: the ones in [Export](12-export.md), out of more than 200 |
| Python scripts and plugin manager | JavaScript instead; no plugin manager |
| Font validation, proofs | Yes, with automatic fixes |
| Font comparison windows | No |
| Writes `.glyphs` | No; reads versions 2 and 3 |

## FontLab 9

| FontLab | XType |
|---|---|
| Pencil with smooth fitting, Pen, Knife | Yes |
| Power Stroke and Thickness | Yes, as strokes with variable width and a pen angle |
| Power Brush, Sigma, Stem tool, Eraser | No |
| Curvature, tension, harmonize, balance | Yes |
| FontAudit with batch fixes | Yes, [Checks](13-checks.md) |
| Auto spacing and auto kerning | Yes, own methods |
| Delta and Skin filters, Glue | No |
| Visual TrueType hinting | Partly: commands on selected nodes |
| Variable fonts, COLR version 1 | Yes |
| CFF2, Type 1, bitmap fonts | No |
| Actions in batches | Filters and scripts on many glyphs |
| Python | JavaScript instead |
| Image tracing | Yes, single shapes; no AI functions |

## Popular plugins

| Plugin | Idea | In XType |
|---|---|---|
| Kern On | Kerning that follows model pairs | [Auto kerning](08-kerning.md) with model pairs. A simpler, separate method |
| HT Letterspacer | Spacing by white area | [Optical spacing](07-spacing.md), written from the published idea; no shared code |
| RedArrow | Arrows at outline problems | **Problems** overlay and [Checks](13-checks.md) |
| Speed Punk | Curvature display | **Curvature** overlay |
| RMX Tools | Harmonizing, scaling with stems kept, monospacing, small caps | Harmonize, Scale with Constant Stems, Monospace, Derived Glyphs. Not compared side by side with RMX |
| Script collections | Batch helpers | Checks with fixes, batch commands, [scripts](16-scripting.md) |

## Only in XType, as far as we found

- Reading-comfort audit with targets and advice
- Blur test inside the preview
- One self-contained proof page with sliders and feature switches

Glyphs and FontLab have years of production use behind them. XType does not. Keep your sources in a second format, such as UFO, until you have shipped a font with it.
