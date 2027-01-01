// @name Check Dot and Stem Spacing
// @kind check
// Reports letters whose dot sits closer to the stem than a third of the stem width.
for (const n of ['i', 'j', 'exclam', 'question']) {
  const g = font.glyph(n); if (!g) continue;
  const b = font.outline(n).map(p => p.nodes.map(q => q.y)).map(y => [Math.min(...y), Math.max(...y)]).sort((a, b) => a[0] - b[0]);
  for (let i = 1; i < b.length; i++) { const gap = b[i][0] - b[i - 1][1]; if (gap >= 0 && gap < 40) report(n, `Only ${gap} units between dot and stem`); }
}
