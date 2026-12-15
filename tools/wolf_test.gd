extends SceneTree
## Tests the Wolf: tools/make_wolf.py's four-legged walker.
##     godot --headless --path . -s tools/wolf_test.gd -- <mode>
## stand: spawned, it stands up and stays standing, level and still.
## walk: full stick for ten seconds: it trots off straight and level at
##   about 4 m/s, and stops with its feet down; then half stick, then back.
## turns: round on the spot to the right, then the left; then a left turn
##   at full speed.
## weapons: the turret and guns on cars ahead and to the side, a missile,
##   a salvo of thirty, ten a second held, then trotting off firing.
## Prints WOLF: ok / FAIL lines, and a log line every half second
## (WOLF_LOGDT sets how often).

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const FailureLog = preload("res://scripts/failure_log.gd")
const Combat = preload("res://scripts/combat.gd")
const TrafficDriver = preload("res://scripts/traffic_driver.gd")

var main: Node
var spawner: Node
var grid: Node
var player: Node
var frame := 0
var mode := ""
var file := "res://saves/Wolf.json"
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
var start_spot := Vector3.ZERO
var start_height := 0.0
var held: Dictionary = {}
var stats: Dictionary = {}
var look_at := Vector3.INF
var target: Node = null
var target_parts := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	mode = args[0] if not args.is_empty() else "stand"
	if OS.get_environment("WOLF_FILE") != "":
		file = OS.get_environment("WOLF_FILE")
	var names_path := OS.get_environment("WOLF_NAMES") if OS.get_environment("WOLF_NAMES") != "" else ProjectSettings.globalize_path("res://tools/wolf.names.json")
	names = JSON.parse_string(FileAccess.get_file_as_string(names_path))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("WOLF: ", "ok    " if ok else "FAIL  ", text)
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
		var save_name := "_wolf_test_%d" % OS.get_process_id()
		DirAccess.copy_absolute(ProjectSettings.globalize_path(file) if file.begins_with("res://") else file, SaveManager.path_for(save_name))
		var result: Dictionary = SaveManager.load_build(grid, save_name)
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("WOLF: loaded ", result)
		_map_uids()
		main.get_node("BuildController").toggle_spawn()
		chassis = _body_of("att")
		var total := 0.0
		for body in spawner.all_bodies():
			total += (body as RigidBody3D).mass
		print("WOLF: %d bodies, %d parts, %.2f t, chassis %.2f t" % [spawner.all_bodies().size(),
				spawner.live_parts().size(), total / 1000.0, chassis.mass / 1000.0])
		print("WOLF: seated ", main.get_node("BuildController").sit_in(spawner))
		player.damage_enabled = false
		if OS.get_environment("WOLF_NO_CRASH") != "":
			spawner.crash_damage = false
		Combat.aim_at_middle = true
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		var weather: Node = main.get_node("Weather")
		weather.wind_override = 0.0
		weather.gust = 0.0
		start_spot = _here()
		start_height = _here().y
		marks["parts0"] = spawner.live_parts().size()
	if frame <= 12:
		return false
	if FailureLog.instance != null:
		var entries: Array = FailureLog.instance._entries
		while logged < entries.size():
			print("WOLF: failure log t %.1f: %s" % [clock, entries[logged]["text"]])
			logged += 1
	if not is_instance_valid(chassis):
		_check(false, "the wolf is still there")
		print("WOLF: %d failures" % failures)
		return true
	clock += delta
	_aim()
	_hold_inputs()
	if clock >= next_log:
		next_log = clock + float(OS.get_environment("WOLF_LOGDT") if OS.get_environment("WOLF_LOGDT") != "" else "0.5")
		_log()
	if _run(delta):
		Gamepad.fake = {}
		print("WOLF: %d failures" % failures)
		return true
	return false


func _map_uids() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path(file) if file.begins_with("res://") else file))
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


## The attitude sensor's place on the map.
func _here() -> Vector3:
	var frame_and_body: Array = spawner.part_frame(int(uids.get("att", 0)))
	if frame_and_body.is_empty():
		return Origin.to_map(chassis.global_position)
	return Origin.to_map((frame_and_body[0] as Transform3D).origin)


