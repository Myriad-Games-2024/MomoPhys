"""Boil the finite element models down to a few vibration shapes and write them into the library: python export.py

Writes src/momophys/_shapes.py and the marked blocks in momophys.js and godot/momo_phys.gd.
Shapes come from fullness 0.5; other sizes keep the shapes and scale the frequencies (checked in validate.py).
"""
import re
from pathlib import Path

import numpy as np
import scipy.sparse as sp

import fem

ROOT = Path(__file__).resolve().parents[1]
COUNT = {"glute": 12, "thigh": 16}


def reduce(solid, count, pool=60):
    s, ids = solid(0.5)
    hz, v = s.modes(pool)
    full = np.zeros((3 * s.n, pool))
    full[s.free] = v
    shape = full.reshape(s.n, 3, pool)
    w2 = (2 * np.pi * hz) ** 2
    push = np.einsum("iam,i->ma", shape, s.mass)                      # answer to a uniform acceleration
    size = np.array([np.linalg.norm(np.outer(shape[ids, :, m], push[m] / w2[m])) for m in range(pool)])
    keep = np.sort(np.argsort(-size)[:count])
    sh = shape[:, :, keep]
    spin = np.einsum("iam,i,ib->mab", sh, s.mass, s.x)                # answer to an acceleration that grows with x
    eps = np.zeros((3, 3, 3))
    for a, b, c in ((0, 1, 2), (1, 2, 0), (2, 0, 1)):
        eps[a, b, c], eps[a, c, b] = 1, -1
    curl = np.einsum("iam,i,acb,ibn->mnc", sh, s.mass, eps, sh, optimize=True)  # Coriolis coupling
    # dents: how far the patch of skin around each point yields to 1 N spread over the patch around each other
    # point, beyond what the kept shapes do. Patches are tents reaching to the neighbours, on the finer mesh
    fine, at = solid(0.5, 2)
    wide = patches(fine, at, count == COUNT["thigh"])
    from scipy.sparse.linalg import splu
    F = wide.reshape(3 * fine.n, -1)
    u = np.zeros_like(F)
    u[fine.free] = splu(sp.csc_matrix(fine.K)).solve(F[fine.free])
    whole = F.T @ u
    # the kept shapes, felt through the same patches of the coarser mesh
    pn = patches(s, ids, count == COUNT["thigh"]).reshape(3 * s.n, -1).T @ sh.reshape(3 * s.n, -1)
    dent = whole - pn @ np.diag(1 / w2[keep]) @ pn.T
    low, axes = np.linalg.eigh((dent + dent.T) / 2)
    dent = axes @ np.diag(np.maximum(low, low.max() * 0.01)) @ axes.T
    first = [solid(f)[0].modes(1)[0][0] for f in (0, 0.5, 1)]
    return dict(modes=count, w2=w2[keep], scale=np.array(first) / first[1], shape=sh[ids].reshape(-1), push=push[keep].reshape(-1),
                spin=spin.reshape(-1), curl=curl.reshape(-1), dent=((dent + dent.T) / 2).reshape(-1))


def patches(s, ids, round_):
    """(nodes, 3, points): 1 N along the normal of each point, spread like a tent over the skin around it."""
    grid = np.arange(s.n).reshape(s.grid)[:, :, -1]
    out = np.zeros((s.n, 3, len(ids)))
    where = {n: (i, j) for i, row in enumerate(grid) for j, n in enumerate(row)}
    steps = (s.step, s.step)
    area = skin_area(s, grid, round_)
    for k, n in enumerate(ids):
        i0, j0 = where[n]
        w, nodes = [], []
        for i in range(-steps[0] + 1, steps[0]):
            for j in range(-steps[1] + 1, steps[1]):
                a, b = i0 + i, j0 + j
                if round_:
                    a %= grid.shape[0]
                if 0 <= a < grid.shape[0] and 0 <= b < grid.shape[1]:
                    w.append((1 - abs(i) / steps[0]) * (1 - abs(j) / steps[1]))
                    nodes.append((a, b))
        w = np.array(w) * np.array([np.linalg.norm(area[q]) for q in nodes])
        for q, x in zip(nodes, w / w.sum()):
            out[grid[q], :, k] += x * area[q] / np.linalg.norm(area[q])
    return out


def skin_area(s, grid, round_):
    """Outward area vector of each skin node."""
    x = s.x[grid]
    if round_:
        x = np.concatenate([x[-1:], x, x[:1]])
        a, b = x[2:] - x[:-2], np.gradient(x, axis=1)[1:-1] * 2
    else:
        a, b = np.gradient(x, axis=0) * 2, np.gradient(x, axis=1) * 2
    v = np.cross(a, b) / 4
    c = s.x[grid] - s.x.mean(0)
    return v * np.sign((v * c).sum(-1).mean())


def number(x):
    t = f"{x:.4g}"
    return re.sub(r"^(-?)0\.", r"\1.", t) if "e" not in t else t


if __name__ == "__main__":
    data = dict(glute=reduce(fem.buttock, COUNT["glute"]), thigh=reduce(fem.thigh, COUNT["thigh"]))
    for k, d in data.items():
        print(k, {q: np.size(v) for q, v in d.items()}, np.round(np.sqrt(d["w2"]) / 2 / np.pi, 2), "scale", np.round(d["scale"], 3))

    def text(gd):
        rows = []
        for k, d in data.items():
            rows.append(f'"{k}": {{"modes": {d["modes"]},')
            for q in ("w2", "scale", "shape", "push", "spin", "curl", "dent"):
                vals = [number(x) for x in d[q]]
                if gd:
                    vals = [v.replace("-.", "-0.") if v.startswith("-.") else "0" + v if v.startswith(".") else v if "." in v or "e" in v else v + ".0" for v in vals]
                rows.append(f'"{q}": [' + ",\n".join(",".join(vals[i:i + 24]) for i in range(0, len(vals), 24)) + "],")
            rows.append("},")
        return "\n".join(rows)
    (ROOT / "src/momophys/_shapes.py").write_text('"""Written by science/export.py from the finite element models. Do not edit."""\nSHAPES = {\n' + text(False) + "\n}\n")
    for f, a, b, gd in (("momophys.js", "// <shapes>", "// </shapes>", False), ("godot/momo_phys.gd", "# <shapes>", "# </shapes>", True)):
        p = ROOT / f
        s = p.read_text()
        head = "const SHAPES = {\n" if not gd else "const SHAPES := {\n"
        i, j = s.index(a) + len(a), s.index(b)
        p.write_text(s[:i] + "\n" + head + text(gd) + ("\n};\n" if not gd else "\n}\n") + s[j:])
