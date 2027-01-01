# 2 Glyphs

The Glyphs workspace shows every glyph of the current master. Glyphs without an outline show a pale system letter as a placeholder.

## Find

- **Search:** part of a name, one character, a tag, or a code such as `U+00E9`.
- **Type to find:** click the grid and type a character or the start of a name.
- **Filters:** category, script, composites, ligatures, empty, not exported, incompatible masters, kerning groups and your own tags.

## Select and edit

Click selects, ⌘-click adds, ⇧-click extends, and dragging selects a range. Return or a double-click opens the selection in Edit. All commands in the Glyph, Path and Filter menus work on many selected glyphs and **all their masters** at once.

## Add

**Glyph › Add Glyphs…** (⇧⌘G) accepts names, characters and codes. It also lists character sets with the number you already have: Basic Latin, Western and Central European, Vietnamese, combining marks, Greek, Cyrillic, Hebrew, Arabic letters, currency, maths, arrows, spaces and box drawing.

If a base letter and its marks exist, accented glyphs are composed straight away.

## Names

XType uses readable names such as `adieresis`, `a-cy` and `alef-ar`, and writes production names on export. **Rename Glyph…** updates components, kerning and groups. Suffixes have meaning:

| Suffix | Result |
|---|---|
| `.ss01`–`.ss20`, `.cv01`–`.cv99` | Stylistic set or character variant |
| `.sc`, `.onum`, `.tnum`, `.sups`, `.subs`, `.numr`, `.dnom`, `.case`, `.zero`, `.swsh` … | Matching OpenType feature |
| `.loclTRK` and other language tags | Localised form |
| `f_i`, `T_h.dlig` | Ligature, discretionary ligature |
| `.init`, `.medi`, `.fina` | Arabic forms |
| leading `_` | By convention, a part that is not exported |

## Details

The inspector edits Unicode values, category, export, spacing keys, kerning groups and notes. The context menu sets colours and tags.

## Derived glyphs

**Glyph › Make Derived Glyphs…** creates small caps, superiors, inferiors, numerators or denominators from the selection in every master. Stems are kept by offsetting after scaling. Existing glyphs are never replaced, and the matching features are updated.

**Glyph › Monospace…** gives the selection one width. Letters that are too wide are condensed with their stems kept.
