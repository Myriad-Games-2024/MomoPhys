## MomoPhys for Godot 4: buttock and thigh secondary motion for adult 3D characters. MIT license.
## Add as a child of a Skeleton3D, after your animation, and fill in the bone names.
## The same equations as src/momophys/model.py. The rest pose must face +Z with Y up.
class_name MomoPhys
extends SkeletonModifier3D

const G := 9.80665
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


class Patch:
	var rest := PackedVector3Array()
	var normal := PackedVector3Array()
	var u := PackedVector3Array()
	var v := PackedVector3Array()
	var near: Array[PackedInt32Array] = []
	var k := PackedFloat64Array()
	var c := PackedFloat64Array()
	var travel := PackedFloat64Array()
	var share := PackedFloat64Array()
	var kn: float
	var kc: float
	var cc: float
	var kv: float
	var wall: float
	var last: Array[Vector3] = []

	func setup(loose: PackedFloat64Array, freq: float, zeta: float, normal_k: float, couple: float, volume: float,
			reach: float, fullness_: float, cloth: Vector3, soft: float, damp: float, wall_: float) -> void:
		var base := pow(TAU * freq, 2.0) * (1.25 - 0.5 * fullness_) * cloth.x / soft
		var low := INF
		for l in loose:
			var ki := base / (0.12 + 0.88 * l)
			low = minf(low, ki)
			k.append(ki)
			c.append(2.0 * zeta * sqrt(ki / cloth.x) * cloth.y * damp)
			travel.append(reach * (0.25 + 0.75 * l) * (0.75 + 0.5 * fullness_) * cloth.z * sqrt(soft))
		for ki in k:
			share.append(low / ki)
		kn = normal_k
		kc = couple * base
		cc = 0.25 * zeta * sqrt(base)
		kv = volume * base
		wall = wall_
		reset()

	func reset() -> void:
		u.resize(rest.size())
		v.resize(rest.size())
		u.fill(Vector3.ZERO)
		v.fill(Vector3.ZERO)
		last.clear()

	func kick(velocity: Vector3) -> void:
		for i in v.size():
			v[i] += velocity * share[i]

	## force = gravity minus acceleration, spin = angular velocity, turn = angular acceleration (bone frame)
	func step(dt: float, force: Vector3, spin: Vector3, turn: Vector3, tense: float) -> void:
		if last.is_empty():
			last = [force, spin, turn]
		var n := maxi(1, ceili(dt / 0.004 - 1e-6))
		for i in n:
			var q := (i + 0.5) / n
			_substep(dt / n, last[0].lerp(force, q), last[1].lerp(spin, q), last[2].lerp(turn, q), tense)
		last = [force, spin, turn]

	func _substep(h: float, f: Vector3, w: Vector3, a: Vector3, tense: float) -> void:
		var count := rest.size()
		var fk := 1.0 + 2.2 * tense
		var fc := 1.0 + 0.8 * tense
		var swell := 0.0
		for i in count:
			swell += u[i].dot(normal[i])
		swell *= kv / count
		f.y += G
		var new_v := PackedVector3Array()
		new_v.resize(count)
		for i in count:
			var x := u[i]
			var y := v[i]
			var m := normal[i]
			var r := rest[i] + x
			var s := x.length_squared() / (travel[i] * travel[i])
			var ki := k[i] * fk * (1.0 + s + s * s)
			var su := Vector3.ZERO
			var sv := Vector3.ZERO
			var list := near[i]
			for j in list:
				su += u[j]
				sv += v[j]
			var inv := 1.0 / list.size()
			var g := f - a.cross(r) - w.cross(w.cross(r) + 2.0 * y) - ki * x \
				- m * (ki * (kn - 1.0) * x.dot(m) + swell) + kc * (su * inv - x) + cc * (sv * inv - y)
			if wall != 0.0:
				var gap := wall * r.x - 0.004
				if gap < 0.0:
					g.x -= wall * 30000.0 * gap
			new_v[i] = (y + h * g) / (1.0 + h * c[i] * fc + h * h * ki * (1.0 + s))
		for i in count:
			var p := u[i] + h * new_v[i]
			var cap := 1.6 * travel[i]
			if p.length_squared() > cap * cap:
				p = p.normalized() * cap
				new_v[i] = (p - u[i]) / h
			u[i] = p
		v = new_v

	## One offset for a single jiggle bone.
	func offset() -> Vector3:
		var total := 0.0
		var out := Vector3.ZERO
		for i in u.size():
			var w := share[i] * share[i]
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