func _press(control: String, value: float, seconds: float) -> void:
	held[control] = [value, clock + seconds]


func _hold_inputs() -> void:
	var fake := {}
	for control in held:
		var entry: Array = held[control]
		if clock < float(entry[1]):
			fake[control] = entry[0]
	Gamepad.fake = fake


func _moved() -> Vector3:
	return _here() - start_spot


func _log() -> void:
	var travel := _moved()
	print("WOLF: t %5.2f h %5.2f | pitch %6.1f roll %6.1f yaw %6.1f r %6.1f | fwd %5.2f side %5.2f | moved %6.2f %6.2f | amp %5.1f steer %5.1f step %4.2f ph %4.2f | LF hip %6.1f knee %6.1f | RH hip %6.1f knee %6.1f" % [
		clock, travel.y, _out("att", "pitch"), _out("att", "roll"), _out("att", "yaw"), _out("att", "yaw_rate"),
		_out("speed", "forward"), _out("speed", "sideways"), travel.x, travel.z,
		_out("g_amp", "output"), _out("g_steer", "output"), _out("g_stepping", "output"), _out("clock", "phase"),
		_out("LF_hip", "angle"), _out("LF_knee", "angle"), _out("RH_hip", "angle"), _out("RH_knee", "angle")])


func _trace() -> void:
	print("WOLF: tr %5.2f h %5.2f p %5.1f r %5.1f | LF %5.1f/%5.1f %5.1f/%5.1f | RF %5.1f/%5.1f %5.1f/%5.1f | LH %5.1f/%5.1f %5.1f/%5.1f | RH %5.1f/%5.1f %5.1f/%5.1f" % [
		clock, _moved().y, _out("att", "pitch"), _out("att", "roll"),
		_out("g_hip_LF", "result"), _out("LF_hip", "angle"), _out("g_knee_LF", "result"), _out("LF_knee", "angle"),
		_out("g_hip_RF", "result"), _out("RF_hip", "angle"), _out("g_knee_RF", "result"), _out("RF_knee", "angle"),
		_out("g_hip_LH", "result"), _out("LH_hip", "angle"), _out("g_knee_LH", "result"), _out("LH_knee", "angle"),
		_out("g_hip_RH", "result"), _out("RH_hip", "angle"), _out("g_knee_RH", "result"), _out("RH_knee", "angle")])


var _last_yaw := INF
var turned := 0.0          # degrees turned to the right since the start, unwrapped


func _track() -> void:
	var yaw := _out("att", "yaw")
	if _last_yaw != INF:
		turned += wrapf(yaw - _last_yaw, -180.0, 180.0)
	_last_yaw = yaw
	if OS.get_environment("WOLF_TRACE") != "" and clock >= float(OS.get_environment("WOLF_TRACE")) and clock < float(OS.get_environment("WOLF_TRACE")) + 1.5:
		_trace()
	stats["max_roll"] = maxf(float(stats.get("max_roll", 0.0)), absf(_out("att", "roll")))
	stats["max_pitch"] = maxf(float(stats.get("max_pitch", 0.0)), absf(_out("att", "pitch")))
	stats["min_h"] = minf(float(stats.get("min_h", 99.0)), _moved().y)


func _next(at_least := 0.0) -> bool:
	if clock - stage_at < at_least:
		return false
	stage += 1
	stage_at = clock
	stats = {}
	return true


func _in_stage() -> float:
	return clock - stage_at


func _upright() -> bool:
	return absf(_out("att", "roll")) < 30.0 and absf(_out("att", "pitch")) < 30.0


func _run(_delta: float) -> bool:
	_track()
	if not _upright() and not marks.has("fell"):
		marks["fell"] = clock
		print("WOLF: fell over at t %.2f" % clock)
	match mode:
		"stand":
			return _stand()
		"walk":
			return _walk()
		"weapons":
			return _weapons()
		"turns":
			return _turns()
	return true


