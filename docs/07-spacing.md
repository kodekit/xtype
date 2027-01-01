# 7 Spacing

Good spacing comes before kerning. The Spacing workspace shows the line filled, with sidebearings under each glyph.

- Drag near the left or right edge of the current glyph to change that side.
- ⌃ with arrow keys changes the left side; add ⇧ for steps of ten.
- The buttons above the canvas load test strings.

Composites that use a glyph keep their look when its left side changes.

## Metrics keys

Keys link sidebearings to other glyphs. Set them in the Glyphs inspector.

| Key | Meaning |
|---|---|
| `H` or `=H` | Same side as H |
| `=n+5`, `=o*0.9` | Calculation |
| `=\|o` | Opposite side of o |
| `=60` | Fixed value |

**Update Metrics** (⌃⌘M) applies the keys. Export always applies them.

## Optical spacing

**Glyph › Set Optical Spacing** or **Space This Line** measures the white area beside each shape between baseline and x-height or cap height. It sets sidebearings so that the average white matches a reference.

- References are `n` (lowercase), `H` (capitals) and `zero` (figures). Space these three by hand first; they are never changed.
- **Depth** limits how far white counts inside open shapes such as `c` or `L`.
- **Tracking** adds the same amount everywhere.
- Glyphs with metrics keys, components or marks are skipped.

Treat the result as a strong first pass and then correct by eye.
