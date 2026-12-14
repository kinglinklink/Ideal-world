extends SceneTree
## Tests the Beaver: tools/make_beaver.py's floatplane.
##     godot --headless --path . -s tools/beaver_test.gd -- <mode> [lake]
## water: on open water on Flathead Lake it floats level; full power and flaps
##   take it up off the water; it climbs, flies level hands off, turns both
##   ways, comes back down and lands on the water, and reverse stops it.
## far: the same takeoff, on a far lake ("Swan Lake" unless one is named).
## runway: off the runway on its wheels, round and back down on it.
## taxi: on the water, the pedals turn it both ways at low speed.
## Prints BEAVER: ok / FAIL lines, and a log line every half second
## (BEAVER_LOGDT sets how often).

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const FailureLog = preload("res://scripts/failure_log.gd")
const MapInfo = preload("res://scripts/map_info.gd")

var main: Node
var spawner: Node
var grid: Node
var player: Node
var terrain: Node
var frame := 0
var mode := ""
var lake := "Swan Lake"
var file := "res://saves/Beaver.json"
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
var level := 0.0                    # the water's level, map y
var heading := Vector3.ZERO         # the way it was put facing
var held: Dictionary = {}           # Gamepad.fake held for a while: control -> [value, until]
var start_spot := Vector3.ZERO


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	mode = args[0] if not args.is_empty() else "water"
	if args.size() > 1:
		lake = args[1]
	names = JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://tools/beaver.names.json")))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("BEAVER: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _process(delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
		player = main.get_node("Player")
		terrain = main.get_node("Terrain")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_season("summer")
		Traffic.enabled = false
	if frame == 8:
		var save_name := "_beaver_test"
		DirAccess.copy_absolute(ProjectSettings.globalize_path(file), SaveManager.path_for(save_name))
		var result: Dictionary = SaveManager.load_build(grid, save_name)
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("BEAVER: loaded ", result)
		_map_uids()
		main.get_node("BuildController").toggle_spawn()
		chassis = _body_of("att")
		var total := 0.0
		for body in spawner.all_bodies():
			total += (body as RigidBody3D).mass
		print("BEAVER: %d bodies, %d parts, %.0f kg, chassis %.0f kg" % [spawner.all_bodies().size(),
				spawner.live_parts().size(), total, chassis.mass])
		if OS.get_environment("BEAVER_BODIES") != "":
			for item in spawner.all_bodies():
				var body := item as RigidBody3D
				var kinds := {}
				for piece in spawner._body_pieces.get(body, []):
					var rec: Dictionary = spawner.record_of(spawner._uid_of(piece))
					kinds[rec.get("type", "?")] = int(kinds.get(rec.get("type", "?"), 0)) + 1
				print("BEAVER:   body %.0f kg %s" % [body.mass, str(kinds)])
		print("BEAVER: seated ", main.get_node("BuildController").sit_in(spawner))
		player.damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		var weather: Node = main.get_node("Weather")
		weather.wind_override = 0.0
		weather.gust = 0.0
	if frame == 10:
		_place()
		start_spot = _here()
	if frame <= 12:
		return false
	if FailureLog.instance != null:
		var entries: Array = FailureLog.instance._entries
		while logged < entries.size():
			print("BEAVER: failure log t %.1f: %s" % [clock, entries[logged]["text"]])
			logged += 1
	if not is_instance_valid(chassis):
		_check(false, "the plane is still there")
		print("BEAVER: %d failures" % failures)
		return true
	clock += delta
	_hold_inputs()
	if OS.get_environment("BEAVER_FLOATS") != "" and absf(clock - float(OS.get_environment("BEAVER_FLOATS"))) < delta * 0.5:
		for body in spawner._floats:
			var data: Array = spawner._floats[body]
			var place: Transform3D = body.global_transform
			for i in (data[0] as PackedVector3Array).size():
				var at: Vector3 = place * (data[0][i] as Vector3)
				var depth: float = Origin.to_world(Vector3(0, level, 0)).y - at.y
				if depth > -0.3:
					print("BEAVER: %s float %s vol %.3f open %d depth %.2f" % [body.name, str((data[0][i] as Vector3).snapped(Vector3.ONE * 0.01)), data[1][i], data[3][i], depth])
	if clock >= next_log:
		next_log = clock + float(OS.get_environment("BEAVER_LOGDT") if OS.get_environment("BEAVER_LOGDT") != "" else "0.5")
		_log()
	if _run(delta) or clock > 400.0:
		Gamepad.fake = {}
		print("BEAVER: %d failures" % failures)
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


## Height of the plane's body above the water (or the ground on the runway).
func _height() -> float:
	var at := _here()
	if mode == "runway":
		return at.y - float(terrain.height_at(at.x, at.z))
	return at.y - level


func _press(control: String, value: float, seconds: float) -> void:
	held[control] = [value, clock + seconds]


func _release(control: String) -> void:
	held.erase(control)


func _hold_inputs() -> void:
	var fake := {}
	for control in held:
		var entry: Array = held[control]
		if clock < float(entry[1]):
			fake[control] = entry[0]
	Gamepad.fake = fake


