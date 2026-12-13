extends SceneTree
## Tests the Apache: tools/make_apache.py's helicopter.
##     godot --headless --path . -s tools/apache_test.gd -- <mode>
## hover: the rotor winds up, RT lifts it to about 30 m, let go it holds its
##   height and its place, level, nose steady.
## fly: from the hover, the stick full forward: it speeds up to its top
##   speed; let go, it slows to a hover again. Then it turns to the aim.
## turns: the bumpers and the aim turn the nose; sideways and back.
## land: down onto the pad again with LT, and it settles.
## weapons: hovering at 40 m, turned round to face back over the open pad:
##   the guns at a car 70 m off; a missile at a car 110 m off (no seeker
##   target there: it flies to the crosshair); every
##   rail loaded again 0.4 s later; a salvo of sixteen, all made again within
##   a second; X held for 3 s, thirty missiles; and no harm to itself.
## Prints APACHE: ok / FAIL lines, and a log line every half second
## (APACHE_LOGDT sets how often; APACHE_TRACE=1 follows the missiles too).

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const TrafficDriver = preload("res://scripts/traffic_driver.gd")
const FailureLog = preload("res://scripts/failure_log.gd")
const Combat = preload("res://scripts/combat.gd")

var main: Node
var spawner: Node
var grid: Node
var player: Node
var frame := 0
var mode := ""
var file := "res://saves/Apache.json"
var names: Dictionary = {}
var uids: Dictionary = {}
var chassis: RigidBody3D
var clock := 0.0
var stage := 0
var stage_at := 0.0
var marks: Dictionary = {}
var failures := 0
var logged := 0
var next_log := 0.0
var look_at := Vector3.INF
var target: Node = null
var target_parts := 0
var start_spot := Vector3.ZERO
var held: Dictionary = {}           # Gamepad.fake held for a while: control -> until (clock)


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	mode = args[0] if not args.is_empty() else "hover"
	names = JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://tools/apache.names.json")))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("APACHE: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _process(delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
		player = main.get_node("Player")
	if frame == 5:
		main.get_node("Menus").start_game()
		Traffic.enabled = false
	if frame == 8:
		var save_name := "_apache_test"
		DirAccess.copy_absolute(ProjectSettings.globalize_path(file), SaveManager.path_for(save_name))
		var result: Dictionary = SaveManager.load_build(grid, save_name)
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("APACHE: loaded ", result)
		_map_uids()
		main.get_node("BuildController").toggle_spawn()
		chassis = _body_of("att")
		var total := 0.0
		for body in spawner.all_bodies():
			total += (body as RigidBody3D).mass
		print("APACHE: %d bodies, %d parts, %.2f t, chassis %.2f t" % [spawner.all_bodies().size(),
				spawner.live_parts().size(), total / 1000.0, chassis.mass / 1000.0])
		if OS.get_environment("APACHE_BODIES") != "":
			for item in spawner.all_bodies():
				var body := item as RigidBody3D
				var kinds := {}
				for piece in spawner._body_pieces.get(body, []):
					var rec: Dictionary = spawner.record_of(spawner._uid_of(piece))
					kinds[rec.get("type", "?")] = int(kinds.get(rec.get("type", "?"), 0)) + 1
				print("APACHE:   body %.0f kg %s" % [body.mass, str(kinds)])
		print("APACHE: seated ", main.get_node("BuildController").sit_in(spawner))
		player.damage_enabled = false
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		Combat.aim_at_middle = true
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		var weather: Node = main.get_node("Weather")
		weather.wind_override = 0.0
		weather.gust = 0.0
		start_spot = _here()
	if frame <= 12:
		return false
	if FailureLog.instance != null:
		var entries: Array = FailureLog.instance._entries
		while logged < entries.size():
			print("APACHE: failure log t %.1f: %s" % [clock, entries[logged]["text"]])
			logged += 1
	if not is_instance_valid(chassis):
		_check(false, "the helicopter is still there")
		print("APACHE: %d failures" % failures)
		return true
	clock += delta
	_aim()
	_hold_inputs()
	if clock >= next_log:
		next_log = clock + float(OS.get_environment("APACHE_LOGDT") if OS.get_environment("APACHE_LOGDT") != "" else "0.5")
		_log()
	if _run(delta):
		Gamepad.fake = {}
		print("APACHE: %d failures" % failures)
		return true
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
		uids[name] = int(by_place.get("%s %s" % [entry["type"], str(pos)], 0))


