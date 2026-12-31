import math
import pytest
from momophys import (AT_REST, GARMENTS, GRAVITY, PATCHES, BoneTracker, LowerBody, NotAdultError, ball, capsule,
                      drive_from_poses, plane, to_local, vertex_offset, vertex_weights)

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
        assert all(math.isfinite(x) and abs(x) < 0.2 for n in PATCHES for p in m[n] for x in p)
    for _ in range(1500):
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


def tilt(a):
    return [[math.cos(a), -math.sin(a), 0], [math.sin(a), math.cos(a), 0], [0, 0, 1]]


def sit(body, depth, frames=120, part="glute_L"):
    p = body.patches[part]
    z = min(r[2] for r in p.rest)
    out = []
    for i in range(frames):
        board = plane((0, 0, z + min(1, i / 40) * depth), (0, 0, 1))
        m = body.step(1 / 60, AT_REST, AT_REST, AT_REST, touch={part: [board]})
        out.append((p.force, [r[2] + u[2] - z for r, u in zip(p.rest, m[part])]))
    return out


def test_board_pushes_back_and_nothing_sinks_in():
    last = 0
    for depth in (0.005, 0.015, 0.03):
        force, z = sit(LowerBody(adult=True), depth)[-1]
        assert force > last and min(z) > depth - 5e-4
        last = force
    assert sit(LowerBody(1, adult=True), 0.02)[-1][0] < sit(LowerBody(0, adult=True), 0.02)[-1][0]


def test_contact_is_steady_and_lets_go():
    b = LowerBody(0.5, adult=True)
    f = [x[0] for x in sit(b, 0.03, 180)[120:]]
    assert max(f) - min(f) < 0.01 * max(f)
    for _ in range(300):
        m = b.step(1 / 60, AT_REST, AT_REST, AT_REST)
    assert b.patches["glute_L"].force == 0 and all(abs(x) < 5e-4 for u in m["glute_L"] for x in u)


def test_pressing_bulges_the_rest():
    b = LowerBody(0.5, adult=True)
    sit(b, 0.03)
    p = b.patches["glute_L"]
    assert max(sum(a * c for a, c in zip(u, n)) for u, n in zip(p.u, p.normal)) > 0.002


def test_thighs_press_on_each_other_equally():
    b = LowerBody(0.8, adult=True)
    for _ in range(60):
        m = b.step(1 / 60, AT_REST, AT_REST, AT_REST, legs=(tilt(-0.08), tilt(0.08)))
    l, r = b.patches["thigh_L"], b.patches["thigh_R"]
    assert l.force > 1 and l.force == pytest.approx(r.force, rel=1e-6)
    assert m["thigh_L"][6][0] > 0.002 and m["thigh_R"][6][0] == pytest.approx(-m["thigh_L"][6][0], abs=1e-9)
    b.reset()
    b.step(1 / 60, AT_REST, AT_REST, AT_REST, legs=(tilt(0), tilt(0)))
    assert l.force == pytest.approx(0, abs=1e-9)


def test_shapes():
    turn = [[0, 0, 1], [0, 1, 0], [-1, 0, 0]]
    k, a, _, r = to_local(ball((2, 1, 0), 0.2), (1, 1, 0), turn, size=2)
    assert (k, r) == ("capsule", 0.1) and a == pytest.approx((0, 0, 0.5))
    assert to_local(plane((0, 0, 0), (0, 2, 0)), (0, 1, 0), turn)[1:3] == ((0, -1, 0), (0, 1, 0))
    b = LowerBody(adult=True)
    p = b.patches["thigh_L"].rest[12]
    for _ in range(30):
        b.step(1 / 60, AT_REST, AT_REST, AT_REST, touch={"thigh_L": [capsule((p[0] - 0.1, p[1], p[2]), (p[0] + 0.1, p[1], p[2]), 0.01)]})
    assert b.patches["thigh_L"].force > 0
    with pytest.raises(ValueError):
        b.step(1 / 60, AT_REST, AT_REST, AT_REST, touch={"nose": []})
