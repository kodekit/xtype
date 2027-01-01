# 9 OpenType features

## Automatic features

**Update Automatic** writes features from glyph names: `ccmp`, `locl`, `liga`, `dlig`, `rlig`, `smcp`, `c2sc`, figure styles, `frac`, `ordn`, `case`, `zero`, `ss01`–`ss20`, `cv01`–`cv99`, `swsh`, `salt`, Arabic forms and `aalt`. See the suffix list in [Glyphs](02-glyphs.md).

Automatic features are rewritten each time. Editing one turns Automatic off, so your change is kept. `kern`, `mark`, `mkmk` and `curs` are added from kerning and anchors on export unless you write your own.

## Writing code

Code uses the Adobe feature file syntax. **Check Code** (⌘B) compiles everything and names the line of the first error, counted in **Complete Code**.

Supported:

- Single, multiple, alternate, ligature, contextual, chaining and reverse substitution
- Single, pair, cursive, mark-to-base, mark-to-ligature, mark-to-mark and contextual positioning
- Glyph classes, ranges, mark classes, value records, named lookups, `lookupflag` with mark filtering sets
- `languagesystem`, `script`, `language`, `exclude_dflt`, `useExtension`, `subtable`
- `aalt`, feature names for `ssXX`, parameters for `cvXX`
- `table GDEF` with glyph classes and ligature carets
- Variable values such as `(wght=400:-40 wght=700:-60)`

Not supported: `include()` stops with an error; paste the code instead. Other `table` blocks, such as `OS/2` or `name`, are skipped with a warning. Use Font Info for those values.

Stylistic sets can have a name that apps show in their menus.
