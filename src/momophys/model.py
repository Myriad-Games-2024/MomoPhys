"""Secondary motion of the buttocks and thighs of an adult 3D character.

Each region vibrates in a few shapes taken from a finite element model (science/), and yields to whatever touches it.

SI units (m, s, rad). Every frame: x = body's left, y = up, z = forward.
  pelvis frame  origin midway between the hip joints
  thigh frame   origin at that thigh's hip joint, y pointing up the femur
See docs/MODEL.md for the equations. Only the Python standard library is used.
"""
import math

from ._shapes import SHAPES

GRAVITY = 9.80665
AT_REST = (0.0, -GRAVITY, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
PATCHES = ("glute_L", "glute_R", "thigh_L", "thigh_R")
# garment: (stiffness, damping, travel) multipliers
GARMENTS = {"none": (1.0, 1.0, 1.0), "shorts": (1.25, 1.15, 0.92), "leggings": (1.7, 1.35, 0.78),
            "jeans": (2.8, 1.9, 0.55), "compression": (3.6, 2.2, 0.45)}
MAX_STEP = 0.004  # s, longest integration step
HIP_X = 0.088     # m, hip joint to midline

ZETA = {"glute": 0.17, "thigh": 0.20}        # damping ratio of the lowest shape (chosen, not measured)
TRAVEL = {"glute": 0.045, "thigh": 0.040}    # m, where skin and cloth start to go taut
NEAR = 0.012                                 # m, points this close to touching take part in the contact
RUB = 0.4                                    # friction of skin or cloth on whatever touches it


class NotAdultError(ValueError):
    """Raised unless the caller states that the body is an adult."""


def _unit(a):
    s = math.sqrt(sum(t * t for t in a))
    return tuple(t / s for t in a)


def _dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def glute_points(fullness, sign):
    """5 rows (top to bottom) x 5 columns (inner to outer) over one cheek: (name, position, normal)."""
    depth, width, height = 0.070 + 0.034 * fullness, 0.074 + 0.012 * fullness, 0.088 + 0.010 * fullness
    centre = (0.084 + 0.004 * fullness, -0.035, -0.060)
    out = []
    for r in range(5):
        for c in range(5):
            a, b = math.radians(-56 + 28 * c), math.radians(52 - 28 * r)
            d = (math.sin(a) * math.cos(b), math.sin(b), -math.cos(a) * math.cos(b))
            p = (sign * (centre[0] + width * d[0]), centre[1] + height * d[1], centre[2] + depth * d[2])
            out.append((f"G{r + 1}{c + 1}", p, _unit((sign * d[0] / width, d[1] / height, d[2] / depth))))
    return out


def thigh_radius(y, fullness):
    return (0.083 + 0.1 * (y + 0.09)) * (0.90 + 0.22 * fullness)


def thigh_points(fullness, sign):
    """4 rings x 8 points around one thigh. Point 1 faces forward, 3 outward, 5 back, 7 inward."""
    out = []
    for r in range(4):
        y = -0.09 - 0.075 * r
        radius = thigh_radius(y, fullness)
        for c in range(8):
            a = math.radians(45 * c)
            d = (sign * math.sin(a), 0.0, math.cos(a))
            out.append((f"T{r + 1}{c + 1}", (d[0] * radius, y, d[2] * radius), d))
    return out


# ---------------------------------------------------------------- things that touch the body, in a bone's frame
def ball(centre, radius):
    return ("capsule", tuple(centre), tuple(centre), radius)


def capsule(a, b, radius):
    """A finger, an arm, a rail."""
    return ("capsule", tuple(a), tuple(b), radius)


def plane(point, normal):
    """A seat, a floor, a wall. The normal points toward the body."""
    return ("plane", tuple(point), _unit(normal), 0.0)


def to_local(shape, position, rotation, size=1.0):
    """The same shape seen from a bone: position, rotation as for the drives; size = height / 1.70."""
    def point(p):
        d = [a - b for a, b in zip(p, position)]
        return tuple(sum(rotation[k][i] * d[k] for k in range(3)) / size for i in range(3))
    if shape[0] == "plane":
        return ("plane", point(shape[1]), tuple(sum(rotation[k][i] * shape[2][k] for k in range(3)) for i in range(3)), 0.0)
    return ("capsule", point(shape[1]), point(shape[2]), shape[3] / size)


def _mix(a, b, q):
    if a[0] != b[0]:
        return b
    return (b[0], tuple(x + (y - x) * q for x, y in zip(a[1], b[1])), tuple(x + (y - x) * q for x, y in zip(a[2], b[2])), b[3])


def _reach(shape, p):
    """(depth, push direction): depth > 0 when p is inside the shape."""
    kind, a, b, radius = shape
    if kind == "plane":
        return -_dot((p[0] - a[0], p[1] - a[1], p[2] - a[2]), b), b
    e = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
    d = (p[0] - a[0], p[1] - a[1], p[2] - a[2])
    q = _dot(e, e)
    t = min(1.0, max(0.0, _dot(d, e) / q)) if q > 1e-12 else 0.0
    d = (d[0] - t * e[0], d[1] - t * e[1], d[2] - t * e[2])
    s = math.sqrt(_dot(d, d))
    if s < 1e-9:
        return radius, (0.0, 0.0, 0.0)
    return radius - s, (d[0] / s, d[1] / s, d[2] / s)


class Patch:
    """The soft tissue on one bone: `modes` vibration shapes seen at the surface points."""

    def __init__(self, kind, side, fullness, garment, softness, damping):
        data = SHAPES[kind]
        points = (glute_points if kind == "glute" else thigh_points)(fullness, side)
        self.kind, self.side, self.fullness = kind, side, fullness
        self.names, self.rest, self.normal = [p[0] for p in points], [p[1] for p in points], [p[2] for p in points]
        m = self.modes = data["modes"]
        n = len(points)
        gk, gd, gt = GARMENTS[garment]
        a, _, b = data["scale"]
        scale = 1 + (b - a) * (fullness - 0.5) + 2 * (a + b - 2) * (fullness - 0.5) ** 2
        self.firm = scale * scale * gk / softness              # stiffness relative to the finite element model
        self.k = [w * self.firm for w in data["w2"]]
        low = math.sqrt(min(self.k))
        self.freq = low / (2 * math.pi)
        self.c = [2 * ZETA[kind] * k / low * gd * damping / math.sqrt(gk) for k in self.k]
        self.travel = TRAVEL[kind] * (0.75 + 0.5 * fullness) * gt * math.sqrt(softness)
        flip = (side, 1, 1)
        s = data["shape"]
        self.shape = [[[s[(3 * i + x) * m + j] * flip[x] for j in range(m)] for x in range(3)] for i in range(n)]
        self.push = [[data["push"][3 * j + x] * flip[x] for x in range(3)] for j in range(m)]
        self.spin = [[data["spin"][9 * j + 3 * x + y] * flip[x] * flip[y] for x in range(3) for y in range(3)] for j in range(m)]
        self.curl = [[[data["curl"][3 * (m * j + l) + x] * side * flip[x] for l in range(m)] for j in range(m)] for x in range(3)]
        self.dent = [data["dent"][n * i:n * i + n] for i in range(n)]
        # how loose each point is (1 = loosest), and a cheap measure of the largest displacement
        sag = [[sum(self.shape[i][x][j] * self.push[j][y] / data["w2"][j] for j in range(m)) for x in range(3) for y in range(3)] for i in range(n)]
        self.loose = [math.sqrt(sum(t * t for t in q)) for q in sag]
        top = max(self.loose)
        self.loose = [t / top for t in self.loose]
        self.size = [max(sum(self.shape[i][x][j] ** 2 for x in range(3)) for i in range(n)) for j in range(m)]
        rough = sum(z * (p[1] / w) ** 2 for z, p, w in zip(self.size, self.push, data["w2"]))
        true = max(sum(q[3 * x + 1] ** 2 for x in range(3)) for q in sag)
        self.size = [z * true / rough / self.travel ** 2 for z in self.size]
        self.wall = [("plane", (side * 0.004, 0.0, 0.0), (float(side), 0.0, 0.0), 0.0)] if kind == "glute" else []
        self.room = min(side * p[0] for p in self.rest) - 0.004 if kind == "glute" else 9.0
        self.slack = [max(0.0, self._thigh(p, _I)[0]) for p in self.rest] if kind == "thigh" else []
        self.reset()

    def reset(self):
        self.q, self.v = [0.0] * self.modes, [0.0] * self.modes
        self.press = [0.0] * len(self.rest)                    # N at each point
        self.toward = [(0.0, 0.0, 0.0)] * len(self.rest)
        self.last = self.last_touch = self.last_turn = None
        self.u = [(0.0, 0.0, 0.0)] * len(self.rest)

    @property
    def force(self):
        """Newtons with which everything that touches this region pushes on it."""
        return sum(self.press)

    def _points(self):
        q = self.q
        return [tuple([sum(map(float.__mul__, row, q)) for row in s]) for s in self.shape]

    def _dents(self, u, give):
        """Add the local dents, and the bulges around them, to the smooth shapes."""
        on = [j for j, p in enumerate(self.press) if p > 0]
        if not on:
            return u
        out = []
        for i, a in enumerate(u):
            row, x, y, z = self.dent[i], *a
            for j in on:
                f, t = row[j] * self.press[j] * give, self.toward[j]
                x, y, z = x + f * t[0], y + f * t[1], z + f * t[2]
            out.append((x, y, z))
        return out

    def kick(self, velocity):
        """Add a velocity (m/s) to the flesh at once: a footfall or a slap."""
        for j in range(self.modes):
            self.v[j] += _dot(self.push[j], velocity)

    def _thigh(self, p, turn):
        """Depth of p in the other thigh. turn = rotation from this thigh's frame to the other's."""
        d = (p[0] + 2 * self.side * HIP_X * turn[1][0], p[1] + 2 * self.side * HIP_X * turn[1][1], p[2] + 2 * self.side * HIP_X * turn[1][2])
        r = turn[0]
        q = [r[i][0] * d[0] + r[i][1] * d[1] + r[i][2] * d[2] for i in range(3)]
        if not -0.40 < q[1] < 0:
            return -9.0, (0.0, 0.0, 0.0)
        s = math.hypot(q[0], q[2]) or 1e-9
        n = (q[0] / s, 0.0, q[2] / s)
        return thigh_radius(q[1], self.fullness) - s, tuple(r[0][i] * n[0] + r[2][i] * n[2] for i in range(3))

    def step(self, dt, drive, tense=0.0, touch=(), turn=None):
        """tense 0..1: muscle contraction. touch: shapes in this bone's frame. turn: see _thigh."""
        d1, t1 = tuple(float(x) for x in drive), self.wall + list(touch)
        d0 = d1 if self.last is None else self.last
        t0 = self.last_touch if self.last_touch and len(self.last_touch) == len(t1) else t1
        self.last, self.last_touch = d1, t1
        n = max(1, math.ceil(dt / MAX_STEP - 1e-9))
        busy = bool(touch) or turn is not None
        for i in range(n):
            q = (i + 0.5) / n
            self._substep(dt / n, [a + (b - a) * q for a, b in zip(d0, d1)], tense, busy,
                          [_mix(a, b, q) for a, b in zip(t0, t1)] if t1 else [], turn, [
                              tuple((y - x) / dt for x, y in zip(a[1], b[1])) for a, b in zip(t0, t1)])
        self.u = self._dents(self._points(), self.give)
        return self.u

    def _substep(self, h, d, tense, busy, touch, turn, speed):
        fx, fy, fz, wx, wy, wz, ax, ay, az = d
        fy += GRAVITY
        # acceleration field at r: f + S r, with S from turning faster (alpha) and going round (omega)
        ww = wx * wx + wy * wy + wz * wz
        S = (ww - wx * wx, az - wx * wy, -ay - wx * wz,
             -az - wx * wy, ww - wy * wy, ax - wy * wz,
             ay - wx * wz, -ax - wy * wz, ww - wz * wz)
        q, v, m = self.q, self.v, self.modes
        s = sum(z * x * x for z, x in zip(self.size, q))
        if s > 2.56:                                           # taut: nothing goes further
            r = 1.6 / math.sqrt(s)
            q = self.q = [x * r for x in q]
            v = self.v = [x * r for x in v]
            s = 2.56
        stiff = (1 + 1.6 * tense) * (1 + s + s * s)
        damp = 1 + 0.8 * tense
        self.give = 1 / (self.firm * stiff)
        cx, cy, cz = self.curl
        turning = wx or wy or wz
        new, soft = [], []
        for j in range(m):
            p, z = self.push[j], self.spin[j]
            f = p[0] * fx + p[1] * fy + p[2] * fz + sum(map(float.__mul__, z, S))
            if turning:                                        # Coriolis
                f -= 2 * sum((wx * a + wy * b + wz * c) * x for a, b, c, x in zip(cx[j], cy[j], cz[j], v))
            k, c = self.k[j] * stiff, self.c[j] * damp
            g = h * h * k / 4
            soft.append(h / (1 + h * c / 2 + g))               # speed gained per newton
            new.append((v[j] * (1 - h * c / 2 - g) + h * (f - k * q[j])) * soft[j] / h)
        self.q = [x + h / 2 * (a + b) for x, a, b in zip(q, v, new)]
        self.v = new
        if busy or math.sqrt(s) * self.travel > 0.8 * self.room:
            self._contact(h, soft, touch, turn, speed)
        elif any(self.press):
            self.press = [0.0] * len(self.press)

    def _contact(self, h, soft, touch, turn, speed):
        """Find the pushes (N) that keep every point outside what it touches at the end of the step."""
        u, m = self._points(), range(self.modes)
        on, deep, move, press = [], [], [], [0.0] * len(self.rest)
        for i, (r, a) in enumerate(zip(self.rest, u)):
            p = (r[0] + a[0], r[1] + a[1], r[2] + a[2])
            best, way, by = -NEAR, None, (0.0, 0.0, 0.0)
            for shape, sv in zip(touch, speed):
                e, n = _reach(shape, p)
                if e > best and _dot(n, self.normal[i]) < 0.3:   # not from behind
                    best, way, by = e, n, sv
            if turn is not None:
                e, n = self._thigh(p, turn)
                e = 0.5 * (e - self.slack[i])                    # the other thigh gives way by the other half
                if e > best:
                    best, way = e, n
            if way:
                on.append(i)
                deep.append(best)
                move.append(by)
                press[i], self.toward[i] = self.press[i], way
        self.press = press
        if not on:
            return
        along = [[sum(self.shape[i][x][j] * self.toward[i][x] for x in range(3)) for j in m] for i in on]
        lean = [[h * w * x for w, x in zip(soft, a)] for a in along]
        # how far point i moves per newton on point k: its dent, plus the shapes themselves during this step
        give = [[self.dent[i][k] * self.give + sum(map(float.__mul__, lean[a], along[b])) for b, k in enumerate(on)] for a, i in enumerate(on)]
        f = [press[i] for i in on]
        for _ in range(8):
            for a, row in enumerate(give):
                f[a] = max(0.0, f[a] + (deep[a] - sum(map(float.__mul__, row, f))) / row[a])
        F = [0.0] * self.modes
        for a, i in enumerate(on):
            press[i], n, s = f[a], self.toward[i], self.shape[i]
            if f[a] == 0:
                continue
            vel = [sum(map(float.__mul__, s[x], self.v)) - move[a][x] for x in range(3)]
            vn = _dot(vel, n)
            slip = [vel[x] - vn * n[x] for x in range(3)]
            size = math.sqrt(_dot(slip, slip))
            drag = min(RUB * f[a] / size, 0.3) if size > 1e-6 else 0.0
            for j in m:
                F[j] += f[a] * along[a][j] - drag * sum(s[x][j] * slip[x] for x in range(3))
        self.v = [x + w * y for x, w, y in zip(self.v, soft, F)]
        self.q = [x + h * w * y for x, w, y in zip(self.q, soft, F)]


_I = (((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)), (1.0, 0.0, 0.0))


class LowerBody:
    """Both buttocks and both thighs of one adult character.

    fullness  0 (athletic) to 1 (very full), continuous
    garment   "none", "shorts", "leggings", "jeans" or "compression"
    adult     must be True: only attach this to adult characters
    softness  0.5 to 2, 1 is the measured stiffness of relaxed tissue; larger = wider and slower sway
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
        self.patches = {name: Patch(name[:5], 1 if name[-1] == "L" else -1, fullness, garment, softness, damping) for name in PATCHES}

    def reset(self):
        for p in self.patches.values():
            p.reset()

    def step(self, dt, pelvis, left_thigh, right_thigh, *, flex=(0.0, 0.0), hip=(0.0, 0.0), touch=None, legs=None):
        """Advance dt seconds. Returns {patch: [(x, y, z), ...]}, metres from the standing shape.

        pelvis, left_thigh, right_thigh  nine numbers each, in that bone's frame: gravity minus
            acceleration of the origin (m/s^2), angular velocity, angular acceleration
        flex   muscle contraction, left and right, 0..1 (1 is about 20 % of full effort)
        hip    hip flexion in radians, left and right (thigh forward = +): stretches the buttock
        touch  {patch: [shapes]}: what touches the body, from ball(), capsule() or plane(), in that bone's frame
               (see to_local). Afterwards patches[name].force is the push in newtons
        legs   (left, right): rotation of each thigh relative to the pelvis (columns = left, up, forward).
               Give it to let the thighs press on each other
        """
        drives = pelvis, pelvis, left_thigh, right_thigh
        if not (dt > 0 and math.isfinite(dt)):
            raise ValueError("dt must be a positive number")
        for d in drives:
            if len(d) != 9 or not all(map(math.isfinite, d)):
                raise ValueError("each drive needs nine finite numbers")
        out, touch = {}, touch or {}
        for name in touch:
            if name not in self.patches:
                raise ValueError(f"touch: no region called {name!r}")
        for i, (name, d) in enumerate(zip(PATCHES, drives)):
            side = i % 2
            tense = min(1.0, max(0.0, flex[side]))
            turn = None
            if i < 2:
                tense = min(1.0, tense + 0.35 * min(1.0, max(0.0, hip[side]) / 1.6))
            elif legs is not None:
                me, other = legs[side], legs[1 - side]
                turn = ([[sum(other[k][a] * me[k][b] for k in range(3)) for b in range(3)] for a in range(3)], me[0])
            out[name] = self.patches[name].step(dt, d, tense, touch.get(name, ()), turn)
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
            t = sum(w * w for w in p.loose)
            out[name] = tuple(sum(w * w * u[i] for w, u in zip(p.loose, p.u)) / t for i in range(3))
        return out
