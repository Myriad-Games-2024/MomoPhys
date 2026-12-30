# godot --headless --path <a project containing momo_phys.gd> -s test_godot.gd -- <golden.json>
extends SceneTree

const Momo = preload("res://momo_phys.gd")

func _initialize() -> void:
	var g: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(OS.get_cmdline_user_args()[0]))
	var worst := 0.0
	var names := ["none", "shorts", "leggings", "jeans", "compression"]
	var clock := 0
	for case: Dictionary in g.cases:
		var m := Momo.new()
		m.fullness = case.fullness
		m.garment = names.find(case.garment)
		m.softness = case.softness
		m.damping = case.damping
		m.rebuild()
		for i in 90:
			if i == 40:
				m.heel_strike(0)
			var t0 := Time.get_ticks_usec()
			for k in 4:
				var d: Array = g.drives[i][maxi(0, k - 1)]
				var tense := 0.5 * (k % 2) + (0.175 if k == 0 else 0.0)
				m.patches[k].step(1.0 / 60, Vector3(d[0], d[1], d[2]), Vector3(d[3], d[4], d[5]), Vector3(d[6], d[7], d[8]), tense)
			clock += Time.get_ticks_usec() - t0
			if i % 10 == 9:
				for k in 4:
					var want: Array = case.frames[(i - 9) / 10][k]
					for j in m.patches[k].u.size():
						worst = maxf(worst, m.patches[k].u[j].distance_to(Vector3(want[3 * j], want[3 * j + 1], want[3 * j + 2])))
		m.free()
	print("Godot vs Python, worst difference: ", String.num_scientific(worst), " m, ", snappedf(clock / 270000.0, 0.01), " ms per frame")
	# A real skeleton: bounce the root and watch the jiggle bone.
	var sk := Skeleton3D.new()
	var defs := [["Hips", -1, Vector3(0, 1, 0)], ["LeftUpperLeg", 0, Vector3(0.09, -0.05, 0)], ["RightUpperLeg", 0, Vector3(-0.09, -0.05, 0)],
		["GluteL", 0, Vector3(0.08, -0.08, -0.1)], ["ThighL", 1, Vector3(0, -0.15, -0.05)]]
	for d: Array in defs:
		var b := sk.add_bone(d[0])
		sk.set_bone_parent(b, d[1])
		sk.set_bone_rest(b, Transform3D(Basis(), d[2]))
	sk.reset_bone_poses()
	root.add_child(sk)
	var mod := Momo.new()
	mod.adult = true
	mod.left_glute_jiggle = "GluteL"
	mod.left_thigh_jiggle = "ThighL"
	sk.add_child(mod)
	var seen := [INF, -INF]
	mod.modification_processed.connect(func() -> void:
		var y := sk.get_bone_global_pose(3).origin.y - sk.get_bone_global_pose(0).origin.y
		seen[0] = minf(seen[0], y)
		seen[1] = maxf(seen[1], y))
	for i in 180:
		sk.set_bone_pose_position(0, Vector3(0, 1 + 0.04 * sin(i / 60.0 * TAU * 2.7), 0))
		await process_frame
	print("Jiggle bone travel on a bouncing skeleton: %.1f mm" % (1000 * (seen[1] - seen[0])))
	quit(0 if worst < 1e-4 and seen[1] - seen[0] > 0.005 and seen[1] - seen[0] < 0.08 else 1)
