// MomoPhys for the web: the same equations as src/momophys/model.py. MIT license.
// SI units; x = body's left, y = up, z = forward. Adult characters only.
(function (root) {
const G = 9.80665, REST = [0, -G, 0, 0, 0, 0, 0, 0, 0], HIP_X = 0.088;
const GARMENTS = { none: [1, 1, 1], shorts: [1.25, 1.15, 0.92], leggings: [1.7, 1.35, 0.78], jeans: [2.8, 1.9, 0.55], compression: [3.6, 2.2, 0.45] };
const GLUTE = { freq: 4.6, zeta: 0.17, normal: 1.5, couple: 0.55, volume: 1.2, travel: 0.045 };
const THIGH = { freq: 6.6, zeta: 0.20, normal: 1.4, couple: 0.50, volume: 1.5, travel: 0.028 };
const rad = Math.PI / 180, clamp = x => Math.min(1, Math.max(0, x));

function glutePoints(full, sign) {
  const depth = 0.070 + 0.034 * full, width = 0.074 + 0.012 * full, height = 0.088 + 0.010 * full;
  const cx = 0.084 + 0.004 * full, out = [];
  for (let r = 0; r < 5; r++) for (let c = 0; c < 5; c++) {
    const a = (-56 + 28 * c) * rad, b = (52 - 28 * r) * rad;
    const d = [Math.sin(a) * Math.cos(b), Math.sin(b), -Math.cos(a) * Math.cos(b)];
    const n = [sign * d[0] / width, d[1] / height, d[2] / depth], s = Math.hypot(...n);
    out.push({ p: [sign * (cx + width * d[0]), -0.035 + height * d[1], -0.060 + depth * d[2]], n: n.map(t => t / s),
      loose: Math.exp(-(((c - 1.9) / 2.3) ** 2) - ((r - 2.3) / 1.8) ** 2),
      near: [[r - 1, c], [r + 1, c], [r, c - 1], [r, c + 1]].filter(([i, j]) => i >= 0 && i < 5 && j >= 0 && j < 5).map(([i, j]) => 5 * i + j) });
  }
  return out;
}
function thighPoints(full, sign) {
  const out = [];
  for (let r = 0; r < 4; r++) {
    const radius = (0.083 - 0.0075 * r) * (0.90 + 0.22 * full);
    for (let c = 0; c < 8; c++) {
      const a = 45 * c * rad, d = [sign * Math.sin(a), 0, Math.cos(a)];
      const inner = Math.max(0, -Math.sin(a)), back = Math.max(0, -Math.cos(a));
      out.push({ p: [d[0] * radius, -0.09 - 0.075 * r, d[2] * radius], n: d,
        loose: (0.38 + 0.42 * inner + 0.34 * back) * [1, 0.92, 0.72, 0.42][r],
        near: [8 * r + (c + 1) % 8, 8 * r + (c + 7) % 8].concat([r - 1, r + 1].filter(i => i >= 0 && i < 4).map(i => 8 * i + c)) });
    }
  }
  return out;
}

class Patch {
  constructor(points, spec, full, garment, softness, damping, wall) {
    const [gk, gd, gt] = GARMENTS[garment];
    const base = (2 * Math.PI * spec.freq) ** 2 * (1.25 - 0.5 * full) * gk / softness;
    this.points = points; this.wall = wall; this.n = points.length;
    this.k = points.map(q => base / (0.12 + 0.88 * q.loose));
    this.c = this.k.map(k => 2 * spec.zeta * Math.sqrt(k / gk) * gd * damping);
    this.travel = points.map(q => spec.travel * (0.25 + 0.75 * q.loose) * (0.75 + 0.5 * full) * gt * Math.sqrt(softness));
    this.kn = spec.normal; this.kc = spec.couple * base; this.cc = 0.25 * spec.zeta * Math.sqrt(base); this.kv = spec.volume * base;
    this.reset();
  }
  reset() { this.u = new Float64Array(3 * this.n); this.v = new Float64Array(3 * this.n); this.w = new Float64Array(3 * this.n); this.last = null; }
  kick(vel) {
    const low = Math.min(...this.k);
    for (let i = 0; i < this.n; i++) for (let a = 0; a < 3; a++) this.v[3 * i + a] += low / this.k[i] * vel[a];
  }
  step(dt, drive, tense = 0) {
    const d1 = drive.slice(), d0 = this.last || d1, n = Math.max(1, Math.ceil(dt / 0.004 - 1e-9));
    this.last = d1;
    for (let i = 0; i < n; i++) { const q = (i + 0.5) / n; this.sub(dt / n, d0.map((a, j) => a + (d1[j] - a) * q), tense); }
    return this.u;
  }
  sub(h, [fx, fy, fz, wx, wy, wz, ax, ay, az], tense) {
    const { u, v, w, n } = this, fk = 1 + 2.2 * tense, fc = 1 + 0.8 * tense;
    let swell = 0;
    for (let i = 0; i < n; i++) { const m = this.points[i].n; swell += u[3 * i] * m[0] + u[3 * i + 1] * m[1] + u[3 * i + 2] * m[2]; }
    swell *= this.kv / n;
    for (let i = 0; i < n; i++) {
      const o = 3 * i, P = this.points[i], [nx, ny, nz] = P.n, x = u[o], y = u[o + 1], z = u[o + 2], vx = v[o], vy = v[o + 1], vz = v[o + 2];
      const rx = P.p[0] + x, ry = P.p[1] + y, rz = P.p[2] + z;
      const cx = wy * rz - wz * ry, cy = wz * rx - wx * rz, cz = wx * ry - wy * rx;
      let gx = fx - (ay * rz - az * ry) - (wy * cz - wz * cy) - 2 * (wy * vz - wz * vy);
      let gy = fy - (az * rx - ax * rz) - (wz * cx - wx * cz) - 2 * (wz * vx - wx * vz) + G;
      let gz = fz - (ax * ry - ay * rx) - (wx * cy - wy * cx) - 2 * (wx * vy - wy * vx);
      const s = (x * x + y * y + z * z) / this.travel[i] ** 2, k = this.k[i] * fk * (1 + s + s * s);
      const push = k * (this.kn - 1) * (x * nx + y * ny + z * nz) + swell, m = 1 / P.near.length;
      let sx = 0, sy = 0, sz = 0, tx = 0, ty = 0, tz = 0;
      for (const j of P.near) { sx += u[3 * j]; sy += u[3 * j + 1]; sz += u[3 * j + 2]; tx += v[3 * j]; ty += v[3 * j + 1]; tz += v[3 * j + 2]; }
      gx += -k * x - push * nx + this.kc * (sx * m - x) + this.cc * (tx * m - vx);
      gy += -k * y - push * ny + this.kc * (sy * m - y) + this.cc * (ty * m - vy);
      gz += -k * z - push * nz + this.kc * (sz * m - z) + this.cc * (tz * m - vz);
      if (this.wall) { const gap = this.wall * rx - 0.004; if (gap < 0) gx -= this.wall * 30000 * gap; }
      const e = 1 / (1 + h * this.c[i] * fc + h * h * k * (1 + s));
      w[o] = (vx + h * gx) * e; w[o + 1] = (vy + h * gy) * e; w[o + 2] = (vz + h * gz) * e;
    }
    for (let i = 0; i < n; i++) {
      const o = 3 * i, cap = 1.6 * this.travel[i], p = [0, 1, 2].map(a => u[o + a] + h * w[o + a]), size = Math.hypot(...p);
      for (let a = 0; a < 3; a++) {
        if (size > cap) { p[a] *= cap / size; w[o + a] = (p[a] - u[o + a]) / h; }
        u[o + a] = p[a]; v[o + a] = w[o + a];
      }
    }
  }
}

class LowerBody {
  constructor({ fullness = 0.5, garment = 'none', adult = false, softness = 1, damping = 1 } = {}) {
    if (adult !== true) throw Error('This model is for adult characters only. Pass adult: true to confirm.');
    if (!GARMENTS[garment]) throw Error('unknown garment ' + garment);
    const a = [fullness, garment, softness, damping];
    this.patches = { glute_L: new Patch(glutePoints(fullness, 1), GLUTE, ...a, 1), glute_R: new Patch(glutePoints(fullness, -1), GLUTE, ...a, -1),
      thigh_L: new Patch(thighPoints(fullness, 1), THIGH, ...a, 0), thigh_R: new Patch(thighPoints(fullness, -1), THIGH, ...a, 0) };
  }
  reset() { for (const p of Object.values(this.patches)) p.reset(); }
  // Drives are nine numbers in each bone's frame. Returns {patch: Float64Array xyzxyz...}, metres.
  step(dt, pelvis, left, right, { flex = [0, 0], hip = [0, 0] } = {}) {
    const p = this.patches, t = i => Math.min(1, clamp(flex[i]) + 0.35 * clamp(hip[i] / 1.6));
    return { glute_L: p.glute_L.step(dt, pelvis, t(0)), glute_R: p.glute_R.step(dt, pelvis, t(1)),
      thigh_L: p.thigh_L.step(dt, left, clamp(flex[0])), thigh_R: p.thigh_R.step(dt, right, clamp(flex[1])) };
  }
  heelStrike(side, strength = 1) { this.patches['thigh_' + side].kick([0, -0.45 * strength, 0]); this.patches['glute_' + side].kick([0, -0.32 * strength, 0]); }
}

// Pose per frame in, drive out. rotation = 3 rows of a matrix whose columns are left, up, forward.
class BoneTracker {
  constructor(smooth = 0.012) { this.smooth = smooth; this.reset(); }
  reset() { this.p = this.r = this.v = this.w = null; this.acc = [0, 0, 0]; this.alpha = [0, 0, 0]; }
  update(dt, p, r) {
    if (this.p) {
      const a = this.r, m = (i, j) => a[0][i] * r[0][j] + a[1][i] * r[1][j] + a[2][i] * r[2][j];
      const ax = [m(2, 1) - m(1, 2), m(0, 2) - m(2, 0), m(1, 0) - m(0, 1)], sine = Math.hypot(...ax) / 2;
      const f = sine < 1e-7 ? 0.5 : Math.atan2(sine, (m(0, 0) + m(1, 1) + m(2, 2) - 1) / 2) / (2 * sine);
      const v = p.map((x, i) => (x - this.p[i]) / dt), w = ax.map(x => x * f / dt);
      if (this.v) {
        const q = this.smooth > 0 ? 1 - Math.exp(-dt / this.smooth) : 1;
        this.acc = this.acc.map((o, i) => o + q * ((v[i] - this.v[i]) / dt - o));
        this.alpha = this.alpha.map((o, i) => o + q * ((w[i] - this.w[i]) / dt - o));
      }
      this.v = v; this.w = w;
    }
    this.p = p.slice(); this.r = r.map(x => x.slice());
    const f = [-this.acc[0], -this.acc[1] - G, -this.acc[2]];
    return [0, 1, 2].map(i => r[0][i] * f[0] + r[1][i] * f[1] + r[2][i] * f[2]).concat(this.w || [0, 0, 0], this.alpha);
  }
}
const api = { LowerBody, BoneTracker, Patch, REST, HIP_X, GARMENTS };
if (typeof module !== 'undefined' && module.exports) module.exports = api; else root.MomoPhys = api;
})(typeof self !== 'undefined' ? self : this);
