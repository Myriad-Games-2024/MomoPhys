const { LowerBody } = require('../momophys.js'), g = require('./golden.json'), N = ['glute_L', 'glute_R', 'thigh_L', 'thigh_R'];
let worst = 0, push = 0;
for (const c of g.cases) {
  const b = new LowerBody({ ...c, adult: true });
  g.drives.forEach((d, i) => {
    const e = c.extra[i], kw = e ? { touch: { glute_L: [e.seat], glute_R: [e.seat], thigh_L: [e.hand] }, legs: e.legs } : {};
    if (i === 40) b.heelStrike('L');
    const m = b.step(1 / 60, ...d, { flex: [0, 0.5], hip: [0.8, 0], ...kw });
    if (i % 10 === 9) N.forEach((n, k) => {
      const f = c.frames[(i - 9) / 10];
      f.u[k].forEach((x, j) => worst = Math.max(worst, Math.abs(x - m[n][j])));
      push = Math.max(push, Math.abs(f.force[k] - b.patches[n].force));
    });
  });
}
console.log('JS vs Python, worst difference:', worst, 'm,', push, 'N');
if (!(worst < 1e-9 && push < 1e-6)) process.exit(1);
