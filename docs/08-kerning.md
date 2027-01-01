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

Pairs similar to a model take over its tightness. Without models, XType uses your spacing alone. Hand-made pairs stay unless **Replace existing pairs** is on. Model pairs always stay. **Ignore below** leaves out tiny values, counted in thousandths of the em. **Strength** scales all results.

### How good is it?

The method was tuned on six open-source text fonts and checked on six others, against the kerning their designers made, for about 3,000 Latin pairs each:

| Font | Correlation with the designer | Strong pairs in the right direction |
|---|---|---|
| Lato (tuned) | 0.87 | 99% |
| Work Sans | 0.84 | 92% |
| Source Serif 4 | 0.81 | 83% |
| Raleway | 0.81 | 96% |
| Oswald | 0.80 | 98% |
| Inter (tuned) | 0.76 | 87% |
| EB Garamond | 0.60 | 81% |
| Crimson Text | 0.57 | 84% |

The other tuned fonts reached 0.76 (Playfair Display), 0.63 (Alegreya), 0.53 (Montserrat) and 0.52 (Bitter).

Values differ from the designer's by 16–24 thousandths of the em on average for strong pairs, usually on the cautious side. Old-style serif faces and pairs with hyphens or quotes need the most correction. Use the result as a first draft.

Run it once per master. **Suggest** gives a value for the current pair only.

## Checks

The Check workspace reports extreme values, pairs that refer to missing glyphs, and common letter pairs that touch. The script **Kerning Report** lists the strongest pairs.

## Export

Kerning is written as the `kern` feature in GPOS with class tables. A `kern` feature you write yourself replaces it. Right-to-left kerning can be written in feature code.
