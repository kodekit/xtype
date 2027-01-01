// @name Interpolation Overview
// Finds glyphs whose masters differ in structure.
let bad = 0;
for (const n of font.names) {
  const g = font.glyph(n), m = g.layers.filter(l => font.masters.some(x => x.id === l.id)), key = l => l.paths.map(p => p.nodes.length).join(',') + '|' + l.components.map(c => c.base).join(',');
  if (new Set(m.map(key)).size > 1) { print(n + ': ' + m.map(key).join('  ≠  ')); bad++; }
}
print(bad ? `${bad} glyphs need attention` : 'All masters have the same structure.');
