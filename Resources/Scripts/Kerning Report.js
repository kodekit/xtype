// @name Kerning Report
// Lists the strongest kerning pairs of the current master.
const k = font.info.kerning?.[font.master] || {}, all = [];
for (const a in k) for (const b in k[a]) all.push([a, b, k[a][b]]);
all.sort((x, y) => Math.abs(y[2]) - Math.abs(x[2]));
print(`${all.length} pairs`);
for (const [a, b, v] of all.slice(0, 40)) print(String(v).padStart(6), a, b);
