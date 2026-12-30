"""Secondary motion of the buttocks and thighs of an adult 3D character.

SI units (m, s, rad). Every frame: x = body's left, y = up, z = forward.
  pelvis frame  origin midway between the hip joints
  thigh frame   origin at that thigh's hip joint, y pointing up the femur
See docs/MODEL.md for the equations. Only the Python standard library is used.
"""
import math

GRAVITY = 9.80665
AT_REST = (0.0, -GRAVITY, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
PATCHES = ("glute_L", "glute_R", "thigh_L", "thigh_R")
# garment: (stiffness, damping, travel) multipliers
GARMENTS = {"none": (1.0, 1.0, 1.0), "shorts": (1.25, 1.15, 0.92), "leggings": (1.7, 1.35, 0.78),
            "jeans": (2.8, 1.9, 0.55), "compression": (3.6, 2.2, 0.45)}
MAX_STEP = 0.004  # s, longest integration step
HIP_X = 0.088     # m, hip joint to midline

GLUTE = dict(freq=4.6, zeta=0.17, normal=1.5, couple=0.55, volume=1.2, travel=0.045)
THIGH = dict(freq=6.6, zeta=0.20, normal=1.4, couple=0.50, volume=1.5, travel=0.028)


class NotAdultError(ValueError):
    """Raised unless the caller states that the body is an adult."""


def _unit(a):
    s = math.sqrt(sum(t * t for t in a))
    return tuple(t / s for t in a)


def glute_points(fullness, sign):
    """5 rows x 5 columns over one cheek: (name, position, normal, looseness, neighbours)."""
    depth, width, height = 0.070 + 0.034 * fullness, 0.074 + 0.012 * fullness, 0.088 + 0.010 * fullness
    centre = (0.084 + 0.004 * fullness, -0.035, -0.060)
    out = []
    for r in range(5):
        for c in range(5):
            a, b = math.radians(-56 + 28 * c), math.radians(52 - 28 * r)  # c: inner to outer, r: top to bottom
            d = (math.sin(a) * math.cos(b), math.sin(b), -math.cos(a) * math.cos(b))
            p = (sign * (centre[0] + width * d[0]), centre[1] + height * d[1], centre[2] + depth * d[2])
            n = _unit((sign * d[0] / width, d[1] / height, d[2] / depth))
            # Loosest a little below the middle; anchored at the crest of the pelvis and at the fold.
            loose = math.exp(-((c - 1.9) / 2.3) ** 2 - ((r - 2.3) / 1.8) ** 2)
            near = [5 * i + j for i, j in ((r - 1, c), (r + 1, c), (r, c - 1), (r, c + 1)) if 0 <= i < 5 and 0 <= j < 5]
            out.append((f"G{r + 1}{c + 1}", p, n, loose, near))
    return out


def thigh_points(fullness, sign):
    """4 rings x 8 points around one thigh. Point 1 faces forward, 3 outward, 5 back, 7 inward."""
    out = []
    for r in range(4):
        y = -0.09 - 0.075 * r
        radius = (0.083 - 0.0075 * r) * (0.90 + 0.22 * fullness)
        for c in range(8):
            a = math.radians(45 * c)
            d = (sign * math.sin(a), 0.0, math.cos(a))
            inner, back = max(0.0, -math.sin(a)), max(0.0, -math.cos(a))
            loose = (0.38 + 0.42 * inner + 0.34 * back) * (1.0, 0.92, 0.72, 0.42)[r]
            near = [8 * r + (c + 1) % 8, 8 * r + (c + 7) % 8] + [8 * i + c for i in (r - 1, r + 1) if 0 <= i < 4]
            out.append((f"T{r + 1}{c + 1}", (d[0] * radius, y, d[2] * radius), d, loose, near))
    return out


class Patch:
    """A sheet of soft-tissue points riding on one bone."""

    def __init__(self, points, spec, fullness, garment, softness, damping, wall=0.0):
        self.names = [p[0] for p in points]
        self.rest = [p[1] for p in points]
        self.normal = [p[2] for p in points]
        self.near = [p[4] for p in points]
        self.wall = wall  # +1 / -1: may not cross the midline from that side; 0: no wall
        gk, gd, gt = GARMENTS[garment]
        base = (2 * math.pi * spec["freq"]) ** 2 * (1.25 - 0.5 * fullness) * gk / softness
        self.k, self.c, self.travel = [], [], []
        for _, _, _, loose, _ in points:
            k = base / (0.12 + 0.88 * loose)
            self.k.append(k)
            self.c.append(2 * spec["zeta"] * math.sqrt(k / gk) * gd * damping)
            self.travel.append(spec["travel"] * (0.25 + 0.75 * loose) * (0.75 + 0.5 * fullness)
                               * gt * math.sqrt(softness))
        self.kn = spec["normal"]
        self.kc = spec["couple"] * base
        self.cc = 0.25 * spec["zeta"] * math.sqrt(base)
        self.kv = spec["volume"] * base
        self.reset()

    def reset(self):
        self.u = [[0.0, 0.0, 0.0] for _ in self.rest]
        self.v = [[0.0, 0.0, 0.0] for _ in self.rest]
        self.last = None

    def step(self, dt, drive, tense=0.0):
        """tense 0..1: muscle contraction or stretch, makes the tissue firmer."""
        d1 = tuple(float(x) for x in drive)
        d0 = d1 if self.last is None else self.last
        self.last = d1
        n = max(1, math.ceil(dt / MAX_STEP - 1e-9))
        for i in range(n):
            q = (i + 0.5) / n
            self._substep(dt / n, [a + (b - a) * q for a, b in zip(d0, d1)], tense)
        return self.u

    def kick(self, velocity):
        """Add a velocity (m/s) at once, scaled by how loose each point is: a footfall or a hit."""
        low = min(self.k)
        for v, k in zip(self.v, self.k):
            s = low / k
            for a in range(3):
                v[a] += s * velocity[a]

    def _substep(self, h, d, tense):
        fx, fy, fz, wx, wy, wz, ax, ay, az = d
        u, v, count = self.u, self.v, len(self.u)
        firm_k, firm_c = 1 + 2.2 * tense, 1 + 0.8 * tense
        swell = self.kv * sum(a[0] * n[0] + a[1] * n[1] + a[2] * n[2] for a, n in zip(u, self.normal)) / count
        new = []
        for i in range(count):
            (px, py, pz), (nx, ny, nz) = self.rest[i], self.normal[i]
            (x, y, z), (vx, vy, vz) = u[i], v[i]
            rx, ry, rz = px + x, py + y, pz + z
            # specific force at the moving point, minus what it feels standing still
            cx, cy, cz = wy * rz - wz * ry, wz * rx - wx * rz, wx * ry - wy * rx
            gx = fx - (ay * rz - az * ry) - (wy * cz - wz * cy) - 2 * (wy * vz - wz * vy)
            gy = fy - (az * rx - ax * rz) - (wz * cx - wx * cz) - 2 * (wz * vx - wx * vz) + GRAVITY
            gz = fz - (ax * ry - ay * rx) - (wx * cy - wy * cx) - 2 * (wx * vy - wy * vx)
            # skin gets taut: stiffness grows with stretch
            s = (x * x + y * y + z * z) / (self.travel[i] ** 2)
            k = self.k[i] * firm_k * (1 + s + s * s)
            un = x * nx + y * ny + z * nz
            push = k * (self.kn - 1) * un + swell
            near = self.near[i]
            m = 1 / len(near)
            sx = sy = sz = tx = ty = tz = 0.0
            for j in near:
                a, b = u[j], v[j]
                sx += a[0]; sy += a[1]; sz += a[2]
                tx += b[0]; ty += b[1]; tz += b[2]
            gx += -k * x - push * nx + self.kc * (sx * m - x) + self.cc * (tx * m - vx)
            gy += -k * y - push * ny + self.kc * (sy * m - y) + self.cc * (ty * m - vy)
            gz += -k * z - push * nz + self.kc * (sz * m - z) + self.cc * (tz * m - vz)
            if self.wall:
                gap = self.wall * rx - 0.004
                if gap < 0:
                    gx -= self.wall * 30000.0 * gap
            # implicit in the (stiffening) spring and the damper, so a hard landing cannot blow up
            e = 1 / (1 + h * self.c[i] * firm_c + h * h * k * (1 + s))
            new.append([(vx + h * gx) * e, (vy + h * gy) * e, (vz + h * gz) * e])
        for i in range(count):
            a, b, cap = u[i], new[i], 1.6 * self.travel[i]
            p = [a[0] + h * b[0], a[1] + h * b[1], a[2] + h * b[2]]
            size = math.sqrt(p[0] * p[0] + p[1] * p[1] + p[2] * p[2])
            if size > cap:
                q = cap / size
                p = [t * q for t in p]
                b = [(t - o) / h for t, o in zip(p, a)]
            u[i], v[i] = p, b


class LowerBody:
    """Both buttocks and both thighs of one adult character.

    fullness  0 (athletic) to 1 (very full), continuous
    garment   "none", "shorts", "leggings", "jeans" or "compression"
    adult     must be True: only attach this to adult characters
    softness  0.5 to 2, 1 is standard; larger = wider and slower sway
    damping   0.25 to 2, 1 is standard; smaller = the sway lasts longer
    """

    def __init__(self, fullness=0.5, garment="none", *, adult=False, softness=1.0, damping=1.0):
        if adult is not True:
            raise NotAdultError("This model is for adult characters only. Pass adult=True to confirm.")
        if garment not in GARMENTS:
            raise ValueError(f"garment must be one of {tuple(GARMENTS)}: {garment!r}")
        for name, x, low, high in (("fullness", fullness, 0, 1), ("softness", softness, 0.5, 2),
                                   ("damping", damping, 0.25, 2)):
            if not low <= x <= high:
                raise ValueError(f"{name} must be within {low} to {high}: {x!r}")
        args = fullness, garment, softness, damping
        self.patches = {
            "glute_L": Patch(glute_points(fullness, 1), GLUTE, *args, wall=1),
            "glute_R": Patch(glute_points(fullness, -1), GLUTE, *args, wall=-1),
            "thigh_L": Patch(thigh_points(fullness, 1), THIGH, *args),
            "thigh_R": Patch(thigh_points(fullness, -1), THIGH, *args)}

    def reset(self):
        for p in self.patches.values():
            p.reset()

    def step(self, dt, pelvis, left_thigh, right_thigh, *, flex=(0.0, 0.0), hip=(0.0, 0.0)):
        """Advance dt seconds. Returns {patch: [(x, y, z), ...]}, metres from the standing shape.

        pelvis, left_thigh, right_thigh  nine numbers each, in that bone's frame: gravity minus
            acceleration of the origin (m/s^2), angular velocity, angular acceleration
        flex  muscle contraction, left and right, 0..1
        hip   hip flexion in radians, left and right (thigh forward = +): stretches the buttock
        """
        drives = pelvis, pelvis, left_thigh, right_thigh
        if not (dt > 0 and math.isfinite(dt)):
            raise ValueError("dt must be a positive number")
        for d in drives:
            if len(d) != 9 or not all(map(math.isfinite, d)):
                raise ValueError("each drive needs nine finite numbers")
        out = {}
        for i, (name, d) in enumerate(zip(PATCHES, drives)):
            side = i % 2
            tense = min(1.0, max(0.0, flex[side]))
            if i < 2:
                tense = min(1.0, tense + 0.35 * min(1.0, max(0.0, hip[side]) / 1.6))
            out[name] = [tuple(u) for u in self.patches[name].step(dt, d, tense)]
        return out

    def heel_strike(self, side, strength=1.0):
        """Send the shock of a footfall up one leg (side "L" or "R"). Use it when the animation has
        been smoothed so much that the impact is missing. strength 1 is about a jog."""
        self.patches["thigh_" + side].kick((0.0, -0.45 * strength, 0.0))
        self.patches["glute_" + side].kick((0.0, -0.32 * strength, 0.0))

    def bone_offsets(self):
        """One offset per patch (metres, bone frame), for rigs that use a single jiggle bone."""
        out = {}
        for name, p in self.patches.items():
            low = min(p.k)
            w = [(low / k) ** 2 for k in p.k]
            t = sum(w)
            out[name] = tuple(sum(a * u[i] for a, u in zip(w, p.u)) / t for i in range(3))
        return out
