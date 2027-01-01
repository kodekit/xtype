# XType

Font editor for macOS 26 Tahoe and later, for Apple silicon and Intel. Draw, space, kern, check and export static, variable and colour fonts.

- Native app in Swift with no third-party dependencies
- Opens UFO, designspace, Glyphs 2 and 3, TTF, OTF, WOFF and WOFF2
- Exports TTF, OTF, variable fonts, WOFF and WOFF2 with hinting, kerning and features
- Optical spacing, model-based auto kerning, font checks with automatic fixes
- Reading-comfort audit, blur test and proof page
- JavaScript for scripts, filters and checks

Start with the [guide](docs/README.md). Read the [limits](docs/20-limits.md) before using XType for a release.

## Build

```bash
Scripts/bundle.sh
```

The app appears in `dist`. It needs Xcode 26. See [Development](docs/development.md).
