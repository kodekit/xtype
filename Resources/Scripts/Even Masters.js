// @name Check Advance Widths Across Masters
// @kind check
// Reports glyphs whose width shrinks while the weight grows, which is often a slip.
const m = font.info.masters.filter(x => x.location?.wght !== undefined).sort((a, b) => a.location.wght - b.location.wght);
if (m.length > 1) for (const n of font.names) {
  const g = font.glyph(n), w = m.map(x => g.layer(x.id)?.width).filter(x => x);
  if (w.length > 1 && w[w.length - 1] < w[0] * 0.9) report(n, `Width falls from ${w[0]} to ${w[w.length - 1]} as weight grows`, 'info');
}
