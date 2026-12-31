"""Draw docs/validation.png from validation.json (needs matplotlib)."""
import json
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

HERE = Path(__file__).parent
d = json.loads((HERE / "validation.json").read_text())
INK, SOFT, BLUE, ORANGE = "#191919", "#666666", "#257de0", "#f47230"
plt.rcParams.update({"font.family": "sans-serif", "font.sans-serif": ["Inter", "DejaVu Sans"], "font.size": 12, "text.color": INK,
                     "axes.edgecolor": "#cccccc", "xtick.color": SOFT, "ytick.color": SOFT, "axes.labelcolor": SOFT})
fig, ax = plt.subplots(1, 3, figsize=(16.5, 4.8), gridspec_kw=dict(width_ratios=[1.35, 1, 1], wspace=0.42))
for a in ax:
    a.spines[["top", "right"]].set_visible(False)
    a.set_axisbelow(True)
    a.tick_params(length=0)

ref, new, old = (np.array(c) for c in d["curves"]["glute landing"])
t = np.arange(len(ref)) / 240 - 0.5
m = (t > -0.05) & (t < 0.85)
a = ax[0]
a.axhline(0, color="#dddddd", lw=1)
a.plot(t[m], old[m], color=ORANGE, lw=2, label="MomoPhys 0.1 (by eye)")
a.plot(t[m], new[m], color=BLUE, lw=2.4, label="MomoPhys 0.2")
a.plot(t[m], ref[m], color=INK, lw=1.6, ls=(0, (2, 2)), label="Full finite element model")
a.set_title("A hard landing: middle of the cheek", loc="left", fontsize=13, fontweight="bold")
a.set_xlabel("seconds after touchdown")
a.set_ylabel("up and down, mm")
a.legend(frameon=False, loc="lower right", labelcolor=INK)

a = ax[1]
rows = [(k, n) for k in ("glute", "thigh") for n in ("jog", "landing", "twist")]
y = np.arange(6)[::-1] + np.repeat([0.5, 0], 3)
for off, key, col, lab in ((0.19, "old", ORANGE, "0.1 (by eye)"), (-0.19, "new", BLUE, "0.2")):
    v = [100 * d["errors"][f"{k} fullness 0.5 mesh x1 {n}"][key] for k, n in rows]
    a.barh(y + off, v, 0.34, color=col, label=lab)
    for q, x in zip(y + off, v):
        a.text(x + 1.5, q, f"{x:.0f} %", va="center", fontsize=11)
a.set_yticks(y, [f"{'buttock' if k == 'glute' else 'thigh'}, {n}" for k, n in rows], color=INK)
a.set_xlim(0, 112)
a.set_xticks([])
a.spines["bottom"].set_visible(False)
a.set_title("Distance from the full model", loc="left", fontsize=13, fontweight="bold")
a.legend(frameon=False, loc="lower right", bbox_to_anchor=(1.04, 0.42), labelcolor=INK)

a = ax[2]
a.plot(d["board_mm"], d["board_full"][1], color=INK, lw=1.6, ls=(0, (2, 2)), marker="o", ms=7, label="Full finite element model")
a.plot(d["board_mm"], d["board_library"], color=BLUE, lw=2.4, marker="o", ms=8, label="MomoPhys 0.2")
a.set_xlabel("board pressed in, mm")
a.set_ylabel("push back, N")
a.grid(axis="y", color="#eeeeee")
a.set_title("Pressing a flat board into the cheek", loc="left", fontsize=13, fontweight="bold")
a.legend(frameon=False, loc="upper left", labelcolor=INK)
fig.savefig(HERE.parent / "docs/validation.png", dpi=110, bbox_inches="tight", facecolor="white")
