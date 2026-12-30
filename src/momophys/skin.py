"""Spread the motion of the points over the vertices of a mesh."""
import math


def vertex_weights(vertex, points, spread=0.036, reach=0.090):
    """[(point index, weight)] for one vertex; vertex and points are both in the bone frame at rest."""
    d = [math.dist(vertex, p) for p in points]
    w = [math.exp(-0.5 * (t / spread) ** 2) for t in d]
    q = max(0.0, 1 - min(d) / reach)
    fade, total = q * q * (3 - 2 * q), sum(w) or 1.0
    # Full strength close to the points, fading out smoothly toward the rest of the body.
    fade = min(1.0, 2.2 * fade)
    return [(i, fade * x / total) for i, x in enumerate(w) if fade * x / total > 1e-3]


def vertex_offset(weights, moved):
    return tuple(sum(w * moved[i][a] for i, w in weights) for a in range(3))
