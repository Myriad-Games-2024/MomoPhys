"""Finite element models of one buttock and one thigh (linear elastic, nearly incompressible, 8-node bricks).

Reference for export.py and validate.py. Mean-dilatation (B-bar) elements, lumped mass, the skeleton side held still.
Units m, kg, s, Pa. Same frames as the library.
"""
import numpy as np
import scipy.sparse as sp
from scipy.sparse.linalg import eigsh, splu

G_SHEAR = 1100.0   # Pa. In vivo gluteal: skin/fat 1182, muscle 1025 (Then et al. 2007, long-term modulus)
G_THIGH = 3700.0   # Pa. Relaxed vastus medialis, 3.67-3.69 kPa (Bensamoun et al. 2008, Debernard et al. 2013)
NU = 0.49
RHO = 1000.0       # kg/m^3, between fat (~920) and muscle (~1060)


def bricks(shape):
    idx = np.arange(np.prod(shape)).reshape(shape)
    c = [idx[i:shape[0] - 1 + i or None, j:shape[1] - 1 + j or None, k:shape[2] - 1 + k or None].ravel()
         for i, j, k in ((0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0), (0, 0, 1), (1, 0, 1), (1, 1, 1), (0, 1, 1))]
    return np.stack(c, 1)


SIGN = np.array([(-1, -1, -1), (1, -1, -1), (1, 1, -1), (-1, 1, -1), (-1, -1, 1), (1, -1, 1), (1, 1, 1), (-1, 1, 1)], float)


class Solid:
    def __init__(self, nodes, cells, fixed, g=G_SHEAR, nu=NU, rho=RHO):
        self.x, n = nodes, len(nodes)
        X = nodes[cells]                                     # (e, 8, 3)
        q = SIGN / np.sqrt(3)
        grads, vols = [], []
        for p in q:
            dN = SIGN * np.stack([(1 + p[1] * SIGN[:, 1]) * (1 + p[2] * SIGN[:, 2]), (1 + p[0] * SIGN[:, 0]) * (1 + p[2] * SIGN[:, 2]),
                                  (1 + p[0] * SIGN[:, 0]) * (1 + p[1] * SIGN[:, 1])], 1) / 8
            J = np.einsum("na,enb->eab", dN, X)
            det = np.linalg.det(J)
            grads.append(np.einsum("eab,nb->ena", np.linalg.inv(J), dN))
            vols.append(det)
        vols = np.array(vols)
        flip = np.sign(vols.mean(0))
        vols = vols * flip
        assert (vols > 0).all(), "bad element"
        V = vols.sum(0)
        mean = sum(v[:, None, None] * d for v, d in zip(vols, grads)) / V[:, None, None]
        g = np.broadcast_to(np.asarray(g, float), len(cells))
        lam = 2 * g * nu / (1 - 2 * nu)
        K = np.zeros((len(cells), 24, 24))
        for v, d in zip(vols, grads):                        # deviatoric part point by point, volume change averaged
            B = np.zeros((len(cells), 6, 24))
            for a in range(3):
                B[:, a, a::3] = d[:, :, a]
            for r, (a, b) in enumerate(((0, 1), (1, 2), (2, 0))):
                B[:, 3 + r, a::3], B[:, 3 + r, b::3] = d[:, :, b], d[:, :, a]
            div, bar = d.reshape(-1, 24), mean.reshape(-1, 24)
            for a in range(3):
                B[:, a] += (bar - div) / 3
            D = g[:, None, None] * np.diag([2.0] * 3 + [1.0] * 3)
            D[:, :3, :3] += lam[:, None, None]
            K += np.einsum("e,eia,eij,ejb->eab", v, B, D, B, optimize=True)
        dof = (3 * cells[:, :, None] + np.arange(3)).reshape(-1, 24)
        K = sp.csc_matrix((K.ravel(), (np.repeat(dof, 24, 1).ravel(), np.tile(dof, (1, 24)).ravel())), (3 * n, 3 * n))
        m = np.zeros(n)
        np.add.at(m, cells.ravel(), np.repeat(V * rho / 8, 8))
        self.free = np.flatnonzero(np.repeat(~fixed, 3))
        self.mass, self.moving = m, m[~fixed].sum()
        self.K, self.m, self.n = K[self.free][:, self.free], np.repeat(m, 3)[self.free], n

    def modes(self, k=6):
        w, v = eigsh(self.K, k, sp.diags(self.m), sigma=0)
        return np.sqrt(w) / (2 * np.pi), v

    def shake(self, hz, zeta, f1):
        """Complex displacement per unit (m/s^2) of body force along x, y, z: (nodes, 3 components, 3 directions).
        Damping proportional to stiffness, ratio zeta at f1."""
        w = 2 * np.pi * hz
        A = self.K * (1 + 1j * w * zeta / (np.pi * f1)) - sp.diags(self.m * w * w)
        F = np.zeros((len(self.free), 3), complex)
        for a in range(3):
            F[self.free % 3 == a, a] = self.m[self.free % 3 == a]
        u = np.zeros((3 * self.n, 3), complex)
        u[self.free] = splu(sp.csc_matrix(A)).solve(F)
        return u.reshape(self.n, 3, 3)