func _out(name: String, output: String) -> float:
	return float(spawner.read_output(int(uids.get(name, 0)), output, 0.0))


func _body_of(name: String) -> RigidBody3D:
	var frame_and_body: Array = spawner.part_frame(int(uids.get(name, 0)))
	return frame_and_body[1] if not frame_and_body.is_empty() else null


func _here() -> Vector3:
	return Origin.to_map(chassis.global_position)


func _agl() -> float:
	return _out("dist", "distance")


func _press(control: String, value: float, seconds: float) -> void:
	held[control] = [value, clock + seconds]


func _hold_inputs() -> void:
	var fake := {}
	for control in held:
		var entry: Array = held[control]
		if clock < float(entry[1]):
			fake[control] = entry[0]
	Gamepad.fake = fake


## Keeps the camera looking at `look_at` (map), as you would with the stick.
func _aim() -> void:
	if look_at == Vector3.INF:
		return
	var camera: Camera3D = root.get_viewport().get_camera_3d()
	if camera == null:
		return
	var d: Vector3 = Origin.to_world(look_at) - camera.global_position
	player.yaw = atan2(-d.x, -d.z)
	player.pitch = atan2(d.y, Vector2(d.x, d.z).length())


## Looks the way of the nose (level), `ahead` metres out, `down` metres below.
func _look_ahead(ahead: float, down: float, right_deg := 0.0) -> void:
	var x: Vector3 = chassis.global_transform.basis.x
	var flat := Vector3(x.x, 0.0, x.z).normalized().rotated(Vector3.UP, deg_to_rad(-right_deg))
	look_at = _here() + flat * ahead + Vector3(0.0, -down, 0.0)


func _log() -> void:
	var pos := _here()
	var travel := pos - start_spot
	print("APACHE: t %5.1f agl %6.1f vz %5.1f | pitch %5.1f roll %5.1f yaw %6.1f r %6.1f | fwd %5.1f side %5.1f | coll %5.1f tail %5.1f sP %5.1f sR %5.1f | rpm %4.0f trpm %5.0f | moved %5.1f %5.1f | aimR %5.1f" % [
		clock, _agl(), _out("g_vz", "output"), _out("att", "pitch"), _out("att", "roll"), _out("att", "yaw"),
		_out("att", "yaw_rate"), _out("speed", "forward"), _out("speed", "sideways"),
		_out("g_collective", "result"), _out("g_tail", "result"), _out("servo_pitch", "angle"),
		_out("servo_roll", "angle"), _out("rotor", "speed"), _out("tail_rotor", "speed"),
		Vector2(travel.x, travel.z).length(), travel.y, _out("seat", "aim_right")])
	if OS.get_environment("APACHE_TRACE") != "":
		_trace_bodies()


func _trace_bodies() -> void:
	var line := "APACHE:   spin rel"
	for item in spawner.all_bodies():
		var body := item as RigidBody3D
		var kind := ""
		for piece in spawner._body_pieces.get(body, []):
			var rec: Dictionary = spawner.record_of(spawner._uid_of(piece))
			if kind == "" or rec.get("type", "") in ["propeller", "servo", "wheel", "hitscan_gun"]:
				kind = str(rec.get("type", "?"))
		line += " | %s %.0fkg %.2f" % [kind, body.mass, (body.angular_velocity - chassis.angular_velocity).length()]
	print(line)


func _next(at_least := 0.0) -> bool:
	if clock - stage_at < at_least:
		return false
	stage += 1
	stage_at = clock
	return true


func _in_stage() -> float:
	return clock - stage_at


func _run(_delta: float) -> bool:
	match mode:
		"hover":
			return _hover()
		"fly":
			return _fly()
		"turns":
			return _turns()
		"land":
			return _land()
		"weapons":
			return _weapons()
	return true


