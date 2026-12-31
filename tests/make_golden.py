"""Reference output that the JavaScript and Godot ports are compared with."""
import json, math, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parents[1] / "src"))
from momophys import GRAVITY, LowerBody, PATCHES, ball, plane

def drive(t, k):
    s = lambda a, f, p=0.0: a * math.sin(f * t + p + k)
    return [s(6, 9), -GRAVITY + s(14, 17), s(5, 11, 1), s(2, 6), s(3, 5), s(1, 8), s(20, 9), s(25, 7), s(12, 10)]

def tilt(a):
    return [[math.cos(a), -math.sin(a), 0], [math.sin(a), math.cos(a), 0], [0, 0, 1]]

cases = []
for full, garment, soft, damp, contact in ((0.5, "none", 1, 1, 0), (1.0, "leggings", 1.6, 0.5, 1), (0.0, "jeans", 0.7, 1.5, 0), (0.7, "none", 1, 1, 1)):
    b, frames, extra = LowerBody(full, garment, adult=True, softness=soft, damping=damp), [], []
    for i in range(90):
        t, kw = i / 60, {}
        if contact:
            seat, hand = plane((0, 0, -0.19 + 0.05 * math.sin(3 * t)), (0, 0.2, 1)), ball((0.16, -0.16 + 0.05 * math.sin(4 * t), 0.02), 0.09)
            legs = tilt(-0.12 * math.sin(5 * t) ** 2), tilt(0.09 * math.sin(5 * t) ** 2)
            kw = dict(touch={"glute_L": [seat], "glute_R": [seat], "thigh_L": [hand]}, legs=legs)
            extra.append(dict(seat=seat, hand=hand, legs=legs))
        if i == 40:
            b.heel_strike("L")
        m = b.step(1 / 60, *[drive(t, k) for k in range(3)], flex=(0.0, 0.5), hip=(0.8, 0.0), **kw)
        if i % 10 == 9:
            frames.append(dict(u=[[x for p in m[n] for x in p] for n in PATCHES], force=[b.patches[n].force for n in PATCHES]))
    if contact:
        assert all(max(f["force"][k] for f in frames) > 0 for k in range(4)), "every region should be touched"
    cases.append(dict(fullness=full, garment=garment, softness=soft, damping=damp, frames=frames, extra=extra))
drives = [[drive(i / 60, k) for k in range(3)] for i in range(90)]
Path(__file__).with_name("golden.json").write_text(json.dumps(dict(drives=drives, cases=cases)))
