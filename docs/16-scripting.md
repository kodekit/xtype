# 16 Scripts and plugins

XType runs JavaScript with the engine built into macOS. Nothing needs to be installed.

## Run

Write in the Scripts workspace and press **Run**, or save a `.js` file in the scripts folder (**Scripts › Open Scripts Folder**). Saved files appear in the Scripts menu. A file with the same name as a bundled script replaces it.

Scripts work on a copy of the font. When a script ends without an error, its changes become one undo step. After an error nothing is changed. **Stop** discards the result; a script in an endless loop still uses the processor until you quit XType.

Scripts have no access to files, the network or other apps.

## Kinds

The first lines describe the file.

```js
// @name My Filter
// @kind filter
function filter(layer, glyph) { layer.paths = paths('offset', layer.paths, 5, 5); }
```

| Kind | Runs |
|---|---|
| `script` (default) | Once |
| `filter` | `filter(layer, glyph)` for each layer of the selected glyphs |
| `check` | With **Run Script Checks**; use `report()` |

## font

| Member | Result |
|---|---|
| `font.names`, `font.selection` | Arrays of glyph names |
| `font.master`, `font.masters` | Id of the current master, all masters |
| `font.info` | Everything except glyphs: family, axes, instances, kerning, features, params. Assign the object back to save changes |
| `font.glyph(name)` | A copy of the glyph, or `null` |
| `font.set(glyph)` | Stores a glyph; adds it if the name is new |
| `font.create(name, unicode, width)` | New empty glyph in all masters |
| `font.remove(name)`, `font.rename(a, b)` | Delete, rename |
| `font.bounds(name, master)` | `{x0, y0, x1, y1, width, height}` or `null` |
| `font.outline(name, master)` | Paths with components and live effects resolved |
| `font.kern(a, b, master)`, `font.setKern(a, b, value, master)` | Read and write kerning, using groups |
| `font.show(text)` | Puts text in the editor |

The `master` argument is optional and defaults to the current master.

## Glyph objects

`name`, `unicodes` (hexadecimal strings), `export`, `tags`, `leftKey`, `rightKey`, `widthKey`, `kernLeft`, `kernRight`, `layers`. `glyph.layer(master)` returns a master layer.

Layers have `id`, `width`, `paths`, `components` (`base`, `transform`, `auto`), `anchors` (`name`, `x`, `y`) and `guides`.

Paths have `nodes`, `closed`, `stroke` and `fill`. Nodes are `{x, y, type, smooth, radius, width, name}` with the type `line`, `curve`, `quad` or `off`. The type describes the segment that arrives at the node. A closed path starts with an on-curve node.

## paths(operation, paths, …)

| Operation | Arguments |
|---|---|
| `removeOverlap`, `expand`, `extremes`, `direction`, `tidy`, `harmonize`, `cubic`, `reverse` | none |
| `round` | grid |
| `simplify`, `quadratic` | tolerance |
| `offset` | x, y |
| `slant` | angle, pivot |
| `roughen` | length, x, y, seed |
| `extrude` | x, y |
| `hatch` | angle, spacing, width |
| `transform` | a, b, c, d, e, f |
| `rect`, `ellipse` | x0, y0, x1, y1, (radius) |

## Other functions

`print(…)` writes to the output. `ask(question, default)` shows a text field. `report(glyph, message, severity)` adds a problem; severity is `error`, `warning` or `info`.

## Example

```js
// Give every ss01 glyph the width of its base
for (const n of font.names.filter(n => n.endsWith('.ss01'))) {
  const g = font.glyph(n), base = font.glyph(n.slice(0, -5));
  if (!base) continue;
  for (const l of g.layers) { const b = base.layer(l.id); if (b) l.width = b.width; }
  font.set(g);
}
```

Bundled: Kerning Report, Spacing String, Interpolation Overview, Dot Matrix, and two checks.
