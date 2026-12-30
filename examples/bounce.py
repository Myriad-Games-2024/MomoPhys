"""A made-up jog: what the left cheek and thigh do over one bounce, for each garment."""
import math

from momophys import GARMENTS, LowerBody, drive_from_poses

FPS, FRAMES = 60, 22  # one bounce = 22 frames (2.7 per second)
UPRIGHT = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
path = [(0.0, 0.9 + 0.04 * math.cos(2 * math.pi * i / FRAMES), 0.0) for i in range(FRAMES)]
drive = drive_from_poses(path, [UPRIGHT] * FRAMES, FPS, loop=True)

for garment in GARMENTS:
    body = LowerBody(fullness=0.7, garment=garment, adult=True)
    glute, thigh = [], []
    for i in range(8 * FRAMES):
        moved = body.step(1 / FPS, *[drive[i % FRAMES]] * 3)
        if i >= 7 * FRAMES:
            glute.append(1000 * moved["glute_L"][12][1])
            thigh.append(1000 * moved["thigh_L"][14][1])
    print(f"{garment:12s} cheek {max(glute) - min(glute):5.1f} mm   inner thigh {max(thigh) - min(thigh):5.1f} mm")
