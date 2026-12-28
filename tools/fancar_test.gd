extends SceneTree
## Tests for the Spéirling Strike (tools/make_fancar.py):
##     godot --headless --path . -s tools/fancar_test.gd -- [saves/Speirling Strike.json] [mode ...|all]
## (the part names come from <file>.names.json, or tools/fancar.names.json;
## for "Speirling Strike (jointed)", tools/fancar_jointed.names.json)
## pad: on the pad, the bodies it comes apart into, a short drive and a stop.
## launch: on a long straight of the lake loop, 0-100 km/h and 0-200 km/h.
## top: flat out until it stops gaining: the top speed.
## corner: lane changes at about 175 km/h.
## brake: from 80 m/s, LT full: the stopping distance.
## reverse: LT held at a stop: it backs up, no faster than about 9 m/s.
## bridge: from the pad off its east edge, up the bridge road and over the
## Wild Horse bridge to the loop.
## hover: on the pad, Y lifts it, the stick climbs, Y lets it down.
## fly: on a straight, hovering: RT pushes it, the stick turns it, LT stops it.
## guns, missile, barrage: a blimp ahead; the pods up and the guns, one
## missile, or the eight-missile barrage.
## drift: (not in all) at 22 m/s on the pad, RB and some lock.
## all: each in turn. Fails (prints FANCAR: FAIL) when something is wrong.
## Each is best run in a process of its own: a crash in one leaves the car
## broken for the next.
## cruise: (not in all) holds FANCAR_CRUISE m/s on the loop (FANCAR_COAST=1:
## coasts down from it) and prints the suspension and wheels every half second.
## FANCAR_TRACE=1 prints more as it goes (FANCAR_FROM: from that many seconds);
## FANCAR_WINDOW=t0,t1 prints the steering, suspension and each upright's toe
## every frame between those times; FANCAR_LANE=1 the lane keeping;
## FANCAR_FANS=1 (pad) each fan's push; FANCAR_ORD=1 (weapons) the missiles
## in flight; FANCAR_JOINTS=1 what each joint joins; FANCAR_JERR=1 how far the
## worst joints have pulled apart; FANCAR_HOP=<m/s> (pad) a push up at 0.5 s,
## FANCAR_TICKS=<s> (pad) the suspension every tick until then.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Highways = preload("res://scripts/highways.gd")
const Traffic = preload("res://scripts/traffic.gd")
const FailureLog = preload("res://scripts/failure_log.gd")

const RT := "RT / R2 trigger"
const LT := "LT / L2 trigger"
const RB := "RB / R1"
const LX := "Left stick X (right +)"
var STEER_G := float(OS.get_environment("FANCAR_STEER_G")) if OS.get_environment("FANCAR_STEER_G") != "" else 28.0

var main: Node
var spawner: Node
var grid: Node
var frame := 0
var file := "res://saves/Speirling Strike.json"
var modes: Array = []
var mode := ""
var chassis: RigidBody3D
var clock := 0.0
var failures := 0
var stage := 0
var marks: Dictionary = {}
var start_at := Vector3.ZERO
var worst_tilt := 0.0
var worst_hop := 0.0
var highways: Node
var names: Dictionary = {}
var spawned_bodies := 23
var uids: Dictionary = {}
var logged := 0


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.ends_with(".json"):
			file = arg
		elif arg == "all":
			modes = ["pad", "launch", "top", "corner", "brake", "reverse", "hover", "fly", "guns", "missile", "barrage"]
		else:
			modes.append(arg)
	if modes.is_empty():
		modes = ["pad"]
	var names_file := ProjectSettings.globalize_path(file) + ".names.json"
	if not FileAccess.file_exists(names_file):
		names_file = ProjectSettings.globalize_path("res://tools/fancar.names.json")
		if file.contains("(jointed)"):
			names_file = ProjectSettings.globalize_path("res://tools/fancar_jointed.names.json")   # its wishbones, joints and all
	if FileAccess.file_exists(names_file):
		names = JSON.parse_string(FileAccess.get_file_as_string(names_file))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _on_destroyed(uid: int, type: String, at: Vector3, _props: Dictionary) -> void:
	var who := "?"
	for n in uids:
		if int(uids[n]) == uid:
			who = n
	var local := chassis.global_transform.affine_inverse() * at if is_instance_valid(chassis) else at
	print("FANCAR: destroyed %s %s (uid %d) at %s in the car's frame, t %.2f" % [type, who, uid, str(local.snapped(Vector3.ONE * 0.01)), clock])


func _body_label(rb: RigidBody3D) -> String:
	if rb == chassis:
		return "CHASSIS"
	var kinds := {}
	for piece in spawner._body_pieces.get(rb, []):
		var u: int = spawner._uid_of(piece)
		var who: String = spawner.record_of(u)["type"]
		for n in uids:
			if int(uids[n]) == u:
				who = n
		kinds[who] = int(kinds.get(who, 0)) + 1
	return "%s(%.0fkg)%s" % [rb.name, rb.mass, str(kinds)]


func _dump_joints() -> void:
	var by_name := {}
	for n in uids:
		by_name[int(uids[n])] = n
	for entry in spawner._joints:
		var u: int = entry["uid"]
		var rec: Dictionary = spawner.record_of(u)
		print("FANCAR: joint %s %s: %s  <->  %s" % [rec["type"], by_name.get(u, str(u)),
				_body_label(spawner._piece_body(entry["a"])), _body_label(spawner._piece_body(entry["b"]))])


## Each fan's push as the game works it out, along the car's up (+ lifts).
func _fan_report() -> void:
	var logic_node := main.get_node("Logic")
	var line := "FANCAR: fans t %.2f" % clock
	for prop in logic_node._props:
		var uid: int = prop["uid"]
		var fb: Array = spawner.part_frame(uid)
		if fb.is_empty():
			continue
		var frame: Transform3D = fb[0]
		var body: RigidBody3D = fb[1]
		var axis := frame.basis.y.normalized()
		var spin := body.angular_velocity.dot(axis)
		var advance: float = prop["advance"]
		var pitch_link: Dictionary = prop["pitch_link"]
		var degrees := 0.0
		if not pitch_link.is_empty():
			degrees = spawner.read_output(int(pitch_link.get("uid", 0)), str(pitch_link.get("output", "")), 0.0)
			advance = 0.75 * float(prop["radius"]) * tan(deg_to_rad(clampf(degrees, -89.0, 89.0)))
		var ps := spin * advance
		var density: float = 1.225 * exp(-maxf(Origin.to_map(frame.origin).y + 901.0, 0.0) / 8500.0)
		var thrust: float = density * PI * float(prop["radius"]) ** 2 * float(prop["factor"]) * ps * absf(ps)
		line += " | spin %.0f rad/s pitch %.1f rho %.3f push %.0f N (up %.2f)" % [spin, degrees, density, thrust,
				axis.dot(chassis.global_transform.basis.y.normalized())]
	print(line)


