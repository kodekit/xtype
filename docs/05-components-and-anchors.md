# 5 Components and anchors

A component is a live reference to another glyph. Change `a` and every accented form follows.

## Composites

Select empty glyphs and choose **Glyph › Create Composite** (⌃⇧⌘C). XType knows the parts of accented letters, ligatures and many symbols. If a part is missing, the status bar says so.

Components with **Align** on follow matching anchors: `_top` in a mark attaches to `top` in the base. A composite then takes its width from the base. Dragging a component turns Align off.

**Decompose Components** replaces references by outlines. **Create Component from Selection…** does the reverse for selected contours in all masters.

## Anchors

Add anchors in the context menu or with **Set Anchors** (⌘U), which places `top`, `bottom`, `_top` and `_bottom` by the shape's height and centre. Check the result: optical centres often differ from measured ones.

| Name | Meaning |
|---|---|
| `top`, `bottom`, `ogonek` … | Attachment point in a letter |
| `_top`, `_bottom` … | Attaching point in a mark |
| `top_1`, `top_2` | Parts of a ligature |
| `entry`, `exit` | Cursive connection |
| `caret_1` | Text cursor inside a ligature |

XType writes the `mark`, `mkmk` and `curs` features from anchors.

## Smart components

A smart component changes shape per use, for example a stem with adjustable height.

1. Open the part glyph, such as `_part.stem`.
2. Choose **Add Layer › New Smart Axis…** and name it.
3. Choose **Add Layer › Smart: … at Maximum** and draw the extreme. The master layer is the minimum.
4. Use the part as a component. Its inspector shows a slider for each axis.

Smart layers must have the same structure as the master layer.
