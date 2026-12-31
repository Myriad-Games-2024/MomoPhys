## MomoPhys for Godot 4: buttock and thigh secondary motion for adult 3D characters. MIT license.
## Add as a child of a Skeleton3D, after your animation, and fill in the bone names.
## The same equations as src/momophys/model.py. The rest pose must face +Z with Y up.
##
## Two ways to move the skin: one jiggle bone per region (fill in the names below), or the full ripple, with a bone
## for every surface point. Ripple bones are found by name: MomoGluteL00 to 24, MomoGluteR.., MomoThighL00 to 31, MomoThighR..
class_name MomoPhys
extends SkeletonModifier3D

const G := 9.80665
const HIP_X := 0.088
const REGIONS := ["GluteL", "GluteR", "ThighL", "ThighR"]
const GARMENT_VALUES := [Vector3(1, 1, 1), Vector3(1.25, 1.15, 0.92), Vector3(1.7, 1.35, 0.78),
	Vector3(2.8, 1.9, 0.55), Vector3(3.6, 2.2, 0.45)]

@export_group("Driving bones")
@export var pelvis_bone := "Hips"
@export var left_thigh_bone := "LeftUpperLeg"
@export var right_thigh_bone := "RightUpperLeg"
@export_group("Jiggle bones (leave empty to skip)")
@export var left_glute_jiggle := ""
@export var right_glute_jiggle := ""
@export var left_thigh_jiggle := ""
@export var right_thigh_jiggle := ""
@export_group("Body")
## Must be on: this model is for adult characters only.
@export var adult := false
@export_range(0.0, 1.0) var fullness := 0.5: set = _set_fullness
@export_enum("None", "Shorts", "Leggings", "Jeans", "Compression") var garment := 0: set = _set_garment
@export_range(0.5, 2.0) var softness := 1.0: set = _set_softness
@export_range(0.25, 2.0) var damping := 1.0: set = _set_damping
## Height of the character in metres.
@export var height := 1.70
@export_group("Contact")
## Let the thighs press on each other.
@export var thighs_touch := true
## What may press on the body: CollisionShape3D nodes with a sphere, capsule, world boundary, or box.
## A box acts as one flat side, the one that faces the body: fine for seats, walls and floors.
@export var colliders: Array[CollisionShape3D] = []
@export_group("Look")
## Multiplies the final offset. 1 is the simulated size.
@export_range(0.0, 3.0) var gain := 1.0
## Muscle contraction, 0 to 1. Drive these from gameplay (sprint start, landing, kick).
@export_range(0.0, 1.0) var flex_left := 0.0
@export_range(0.0, 1.0) var flex_right := 0.0
## Accelerations above this (m/s^2) count as a teleport and are ignored.
@export var teleport_acceleration := 1500.0

var patches: Array[Patch] = []
var _trackers: Array[Tracker] = []
var _dirty := true
var _ripple := [PackedInt32Array(), PackedInt32Array(), PackedInt32Array(), PackedInt32Array()]