## Puts the plane on the water (or the runway), facing along open water.
func _place() -> void:
	if mode == "runway":
		main.send_build_to_runway()
		heading = _nose()
		return
	var spot := Vector2.ZERO
	var along := Vector2.ZERO
	if mode == "far":
		var lane: Array = terrain.far_land.water_lane(lake)
		spot = lane[0]
		along = ((lane[1] as Vector2) - (lane[0] as Vector2)).normalized()
		level = terrain.far_land.lake_level(spot.x, spot.y)
		spot += along * 100.0
	else:
		level = MapInfo.LAKE_Y
		# Open water: 3 km of lake ahead, and to either side of the line.
		for z in range(-25000, 25000, 500):
			for x in range(-12000, 12000, 500):
				var ok := true
				for k in range(0, 13):
					var p := Vector2(x, z) + Vector2(1, 0) * (k * 250.0)
					if not terrain.is_lake(p.x, p.y) or not terrain.is_lake(p.x, p.y + 400.0) or not terrain.is_lake(p.x, p.y - 400.0):
						ok = false
						break
				if ok:
					spot = Vector2(x, z)
					along = Vector2(1, 0)
					break
			if along != Vector2.ZERO:
				break
	print("BEAVER: on the water at (%.0f, %.0f), level %.1f, heading (%.2f, %.2f)" % [spot.x, spot.y, level, along.x, along.y])
	# The build's nose is +X as built; turn it to face `along`.
	var built: Basis = spawner.grid_basis().orthonormalized()
	var nose_now: Vector3 = chassis.global_transform.basis * (built.inverse() * Vector3.RIGHT)
	var turn := atan2(along.x, along.y) - atan2(nose_now.x, nose_now.z)
	var rotate := Basis(Vector3.UP, turn)
	var pivot := chassis.global_position
	var low := INF
	for item in spawner.all_bodies():
		var body := item as RigidBody3D
		low = minf(low, body.global_position.y - 2.0)
	var target := Origin.to_world(Vector3(spot.x, level + 1.6, spot.y))
	spawner.teleport(Transform3D(rotate, target - rotate * pivot))
	terrain.make_solid_now()
	player.forget_motion()
	heading = Vector3(along.x, 0.0, along.y)


func _nose() -> Vector3:
	var built: Basis = spawner.grid_basis().orthonormalized()
	return chassis.global_transform.basis * (built.inverse() * Vector3.RIGHT)


func _log() -> void:
	var pos := _here()
	var travel := pos - start_spot
	var v := chassis.linear_velocity
	print("BEAVER: t %5.1f h %6.1f vy %5.1f | pitch %5.1f roll %5.1f yaw %6.1f | fwd %5.1f | blade %5.1f rpm %5.0f | elev %5.1f ail %5.1f rud %5.1f fly %.2f | moved %6.0f | gear %.1f %.1f %.1f %.1f" % [
		clock, _height(), v.y, _out("att", "pitch"), _out("att", "roll"), _out("att", "yaw"),
		_out("speed", "forward"), _out("g_blade", "result"), _out("prop", "speed"),
		_out("g_elev", "result"), _out("g_ail", "result"), _out("g_rudder", "result"), _out("g_fly", "result"),
		Vector2(travel.x, travel.z).length(), _out("gear_NL", "length"), _out("gear_ML", "length"), _out("gear_NR", "length"),
		_out("gear_MR", "length")])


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
		"water", "far", "runway":
			return _flight()
		"taxi":
			return _taxi()
		"float":
			return _in_stage() > 20.0
	return true


func _flight() -> bool:
	match stage:
		0:
			if mode != "runway" and _in_stage() > 1.0 and not marks.has("gear"):
				marks["gear"] = true
				_press("D-pad up", 1.0, 0.2)             # gear up for the water
			if _in_stage() > 8.0:
				if mode != "runway":
					var h := _height()
					_check(h > 0.5 and h < 3.0, "floats on the water: body %.2f m above it" % h)
					_check(absf(_out("att", "roll")) < 3.0 and absf(_out("att", "pitch")) < 6.0,
							"floats level: pitch %.1f roll %.1f" % [_out("att", "pitch"), _out("att", "roll")])
				_press("Y / Triangle", 1.0, 0.2)         # flaps down
				_next()
		1:
			# Full power, and pull once it is fast enough.
			_press("RT / R2 trigger", 1.0, 999.0)
			var v := _out("speed", "forward")
			if v > 28.0:
				_press("Left stick Y (up +)", -0.4, 0.5)
			elif mode != "runway" and v > 6.0:
				_press("Left stick Y (up +)", float(OS.get_environment("BEAVER_PULL")) if OS.get_environment("BEAVER_PULL") != "" else -0.3, 0.5)   # up onto the step
			if _height() > 8.0:
				_check(true, "off the %s at %.0f km/h after %.0f s" % ["runway" if mode == "runway" else "water", marks.get("lift_v", v) * 3.6, _in_stage()])
				_next()
			elif _height() > 2.5 + (0.0 if mode == "runway" else 1.6) and not marks.has("lift_v"):
				marks["lift_v"] = v
			if _in_stage() > 60.0:
				_check(false, "takes off within a minute: %.1f m/s, %.1f m up" % [v, _height()])
				return true
		2:
			# Climb hands off to 150 m; flaps up at 40 m.
			if _height() > 40.0 and not marks.has("flaps_up"):
				marks["flaps_up"] = true
				_press("Y / Triangle", 1.0, 0.2)
			if _height() > 150.0:
				_check(true, "climbs to 150 m in %.0f s" % _in_stage())
				_press("RT / R2 trigger", 0.7, 999.0)          # cruise power
				_next()
			if _in_stage() > 120.0:
				_check(false, "climbs to 150 m: %.0f m" % _height())
				return true
		3:
			if _in_stage() > 20.0:
				var r := absf(_out("att", "roll"))
				_check(r < 5.0, "flies level hands off: roll %.1f, pitch %.1f, %.0f km/h" % [r, _out("att", "pitch"), _out("speed", "forward") * 3.6])
				return true
	return false


func _taxi() -> bool:
	return _in_stage() > 30.0
