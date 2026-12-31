# Where the numbers come from, and how far to trust them

Serious methods, silly subject.

## Measured on people, and used here

| What | Value | Source |
|---|---|---|
| Shear modulus of gluteal skin and fat | 1182 Pa | Then et al. 2007 (MRI and loading, in vivo) |
| Shear modulus of gluteal muscle, relaxed | 1025 Pa | same |
| Shear modulus of thigh muscle, relaxed | 3.67 to 3.69 kPa | Debernard et al. 2013; Bensamoun et al. 2008 |
| The same at 20 % effort | 9.52 kPa, 2.6 times as stiff | Bensamoun et al. 2008 |
| Fat on a woman's lower thigh | 16.7 mm | ultrasound study, J Ultrason 2019 (PMC6750335) |

The models use 1100 Pa for the whole buttock and for thigh fat, and 3700 Pa for thigh muscle.

These measurements disagree between methods. Elastography gave 0.59 kPa for gluteal fat and 0.75 kPa for muscle (ISMRM 2017, 5121), about half the values above. That would lower the buttock frequencies by 15 to 27 %. Use `softness` to explore it.

## The finite element models

`science/fem.py`: 8-node bricks, linear elastic, nearly incompressible (Poisson's ratio 0.49, averaged volume change), 1000 kg/m³. The buttock is an ellipsoid cap, 65 to 80 mm deep, held at the bone side and the rim. The thigh is a tapered cylinder with fat over muscle around an off-centre femur. Halving the element size changes the lowest frequencies by less than 2 %.

Lowest frequency: buttock 4.7 to 7.0 Hz, thigh 2.4 to 3.4 Hz, from very full to athletic.

## Library against full model

`python science/validate.py`. The motions (a jog with pelvic rotation, a 4 g landing, a fast twist), fullness 0.25 and 1, and the finer mesh played no part in making the library. Error is the size of the difference over all points and times, divided by the size of the motion.

| | 0.1, by eye | 0.2 |
|---|---|---|
| Buttock, 12 checks | 33 to 62 % | 5 to 14 % |
| Thigh, 12 checks | 60 to 95 % | 4 to 20 % |

Version 0.1 was tuned for looks and never aimed at this tissue stiffness, so part of its error is simply another choice of softness.

Pressing a flat, slippery board into the cheek:

| Depth | Full model (fine mesh) | Library |
|---|---|---|
| 5 mm | 0.83 N | 0.99 N |
| 10 mm | 2.85 N | 2.70 N |
| 15 mm | 5.94 N | 6.83 N |
| 20 mm | 10.1 N | 12.4 N |
| 30 mm | 21.7 N | 27.3 N |

## Against published observations

| Observation | Published | Library |
|---|---|---|
| Thigh wobble while running, frequency | 3 to 55 Hz (Arch Appl Mech 2010, s00419-010-0458-z) | lowest 2.4 to 3.4 Hz: at or just below the slow end |
| Thigh wobble while running, travel relative to bone | 3 mm to 4 cm (same) | inner thigh, up and down: 16 to 35 mm in all |
| Compression clothing | less movement (PMC7034367) | less movement |

These are different people, muscles and places on the leg. They show that the numbers are not absurd, not that they are right.

## Things that failed

- Refitting the version 0.1 equations to the finite element model left errors of 35 to 78 %. Points on springs cannot sway and slide like flesh.
- Adding the pressure of the flesh's own weight at the surface, our best guess at the missing physics, hardly helped.
- The first contact model treated each point as a needle and pushed back 4 to 5 times too softly. Points now stand for a patch of skin.

## Still a guess

- **Damping** (0.17 and 0.20 of critical). The full models use the same values, so the checks say nothing about it.
- **Stretch stiffening** (`travel`), the garment settings and friction. The full models are linear and naked.
- **Real sitting loads.** Tissue under a seated person loses up to 64 % of its thickness (Front Phys 2023, 1209538) and stiffens steeply. A linear model does not cover that, so do not read the newtons as sitting forces.
- **Shape.** Simple solids, one fat layer, no separate skin, no fascia, no gluteal fold.
- **People.** Nothing here was compared with a recording of a person.
