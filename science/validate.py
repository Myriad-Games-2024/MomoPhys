"""Check the library against finite element runs it was not made from: python validate.py [old model.py]

Motions with turning, sizes between and beyond the one the shapes came from, a finer mesh, and pressing with a flat board.
Stretch stiffening is switched off here: the finite element models are linear.
"""
import importlib.util
import json
import sys
from pathlib import Path

import numpy as np
import scipy.sparse as sp
from scipy.sparse.linalg import splu

import fem

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))
from momophys import GRAVITY, LowerBody, plane  # noqa: E402
from momophys.model import ZETA  # noqa: E402

FPS = 240
REST = (0.0,) * 9


def motions(T=3.0):
    t = np.arange(int(T * FPS)) / FPS
    on, o = np.clip(t / 0.4, 0, 1), np.zeros_like(t)
    def osc(amp, hz, ph=0.0):                                    # position amplitude -> position, speed, acceleration
        w = 2 * np.pi * hz
        return amp * np.sin(w * t + ph) * on, amp * w * np.cos(w * t + ph) * on, -amp * w * w * np.sin(w * t + ph) * on
    yaw, roll = osc(0.13, 1.38), osc(0.05, 1.38, 1)
    jog = np.stack([-osc(0.012, 1.38, .5)[2], -GRAVITY - osc(0.036, 2.76)[2], o, o, yaw[1], roll[1], o, yaw[2], roll[2]], 1)
    hit = np.where((t > 0.5) & (t < 0.56), np.sin((t - 0.5) / 0.06 * np.pi), 0) * 4 * GRAVITY
    landing = np.stack([o, -GRAVITY - hit, 0.3 * hit, o, o, o, o, o, o], 1)
    y2 = osc(0.42, 1.7)
    twist = np.stack([-osc(0.03, 0.85)[2], o - GRAVITY, o, o, y2[1], o, o, y2[2], o], 1)
    return dict(jog=jog, landing=landing, twist=twist)


def reference(s, ids, zeta, drive):
    """Newmark (average acceleration) on the full model, forces from the turning frame at every node."""
    f1, h = s.modes(1)[0][0], 1 / FPS
    C = s.K * (2 * zeta / (2 * np.pi * f1))
    M = sp.diags(s.m)
    lu = splu(sp.csc_matrix(M + h / 2 * C + h * h / 4 * s.K))
    u, v = np.zeros(3 * s.n), np.zeros(3 * s.n)
    a, out = np.zeros(len(s.free)), []
    d0 = drive[0]
    for d in drive:
        f, w, al = d[:3] + [0, GRAVITY, 0], d[3:6], d[6:]
        r = s.x + u.reshape(-1, 3)
        acc = f - np.cross(al, r) - np.cross(w, np.cross(w, r)) - 2 * np.cross(w, v.reshape(-1, 3))
        F = (acc * s.mass[:, None]).ravel()[s.free]
        uf, vf = u[s.free], v[s.free]
        up, vp = uf + h * vf + h * h / 4 * a, vf + h / 2 * a
        a = lu.solve(F - C @ vp - s.K @ up)
        u[s.free], v[s.free] = up + h * h / 4 * a, vp + h / 2 * a
        out.append(u.reshape(-1, 3)[ids])
    return np.array(out)


def library(kind, full, drive, cls=LowerBody):
    b = cls(full, adult=True)
    p = b.patches[kind + "_L"]
    if isinstance(p.travel, list):
        p.travel, p.wall = [9.0] * len(p.rest), 0
    else:
        p.size, p.wall, p.room = [0.0] * p.modes, [], 9
    return np.array([np.array(p.step(1 / FPS, d)) for d in drive])


def error(a, b):
    return float(np.linalg.norm(a - b) / np.linalg.norm(b))


def board(s, ids, axis, depth):
    """Rigid, slippery board pushed `depth` into the surface along -axis: force (N) from all surface nodes."""
    skin = np.arange(s.n).reshape(-1, SKIN[0])[:, -1]
    skin = skin[np.isin(3 * skin, s.free)]
    pos = {d: i for i, d in enumerate(s.free)}
    F = np.zeros((len(s.free), len(skin)))
    for j, i in enumerate(skin):
        F[pos[3 * i + axis], j] = 1
    U = splu(s.K).solve(F)
    flex = U[[pos[3 * i + axis] for i in skin]]                   # m per N between surface nodes
    x = s.x[skin, axis]
    want = x.min() + depth - x                                     # how far each must move (+axis)
    p = np.zeros(len(skin))
    for _ in range(400):
        for i in range(len(p)):
            p[i] = max(0, p[i] + (want[i] - flex[i] @ p) / flex[i, i])
    return p.sum()


if __name__ == "__main__":
    old = None
    if len(sys.argv) > 1:
        spec = importlib.util.spec_from_file_location("old", sys.argv[1])
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        old = mod.LowerBody
    res, curves = {}, {}
    for kind, make in (("glute", fem.buttock), ("thigh", fem.thigh)):
        for full, refine in ((0.5, 1), (0.25, 1), (1.0, 1), (0.5, 2)):
            s, ids = make(full, refine)
            for name, d in motions(3.0 if refine == 1 else 1.5).items():
                ref, new = reference(s, ids, ZETA[kind], d), library(kind, full, d)
                row = dict(new=error(new, ref), peak_mm=float(1000 * np.linalg.norm(ref, axis=2).max()))
                if old:
                    row["old"] = error(library(kind, full, d, old), ref)
                    if full == 0.5 and refine == 1 and name in ("jog", "landing"):
                        i = 12 if kind == "glute" else 14
                        curves[f"{kind} {name}"] = [(1000 * c[:, i, 1]).round(3).tolist() for c in (ref, new, library(kind, full, d, old))]
                res[f"{kind} fullness {full} mesh x{refine} {name}"] = row
                print(f"{kind} {full} x{refine} {name:8s}", {k: round(v, 3) for k, v in row.items()}, flush=True)
    press = []
    for refine in (1, 2):
        s, ids = fem.buttock(0.5, refine)
        SKIN = (5 * refine + 1,)
        press.append([float(board(s, ids, 2, mm / 1000)) for mm in (5, 10, 15, 20, 30)])
        print("board, full model x%d:" % refine, np.round(press[-1], 2), "N", flush=True)
    b = LowerBody(0.5, adult=True)
    p = b.patches["glute_L"]
    p.size, z0, lib = [0.0] * p.modes, min(r[2] for r in p.rest), []
    for mm in (5, 10, 15, 20, 30):
        for i in range(240):
            p.step(1 / 120, (0, -GRAVITY, 0) + (0,) * 6, 0, [plane((0, 0, z0 + min(1, i / 120) * mm / 1000), (0, 0, 1))])
        lib.append(p.force)
    print("board, library:", np.round(lib, 2), "N")
    Path(__file__).with_name("validation.json").write_text(json.dumps(dict(errors=res, board_mm=[5, 10, 15, 20, 30], board_full=press, board_library=lib, curves=curves)))
