# 12 Export

**File › Export Fonts…** writes files into a folder you choose. Files of the same name are replaced.

| Option | Notes |
|---|---|
| Variable font | One file for the whole design space |
| Instances | One file per chosen style |
| TrueType, PostScript | `.ttf` with quadratic curves, `.otf` with the original cubic curves |
| WOFF2, WOFF | Web versions beside each file |
| Automatic hinting | See [Hinting](10-hinting.md) |
| Remove overlap | Instances only |
| Glyph names | Useful for checking; leaving them out saves space |

If masters do not match or feature code has an error, nothing is written for that style and the window names the glyph or line.

## Use the font in other apps

**File › Use Font in Other Apps** makes a temporary copy available until you choose it again or log out. Use a working name for the family to avoid a clash with an installed version.

## Parameters

Set these in **Font Info › Parameters**.

| Name | Meaning | Default |
|---|---|---|
| `typoAscender`, `typoDescender`, `typoLineGap` | Typographic line metrics | Master values, 0 |
| `hheaAscender`, `hheaDescender`, `hheaLineGap` | Line metrics on macOS | Same as typographic |
| `winAscent`, `winDescent` | Clipping area on Windows | Largest outline |
| `useTypoMetrics` | `1` or `0`: tell Windows to use typographic metrics | See Font Info |
| `underlinePosition`, `underlineThickness` | Underline | −10% and 5% of em |
| `strikeoutPosition`, `strikeoutSize` | Strikethrough | From x-height |
| `fsType` | Embedding permission bits | 0, installable |
| `vertical` | `1` writes vertical metrics | Off |
| `created` | Fixed creation time in Unix seconds, for identical repeated builds | Now |

**Calculate from Outlines** sets the line metrics to at least 120% of the em and the clipping area to the tallest glyphs. Do this before the first release. Changing it later moves text in existing documents.
