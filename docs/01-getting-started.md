# 1 Getting started

## Install

1. Unzip `XType.zip` and move `XType.app` to Applications.
2. The app is signed locally, not notarized by Apple. On first launch macOS blocks it. Open **System Settings › Privacy & Security** and choose **Open Anyway**.

XType needs macOS 26 or later. The app contains code for both Apple silicon and Intel. It makes no network connections.

## Your first font

1. **File › New** creates a font with empty Latin glyphs and one master.
2. Double-click a glyph to open it.
3. Press **P** for the Pen, or **O** and **R** for ovals and rectangles.
4. Open **Font Info** and enter the family name.
5. Choose **File › Export Fonts…** (⌘E).

Opening a UFO, Glyphs or font file makes a new document. Your original file is not changed.

## The window

- **Sidebar:** switches between the eight workspaces. In Glyphs it also holds filters.
- **Centre:** the current workspace.
- **Inspector:** details of the selection. Number fields accept sums such as `120+15`.
- **Status bar:** messages and the current glyph.

| Workspace | Shortcut | Purpose |
|---|---|---|
| Glyphs | ⌘1 | See and organise all glyphs |
| Edit | ⌘2 | Draw |
| Spacing | ⌘3 | Sidebearings and kerning in text |
| Features | ⌘4 | OpenType code |
| Preview | ⌘5 | Compiled font in real text |
| Check | ⌘6 | Problems and reading comfort |
| Font Info | ⌘7 | Names, axes, masters, instances, colours |
| Scripts | ⌘8 | JavaScript editor and console |

## Saving and undo

Documents save automatically, like other Mac apps. **File › Revert to Saved** returns to the saved state. Every change can be undone, including fixes, filters, auto kerning and scripts. A drag counts as one step.

## Shortcuts

| Action | Keys |
|---|---|
| Tools | V P B S R O G E C W M T H Z (see [Drawing](03-drawing.md)) |
| Temporary hand tool | Space |
| Zoom | ⌘+ ⌘− ⌘0, pinch, ⌘ or ⌥ with scrolling |
| Move by 1, 10, 100 units | Arrow, ⇧ arrow, ⇧⌘ arrow |
| Next node | Tab |
| Smooth or corner | Return |
| Previous, next glyph | ⌘[ ⌘] |
| Kern, move sidebearing (Spacing) | ⌥ arrow, ⌃ arrow |
| Remove overlap | ⇧⌘O |
| Add extremes | ⌃⌘X |
| Harmonize, balance | ⌃⌘H, ⌃⌘B |
| To background, swap | ⌘J, ⇧⌘J |
| Set anchors | ⌘U |
| Export | ⌘E |