func _stand() -> bool:
	match stage:
		0:
			if _in_stage() > 6.0:
				_check(_upright(), "stands upright: pitch %.1f roll %.1f" % [_out("att", "pitch"), _out("att", "roll")])
				_check(_moved().y < -0.2 and _moved().y > -1.2, "crouched to stand: %.2f m lower" % _moved().y)
				var drift := Vector2(_moved().x, _moved().z).length()
				_check(drift < 0.5, "stays put: %.2f m" % drift)
				_check(spawner.live_parts().size() == int(marks["parts0"]), "nothing broken: %d parts" % spawner.live_parts().size())
				return true
	return false


## Holds the stick at (forward, right) this tick.
func _stick(forward: float, right := 0.0) -> void:
	if forward != 0.0:
		_press("Left stick Y (up +)", forward, 0.1)
	if right != 0.0:
		_press("Left stick X (right +)", right, 0.1)


func _mark_spot() -> void:
	marks["at"] = _here()
	marks["turned"] = turned


func _gone() -> Vector3:
	var d: Vector3 = _here() - (marks["at"] as Vector3)
	return Vector3(d.x, 0.0, d.z)


func _walk() -> bool:
	match stage:
		0:
			if _in_stage() > 3.0:
				_mark_spot()
				marks["front"] = _front()
				_next()
		1:
			_stick(1.0)
			if _in_stage() > 10.0:
				var d := _gone()
				print("WOLF: full stick: %.1f m in 10 s, max roll %.1f pitch %.1f, turned %.1f" % [d.length(),
						stats["max_roll"], stats["max_pitch"], turned - float(marks["turned"])])
				_check(_upright(), "trots on its feet")
				_check(d.length() / 10.0 > 3.3, "at a trot: %.2f m/s on average" % (d.length() / 10.0))
				_check(float(stats["max_roll"]) < 8.0 and float(stats["max_pitch"]) < 8.0,
						"level: roll within %.1f, pitch %.1f" % [stats["max_roll"], stats["max_pitch"]])
				_check(absf(turned - float(marks["turned"])) < 10.0, "straight: turned %.1f deg" % (turned - float(marks["turned"])))
				_next()
		2:
			if _in_stage() > 5.0:
				_check(_upright(), "stops and stands")
				_check(absf(_out("speed", "forward")) < 0.3, "still: %.2f m/s" % _out("speed", "forward"))
				_mark_spot()
				_next()
		3:
			_stick(0.5)
			if _in_stage() > 8.0:
				var speed := _gone().length() / 8.0
				_check(_upright() and speed > 1.2 and speed < 3.0, "half stick, a walk: %.2f m/s" % speed)
				_next()
		4:
			if _in_stage() > 4.0:
				_mark_spot()
				_next()
		5:
			_stick(-0.6)
			if _in_stage() > 8.0:
				var back := -_gone().dot(_front())
				_check(_upright() and back > 5.0, "backs away: %.1f m" % back)
				_next()
		6:
			if _in_stage() > 5.0:
				_check(_upright(), "stands again")
				_check(_own_lost() == 0, "nothing broken: %d parts" % _own_lost())
				return true
	return false


func _turns() -> bool:
	match stage:
		0:
			if _in_stage() > 3.0:
				_mark_spot()
				_next()
		1:
			_stick(0.0, 1.0)
			if _in_stage() > 8.0:
				var t := turned - float(marks["turned"])
				_check(_upright() and t > 150.0, "round to the right on the spot: %.0f deg" % t)
				_check(_gone().length() < 4.0, "and stays put: %.1f m" % _gone().length())
				_next()
		2:
			if _in_stage() > 4.0:
				_mark_spot()
				_next()
		3:
			_stick(0.0, -1.0)
			if _in_stage() > 5.0:
				var t := turned - float(marks["turned"])
				_check(_upright() and t < -80.0, "round to the left: %.0f deg" % t)
				_next()
		4:
			if _in_stage() > 4.0:
				_mark_spot()
				_next()
		5:
			_stick(1.0, -1.0)
			if _in_stage() > 10.0:
				var t := turned - float(marks["turned"])
				_check(_upright() and t < -90.0, "turns left at full speed: %.0f deg, max roll %.1f" % [t, stats["max_roll"]])
				_next()
		6:
			if _in_stage() > 5.0:
				_check(_upright(), "stands again")
				_check(_own_lost() == 0, "nothing broken: %d parts" % _own_lost())
				return true
	return false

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


