"""Turn animated bones into the nine-number drives that LowerBody.step() takes.

Rotations are 3x3 matrices whose columns are the bone's left, up and forward axes in the world (y up).
"""
import math

from .model import GRAVITY


def _relative(a, b):
    return [[sum(a[k][i] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]


def _vector(r):
    axis = (r[2][1] - r[1][2], r[0][2] - r[2][0], r[1][0] - r[0][1])
    sine = math.sqrt(sum(t * t for t in axis)) / 2
    angle = math.atan2(sine, (r[0][0] + r[1][1] + r[2][2] - 1) / 2)
    k = 0.5 if sine < 1e-7 else angle / (2 * sine)
    return [k * t for t in axis]


class BoneTracker:
    """Live version: feed one pose per frame, get one drive back. smooth is a time constant in seconds."""

    def __init__(self, smooth=0.012):
        self.smooth = smooth
        self.reset()

    def reset(self):
        self.p = self.r = self.v = self.w = None
        self.acc, self.alpha = [0.0] * 3, [0.0] * 3

    def update(self, dt, position, rotation):
        p, r = list(position), [list(x) for x in rotation]
        if self.p is not None:
            v = [(a - b) / dt for a, b in zip(p, self.p)]
            w = [t / dt for t in _vector(_relative(self.r, r))]
            if self.v is not None:
                q = 1 - math.exp(-dt / self.smooth) if self.smooth > 0 else 1.0
                self.acc = [o + q * ((a - b) / dt - o) for o, a, b in zip(self.acc, v, self.v)]
                self.alpha = [o + q * ((a - b) / dt - o) for o, a, b in zip(self.alpha, w, self.w)]
            self.v, self.w = v, w
        self.p, self.r = p, r
        f = (-self.acc[0], -self.acc[1] - GRAVITY, -self.acc[2])
        return [sum(r[j][i] * f[j] for j in range(3)) for i in range(3)] + (self.w or [0.0] * 3) + self.alpha


def drive_from_poses(positions, rotations, fps, loop=False):
    """Offline version: central differences over a whole clip, no lag. One drive per frame."""
    n = len(positions)
    if n != len(rotations) or n < 3 or not fps > 0:
        raise ValueError("need at least 3 frames, as many rotations as positions, and fps > 0")
    out = []
    for i in range(n):
        j = i if loop else min(max(i, 1), n - 2)
        a, b, c = (j - 1) % n, j, (j + 1) % n
        acc = [(positions[a][k] - 2 * positions[b][k] + positions[c][k]) * fps * fps for k in range(3)]
        w0 = [t * fps for t in _vector(_relative(rotations[a], rotations[b]))]
        w1 = [t * fps for t in _vector(_relative(rotations[b], rotations[c]))]
        f, r = (-acc[0], -acc[1] - GRAVITY, -acc[2]), rotations[i]
        out.append([sum(r[m][k] * f[m] for m in range(3)) for k in range(3)]
                   + [(x + y) / 2 for x, y in zip(w0, w1)] + [(y - x) * fps for x, y in zip(w0, w1)])
    return out
