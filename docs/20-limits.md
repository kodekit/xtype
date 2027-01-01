# 20 Limits

Know these before you rely on XType for a release.

**Not included**

- Variable fonts with PostScript outlines (CFF2)
- Shared subroutines in `.otf` files, so they are larger than they could be
- Bitmap colour fonts, Type 1 and bitmap fonts
- Reading substitution features from compiled fonts
- Saving `.glyphs` or FontLab files; reading FontLab files
- Python scripts and plugins made for Glyphs or FontLab
- Preview of TrueType hinting, because macOS ignores hints
- Feature code `include()`
- Live collaboration and cloud storage

**Needs your eye**

- Auto spacing, auto kerning, tracing, derived glyphs and monospacing give first versions, not finished type.
- Arabic and Indic shaping relies on feature code; only basic Arabic forms are written automatically.
- The reading-comfort targets are guidance.

**Distribution**

- The app is not notarized. To distribute it, sign it with your Apple Developer ID and notarize it: `SIGN_ID="Developer ID Application: …" Scripts/bundle.sh`.
- The app has no custom icon.
- Test exported fonts in the apps and on the systems you support. XType's output was checked with OpenType Sanitizer, fontTools, FreeType and HarfBuzz, and with Core Text on macOS. It was not tested in Windows or Adobe apps.