## Up to `height` and settled there. True once done.
func _take_off(height: float) -> bool:
	match stage:
		0:
			# The rotor winds up (8 s); nothing pressed, it sits still.
			# Looking ahead, so the nose has nowhere else to turn.
			if look_at == Vector3.INF:
				_look_ahead(5000.0, 0.0)
			if _in_stage() > 9.0:
				_check(absf(_out("rotor", "speed") - 600.0) < 15.0, "the rotor winds up to 600 rpm: %.0f" % _out("rotor", "speed"))
				_check(_agl() < 1.2, "sits on its wheels at flat pitch: %.2f m" % _agl())
				var moved := Vector2(_here().x - start_spot.x, _here().z - start_spot.z).length()
				_check(moved < 0.5, "doesn't move on the ground: %.2f m" % moved)
				marks["yaw0"] = _out("att", "yaw")
				_next()
		1:
			_press("RT / R2 trigger", 1.0, 0.1)
			if _agl() > height - 3.0:
				_next()
		2:
			# Settling: the climb's push from the tail rotor takes a while to trim out.
			if _in_stage() > 20.0:
				_next()
				return true
		_:
			return true
	return false


func _hover() -> bool:
	if stage <= 2:
		if _take_off(30.0) and stage == 3:
			marks["spot"] = _here()
			marks["agl"] = _agl()
		return false
	if _in_stage() < 15.0:
		return false
	var spot: Vector3 = marks["spot"]
	var drift := Vector2(_here().x - spot.x, _here().z - spot.z).length()
	_check(absf(_agl() - float(marks["agl"])) < 1.5, "holds its height: %.1f m then %.1f m" % [marks["agl"], _agl()])
	_check(drift < 5.0, "holds its place: drifted %.1f m in 15 s" % drift)
	_check(absf(_out("att", "pitch")) < 4.0 and absf(_out("att", "roll")) < 6.0,
			"level: pitch %.1f, roll %.1f" % [_out("att", "pitch"), _out("att", "roll")])
	var turned := absf(wrapf(_out("att", "yaw") - float(marks["yaw0"]), -180.0, 180.0))
	_check(turned < 10.0, "nose steady: turned %.1f deg since take-off" % turned)
	return true


func _fly() -> bool:
	if stage <= 2:
		_take_off(250.0)
		return false
	match stage:
		3:
			_press("Left stick Y (up +)", 1.0, 0.1)
			marks["top"] = maxf(float(marks.get("top", 0.0)), _out("speed", "forward"))
			if not marks.has("y0"):
				marks["y0"] = _here().y
			marks["low"] = minf(float(marks.get("low", 100000.0)), _here().y - float(marks["y0"]))
			if _in_stage() > 30.0:
				_check(float(marks["top"]) > 60.0, "flat out: %.0f km/h" % (float(marks["top"]) * 3.6))
				_check(float(marks["low"]) > -15.0, "keeps its height flat out: %.1f m at the lowest" % float(marks["low"]))
				_next()
		4:
			# Let go: it slows to a hover.
			if _in_stage() > 30.0:
				_check(absf(_out("speed", "forward")) < 3.0, "slows to a hover: %.1f m/s" % _out("speed", "forward"))
				_check(absf(_out("att", "pitch")) < 5.0, "level again: %.1f" % _out("att", "pitch"))
				_next()
		5:
			# Look 90 degrees right: the nose comes round to it.
			if _in_stage() < 0.1:
				marks["yaw1"] = _out("att", "yaw")
				_look_ahead(400.0, 30.0, 90.0)
			if _in_stage() > 8.0:
				var turned := wrapf(_out("att", "yaw") - float(marks["yaw1"]), -180.0, 180.0)
				_check(absf(turned - 90.0) < 10.0, "the nose turns to the aim: %.0f deg" % turned)
				return true
	return false


func _turns() -> bool:
	if stage <= 2:
		_take_off(30.0)
		return false
	match stage:
		3:
			if _in_stage() < 0.1:
				marks["yaw1"] = _out("att", "yaw")
				# Turn the aim-following off, then the bumper.
				_press("D-pad down", 1.0, 0.1)
			if _in_stage() > 0.5:
				_press("RB / R1", 1.0, 0.1)
			if _in_stage() > 3.5:
				var turned := wrapf(_out("att", "yaw") - float(marks["yaw1"]), -180.0, 180.0)
				_check(turned > 80.0, "RB turns it right: %.0f deg in 3 s" % turned)
				_next()
		4:
			_press("Left stick X (right +)", 1.0, 0.1)
			marks["side"] = maxf(float(marks.get("side", 0.0)), _out("speed", "sideways"))
			if _in_stage() > 10.0:
				_check(float(marks["side"]) > 12.0, "flies sideways: %.1f m/s" % float(marks["side"]))
				_next()
		5:
			_press("Left stick Y (up +)", -1.0, 0.1)
			marks["back"] = minf(float(marks.get("back", 0.0)), _out("speed", "forward"))
			if _in_stage() > 10.0:
				_check(float(marks["back"]) < -15.0 and float(marks["back"]) > -28.0, "flies backward, up to about 20 m/s: %.1f m/s" % float(marks["back"]))
				_next()
		6:
			if _in_stage() > 20.0:
				var v := Vector2(_out("speed", "forward"), _out("speed", "sideways")).length()
				_check(v < 2.0, "stops again: %.1f m/s" % v)
				return true
	return false


