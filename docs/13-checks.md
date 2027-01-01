# 13 Checks

The Check workspace tests the whole font in the background after every change. Click a glyph name to jump to the problem. **Fix** repairs one kind, **Fix All** everything that can be repaired safely. Both can be undone.

| Check | Why it matters | Fix |
|---|---|---|
| Missing extremes (`extremes`) | Curves need nodes at their outermost points for hinting and exact bounds. | Automatic |
| Fractional coordinates (`fractional`) | Coordinates off the grid move on export. | Automatic |
| Nearly smooth connection (`kink`) | Two segments meet at an angle of less than 8° but not smoothly. | Automatic |
| Zero-length segment (`empty-segment`) | Two nodes sit on the same spot. | Automatic |
| Very short segment (`short-segment`) | Segments shorter than 0.4% of the em are usually leftovers. | By hand |
| Redundant node (`collinear`) | A node in the middle of a straight line has no effect. | Automatic |
| Almost straight line (`semi-straight`) | A line misses horizontal or vertical by 1–3 units. | Automatic |
| Retracted handle (`zero-handle`) | One handle sits on its node; the curve has uneven curvature. | Automatic |
| Handles cross (`crossed-handles`) | Handles longer than their meeting point make the curve bulge. | Automatic |
| Inflection in a segment (`inflection`) | An S-curve in one segment is hard to control and hint. | By hand |
| Curvature jump (`curvature`) | Curvature changes abruptly at a smooth node. The eye sees this as a bump. | Automatic |
| Spike (`spike`) | A very sharp point that overshoots when rendered. | By hand |
| Open path (`open-path`) | Open paths without a stroke are not exported. | Automatic |
| Path direction (`direction`) | Outer contours should run counter-clockwise, counters clockwise. | Automatic |
| Duplicate path (`duplicate-path`) | Two identical contours lie on top of each other. | Automatic |
| Stray node (`stray`) | A path with fewer than two on-curve nodes. | Automatic |
| Outside the alignment zone (`zone`) | A horizontal extreme misses a zone by a few units. | By hand |
| Stem differs from the standard (`stem`) | A stem is close to, but not at, the master's standard stem. | By hand |
| Broken component (`component`) | The component's base glyph is missing or refers back to itself. | Automatic |
| Missing anchor (`anchor`) | Accented composites need matching anchors. | By hand |
| Incompatible masters (`interpolation`) | The layers cannot interpolate. | By hand |
| Interpolation kink (`direction-kink`) | A smooth node does not stay smooth between masters. | By hand |
| Unicode value (`unicode`) | Missing, duplicate or unexpected code points. | Automatic |
| Glyph name (`name`) | Names must be valid in OpenType feature code. | By hand |
| Space glyphs (`space`) | Space and no-break space should exist and match. | Automatic |
| .notdef (`notdef`) | A visible .notdef shows readers that a character is missing. | By hand |
| Mark with width (`mark-width`) | Non-spacing marks should have zero advance after positioning. | By hand |
| Figure widths (`figure-width`) | Default figures have different advance widths. | By hand |
| Paired punctuation (`paired-width`) | Opening and closing forms differ in width. | By hand |
| Negative width (`negative-width`) | Advance widths cannot be negative. | Automatic |
| Metrics out of date (`metrics-keys`) | Sidebearings no longer match their metrics keys. | Automatic |
| Vertical metrics (`vertical-metrics`) | Glyphs are taller than the clipping height. | By hand |
| Orphaned kerning (`kern-orphan`) | Kerning refers to glyphs or groups that do not exist. | Automatic |
| Extreme kerning (`kern-size`) | The value is larger than a third of the em. | By hand |
| Axes and masters (`axis`) | Axis ranges, defaults and masters must agree. | By hand |
| Instances (`instance`) | Names and locations of instances. | By hand |
| Feature code (`feature`) | The code does not compile. | By hand |
| Font information (`info`) | Names and legal data shown to users. | By hand |

Curvature notes appear often in well-made fonts. Treat them as hints for display sizes. Automatic fixes change single masters; check **Incompatible masters** afterwards.

Script plugins can add checks of their own. Use **Run Script Checks**. See [Scripts](16-scripting.md).