## The weapons, parked on a straight: a blimp ahead; the pods up (LB); then
## the guns (X), one missile (B), or the barrage (D-pad up).
func _weapons(which: String, delta: float) -> bool:
	# The camera (the crosshair) looks straight along the nose, as a driver's would.
	load("res://scripts/combat.gd").aim_at_middle = true
	var player: Node = main.get_node("Player")
	var d := _nose()
	player.yaw = atan2(-d.x, -d.z)
	player.pitch = atan2(d.y, Vector2(d.x, d.z).length()) + deg_to_rad(float(marks.get("look_up", 0.0)))
	if clock < 0.5:
		return false
	if not marks.has("blimp"):
		match which:
			"guns":
				marks["blimp"] = _blimp_ahead(350.0, 30.0)
				marks["look_up"] = 4.0
			"missile":
				marks["blimp"] = _blimp_ahead(1200.0, 60.0, 40.0)
			"barrage":
				marks["blimp"] = _blimp_ahead(1400.0, 70.0)
		marks["full"] = _blimp_health(int(marks["blimp"]))
		print("FANCAR: a blimp up ahead, %.0f HP" % float(marks["full"]))
	var id := int(marks["blimp"])
	if int(clock * 2.0) != int((clock - delta) * 2.0):
		print("FANCAR: weapons t %.1f blimp %.0f HP | pods up %d armed %d lock %d | missiles %d/%d" % [clock, _blimp_health(id),
				int(_out("g_pods_up", "result")), int(_out("g_armed", "result")), int(_out("g_locked", "result")),
				_loaded("mrack_", 4), _loaded("vrack_", 8)])
	if OS.get_environment("FANCAR_ORD") != "" and int(clock * 4.0) != int((clock - delta) * 4.0):
		var line := "FANCAR: ordnance t %.2f" % clock
		var fwd := Vector3(_nose().x, 0.0, _nose().z).normalized()
		for body in spawner.all_bodies():
			var rb := body as RigidBody3D
			if not spawner.is_ordnance(rb):
				continue
			var rel := rb.global_position - chassis.global_position
			line += " | %.0f ahead %.0f up %.0f m/s" % [rel.dot(fwd), rel.y, rb.linear_velocity.length()]
		print(line)
		print("FANCAR: vseek_0 %s" % str(spawner.outputs_of(int(uids.get("vseek_0", 0)))))
	if which != "barrage":
		if clock < 1.1:
			Gamepad.fake = {"LB / L1": 1.0}
			return false
		Gamepad.fake = {}
		if clock < 2.5:
			return false
		if not marks.has("up"):
			marks["up"] = true
			_check(_out("g_pods_up", "result") == 1.0, "LB: the pods rise")
	match which:
		"guns":
			if clock < 6.5:
				Gamepad.fake = {"X / Square": 1.0}
				if int(clock * 2.0) != int((clock - delta) * 2.0):
					var cam: Camera3D = main.get_viewport().get_camera_3d()
					print("FANCAR: gun_0 %s | guns gate %.0f | camera %s looking %s" % [str(spawner.outputs_of(int(uids.get("gun_0", 0)))),
							_out("g_guns", "result"), cam.name if cam else "none",
							str((-cam.global_transform.basis.z).snapped(Vector3.ONE * 0.01)) if cam else ""])
				return false
			Gamepad.fake = {}
			var left := _blimp_health(id)
			_check(left < float(marks["full"]), "X: the four guns lock on and hit it (%.0f of %.0f HP left)" % [left, float(marks["full"])])
			return true
		"missile":
			# Two presses: the inner missile on the left, then the outer one.
			if clock < 2.6 or (clock >= 3.0 and clock < 3.1):
				Gamepad.fake = {"B / Circle": 1.0}
				return false
			Gamepad.fake = {}
			if clock < 3.3:
				return false
			if not marks.has("fired"):
				marks["fired"] = true
				_check(_loaded("mrack_", 4) == 2, "B, B: a missile a press (%d left)" % _loaded("mrack_", 4))
			if clock < 14.0 and _blimp_health(id) >= float(marks["full"]):
				return false
			var left2 := _blimp_health(id)
			_check(left2 < float(marks["full"]), "and they hit the blimp (%.0f of %.0f HP left, %.1f s)" % [left2, float(marks["full"]), clock - 2.5])
			return true
		"barrage":
			if clock < 2.0:
				return false
			if not marks.has("locked"):
				marks["locked"] = true
				_check(_out("g_locked", "result") == 1.0, "the dash seeker locks the blimp")
			if clock < 2.1:
				Gamepad.fake = {"D-pad up": 1.0}
				return false
			Gamepad.fake = {}
			if clock < 3.5:
				return false
			if not marks.has("gone"):
				marks["gone"] = true
				_check(_loaded("vrack_", 8) == 0, "D-pad up: all eight go (%d left)" % _loaded("vrack_", 8))
				_check(chassis.linear_velocity.length() < 1.0 and spawner.all_bodies().size() >= spawned_bodies - 3,
						"and the car shrugs it off")
			if clock < 18.0 and _blimp_health(id) > 0.0:
				return false
			var left3 := _blimp_health(id)
			_check(left3 < float(marks["full"]) * 0.5, "they climb, turn and hit it (%.0f of %.0f HP left, %.1f s)" % [
					left3, float(marks["full"]), clock - 2.0])
			return true
	return true


func _loaded(prefix: String, n: int) -> int:
	var count := 0
	for i in n:
		count += int(_out(prefix + str(i), "loaded"))
	return count


