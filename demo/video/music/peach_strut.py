"""Peach Strut: the music of momophys_demo.mp4, timed to the picture.

Needs the (private) claude-music-kit:  MUSIC_KIT=/path/to/claude-music-kit python peach_strut.py out/
One E7 funk riff for bass guitar. It runs at 82.8 BPM, where her jogging steps are the eighth notes, plays four times
slower in the slow motion, stops while she is in the air and comes back on every landing.
"""
import os
import sys

sys.path.insert(0, os.path.join(os.environ["MUSIC_KIT"], "tools"))
from frontier import FrontierSong  # noqa: E402
from songlib import render_loop  # noqa: E402

STEP = 60 / 82.8 / 4                       # one sixteenth, seconds
KICK, SNARE, RIM, STICK, HAT, OHAT, CRASH, FLOOR, TOM, RIDE = 36, 38, 40, 37, 42, 46, 49, 41, 45, 51
E9 = (56, 62, 66, 71)                      # G# D F# B
A9 = (55, 61, 64, 71)                      # G C# E B
# the riff: (sixteenth, length, note, velocity)
RIFF = [(0, 1.7, 28, .95), (3, .6, 40, .9), (4, .8, 38, .75), (6, .8, 28, .8), (7, .8, 31, .75), (8, 1.6, 32, .95),
        (10, .8, 35, .8), (12, .8, 38, .9), (13, .8, 37, .75), (14, .7, 35, .75), (15, .8, 31, .7)]
PICKUP = [(0, .8, 35, .75), (1, .8, 36, .75), (2, .8, 37, .8), (3, .8, 39, .85)]

s = FrontierSong("peach_strut", bpm=82.8, bars=11, mood="chill")


class At:
    """Write in units of `u` seconds from second `t0`; nothing may start after `end`."""
    def __init__(self, t0, u, end=99):
        self.t0, self.u, self.end = t0, u, end

    def _p(self, st, ln):
        return (self.t0 + st * self.u) / STEP, ln * self.u / STEP

    def ok(self, st):
        return self.t0 + st * self.u < self.end - .03

    def bass(self, st, ln, m, v=.8, **o):
        if self.ok(st):
            s.bassg(*self._p(st, ln), m, v, style="finger", **o)

    def riff(self, notes, st=0, v=1.0):
        for a, ln, m, w in notes:
            self.bass(st + a, ln, m, w * v)

    def gtr(self, st, ln, notes=E9, v=.7, art="open"):
        if self.ok(st):
            a, b = self._p(st, ln)
            for i, m in enumerate(notes):       # a quick down-strum, doubled left and right
                for stem, pan, take in (("gtr_l", -.7, 1), ("gtr_r", .7, 2)):
                    s.egtr(a + i * .035, b, m, v, tone="clean", stem=stem, pan=pan, take=take, art=art, pickup="bridge")

    def brass(self, st, ln, notes=E9, v=.85, fall=0):
        if self.ok(st):
            s.cs80(*self._p(st, ln), [m for m in notes], v, swell=.02, rel=.12, bright=.95, fall=fall, stem="brass")

    def horn(self, st, ln, m, v=.8):
        if self.ok(st):
            s.horn(*self._p(st, ln), m, v, stem="horn")

    def d(self, st, *notes, v=.8):
        if self.ok(st):
            for n in notes:
                s.kit(self._p(st, 1)[0], 1, n, v)


# 0.0 title: the bass introduces itself, guitar joins
i = At(.007, STEP, 3.62)
i.riff(PICKUP); i.riff(RIFF[:-1], 4)
i.bass(19, .8, 39, .85)
for st in (8, 16): i.d(st, STICK, v=.7)
for st in range(4, 20, 2): i.d(st, HAT, v=.35 + .1 * (st % 4 == 0))
for st in (11, 14, 15): i.gtr(st, .5, v=.6)
i.d(18, SNARE, v=.45); i.d(19, FLOOR, v=.6)

# 3.5 jog: one step of hers = one eighth. Kick for one foot, snare for the other
j = At(3.63, STEP, 8.48)
j.riff(RIFF); j.riff(RIFF[:7], 16); j.riff([(25, .8, 37, .85), (26, .5, 39, .9)])
for st in range(0, 26, 2): j.d(st, KICK if st % 4 == 0 else SNARE, v=.95 if st % 4 == 0 else .85)
for st in range(26): j.d(st, HAT, v=.6 if st % 2 == 0 else .38)
j.d(0, CRASH, v=.7); j.d(25, TOM, v=.7); j.d(26, FLOOR, v=.8)
for st in (1, 3, 5, 9, 11, 13, 17, 19, 21, 25): j.gtr(st, .45, E9 if st % 16 < 8 else A9, .65)
for st, ln in ((0, .8), (6, .6), (7, 1.2), (16, .8), (22, .6), (23, 1.2)): j.brass(st, ln)
for st, ln, m in ((8, 1, 59), (9, 1, 62), (10, 2.2, 64), (13, .8, 67), (14, 1.6, 64), (24, 1, 62), (25, 1.4, 64)): j.horn(st, ln, m)

