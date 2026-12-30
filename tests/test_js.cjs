const { LowerBody } = require('../momophys.js'), g = require('./golden.json');
let worst = 0;
for (const c of g.cases) {
  const b = new LowerBody({ ...c, adult: true });
  g.drives.forEach((d, i) => {
    if (i === 40) b.heelStrike('L');
    const m = b.step(1 / 60, ...d, { flex: [0, 0.5], hip: [0.8, 0] });
    if (i % 10 === 9) ['glute_L', 'glute_R', 'thigh_L', 'thigh_R'].forEach((n, k) => c.frames[(i - 9) / 10][k].forEach((x, j) => worst = Math.max(worst, Math.abs(x - m[n][j]))));
  });
}
console.log('JS vs Python, worst difference:', worst, 'm');
if (!(worst < 1e-9)) process.exit(1);
