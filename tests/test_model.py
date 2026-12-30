import math
import pytest
from momophys import (AT_REST, GARMENTS, GRAVITY, PATCHES, BoneTracker, LowerBody, NotAdultError,
                      drive_from_poses, vertex_offset, vertex_weights)

I = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]


def bounce(body, seconds=4, hz=2.7, amp=0.04, fps=60):
    lo, hi = 9, -9
    for i in range(int(seconds * fps)):
        t = i / fps
        d = (0, -GRAVITY + amp * (2 * math.pi * hz) ** 2 * math.cos(2 * math.pi * hz * t), 0) + (0,) * 6
        y = body.step(1 / fps, d, d, d)["glute_L"][12][1]
        if t > 1.5:
            lo, hi = min(lo, y), max(hi, y)
    return hi - lo


def test_adult_required():
    with pytest.raises(NotAdultError):
        LowerBody()


def test_rest_is_still():
    b = LowerBody(adult=True)
    for _ in range(30):
        m = b.step(1 / 60, AT_REST, AT_REST, AT_REST)
    assert all(x == 0 for n in PATCHES for p in m[n] for x in p)


def test_fuller_moves_more_and_support_moves_less():
    a = [bounce(LowerBody(f, adult=True)) for f in (0, 0.5, 1)]
    assert a == sorted(a)
    g = [bounce(LowerBody(0.5, k, adult=True)) for k in GARMENTS]
    assert g == sorted(g, reverse=True)


def test_mirror():
    b = LowerBody(0.7, adult=True)
    for i in range(60):
        s = math.sin(i / 5)
        d = (0, -GRAVITY + 12 * s, 5 * s, 3 * s, 0, 0, 0, 0, 0)
        m = b.step(1 / 60, d, d, d)
    for kind in ("glute", "thigh"):
        for l, r in zip(m[kind + "_L"], m[kind + "_R"]):
            assert l == pytest.approx((-r[0], r[1], r[2]), abs=1e-12)


def test_survives_abuse_and_settles():
    b = LowerBody(1, adult=True, softness=2, damping=0.25)
    for i in range(300):
        a = 900 if i % 20 == 0 else -30
        d = (a, -GRAVITY - a, a / 2, 15, 9, 3, 900, 300, -200)
        m = b.step(1 / 30, d, d, d)
        assert all(math.isfinite(x) and abs(x) < 0.15 for n in PATCHES for p in m[n] for x in p)
    for _ in range(600):
        m = b.step(1 / 60, AT_REST, AT_REST, AT_REST)
    assert all(abs(x) < 5e-4 for n in PATCHES for p in m[n] for x in p)


def test_frame_rate():
    a, b = (bounce(LowerBody(adult=True), fps=f) for f in (60, 240))
    assert a == pytest.approx(b, rel=0.1)


def test_drives():
    fps, w = 240, 2 * math.pi
    pos = [(0, 0.05 * math.sin(w * i / fps), 0) for i in range(fps)]
    d = drive_from_poses(pos, [I] * fps, fps, loop=True)
    assert d[60][1] == pytest.approx(-GRAVITY + 0.05 * w * w, abs=0.01)
    t = BoneTracker()
    for i in range(fps):
        a = 2.0 * i / fps  # constant 2 rad/s about y
        live = t.update(1 / fps, (0, 0, 0), [[math.cos(a), 0, math.sin(a)], [0, 1, 0], [-math.sin(a), 0, math.cos(a)]])
    assert live == pytest.approx([0, -GRAVITY, 0, 0, 2, 0, 0, 0, 0], abs=1e-6)


def test_skin():
    b = LowerBody(adult=True)
    rest = b.patches["glute_L"].rest
    w = vertex_weights(rest[12], rest)
    assert sum(x for _, x in w) == pytest.approx(1, abs=0.02)
    assert vertex_weights((0, 1, 0), rest) == []
    assert vertex_offset(w, [(0, 0.01, 0)] * 25)[1] == pytest.approx(0.01, rel=0.02)