func _land() -> bool:
	if stage <= 2:
		_take_off(20.0)
		return false
	match stage:
		3:
			_press("LT / L2 trigger", 1.0, 0.1)
			marks["slam"] = minf(float(marks.get("slam", 0.0)), _out("g_vz", "output"))
			if _agl() < 1.6 and not marks.has("touch"):
				marks["touch"] = _out("g_vz", "output")
			if _agl() < 1.2 and _in_stage() > 1.0:
				_next()
		4:
			if _in_stage() > 6.0:
				_check(_agl() < 1.2, "down on its wheels: %.2f m" % _agl())
				_check(_out("g_collective", "result") < 0.5, "flat pitch on the ground: %.1f" % _out("g_collective", "result"))
				var lost := 0
				for uid in spawner.all_records():
					if spawner.is_dead(int(uid)) and not spawner.is_payload(int(uid)):
						lost += 1
				_check(lost == 0, "nothing broken: %d parts" % lost)
				_check(float(marks["slam"]) > -12.0, "comes down at up to 10 m/s: %.1f" % float(marks["slam"]))
				_check(float(marks["touch"]) > -1.5, "touches down gently: %.1f m/s" % float(marks["touch"]))
				return true
	return false


## A point on the ground `ahead` metres west of the helicopter: back across
## the open build pad it took off from, clear of the trees.
func _ground_ahead(ahead: float) -> Vector3:
	var spot := _here() + Vector3(-1.0, 0.0, 0.0) * ahead
	spot.y = main.get_node("Terrain").height_at(spot.x, spot.z) + 0.05
	return spot


## A traffic car at `spot` (map), its nose along `facing`, as a target.
func _target_car(spot: Vector3, facing: Vector3) -> void:
	var traffic: Node = main.get_node("Traffic")
	var fleet: Node = main.get_node("Fleet")
	var kit: RefCounted = traffic._kit
	var nose := facing.normalized()
	var place := Transform3D(Basis.looking_at(nose, Vector3.UP), Origin.to_world(spot))
	var frame_node: Node3D = kit.frame_for("sedan", Color(0.7, 0.7, 0.72), place)
	traffic.add_child(frame_node)
	target = fleet.spawn_traffic(frame_node)
	traffic.remove_child(frame_node)
	frame_node.free()
	var driver: RefCounted = TrafficDriver.new()
	driver.start(target, kit.models["sedan"], {"road": 0, "way": 1, "lane": 0, "at": 0.0, "target": 0.0, "speed": 0.0}, 0.0)
	target_parts = target.live_parts().size()


func _target_lost() -> int:
	if target == null or not is_instance_valid(target):
		return target_parts
	return target_parts - target.live_parts().size()


## Parts of the helicopter itself destroyed (not counting missiles it fired).
func _own_lost() -> int:
	var lost := 0
	for uid in spawner.all_records():
		if spawner.is_dead(int(uid)) and not spawner.is_payload(int(uid)):
			lost += 1
	return lost


func _missiles_loaded() -> int:
	var loaded := 0
	for name in uids:
		if str(name).begins_with("mgate_") and _out(name, "loaded") > 0.5:
			loaded += 1
	return loaded


func _missiles_fired() -> int:
	var fired := 0
	for name in uids:
		if str(name).begins_with("mgate_"):
			fired += int(_out(name, "reloads"))
	return fired