## The wolf's front, level (map).
func _front() -> Vector3:
	var frame_and_body: Array = spawner.part_frame(int(uids.get("att", 0)))
	var f: Vector3 = -(frame_and_body[0] as Transform3D).basis.z
	return Vector3(f.x, 0.0, f.z).normalized()


## The ground `ahead` metres off, `right_deg` right of the wolf's front.
func _ground_ahead(ahead: float, right_deg := 0.0) -> Vector3:
	var way := _front().rotated(Vector3.UP, deg_to_rad(-right_deg))
	var spot := _here() + way * ahead
	spot.y = main.get_node("Terrain").height_at(spot.x, spot.z) + 0.05
	return spot


## A traffic car at `spot` (map), its nose along `facing`, as a target.
func _target_car(spot: Vector3, facing: Vector3) -> void:
	var traffic: Node = main.get_node("Traffic")
	var fleet: Node = main.get_node("Fleet")
	var kit: RefCounted = traffic._kit
	var place := Transform3D(Basis.looking_at(facing.normalized(), Vector3.UP), Origin.to_world(spot))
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


## Parts of the wolf itself destroyed (not counting missiles it fired).
func _own_lost() -> int:
	var lost := 0
	var by_index := {}
	for name in uids:
		by_index[int(uids[name])] = name
	for uid in spawner.all_records():
		if spawner.is_dead(int(uid)) and not spawner.is_payload(int(uid)):
			lost += 1
			if OS.get_environment("WOLF_DEAD") != "" and not marks.has("dead_%d" % int(uid)):
				marks["dead_%d" % int(uid)] = true
				var rec: Dictionary = spawner.all_records()[uid]
				print("WOLF:   dead %d %s %s at %s" % [int(uid), str(rec.get("type", "?")), str(rec.get("material", "")), str(rec.get("pos", ""))])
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


func _look_at_target() -> void:
	if target != null and is_instance_valid(target) and target.heaviest_body() != null:
		look_at = Origin.to_map(target.heaviest_body().global_position) + Vector3.UP * 0.3


