# 18 Command line

The app contains a command-line tool for builds and checks:

```bash
/Applications/XType.app/Contents/Helpers/xtype
```

It also builds on Linux, for example Debian 13, with `swift build -c release --product xtype`.

| Command | Result |
|---|---|
| `xtype convert IN OUT` | Converts to `.xtype`, `.ufo` or `.designspace` |
| `xtype export IN FOLDER` | Exports all instances as TrueType |
| `xtype lint IN [--fix OUT]` | Lists problems; ends with code 2 if there are errors |
| `xtype comfort IN` | Reading-comfort report for each master |
| `xtype space IN OUT` | Optical spacing |
| `xtype kern IN OUT` | Groups and auto kerning |
| `xtype proof IN OUT.html` | Proof page |

Export options: `--variable`, `--instances`, `--only "Style"`, `--otf`, `--no-hint`, `--keep-overlap`, `--woff`, `--woff2`, `--svg`, `--time`.

On Linux, WOFF2 files are valid but not compressed, and WOFF2 files cannot be opened, because the compression library is part of macOS.
