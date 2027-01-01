# 3 Drawing

## Canvas

The text field above the canvas sets the line you work in. Type letters, or `/name` for any glyph. The current glyph is editable; its neighbours appear in grey with their kerning. Double-click a neighbour to switch.

**View › Canvas Colour** offers the system colour, warm paper and a dim dark tone for long sessions.

## Tools

| Tool | Key | Use |
|---|---|---|
| Select | V | Move nodes, handles, segments, components, anchors and guides |
| Pen | P | Click for corners, drag for curves, click the first node to close. Click a segment to insert a node. Click an open end to continue it |
| Pencil | B | Draw freely. The stroke becomes smooth curves with nodes at extremes. End near the start to close |
| Stroke Pen | S | Like the Pen, but makes a live stroke |
| Rectangle, Oval, Polygon | R O G | Drag. ⇧ keeps equal sides |
| Knife | E | Cut closed shapes completely across |
| Round Corner | C | Drag a node sideways to set a live radius |
| Stroke Width | W | Drag a node of a stroked path to vary its width |
| Measure | M | Drag across shapes. Every distance inside and between them is shown |
| Text | T | Type and move in the line |
| Hand, Zoom | H Z | Move and magnify the view. Hold Space for the hand |

## Selecting and moving

- Click a node, or drag a frame. ⌥ includes handles in the frame.
- Double-click a segment to select the contour. Double-click a node to change between smooth and corner.
- Drag a curve segment to reshape it. Smooth ends keep their direction.
- ⌥-click a straight line to turn it into a curve.
- ⌥ while dragging moves a node without its handles, or breaks a smooth node at its handle.
- ⇧ keeps movement horizontal or vertical. ⌘ turns snapping off.
- Delete removes a node and refits the curve through the gap.

Points snap to nodes, guides, sidebearings, metrics and alignment zones. A pink line shows the match.

## Live strokes

Paths can carry a stroke that is expanded only on export. The inspector sets width, ends, position (left, centre, right) and a broad-nib pen with contrast and angle. Use the Stroke Width tool for modulated strokes. **Path › Expand Strokes and Corners** makes the result permanent.

## Overlays

Turn these on in the View menu or inspector.

- **Curvature:** a comb over each curve. Longer teeth mean tighter curves. A step between teeth is a bump the eye can see.
- **Tension:** for cubic curves, handle length as a percentage of the distance to the point where both handles would meet. Equal values give even curves.
- **Problems:** arrows mark flaws. Move the pointer over an arrow to read it.
- **Other Layers:** outlines of the other masters.
- **Coordinates, Path Order, Hints, Grid:** drawing details.
- **Pixels:** the glyph as grey pixels at a chosen size, without hinting.

## Guides, notes, images

The context menu adds guides, anchors and notes. Drag a guide to move it; ⌥-drag turns it. **Glyph › Place Image…** puts a picture behind the outline. Images are linked, not stored in the document.

## Background

⌘J copies the outline to the background and ⇧⌘J swaps the two. Use it to compare versions.
