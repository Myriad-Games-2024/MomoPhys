# MomoPhys 🍑

Buttock and thigh secondary motion for adult 3D characters, from a few lightweight equations. "Momo" is both peach (桃) and thigh (もも).

![No physics, a stock jiggle bone, and MomoPhys side by side](demo/video/preview.gif)

[Watch the full video](demo/video/momophys_demo.mp4) (sound on: the music follows her steps and landings) or [the 21-second vertical cut](demo/video/momophys_short.mp4)

Give it the motion of the pelvis and the two thigh bones. It returns the displacement of 114 surface points: 25 per buttock, 32 per thigh. Seats, hands, balls and the other thigh can press on them.

| File | For |
|---|---|
| `src/momophys/` | Python 3.9+, standard library only (about 0.6 ms per frame, 3 to 4 ms in heavy contact) |
| `godot/momo_phys.gd` | Godot 4 `SkeletonModifier3D`, tested on 4.7.2 (about 1 ms per frame, 2 ms in contact) |
| `momophys.js` | web games, one file, no dependencies (about 0.1 ms per frame, 0.4 ms in contact) |
| `demo/index.html` | interactive playground |
| `demo/character/character.glb` | rigged test character with 6 animations and 4 jiggle bones |
| `demo/character/character_ripple.glb` | the same with 114 ripple bones, for the full skin motion in Godot |
| `science/` | the finite element models behind the numbers |

## The science

![A landing, errors, and a board pressed into the cheek: library against the full finite element model](docs/validation.png)

Version 0.1 was tuned by eye. Since 0.2 the motion comes from finite element models of a buttock and a thigh, built with stiffness values measured on living people. On motions and body sizes that were not used to make it, the library stays within 5 to 14 % of the full buttock model and 4 to 20 % of the full thigh model. Methods, sources and everything that is still a guess: [docs/VALIDATION.md](docs/VALIDATION.md).

> The finite element models are simplified shapes, not scans, and nothing here was checked against a person. It is for animation, not for medicine.

## Python

```bash
pip install .
```
```python
from momophys import LowerBody, drive_from_poses

pelvis = drive_from_poses(pelvis_positions, pelvis_rotations, fps=60, loop=True)
left   = drive_from_poses(left_hip_positions, left_thigh_rotations, fps=60, loop=True)
right  = drive_from_poses(right_hip_positions, right_thigh_rotations, fps=60, loop=True)

body = LowerBody(fullness=0.7, garment="shorts", adult=True)
for p, l, r in zip(pelvis, left, right):
    moved = body.step(1 / 60, p, l, r)
    moved["glute_L"][12]      # centre of the left cheek: (left, up, forward) in metres
    body.bone_offsets()       # or one offset per region, for jiggle bones
```
### Contact

```python
from momophys import ball, capsule, plane, to_local

seat = plane((0, 0.45, 0), (0, 1, 0))                      # world: a point on it, and its normal toward the body
moved = body.step(1 / 60, p, l, r,
                  touch={"glute_L": [to_local(seat, pelvis_position, pelvis_rotation)],
                         "thigh_L": [to_local(seat, left_hip_position, left_thigh_rotation)]},
                  legs=(left_thigh_in_pelvis, right_thigh_in_pelvis))   # lets the thighs press on each other
body.patches["glute_L"].force                              # push in newtons: for sounds, haptics, or cushions
```
`ball(centre, radius)` and `capsule(a, b, radius)` work the same way. Press up to about 4 cm deep. Beyond that you are in the bone, and the forces get silly.

`python examples/bounce.py` runs without any data. For a mesh, use `vertex_weights` and `vertex_offset`. For live input, use one `BoneTracker` per bone.

**Frames.** Metres, y up, x = body's left, z = forward. The pelvis origin is midway between the hip joints; each thigh's origin is its hip joint. The body is 1.70 m tall: divide positions by `height / 1.70` going in and multiply displacements by it coming out.

## Godot 4

1. Copy `godot/momo_phys.gd` into the project and add a `MomoPhys` node under the `Skeleton3D`.
2. Fill in the pelvis and thigh bone names, and your jiggle bones (one per cheek, one per thigh, weighted to the soft area).
3. Set `height`, and turn on `adult`. Tune `fullness`, `garment` and `gain`.

**Contact.** Add `CollisionShape3D` nodes to `colliders`: sphere, capsule, world boundary, or box (as one flat side, for seats and walls). `pressure(region)` gives the push in newtons. `thighs_touch` is on by default.

**Full ripple.** Instead of one jiggle bone per region, a rig can have one bone per surface point, named `MomoGluteL00` to `24`, `MomoGluteR..`, `MomoThighL00` to `31` and `MomoThighR..`. The node finds them by name. `demo/character/character_ripple.glb` is an example (it uses eight weights per vertex).

Call `heel_strike(side)` from an animation method track for footfalls, and `reset()` after a respawn. Large jumps in position are ignored as teleports. The rest pose must face +Z.

## Test character

`demo/character/character.glb` works with the Godot node as it is. `pelvis_bone` and the two thigh bones already match the defaults. The jiggle bones are `LeftGluteJiggle`, `RightGluteJiggle`, `LeftThighJiggle` and `RightThighJiggle`. Clips: Idle, Walk, Run, Jump, Squat, Twist.

The videos were made with version 0.1 (commit `e0c8feb`); 0.2 moves differently. Settings in the video: fullness 1, shorts, softness 1.3, damping 0.7. The "stock jiggle bone" is one damped spring per region with the same base frequency and damping, but no stretch limit and no links between points. The hair sway is a simple spring, the same in all three.

The video moves the mesh with all 114 points (`vertex_weights`). In Godot, `character.glb` has one jiggle bone per region, and `character_ripple.glb` shows the full ripple.

The music, "Peach Strut", is written in `demo/video/music/peach_strut.py` with a MIDI file next to it. Rendering it again needs Myriad Games' private music kit. Drum samples: Salamander Drumkit by Alexander Holm (CC BY-SA 3.0).

The scripts that built the character and the video are in `demo/character/build` (NumPy, SciPy, trimesh, rtree, Pillow, Playwright, ffmpeg).

## Settings

| Setting | Range | Effect |
|---|---|---|
| `fullness` | 0 to 1 | size, travel and a slower sway |
| `garment` | none, shorts, leggings, jeans, compression | support |
| `softness` | 0.5 to 2 | 1 = measured, relaxed tissue; larger = wider, slower |
| `damping` | 0.25 to 2 | smaller = rings longer |
| `flex` | 0 to 1 per side | muscle contraction; 1 is about 20 % of full effort (2.6 times as stiff) |

## Not modelled

The body's weight does not find its own seat height: you place the pelvis, the flesh gives way. Buttocks do not touch the thighs in a deep squat, and the two cheeks stop at the midline instead of pressing on each other. Skin does not wrinkle, and long-lasting dents recover at once.

## Tests

```bash
pip install pytest && pytest
node tests/test_js.cjs
```
Both ports are compared with the Python output in `tests/golden.json` (rebuild it with `tests/make_golden.py`). `tests/test_godot.gd` says how to run the Godot one.

## Adults only

The constructor needs `adult=True`. Please attach it to adult characters only.

## Credit

Concept, drive format and the adult confirmation follow [NatuPy](https://github.com/mino-minomushi/NatuPy) by るー (MIT). The model, code and numbers here are new. The code is under the MIT license. The test character (body and hair) belongs to Myriad Games and is not covered by it.