class Patch:
	var kind: String
	var side: float
	var full: float
	var m: int
	var n: int
	var rest := PackedVector3Array()
	var normal := PackedVector3Array()
	var u := PackedVector3Array()
	var loose := PackedFloat64Array()
	var press := PackedFloat64Array()  # newtons at each point
	var k := PackedFloat64Array()
	var c := PackedFloat64Array()
	var q := PackedFloat64Array()
	var v := PackedFloat64Array()
	var size := PackedFloat64Array()
	var shape := PackedVector3Array()  # [point * m + mode]
	var push := PackedVector3Array()
	var spin: Array[Basis] = []  # rows as in the Python version
	var curl := PackedVector3Array()
	var dent: Array
	var toward := PackedVector3Array()
	var slack := PackedFloat64Array()
	var firm: float
	var travel: float
	var room := 9.0
	var give := 1.0
	var wall: Array = []
	var last: Array[Vector3] = []
	var last_touch: Array = []

	func _init(kind_: String, side_: float, full_: float, cloth: Vector3, soft: float, damp: float) -> void:
		kind = kind_
		side = side_
		full = full_
		var d: Dictionary = SHAPES[kind]
		m = d.modes
		if kind == "glute":
			_glute_points()
		else:
			_thigh_points()
		n = rest.size()
		var f := full - 0.5
		var scale: float = 1.0 + (d.scale[2] - d.scale[0]) * f + 2.0 * (d.scale[0] + d.scale[2] - 2.0) * f * f
		firm = scale * scale * cloth.x / soft
		var low := INF
		for w: float in d.w2:
			k.append(w * firm)
			low = minf(low, w * firm)
		var zeta := 0.17 if kind == "glute" else 0.20
		for x in k:
			c.append(2.0 * zeta * x / sqrt(low) * cloth.y * damp / sqrt(cloth.x))
		travel = (0.045 if kind == "glute" else 0.040) * (0.75 + 0.5 * full) * cloth.z * sqrt(soft)
		var flip := Vector3(side, 1, 1)
		for i in n:
			for j in m:
				shape.append(Vector3(d.shape[3 * i * m + j], d.shape[(3 * i + 1) * m + j], d.shape[(3 * i + 2) * m + j]) * flip)
		for j in m:
			push.append(Vector3(d.push[3 * j], d.push[3 * j + 1], d.push[3 * j + 2]) * flip)
			var rows := Basis()
			for a in 3:
				rows[a] = Vector3(d.spin[9 * j + 3 * a], d.spin[9 * j + 3 * a + 1], d.spin[9 * j + 3 * a + 2]) * flip * flip[a]
			spin.append(rows)
		for i in m * m:
			curl.append(Vector3(d.curl[3 * i], d.curl[3 * i + 1], d.curl[3 * i + 2]) * flip * side)
		dent = d.dent
		var top := 0.0
		var sag := 0.0
		for i in n:
			var t := [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
			for j in m:
				for a in 3:
					t[a] += shape[i * m + j] * (push[j][a] / d.w2[j])
			loose.append(sqrt(t[0].length_squared() + t[1].length_squared() + t[2].length_squared()))
			top = maxf(top, loose[i])
			sag = maxf(sag, t[1].length_squared())
		for i in n:
			loose[i] /= top
		var rough := 0.0
		for j in m:
			var z := 0.0
			for i in n:
				z = maxf(z, shape[i * m + j].length_squared())
			size.append(z)
			rough += z * pow(push[j].y / d.w2[j], 2.0)
		for j in m:
			size[j] *= sag / rough / (travel * travel)
		if kind == "glute":
			wall = [["plane", Vector3(side * 0.004, 0, 0), Vector3(side, 0, 0), 0.0]]
			for p in rest:
				room = minf(room, side * p.x - 0.004)
		else:
			for p in rest:
				slack.append(maxf(0.0, _other(p, Basis(), Vector3(1, 0, 0))[0]))
		reset()

	func _glute_points() -> void:
		var radii := Vector3(0.074 + 0.012 * full, 0.088 + 0.010 * full, 0.070 + 0.034 * full)
		var centre := Vector3(0.084 + 0.004 * full, -0.035, -0.060)
		var flip := Vector3(side, 1, 1)
		for r in 5:
			for i in 5:
				var a := deg_to_rad(-56 + 28 * i)
				var b := deg_to_rad(52 - 28 * r)
				var d := Vector3(sin(a) * cos(b), sin(b), -cos(a) * cos(b))
				rest.append((centre + radii * d) * flip)
				normal.append((d / radii * flip).normalized())

	func _thigh_points() -> void:
		for r in 4:
			var y := -0.09 - 0.075 * r
			for i in 8:
				var a := deg_to_rad(45.0 * i)
				var d := Vector3(side * sin(a), 0, cos(a))
				rest.append(d * _radius(y) + Vector3(0, y, 0))
				normal.append(d)

	func _radius(y: float) -> float:
		return (0.083 + 0.1 * (y + 0.09)) * (0.90 + 0.22 * full)

	func reset() -> void:
		q.resize(m)
		v.resize(m)
		press.resize(n)
		u.resize(n)
		toward.resize(n)
		q.fill(0.0)
		v.fill(0.0)
		press.fill(0.0)
		u.fill(Vector3.ZERO)
		last.clear()
		last_touch.clear()

	## Newtons with which everything that touches this region pushes on it.
	func force() -> float:
		var s := 0.0
		for p in press:
			s += p
		return s

	func kick(velocity: Vector3) -> void:
		for j in m:
			v[j] += push[j].dot(velocity)

	func _surface() -> PackedVector3Array:
		var out := PackedVector3Array()
		out.resize(n)
		for i in n:
			var s := Vector3.ZERO
			var o := i * m
			for j in m:
				s += shape[o + j] * q[j]
			out[i] = s
		return out

	## Depth of p in the other thigh. turn = from this thigh's frame to the other's, out = the pelvis' left in this frame.
	func _other(p: Vector3, turn: Basis, out: Vector3) -> Array:
		var r := turn * (p + out * (2.0 * side * HIP_X))
		if r.y <= -0.40 or r.y >= 0.0:
			return [-9.0, Vector3.ZERO]
		var s := maxf(Vector2(r.x, r.z).length(), 1e-9)
		return [_radius(r.y) - s, turn.transposed() * Vector3(r.x / s, 0, r.z / s)]

	static func _reach(t: Array, p: Vector3) -> Array:
		var d: Vector3 = p - t[1]
		if t[0] == "plane":
			return [-d.dot(t[2]), t[2]]
		var e: Vector3 = t[2] - t[1]
		var l := e.length_squared()
		if l > 1e-12:
			d -= e * clampf(d.dot(e) / l, 0.0, 1.0)
		var s := d.length()
		return [t[3], Vector3.ZERO] if s < 1e-9 else [t[3] - s, d / s]

	## force = gravity minus acceleration, omega = angular velocity, alpha = angular acceleration (bone frame).
	## touch = [[kind, a, b, radius], ...] in the bone frame. legs = [] or [turn, out] for _other.
	func step(dt: float, force_: Vector3, omega: Vector3, alpha: Vector3, tense: float, touch: Array = [], legs: Array = []) -> void:
		if last.is_empty():
			last = [force_, omega, alpha]
		var now := wall + touch
		var old := last_touch if last_touch.size() == now.size() else now
		var speed := PackedVector3Array()
		for i in now.size():
			speed.append((now[i][1] - old[i][1]) / dt)
		var count := maxi(1, ceili(dt / 0.004 - 1e-6))
		var busy := not touch.is_empty() or not legs.is_empty()
		for i in count:
			var w := (i + 0.5) / count
			var mid := []
			for j in now.size():
				mid.append([now[j][0], old[j][1].lerp(now[j][1], w), old[j][2].lerp(now[j][2], w), now[j][3]] if now[j][0] == old[j][0] else now[j])
			_substep(dt / count, last[0].lerp(force_, w), last[1].lerp(omega, w), last[2].lerp(alpha, w), tense, busy, mid, legs, speed)
		last = [force_, omega, alpha]
		last_touch = now
		u = _surface()
		for j in n:
			if press[j] > 0.0:
				for i in n:
					u[i] += toward[j] * (dent[i * n + j] * press[j] * give)

	func _substep(h: float, f: Vector3, w: Vector3, a: Vector3, tense: float, busy: bool, touch: Array, legs: Array, speed: PackedVector3Array) -> void:
		f.y += G
		var ww := w.length_squared()
		var s0 := Vector3(ww - w.x * w.x, a.z - w.x * w.y, -a.y - w.x * w.z)
		var s1 := Vector3(-a.z - w.x * w.y, ww - w.y * w.y, a.x - w.y * w.z)
		var s2 := Vector3(a.y - w.x * w.z, -a.x - w.y * w.z, ww - w.z * w.z)
		var s := 0.0
		for j in m:
			s += size[j] * q[j] * q[j]
		if s > 2.56:  # taut: nothing goes further
			var r := 1.6 / sqrt(s)
			for j in m:
				q[j] *= r
				v[j] *= r
			s = 2.56
		var stiff := (1.0 + 1.6 * tense) * (1.0 + s + s * s)
		var damp := 1.0 + 0.8 * tense
		give = 1.0 / (firm * stiff)
		var now := PackedFloat64Array()
		var soft := PackedFloat64Array()
		now.resize(m)
		soft.resize(m)
		var turning := ww > 0.0
		for j in m:
			var b := spin[j]
			var x := push[j].dot(f) + b[0].dot(s0) + b[1].dot(s1) + b[2].dot(s2)
			if turning:  # Coriolis
				var g := Vector3.ZERO
				for l in m:
					g += curl[j * m + l] * v[l]
				x -= 2.0 * g.dot(w)
			var kj := k[j] * stiff
			var cj := c[j] * damp
			var e := h * h * kj / 4.0
			soft[j] = h / (1.0 + h * cj / 2.0 + e)
			now[j] = (v[j] * (1.0 - h * cj / 2.0 - e) + h * (x - kj * q[j])) * soft[j] / h
		for j in m:
			q[j] += h / 2.0 * (v[j] + now[j])
		v = now
		if busy or sqrt(s) * travel > 0.8 * room:
			_contact(h, soft, touch, legs, speed)
		else:
			press.fill(0.0)

	func _contact(h: float, soft: PackedFloat64Array, touch: Array, legs: Array, speed: PackedVector3Array) -> void:
		var at := _surface()
		var on := PackedInt32Array()
		var deep := PackedFloat64Array()
		var move := PackedVector3Array()
		var f := PackedFloat64Array()
		for i in n:
			var p := rest[i] + at[i]
			var best := -0.012
			var found := false
			var by := Vector3.ZERO
			var way := Vector3.ZERO
			for j in touch.size():
				var r := _reach(touch[j], p)
				if r[0] > best and normal[i].dot(r[1]) < 0.3:
					best = r[0]
					way = r[1]
					by = speed[j]
					found = true
			if not legs.is_empty():
				var r := _other(p, legs[0], legs[1])
				var e: float = 0.5 * (r[0] - slack[i])
				if e > best:
					best = e
					way = r[1]
					found = true
			if found:
				on.append(i)
				deep.append(best)
				move.append(by)
				f.append(press[i])
				toward[i] = way
		press.fill(0.0)
		if on.is_empty():
			return
		var na := on.size()
		var along := PackedFloat64Array()
		for i in on:
			for j in m:
				along.append(shape[i * m + j].dot(toward[i]))
		var row := PackedFloat64Array()
		row.resize(na * na)
		for a in na:
			for b in range(a, na):
				var x := 0.0
				for j in m:
					x += soft[j] * along[a * m + j] * along[b * m + j]
				row[a * na + b] = dent[on[a] * n + on[b]] * give + h * x
				row[b * na + a] = dent[on[b] * n + on[a]] * give + h * x
		for r in 8:
			for a in na:
				var x := 0.0
				for b in na:
					x += row[a * na + b] * f[b]
				f[a] = maxf(0.0, f[a] + (deep[a] - x) / row[a * na + a])
		var total := PackedFloat64Array()
		total.resize(m)
		for a in na:
			var i := on[a]
			press[i] = f[a]
			if f[a] == 0.0:
				continue
			var vel := -move[a]
			for j in m:
				vel += shape[i * m + j] * v[j]
			var slip := vel - toward[i] * vel.dot(toward[i])
			var length := slip.length()
			var drag := minf(0.4 * f[a] / length, 0.3) if length > 1e-6 else 0.0
			for j in m:
				total[j] += f[a] * along[a * m + j] - drag * shape[i * m + j].dot(slip)
		for j in m:
			v[j] += soft[j] * total[j]
			q[j] += h * soft[j] * total[j]

	## One offset for a single jiggle bone.
	func offset() -> Vector3:
		var total := 0.0
		var out := Vector3.ZERO
		for i in n:
			var w := loose[i] * loose[i]
			out += u[i] * w
			total += w
		return out / total


class Tracker:
	var p: Vector3
	var r: Basis
	var v: Vector3
	var w: Vector3
	var acc := Vector3.ZERO
	var alpha := Vector3.ZERO
	var frames := 0

	func update(dt: float, position: Vector3, rotation: Basis, limit: float) -> void:
		if frames > 0:
			var new_v := (position - p) / dt
			var q := (r.transposed() * rotation).get_rotation_quaternion()
			if q.w < 0.0:
				q = -q
			var im := Vector3(q.x, q.y, q.z)
			var sine := im.length()
			var new_w := im * ((2.0 if sine < 1e-7 else 2.0 * atan2(sine, q.w) / sine) / dt)
			if frames > 1:
				var raw := (new_v - v) / dt
				if raw.length() > limit:  # teleport: start again, keep the sway going
					frames = 0
					acc = Vector3.ZERO
					alpha = Vector3.ZERO
					new_w = Vector3.ZERO
				else:
					var blend := 1.0 - exp(-dt / 0.012)
					acc = acc.lerp(raw, blend)
					alpha = alpha.lerp((new_w - w) / dt, blend)
			v = new_v
			w = new_w
		frames += 1
		p = position
		r = rotation

	func force() -> Vector3:
		return r.transposed() * (-acc - Vector3(0, G, 0))


func rebuild() -> void:
	var cloth: Vector3 = GARMENT_VALUES[garment]
	patches = [Patch.new("glute", 1, fullness, cloth, softness, damping), Patch.new("glute", -1, fullness, cloth, softness, damping),
		Patch.new("thigh", 1, fullness, cloth, softness, damping), Patch.new("thigh", -1, fullness, cloth, softness, damping)]
	_trackers = [Tracker.new(), Tracker.new(), Tracker.new()]
	_dirty = false
	var sk := get_skeleton()
	for i in 4:
		_ripple[i] = PackedInt32Array()
		if sk and sk.find_bone("Momo%s00" % REGIONS[i]) >= 0:
			for j in patches[i].n:
				_ripple[i].append(sk.find_bone("Momo%s%02d" % [REGIONS[i], j]))
			if -1 in _ripple[i]:
				push_warning("MomoPhys: some Momo%s bones are missing." % REGIONS[i])
				_ripple[i] = PackedInt32Array()


## Newtons with which colliders and the other thigh push on a region: 0, 1 left and right buttock, 2, 3 thighs.
func pressure(region: int) -> float:
	return 0.0 if patches.is_empty() else patches[region].force()


func _touching(origin: Vector3, basis_: Basis, size: float) -> Array:
	var out := []
	var inside := basis_.transposed()
	for node in colliders:
		if node == null or node.disabled or node.shape == null:
			continue
		var t := node.global_transform
		var x: Shape3D = node.shape
		var here := inside * (t.origin - origin) / size
		var scale := t.basis.get_scale()
		if x is SphereShape3D:
			out.append(["capsule", here, here, x.radius * scale.x / size])
		elif x is CapsuleShape3D:
			var half: Vector3 = inside * t.basis.orthonormalized().y * ((x.height * scale.y / 2.0 - x.radius * scale.x) / size)
			out.append(["capsule", here - half, here + half, x.radius * scale.x / size])
		elif x is WorldBoundaryShape3D:
			var up: Vector3 = (t.basis.orthonormalized() * x.plane.normal).normalized()
			out.append(["plane", inside * (t * (x.plane.normal * x.plane.d) - origin) / size, inside * up, 0.0])
		elif x is BoxShape3D:
			var b := t.basis.orthonormalized()
			var to := b.transposed() * (origin - t.origin)
			var half: Vector3 = x.size * scale / 2.0
			var far := to.abs() - half
			var axis := far.max_axis_index()
			var side := b[axis] * signf(to[axis])
			out.append(["plane", inside * (t.origin + side * half[axis] - origin) / size, inside * side, 0.0])
	return out


## Call after a cut or a respawn.
func reset() -> void:
	_dirty = true


## Shock of a footfall. side: 0 left, 1 right. Good in an AnimationPlayer method track.
func heel_strike(side: int, strength := 1.0) -> void:
	if not patches.is_empty():
		patches[2 + side].kick(Vector3(0, -0.45 * strength, 0))
		patches[side].kick(Vector3(0, -0.32 * strength, 0))


func _process_modification_with_delta(delta: float) -> void:
	var sk := get_skeleton()
	if sk == null or delta <= 0.0:
		return
	if not adult:
		push_warning("MomoPhys: turn on 'adult' to confirm that this is an adult character.")
		active = false
		return
	if _dirty:
		rebuild()
	var bones := [sk.find_bone(pelvis_bone), sk.find_bone(left_thigh_bone), sk.find_bone(right_thigh_bone)]
	if bones.min() < 0:
		push_warning("MomoPhys: pelvis or thigh bone not found.")
		active = false
		return
	var size := height / 1.70
	var world := sk.global_transform.orthonormalized()
	var dt := minf(delta, 0.05)
	var body: Array[Basis] = []
	for i in 3:
		var pose := sk.get_bone_global_pose(bones[i])
		var rest := sk.get_bone_global_rest(bones[i])
		# Turn since the rest pose, so the axes of the bone itself do not matter.
		var turn := pose.basis.orthonormalized() * rest.basis.orthonormalized().transposed()
		var origin := pose.origin
		if i == 0:
			var hips := (sk.get_bone_global_rest(bones[1]).origin + sk.get_bone_global_rest(bones[2]).origin) * 0.5
			origin += turn * (hips - rest.origin)
		body.append(turn)
		_trackers[i].update(dt, world.basis * (origin * sk.global_basis.get_scale()) / size + world.origin / size,
			world.basis * turn, teleport_acceleration)
	var touch := []
	if not colliders.is_empty():
		for i in 3:
			touch.append(_touching((_trackers[i].p * size), _trackers[i].r, size))
	for i in 4:
		var t := _trackers[maxi(0, i - 1)]
		var tense := flex_left if i % 2 == 0 else flex_right
		if i < 2:
			var thigh := (body[0].transposed() * body[1 + i]) * Vector3.DOWN
			tense = minf(1.0, tense + 0.35 * clampf(atan2(thigh.z, -thigh.y) / 1.6, 0.0, 1.0))
		var legs := []
		if i > 1 and thighs_touch:
			legs = [body[4 - i].transposed() * body[i - 1], body[i - 1].transposed() * body[0].x]
		patches[i].step(dt, t.force(), t.w, t.alpha, tense, touch[maxi(0, i - 1)] if touch else [], legs)
	var names := [left_glute_jiggle, right_glute_jiggle, left_thigh_jiggle, right_thigh_jiggle]
	for i in 4:
		var bone := sk.find_bone(names[i]) if names[i] != "" else -1
		if bone >= 0:
			var pose := sk.get_bone_global_pose(bone)
			pose.origin += body[maxi(0, i - 1)] * patches[i].offset() * (size * gain) / sk.global_basis.get_scale()
			sk.set_bone_global_pose(bone, pose)
	for i in 4:
		if _ripple[i].is_empty():
			continue
		var turn := body[maxi(0, i - 1)]
		for j in patches[i].n:
			var bone: int = _ripple[i][j]
			var pose := sk.get_bone_global_pose(bone)
			pose.origin += turn * patches[i].u[j] * (size * gain) / sk.global_basis.get_scale()
			sk.set_bone_global_pose(bone, pose)


func _set_fullness(x: float) -> void:
	fullness = x
	_dirty = true


func _set_garment(x: int) -> void:
	garment = x
	_dirty = true


func _set_softness(x: float) -> void:
	softness = x
	_dirty = true


func _set_damping(x: float) -> void:
	damping = x
	_dirty = true


# Vibration shapes, written by science/export.py. Do not edit.
# <shapes>
const SHAPES := {
"glute": {"modes": 12,
"w2": [1270.0,1284.0,3115.0,3118.0,3421.0,3614.0,4515.0,4962.0,5977.0,6123.0,6626.0,7694.0],
"scale": [1.24,1.0,0.8351],
"shape": [-0.2321,0.1341,-0.4422,-0.4217,-0.1192,0.2247,0.4375,-0.5227,-0.6006,0.3674,0.2445,0.9668,0.4514,-0.2992,0.6443,0.00724,-0.2105,-0.01014,-0.7576,-0.01042,0.9007,0.5709,0.8801,-0.9742,
0.1382,-0.0859,0.2218,0.1088,-0.004774,-0.02354,-0.213,0.06477,0.2501,-0.07128,0.0828,-0.3418,-0.3083,0.2657,-0.6517,-1.625,-0.3047,0.4326,0.5467,-0.9661,-0.706,2.027,0.8497,1.454,
0.9032,-0.2856,1.432,-0.2561,0.105,0.1964,-1.465,-0.3103,1.736,0.8161,-0.2209,-1.382,0.1583,-0.08254,0.2673,0.4052,0.1921,-0.1756,-0.07818,0.4885,0.07859,-0.6465,-0.3619,-0.4886,
-1.765e-14,0.3146,-2.238e-14,-2.389,1.965e-14,-1.184e-14,-2.734e-14,6.159e-14,1.159e-14,3.132,-1.208e-14,1.341,1.134,6.737e-14,1.877,-1.096e-14,0.5398,0.2353,-1.697,-0.2527,1.956,1.488e-14,-1.769,1.3e-15,
0.05653,4.699e-15,0.0592,4.64e-15,0.1793,-0.2799,0.1985,0.6872,-0.2766,-2.955e-14,-0.05791,5.964e-14,0.3083,0.2657,0.6517,-1.625,0.3047,-0.4326,-0.5467,0.9661,0.706,2.027,-0.8497,1.454,
0.9032,0.2856,1.432,0.2561,0.105,0.1964,-1.465,-0.3103,1.736,-0.8161,-0.2209,1.382,0.1583,0.08254,0.2673,-0.4052,0.1921,-0.1756,-0.07818,0.4885,0.07859,0.6465,-0.3619,0.4886,
0.2321,0.1341,0.4422,-0.4217,0.1192,-0.2247,-0.4375,0.5227,0.6006,0.3674,-0.2445,0.9668,0.4514,0.2992,0.6443,-0.00724,-0.2105,-0.01014,-0.7576,-0.01042,0.9007,-0.5709,0.8801,0.9742,
0.1382,0.0859,0.2218,-0.1088,-0.004774,-0.02354,-0.213,0.06477,0.2501,0.07128,0.0828,0.3418,-0.3205,0.7838,-0.2256,-0.8553,0.8569,1.051,-0.1075,-1.159,0.5299,0.1901,-1.703,-0.6602,
0.4825,-0.4622,0.0931,-0.7637,-1.012,1.142,-0.4954,-1.459,0.5569,0.345,1.012,0.02416,0.09315,-0.1536,0.008965,-0.09403,-0.1645,-0.02404,0.06453,-0.222,-0.08838,0.3647,0.3924,0.4097,
-0.3339,1.546,0.02274,-1.383,0.6694,1.335,-1.119,-0.6274,1.635,-1.149,-1.731,-2.397,1.614,-0.4591,1.222,-1.049,0.1742,0.6365,-0.4017,-0.3669,0.2888,-0.4732,0.2569,-0.2981,
0.1128,-0.1774,0.4128,-0.3693,-0.3299,-1.025,-0.7672,0.5816,1.075,2.17,0.7345,-0.08969,-1.13e-13,1.801,-4.5e-14,-1.252,1.127e-14,-1.827e-14,-2.208e-14,3.679e-14,4.697e-14,-3.569,3.694e-16,-0.801,
2.156,1.311e-13,1.796,3.385e-15,1.588,-1.031,0.4616,1.587,-0.6148,-2.67e-14,0.00716,-2.077e-14,0.03984,-1.354e-14,0.8198,4.2e-15,-0.8776,-1.779,-1.914,2.275,2.217,-2.101e-14,0.2227,4.272e-14,
0.3339,1.546,-0.02274,-1.383,-0.6694,-1.335,1.119,0.6274,-1.635,-1.149,1.731,-2.397,1.614,0.4591,1.222,1.049,0.1742,0.6365,-0.4017,-0.3669,0.2888,0.4732,0.2569,0.2981,
0.1128,0.1774,0.4128,0.3693,-0.3299,-1.025,-0.7672,0.5816,1.075,-2.17,0.7345,0.08969,0.3205,0.7838,0.2256,-0.8553,-0.8569,-1.051,0.1075,1.159,-0.5299,0.1901,1.703,-0.6602,
0.4825,0.4622,0.0931,0.7637,-1.012,1.142,-0.4954,-1.459,0.5569,-0.345,1.012,-0.02416,0.09315,0.1536,0.008965,0.09403,-0.1645,-0.02404,0.06453,-0.222,-0.08838,-0.3647,0.3924,-0.4097,
0.02843,1.211,0.5759,0.02404,2.053,-0.1473,-0.009853,-0.3075,-0.1847,-0.6101,0.8423,0.8093,0.4334,0.0241,0.003444,0.1125,0.1016,2.33,-0.9263,0.3001,-0.08791,0.3051,0.1168,0.215,
-0.01806,-0.135,-0.09467,-0.2685,-0.1481,-0.03785,0.006666,-0.5827,0.4108,-0.356,-0.1317,-0.5686,0.003995,2.269,1.232,1.349,1.653,-0.1644,0.1193,1.312,-2.05,1.283,1.154,0.6708,
1.818,0.0001546,0.01548,0.246,-0.07879,0.5215,-0.5773,-0.1149,-0.1975,-0.1153,0.1696,0.2669,-0.08692,-0.1399,0.8888,-1.206,-1.003,0.1475,0.0927,-1.921,0.001092,-1.918,1.907,1.219,
-1.601e-13,2.584,4.856e-14,2.634,-4.892e-14,1.364e-14,-7.032e-15,1.266e-14,1.426e-14,3.691,-3.092e-14,-2.048,2.472,1.52e-13,0.07158,1.276e-15,-0.2143,-2.89,0.5353,-0.4855,-0.1091,2.163e-14,-0.4574,-4.105e-13,
-0.1233,-1.684e-14,2.01,-5.825e-14,-2.344,0.3179,0.2172,-0.1357,-2.626,-5.532e-15,-1.853,-9.047e-14,-0.003995,2.269,-1.232,1.349,-1.653,0.1644,-0.1193,-1.312,2.05,1.283,-1.154,0.6708,
1.818,-0.0001546,0.01548,-0.246,-0.07879,0.5215,-0.5773,-0.1149,-0.1975,0.1153,0.1696,-0.2669,-0.08692,0.1399,0.8888,1.206,-1.003,0.1475,0.0927,-1.921,0.001092,1.918,1.907,-1.219,
-0.02843,1.211,-0.5759,0.02404,-2.053,0.1473,0.009853,0.3075,0.1847,-0.6101,-0.8423,0.8093,0.4334,-0.0241,0.003444,-0.1125,0.1016,2.33,-0.9263,0.3001,-0.08791,-0.3051,0.1168,-0.215,
-0.01806,0.135,-0.09467,0.2685,-0.1481,-0.03785,0.006666,-0.5827,0.4108,0.356,-0.1317,0.5686,0.3291,0.6896,-0.2939,-0.8392,0.5324,-0.9788,0.03901,-1.431,0.4218,0.3154,-1.552,-0.4273,
0.5461,0.4457,-0.2344,0.9644,0.8456,0.812,-0.4893,1.065,-0.7484,-0.09542,-1.625,-0.08169,-0.1256,-0.139,0.04076,-0.2341,-0.1352,-0.02835,-0.02626,-0.1649,-0.004958,0.4394,0.429,0.1206,
0.2991,1.385,-0.01974,-1.408,0.4264,-1.226,0.9946,-1.142,1.631,-1.198,-1.734,-1.292,1.623,0.4087,-1.322,1.392,-0.2554,0.5773,-0.2818,0.4897,-0.151,0.4436,-0.3891,0.15,
-0.2692,-0.158,0.5092,-0.5713,-0.139,0.9134,0.7765,0.9468,1.078,2.085,0.3234,-0.4927,-1.126e-13,1.627,2.213e-14,-1.303,-3.398e-16,7.029e-15,-1.5e-14,7.173e-14,1.849e-14,-3.222,-5.918e-15,0.2029,
2.131,1.319e-13,-1.819,1.206e-14,-1.492,-0.578,0.5496,-0.9035,1.147,-3.135e-14,0.825,3.062e-15,-0.2728,-2.164e-14,0.9111,-2.969e-14,-0.4461,1.692,1.805,2.559,2.248,1.158e-13,0.3477,-1.737e-14,
-0.2991,1.385,0.01974,-1.408,-0.4264,1.226,-0.9946,1.142,-1.631,-1.198,1.734,-1.292,1.623,-0.4087,-1.322,-1.392,-0.2554,0.5773,-0.2818,0.4897,-0.151,-0.4436,-0.3891,-0.15,
-0.2692,0.158,0.5092,0.5713,-0.139,0.9134,0.7765,0.9468,1.078,-2.085,0.3234,0.4927,-0.3291,0.6896,0.2939,-0.8392,-0.5324,0.9788,-0.03901,1.431,-0.4218,0.3154,1.552,-0.4273,
0.5461,-0.4457,-0.2344,-0.9644,0.8456,0.812,-0.4893,1.065,-0.7484,0.09542,-1.625,0.08169,-0.1256,0.139,0.04076,0.2341,-0.1352,-0.02835,-0.02626,-0.1649,-0.004958,-0.4394,0.429,-0.1206,
0.195,0.07982,-0.3882,-0.4597,-0.1432,-0.1504,-0.3816,-0.3107,-0.482,0.6538,0.5655,0.469,0.493,0.2312,-0.7637,0.1072,0.03744,-0.06895,-0.8203,-0.09345,-1.009,-0.2132,-0.2429,1.297,
-0.1547,-0.06912,0.2447,0.01957,0.006814,-0.0005436,0.2299,-0.01505,0.2668,-0.07002,0.02488,-0.3227,0.2388,0.1812,-0.5125,-1.659,-0.2324,-0.2327,-0.4676,-0.4556,-0.539,2.342,0.9635,0.2544,
0.9137,0.2187,-1.519,0.3535,-0.1501,0.06311,-1.542,0.2862,-1.841,-0.4517,0.5237,1.684,-0.2475,-0.06538,0.3986,0.2226,0.1734,0.04956,0.2259,0.1431,0.2022,-0.4679,-0.4606,-0.2361,
-1.241e-14,0.2233,-4.336e-14,-2.349,4.211e-14,-1.069e-14,5.141e-15,4.039e-15,-2.677e-14,3.303,6.188e-16,-0.122,1.112,6.742e-14,-1.904,4.494e-14,-0.3844,0.1467,-1.816,0.4994,-2.092,-2.273e-14,1.494,2.232e-14,
-0.2133,-1.454e-14,0.3206,-1.572e-15,0.2332,0.1393,0.05797,0.3728,-0.05139,2.282e-14,-0.557,3.784e-14,-0.2388,0.1812,0.5125,-1.659,0.2324,0.2327,0.4676,0.4556,0.539,2.342,-0.9635,0.2544,
0.9137,-0.2187,-1.519,-0.3535,-0.1501,0.06311,-1.542,0.2862,-1.841,0.4517,0.5237,-1.684,-0.2475,0.06538,0.3986,-0.2226,0.1734,0.04956,0.2259,0.1431,0.2022,0.4679,-0.4606,0.2361,
-0.195,0.07982,0.3882,-0.4597,0.1432,0.1504,0.3816,0.3107,0.482,0.6538,-0.5655,0.469,0.493,-0.2312,-0.7637,-0.1072,0.03744,-0.06895,-0.8203,-0.09345,-1.009,0.2132,-0.2429,-1.297,
-0.1547,0.06912,0.2447,-0.01957,0.006814,-0.0005436,0.2299,-0.01505,0.2668,0.07002,0.02488,0.3227],
"push": [-4.167e-14,0.7005,-0.03066,0.6759,4.317e-14,-2.542e-15,-3.058e-15,0.0137,0.2824,-0.2946,-1.456e-15,-7.237e-15,2.703e-15,-0.01263,-0.2712,-2.279e-15,0.2285,-0.01122,-2.224e-15,-0.1269,0.006214,3.079e-15,0.0001578,0.0826,
5.898e-17,0.005057,0.1428,0.09306,9.853e-16,1.027e-15,-1.578e-15,0.0001426,0.1138,0.127,-2.727e-15,3.416e-16],
"spin": [0.0002974,1.594e-15,4.923e-15,0.06024,-0.0269,-0.08218,-0.002637,0.003468,0.003536,0.05813,-0.02547,-0.07991,0.0004441,-1.679e-15,-5.066e-15,0.001431,2.094e-16,3.012e-16,-0.001531,-1.183e-16,3.006e-16,0.001178,0.02163,-0.002866,
0.02429,-0.01186,-0.03429,-0.02534,0.009876,0.02957,-0.001262,-2.984e-16,1.755e-16,0.004625,3.605e-16,8.935e-16,-0.01554,-1.23e-16,-2.358e-16,-0.001086,0.001876,0.001285,-0.02332,0.009845,0.03368,-0.0005537,8.304e-17,2.411e-16,
0.01965,-0.008182,-0.02257,-0.0009647,-0.008767,0.001485,0.000238,-5.203e-17,2.294e-16,-0.01092,0.003844,0.01129,0.0005344,-0.01103,-0.000114,0.009311,3.551e-18,-3.233e-16,1.357e-05,-0.007591,0.0002159,0.007104,-0.002704,-0.00959,
-0.001208,9.681e-17,-2.613e-17,0.0004349,0.009482,-0.001043,0.01228,-0.005842,-0.01547,0.008003,-0.004005,-0.008613,-0.001372,1.62e-17,-7.785e-17,-0.002301,-1.74e-16,-1.111e-16,0.003191,1.007e-16,1.499e-16,1.226e-05,0.001987,0.0001305,
0.009785,-0.003217,-0.01254,0.01092,-0.003529,-0.009403,-4.787e-05,-2.912e-17,2.332e-16,0.0005238,1.5e-17,-3.735e-17],
"curl": [0.0,4.337e-19,-8.674e-19,1.186e-15,0.04378,0.9369,-0.3988,-2.755e-14,-1.197e-16,1.13e-14,-0.0101,-0.2468,0.4726,2.786e-14,2.129e-15,0.0007195,4.944e-17,1.078e-14,-0.01184,3.994e-16,2.028e-15,-0.1677,-1.542e-15,-2.047e-16,
-0.1073,-5.632e-15,6.664e-16,-1.649e-15,-0.0005841,0.04497,-0.07648,-5.778e-15,-1.275e-15,-1.346e-15,-0.00359,-0.07521,-1.188e-15,-0.04378,-0.9369,2.168e-19,3.469e-18,0.0,-2.625e-14,0.4538,-0.03692,0.002709,-1.321e-14,-1.266e-14,
2.897e-14,-0.4518,0.001343,3.6e-16,-0.0008115,-0.2103,-1.244e-15,-0.008438,-0.04551,-9.415e-15,0.01152,0.004731,-6.55e-15,0.08144,-0.005461,0.003636,5.386e-16,2.157e-15,-4.514e-15,0.09655,0.007552,0.005202,-6.247e-16,-5.052e-15,
0.3988,2.755e-14,1.093e-16,2.625e-14,-0.4538,0.03692,-3.469e-18,3.469e-18,-1.084e-18,-2.151e-16,-0.07829,-0.04014,0.02775,2.529e-15,1.092e-14,0.2874,3.947e-15,-7.91e-16,0.5278,8.068e-15,-8.15e-15,0.004401,-8.198e-15,-4.168e-15,
0.0132,-5.249e-15,2.141e-15,3.868e-15,-0.1135,0.006012,-0.006557,-1.665e-15,-1.57e-16,1.768e-15,0.08891,-0.008599,-1.13e-14,0.0101,0.2468,-0.002709,1.321e-14,1.265e-14,2.203e-16,0.07829,0.04014,0.0,-8.674e-19,0.0,
-6.184e-16,0.0617,0.04701,-2.269e-15,0.02599,-0.04941,-9.919e-15,0.009003,-0.3431,3.772e-15,-0.3807,-0.01659,-3.157e-16,-0.4266,0.02312,0.01197,-4.411e-15,1.873e-15,2.758e-16,-0.09121,-0.01319,0.003319,-1.476e-15,-4.365e-15,
-0.4726,-2.786e-14,-2.129e-15,-2.897e-14,0.4518,-0.001343,-0.02775,-2.527e-15,-1.092e-14,6.177e-16,-0.0617,-0.04701,-3.903e-18,0.0,-3.469e-18,0.1738,-2.172e-15,2.529e-15,-0.04053,5.314e-15,2.401e-15,0.006143,-2.136e-14,3.373e-15,
0.000739,2.954e-15,8.513e-16,5.328e-15,-0.006968,-0.005204,0.01684,-1.017e-15,1.933e-15,1.637e-15,-0.04725,0.008206,-0.0007195,-4.77e-17,-1.079e-14,-3.6e-16,0.0008115,0.2103,-0.2874,-3.946e-15,8.188e-16,2.266e-15,-0.02599,0.04941,
-0.1738,2.174e-15,-2.505e-15,-3.469e-18,3.469e-18,2.602e-18,0.02777,-9.506e-16,-4.992e-15,0.1856,1.746e-15,8.396e-15,-0.09783,-2.518e-15,-1.542e-15,2.137e-15,0.03297,-0.03473,-0.2507,5.759e-16,1.228e-15,2.784e-15,0.01818,0.3474,
0.01184,-3.946e-16,-2.025e-15,1.247e-15,0.008438,0.04551,-0.5278,-8.071e-15,8.151e-15,9.916e-15,-0.009003,0.3431,0.04053,-5.303e-15,-2.403e-15,-0.02777,9.489e-16,4.991e-15,-3.469e-18,0.0,-1.518e-18,0.09486,-5.93e-15,-1.25e-14,
0.4051,-3.476e-15,3.312e-15,3.896e-15,-0.01799,-0.2312,0.1517,-9.714e-16,5.985e-16,2.16e-15,0.008448,-0.03608,0.1677,1.542e-15,2.203e-16,9.413e-15,-0.01152,-0.004731,-0.004401,8.198e-15,4.167e-15,-3.77e-15,0.3807,0.01659,
-0.006143,2.133e-14,-3.37e-15,-0.1856,-1.748e-15,-8.41e-15,-0.09486,5.924e-15,1.251e-14,6.939e-18,1.388e-17,3.469e-18,0.01814,1.12e-14,-4.051e-15,5.681e-15,-0.1441,0.04172,0.02557,4.972e-15,2.231e-15,1.513e-15,0.1927,0.0112,
0.1073,5.632e-15,-6.635e-16,6.551e-15,-0.08144,0.005461,-0.0132,5.253e-15,-2.147e-15,3.166e-16,0.4266,-0.02312,-0.000739,-2.954e-15,-8.565e-16,0.09783,2.518e-15,1.54e-15,-0.4051,3.474e-15,-3.311e-15,-0.01814,-1.118e-14,4.048e-15,
6.939e-18,-3.469e-18,-6.505e-19,1.074e-15,0.4357,-0.0357,-0.03487,-2.316e-15,4.163e-15,-1.06e-15,0.01262,0.01983,1.653e-15,0.0005841,-0.04497,-0.003636,-5.368e-16,-2.158e-15,-3.86e-15,0.1135,-0.006012,-0.01197,4.413e-15,-1.869e-15,
-5.325e-15,0.006968,0.005204,-2.127e-15,-0.03297,0.03473,-3.888e-15,0.01799,0.2312,-5.679e-15,0.1441,-0.04172,-1.072e-15,-0.4357,0.0357,-8.674e-19,4.337e-18,-1.735e-18,6.348e-15,0.1907,-0.07318,0.007047,4.385e-15,3.612e-15,
0.07648,5.779e-15,1.277e-15,4.514e-15,-0.09655,-0.007552,0.006557,1.672e-15,1.613e-16,-2.741e-16,0.09121,0.01319,-0.01684,1.017e-15,-1.927e-15,0.2507,-5.733e-16,-1.223e-15,-0.1517,9.706e-16,-5.915e-16,-0.02557,-4.982e-15,-2.231e-15,
0.03487,2.323e-15,-4.166e-15,-6.346e-15,-0.1907,0.07318,0.0,8.674e-18,1.735e-18,-1.811e-15,0.0409,0.002296,1.344e-15,0.00359,0.07521,-0.005202,6.245e-16,5.051e-15,-1.773e-15,-0.08891,0.008599,-0.003319,1.48e-15,4.361e-15,
-1.636e-15,0.04725,-0.008206,-2.781e-15,-0.01818,-0.3474,-2.165e-15,-0.008448,0.03608,-1.516e-15,-0.1927,-0.0112,1.059e-15,-0.01262,-0.01983,-0.007047,-4.403e-15,-3.606e-15,1.811e-15,-0.0409,-0.002296,3.469e-18,3.469e-18,0.0],
"dent": [0.001291,3.114e-05,-0.0003761,-0.0002875,-0.0001784,0.0001403,-1.712e-05,1.955e-05,-3.827e-05,-0.0001171,-0.0001473,-0.0001051,-6.496e-05,0.0001839,0.0001094,-0.0001511,-5.666e-05,7.263e-05,4.742e-05,-2.949e-06,-0.0001295,-0.0001181,5.265e-05,0.0001097,
5.372e-05,3.114e-05,0.001444,-0.000143,-0.0006381,-0.0002875,-0.0001722,0.0003596,7.61e-06,-0.0002021,-9.972e-05,-0.0001267,-0.0001151,-1.182e-05,0.0001849,0.0001848,-3.783e-05,-4.073e-05,-4.291e-05,0.0001072,0.0001531,-0.0001428,-0.0002217,-0.0001051,
7.549e-05,9.2e-05,-0.0003761,-0.000143,0.001325,-0.000143,-0.0003761,-0.0001071,-0.000145,0.0002515,-0.000145,-0.0001071,8.345e-05,-3.041e-05,5.85e-05,-3.041e-05,8.345e-05,0.0002363,6.63e-05,-0.00021,6.63e-05,0.0002363,7.846e-06,-0.0001386,
-0.0002908,-0.0001386,7.846e-06,-0.0002875,-0.0006381,-0.000143,0.001444,3.114e-05,-9.972e-05,-0.0002021,7.61e-06,0.0003596,-0.0001722,0.0001848,0.0001849,-1.182e-05,-0.0001151,-0.0001267,0.0001531,0.0001072,-4.291e-05,-4.073e-05,-3.783e-05,9.2e-05,
7.549e-05,-0.0001051,-0.0002217,-0.0001428,-0.0001784,-0.0002875,-0.0003761,3.114e-05,0.001291,-0.0001171,-3.827e-05,1.955e-05,-1.712e-05,0.0001403,0.0001094,0.0001839,-6.496e-05,-0.0001051,-0.0001473,-2.949e-06,4.742e-05,7.263e-05,-5.666e-05,-0.0001511,
5.372e-05,0.0001097,5.265e-05,-0.0001181,-0.0001295,0.0001403,-0.0001722,-0.0001071,-9.972e-05,-0.0001171,0.001036,3.616e-05,-7.209e-05,-3.204e-05,-0.0001812,-6.013e-05,-0.0002165,5.568e-05,0.0002105,-4.906e-05,-0.0003973,-0.0003268,0.0001614,0.0001785,
-3.009e-05,-9.08e-05,-1.444e-05,0.0001866,0.0001845,6.918e-05,-1.712e-05,0.0003596,-0.000145,-0.0002021,-3.827e-05,3.616e-05,0.001088,-0.000324,-0.0003682,-3.204e-05,-0.0002363,0.0001238,1.034e-05,2.828e-05,2.907e-05,-0.0003131,-0.0004083,6.401e-05,
0.0004322,0.000229,-4.511e-05,-4.446e-05,3.813e-05,0.0001225,8.262e-05,1.955e-05,7.61e-06,0.0002515,7.61e-06,1.955e-05,-7.209e-05,-0.000324,0.0004528,-0.000324,-7.209e-05,0.0001312,-1.662e-05,-8.986e-06,-1.662e-05,0.0001312,0.0001467,7.704e-05,
-0.0001259,7.704e-05,0.0001467,1.851e-05,-5.962e-05,-0.0001574,-5.962e-05,1.851e-05,-3.827e-05,-0.0002021,-0.000145,0.0003596,-1.712e-05,-3.204e-05,-0.0003682,-0.000324,0.001088,3.616e-05,2.907e-05,2.828e-05,1.034e-05,0.0001238,-0.0002363,0.000229,
0.0004322,6.401e-05,-0.0004083,-0.0003131,8.262e-05,0.0001225,3.813e-05,-4.446e-05,-4.511e-05,-0.0001171,-9.972e-05,-0.0001071,-0.0001722,0.0001403,-0.0001812,-3.204e-05,-7.209e-05,3.616e-05,0.001036,-4.906e-05,0.0002105,5.568e-05,-0.0002165,-6.013e-05,
-3.009e-05,0.0001785,0.0001614,-0.0003268,-0.0003973,6.918e-05,0.0001845,0.0001866,-1.444e-05,-9.08e-05,-0.0001473,-0.0001267,8.345e-05,0.0001848,0.0001094,-6.013e-05,-0.0002363,0.0001312,2.907e-05,-4.906e-05,0.0007405,-0.0002359,0.0001386,-3.948e-05,
-0.0001881,3.449e-05,-0.0001658,8.097e-05,2.484e-05,-4.49e-05,-0.0001211,-0.0001124,4.888e-05,0.0001309,7.258e-05,-0.0001051,-0.0001151,-3.041e-05,0.0001849,0.0001839,-0.0002165,0.0001238,-1.662e-05,2.828e-05,0.0002105,-0.0002359,0.0008398,-8.889e-05,
-0.0004984,-3.948e-05,-0.0001325,0.0002211,-6.788e-05,1.651e-05,0.0001897,-9.517e-05,-7.072e-05,6.544e-06,0.0001253,0.0001009,-6.496e-05,-1.182e-05,5.85e-05,-1.182e-05,-6.496e-05,5.568e-05,1.034e-05,-8.986e-06,1.034e-05,5.568e-05,0.0001386,-8.889e-05,
0.0001595,-8.889e-05,0.0001386,-3.574e-05,-5.735e-05,8.95e-05,-5.735e-05,-3.574e-05,-3.491e-05,2.951e-05,9.421e-05,2.951e-05,-3.491e-05,0.0001839,0.0001849,-3.041e-05,-0.0001151,-0.0001051,0.0002105,2.828e-05,-1.662e-05,0.0001238,-0.0002165,-3.948e-05,
-0.0004984,-8.889e-05,0.0008398,-0.0002359,0.0001897,1.651e-05,-6.788e-05,0.0002211,-0.0001325,0.0001009,0.0001253,6.544e-06,-7.072e-05,-9.517e-05,0.0001094,0.0001848,8.345e-05,-0.0001267,-0.0001473,-4.906e-05,2.907e-05,0.0001312,-0.0002363,-6.013e-05,
-0.0001881,-3.948e-05,0.0001386,-0.0002359,0.0007405,-4.49e-05,2.484e-05,8.097e-05,-0.0001658,3.449e-05,7.258e-05,0.0001309,4.888e-05,-0.0001124,-0.0001211,-0.0001511,-3.783e-05,0.0002363,0.0001531,-2.949e-06,-0.0003973,-0.0003131,0.0001467,0.000229,
-3.009e-05,3.449e-05,-0.0001325,-3.574e-05,0.0001897,-4.49e-05,0.00116,0.0001192,-6.825e-05,-0.000134,-0.0002682,0.0002352,-0.0001476,-0.0002021,-0.0002024,-0.0001638,-5.666e-05,-4.073e-05,6.63e-05,0.0001072,4.742e-05,-0.0003268,-0.0004083,7.704e-05,
0.0004322,0.0001785,-0.0001658,0.0002211,-5.735e-05,1.651e-05,2.484e-05,0.0001192,0.001267,-0.0003346,-0.0005262,-0.000134,1.352e-05,0.0004256,-0.0001311,-0.0002888,-0.0001158,7.263e-05,-4.291e-05,-0.00021,-4.291e-05,7.263e-05,0.0001614,6.401e-05,
-0.0001259,6.401e-05,0.0001614,8.097e-05,-6.788e-05,8.95e-05,-6.788e-05,8.097e-05,-6.825e-05,-0.0003346,0.000469,-0.0003346,-6.825e-05,3.221e-06,3.508e-05,0.0003256,3.508e-05,3.221e-06,4.742e-05,0.0001072,6.63e-05,-4.073e-05,-5.666e-05,0.0001785,
0.0004322,7.704e-05,-0.0004083,-0.0003268,2.484e-05,1.651e-05,-5.735e-05,0.0002211,-0.0001658,-0.000134,-0.0005262,-0.0003346,0.001267,0.0001192,-0.0001158,-0.0002888,-0.0001311,0.0004256,1.352e-05,-2.949e-06,0.0001531,0.0002363,-3.783e-05,-0.0001511,
-3.009e-05,0.000229,0.0001467,-0.0003131,-0.0003973,-4.49e-05,0.0001897,-3.574e-05,-0.0001325,3.449e-05,-0.0002682,-0.000134,-6.825e-05,0.0001192,0.00116,-0.0001638,-0.0002024,-0.0002021,-0.0001476,0.0002352,-0.0001295,-0.0001428,7.846e-06,9.2e-05,
5.372e-05,-9.08e-05,-4.511e-05,1.851e-05,8.262e-05,6.918e-05,-0.0001211,-9.517e-05,-3.491e-05,0.0001009,7.258e-05,0.0002352,1.352e-05,3.221e-06,-0.0001158,-0.0001638,0.001593,9.737e-05,-0.0005369,-0.0003882,-0.0002012,-0.0001181,-0.0002217,-0.0001386,
7.549e-05,0.0001097,-1.444e-05,-4.446e-05,-5.962e-05,0.0001225,0.0001845,-0.0001124,-7.072e-05,2.951e-05,0.0001253,0.0001309,-0.0001476,0.0004256,3.508e-05,-0.0002888,-0.0002024,9.737e-05,0.001669,-9.3e-05,-0.0007529,-0.0003882,5.265e-05,-0.0001051,
-0.0002908,-0.0001051,5.265e-05,0.0001866,3.813e-05,-0.0001574,3.813e-05,0.0001866,4.888e-05,6.544e-06,9.421e-05,6.544e-06,4.888e-05,-0.0002021,-0.0001311,0.0003256,-0.0001311,-0.0002021,-0.0005369,-9.3e-05,0.001702,-9.3e-05,-0.0005369,0.0001097,
7.549e-05,-0.0001386,-0.0002217,-0.0001181,0.0001845,0.0001225,-5.962e-05,-4.446e-05,-1.444e-05,0.0001309,0.0001253,2.951e-05,-7.072e-05,-0.0001124,-0.0002024,-0.0002888,3.508e-05,0.0004256,-0.0001476,-0.0003882,-0.0007529,-9.3e-05,0.001669,9.737e-05,
5.372e-05,9.2e-05,7.846e-06,-0.0001428,-0.0001295,6.918e-05,8.262e-05,1.851e-05,-4.511e-05,-9.08e-05,7.258e-05,0.0001009,-3.491e-05,-9.517e-05,-0.0001211,-0.0001638,-0.0001158,3.221e-06,1.352e-05,0.0002352,-0.0002012,-0.0003882,-0.0005369,9.737e-05,
0.001593],
},
"thigh": {"modes": 16,
"w2": [313.8,627.8,1060.0,1212.0,1323.0,1430.0,1562.0,1588.0,1683.0,1832.0,2177.0,2187.0,2713.0,2853.0,2954.0,3056.0],
"scale": [1.216,1.0,0.8523],
"shape": [-0.3889,0.4277,0.4378,0.6206,-0.1628,-1.225,-0.445,-0.06043,-0.744,-0.3062,0.7156,-0.06069,-0.5298,-0.4356,-0.6149,0.4236,-0.03682,-0.004774,-0.05755,0.1405,0.07156,0.01087,0.2599,-0.07543,
-0.1564,0.1047,-0.1313,-0.3215,0.5013,0.5043,0.3057,-0.2696,-0.06689,0.06353,0.04578,0.2659,-0.03014,0.03953,-0.06679,0.01366,-0.06803,-0.08935,-0.05027,-0.01171,-0.07214,0.03448,0.08902,-0.1291,
-0.2428,0.2522,0.2523,0.115,-0.002756,-0.9821,0.01253,-0.06731,-0.5197,-0.004878,0.5178,-0.1852,0.1243,0.1122,-0.5003,-0.06565,0.005333,0.0009463,0.004744,0.1207,0.1093,0.00145,0.2121,0.03189,
0.01886,0.09539,-0.06046,-0.2843,0.2186,0.6718,0.04261,-0.3101,0.2548,-0.2605,-0.2519,0.217,-0.004855,0.9824,-0.08308,0.06205,0.5243,-0.1083,-0.5184,0.1567,-0.3131,-0.0728,0.5072,0.04959,
0.07965,-0.07289,-0.04028,0.2685,-0.039,-0.0767,-0.0624,-0.02935,0.0619,-0.0973,0.0566,-0.04743,-0.04404,0.1077,-0.0753,-0.1238,0.04567,0.006219,0.06693,0.14,0.05186,-0.01966,0.2389,0.1429,
0.2079,0.08091,-0.03452,-0.4031,-0.1101,0.5222,-0.2602,-0.32,0.4033,-0.4469,-0.425,0.7266,-0.1646,1.121,-0.5426,-0.06632,0.6768,-0.4351,-0.587,0.3807,-0.7167,-0.4278,0.4636,0.6175,
0.439,-0.5299,-0.4813,0.8414,-0.2847,0.05413,-0.5796,-0.3365,0.3165,-0.5262,-0.04325,0.2374,0.1103,0.407,-0.1266,0.632,0.06479,0.00967,0.1199,0.1034,-0.1772,-0.1184,0.2487,0.2431,
0.5083,-0.05185,-0.1944,-0.4145,-0.01155,0.04636,-0.5202,-0.2024,0.2785,-0.3674,-0.3897,0.6534,-0.1262,0.5329,-0.6228,-0.2311,0.2497,-0.4198,-0.2417,0.3884,-0.1072,0.1578,-0.05919,0.665,
0.6061,-0.8302,-0.8472,0.7876,-0.2538,-0.5038,-0.6395,-0.7833,-0.1179,-0.5409,0.3591,0.2404,0.8152,1.676,-0.1104,0.1371,0.04325,0.007299,0.1008,-0.03126,-0.5534,-0.1362,0.1587,0.2198,
0.5187,-0.3866,-0.2659,0.02635,0.6592,-0.427,-0.2038,-0.1625,-0.07931,0.08947,0.05962,0.2253,0.1799,0.371,-0.2614,0.06075,-0.003289,-0.007044,-0.1298,0.1378,-0.07887,0.0967,-0.2946,0.1328,
0.4607,-0.6455,-0.6753,0.2664,0.1439,-0.6721,-0.1724,-0.6662,-0.2711,-0.03962,0.4387,-0.05064,-0.05532,-0.319,-0.5915,-0.05452,-0.007232,-0.002633,-0.005557,-0.102,-0.7679,0.02189,0.1194,0.02345,
-0.05964,-0.6121,0.09258,0.3918,0.3841,-0.246,0.01535,-0.05876,-0.448,0.6398,0.6888,0.3484,0.1412,0.6228,-0.4011,0.6003,0.2669,-0.06073,-0.394,0.2092,0.1347,0.1536,0.7903,-0.6772,
0.09282,-0.09744,-0.05476,0.1768,0.1674,-0.4129,-0.2198,-0.122,0.00126,-0.006252,0.1851,0.03317,-0.1599,0.03527,0.1773,0.02799,-0.05319,-0.01135,-0.1104,0.002299,-0.532,0.1621,0.2405,-0.1749,
-0.6034,-0.3423,0.2981,-0.02099,-0.1754,-0.2053,0.23,-0.06533,-0.5955,0.8163,0.8772,0.8679,-0.2624,0.3827,-0.8735,0.6103,0.008186,-0.5447,-0.1638,0.3909,0.5292,1.722,0.07254,-0.3576,
-0.2661,0.3506,0.4038,0.6084,-0.1404,-0.6252,-0.6201,0.07864,-0.3343,-0.3693,0.4195,0.1516,-0.4884,-0.1441,0.04295,0.4265,-0.06407,-0.01073,-0.1192,0.1319,-0.1364,0.111,0.3255,-0.1837,
-0.4958,0.0129,0.01627,-0.401,0.3879,0.09611,0.5044,-0.09779,-0.4273,0.5139,0.5086,0.8693,-0.2797,-0.1929,-0.6413,0.1887,-0.4199,-0.4826,0.1973,0.145,-0.2876,0.07719,0.04777,0.51,
-0.5626,0.1856,-0.1512,0.6243,0.3778,-0.952,0.2645,-0.3689,1.047,0.2599,-0.7636,0.03343,-0.1256,0.3329,0.6645,-0.2408,-0.02069,-0.09023,-0.08199,-0.06997,0.06293,-0.1033,0.495,0.04295,
-0.2127,-0.1377,-0.172,-0.08343,0.2001,0.8997,-0.2302,-0.4693,-0.1044,0.01884,-0.04424,0.246,0.1526,0.01175,0.09979,-0.01741,0.03062,0.0167,-0.1079,0.02385,0.007359,0.009812,0.03585,-0.04838,
-0.339,0.1078,-0.05436,0.0936,0.06191,-0.7668,0.05588,-0.212,0.7725,-0.08143,-0.4386,0.1807,-0.2992,0.1128,0.2315,0.1661,0.00346,0.0109,0.002879,-0.09388,0.1265,0.008862,0.4094,0.05837,
0.01241,-0.1137,-0.01081,-0.121,0.2393,0.8943,0.06198,-0.6235,0.3577,-0.1094,0.06116,0.1904,0.1177,0.771,0.03703,0.2301,-0.7825,0.05209,0.4512,-0.168,0.2621,-0.0547,-0.2248,-0.07216,
0.1264,-0.02047,0.05805,0.2516,0.1531,-0.04402,0.09984,0.04572,-0.002445,0.02797,0.1049,-0.03637,-0.1111,0.03512,-0.004856,-0.02093,0.02661,0.1086,0.08597,-0.06022,0.03467,0.1326,0.5051,0.09998,
0.2603,-0.1704,0.1539,-0.2018,-0.2464,0.6299,0.3251,-0.534,0.5957,-0.1953,0.1864,0.72,0.4329,0.8666,0.2062,0.4275,-0.9499,0.4405,0.6218,-0.4833,0.1945,0.1297,-0.5041,-0.5991,
0.6997,-0.2286,0.3894,0.8392,0.4965,-0.001658,0.2975,0.5308,-0.194,0.6022,0.3391,-0.5145,-0.4918,-0.3399,-0.5895,-0.4813,0.03831,0.1662,0.148,0.09233,-0.3164,0.3092,0.5223,0.1371,
0.6668,-0.2253,0.397,-0.3387,-0.6,0.0771,0.1408,-0.1097,0.4376,-0.1819,0.2194,0.6546,0.4202,0.389,0.1654,0.4444,-0.4985,0.4973,0.2097,-0.4699,-0.1701,-0.2635,-0.6762,-0.8363,
1.002,-0.3897,0.7097,0.7781,0.4923,-0.515,0.211,1.007,0.2241,0.7028,-0.2831,-0.4877,-0.7029,-0.9249,0.3772,-1.471,0.02525,0.1203,0.1248,0.3409,-0.8675,0.3015,0.2682,0.09553,
0.689,-0.1724,0.3957,-0.4411,0.3343,-0.2461,-0.4836,0.325,-0.1309,0.02701,-0.1074,0.2236,0.2108,0.3133,0.01296,-0.04801,-0.2901,-0.04711,-0.006236,-0.07006,0.2234,0.125,-0.4387,0.1437,
0.7696,-0.303,0.5884,0.2291,0.2219,-0.6332,-0.05777,0.8101,0.4044,-0.0178,-0.4377,0.04724,0.1794,-0.4507,0.5038,-0.18,-0.005692,-0.01597,0.004694,0.4775,-1.174,-0.01061,0.1183,0.001206,
-0.04358,-0.1011,-0.1254,-0.399,1.114,-0.3845,-0.01592,0.2345,-0.7487,0.3041,-0.5787,0.3712,0.2944,0.5916,0.1733,-0.805,-0.3799,0.01225,0.4121,-0.2473,0.175,-0.3625,-0.3536,-0.02689,
0.1519,-0.02679,0.1168,0.1633,0.1728,-0.3426,-0.0171,0.04846,0.2992,-0.07197,-0.004493,-0.04458,0.3977,0.1618,0.2759,0.2446,-0.03293,-0.1438,-0.1227,0.3274,-0.8417,-0.3148,0.3598,-0.03018,
-0.7527,-0.1311,-0.5952,-0.2057,-0.05764,-0.2902,0.4221,0.2691,-0.974,0.3814,-0.6763,0.9218,0.5675,0.4025,0.4844,-0.9602,-0.06987,0.7005,-0.0471,-0.5973,-0.217,-0.9081,-0.3554,-1.143,
-0.4089,0.1728,-0.1892,0.6246,0.3974,-0.463,0.2546,-0.4039,0.5944,0.4064,-0.4295,-0.2315,0.1317,-0.2125,0.9505,-0.5852,-0.03797,-0.1667,-0.1494,0.06826,-0.2632,-0.2902,0.5909,0.01319,
-0.6483,-0.1766,-0.4763,-0.08948,-0.3834,0.419,-0.1488,-0.09963,-0.6684,0.2197,-0.3503,0.8899,0.5297,-0.1245,0.4257,-0.463,0.3568,0.5373,-0.5968,-0.2316,-0.02176,-0.3124,0.7763,-0.2927,
-0.4718,-0.3942,-0.1515,0.1111,0.5165,-0.1231,0.3814,0.4164,0.9758,-0.6222,1.113,0.08142,0.4717,-0.07278,-0.5793,0.1565,0.01463,-0.08661,0.1031,-0.1224,-0.1355,-0.08929,0.1452,0.01163,
-0.09546,-0.3485,-0.1868,-0.2281,-0.1937,0.389,-0.2285,-0.3148,-0.09846,-0.09012,-0.02111,0.06276,0.2108,0.01397,0.12,0.08593,0.04054,-0.2159,0.07541,0.04984,0.06618,-0.09963,-0.1634,0.002434,
-0.2752,-0.2153,-0.0643,0.02951,0.07765,-0.09603,-5.941e-05,0.1611,0.7642,-0.1144,0.735,-0.2059,0.03847,-0.1178,-0.08877,-0.0234,-0.001778,0.01125,-0.01236,-0.1418,-0.07206,0.006568,0.07815,0.01833,
-0.002392,-0.3,-0.05214,-0.2621,-0.1162,0.2393,0.02326,-0.2605,0.2933,0.2304,0.06444,0.05095,0.1469,0.09295,0.1174,-0.144,-0.7911,-0.1115,-0.7433,0.2423,0.02181,0.0003086,0.08411,0.1527,
0.1208,0.1107,0.02258,0.06272,0.2195,-0.02473,0.1492,-0.0445,-0.03924,-0.2248,-0.02299,0.08406,0.0191,-0.09147,0.1699,0.07024,-0.01764,0.106,-0.1255,-0.1047,-0.1627,0.1166,0.1668,0.04976,
0.08121,-0.3602,0.09626,-0.3817,-0.2063,0.3305,0.2978,-0.3226,0.5074,0.4297,0.1627,0.1276,0.5852,0.1047,0.5623,-0.2765,-0.9643,-0.6136,-0.8656,0.6739,0.3899,0.06114,0.4915,0.4422,
0.6329,0.5989,0.2788,0.1243,0.7205,0.01443,0.7116,-0.4987,-0.1885,-0.8269,-0.115,0.7085,0.4147,0.04717,0.7114,0.8287,-0.02582,0.1606,-0.2108,0.09984,-0.3584,0.287,0.4078,0.09998,
0.09635,-0.2275,0.5215,-0.4331,-0.3748,0.4865,0.3088,-0.3472,0.3792,0.3452,0.2034,0.1012,0.518,0.1034,0.5633,-0.325,-0.4632,-0.6423,-0.4048,0.594,0.511,0.09462,0.4794,0.5153,
0.9111,0.9057,0.5467,0.09596,0.6648,0.1034,0.7801,-1.043,0.3336,-0.8902,0.417,0.6472,0.6831,0.376,0.486,0.5564,-0.01815,0.1136,-0.1622,0.4468,-0.5531,0.2798,0.7148,0.1214,
0.07557,0.2716,0.7062,-0.05993,-0.5025,0.1928,-0.05607,0.2615,-0.127,-0.1359,-0.05323,0.08117,0.1437,0.05203,0.1374,0.1584,-0.2961,-0.2602,-0.3096,-0.03959,0.1631,-0.03144,-0.06435,0.1729,
0.704,0.7133,0.4496,0.07071,0.1818,0.08487,0.2902,-0.9243,0.5254,-0.3897,0.4776,-0.1981,0.3694,-0.06732,-0.3716,-0.1282,0.001983,-0.01755,0.02392,0.6246,-0.6452,-0.01788,0.8905,0.09259,
0.04727,0.5844,0.05903,0.4948,-0.4893,-0.34,-0.08451,0.7727,-0.6827,-0.6943,-0.4529,0.1115,0.2634,-0.1011,0.1417,1.005,-0.529,-0.3662,-0.4725,0.09123,-0.01377,-0.35,0.4925,0.2852,
0.148,0.1549,0.05225,0.06119,0.1003,-0.06278,0.1311,-0.114,0.2889,-0.2514,0.2712,-0.1994,0.2729,0.1031,-0.06343,0.2448,0.02096,-0.1387,0.198,0.4021,-0.5495,-0.2981,0.7302,0.04225,
-0.02175,0.2091,-0.684,0.4758,-0.3506,0.1357,-0.02204,0.3225,-0.8807,-0.875,-0.5406,0.1389,0.7479,-0.1223,0.5705,1.272,-0.3041,-0.8789,0.04758,0.7872,0.3742,0.1113,-0.7373,0.8725,
-0.349,-0.3153,-0.1945,0.09685,0.4921,-0.1144,0.4225,0.478,0.467,-0.6354,0.6865,0.288,0.5254,0.03696,-0.5693,0.4198,0.02544,-0.1607,0.2132,0.04627,-0.3345,-0.2666,0.396,0.01547,
-0.1032,-0.2822,-0.5912,0.008964,-0.3201,0.5252,-0.1995,-0.3744,-0.599,-0.5643,-0.2697,0.1456,0.7526,-0.03749,0.5672,0.7067,0.2333,-0.8502,0.5428,0.5321,0.4478,-0.06884,-0.8959,0.6399,
-0.2344,-0.4826,0.4753,-0.09465,0.2071,0.1748,-0.04928,-0.2454,0.09019,-0.6211,0.511,-0.9712,-0.4389,0.004187,1.044,0.4589,0.03278,0.01704,0.0636,-0.01053,-0.1527,-0.02137,0.01121,-0.1426,
0.02371,0.0958,-0.1753,-0.1544,-0.3593,0.365,-0.07143,0.12,-0.0544,-0.1092,0.103,-0.0276,0.09992,0.03325,-0.01903,-0.05397,-0.007617,-0.2096,0.006571,-0.2227,-0.08589,-0.05394,0.05369,0.09003,
-0.1317,-0.2558,0.2365,-0.005587,0.04107,0.1058,0.00879,-0.1094,0.1009,-0.06255,0.4973,-0.2189,-0.02,0.07755,0.675,0.2558,-0.004661,-0.001841,-0.006698,-0.02628,-0.113,0.003211,-0.04493,0.002903,
0.006351,0.08382,-0.02733,-0.1643,-0.2507,0.2905,-0.006349,0.05752,0.1418,0.274,-0.2523,-0.01175,0.06218,-0.113,-0.02669,0.1186,-0.1146,-0.1324,-0.555,0.06083,-0.02992,-0.1604,-0.7082,-0.1255,
0.06714,0.1349,-0.1275,-0.0289,0.1012,-0.04025,-0.03882,0.06812,-0.01123,-0.2208,-0.1003,-0.1917,-0.08463,-0.07217,-0.062,0.05654,-0.04105,-0.02069,-0.0752,0.000364,-0.1699,0.0307,-0.006805,0.1569,
-0.01812,0.1112,0.09639,-0.1969,-0.3858,0.4079,0.07163,0.1162,0.2554,0.5332,-0.5301,-0.09696,0.2149,-0.1864,-0.1247,0.2764,-0.1434,-0.6885,-0.8683,-0.5816,-0.4407,-0.3399,-1.073,-0.09293,
0.3339,0.7557,-0.8122,-0.1347,0.2636,-0.1882,-0.2161,0.4727,-0.03253,-0.8627,-0.4379,-1.031,-0.6707,-0.2584,-0.6198,0.12,-0.06015,-0.03369,-0.123,0.08971,-0.2171,0.05815,0.2055,0.3108,
-0.1208,0.06088,0.1372,-0.02866,-0.5135,0.3373,0.5178,0.1452,0.1926,0.4483,-0.4981,-0.08522,0.1556,-0.1252,-0.1085,0.294,-0.08477,-0.6658,-0.5531,-0.7654,-0.572,-0.2383,-0.7532,0.01541,
0.4783,1.16,-1.341,-0.1152,0.1978,-0.2226,-0.2516,0.849,0.001523,-0.8261,-0.08749,-1.24,-0.8817,-0.1365,-0.1466,0.2912,-0.0409,-0.02553,-0.09216,0.2107,-0.181,0.04988,0.56,0.3154,
-0.1417,-0.1362,0.1585,0.3937,-0.3156,-0.1976,0.7828,-0.04236,-0.07045,-0.164,0.1806,0.009681,0.0271,0.02341,0.08914,-0.104,-0.06182,-0.2246,-0.2598,-0.1615,-0.1277,0.01881,-0.2705,0.1231,
0.3705,0.9112,-1.072,0.01747,0.02074,-0.152,-0.04025,0.7126,0.04028,-0.2312,0.2831,-0.3999,-0.299,-0.04063,0.1688,0.4857,0.006573,0.001039,0.01493,0.2672,-0.1515,-0.003022,0.7733,0.09489,
0.02394,-0.2784,0.1619,0.6301,-0.08246,-0.6873,0.06012,-0.5681,-0.3581,-0.8883,1.054,-0.0275,0.09677,0.1484,0.1419,-0.6797,-0.05946,-0.4104,-0.4394,-0.3087,-0.1534,0.01152,-0.1381,-0.2575,
0.08279,0.1872,-0.2004,0.01896,0.001658,-0.02808,0.05139,0.1408,0.05189,-0.1666,0.1682,-0.2413,-0.131,0.1066,0.202,0.2863,0.04993,0.02674,0.1148,0.1941,-0.1928,-0.05117,0.5931,-0.1832,
0.1785,-0.1558,0.01781,0.3428,-0.2469,-0.1898,-0.8082,-0.363,-0.4617,-1.117,1.295,-0.1654,0.2856,0.2202,-0.03325,-0.834,-0.08005,-1.009,-0.4652,-1.28,-0.7791,0.02107,0.2254,-0.2049,
-0.1756,-0.4059,0.4518,-0.0939,0.167,0.1183,-0.03764,-0.2659,0.02775,-0.6549,0.1509,-0.9782,-0.5596,-0.001391,0.7937,0.253,0.0593,0.03191,0.1269,0.06771,-0.2171,-0.05088,0.2346,-0.2619,
0.1325,0.04435,-0.1762,-0.04325,-0.4736,0.328,-0.5111,-0.02343,-0.3152,-0.7079,0.7598,-0.1549,0.309,0.1829,-0.09053,-0.4548,-0.04151,-0.9271,-0.04923,-1.238,-0.6891,-0.07686,0.6879,0.287],
"push": [0.5836,-0.0009451,-0.4954,0.08446,-0.003393,-0.06135,-0.1317,0.006515,0.1389,0.9002,0.4151,1.028,0.4773,-1.111,0.5647,-0.9763,0.01515,0.8445,-0.07336,1.197,-0.1033,-0.1218,0.1539,0.138,
0.3361,0.009022,-0.3571,-0.6453,-0.3607,-0.6839,0.5331,-0.07423,-0.5522,-0.2681,-0.3743,-0.02534,-0.1871,-0.0954,-0.1906,0.03826,0.5002,-0.02884,0.2411,0.02762,-0.2477,0.1075,-0.3483,0.03239],
"spin": [-0.0008778,-0.1079,-0.05407,0.001385,5.108e-05,-0.001058,0.0539,0.09133,0.0008768,-0.0001335,-0.07155,0.006469,0.00537,0.0006491,-0.004386,-0.006625,0.06002,0.0001096,-0.0001521,0.03444,0.01846,0.001225,-0.001543,-0.001656,
-0.01888,-0.03086,0.0001953,0.002422,-0.1071,-0.009288,-0.008883,-0.08229,-0.009575,-0.008771,-0.1227,0.0004986,-0.003596,-0.1134,-0.004392,0.02629,0.1955,0.02865,-0.004872,-0.1327,-0.004825,0.01119,0.1201,-0.01387,
0.006638,-0.002401,-0.006425,0.01626,-0.1028,-0.01112,0.004287,-0.02978,0.0008786,-0.009736,-0.2305,-0.007365,0.001031,-0.03938,0.004564,0.002363,-0.02035,0.002897,0.008389,-0.02963,-0.009597,-0.002904,0.0009001,-0.001234,
-0.004652,-0.09273,0.003151,0.02524,-0.00382,-0.02294,-0.003738,0.09549,0.004721,-0.001618,0.1428,0.005964,0.003569,0.04999,0.005163,0.006176,0.1528,-0.001164,-0.006838,-0.08226,0.006947,0.01275,0.006577,-0.0162,
-0.007142,0.113,0.006247,-1.397e-05,0.1015,-0.002108,-0.01708,0.03522,-0.005501,0.005647,0.06344,-0.003092,0.001201,0.03337,-0.006084,-0.008548,0.08733,-0.001749,-0.006977,0.03558,-0.001239,0.004952,-0.003997,-0.007807,
0.02654,-0.09137,0.03323,-0.008263,0.01999,-0.001216,-0.01298,-0.06069,0.004523,-0.000634,-0.004566,0.003886,-0.005446,0.0688,0.01321,-0.00171,-0.06799,0.009325,-0.01557,0.04778,-0.01421,0.004966,-0.03996,-0.001045],
"curl": [0.0,0.0,8.674e-19,0.07535,0.0009617,-0.05983,0.005164,0.001011,-0.01152,-0.1364,0.1837,-0.1535,0.3393,0.1794,0.379,0.06502,0.001159,-0.06433,-0.2059,-0.01895,-0.2115,0.03873,0.002698,-0.08364,
0.1954,-0.01006,-0.1828,0.03654,-0.1151,0.05289,0.1424,-0.01089,-0.1403,-0.08628,-0.03644,0.02677,-0.04754,0.06455,0.003277,0.1429,-0.04495,0.1871,0.016,-0.005716,0.009152,-0.128,0.01099,-0.1093,
-0.07535,-0.0009617,0.05983,8.674e-19,2.776e-17,2.168e-19,-0.09397,-0.003106,0.07798,-0.06026,-0.09691,-0.076,-0.05615,-0.01126,-0.05745,0.01953,0.001559,-0.0143,-0.1355,0.2074,-0.1567,-0.01637,0.03041,-0.01644,
-0.1157,-0.008217,0.08319,-0.1002,-0.177,-0.1171,0.05948,-0.03512,-0.0985,-0.115,-0.1356,-0.08685,0.168,0.003797,0.1784,-0.04477,0.003022,-0.07658,0.158,-0.009753,-0.1597,0.0432,0.08184,-0.009065,
-0.005164,-0.001011,0.01152,0.09397,0.003106,-0.07798,8.674e-19,-2.776e-17,-8.674e-19,-0.0411,0.02471,-0.04606,0.02151,0.02053,0.03227,0.03083,0.009781,-0.0271,0.0225,0.1417,0.002928,-0.08141,0.01658,0.08027,
-0.01438,0.004399,0.005683,-0.08642,0.08146,-0.08895,0.08197,0.008911,-0.01816,0.08839,0.02376,0.1269,0.02061,0.2241,0.007694,-0.06184,-0.04091,-0.05703,0.01317,0.00117,0.001384,-0.09863,-0.04589,-0.07836,
0.1364,-0.1837,0.1535,0.06026,0.09691,0.076,0.0411,-0.02471,0.04606,-1.388e-17,0.0,-1.388e-17,-0.379,0.001434,0.3234,-0.07184,0.5146,-0.09055,0.2473,-0.008364,-0.2074,0.01654,0.0584,-0.03978,
-0.0347,-0.1155,-0.03438,-0.04999,0.006835,0.04626,-0.01517,-0.1284,0.04581,-0.1478,0.03387,0.1262,0.05604,0.002143,-0.07868,0.1395,0.01081,-0.1069,0.07504,-0.09804,0.06197,-0.1021,0.01139,0.1204,
-0.3393,-0.1794,-0.379,0.05615,0.01126,0.05745,-0.02151,-0.02053,-0.03227,0.379,-0.001434,-0.3234,0.0,0.0,-2.776e-17,0.1853,0.1087,0.213,0.2426,-0.002837,-0.2038,0.04271,0.04827,-0.02138,
-0.1247,-0.2218,-0.1337,-0.175,0.01619,0.1641,-0.1484,-0.08434,-0.1225,-0.04014,0.015,0.1105,-0.04507,-0.008384,0.03557,0.05949,-0.01569,-0.05915,-0.1166,-0.102,-0.1156,-0.0314,-0.02385,0.001911,
-0.06502,-0.001159,0.06433,-0.01953,-0.001559,0.0143,-0.03083,-0.009781,0.0271,0.07184,-0.5146,0.09055,-0.1853,-0.1087,-0.213,0.0,0.0,-1.735e-18,0.2137,0.1315,0.2512,0.02987,0.009183,0.0298,
0.1536,0.006575,-0.1382,-0.1056,0.08797,-0.1076,0.01458,0.006491,-0.05751,-0.1307,0.01412,-0.1175,0.08722,0.007691,0.1759,0.09119,-0.07493,0.1298,-0.02574,0.001313,0.03853,-0.1067,0.1183,-0.1013,
0.2059,0.01895,0.2115,0.1355,-0.2074,0.1567,-0.0225,-0.1417,-0.002928,-0.2473,0.008364,0.2074,-0.2426,0.002837,0.2038,-0.2137,-0.1315,-0.2512,0.0,0.0,1.388e-17,-0.06504,-0.07451,-0.05904,
0.145,-0.1724,0.1476,0.2031,0.0008346,-0.2019,0.06441,0.04882,0.04544,0.07383,0.001748,-0.09094,-0.133,-0.02517,0.1455,0.1083,-0.009368,-0.09195,0.05637,-0.04599,0.0631,0.009867,-0.03481,0.02977,
-0.03873,-0.002698,0.08364,0.01637,-0.03041,0.01644,0.08141,-0.01658,-0.08027,-0.01654,-0.0584,0.03978,-0.04271,-0.04827,0.02138,-0.02987,-0.009183,-0.0298,0.06504,0.07451,0.05904,3.469e-18,0.0,-1.735e-18,
0.05819,-0.021,-0.0124,0.03815,0.06289,-0.004835,0.04647,-0.03998,-0.01648,0.04887,-0.1514,0.01609,-0.05153,0.002052,0.01321,0.05803,-0.04482,0.03946,0.05265,-0.01232,-0.03743,-0.0166,0.006016,-0.007308,
-0.1954,0.01006,0.1828,0.1157,0.008217,-0.08319,0.01438,-0.004399,-0.005683,0.0347,0.1155,0.03438,0.1247,0.2218,0.1337,-0.1536,-0.006575,0.1382,-0.145,0.1724,-0.1476,-0.05819,0.021,0.0124,
0.0,0.0,0.0,0.04539,-0.06808,0.04237,-0.09249,0.01171,0.0927,0.04938,-0.008365,-0.01579,0.08848,0.003183,0.08088,-0.0477,-0.1482,-0.0523,-0.01891,-0.01209,0.01427,-0.01371,0.1013,-0.002049,
-0.03654,0.1151,-0.05289,0.1002,0.177,0.1171,0.08642,-0.08146,0.08895,0.04999,-0.006835,-0.04626,0.175,-0.01619,-0.1641,0.1056,-0.08797,0.1076,-0.2031,-0.0008346,0.2019,-0.03815,-0.06289,0.004835,
-0.04539,0.06808,-0.04237,8.674e-19,0.0,2.602e-18,-0.007296,0.2684,-0.01174,-0.01711,-0.09044,0.02126,0.1533,-0.003613,-0.1262,-0.04052,0.01973,0.05359,0.00144,0.01422,-0.0003093,0.02144,0.01114,-0.002406,
-0.1424,0.01089,0.1403,-0.05948,0.03512,0.0985,-0.08197,-0.008911,0.01816,0.01517,0.1284,-0.04581,0.1484,0.08434,0.1225,-0.01458,-0.006491,0.05751,-0.06441,-0.04882,-0.04544,-0.04647,0.03998,0.01648,
0.09249,-0.01171,-0.0927,0.007296,-0.2684,0.01174,-3.469e-18,2.776e-17,-3.469e-18,0.04297,0.03,0.04412,0.08625,-0.08027,-0.003856,-0.04914,0.09163,-0.04002,-0.006554,0.03461,0.003146,0.05603,0.01311,0.06633,
0.08628,0.03644,-0.02677,0.115,0.1356,0.08685,-0.08839,-0.02376,-0.1269,0.1478,-0.03387,-0.1262,0.04014,-0.015,-0.1105,0.1307,-0.01412,0.1175,-0.07383,-0.001748,0.09094,-0.04887,0.1514,-0.01609,
-0.04938,0.008365,0.01579,0.01711,0.09044,-0.02126,-0.04297,-0.03,-0.04412,-3.469e-18,0.0,0.0,0.06522,0.003982,-0.0685,0.01004,0.009712,0.02054,0.03034,0.1254,0.03785,-0.00263,0.05189,0.008794,
0.04754,-0.06455,-0.003277,-0.168,-0.003797,-0.1784,-0.02061,-0.2241,-0.007694,-0.05604,-0.002143,0.07868,0.04507,0.008384,-0.03557,-0.08722,-0.007691,-0.1759,0.133,0.02517,-0.1455,0.05153,-0.002052,-0.01321,
-0.08848,-0.003183,-0.08088,-0.1533,0.003613,0.1262,-0.08625,0.08027,0.003856,-0.06522,-0.003982,0.0685,0.0,0.0,0.0,-0.08541,-0.03375,0.06662,0.008509,-0.0145,0.01835,0.09229,0.03324,-0.1376,
-0.1429,0.04495,-0.1871,0.04477,-0.003022,0.07658,0.06184,0.04091,0.05703,-0.1395,-0.01081,0.1069,-0.05949,0.01569,0.05915,-0.09119,0.07493,-0.1298,-0.1083,0.009368,0.09195,-0.05803,0.04482,-0.03946,
0.0477,0.1482,0.0523,0.04052,-0.01973,-0.05359,0.04914,-0.09163,0.04002,-0.01004,-0.009712,-0.02054,0.08541,0.03375,-0.06662,1.388e-17,0.0,5.204e-18,-0.004845,-0.09047,0.04009,-0.02774,0.05024,0.07451,
-0.016,0.005716,-0.009152,-0.158,0.009753,0.1597,-0.01317,-0.00117,-0.001384,-0.07504,0.09804,-0.06197,0.1166,0.102,0.1156,0.02574,-0.001313,-0.03853,-0.05637,0.04599,-0.0631,-0.05265,0.01232,0.03743,
0.01891,0.01209,-0.01427,-0.00144,-0.01422,0.0003093,0.006554,-0.03461,-0.003146,-0.03034,-0.1254,-0.03785,-0.008509,0.0145,-0.01835,0.004845,0.09047,-0.04009,3.469e-18,0.0,8.674e-19,-0.006342,0.03654,-0.02493,
0.128,-0.01099,0.1093,-0.0432,-0.08184,0.009065,0.09863,0.04589,0.07836,0.1021,-0.01139,-0.1204,0.0314,0.02385,-0.001911,0.1067,-0.1183,0.1013,-0.009867,0.03481,-0.02977,0.0166,-0.006016,0.007308,
0.01371,-0.1013,0.002049,-0.02144,-0.01114,0.002406,-0.05603,-0.01311,-0.06633,0.00263,-0.05189,-0.008794,-0.09229,-0.03324,0.1376,0.02774,-0.05024,-0.07451,0.006342,-0.03654,0.02493,3.469e-18,0.0,0.0],
"dent": [0.0003811,-1.185e-05,-8.635e-05,-2.361e-05,3.744e-05,3.189e-05,-7.149e-05,-2.202e-05,5.469e-05,-3.588e-05,-4.99e-05,-1.472e-05,1.764e-05,5.993e-06,-4.786e-05,-4.676e-05,-1.019e-05,-1.361e-05,-1.411e-05,1.577e-06,1.759e-05,2.781e-06,-2.073e-05,-1.825e-05,
-6.109e-06,-2.962e-06,-2.001e-06,4.616e-06,1.829e-05,2.259e-05,7.024e-06,-6.733e-06,-1.185e-05,0.0003704,-8.847e-06,-8.202e-05,-1.208e-06,4.71e-05,7.006e-06,-8.252e-05,-3.792e-05,5.37e-05,-4.205e-05,-5.77e-05,-8.16e-06,1.794e-05,-1.238e-05,-5.432e-05,
-1.631e-05,-1.479e-05,-1.882e-05,-1.554e-05,2.527e-06,1.169e-05,-2.038e-06,-1.532e-05,-9.712e-06,-7.408e-06,-9.138e-06,-2.022e-06,2.016e-05,3.466e-05,1.863e-05,-4.549e-06,-8.635e-05,-8.847e-06,0.0003791,-2.925e-05,-8.036e-05,3.51e-05,3.72e-05,-3.126e-05,
-4.445e-05,-3.303e-05,5.475e-05,-4.536e-05,-4.177e-05,1.092e-05,2.059e-05,-9.894e-06,-1.126e-05,-1.117e-05,-9.163e-06,-1.667e-05,-1.795e-05,4.025e-06,2.101e-05,5.341e-06,3.06e-07,-1.223e-06,-4.18e-06,-5.418e-06,3.53e-06,1.622e-05,1.46e-05,5.191e-06,
-2.361e-05,-8.202e-05,-2.925e-05,0.0003848,-3.938e-05,-5.212e-05,1.945e-05,1.08e-05,8.56e-07,-3.761e-05,-3.735e-05,5.641e-05,-5.301e-05,-3.188e-05,4.588e-05,4.61e-05,9.496e-06,3.014e-08,-3.389e-06,-2.114e-05,-4.149e-05,-1.278e-05,4.285e-05,4.1e-05,
1.35e-05,9.463e-06,6.976e-06,-1.108e-05,-2.589e-05,-1.223e-05,1.302e-05,2.114e-05,3.744e-05,-1.208e-06,-8.036e-05,-3.938e-05,0.0004102,-6.666e-05,-7.567e-05,3.267e-05,3.153e-05,3.841e-06,-4.293e-05,-6.792e-05,2.637e-05,-5.768e-05,-4.414e-06,4.391e-05,
1.675e-05,4.311e-06,-1.164e-05,-3.803e-05,-3.953e-05,-7.493e-06,3.194e-05,3.815e-05,1.198e-06,2.118e-06,1.429e-06,-1.312e-05,-1.419e-05,1.397e-05,3.479e-05,2.001e-05,3.189e-05,4.71e-05,3.51e-05,-5.212e-05,-6.666e-05,0.000371,-6.364e-05,-4.961e-05,
1.011e-05,2.239e-05,1.112e-05,-4.718e-05,-7.071e-05,4.303e-05,-7.156e-05,-4.642e-05,-5.642e-06,-1.502e-06,-6.406e-06,-1.371e-05,-1.038e-06,1.296e-05,-6.091e-06,-1.548e-05,-1.534e-05,-1.277e-05,-1.211e-05,3.004e-06,3.307e-05,5.02e-05,3.261e-05,-1.191e-06,
-7.149e-05,7.006e-06,3.72e-05,1.945e-05,-7.567e-05,-6.364e-05,0.0004011,-5.18e-05,-4.018e-05,6.381e-06,3.865e-05,5.17e-05,-1.669e-06,-5.606e-05,3.185e-05,-6.781e-05,-1.164e-05,3.126e-06,2.16e-05,4.482e-05,3.179e-05,-6.324e-06,-3.174e-05,-3.265e-05,
5.041e-06,2.547e-06,6.747e-06,2.422e-05,2.578e-05,-9.036e-07,-1.984e-05,-7.64e-06,-2.202e-05,-8.252e-05,-3.126e-05,1.08e-05,3.267e-05,-4.961e-05,-5.18e-05,0.0003982,-3.952e-05,-4.013e-05,-2.49e-07,4.681e-05,4.142e-05,-3.605e-05,-5.705e-05,5.415e-05,
-6.551e-06,-3.05e-06,1.14e-05,3.963e-05,3.237e-05,-1.445e-05,-3.494e-05,-1.942e-05,8.163e-06,8.174e-06,1.297e-05,1.937e-05,1.089e-05,-1.2e-05,-2.235e-05,-6.001e-06,5.469e-05,-3.792e-05,-4.445e-05,8.56e-07,3.153e-05,1.011e-05,-4.018e-05,-3.952e-05,
0.0004338,1.843e-05,-7.094e-05,-2.971e-05,1.859e-05,1.481e-05,-6.615e-05,1.539e-05,6.362e-05,-2.749e-05,-4.683e-05,-2.454e-05,1.346e-05,1.196e-05,-4.133e-05,-3.663e-05,-1.241e-05,-1.222e-05,-1.082e-05,-2.834e-06,5.985e-06,3.459e-06,-7.158e-06,-1.312e-05,
-3.588e-05,5.37e-05,-3.303e-05,-3.761e-05,3.841e-06,2.239e-05,6.381e-06,-4.013e-05,1.843e-05,0.000413,1.702e-05,-7.972e-05,-1.284e-05,2.86e-05,-1.345e-05,-7.733e-05,-2.837e-05,6.131e-05,-3.141e-05,-5.016e-05,-4.595e-06,2.504e-05,-7.663e-06,-4.896e-05,
-1.481e-05,-1.27e-05,-1.452e-05,-9.408e-06,6.056e-06,1.602e-05,6.716e-06,-9.858e-06,-4.99e-05,-4.205e-05,5.475e-05,-3.735e-05,-4.293e-05,1.112e-05,3.865e-05,-2.49e-07,-7.094e-05,1.702e-05,0.0004344,1.721e-05,-7.312e-05,3.813e-06,1.482e-05,-2.929e-05,
-4.287e-05,-2.631e-05,6.515e-05,-3.471e-05,-4.244e-05,6.922e-06,9.293e-06,-2.349e-05,-1.109e-05,-1.207e-05,-1.248e-05,-1.232e-05,-3.314e-06,1.081e-05,1.144e-05,-2.01e-06,-1.472e-05,-5.77e-05,-4.536e-05,5.641e-05,-6.792e-05,-4.718e-05,5.17e-05,4.681e-05,
-2.971e-05,-7.972e-05,1.721e-05,0.0004922,4.329e-06,-7.902e-05,2.428e-05,2.456e-05,-1.331e-05,-4.153e-05,-3.335e-05,6.895e-05,-4.576e-05,-4.831e-05,3.495e-06,1.198e-05,-2.358e-06,-6.474e-06,-8.862e-06,-1.714e-05,-2.376e-05,-9.791e-06,1.019e-05,9.03e-06,
1.764e-05,-8.16e-06,-4.177e-05,-5.301e-05,2.637e-05,-7.071e-05,-1.669e-06,4.142e-05,1.859e-05,-1.284e-05,-7.312e-05,4.329e-06,0.0005014,-3.141e-06,-4.356e-05,3.192e-05,2.708e-05,-6.635e-07,-4.466e-05,-5.285e-05,5.98e-05,-6.599e-05,-4.901e-05,2.366e-05,
6.804e-06,5.768e-06,1.637e-06,-2.079e-05,-3.984e-05,-2.979e-05,2.318e-07,1.225e-05,5.993e-06,1.794e-05,1.092e-05,-3.188e-05,-5.768e-05,4.303e-05,-5.606e-05,-3.605e-05,1.481e-05,2.86e-05,3.813e-06,-7.902e-05,-3.141e-06,0.0005263,-9.627e-06,-6.39e-05,
2.191e-05,2.847e-05,1.36e-05,-4.329e-05,-6.686e-05,4.104e-05,-7.125e-05,-3.396e-05,9.173e-06,1.224e-05,1.051e-05,-4.567e-06,-2.234e-05,-2.519e-05,-1.629e-05,-1.329e-06,-4.786e-05,-1.238e-05,2.059e-05,4.588e-05,-4.414e-06,-7.156e-05,3.185e-05,-5.705e-05,
-6.615e-05,-1.345e-05,1.482e-05,2.428e-05,-4.356e-05,-9.627e-06,0.0005005,6.667e-06,-3.706e-05,1.236e-06,2.636e-05,2.039e-05,-4.838e-05,-7.324e-05,5.072e-05,-5.271e-05,-3.015e-07,2.782e-06,5.934e-06,1.306e-05,4.691e-06,-1.966e-05,-3.238e-05,-1.851e-05,
-4.676e-05,-5.432e-05,-9.894e-06,4.61e-05,4.391e-05,-4.642e-05,-6.781e-05,5.415e-05,1.539e-05,-7.733e-05,-2.929e-05,2.456e-05,3.192e-05,-6.39e-05,6.667e-06,0.0005008,-3.499e-05,-4.253e-05,-1.627e-05,1.158e-05,9.24e-06,-4.315e-05,-4.87e-05,6.695e-05,
-9.176e-06,-8.199e-06,-2.843e-06,8.522e-06,5.884e-06,-1.628e-05,-2.818e-05,-1.777e-05,-1.019e-05,-1.631e-05,-1.126e-05,9.496e-06,1.675e-05,-5.642e-06,-1.164e-05,-6.551e-06,6.362e-05,-2.837e-05,-4.287e-05,-1.331e-05,2.708e-05,2.191e-05,-3.706e-05,-3.499e-05,
0.0004226,1.214e-05,-6.978e-05,-3.499e-05,2.112e-05,2.696e-05,-6.553e-05,9.676e-07,5.665e-05,-2.701e-05,-3.763e-05,-1.99e-05,4.403e-06,-7.838e-07,-4.247e-05,-3.74e-05,-1.361e-05,-1.479e-05,-1.117e-05,3.014e-08,4.311e-06,-1.502e-06,3.126e-06,-3.05e-06,
-2.749e-05,6.131e-05,-2.631e-05,-4.153e-05,-6.635e-07,2.847e-05,1.236e-06,-4.253e-05,1.214e-05,0.0004044,1.038e-05,-8.085e-05,-7.246e-06,4.092e-05,-8.376e-06,-7.894e-05,-2.558e-05,5.675e-05,-2.776e-05,-4.225e-05,-9.187e-06,1.089e-05,-9.734e-06,-4.043e-05,
-1.411e-05,-1.882e-05,-9.163e-06,-3.389e-06,-1.164e-05,-6.406e-06,2.16e-05,1.14e-05,-4.683e-05,-3.141e-05,6.515e-05,-3.335e-05,-4.466e-05,1.36e-05,2.636e-05,-1.627e-05,-6.978e-05,1.038e-05,0.0004253,7.784e-06,-6.546e-05,2.342e-05,1.757e-05,-3.745e-05,
-3.771e-05,-2.899e-05,5.671e-05,-3.411e-05,-3.824e-05,3.25e-06,6.252e-06,-2.04e-05,1.577e-06,-1.554e-05,-1.667e-05,-2.114e-05,-3.803e-05,-1.371e-05,4.482e-05,3.963e-05,-2.454e-05,-5.016e-05,-3.471e-05,6.895e-05,-5.285e-05,-4.329e-05,2.039e-05,1.158e-05,
-3.499e-05,-8.085e-05,7.784e-06,0.0005169,3.923e-05,-6.875e-05,-7.778e-06,-5.528e-06,-2.199e-05,-4.3e-05,-3.341e-05,8.316e-05,-3.139e-05,-4.959e-05,-1.117e-05,-6.82e-06,1.759e-05,2.527e-06,-1.795e-05,-4.149e-05,-3.953e-05,-1.038e-06,3.179e-05,3.237e-05,
1.346e-05,-4.595e-06,-4.244e-05,-4.576e-05,5.98e-05,-6.686e-05,-4.838e-05,9.24e-06,2.112e-05,-7.246e-06,-6.546e-05,3.923e-05,0.0005702,-1.282e-05,-0.0001085,1.849e-07,1.377e-05,-4.097e-08,-2.809e-05,-2.569e-05,6.839e-05,-8.707e-05,-7.926e-05,-6.031e-06,
2.781e-06,1.169e-05,4.025e-06,-1.278e-05,-7.493e-06,1.296e-05,-6.324e-06,-1.445e-05,1.196e-05,2.504e-05,6.922e-06,-4.831e-05,-6.599e-05,4.104e-05,-7.324e-05,-4.315e-05,2.696e-05,4.092e-05,2.342e-05,-6.875e-05,-1.282e-05,0.0005365,-1.255e-05,-6.09e-05,
2.104e-05,2.833e-05,1.898e-05,-4.276e-05,-8.446e-05,1.978e-05,-8.212e-05,-3.611e-05,-2.073e-05,-2.038e-06,2.101e-05,4.285e-05,3.194e-05,-6.091e-06,-3.174e-05,-3.494e-05,-4.133e-05,-7.663e-06,9.293e-06,3.495e-06,-4.901e-05,-7.125e-05,5.072e-05,-4.87e-05,
-6.553e-05,-8.376e-06,1.757e-05,-7.778e-06,-0.0001085,-1.255e-05,0.0005765,3.169e-05,-3.025e-05,-2.618e-06,9.452e-06,-1.06e-05,-7.353e-05,-7.62e-05,7.499e-05,-2.862e-05,-1.825e-05,-1.532e-05,5.341e-06,4.1e-05,3.815e-05,-1.548e-05,-3.265e-05,-1.942e-05,
-3.663e-05,-4.896e-05,-2.349e-05,1.198e-05,2.366e-05,-3.396e-05,-5.271e-05,6.695e-05,9.676e-07,-7.894e-05,-3.745e-05,-5.528e-06,1.849e-07,-6.09e-05,3.169e-05,0.0005135,-3.653e-05,-4.279e-05,-2.421e-05,-6.455e-06,-7.445e-06,-4.654e-05,-3.7e-05,7.666e-05,
-6.109e-06,-9.712e-06,3.06e-07,1.35e-05,1.198e-06,-1.534e-05,5.041e-06,8.163e-06,-1.241e-05,-1.481e-05,-1.109e-05,-2.358e-06,6.804e-06,9.173e-06,-3.015e-07,-9.176e-06,5.665e-05,-2.558e-05,-3.771e-05,-2.199e-05,1.377e-05,2.104e-05,-3.025e-05,-3.653e-05,
0.0004054,4.766e-06,-5.898e-05,-2.97e-05,1.418e-05,7.391e-06,-8.687e-05,-1.724e-05,-2.962e-06,-7.408e-06,-1.223e-06,9.463e-06,2.118e-06,-1.277e-05,2.547e-06,8.174e-06,-1.222e-05,-1.27e-05,-1.207e-05,-6.474e-06,5.768e-06,1.224e-05,2.782e-06,-8.199e-06,
-2.701e-05,5.675e-05,-2.899e-05,-4.3e-05,-4.097e-08,2.833e-05,-2.618e-06,-4.279e-05,4.766e-06,0.0003824,3.593e-06,-7.953e-05,-1.972e-05,1.978e-05,-1.627e-05,-7.355e-05,-2.001e-06,-9.138e-06,-4.18e-06,6.976e-06,1.429e-06,-1.211e-05,6.747e-06,1.297e-05,
-1.082e-05,-1.452e-05,-1.248e-05,-8.862e-06,1.637e-06,1.051e-05,5.934e-06,-2.843e-06,-3.763e-05,-2.776e-05,5.671e-05,-3.341e-05,-2.809e-05,1.898e-05,9.452e-06,-2.421e-05,-5.898e-05,3.593e-06,0.0004128,-8.739e-06,-9.019e-05,-6.104e-07,1.065e-05,-3.092e-05,
4.616e-06,-2.022e-06,-5.418e-06,-1.108e-05,-1.312e-05,3.004e-06,2.422e-05,1.937e-05,-2.834e-06,-9.408e-06,-1.232e-05,-1.714e-05,-2.079e-05,-4.567e-06,1.306e-05,8.522e-06,-1.99e-05,-4.225e-05,-3.411e-05,8.316e-05,-2.569e-05,-4.276e-05,-1.06e-05,-6.455e-06,
-2.97e-05,-7.953e-05,-8.739e-06,0.0005226,2.775e-05,-9.783e-05,-3.425e-05,-1.722e-05,1.829e-05,2.016e-05,3.53e-06,-2.589e-05,-1.419e-05,3.307e-05,2.578e-05,1.089e-05,5.985e-06,6.056e-06,-3.314e-06,-2.376e-05,-3.984e-05,-2.234e-05,4.691e-06,5.884e-06,
4.403e-06,-9.187e-06,-3.824e-05,-3.139e-05,6.839e-05,-8.446e-05,-7.353e-05,-7.445e-06,1.418e-05,-1.972e-05,-9.019e-05,2.775e-05,0.0005941,-3.334e-05,-0.0001514,-2.54e-05,2.259e-05,3.466e-05,1.622e-05,-1.223e-05,1.397e-05,5.02e-05,-9.036e-07,-1.2e-05,
3.459e-06,1.602e-05,1.081e-05,-9.791e-06,-2.979e-05,-2.519e-05,-1.966e-05,-1.628e-05,-7.838e-07,1.089e-05,3.25e-06,-4.959e-05,-8.707e-05,1.978e-05,-7.62e-05,-4.654e-05,7.391e-06,1.978e-05,-6.104e-07,-9.783e-05,-3.334e-05,0.0005474,-3.332e-05,-8.706e-05,
7.024e-06,1.863e-05,1.46e-05,1.302e-05,3.479e-05,3.261e-05,-1.984e-05,-2.235e-05,-7.158e-06,6.716e-06,1.144e-05,1.019e-05,2.318e-07,-1.629e-05,-3.238e-05,-2.818e-05,-4.247e-05,-9.734e-06,6.252e-06,-1.117e-05,-7.926e-05,-8.212e-05,7.499e-05,-3.7e-05,
-8.687e-05,-1.627e-05,1.065e-05,-3.425e-05,-0.0001514,-3.332e-05,0.000601,1.985e-05,-6.733e-06,-4.549e-06,5.191e-06,2.114e-05,2.001e-05,-1.191e-06,-7.64e-06,-6.001e-06,-1.312e-05,-9.858e-06,-2.01e-06,9.03e-06,1.225e-05,-1.329e-06,-1.851e-05,-1.777e-05,
-3.74e-05,-4.043e-05,-2.04e-05,-6.82e-06,-6.031e-06,-3.611e-05,-2.862e-05,7.666e-05,-1.724e-05,-7.355e-05,-3.092e-05,-1.722e-05,-2.54e-05,-8.706e-05,1.985e-05,0.0005127],
},
}
# </shapes>
