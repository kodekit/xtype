// @name Spacing String
// Puts each selected glyph between n and H in the editor: nnanna HHaHHa …
const sel = font.selection.length ? font.selection : ['a'];
font.show(sel.map(n => `nn/${n} nn/${n} oo HH/${n} HH`).join('\n'));