## Standing, it turns its turret to cars ahead and to the side and shoots
## them up; a missile at a car further off, every rail made again at once;
## a salvo of thirty, all made again; X held for three seconds; then it
## trots off firing, and stays on its feet. No harm to itself.
func _weapons() -> bool:
	var total_missiles := 0
	for name in uids:
		if str(name).begins_with("mgate_"):
			total_missiles += 1
	match stage:
		0:
			if _in_stage() > 3.0:
				_next()
		1:
			# A car 60 m ahead: the turret looks at it, and the guns take it apart.
			if not marks.has("car1"):
				var spot := _ground_ahead(60.0)
				_target_car(spot, _front().cross(Vector3.UP))
				marks["car1"] = spot
			_look_at_target()
			if _in_stage() > 3.0 and not marks.has("t1"):
				marks["t1"] = true
				print("WOLF: turret %.1f across, %.1f up; aim %.1f right %.1f up, %.0f m" % [_out("turret_yaw", "angle"),
						_out("turret_pitch", "angle"), _out("seat", "aim_right"), _out("seat", "aim_up"), _out("seat", "aim_distance")])
				_check(absf(_out("turret_yaw", "angle")) < 6.0, "the turret looks ahead at the car: %.1f deg" % _out("turret_yaw", "angle"))
			if _in_stage() > 3.0:
				_press("A / Cross", 1.0, 0.1)
			if _in_stage() > 5.0:
				_check(_target_lost() > 15, "the guns take the car apart: %d of %d parts" % [_target_lost(), target_parts])
				_check(_own_lost() == 0, "no harm to the wolf: %d parts" % _own_lost())
				_next()
		2:
			# A car 70 m off, 60 degrees to the right: the turret comes round.
			if not marks.has("car2"):
				var spot := _ground_ahead(70.0, 60.0)
				_target_car(spot, _front())
				marks["car2"] = spot
			_look_at_target()
			if _in_stage() > 4.0 and not marks.has("t2"):
				marks["t2"] = true
				_check(absf(_out("turret_yaw", "angle") + _out("seat", "aim_right") * 1.0) < 8.0 or absf(_out("turret_yaw", "angle") - _out("seat", "aim_right")) < 8.0,
						"the turret comes round to the car: turret %.1f, aim %.1f right" % [_out("turret_yaw", "angle"), _out("seat", "aim_right")])
			if _in_stage() > 4.0:
				_press("A / Cross", 1.0, 0.1)
			if _in_stage() > 6.0:
				_check(_target_lost() > 15, "the turret's guns take it apart: %d of %d parts" % [_target_lost(), target_parts])
				_check(_own_lost() == 0, "no harm to the wolf: %d parts" % _own_lost())
				_next()
		3:
			# A car 150 m ahead; one missile at it.
			if not marks.has("car3"):
				var spot := _ground_ahead(150.0, -10.0)
				_target_car(spot, _front().cross(Vector3.UP))
				marks["car3"] = spot
			if not marks.has("fired3"):
				_look_at_target()
			if _in_stage() > 3.0 and not marks.has("fired3"):
				marks["fired3"] = clock
				_press("X / Square", 1.0, 0.12)
			if marks.has("fired3") and clock - float(marks["fired3"]) > 0.4 and not marks.has("reloaded"):
				marks["reloaded"] = _missiles_loaded()
			if marks.has("fired3") and clock - float(marks["fired3"]) > 5.0:
				_check(_missiles_fired() >= 1, "missiles away: %d" % _missiles_fired())
				_check(int(marks["reloaded"]) == total_missiles, "every rail loaded again 0.4 s later: %d of %d" % [int(marks["reloaded"]), total_missiles])
				_check(_target_lost() > 15, "a missile takes the car apart: %d of %d parts" % [_target_lost(), target_parts])
				_check(_own_lost() == 0, "no harm to the wolf: %d parts" % _own_lost())
				_next()
		4:
			# A salvo at the hillside 200 m ahead: all thirty, all made again.
			if not marks.has("salvo"):
				marks["salvo"] = clock
				marks["before"] = _missiles_fired()
				look_at = _ground_ahead(200.0)
				_press("Y / Triangle", 1.0, 0.1)
			if clock - float(marks["salvo"]) > 1.0 and not marks.has("after"):
				marks["after"] = _missiles_fired() - int(marks["before"])
				marks["loaded_after"] = _missiles_loaded()
			if clock - float(marks["salvo"]) > 6.0:
				_check(int(marks["after"]) == total_missiles, "the salvo: %d missiles" % int(marks["after"]))
				_check(int(marks["loaded_after"]) == total_missiles, "every rail loaded again within a second: %d" % int(marks["loaded_after"]))
				_check(_own_lost() == 0, "no harm to the wolf: %d parts" % _own_lost())
				_check(_upright(), "still on its feet")
				_next()
		5:
			# Hold X for three seconds: about thirty missiles.
			if not marks.has("ripple"):
				marks["ripple"] = clock
				marks["before3"] = _missiles_fired()
			if clock - float(marks["ripple"]) < 3.0:
				_press("X / Square", 1.0, 0.1)
			if clock - float(marks["ripple"]) > 7.0:
				var n := _missiles_fired() - int(marks["before3"])
				_check(n >= 28 and n <= 32, "ten a second held: %d in 3 s" % n)
				_check(_own_lost() == 0, "no harm to the wolf: %d parts" % _own_lost())
				_next()
		6:
			# Trot off, every gun firing at a point ahead, and the aim swung
			# round to the side: it stays on its feet.
			look_at = _here() + _front().rotated(Vector3.UP, deg_to_rad(-70.0 * sin(_in_stage()))) * 200.0
			look_at.y = main.get_node("Terrain").height_at(look_at.x, look_at.z)
			_press("Left stick Y (up +)", 1.0, 0.1)
			_press("A / Cross", 1.0, 0.1)
			if _in_stage() > 8.0:
				_check(_upright(), "trots on firing: pitch %.1f roll %.1f" % [_out("att", "pitch"), _out("att", "roll")])
				_check(_out("speed", "forward") > 2.0, "at speed: %.1f m/s" % _out("speed", "forward"))
				_check(_own_lost() == 0, "no harm to the wolf: %d parts" % _own_lost())
				return true
	return false

