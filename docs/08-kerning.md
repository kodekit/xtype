# 8 Kerning

## By hand

In Spacing, put the cursor on the second glyph of a pair and press ⌥ with an arrow key, or type a value. Blue marks tighter pairs, orange looser ones.

## Groups

Glyphs with the same outer shape share a group, set separately for the left and right side. Values apply to the whole group. **Exception** stores one pair apart from its groups.

**Group by Shape** makes groups by comparing outlines and composites. Groups you have set are kept.

## Auto kerning

XType measures the white between two shapes as the eye tends to weigh it: near points count more than distant ones. It then finds the value that gives the white you chose when spacing your letters.

1. Space the font first. Kerning follows your spacing.
2. Kern a few typical pairs by hand, such as `To`, `AV`, `r.` and `L’`.
3. Enter them under **Models**, separated by spaces.
4. Press **Group by Shape**, then **Kern All**.

Pairs similar to a model take over its tightness. Without models, XType uses your spacing alone. Hand-made pairs stay unless **Replace existing pairs** is on. Model pairs always stay. **Ignore below** leaves out tiny values.

Run it once per master. **Suggest** gives a value for the current pair only.

## Checks

The Check workspace reports extreme values, pairs that refer to missing glyphs, and common letter pairs that touch. The script **Kerning Report** lists the strongest pairs.

## Export

Kerning is written as the `kern` feature in GPOS with class tables. A `kern` feature you write yourself replaces it. Right-to-left kerning can be written in feature code.
