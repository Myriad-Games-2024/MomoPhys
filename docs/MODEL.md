# Equations

Each region is a sheet of points on one bone. For a point at rest position **p**, with displacement **u**, r = p + u:

    g  = f − α × r − ω × (ω × r) − 2 ω × u̇ + (0, 9.80665, 0)       zero when standing still
    ü  = g − K u − K (kₙ − 1)(u·n) n − kᵥ mean(u·n) n
           + k_c (mean neighbour u − u) + c_c (mean neighbour u̇ − u̇) − C u̇
    K  = K₀ (1 + s + s²),   s = |u|² / travel²

- **K₀** is softest where the tissue is deepest: just below the middle of the cheek, and the inner and back thigh.
- **kₙ** makes pushing in and out stiffer than sliding.
- **kᵥ** keeps the volume roughly constant: pushed in here, it bulges there.
- **k_c, c_c** pass the motion between neighbours, so a shock travels as a ripple.
- **K** grows with stretch, as skin and cloth go taut. |u| never exceeds 1.6 × travel.
- `flex` multiplies K by up to 3.2 and C by up to 1.8. Hip flexion stretches the buttock and adds up to 0.35 flex.
- A stiff wall at the midline keeps each cheek on its own side.

Steps are at most 4 ms, implicit in the spring and damper. Base frequencies are 4.6 Hz (buttock) and 6.6 Hz (thigh) at fullness 0.5, chosen by eye.
