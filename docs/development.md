# Development

## Layout

| Folder | Content |
|---|---|
| `Sources/XTypeCore` | Font engine in plain Swift. Needs only Foundation and zlib. Runs on macOS and Linux |
| `Sources/XTypeApp` | macOS app: AppKit canvas and grid, SwiftUI panels |
| `Sources/XTypeCLI` | `xtype` command |
| `Resources` | Info.plist, entitlements, bundled scripts |
| `Tests/XTypeCoreTests`, `Tests/XTypeAppTests` | Unit tests |
| `Tests/referee` | Comparisons with fontTools, FreeType, HarfBuzz and OpenType Sanitizer |
| `Scripts/bundle.sh` | Builds `dist/XType.app` |

## Build

macOS 26 with Xcode 26:

```bash
swift test
```

```bash
Scripts/bundle.sh
```

On Debian 13 the engine, command line and engine tests build with the same `swift test`.

## Conventions

- Outer contours run counter-clockwise. Direction flips when TrueType is read or written.
- A node's type describes the segment that arrives at it. Closed paths start on an on-curve node.
- Masters use design values; instances and sliders use user values.
- Kerning keys are glyph names or `@group`. The first side uses `kernRight`, the second `kernLeft`.
- Every change goes through `FontModel.edit`, which makes one undo step from a copy of the font.
- Each new check needs an entry in `Lint.checks`, a test and a row in `13-checks.md`.

## Tests

CI runs on Apple silicon and Intel with macOS 26. It runs the unit tests, builds the app, starts it and steps through every workspace with screenshots (`XTYPE_TOUR=<folder>`, optional `XTYPE_FONT=<file>`). Results are attached to each run.

The referee scripts need Python:

```bash
pip install fonttools freetype-py uharfbuzz opentype-sanitizer skia-pathops
```
