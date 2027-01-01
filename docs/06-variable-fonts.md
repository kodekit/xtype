# 6 Layers, masters and variable fonts

## Axes

Add axes in **Font Info › Axes**. Each has a tag, a name and a user range with a default. One master must sit at the default of every axis.

**User and design values:** apps show user values such as weight 400. Masters can use other numbers, such as the stem width. Connect them with a mapping like `400>80 700>160`. Extra pairs in between bend the axis and are written to the `avar` table.

## Masters

**Add Master from Current** copies outlines and kerning. Then set the master's axis values and redraw. Masters also hold heights, alignment zones and standard stems. **Measure Stems** fills in stems from the outlines.

Masters must match in contour count, node count, node types, components and anchors. Mismatches appear in the Layers section, under **Check**, and in the filter **Incompatible**. Correct Path Direction often solves ordering problems.

## Layers

| Layer | Purpose |
|---|---|
| Backup | A version to keep. Not exported |
| Intermediate | An extra master for one glyph at the preview location, for instance to fix a weak middle weight |
| Alternate | Another shape within an axis range, such as a dollar sign without the inner stroke in bold weights. Needed in every master |
| Smart | See [Components](05-components-and-anchors.md) |

New intermediate layers start from the interpolated shape. **Layer › Re-interpolate This Layer** redraws a layer from the others.

## Instances

Instances are static styles and the named styles of a variable font. Add single ones at the preview location, or **Add Standard Weights**.

## What is exported

Variable fonts contain `fvar`, `avar`, `gvar`, `STAT`, `HVAR`, `MVAR` and, with hinting, `cvar`. Kerning, marks and variable values in feature code vary too. Alternate layers become feature variations (`rvrn`). Unused deltas are left out to save space.

Variable fonts always use TrueType outlines. Overlaps stay, because removing them would break interpolation.
