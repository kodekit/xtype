# 10 Hinting

Hints help Windows and low-resolution screens. macOS and iOS ignore them, so XType cannot show their effect; its pixel preview is unhinted.

## Automatic

Keep **Automatic hinting** on in the export window. It uses the alignment zones and stems from Font Info.

- **TrueType:** aligns heights and horizontal strokes to pixels vertically. Horizontal positions stay untouched, which suits modern subpixel rendering. Variable fonts get hints that adjust with the axes (`cvar`).
- **PostScript:** stem hints, hint replacement and blue zones.

Set alignment zones first. An entry `700:15` means the flat height 700 with an overshoot of 15. Bottom zones are negative, such as `0:-15`.

## Manual PostScript hints

Select two nodes on opposite sides of a stem, then choose **Hinting › Horizontal** or **Vertical Stem from Selection** in the context menu. A layer with manual hints uses only those.

## Manual TrueType hints

Select nodes, then choose a command in the same menu. Commands are added to all masters, which need matching nodes.

| Command | Nodes | Effect |
|---|---|---|
| Snap | 1 | Moves a node to its zone or the pixel grid |
| Stem | 2 | Keeps a stem width between two nodes |
| Shift | 2 | Moves the second node along with the first |
| Interpolate | 3 | Keeps a node between two others |
| Delta | 1 | Moves a node at one pixel size |
