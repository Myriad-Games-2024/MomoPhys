# Equations

Each region is a few vibration shapes φⱼ of a finite element model (12 for a buttock, 16 for a thigh), seen at its surface points. Their amounts qⱼ follow

    q̈ + C q̇ + K q = P·f + S : A − 2 ω·(Γ q̇) + φᵀ p

- **f** is gravity minus the acceleration of the bone, plus 9.80665 upward, so standing still gives zero.
- **A** holds the parts that grow with distance from the bone's origin: angular acceleration, and ω × (ω × r).
- **Γ** couples the shapes when the bone turns: the Coriolis force. For a butt.
- **p** are the contact pushes, in newtons.
- **K** = kⱼ × size × garment ÷ softness × (1 + 1.6 flex) × (1 + s + s²), where s compares the displacement with `travel`, the length at which skin and cloth go taut. Displacements stop near 1.6 × travel.
- **C** is proportional to stiffness: fast shapes die out sooner.

P, S, Γ, φ and k come from `science/export.py`. Shapes come from fullness 0.5; other sizes only scale the frequencies.

**Contact.** A point inside a ball, capsule, plane or the other thigh gets the push that puts it back on the surface at the end of the step (never a pull). The skin's answer to a push has two parts: the shapes above, and a local dent with a bulge around it, from the same finite element model. Friction is 0.4 of the push. The two thighs share an overlap half and half.

Steps are at most 4 ms, with the average-acceleration (Newmark) rule, which adds no damping of its own.
