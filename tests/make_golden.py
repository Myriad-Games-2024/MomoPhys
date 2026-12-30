"""Reference output that the JavaScript and Godot ports are compared with."""
import json, math, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parents[1] / "src"))
from momophys import GRAVITY, LowerBody, PATCHES

def drive(t, k):
    s = lambda a, f, p=0.0: a * math.sin(f * t + p + k)
    return [s(6, 9), -GRAVITY + s(14, 17), s(5, 11, 1), s(2, 6), s(3, 5), s(1, 8), s(20, 9), s(25, 7), s(12, 10)]

cases = []
for full, garment, soft, damp in ((0.5, "none", 1, 1), (1.0, "leggings", 1.6, 0.5), (0.0, "jeans", 0.7, 1.5)):
    b, frames = LowerBody(full, garment, adult=True, softness=soft, damping=damp), []
    for i in range(90):
        d = [drive(i / 60, k) for k in range(3)]
        if i == 40:
            b.heel_strike("L")
        m = b.step(1 / 60, *d, flex=(0.0, 0.5), hip=(0.8, 0.0))
        if i % 10 == 9:
            frames.append([[x for p in m[n] for x in p] for n in PATCHES])
    cases.append(dict(fullness=full, garment=garment, softness=soft, damping=damp, frames=frames))
drives = [[drive(i / 60, k) for k in range(3)] for i in range(90)]
Path(__file__).with_name("golden.json").write_text(json.dumps(dict(drives=drives, cases=cases)))
