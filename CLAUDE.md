# XType — project memory

Font editor for macOS 26+, universal. User guide in `docs/`, code guide in `docs/development.md`.

## Rules from the owner
- No pull requests. Push to a separate branch per version.
- Test locally or on GitHub runners, with screenshots. Never claim untested features work.
- No migration or compatibility code for other versions unless asked.
- No icons or artwork unless asked. No paid services. Minimal dependencies.
- Platforms: Debian 13 for the engine, macOS 26 (Intel x86_64 and arm64) for the app.
- Keep docs in step with behaviour; state limits plainly in `docs/20-limits.md`.

## Facts that save time
- `XTypeCore` must build on Linux; the app target exists only on macOS (`Package.swift`).
- Swift language mode 5. Split long array or boolean expressions: the type checker times out on them.
- Product `XTypeApp` becomes `XType.app`; the executable is not called `XType` in SwiftPM because it would clash with `xtype` on case-insensitive disks.
- SwiftUI's `Font`, `Path`, `Axis`, `Anchor`, `Gradient` are shadowed by engine types in `Names.swift`; write `SwiftUI.Font` when needed.
- All edits go through `FontModel.edit`. `Font.glyphs` has an index; use `setLayer` inside loops to keep it.
- Brotli comes from Apple's Compression framework; Linux writes stored blocks and cannot read WOFF2.
- macOS ignores TrueType hints, so they cannot be previewed.
- Clean room: no code from Glyphs, FontLab, or GPL plugins such as HT Letterspacer.

## Commands
- `swift test` — all tests
- `Scripts/bundle.sh` — `dist/XType.app`
- `XTYPE_TOUR=dir XTYPE_FONT=file dist/XType.app/Contents/MacOS/XType` — screenshots of every workspace
- `Tests/referee/*.py` — compare exports with fontTools, FreeType, HarfBuzz, OTS