func _check(ok: bool, text: String) -> void:
	print("FANCAR: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _process(delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
	if frame == 5:
		main.get_node("Menus").start_game()
		Traffic.enabled = false
	if frame == 8:
		highways = main.get_node("Terrain").highways
		var save_name := "_fancar_test_%d" % OS.get_process_id()   # two runs at once mustn't load each other's build
		DirAccess.copy_absolute(ProjectSettings.globalize_path(file), SaveManager.path_for(save_name))
		var result: Dictionary = SaveManager.load_build(grid, save_name)
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("FANCAR: loaded ", result)
		_map_uids()
		main.get_node("BuildController").toggle_spawn()
		chassis = spawner.heaviest_body()
		print("FANCAR: %d bodies" % spawner.all_bodies().size())
		spawned_bodies = spawner.all_bodies().size()   # 23 jointed, 5 on wheel blocks (Build 84)
		for item in spawner.all_bodies():
			var body := item as RigidBody3D
			var kinds := {}
			for piece in spawner._body_pieces.get(body, []):
				var rec: Dictionary = spawner.record_of(spawner._uid_of(piece))
				kinds[rec.get("type", "?")] = int(kinds.get(rec.get("type", "?"), 0)) + 1
			print("FANCAR:   body %.0f kg at %s %s" % [body.mass, str(Origin.to_map(body.global_position).snapped(Vector3.ONE * 0.01)), str(kinds)])
		print("FANCAR: seated ", main.get_node("BuildController").sit_in(spawner))
		spawner.part_destroyed.connect(_on_destroyed)
		if OS.get_environment("FANCAR_JOINTS") != "":
			_dump_joints()
		main.get_node("Player").damage_enabled = false
		var weather: Node = main.get_node("Weather")
		weather.wind_override = 0.0
		weather.gust = 0.0
	if frame <= 12:
		return false
	if not is_instance_valid(chassis):
		print("FANCAR: the car is gone")
		return true
	if mode == "":
		if modes.is_empty():
			print("FANCAR: %d failures" % failures)
			return true
		mode = modes.pop_front()
		stage = 0
		clock = 0.0
		marks.clear()
		worst_tilt = 0.0
		worst_hop = 0.0
		_begin(mode)
	clock += delta
	_watch()
	if FailureLog.instance != null:
		var entries: Array = FailureLog.instance._entries
		while logged < entries.size():
			print("FANCAR: failure log: ", entries[logged]["text"])
			logged += 1
	if _run(mode, delta):
		Gamepad.fake = {}
		mode = ""
	return false


func _map_uids() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
	var parts: Array = data["parts"]
	var by_place := {}
	for uid in grid.all_uids():
		var record: Dictionary = grid.get_part(uid)
		by_place["%s %s" % [record["type"], str(record["pos"])]] = uid
	for name in names:
		var entry: Dictionary = parts[int(names[name])]
		var p: Array = entry["pos"]
		var pos := Vector3i(roundi(float(p[0]) * 200.0), roundi(float(p[1]) * 200.0), roundi(float(p[2]) * 200.0))
		var uid := int(by_place.get("%s %s" % [entry["type"], str(pos)], 0))
		if uid != 0:
			uids[name] = uid


func _out(name: String, key: String) -> float:
	if not uids.has(name):
		return 0.0
	return float(spawner.outputs_of(int(uids[name])).get(key, 0.0))


# --- Where the car is ----------------------------------------------------------------

func _nose() -> Vector3:
	return chassis.global_transform.basis.x.normalized()     # the build's +X


func _speed() -> float:
	return chassis.linear_velocity.dot(_nose())


func _here() -> Vector3:
	return Origin.to_map(chassis.global_position)


func _watch() -> void:
	var up := chassis.global_transform.basis.y.normalized()
	var tilt := rad_to_deg(acos(clampf(up.dot(Vector3.UP), -1.0, 1.0)))
	if tilt > 4.0 and int(marks.get("tilt_prints", 0)) < 8 and OS.get_environment("FANCAR_TRACE") != "":
		marks["tilt_prints"] = int(marks.get("tilt_prints", 0)) + 1
		print("FANCAR: tilt %.1f at t %.2f, %.1f m/s: %s" % [tilt, clock, _speed(), _line()])
	worst_tilt = maxf(worst_tilt, tilt)


func _line() -> String:
	var v := chassis.linear_velocity
	return "t %5.2f | %6.1f km/h (%5.1f m/s) side %5.1f up %5.2f | yaw rate %6.1f deg/s pitch %5.2f roll %5.2f | drive %.2f brake %.2f steer %.1f servo %.1f | travel cm FL %5.1f FR %5.1f RL %5.1f RR %5.1f | force kN %5.1f %5.1f %5.1f %5.1f | h %.3f" % [
		clock, _speed() * 3.6, _speed(), v.dot(chassis.global_transform.basis.z.normalized()), v.y,
		rad_to_deg(chassis.angular_velocity.y), rad_to_deg(asin(clampf(_nose().y, -1, 1))),
		rad_to_deg(asin(clampf(chassis.global_transform.basis.z.normalized().y, -1, 1))),
		_out("g_drive", "result"), _out("g_braking", "result"),
		_out("g_steer", "result"), _out("steer_FL", "angle"),
		_out("travel_FL", "result") * 100.0, _out("travel_FR", "result") * 100.0,
		_out("travel_RL", "result") * 100.0, _out("travel_RR", "result") * 100.0,
		_out("force_FL", "result") / 1000.0, _out("force_FR", "result") / 1000.0,
		_out("force_RL", "result") / 1000.0, _out("force_RR", "result") / 1000.0, _here().y] + (" | fan %.0f N pitch %.1f rpm %.0f/%.0f ground %.2f lift %d" % [
		_out("g_per_fan", "result"), _out("g_fan_pitch", "result"), _out("fanmotor_L", "shaft_speed"),
		_out("fanmotor_R", "shaft_speed"), _out("g_height", "result"), int(_out("g_lifting", "result"))]) + _toe() + (_joint_errors() if OS.get_environment("FANCAR_JERR") != "" else "")


## How far each joint has pulled apart: its pivot as each body sees it
## (cm), and, for turning joints, the angle between the two bodies' axes.
var _joint_rest := {}
func _joint_errors() -> String:
	var by_name := {}
	for n in uids:
		by_name[int(uids[n])] = n
	var worst := []
	for entry in spawner._joints:
		var node: Joint3D = entry["node"]
		if not is_instance_valid(node):
			continue
		var a_body: RigidBody3D = spawner._piece_body(entry["a"])
		var b_body: RigidBody3D = spawner._piece_body(entry["b"])
		if a_body == null or b_body == null:
			continue
		var key := node.get_instance_id()
		var local_a: Transform3D = entry["local"]
		if not _joint_rest.has(key):
			_joint_rest[key] = b_body.global_transform.affine_inverse() * (a_body.global_transform * local_a)
		var local_b: Transform3D = _joint_rest[key]
		var fa: Transform3D = a_body.global_transform * local_a
		var fb: Transform3D = b_body.global_transform * local_b
		var gap: float = fa.origin.distance_to(fb.origin) * 100.0
		var tilt := 0.0
		if node is HingeJoint3D:
			tilt = rad_to_deg(fa.basis.z.normalized().angle_to(fb.basis.z.normalized()))
		var rec: Dictionary = spawner.record_of(int(entry["uid"]))
		var focus := OS.get_environment("FANCAR_JFOCUS")
		if focus != "":
			# The bodies' turn against each other since the start, about the
			# joint's own X, Y, Z (degrees).
			var rkey := -key
			var rel := a_body.global_transform.basis.orthonormalized().inverse() * b_body.global_transform.basis.orthonormalized()
			if not _joint_rest.has(rkey):
				_joint_rest[rkey] = rel
			var turned: Basis = rel * (_joint_rest[rkey] as Basis).inverse()
			var q := turned.get_rotation_quaternion()
			var v := q.get_axis() * q.get_angle() if q.get_angle() > 1e-6 else Vector3.ZERO
			var in_joint: Vector3 = local_a.basis.orthonormalized().inverse() * v
			var label: String = by_name.get(int(entry["uid"]), str(entry["uid"]))
			if label.ends_with(focus) or (str(rec["type"]) == "ball_joint" and int(entry["uid"]) in _focus_balls(focus)):
				worst.append([1000.0, "%s %s rot(%.1f %.1f %.1f) gap %.2fcm" % [rec["type"], label,
						rad_to_deg(in_joint.x), rad_to_deg(in_joint.y), rad_to_deg(in_joint.z), gap]])
			continue
		worst.append([gap + tilt, "%s %s %.1fcm %.1fdeg" % [rec["type"], by_name.get(int(entry["uid"]), str(entry["uid"])), gap, tilt]])
	worst.sort_custom(func(x, y): return x[0] > y[0])
	var line := " | worst joints:"
	for i in mini(4 if OS.get_environment("FANCAR_JFOCUS") == "" else 9, worst.size()):
		line += " " + str(worst[i][1]) + ";"
	return line


func _focus_balls(focus: String) -> Array:
	# Ball joints sharing a body with the corner's hinge or spring motor.
	var out := []
	var hinge_uid := int(uids.get("hinge_" + focus, 0))
	var spring_uid := int(uids.get("spring_" + focus, 0))
	for entry in spawner._joints:
		var rec: Dictionary = spawner.record_of(int(entry["uid"]))
		if str(rec["type"]) != "ball_joint":
			continue
		for body in [spawner._piece_body(entry["a"]), spawner._piece_body(entry["b"])]:
			for piece in spawner._body_pieces.get(body, []):
				var u: int = spawner._uid_of(piece)
				if u == hinge_uid or u == spring_uid:
					out.append(int(entry["uid"]))
	return out


## Each corner's upright, turned about the car's up from how it was built
## (steer and toe, degrees, + to the left).
var _upright_rest := {}
func _toe() -> String:
	var line := " | toe"
	for corner in ["FL", "FR", "RL", "RR"]:
		var uid := int(uids.get("hub_" + corner, 0))
		var found: RigidBody3D = null
		for body in spawner.all_bodies():
			var rb := body as RigidBody3D
			var has_hub := false
			var has_wheel := false
			for piece in spawner._body_pieces.get(rb, []):
				var u: int = spawner._uid_of(piece)
				if u == uid:
					has_hub = true
				if spawner.record_of(u)["type"] == "wheel":
					has_wheel = true
			if has_hub and not has_wheel:
				found = rb
		if found == null:
			line += " %s --" % corner
			continue
		var rel := chassis.global_transform.basis.orthonormalized().inverse() * found.global_transform.basis.orthonormalized()
		if not _upright_rest.has(corner):
			_upright_rest[corner] = rel
		var turned: Basis = rel * (_upright_rest[corner] as Basis).inverse()
		line += " %s %5.2f" % [corner, rad_to_deg(turned.get_euler().y)]
	return line


## Puts the car on a highway at `distance` metres along it, in the inside
## (way +1) lane, facing along it, moving at `speed`.
func _place_on(road_index: int, distance: float, speed: float, lane := 1) -> void:
	var road: Dictionary = highways.roads[road_index]
	highways.build_near(Highways.sample(road, distance)[0], 1500.0)
	var picked: Array = Highways.sample(road, distance)
	var right: Vector3 = picked[2]
	var along: Vector3 = picked[1]
	var spot: Vector3 = (picked[0] as Vector3) + right * highways.lane_offset(lane)
	_teleport(spot, along, speed)


func _teleport(map_spot: Vector3, along: Vector3, speed: float) -> void:
	# The car's lowest point (the tyres' bottoms) onto the road, a little above.
	var low := INF
	for body in spawner.all_bodies():
		for piece in spawner._body_pieces.get(body, []):
			var rec: Dictionary = spawner.record_of(spawner._uid_of(piece))
			if rec.get("type", "") == "wheel":
				low = minf(low, (body as RigidBody3D).global_position.y)
			elif rec.get("type", "") == "wheel_block":
				low = minf(low, (spawner.part_place(spawner._uid_of(piece))[0] as Vector3).y)   # its wheel's centre
	var drop := chassis.global_position.y - low   # tyre centres below the chassis' origin
	var basis := Basis(along, Vector3.UP, along.cross(Vector3.UP).normalized())
	# The build's +X is its nose: x = along, y = up, z = along x up (its right).
	var now := Transform3D(chassis.global_transform.basis, chassis.global_position)
	var want := Transform3D(basis, Origin.to_world(map_spot + Vector3(0.0, drop + 0.36, 0.0)))
	spawner.teleport(want * now.affine_inverse())
	for body in spawner.all_bodies():
		var rb := body as RigidBody3D
		var near_car := rb.global_position.distance_to(chassis.global_position) < 6.0
		rb.linear_velocity = along * speed if near_car else Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO
	main.get_node("Player").global_position = chassis.global_position
	start_at = _here()


## The loop's longest stretch that is nearly straight and level: [distance
## along it, its length].
func _straight() -> Array:
	var road: Dictionary = highways.roads[0]
	var points: PackedVector3Array = road["points"]
	var step: float = road["step"]
	var best := 0
	var best_len := 0
	var run := 0
	var n := points.size()
	for i in range(1, n - 1):
		var u := Vector2(points[i].x - points[i - 1].x, points[i].z - points[i - 1].z)
		var w := Vector2(points[i + 1].x - points[i].x, points[i + 1].z - points[i].z)
		var flat := absf(points[i + 1].y - points[i].y) / step < 0.02 and absf(u.angle_to(w)) < 0.004 \
				and not (road["bridge"] as PackedByteArray)[i]
		run = run + 1 if flat else 0
		if run > best_len:
			best_len = run
			best = i - run + 1
	return [float(best) * step, float(best_len) * step]


# --- The runs ---------------------------------------------------------------------------

func _begin(which: String) -> void:
	print("FANCAR: --- %s ---" % which)
	Gamepad.fake = {}
	match which:
		"cruise":
			for key in OS.get_environment("FANCAR_REMOVE").split(",", false):
				if uids.has(key):
					spawner.destroy_part(int(uids[key]))
			_place_on(0, float(_straight()[0]) + 100.0, float(OS.get_environment("FANCAR_CRUISE")), 1)
		"pad":
			start_at = _here()
		"launch", "top":
			var straight := _straight()
			print("FANCAR: the loop's longest straight: %.1f km" % (float(straight[1]) / 1000.0))
			_place_on(0, float(straight[0]) + 50.0, 0.0)
		"corner":
			_place_on(0, float(_straight()[0]) + 400.0, 35.0, 1)
		"brake":
			_place_on(0, float(_straight()[0]) + 200.0, 80.0)
		"drift":
			# On the pad: room to slide.
			_teleport(Vector3(8.0, 0.0, 110.0), Vector3(1.0, 0.0, 0.0), 22.0)
		"reverse":
			_place_on(0, float(_straight()[0]) + 800.0, 0.0, 2)
		"bridge":
			_place_on(1, 30.0, 0.0, 1)
		"hover":
			start_at = _here()
		"fly", "guns", "missile", "barrage":
			_quiet_enemies()
			_place_on(0, float(_straight()[0]) + 300.0, 0.0)
			start_at = _here()


func _quiet_enemies() -> void:
	load("res://scripts/enemy_fire.gd").enabled = false
	for node_name in ["EnemyJets", "GroundTargets"]:
		if main.has_node(node_name):
			var n: Node = main.get_node(node_name)
			n._waiting = 1.0e9
			n.clear()
	var blimps: Node = main.get_node("Blimps")
	blimps.clear()
	blimps._waiting = 1.0e9


## Puts a blimp up ahead of the car, `ahead` metres along its nose and
## `up` over the road, flying the same way. Returns its id.
func _blimp_ahead(ahead: float, up: float, across := 0.0) -> int:
	var here := _here()
	var fwd := Vector3(_nose().x, 0.0, _nose().z).normalized()
	var right := fwd.cross(Vector3.UP)
	var h := atan2(fwd.x, -fwd.z)
	return main.get_node("Blimps").add_blimp("blimp", here + fwd * ahead + right * across + Vector3(0, up, 0), h)


func _blimp_health(id: int) -> float:
	var t: Dictionary = main.get_node("Blimps").air_target(id)
	return float(t.get("health", 0.0)) if not t.is_empty() else 0.0


func _tilt() -> float:
	return rad_to_deg(chassis.global_transform.basis.y.normalized().angle_to(Vector3.UP))


func _hover_line() -> String:
	return "FANCAR: hover t %.2f height %.2f v_up %.2f want %.2f | fan %.0f N pitch %.1f | pitch %.1f roll %.1f yaw %.1f/s | v %.1f side %.1f | lift %d" % [
			clock, _out("g_height", "result"), chassis.linear_velocity.y, _out("g_v_want", "result"),
			_out("g_per_fan", "result"), _out("g_fan_pitch", "result"),
			rad_to_deg(asin(clampf(_nose().y, -1, 1))), rad_to_deg(asin(clampf(chassis.global_transform.basis.z.normalized().y, -1, 1))),
			-rad_to_deg(chassis.angular_velocity.y), _speed(),
			chassis.linear_velocity.dot(chassis.global_transform.basis.z.normalized()), int(_out("g_lifting", "result"))]


func _run(which: String, delta: float) -> bool:
	if int(clock * 4.0) != int((clock - delta) * 4.0):
		print("FANCAR: ", _line())
	var win := OS.get_environment("FANCAR_WINDOW").split(",")
	if win.size() == 2 and clock >= float(win[0]) and clock < float(win[1]):
		print("FANCAR: w %.4f v %.1f yaw %6.1f servo FL %6.2f FR %6.2f | hub rpm FL %7.1f RL %7.1f | tr %5.2f %5.2f %5.2f %5.2f F %5.1f %5.1f %5.1f %5.1f%s" % [clock,
				_speed(), rad_to_deg(chassis.angular_velocity.y), _out("steer_FL", "angle"), _out("steer_FR", "angle"),
				_out("hub_FL", "shaft_speed"), _out("hub_RL", "shaft_speed"),
				_out("travel_FL", "result") * 100.0, _out("travel_FR", "result") * 100.0,
				_out("travel_RL", "result") * 100.0, _out("travel_RR", "result") * 100.0,
				_out("force_FL", "result") / 1000.0, _out("force_FR", "result") / 1000.0,
				_out("force_RL", "result") / 1000.0, _out("force_RR", "result") / 1000.0, _toe()])
	match which:
		"cruise":
			var want := float(OS.get_environment("FANCAR_CRUISE"))
			Gamepad.fake = {RT: 0.0 if OS.get_environment("FANCAR_COAST") != "" else clampf((want - _speed()) * 0.3 + 0.15, 0.0, 1.0),
					LX: _keep_lane(0, 1)}
			if int(clock * 240.0) % 120 == 0:
				_wheel_trace()
			return clock > 12.0
		"pad":
			if OS.get_environment("FANCAR_HOP") != "" and not marks.has("hopped") and clock > 0.5:
				marks["hopped"] = true
				chassis.apply_central_impulse(Vector3.UP * chassis.mass * float(OS.get_environment("FANCAR_HOP")))
				print("FANCAR: hop!")
			if OS.get_environment("FANCAR_TICKS") != "" and clock < float(OS.get_environment("FANCAR_TICKS")):
				var tl := "FANCAR: tick %.4f h %.4f |" % [clock, _here().y]
				for c in ["FL", "FR", "RL", "RR"]:
					tl += " %s tr %6.2f rate %6.3f F %6.0f tq %6.3f |" % [c, _out("travel_" + c, "result") * 100.0,
							_out("rate_" + c, "result"), _out("force_" + c, "result"), _out("torque_" + c, "result")]
				print(tl)
			if OS.get_environment("FANCAR_TRACE") != "" and int(clock * 240.0) % 24 == 0:
				var line := "FANCAR: idle t %.3f pitch %.2f |" % [clock, rad_to_deg(asin(clampf(_nose().y, -1, 1)))]
				for body in spawner.all_bodies():
					var rb := body as RigidBody3D
					line += " %.0fkg y %.3f" % [rb.mass, Origin.to_map(rb.global_position).y]
				print(line)
			if OS.get_environment("FANCAR_TRACE") != "" and int(clock * 240.0) % 48 == 0 and clock < 2.0:
				_wheel_trace()
			if OS.get_environment("FANCAR_FANS") != "" and int(clock * 4.0) != int((clock - delta) * 4.0):
				_fan_report()
			if clock < 2.0:
				return false
			if clock < 3.2:
				Gamepad.fake = {RT: 0.5}
				return false
			if not marks.has("rolled"):
				marks["rolled"] = _here().distance_to(start_at)
				_check(float(marks["rolled"]) > 5.0, "half gas for 1.2 s on the pad: rolled %.1f m at %.0f km/h" % [float(marks["rolled"]), _speed() * 3.6])
			if not marks.has("stopped"):
				Gamepad.fake = {LT: 1.0}
				if OS.get_environment("FANCAR_TRACE") != "":
					var line := "FANCAR: trace t %.3f v %.2f vy %.2f pitch %.1f roll %.1f |" % [clock, _speed(), chassis.linear_velocity.y,
							rad_to_deg(asin(clampf(_nose().y, -1, 1))), rad_to_deg(asin(clampf(chassis.global_transform.basis.z.normalized().y, -1, 1)))]
					for body in spawner.all_bodies():
						var rb := body as RigidBody3D
						var kinds := []
						for piece in spawner._body_pieces.get(rb, []):
							kinds.append(spawner.record_of(spawner._uid_of(piece))["type"])
						if kinds.has("wheel"):
							line += " w %.1f y %.3f" % [rb.angular_velocity.length() * signf(rb.angular_velocity.z) * -1.0, Origin.to_map(rb.global_position).y]
					print(line)
				if _speed() < 0.2:
					marks["stopped"] = clock - 3.2
				elif clock > 7.2:
					marks["stopped"] = INF
				return false
			Gamepad.fake = {}
			if clock < float(marks["stopped"]) + 7.0:
				return false
			_check(float(marks["stopped"]) < 2.5, "LT: stopped in %.2f s" % float(marks["stopped"]))
			_check(absf(_speed()) < 0.3, "and stays stopped (%.2f m/s)" % _speed())
			_check(worst_tilt < 4.0, "level on the pad (tilted %.1f deg at most)" % worst_tilt)
			return true
		"launch":
			Gamepad.fake = {RT: 1.0, LX: _keep_lane(0, 1)} if clock > 1.0 else {}
			if OS.get_environment("FANCAR_TRACE") != "" and int(clock * 240.0) % 12 == 0:
				_wheel_trace()
			if clock > 1.0 and not marks.has("100") and _speed() >= 100.0 / 3.6:
				marks["100"] = clock - 1.0
			if clock > 1.0 and not marks.has("200") and _speed() >= 200.0 / 3.6:
				marks["200"] = clock - 1.0
			if marks.has("200") or clock > 25.0:
				_check(marks.has("100") and float(marks["100"]) < 4.5, "0-100 km/h in %.2f s" % float(marks.get("100", -1.0)))
				_check(marks.has("200") and float(marks["200"]) < 12.0, "0-200 km/h in %.2f s" % float(marks.get("200", -1.0)))
				_check(worst_tilt < 6.0, "stays flat (tilted %.1f deg at most)" % worst_tilt)
				return true
			return false
		"top":
			Gamepad.fake = {RT: 1.0, LX: 0.0 if OS.get_environment("FANCAR_NOSTEER") != "" else _keep_lane(0, 1)}
			if OS.get_environment("FANCAR_LANE") != "" and int(clock * 4.0) != int((clock - delta) * 4.0):
				var road0: Dictionary = highways.roads[0]
				var near0: Array = Highways.nearest(road0, Vector2(_here().x, _here().z))
				var p0: Array = Highways.sample(road0, float(near0[0]))
				var off := (_here() - (p0[0] as Vector3)).dot(p0[2] as Vector3)
				var heading := rad_to_deg(Vector2((p0[1] as Vector3).x, (p0[1] as Vector3).z).angle_to(Vector2(_nose().x, _nose().z)))
				var vv := chassis.linear_velocity
				var slip_now := rad_to_deg(atan2(vv.dot(chassis.global_transform.basis.z.normalized()), maxf(absf(_speed()), 0.1)))
				var knuckles := ""
				var up := chassis.global_transform.basis.y.normalized()
				for body in spawner.all_bodies():
					var rb := body as RigidBody3D
					if (rb.mass > 80.0 and rb.mass < 95.0):
						var bx := rb.global_transform.basis.x.normalized()
						var cz := chassis.global_transform.basis.z.normalized()
						var yaw_k := rad_to_deg(atan2(bx.dot(cz), bx.dot(_nose())))
						var pitch_k := rad_to_deg(asin(clampf(bx.dot(up), -1.0, 1.0)))
						knuckles += " %.0f: yaw %.3f pitch %.2f |" % [rb.mass, yaw_k, pitch_k]
				print("FANCAR: knuckles" + knuckles)
				print("FANCAR: lane t %.2f v %.1f off %.2f heading %.2f slip %.2f servos %.3f/%.3f stick %.3f steer %.3f yaw %.2f" % [clock, _speed(), off, heading,
						slip_now, _out("steer_FL", "angle"), _out("steer_FR", "angle"),
						float(Gamepad.fake.get(LX, 0.0)), _out("g_steer", "result"), rad_to_deg(chassis.angular_velocity.y)])
			for body in spawner.all_bodies():
				var rb := body as RigidBody3D
				if absf(rb.linear_velocity.y - chassis.linear_velocity.y) > 1.5 and not marks.has("kick"):
					marks["kick"] = true
					var near: Array = Highways.nearest(highways.roads[0], Vector2(_here().x, _here().z))
					var at := Origin.to_map(rb.global_position)
					var near_b: Array = Highways.nearest(highways.roads[0], Vector2(at.x, at.z))
					print("FANCAR: kick at t %.2f: body %.0f kg at %s, %.2f m along (%.2f off the middle); car %.2f along, start %.2f" % [
							clock, rb.mass, str(at), float(near_b[0]), float(near_b[1]), float(near[0]), float(_straight()[0])])
			if OS.get_environment("FANCAR_TRACE") != "" and clock > float(OS.get_environment("FANCAR_FROM")) and int(clock * 240.0) % 24 == 0:
				_wheel_trace()
			var road: Dictionary = highways.roads[0]
			var travelled := _here().distance_to(start_at)
			if int(clock * 60.0) % 120 == 0:
				highways.build_near(_here(), 1500.0)
				main.get_node("Player").global_position = chassis.global_position
			marks["top"] = maxf(float(marks.get("top", 0.0)), _speed())
			var history: Array = marks.get("history", [])
			if int(clock * 4.0) != int((clock - delta) * 4.0):
				history.append(_speed())
				marks["history"] = history
			var settled := history.size() > 40 and _speed() - float(history[history.size() - 21]) < 1.0
			if settled or clock > 90.0 or travelled > Highways.length_of(road) * 0.5:
				var kmh := float(marks["top"]) * 3.6
				_check(kmh > 280.0 and kmh < 380.0, "top speed %.0f km/h (%.1f m/s) after %.0f s, %.1f km" % [
						kmh, float(marks["top"]), clock, travelled / 1000.0])
				_check(worst_tilt < 6.0, "stays flat at speed (tilted %.1f deg at most)" % worst_tilt)
				print("FANCAR: suspension at top speed, cm of travel: %.1f %.1f %.1f %.1f" % [
						_out("travel_FL", "result") * 100.0, _out("travel_FR", "result") * 100.0,
						_out("travel_RL", "result") * 100.0, _out("travel_RR", "result") * 100.0])
				return true
			return false
		"corner":
			# Lane changes at about 35 m/s: the stick swung one way, then the
			# other, a second each, then straight; how hard it corners and
			# that it settles.
			var lean := 0.0
			if clock > 0.5 and clock < 1.1:
				lean = 0.6
			elif clock >= 1.1 and clock < 2.3:
				lean = -0.6
			elif clock >= 2.3 and clock < 2.9:
				lean = 0.6
			Gamepad.fake = {RT: 0.3, LX: lean if clock < 2.9 else _keep_lane(0, 1)}
			# Sideways acceleration, from the change in velocity across the car.
			var across := chassis.global_transform.basis.z.normalized()
			var was: Vector3 = marks.get("was_v", chassis.linear_velocity)
			var lateral := absf((chassis.linear_velocity - was).dot(across)) / maxf(delta, 0.001) / 9.81
			marks["was_v"] = chassis.linear_velocity
			if clock > 0.6:
				var smooth := float(marks.get("lat", 0.0)) * 0.9 + lateral * 0.1
				marks["lat"] = smooth
				marks["g"] = maxf(float(marks.get("g", 0.0)), smooth)
			var v := chassis.linear_velocity
			var slip := rad_to_deg(absf(atan2(v.dot(chassis.global_transform.basis.z.normalized()), maxf(absf(_speed()), 0.1))))
			marks["slip"] = maxf(float(marks.get("slip", 0.0)), slip)
			if OS.get_environment("FANCAR_TRACE") != "" and int(clock * 240.0) % 24 == 0:
				var near: Array = Highways.nearest(highways.roads[0], Vector2(_here().x, _here().z))
				print("FANCAR: corner t %.2f off %.1f slip %.1f v %.1f yaw %.1f steer %.1f roll %.1f" % [clock, float(near[1]), slip, _speed(),
						rad_to_deg(chassis.angular_velocity.y), _out("g_steer", "result"),
						rad_to_deg(asin(clampf(chassis.global_transform.basis.z.normalized().y, -1, 1)))])
			if clock > 7.0:
				_check(float(marks["g"]) > 0.5 and float(marks["g"]) < 2.0, "lane changes at %.0f km/h: up to %.2f g" % [_speed() * 3.6, float(marks["g"])])
				_check(float(marks["slip"]) < 12.0, "without sliding (%.1f deg of slip at most)" % float(marks["slip"]))
				_check(absf(rad_to_deg(chassis.angular_velocity.y)) < 5.0, "settled after (yaw rate %.1f deg/s)" % rad_to_deg(chassis.angular_velocity.y))
				_check(worst_tilt < 8.0, "rolls %.1f deg at most" % worst_tilt)
				return true
			return false
		"brake":
			if clock < 0.5:
				Gamepad.fake = {RT: 0.7, LX: _keep_lane(0, 1)}
				return false
			Gamepad.fake = {LT: 1.0, LX: _keep_lane(0, 1)}
			if OS.get_environment("FANCAR_TRACE") != "" and int(clock * 240.0) % (6 if clock > 0.9 and clock < 1.8 else 24) == 0:
				var road0: Dictionary = highways.roads[0]
				var near0: Array = Highways.nearest(road0, Vector2(_here().x, _here().z))
				var p0: Array = Highways.sample(road0, float(near0[0]))
				var off := (_here() - (p0[0] as Vector3)).dot(p0[2] as Vector3)
				print("FANCAR: brake t %.3f v %.1f vy %.2f off %.2f pitch %.1f roll %.1f yaw %.1f travel cm %.1f %.1f %.1f %.1f" % [clock, _speed(),
						chassis.linear_velocity.y, off,
						rad_to_deg(asin(clampf(_nose().y, -1, 1))), rad_to_deg(asin(clampf(chassis.global_transform.basis.z.normalized().y, -1, 1))),
						rad_to_deg(chassis.angular_velocity.y),
						_out("travel_FL", "result") * 100.0, _out("travel_FR", "result") * 100.0,
						_out("travel_RL", "result") * 100.0, _out("travel_RR", "result") * 100.0])
			if _speed() > 3.0:
				marks["worst_yaw"] = maxf(float(marks.get("worst_yaw", 0.0)), absf(rad_to_deg(chassis.angular_velocity.y)))
			if not marks.has("from"):
				marks["from"] = _here()
				marks["v0"] = _speed()
			if _speed() < 0.5 or clock > 15.0:
				var distance := _here().distance_to(marks["from"])
				var v0 := float(marks["v0"])
				_check(distance < v0 * v0 / (2.0 * 0.85 * 9.81), "%.0f to 0 km/h in %.0f m (%.2f g on average)" % [
						v0 * 3.6, distance, v0 * v0 / (2.0 * distance * 9.81)])
				_check(worst_tilt < 6.0, "stays straight and flat (tilted %.1f deg)" % worst_tilt)
				_check(absf(rad_to_deg(chassis.angular_velocity.y)) < 20.0 and float(marks.get("worst_yaw", 0.0)) < 30.0,
						"without twitching (yaw rate up to %.0f deg/s)" % float(marks.get("worst_yaw", 0.0)))
				return true
			return false
		"hover":
			# On the pad: fans up to speed; Y lifts it to its hover height; the
			# stick up climbs; let go, it holds; Y again lets it down.
			if int(clock * 4.0) != int((clock - delta) * 4.0):
				print(_hover_line())
			var y_btn := "Y / Triangle"
			var ly := "Left stick Y (up +)"
			if clock < 2.0:
				Gamepad.fake = {}
				return false
			if clock < 2.1:
				Gamepad.fake = {y_btn: 1.0}
				return false
			if clock < 7.0:
				Gamepad.fake = {}
				marks["hover_tilt"] = maxf(float(marks.get("hover_tilt", 0.0)), _tilt() if clock > 4.0 else 0.0)
				return false
			if not marks.has("held"):
				marks["held"] = _out("g_height", "result")
				marks["drift"] = Vector2(_here().x - start_at.x, _here().z - start_at.z).length()
				_check(float(marks["held"]) > 1.4 and float(marks["held"]) < 2.7,
						"Y: the fans flip and it lifts to %.2f m" % float(marks["held"]))
				_check(float(marks["hover_tilt"]) < 5.0, "and hovers level (tilted %.1f deg at most)" % float(marks["hover_tilt"]))
				_check(float(marks["drift"]) < 3.0, "without wandering (%.1f m from where it took off)" % float(marks["drift"]))
			if clock < 8.5:
				Gamepad.fake = {ly: 1.0}
				return false
			if clock < 11.0:
				Gamepad.fake = {}
				return false
			if not marks.has("climbed"):
				marks["climbed"] = _out("g_height", "result")
				_check(float(marks["climbed"]) > float(marks["held"]) + 4.0,
						"the stick up climbs it (to %.1f m)" % float(marks["climbed"]))
				_check(absf(chassis.linear_velocity.y) < 0.6, "and let go, it holds (%.2f m/s up)" % chassis.linear_velocity.y)
			if clock < 11.1:
				Gamepad.fake = {y_btn: 1.0}
				return false
			Gamepad.fake = {}
			marks["land_v"] = minf(float(marks.get("land_v", 0.0)), chassis.linear_velocity.y)
			if clock < 20.0:
				return false
			_check(_out("g_height", "result") < 0.25 and _out("g_lifting", "result") == 0.0,
					"Y again: it lets itself down onto its wheels (%.2f m)" % _out("g_height", "result"))
			_check(float(marks["land_v"]) > -4.5, "gently (%.1f m/s down at most)" % float(marks["land_v"]))
			_check(spawner.all_bodies().size() >= spawned_bodies - 3, "in one piece (%d bodies of %d)" % [spawner.all_bodies().size(), spawned_bodies])
			return true
		"fly":
			# On a straight: lift, RT forward, the stick turns it, LT stops it,
			# then down.
			if int(clock * 4.0) != int((clock - delta) * 4.0):
				print(_hover_line())
			var y_btn2 := "Y / Triangle"
			if clock < 2.0:
				Gamepad.fake = {}
				return false
			if clock < 2.1:
				Gamepad.fake = {y_btn2: 1.0}
				return false
			if clock < 5.0:
				Gamepad.fake = {}
				return false
			if clock < 10.0:
				Gamepad.fake = {RT: 1.0}
				return false
			if not marks.has("flew"):
				marks["flew"] = _speed()
				_check(_speed() > 12.0, "RT pushes it along in the air (%.1f m/s after 5 s)" % _speed())
				_check(_out("g_height", "result") > 1.0, "and it stays up (%.1f m)" % _out("g_height", "result"))
			if clock < 12.0:
				Gamepad.fake = {LX: 1.0}
				marks["yawed"] = maxf(float(marks.get("yawed", 0.0)), -rad_to_deg(chassis.angular_velocity.y))
				return false
			if not marks.has("turned"):
				marks["turned"] = true
				_check(float(marks["yawed"]) > 30.0, "the stick turns it (%.0f deg/s)" % float(marks["yawed"]))
			if clock < 17.0:
				Gamepad.fake = {LT: 1.0}
				return false
			if not marks.has("stopped"):
				marks["stopped"] = true
				_check(_speed() < 4.0, "LT stops it (%.1f m/s)" % _speed())
				_check(worst_tilt < 12.0, "staying fairly level (tilted %.1f deg at most)" % worst_tilt)
			if clock < 17.1:
				Gamepad.fake = {y_btn2: 1.0}
				return false
			Gamepad.fake = {}
			if clock < 25.0:
				return false
			_check(_out("g_height", "result") < 0.3, "and lands (%.2f m)" % _out("g_height", "result"))
			return true
		"guns", "missile", "barrage":
			return _weapons(which, delta)
		"drift":
			# At 25 m/s: some lock and a short pull on the parking brake, then
			# catch the slide with a little opposite lock and gas.
			var v := chassis.linear_velocity
			var slip := rad_to_deg(atan2(v.dot(chassis.global_transform.basis.z.normalized()), maxf(absf(_speed()), 0.1)))
			if clock < 0.5:
				Gamepad.fake = {RT: 0.4}
			elif clock < 1.1:
				Gamepad.fake = {RT: 0.2, LX: -0.6, RB: 1.0}
			elif clock < 5.0:
				Gamepad.fake = {RT: 0.5, LX: clampf(slip / 30.0, -1.0, 1.0)}
			if clock > 0.5 and clock < 5.0:
				marks["slip"] = maxf(float(marks.get("slip", 0.0)), absf(slip))
			if OS.get_environment("FANCAR_TRACE") != "" and int(clock * 240.0) % 24 == 0:
				print("FANCAR: drift t %.2f slip %.1f v %.1f yaw %.1f steer %.1f" % [clock, slip, _speed(),
						rad_to_deg(chassis.angular_velocity.y), _out("g_steer", "result")])
			if clock >= 5.0:
				_check(float(marks.get("slip", 0.0)) > 8.0 and float(marks.get("slip", 0.0)) < 70.0,
						"RB with some lock: the tail steps out (%.0f deg of slip)" % float(marks.get("slip", 0.0)))
				_check(absf(slip) < 10.0, "and it can be caught (%.0f deg of slip after)" % absf(slip))
				_check(worst_tilt < 15.0, "and it doesn't roll (tilted %.1f deg)" % worst_tilt)
				return true
			return false
		"reverse":
			Gamepad.fake = {LT: 1.0}
			if OS.get_environment("FANCAR_TRACE") != "" and int(clock * 240.0) % 60 == 0:
				var line := "FANCAR: motors sign %d known %s |" % [spawner._turn_sign, str(spawner._turn_sign_known)]
				for turner in spawner.turners():
					for key in ["motor_FL", "motor_FR", "motor_RL", "motor_RR"]:
						if int(uids.get(key, -1)) == int(turner["uid"]):
							line += " %s on %s asked %.1f grip %.0f spin %.1f" % [key, str(turner["motor_on"]), float(turner["asked"]), float(turner["grip"]), float(turner["spin"])]
				print(line)
			if clock > 6.0:
				_check(_speed() < -4.0 and _speed() > -10.0, "LT held at a stop: backing up at %.1f m/s" % _speed())
				_check(_out("g_backing", "result") > 0.5, "the R light is on")
				return true
			return false
		"bridge":
			# Half gas, steering by hand along the bridge road to the loop.
			var road: Dictionary = highways.roads[1]
			var near: Array = Highways.nearest(road, Vector2(_here().x, _here().z))
			var throttle := 0.6 if _speed() < 45.0 else 0.0
			Gamepad.fake = {RT: throttle, LX: _keep_lane(1, 1)}
			if int(clock * 60.0) % 60 == 0:
				highways.build_near(_here(), 1200.0)
				main.get_node("Player").global_position = chassis.global_position
			if OS.get_environment("FANCAR_TRACE") != "" and clock > float(OS.get_environment("FANCAR_FROM")) and int(clock * 240.0) % 24 == 0:
				_wheel_trace()
			if OS.get_environment("FANCAR_TRACE") != "" and int(clock * 240.0) % 120 == 0:
				var on_road: Array = Highways.sample(road, float(near[0]))
				print("FANCAR: bridge t %.1f at %.0f m of %.0f, %.1f m off the middle, %.2f m over the road, %.1f m/s, bridge %s" % [
						clock, float(near[0]), Highways.length_of(road), float(near[1]), _here().y - (on_road[0] as Vector3).y,
						_speed(), str(highways.is_bridge_at(1, float(near[0])) if highways.has_method("is_bridge_at") else "?")])
			var lowest := float(marks.get("lowest", INF))
			marks["lowest"] = minf(lowest, _here().y - (Highways.sample(road, float(near[0]))[0] as Vector3).y)
			if float(near[0]) > Highways.length_of(road) - 60.0 or clock > 120.0:
				_check(float(near[0]) > Highways.length_of(road) - 60.0, "drove the whole bridge road (%.0f of %.0f m in %.0f s)" % [
						float(near[0]), Highways.length_of(road), clock])
				_check(float(near[1]) < 10.0, "in its lane at the end (%.1f m off the middle line)" % float(near[1]))
				_check(float(marks["lowest"]) > 0.0, "never below the deck")
				return true
			return false
	return true


## Each wheel: its rim speed against the car's, how high its centre is over
## the road, and how fast it is going up.
func _wheel_trace() -> void:
	var line := "FANCAR: wheels t %.2f v %.2f pitch %.1f roll %.1f y %.3f |" % [clock, _speed(),
			rad_to_deg(asin(clampf(_nose().y, -1, 1))), rad_to_deg(asin(clampf(chassis.global_transform.basis.z.normalized().y, -1, 1))),
			_here().y]
	var space := chassis.get_world_3d().direct_space_state
	for body in spawner.all_bodies():
		var rb := body as RigidBody3D
		var is_wheel := false
		for piece in spawner._body_pieces.get(rb, []):
			if spawner.record_of(spawner._uid_of(piece))["type"] == "wheel":
				is_wheel = true
		if not is_wheel:
			continue
		var axle := chassis.global_transform.basis.z.normalized()
		var spin := -rb.angular_velocity.dot(axle) * 0.34 / maxf(absf(_speed()), 0.5)
		var yaw := (rb.angular_velocity - chassis.angular_velocity).dot(chassis.global_transform.basis.y)
		var ask := PhysicsRayQueryParameters3D.create(rb.global_position, rb.global_position + Vector3.DOWN * 3.0)
		ask.exclude = []
		for other in spawner.all_bodies():
			ask.exclude.append((other as RigidBody3D).get_rid())
		var hit := space.intersect_ray(ask)
		var over := -1.0
		if not hit.is_empty():
			over = rb.global_position.y - (hit["position"] as Vector3).y
		var side := "L" if rb.global_position.dot(chassis.global_transform.basis.z) < chassis.global_position.dot(chassis.global_transform.basis.z) else "R"
		var end := "F" if rb.global_position.dot(_nose()) > chassis.global_position.dot(_nose()) else "B"
		line += " %s%s slip %5.2f yaw %5.1f h %.3f vy %5.2f" % [end, side, spin, yaw, over, rb.linear_velocity.y]
	var state := PhysicsServer3D.body_get_direct_state(chassis.get_rid())
	var spin_now := chassis.angular_velocity
	var last: Vector3 = marks.get("last_spin", spin_now)
	marks["last_spin"] = spin_now
	line += " | travel cm %.1f %.1f %.1f %.1f" % [_out("travel_FL", "result") * 100.0, _out("travel_FR", "result") * 100.0,
			_out("travel_RL", "result") * 100.0, _out("travel_RR", "result") * 100.0]
	line += " | alpha %.1f tc %.2f %.2f %.2f %.2f" % [(spin_now - last).length() / 0.05, _out("tc_FL", "result"),
			_out("tc_FR", "result"), _out("tc_RL", "result"), _out("tc_RR", "result")]
	for contact in state.get_contact_count():
		var at := chassis.global_transform.affine_inverse() * state.get_contact_local_position(contact)
		var obj = state.get_contact_collider_object(contact)
		line += " C(%s %.2f %.2f %.2f %.0fN)" % [str(obj.name) if obj else "?", at.x, at.y, at.z, state.get_contact_impulse(contact).length() * 240.0]
	print(line)


## The stick a driver would give to keep to `lane` of a road: aiming at a
## point on the lane's middle a second or so ahead.
func _keep_lane(road_index: int, lane: int) -> float:
	var road: Dictionary = highways.roads[road_index]
	var near: Array = Highways.nearest(road, Vector2(_here().x, _here().z))
	var ahead: Array = Highways.sample(road, float(near[0]) + maxf(25.0, absf(_speed()) * 1.2))
	var aim: Vector3 = (ahead[0] as Vector3) + (ahead[2] as Vector3) * highways.lane_offset(lane)
	var to_aim := Vector3(aim.x - _here().x, 0.0, aim.z - _here().z).normalized()
	var nose := _nose()
	var error := Vector2(nose.x, nose.z).angle_to(Vector2(to_aim.x, to_aim.z))
	# Pure pursuit: the wheel angle that arcs onto the aim point, as a share
	# of the lock the car allows at this speed (make_viper.py's steering).
	var reach := Vector2(aim.x - _here().x, aim.z - _here().z).length()
	var wanted := rad_to_deg(atan(2.0 * 2.6 * sin(error) / maxf(reach, 1.0)))
	var v := maxf(_speed(), 1.0)
	var lock := minf(2.6 * STEER_G * 57.3 / (v * v), 28.0)
	# The stick's dead zone (0.12) and curve (1.5) undone, as a driver would.
	var share := clampf(absf(wanted) / lock, 0.0, 1.0)
	if share < 0.0005:
		return 0.0
	return signf(wanted) * (0.12 + 0.88 * pow(share, 1.0 / 1.5))