# 8.5 the same jog four times slower: the same riff four times slower, on her slowed-down feet
w = At(8.62, STEP * 4, 13.45)
w.riff([(a, ln * .8, m, v) for a, ln, m, v in RIFF], v=.95)
for st in (0, 4): w.d(st, KICK, v=.95); w.d(st + 2, SNARE, v=.8)
for k in range(13): w.d(k * .5, RIDE, v=.42 if k % 2 == 0 else .3)
for st, ch in ((0, E9), (2, E9), (4, A9), (6, E9)): w.gtr(st + .5, 1.2, ch, .5)
w.brass(0, .5); w.brass(4, .5, A9)
for st, ln, m in ((1, .9, 59), (2, .9, 62), (3, 1.7, 64), (5, .9, 67), (5.9, .7, 64)): w.horn(st, ln, m, .6)

# 13.5 jump: walk up in the crouch, nothing in the air, everything on the landing (14.448 and 16.348)
for crouch, off, land, stop in ((13.52, 14.02, 14.448, 15.36), (15.42, 15.92, 16.348, 17.26)):
    c = At(crouch, .125, stop); c.riff(PICKUP); c.d(2, SNARE, v=.45); c.d(3, SNARE, v=.55)
    o = At(off, .125, stop); o.bass(0, .8, 40, .95); o.d(0, KICK, RIM, v=.8); o.brass(0, .7); o.gtr(0, .6)
    l = At(land, .2375, stop)                       # her cheeks bounce back four times a second; so does the bass
    l.d(0, KICK, RIM, CRASH, v=1); l.bass(0, .9, 28, 1); l.brass(0, 1.3, v=.95, fall=2); l.gtr(0, .9, v=.85)
    for k, (m, v) in enumerate(((40, .85), (38, .7), (35, .55))): l.bass(k + 1, .7, m, v); l.d(k + 1, HAT, v=.6 - .12 * k)
    l.d(2, KICK, v=.7)

# 17.3 slow landing (she touches down at 18.04), then the riff at half speed
p = At(17.31, STEP, 18.0); p.bass(0, .9, 35, .7); p.bass(1.35, .9, 37, .75); p.bass(2.7, .9, 39, .85)
h = At(18.04, STEP * 2, 21.72)
h.d(0, KICK, RIM, CRASH, v=1); h.riff([(a, ln * .85, m, v) for a, ln, m, v in RIFF[:7]]); h.brass(0, 1.4, v=.95, fall=2); h.gtr(0, 1.5, v=.8)
h.d(3, KICK, v=.7); h.d(4, KICK, v=.8); h.d(2, SNARE, v=.8); h.d(6, SNARE, v=.85); h.d(8, KICK, v=.9)
for st in range(1, 10): h.d(st, HAT, v=.5 if st % 2 == 0 else .35)
for st in (3.5, 5.5, 7.5): h.gtr(st, .4, v=.6)
for st, ln, m in ((4, 1, 59), (5, 1, 62), (6, 2, 64), (8, .8, 67), (9, 1, 64)): h.horn(st, ln, m, .7)
h.d(9.5, TOM, v=.7); h.d(10, FLOOR, v=.85)

# 21.8 twist: every end of a hip swing is an eighth; last hit on the last swing
t = At(21.947, .294 / 2, 25.2)
t.riff(RIFF); t.riff(PICKUP, 16)
for st in (0, 6, 8, 14): t.d(st, KICK, v=.95)
for st in (4, 12): t.d(st, RIM, v=.9)
for st in range(0, 18): t.d(st, HAT, v=.6 if st % 2 == 0 else .36)
t.d(0, CRASH, v=.75); t.d(17, SNARE, v=.55); t.d(18, TOM, v=.75); t.d(19, FLOOR, v=.85)
for st in (2, 5, 7, 10, 13, 15): t.gtr(st, .5, E9 if st < 8 else A9, .7)
for st, ln in ((0, .8), (3, .7), (11, .7)): t.brass(st, ln)
for st, ln, m in ((4, 1, 59), (5, 1, 62), (6, 2, 64), (8, 1.4, 67), (10, 1, 64), (12, 1, 62), (13, 2.4, 64), (16, 1, 67), (17, 1, 68), (18, 1.6, 71)): t.horn(st, ln, m)
t.d(20, KICK, RIM, CRASH, v=1); t.bass(20, 5, 28, 1); t.brass(20, 1.6, v=1, fall=2); t.gtr(20, 5, v=.9); t.horn(20, 1.5, 64, .85)

s.bus["brass"] = dict(hp=160, tape=.35, reverb=(.7, .12, 5000, .01), width=.8)
s.bus["horn"] = dict(hp=180, tape=.3, delay=(.75, .2, .12, 3000), reverb=(.8, .12, 5000, .01))
s.bus["bassg"] = dict(tape=.6)            # harmonics, so the riff is there on phone speakers too
s.targets.update(bassg=-17.5, kit=-15, gtr_l=-21.5, gtr_r=-21.5, brass=-18.5, horn=-19)
if __name__ == "__main__":
    render_loop(s, sys.argv[1])