func _weapons() -> bool:
	if stage <= 2:
		_take_off(40.0)
		return false
	var nose := Vector3(-1.0, 0.0, 0.0)   # the way it turns to fire: west, back over the pad
	match stage:
		3:
			# A car on the pad 70 m off; look at it, and the nose comes round.
			if not marks.has("car1"):
				var spot := _ground_ahead(70.0)
				_target_car(spot, nose.cross(Vector3.UP))
				marks["car1"] = spot
			if target != null and is_instance_valid(target) and target.heaviest_body() != null:
				look_at = Origin.to_map(target.heaviest_body().global_position) + Vector3.UP * 0.3
			if _in_stage() > 10.0:
				_check(absf(_out("seat", "aim_right")) < 5.0, "the nose comes round to the car: %.1f deg off" % _out("seat", "aim_right"))
				print("APACHE: turret %.1f across, %.1f up; aim %.1f up, %.0f m" % [_out("turret_yaw", "angle"),
						_out("turret_pitch", "angle"), _out("seat", "aim_up"), _out("seat", "aim_distance")])
				_next()
		4:
			# The guns, two seconds.
			_press("A / Cross", 1.0, 0.1)
			if _in_stage() > 0.5 and not marks.has("gunlog") and OS.get_environment("APACHE_TRACE") != "":
				marks["gunlog"] = true
				for name in ["gun_0", "gun_6", "gun_12", "gun_16", "gun_19"]:
					print("APACHE: %s firing %.0f at %.0f m" % [name, _out(name, "firing"), _out(name, "hit_distance")])
				print("APACHE: guns signal %.0f; car at %.0f m" % [_out("g_guns", "result"), Origin.to_world(marks["car1"]).distance_to(spawner.part_place(int(uids["gun_16"]))[0])])
			if _in_stage() > 2.0:
				var car_body: RigidBody3D = target.heaviest_body() if target != null and is_instance_valid(target) else null
				if car_body != null and OS.get_environment("APACHE_TRACE") != "":
					print("APACHE: car at %s (was %s), speed %.1f, tracers %d" % [str(Origin.to_map(car_body.global_position).snapped(Vector3.ONE * 0.1)),
							str((marks["car1"] as Vector3).snapped(Vector3.ONE * 0.1)), car_body.linear_velocity.length(), main.get_node("Combat")._tracers.size()])
				_check(_target_lost() > 15, "the guns take the car apart: %d of %d parts" % [_target_lost(), target_parts])
				_check(_own_lost() == 0, "no harm to the helicopter: %d parts" % _own_lost())
				_next()
		5:
			# A second car 110 m off; a missile at it (nothing for a seeker
			# there: it flies to the crosshair).
			if not marks.has("car2"):
				var spot := _ground_ahead(110.0)
				_target_car(spot, nose.cross(Vector3.UP))
				marks["car2"] = spot
			if not marks.has("fired2") and target != null and is_instance_valid(target) and target.heaviest_body() != null:
				look_at = Origin.to_map(target.heaviest_body().global_position) + Vector3.UP * 0.3
			if _in_stage() > 4.0 and not marks.has("fired2"):
				marks["fired2"] = clock
				_press("X / Square", 1.0, 0.12)
			if marks.has("fired2") and clock - float(marks["fired2"]) < 1.0 and OS.get_environment("APACHE_TRACE") != "":
				for item in spawner.all_bodies():
					var body := item as RigidBody3D
					if is_instance_valid(body) and spawner.is_ordnance(body):
						var rel: Vector3 = chassis.global_transform.affine_inverse() * (body.global_transform * body.center_of_mass)
						var lock := ""
						for piece in spawner._body_pieces.get(body, []):
							var uid: int = spawner._uid_of(piece)
							if str(spawner.record_of(uid).get("type", "")) == "seeker":
								lock = "locked %.0f d %.0f" % [spawner.read_output(uid, "locked", 0.0), spawner.read_output(uid, "distance", 0.0)]
						var seat_aim: Dictionary = main.get_node("Combat").seat_aim()
						var to_car: Vector3 = chassis.global_transform.affine_inverse() * (seat_aim.get("point", Vector3.ZERO) as Vector3)
						var inv: Basis = chassis.global_transform.basis.inverse()
						var v: Vector3 = inv * body.linear_velocity
						var nose_dir := Vector3.ZERO
						for piece in spawner._body_pieces.get(body, []):
							var uid2: int = spawner._uid_of(piece)
							if str(spawner.record_of(uid2).get("type", "")) == "seeker":
								nose_dir = inv * (-(spawner.part_frame(uid2)[0] as Transform3D).basis.z)
						var want_dir: Vector3 = (to_car - rel).normalized()
						if not body.contact_monitor:
							body.contact_monitor = true
							body.max_contacts_reported = 8
						for other in body.get_colliding_bodies():
							var what := str(other.name)
							if other is RigidBody3D:
								var kinds := {}
								for piece in spawner._body_pieces.get(other, []):
									kinds[spawner.record_of(spawner._uid_of(piece)).get("type", "?")] = 1
								what += " " + str(kinds.keys().slice(0, 6))
							print("APACHE:     touching %s" % what)
						if clock - float(marks["fired2"]) < 0.3:
							var com_local: Vector3 = body.center_of_mass
							print("APACHE:     w %s com %s mass %.1f inertia %s" % [str((inv * body.angular_velocity).snapped(Vector3.ONE * 0.01)), str(com_local.snapped(Vector3.ONE * 0.01)), body.mass, str(body.inertia.snapped(Vector3.ONE * 0.01))])
						print("APACHE:   missile t %.2f at %s speed %.0f %s | vel %s nose %s want %s" % [clock - float(marks["fired2"]),
								str(rel.snapped(Vector3.ONE * 0.01)), body.linear_velocity.length(), lock,
								str((v / maxf(v.length(), 0.01)).snapped(Vector3.ONE * 0.001)), str(nose_dir.snapped(Vector3.ONE * 0.001)),
								str(want_dir.snapped(Vector3.ONE * 0.001))])
			if marks.has("fired2") and clock - float(marks["fired2"]) > 0.4 and not marks.has("reloaded"):
				marks["reloaded"] = _missiles_loaded()
			if marks.has("fired2") and clock - float(marks["fired2"]) > 4.0:
				_check(_missiles_fired() >= 1, "missiles away: %d" % _missiles_fired())
				_check(int(marks["reloaded"]) == 16, "every rail loaded again 0.4 s later: %d of 16" % int(marks["reloaded"]))
				_check(_target_lost() > 15, "a missile takes the car apart: %d of %d parts" % [_target_lost(), target_parts])
				_check(_own_lost() == 0, "no harm to the helicopter: %d parts" % _own_lost())
				_next()
		6:
			# A salvo at the ground 500 m off: all sixteen, and all made again.
			if not marks.has("salvo"):
				marks["salvo"] = clock
				marks["before"] = _missiles_fired()
				look_at = _ground_ahead(500.0)
				_press("Y / Triangle", 1.0, 0.1)
			if clock - float(marks["salvo"]) < 0.7 and int(clock * 20.0) != int((clock - 0.0042) * 20.0) \
					and OS.get_environment("APACHE_TRACE") != "":
				var line := "APACHE:   salvo t %.2f aim %.0f m:" % [clock - float(marks["salvo"]), _out("seat", "aim_distance")]
				for item in spawner.all_bodies():
					var body := item as RigidBody3D
					if is_instance_valid(body) and spawner.is_ordnance(body):
						var rel: Vector3 = chassis.global_transform.affine_inverse() * (body.global_transform * body.center_of_mass)
						line += " %s" % str(rel.snapped(Vector3.ONE * 0.1))
				print(line)
			if clock - float(marks["salvo"]) > 1.0 and not marks.has("after"):
				marks["after"] = _missiles_fired() - int(marks["before"])
				marks["loaded_after"] = _missiles_loaded()
			if clock - float(marks["salvo"]) > 6.0:
				_check(int(marks["after"]) == 16, "the salvo: %d missiles" % int(marks["after"]))
				_check(int(marks["loaded_after"]) == 16, "all sixteen rails loaded again within a second: %d" % int(marks["loaded_after"]))
				var spot: Vector3 = look_at
				print("APACHE: salvo aimed at %s" % str(spot.snapped(Vector3.ONE)))
				_check(_own_lost() == 0, "no harm to the helicopter: %d parts" % _own_lost())
				_next()
		7:
			# Hold X for three seconds: about thirty missiles.
			if not marks.has("ripple"):
				marks["ripple"] = clock
				marks["before3"] = _missiles_fired()
			if clock - float(marks["ripple"]) < 3.0:
				_press("X / Square", 1.0, 0.1)
			if clock - float(marks["ripple"]) > 8.0:
				var n := _missiles_fired() - int(marks["before3"])
				_check(n >= 28 and n <= 32, "ten a second held: %d in 3 s" % n)
				_check(_own_lost() == 0, "no harm to the helicopter: %d parts" % _own_lost())
				_check(absf(_out("att", "roll")) < 10.0 and absf(_out("att", "pitch")) < 10.0, "steady after: pitch %.1f roll %.1f" % [_out("att", "pitch"), _out("att", "roll")])
				return true
	return false
