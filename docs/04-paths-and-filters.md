# 4 Paths and filters

Commands act on selected contours, on the whole glyph, or on every master of the glyphs selected in the grid.

## Path menu

| Command | What it does |
|---|---|
| Reverse Contours | Reverses direction |
| Correct Path Direction | Outer contours counter-clockwise, counters clockwise. Also sorts contours and start nodes, so masters match |
| Make Start Node | Starts the contour at the selected node |
| Add Extremes | Adds nodes at outermost points without changing the shape |
| Tidy Up Paths | Removes doubled nodes, empty segments and useless nodes on lines |
| Round Coordinates | Snaps to the grid |
| Remove Overlap | Joins overlapping shapes. Curves that are not cut keep their nodes |
| Union, Subtract, Intersect, Exclude | Applies the selected contours to the others |
| Harmonize Curves | Moves smooth nodes so curvature is equal on both sides |
| Balance Handles | Gives both handles of a segment the same tension |
| Expand Strokes and Corners | Makes live effects permanent |
| Convert to TrueType or PostScript Curves | Changes curve type within 0.5 units |
| Flip, Rotate | Transforms the selection around its centre |

## Filter menu

Each filter opens a panel with a live preview.

| Filter | Settings |
|---|---|
| Offset Curve | Horizontal and vertical distance. Makes shapes bolder or lighter |
| Slant | Angle, pivot height, and correction that keeps round shapes from looking squashed |
| Round Corners | Radius. Corners stay live |
| Simplify | Largest allowed deviation |
| Roughen | Segment length and strength |
| Extrude | Direction, with or without the front |
| Hatch | Angle, spacing and line width |
| Scale with Constant Stems | Width, height and how much of the stem weight to keep |
| Transform | Move, scale, rotate |
| Set Tension | Same tension for every curve |

Filters change outlines. To keep the original, first choose **Add Layer › Backup of This Layer** or copy to the background.

## Trace and import

- **Glyph › Trace Image…** turns a dark shape on a light ground into curves with detected corners. Scans at 1000 pixels or taller give the best result.
- **Glyph › Import SVG…** reads paths, basic shapes and transforms. Styles are ignored.
- Pasting SVG code or an image works too. Copied outlines paste as SVG in other apps.