static func make_glute(full: float, side: float, cloth: Vector3, soft: float, damp: float) -> Patch:
	var o := Patch.new()
	var loose := PackedFloat64Array()
	var size := Vector3(0.074 + 0.012 * full, 0.088 + 0.010 * full, 0.070 + 0.034 * full)
	var centre := Vector3(0.084 + 0.004 * full, -0.035, -0.060)
	for r in 5:
		for c in 5:
			var a := deg_to_rad(-56 + 28 * c)
			var b := deg_to_rad(52 - 28 * r)
			var d := Vector3(sin(a) * cos(b), sin(b), -cos(a) * cos(b))
			var flip := Vector3(side, 1, 1)
			o.rest.append((centre + size * d) * flip)
			o.normal.append((d / size * flip).normalized())
			loose.append(exp(-pow((c - 1.9) / 2.3, 2.0) - pow((r - 2.3) / 1.8, 2.0)))
			var list := PackedInt32Array()
			for q: Vector2i in [Vector2i(r - 1, c), Vector2i(r + 1, c), Vector2i(r, c - 1), Vector2i(r, c + 1)]:
				if q.x >= 0 and q.x < 5 and q.y >= 0 and q.y < 5:
					list.append(5 * q.x + q.y)
			o.near.append(list)
	o.setup(loose, 4.6, 0.17, 1.5, 0.55, 1.2, 0.045, full, cloth, soft, damp, side)
	return o


static func make_thigh(full: float, side: float, cloth: Vector3, soft: float, damp: float) -> Patch:
	var o := Patch.new()
	var loose := PackedFloat64Array()
	for r in 4:
		var radius := (0.083 - 0.0075 * r) * (0.90 + 0.22 * full)
		for c in 8:
			var a := deg_to_rad(45.0 * c)
			var d := Vector3(side * sin(a), 0, cos(a))
			o.rest.append(Vector3(d.x * radius, -0.09 - 0.075 * r, d.z * radius))
			o.normal.append(d)
			loose.append((0.38 + 0.42 * maxf(0, -sin(a)) + 0.34 * maxf(0, -cos(a))) * [1.0, 0.92, 0.72, 0.42][r])
			var list := PackedInt32Array([8 * r + (c + 1) % 8, 8 * r + (c + 7) % 8])
			if r > 0:
				list.append(8 * (r - 1) + c)
			if r < 3:
				list.append(8 * (r + 1) + c)
			o.near.append(list)
	o.setup(loose, 6.6, 0.20, 1.4, 0.50, 1.5, 0.028, full, cloth, soft, damp, 0.0)
	return o


func rebuild() -> void:
	var cloth: Vector3 = GARMENT_VALUES[garment]
	patches = [make_glute(fullness, 1, cloth, softness, damping), make_glute(fullness, -1, cloth, softness, damping),
		make_thigh(fullness, 1, cloth, softness, damping), make_thigh(fullness, -1, cloth, softness, damping)]
	_trackers = [Tracker.new(), Tracker.new(), Tracker.new()]
	_dirty = false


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
	for i in 4:
		var t := _trackers[maxi(0, i - 1)]
		var tense := flex_left if i % 2 == 0 else flex_right
		if i < 2:
			var thigh := (body[0].transposed() * body[1 + i]) * Vector3.DOWN
			tense = minf(1.0, tense + 0.35 * clampf(atan2(thigh.z, -thigh.y) / 1.6, 0.0, 1.0))
		patches[i].step(dt, t.force(), t.w, t.alpha, tense)
	var names := [left_glute_jiggle, right_glute_jiggle, left_thigh_jiggle, right_thigh_jiggle]
	for i in 4:
		var bone := sk.find_bone(names[i]) if names[i] != "" else -1
		if bone >= 0:
			var pose := sk.get_bone_global_pose(bone)
			pose.origin += body[maxi(0, i - 1)] * patches[i].offset() * (size * gain) / sk.global_basis.get_scale()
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
