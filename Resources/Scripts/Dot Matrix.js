// @name Dot Matrix
// @kind filter
// Rebuilds the outline from round dots.
const step = 50, size = 42;
function inside(polys, x, y) { let w = 0; for (const p of polys) for (let i = 0; i < p.length; i++) { const a = p[i], b = p[(i + 1) % p.length]; if (a.y <= y !== b.y <= y && x < a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y)) w += b.y > a.y ? 1 : -1; } return w !== 0; }
function filter(layer) {
  if (!layer.paths.length) return;
  // Split curves finely by simplifying them to short segments first
  const polys = paths('roughen', paths('removeOverlap', layer.paths), 10, 0, 0).map(p => p.nodes.filter(n => n.type !== 'off'));
  const xs = polys.flat().map(n => n.x), ys = polys.flat().map(n => n.y); const out = [];
  for (let y = Math.floor(Math.min(...ys) / step) * step; y <= Math.max(...ys); y += step) for (let x = Math.floor(Math.min(...xs) / step) * step; x <= Math.max(...xs); x += step) if (inside(polys, x + step / 2, y + step / 2)) out.push(...paths('ellipse', [], x + (step - size) / 2, y + (step - size) / 2, x + (step + size) / 2, y + (step + size) / 2));
  layer.paths = out;
}