def on_grid(solid, grid, step):
    solid.grid, solid.step = grid, step       # nodes laid out as (around, along, depth); mesh steps between points
    return solid


def buttock(full, refine=1):
    """One left cheek: the library's ellipsoid outside, muscle origin and bone inside. Returns Solid, node ids of the 25 points."""
    depth, width, height = 0.070 + 0.034 * full, 0.074 + 0.012 * full, 0.088 + 0.010 * full
    centre = np.array([0.084 + 0.004 * full, -0.035, -0.060])
    s = 14 / refine
    a, b, t = np.arange(-70, 70.1, s), np.arange(66, -74.1, -s), np.linspace(0, 1, 5 * refine + 1)
    A, B, T = np.meshgrid(np.radians(a), np.radians(b), t, indexing="ij")
    d = np.stack([np.sin(A) * np.cos(B), np.sin(B), -np.cos(A) * np.cos(B)], -1)
    # soft layer: ~65-80 mm at the middle, ~20 mm at the rim
    thick = 0.22 + 0.56 * np.cos(A * 90 / 74) * np.cos((B + np.radians(4)) * 90 / 74)
    r = 1 - thick * (1 - T)
    x = centre + d * r[..., None] * np.array([width, height, depth])
    fixed = np.zeros(A.shape, bool)
    fixed[:, :, 0] = fixed[[0, -1]] = True
    fixed[:, [0, -1]] = True
    ids = np.arange(A.size).reshape(A.shape)
    pts = [ids[round((-56 + 28 * c + 70) / s), round((66 - (52 - 28 * r_)) / s), -1] for r_ in range(5) for c in range(5)]
    return on_grid(Solid(x.reshape(-1, 3), bricks(A.shape), fixed.ravel()), A.shape, 2 * refine), np.array(pts)


def thigh(full, refine=1):
    """One left thigh around an off-centre femur (front and outer side). Returns Solid, node ids of the 32 points."""
    s = 0.0375 / refine
    y = -0.015 - np.arange(0, 0.3751, s)
    a, t = np.radians(np.arange(0, 360, 22.5 / refine)), np.arange(6 * refine + 1)
    A, Y, T = np.meshgrid(a, y, t, indexing="ij")
    R = (0.083 - 0.0075 * (-Y - 0.09) / 0.075) * (0.90 + 0.22 * full)
    out = np.stack([np.sin(A) * R, Y, np.cos(A) * R], -1)
    core = np.stack([0.010 + 0.014 * np.sin(A), Y, 0.012 + 0.014 * np.cos(A)], -1)
    # fat over muscle: 17 mm at half fullness (women, distal thigh: 16.7 mm), thicker on the inside and back
    fat = (0.009 + 0.016 * full) * (1 + 0.45 * np.maximum(0, -np.sin(A)) + 0.35 * np.maximum(0, -np.cos(A))) * (1 + 0.8 * (Y + 0.2))
    span = np.linalg.norm(out - core, axis=-1)
    half, border = 3 * refine, 1 - fat / span
    t = np.where(T <= half, border * T / half, border + (1 - border) * (T - half) / half)
    x = core + (out - core) * t[..., None]
    shape = A.shape
    fixed = np.zeros(shape, bool)
    fixed[:, :, 0] = True
    fixed[:, [0, -1]] = True
    ids = np.arange(A.size).reshape(shape)
    cells = bricks((shape[0] + 1, *shape[1:]))
    wrap = np.concatenate([ids, ids[:1]]).ravel()
    pts = [ids[2 * refine * c, round(0.075 * (r + 1) / s), -1] for r in range(4) for c in range(8)]
    layer = np.concatenate([T, T[:1]]).ravel()[cells].mean(1)
    solid = Solid(x.reshape(-1, 3), wrap[cells], fixed.ravel(), np.where(layer < half, G_THIGH, G_SHEAR))
    return on_grid(solid, shape, 2 * refine), np.array(pts)


if __name__ == "__main__":
    for name, f in (("buttock", buttock), ("thigh", thigh)):
        for full in (0, 0.5, 1):
            for refine in (1, 2):
                s, p = f(full, refine)
                hz, _ = s.modes()
                g = s.shake(0, 0.0, hz[0]).real * 9.80665 * 1000
                print(f"{name} fullness {full} refine {refine}: {s.n} nodes, {s.moving:.2f} kg, modes {np.round(hz, 2)} Hz, "
                      f"1 g sag at the loosest point {np.round([np.abs(g[p, k, k]).max() for k in range(3)], 1)} mm (x, y, z)")
