extends SceneTree
## Tests the Rampart: tools/make_rampart.py's car that stands up into a mech.
##     godot --headless --path . -s tools/rampart_test.gd -- <mode>
## bodies: spawned as a car, every joint joins two different bodies and the
##   car sits level on its four wheels.
## drive: full throttle for 12 s, then a turn, then the brakes.
## change: Y: it stands up, upright on its feet; Y again: back on its wheels.
## walk: stands up, walks forward, runs, turns, stops.
## jump: stands up, a high jump, then a long jump, landing on its feet.
## raid: outside the military base's south fence, with the wanted system on:
##   stands up, runs in on its jets, empties its chest barrage, guns and
##   fists into the base, fires the anti-air barrage at any jets that come,
##   smokes itself, turns and runs for it. How much of the base came down,
##   what it lost, and how far it got.
## planes: on the Wild Horse Island runway, standing, a MiG-29 coming for
##   it (RAMPART_JETS for more, RAMPART_JET_KIND for another kind): the
##   anti-air barrage and the guns against it.
## board: getting in on foot: stands up from the seat (the pad's View), walks
##   out the cab's doorway, along the right front fender, down and back up
##   its ladder, in again, and sits (the pad's Y). RAMPART_TRACE prints where
##   the character is as it goes.
## Prints RAMPART: ok / FAIL lines, and a log line every half second
## (RAMPART_LOGDT sets how often). RAMPART_FILE / RAMPART_NAMES point it at
## another build.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const FailureLog = preload("res://scripts/failure_log.gd")
const Combat = preload("res://scripts/combat.gd")

var main: Node
var spawner: Node
var grid: Node
var player: Node
var frame := 0
var mode := ""
var file := "res://saves/Rampart.json"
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
var held: Dictionary = {}
var stats: Dictionary = {}
var extra: Callable
var stand_spot := Vector3.INF     # where _stand_up puts it (map x, z), if not the runway
var stand_along := Vector3.ZERO
var base: Node
var jets: Node
var fire: Node
var sites: Node
var wanted: Node
var hp_low := 100.0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	mode = args[0] if not args.is_empty() else "change"
	if OS.get_environment("RAMPART_FILE") != "":
		file = OS.get_environment("RAMPART_FILE")
	var names_path := OS.get_environment("RAMPART_NAMES") if OS.get_environment("RAMPART_NAMES") != "" else ProjectSettings.globalize_path("res://tools/rampart.names.json")
	names = JSON.parse_string(FileAccess.get_file_as_string(names_path))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("RAMPART: ", "ok    " if ok else "FAIL  ", text)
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
		var save_name := "_rampart_test_%d" % OS.get_process_id()
		DirAccess.copy_absolute(ProjectSettings.globalize_path(file) if file.begins_with("res://") else file, SaveManager.path_for(save_name))
		var result: Dictionary = SaveManager.load_build(grid, save_name)
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("RAMPART: loaded ", result)
		_map_uids()
		main.get_node("BuildController").toggle_spawn()
		chassis = _body_of("torso")
		var total := 0.0
		for body in spawner.all_bodies():
			total += (body as RigidBody3D).mass
		print("RAMPART: %d bodies, %d parts, %.1f t, torso %.1f t" % [spawner.all_bodies().size(),
				spawner.live_parts().size(), total / 1000.0, chassis.mass / 1000.0])
		print("RAMPART: seated ", main.get_node("BuildController").sit_in(spawner))
		player.damage_enabled = false
		if OS.get_environment("RAMPART_NO_CRASH") != "":
			spawner.crash_damage = false
		Combat.aim_at_middle = true
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		var weather: Node = main.get_node("Weather")
		weather.wind_override = 0.0
		weather.gust = 0.0
		start_spot = _here()
		marks["parts0"] = spawner.live_parts().size()
		_structure_lost()
	if frame <= 12:
		return false
	if FailureLog.instance != null:
		var entries: Array = FailureLog.instance._entries
		if logged < entries.size() and OS.get_environment("RAMPART_WHO") != "":
			_who_touches()
			print("RAMPART:   lost so far: ", _lost())
		while logged < entries.size():
			print("RAMPART: failure log t %.1f: %s" % [clock, entries[logged]["text"]])
			logged += 1
	if not is_instance_valid(chassis):
		_check(false, "the torso is still there")
		print("RAMPART: %d failures" % failures)
		return true
	clock += delta
	_watch_knocks()
	_hold_inputs()
	if clock >= next_log:
		next_log = clock + float(OS.get_environment("RAMPART_LOGDT") if OS.get_environment("RAMPART_LOGDT") != "" else "0.5")
		_log()
	if not marks.has("wall0"):
		marks["wall0"] = Time.get_ticks_usec()
		marks["ticks0"] = Engine.get_physics_frames()
	if _run(delta):
		var wall := float(Time.get_ticks_usec() - int(marks["wall0"])) / 1.0e6
		var ticks := Engine.get_physics_frames() - int(marks["ticks0"])
		print("RAMPART: %d physics ticks (%.0f s of game) took %.0f s here: %.2f ms a tick" % [ticks, ticks / 240.0, wall, wall * 1000.0 / maxf(ticks, 1)])
		Gamepad.fake = {}
		if _broken() > 0:
			print("RAMPART: lost: ", _lost())
		print("RAMPART: %d failures" % failures)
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
		if names[name] is Array:
			continue
		var entry: Dictionary = parts[int(names[name])]
		var p: Array = entry["pos"]
		var pos := Vector3i(roundi(float(p[0]) * 200.0), roundi(float(p[1]) * 200.0), roundi(float(p[2]) * 200.0))
		uids[name] = int(by_place.get("%s %s" % [entry["type"], str(pos)], 0))


func _out(name: String, output: String) -> float:
	return float(spawner.read_output(int(uids.get(name, 0)), output, 0.0))


func _body_of(name: String) -> RigidBody3D:
	var frame_and_body: Array = spawner.part_frame(int(uids.get(name, 0)))
	return frame_and_body[1] if not frame_and_body.is_empty() else null


## The middle of a named part on the map.
func _at(name: String) -> Vector3:
	var frame_and_body: Array = spawner.part_frame(int(uids.get(name, 0)))
	if frame_and_body.is_empty():
		return Vector3.INF
	return Origin.to_map((frame_and_body[0] as Transform3D).origin)


func _here() -> Vector3:
	var at := _at("attitude")
	if at == Vector3.INF and is_instance_valid(chassis):
		return Origin.to_map(chassis.global_position)
	return at


func _press(control: String, value: float, seconds: float) -> void:
	held[control] = [value, clock + seconds]


func _tap(control: String) -> void:
	_press(control, 1.0, 0.15)


func _hold_inputs() -> void:
	var fake := {}
	for control in held:
		var entry: Array = held[control]
		if clock < float(entry[1]):
			fake[control] = entry[0]
	Gamepad.fake = fake


func _moved() -> Vector3:
	return _here() - start_spot


## The mech's pitch and roll, from the gyro (0, 0 upright; -90 lying as a car).
func _mech_pitch() -> float:
	return _out("gyro", "pitch")


func _mech_roll() -> float:
	return _out("gyro", "roll")


func _head_height() -> float:
	return _at("head").y - _ground_y()


func _ground_y() -> float:
	return float(marks.get("ground", start_spot.y - 4.75))


func _log() -> void:
	var travel := _moved()
	var standing := _mech_pitch() > -45.0
	var yaw := _out("attitude_m", "yaw") if standing else _out("attitude", "yaw")
	var fwd := _out("speed_m", "forward") if standing else _out("speed", "forward")
	var up := _out("speed_m", "upward") if standing else _out("speed", "upward")
	print("RAMPART: t %5.2f b%d | head %5.1f m | mech pitch %6.1f roll %6.1f | car pitch %6.1f roll %6.1f yaw %6.1f | fwd %6.2f up %5.2f | moved %7.2f %7.2f %6.2f | feet %5.2f %5.2f | hip %6.1f %6.1f knee %6.1f %6.1f ankle %6.1f %6.1f | gyro %4.2f | seat %6.1f" % [
		clock, spawner.all_bodies().size(), _head_height(), _mech_pitch(), _mech_roll(), _out("attitude", "pitch"), _out("attitude", "roll"),
		yaw, fwd, up, travel.x, travel.z, travel.y,
		_out("foot_sensor_L", "distance"), _out("foot_sensor_R", "distance"),
		_out("hip_L", "angle"), _out("hip_R", "angle"), _out("knee_L", "angle"), _out("knee_R", "angle"),
		_out("ankle_L", "angle"), _out("ankle_R", "angle"), _out("gyro", "effort"), _out("seat_servo", "angle")])
	var peaks: Array = []
	for name in ["foot_L", "foot_R", "shin_L", "shin_R", "torso"]:
		peaks.append("%s %.0f" % [name, float(stats.get("g_" + name, 0.0))])
		stats["g_" + name] = 0.0
	print("RAMPART:   peak g: ", ", ".join(peaks))
	var flying := 0
	for body in spawner.all_bodies():
		if spawner.is_ordnance(body):
			flying += 1
	if OS.get_environment("RAMPART_SMALL") != "":
		for body in spawner.all_bodies():
			var rb := body as RigidBody3D
			if rb.mass > 2000.0:
				continue
			var pieces: Array = spawner._body_pieces.get(rb, [])
			var first := "?"
			if not pieces.is_empty():
				var rec: Dictionary = grid.get_part(spawner._uid_of(pieces[0]))
				var p: Vector3 = Vector3(rec["pos"]) / 800.0
				first = "%s a%.1f w%.1f h%.1f" % [rec["type"], (320.0 / 4.0) - p.x, 64.0 - p.z, p.y]
			var at := Origin.to_map(rb.global_position)
			print("RAMPART:   small %.2f t, %d pieces, map y %.1f (ground %.1f) %s ord %s frozen %s" % [rb.mass / 1000.0, pieces.size(), at.y,
					float(main.get_node("Terrain").height_at(at.x, at.z)), first, spawner.is_ordnance(rb), rb.freeze])
	if flying != int(stats.get("ordnance", 0)):
		print("RAMPART:   let go so far: %d (was %d)" % [flying, int(stats.get("ordnance", 0))])
		stats["ordnance"] = flying
	if OS.get_environment("RAMPART_SET") != "":
		print("RAMPART:   sign ", spawner._turn_sign, " known ", spawner._turn_sign_known, " ", _setpoint("hip_L"), " | ", _setpoint("knee_L"), " | ", _setpoint("shoulder_L"), " | ", _setpoint("elbow_L"))


func _setpoint(name: String) -> String:
	for t in spawner.turners():
		if int(t["uid"]) == int(uids.get(name, -1)):
			var j: HingeJoint3D = t["joint"]
			return name + " set " + str(snappedf(rad_to_deg(float(t["setpoint"])), 0.1)) + " at " + str(snappedf(rad_to_deg(float(t["angle"])), 0.1)) + " grip " + str(t["grip"]) + " imp " + str(j.get_param(HingeJoint3D.PARAM_MOTOR_MAX_IMPULSE)) + " motor " + str(j.get_flag(HingeJoint3D.FLAG_ENABLE_MOTOR)) + " asked " + str(snappedf(float(t["asked"]), 0.001)) + " spin " + str(snappedf(float(t["spin"]), 0.001))
	return name + " ?"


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
	return absf(_mech_pitch()) < 20.0 and absf(_mech_roll()) < 20.0


func _on_wheels() -> bool:
	return absf(_out("attitude", "pitch")) < 8.0 and absf(_out("attitude", "roll")) < 8.0


## The hardest change of speed (g, over the crash window) each leg body and
## the torso has had since the last log line, from the spawner's record.
func _watch_knocks() -> void:
	for name in ["foot_L", "foot_R", "shin_L", "shin_R", "torso"]:
		var body := _body_of(name)
		if body == null:
			continue
		var history: Array = spawner._speed_history.get(body, [])
		if history.size() < 13:
			continue
		var g: float = ((history[history.size() - 1] as Vector3) - (history[0] as Vector3)).length() / (12.0 / 240.0) / 9.81
		var key: String = "g_" + name
		stats[key] = maxf(float(stats.get(key, 0.0)), g)


func _broken() -> int:
	return _structure_lost()


## How many of the parts it was built with (not counting the missiles on
## its racks, which it fires and reloads) are gone.
func _structure_lost() -> int:
	if not marks.has("structure"):
		var payload := {}
		for g in spawner._reload_gates:
			for uid in spawner._reload_gates[g]["payload"]:
				payload[int(uid)] = true
		var kept: Array = []
		for uid in grid.all_uids():
			if not payload.has(int(uid)):
				kept.append(int(uid))
		marks["structure"] = kept
	var live := {}
	for uid in spawner.live_parts():
		live[int(uid)] = true
	var lost := 0
	for uid in marks["structure"]:
		if not live.has(uid):
			lost += 1
	return lost


## Which bodies are touching something outside the build just now, and what.
func _who_touches() -> void:
	var own := {}
	for body in spawner.all_bodies():
		own[(body as Object).get_instance_id()] = true
	for body in spawner.all_bodies():
		var rb := body as RigidBody3D
		if rb.mass < 100000.0:
			continue
		var state := PhysicsServer3D.body_get_direct_state(rb.get_rid())
		for i in state.get_contact_count():
			if own.has(state.get_contact_collider_id(i)):
				continue
			print("RAMPART:   %.0f t body touches %s at %s" % [rb.mass / 1000.0, str(state.get_contact_collider_object(i)),
					str(rb.global_transform.affine_inverse() * state.get_contact_collider_position(i))])
	for body in spawner._hits:
		if not is_instance_valid(body):
			continue
		var hit: Array = spawner._hits[body]
		if spawner._crash_tick - int(hit[2]) > 30:
			continue
		var rb := body as RigidBody3D
		var point: Vector3 = hit[0]
		var world := Origin.to_map(rb.global_transform * point)
		print("RAMPART:   knock on %.1f t body at %s (map y %.1f, ground %.1f)" % [rb.mass / 1000.0, str(point), world.y,
				float(main.get_node("Terrain").height_at(world.x, world.z))])
		var what: Array = []
		for piece in (spawner._body_pieces.get(rb, []) as Array).slice(0, 4):
			var uid: int = spawner._uid_of(piece)
			var rec: Dictionary = grid.get_part(uid)
			var p: Vector3 = Vector3(rec["pos"]) / 800.0
			what.append("%s a%.1f w%.1f h%.1f" % [rec["type"], (320.0 / 4.0) - p.x, 64.0 - p.z, p.y])
		print("RAMPART:     (it holds ", ", ".join(what), ")")


## What is gone, by type and where it was built (a few).
func _lost() -> String:
	var live := {}
	for uid in spawner.live_parts():
		live[int(uid)] = true
	var gone: Array = []
	for uid in marks.get("structure", grid.all_uids()):
		if not live.has(int(uid)):
			var rec: Dictionary = grid.get_part(uid)
			var p: Vector3 = Vector3(rec["pos"]) / 800.0   # grid units to metres
			gone.append("%s a%.1f w%.1f h%.1f" % [rec["type"], (320.0 / 4.0) - p.x, 64.0 - p.z, p.y])
	var out: Array = []
	for g in gone.slice(0, 12):
		out.append(g)
	return ", ".join(out)


func _run(delta: float) -> bool:
	match mode:
		"bodies":
			return _bodies()
		"drive":
			return _drive()
		"change":
			return _change()
		"walk":
			return _walk()
		"jump":
			return _jump()
		"run":
			return _run_only()
		"raid":
			return _raid()
		"planes":
			return _planes()
		"board":
			return _board()
	return true


## A point in the build's own frame (a back from the nose, w out to the left,
## h up, in metres) where it is now in the world.
func _world_of(a: float, w: float, h: float) -> Vector3:
	var uid := int(uids["torso"])
	var frame: Array = spawner.part_frame(uid)
	var p: Vector3 = Vector3(grid.get_part(uid)["pos"]) / 800.0
	return (frame[0] as Transform3D) * (Vector3(80.0 - a, h, 64.0 - w) - p)


## Where a world point is in the build's own frame: (a, w, h).
func _frame_of(world: Vector3) -> Vector3:
	var uid := int(uids["torso"])
	var frame: Array = spawner.part_frame(uid)
	var p: Vector3 = Vector3(grid.get_part(uid)["pos"]) / 800.0
	var local: Vector3 = (frame[0] as Transform3D).affine_inverse() * world + p
	return Vector3(80.0 - local.x, 64.0 - local.z, local.y)


## Pushes the left stick so the character walks towards a world point.
## Returns its distance across the ground from it.
func _walk_to(target: Vector3) -> float:
	var away: Vector3 = target - player.global_position
	away.y = 0.0
	if away.length() < 0.15:
		return away.length()
	# Slow down near it, as a player would, so as not to overshoot a doorway.
	var push := clampf(away.length() / 1.5, 0.35, 1.0)
	var local: Vector3 = Basis(Vector3.UP, float(player.yaw)).inverse() * away.normalized() * push
	_press("Left stick X (right +)", local.x, 0.1)
	_press("Left stick Y (up +)", -local.z, 0.1)
	return away.length()


## A press of a pad button as a real pad's event: the controller's own
## Y (sit) and View (stand up) buttons are read from events.
func _pad_button(button: JoyButton) -> void:
	for down in [true, false]:
		var ev := InputEventJoypadButton.new()
		ev.device = 0
		ev.button_index = button
		ev.pressed = down
		Input.parse_input_event(ev)


## Getting in on foot: off the seat, out the door, down the ladder; then
## back up the ladder, along the fender, in at the door, and sit with Y.
func _board() -> bool:
	var controller: Node = main.get_node("BuildController")
	if OS.get_environment("RAMPART_TRACE") != "" and Engine.get_physics_frames() % 30 == 0:
		var f := _frame_of(player.global_position)
		print("RAMPART:   stage %d feet a %.2f w %.2f h %.2f floor %s ladder %s" % [stage, f.x, f.y, f.z, str(player.is_on_floor()), str(player._ladder != Vector3.ZERO)])
	match stage:
		0:
			if _in_stage() > 3.0:
				_pad_button(JOY_BUTTON_BACK)
				_next()
		1:
			if _in_stage() > 0.6:
				_check(controller.seat_uid == 0 and not player.seated, "View stands you up")
				var feet: Vector3 = player.global_position
				_check(feet.y > _world_of(10.0, 0.0, 5.4).y, "you stand up inside the cab (feet %.1f m up)" % (feet.y - _world_of(10.0, 0.0, 0.0).y))
				_next()
		2:
			# Walk out: to the doorway, through it, along the fender to its front.
			var route := [_world_of(9.5, -1.4, 5.6), _world_of(9.5, -3.4, 5.9), _world_of(9.4, -5.2, 5.9),
					_world_of(4.4, -6.0, 5.9)]
			var leg := int(stats.get("leg", 0))
			if leg < route.size():
				if _walk_to(route[leg]) < 0.2:
					stats["leg"] = leg + 1
			if leg >= route.size() or _in_stage() > 25.0:
				var feet: Vector3 = player.global_position
				_check(leg >= route.size(), "walks out the door onto the fender (%d of %d legs, feet %.1f m up)" % [leg, route.size(), feet.y - _world_of(4.4, -6.0, 0.0).y])
				_next()
		3:
			# Down the ladder: face it from the top and pull back.
			var below := _world_of(1.4, -6.0, 0.0)
			if _in_stage() < 0.3:
				player.teleport(_world_of(1.6, -6.0, 0.0) + Vector3(0, 0.3, 0), player.yaw)
			elif not stats.has("on"):
				_walk_to(_world_of(3.0, -6.0, 0.0))
				if player._ladder != Vector3.ZERO:
					stats["on"] = true
			else:
				_walk_to(_world_of(3.0, -6.0, 0.0))
			var top_y := _world_of(2.4, -6.0, 6.0).y
			stats["high"] = maxf(float(stats.get("high", -1000.0)), player.global_position.y)
			if player.is_on_floor() and player.global_position.y > top_y - 0.5 or _in_stage() > 15.0:
				_check(stats.has("on"), "gets on the ladder at the fender's front")
				_check(player.global_position.y > top_y - 0.5, "climbs it onto the fender (feet %.1f m up of %.1f)" % [player.global_position.y - below.y, top_y - below.y])
				_next()
		4:
			var route := [_world_of(5.0, -6.0, 5.9), _world_of(9.5, -4.4, 5.9), _world_of(9.5, -3.4, 5.9),
					_world_of(10.0, -1.4, 5.6)]
			var leg := int(stats.get("leg", 0))
			if leg < route.size():
				if _walk_to(route[leg]) < 0.2:
					stats["leg"] = leg + 1
			if leg >= route.size() or _in_stage() > 25.0:
				_check(leg >= route.size(), "walks back along the fender and in at the door (%d of %d legs)" % [leg, route.size()])
				_check(controller.near_seat_uid != 0 or controller._nearest_seat() != 0, "the seat is in reach")
				_pad_button(JOY_BUTTON_Y)
				_next()
		5:
			if _in_stage() > 1.0:
				_check(controller.seat_uid != 0 and player.seated, "Y sits you in the seat")
				_check(_broken() == 0, "nothing broken: %d gone" % _broken())
				return true
	return false


## Stands up and runs (RB) for 15 s, for tuning the run.
func _run_only() -> bool:
	match stage:
		0:
			if _stand_up(2.0):
				marks["run0"] = _here()
				_next()
		1:
			_press("Left stick Y (up +)", 1.0, 0.1)
			_press("RB / R1", 1.0, 0.1)
			stats["worst"] = maxf(float(stats.get("worst", 0.0)), maxf(absf(_mech_pitch()), absf(_mech_roll())))
			if _in_stage() > 15.0:
				var gone := (_here() - (marks["run0"] as Vector3)).dot(RUNWAY_DIR)
				_check(gone > 300.0, "rocket run: %.1f m in 15 s (%.1f km/h), %.0f km/h at the end" % [gone, gone / 15.0 * 3.6, _out("speed_m", "forward") * 3.6])
				_check(float(stats["worst"]) < 20.0, "upright running (worst lean %.1f)" % float(stats["worst"]))
				_check(_broken() == 0, "nothing broken: %d gone" % _broken())
				return true
	return false


func _bodies() -> bool:
	if _in_stage() < 3.0:
		return false
	for name in ["hip_L", "hip_R", "knee_L", "knee_R", "ankle_L", "ankle_R", "shoulder_L", "shoulder_R",
			"elbow_L", "elbow_R", "steer_L", "steer_R", "seat_servo"]:
		var nodes: Array = spawner.part_nodes(int(uids[name]))
		var bodies := {}
		for pair in nodes:
			var collider: Node = (pair as Array)[1]
			if collider != null and collider.get_parent() is RigidBody3D:
				bodies[collider.get_parent()] = true
		_check(bodies.size() == 2, "%s joins two bodies (%d)" % [name, bodies.size()])
	var named := {}
	for name in ["torso", "thigh_L", "shin_L", "foot_L", "upper_L", "fore_L", "thigh_R", "shin_R", "foot_R", "upper_R", "fore_R", "seat"]:
		var body := _body_of(name)
		_check(body != null and not named.has(body), "%s is a body of its own (%.1f t)" % [name, body.mass / 1000.0 if body else 0.0])
		named[body] = name
	_check(_on_wheels(), "sits level on its wheels: pitch %.1f roll %.1f" % [_out("attitude", "pitch"), _out("attitude", "roll")])
	_check(_broken() == 0, "nothing broken")
	var empty := 0
	var sizes := {}
	for g in spawner._reload_gates:
		var n: int = (spawner._reload_gates[g]["payload"] as Array).size()
		sizes[n] = int(sizes.get(n, 0)) + 1
		if n == 0:
			var rec: Dictionary = grid.get_part(g)
			var p: Vector3 = Vector3(rec["pos"]) / 800.0
			print("RAMPART:   empty gate at a%.1f w%.1f h%.1f" % [(320.0 / 4.0) - p.x, 64.0 - p.z, p.y])
			empty += 1
	_check(empty == 0, "every reload gate holds its missile (payload sizes %s)" % str(sizes))
	marks["ground"] = _at("attitude").y
	return true


## Puts it, as built, on the ground at `map_spot` (x, z), facing `along`.
func _teleport(map_spot: Vector3, along: Vector3) -> void:
	var terrain: Node = main.get_node("Terrain")
	var ground: float = terrain.height_at(map_spot.x, map_spot.z)
	var low := INF
	for body in spawner.all_bodies():
		for piece in spawner._body_pieces.get(body, []):
			var rec: Dictionary = spawner.record_of(spawner._uid_of(piece))
			if rec.get("type", "") == "wheel":
				low = minf(low, (body as RigidBody3D).global_position.y - 2.5)
	var drop := chassis.global_position.y - low
	along = along.normalized()
	var basis := Basis(along, Vector3.UP, along.cross(Vector3.UP).normalized())
	var now := Transform3D(chassis.global_transform.basis, chassis.global_position)
	var want := Transform3D(basis, Origin.to_world(Vector3(map_spot.x, ground + drop + 0.3, map_spot.z)))
	spawner.teleport(want * now.affine_inverse())
	start_spot = _here()


## The Wild Horse Island runway: 1,200 m by 45 m, heading 185 degrees.
const RUNWAY_MID := Vector3(-303.0, 0.0, 781.0)
const RUNWAY_DIR := Vector3(-0.0872, 0.0, 0.9962)


func _drive() -> bool:
	match stage:
		0:
			if _in_stage() > 1.0 and not marks.has("moved_out"):
				_teleport(RUNWAY_MID - RUNWAY_DIR * 560.0, RUNWAY_DIR)
				marks["moved_out"] = true
			if _in_stage() > 3.0:
				_next()
		1:
			_press("RT / R2 trigger", 1.0, 0.1)
			if _in_stage() > 12.0:
				marks["v12"] = _out("speed", "forward")
				_check(marks["v12"] > 25.0, "full throttle: %.0f km/h after 12 s" % (marks["v12"] * 3.6))
				_check(_on_wheels(), "stays level: pitch %.1f roll %.1f" % [_out("attitude", "pitch"), _out("attitude", "roll")])
				marks["yaw0"] = _out("attitude", "yaw")
				_next()
		2:
			# A highway bend at speed, kept on the runway's width.
			_press("Left stick X (right +)", 0.5, 0.1)
			if _in_stage() > 4.0:
				var turned := wrapf(_out("attitude", "yaw") - float(marks["yaw0"]), -180.0, 180.0)
				_check(turned > 10.0, "steers right: %.0f degrees in 4 s" % turned)
				_check(_on_wheels(), "upright through the turn: roll %.1f" % _out("attitude", "roll"))
				_next()
		3:
			# A 573 t car on four hub-motor brakes: it slows at about 1.5 m/s^2.
			if not marks.has("v_brake"):
				marks["v_brake"] = _out("speed", "forward")
			_press("LT / L2 trigger", 1.0, 0.1)
			if _in_stage() > 12.0:
				_check(absf(_out("speed", "forward")) < float(marks["v_brake"]) * 0.5, "brakes: %.1f m/s to %.1f m/s in 12 s" % [float(marks["v_brake"]), _out("speed", "forward")])
				_check(_broken() == 0, "nothing broken: %d gone" % _broken())
				return true
	return false


## Stands it up: true once it has been on its feet for `settle` seconds.
func _stand_up(settle: float) -> bool:
	if not marks.has("moved_out") and _in_stage() > 0.5:
		if stand_spot != Vector3.INF:
			_teleport(stand_spot, stand_along)
		else:
			_teleport(RUNWAY_MID - RUNWAY_DIR * 560.0, RUNWAY_DIR)
		marks["moved_out"] = true
	if not marks.has("asked_up"):
		if _in_stage() > 3.0:
			marks["ground"] = _at("attitude").y - 6.05   # the sensor rides on the hood
			_tap("Y / Triangle")
			marks["asked_up"] = clock
		return false
	var since := clock - float(marks["asked_up"])
	if since > 14.0 + settle:
		return true
	return false


func _change() -> bool:
	match stage:
		0:
			if _stand_up(4.0):
				_check(_upright(), "stands upright: pitch %.1f roll %.1f" % [_mech_pitch(), _mech_roll()])
				_check(_head_height() > 24.0, "head up high: %.1f m" % _head_height())
				_check(_broken() == 0, "nothing broken: %d gone" % _broken())
				var drift := Vector2(_moved().x, _moved().z).length()
				print("RAMPART: moved %.1f m while standing up" % drift)
				_next()
		1:
			if _in_stage() > 5.0:
				_check(_upright(), "still standing after 5 s: pitch %.1f roll %.1f" % [_mech_pitch(), _mech_roll()])
				_tap("Y / Triangle")
				_next()
		2:
			if _in_stage() > 20.0:
				_check(_on_wheels(), "back on its wheels: pitch %.1f roll %.1f" % [_out("attitude", "pitch"), _out("attitude", "roll")])
				_check(_broken() == 0, "nothing broken: %d gone" % _broken())
				_next()
		3:
			_press("RT / R2 trigger", 0.6, 0.1)
			if _in_stage() > 6.0:
				_check(_out("speed", "forward") > 8.0, "drives off again: %.0f km/h" % (_out("speed", "forward") * 3.6))
				return true
	return false


func _walk() -> bool:
	match stage:
		0:
			if _stand_up(3.0):
				_check(_upright(), "stands: pitch %.1f roll %.1f" % [_mech_pitch(), _mech_roll()])
				marks["walk0"] = _here()
				_next()
		1:
			_press("Left stick Y (up +)", 1.0, 0.1)
			stats["worst"] = maxf(float(stats.get("worst", 0.0)), maxf(absf(_mech_pitch()), absf(_mech_roll())))
			if _in_stage() > 15.0:
				var gone := _here() - (marks["walk0"] as Vector3)
				var dist := gone.dot(RUNWAY_DIR)   # it faces the way the car was going
				_check(dist > 40.0, "walks: %.1f m in 15 s (%.1f km/h)" % [dist, dist / 15.0 * 3.6])
				_check(_upright(), "upright walking (worst lean %.1f)" % float(stats["worst"]))
				marks["walk1"] = _here()
				_next()
		2:
			_press("Left stick Y (up +)", 1.0, 0.1)
			_press("RB / R1", 1.0, 0.1)
			stats["worst"] = maxf(float(stats.get("worst", 0.0)), maxf(absf(_mech_pitch()), absf(_mech_roll())))
			if _in_stage() > 12.0:
				var gone := _here() - (marks["walk1"] as Vector3)
				var dist := gone.dot(RUNWAY_DIR)
				_check(dist > 120.0, "runs: %.1f m in 12 s (%.1f km/h)" % [dist, dist / 12.0 * 3.6])
				_check(_upright(), "upright running (worst lean %.1f)" % float(stats["worst"]))
				_next()
		3:
			# Lets go: it leans back on its jets until it is down to a walk.
			if _in_stage() > 14.0:
				_check(absf(_out("speed_m", "forward")) < 3.0, "brakes from the run: %.1f m/s after 14 s" % _out("speed_m", "forward"))
				marks["yaw0"] = _out("attitude_m", "yaw")
				_next()
		4:
			_press("Left stick Y (up +)", 0.5, 0.1)
			_press("Left stick X (right +)", 1.0, 0.1)
			if _in_stage() > 6.0:
				var turned := wrapf(_out("attitude_m", "yaw") - float(marks["yaw0"]), -180.0, 180.0)
				_check(turned > 60.0, "turns right: %.0f degrees in 6 s" % turned)
				_check(_upright(), "upright turning")
				_next()
		5:
			if _in_stage() > 8.0:
				_check(absf(_out("speed_m", "forward")) < 2.0, "stops: %.1f m/s" % _out("speed_m", "forward"))
				_check(_upright(), "stands still, upright")
				_check(_broken() == 0, "nothing broken: %d gone" % _broken())
				return true
	return false


func _jump() -> bool:
	match stage:
		0:
			if _stand_up(3.0):
				marks["floor"] = _at("head").y
				_next()
		1:
			_press("LB / L1", 1.0, 0.1)
			stats["top"] = maxf(float(stats.get("top", -999.0)), _at("head").y)
			if _in_stage() > 3.0:
				_next()
		2:
			stats["top"] = maxf(float(stats.get("top", -999.0)), _at("head").y)
			if _in_stage() > 10.0:
				_check(float(stats["top"]) - float(marks["floor"]) > 30.0, "high jump: %.0f m up" % (float(stats["top"]) - float(marks["floor"])))
				_check(_upright(), "lands on its feet: pitch %.1f roll %.1f" % [_mech_pitch(), _mech_roll()])
				_check(_broken() == 0, "nothing broken: %d gone" % _broken())
				marks["long0"] = _here()
				_next()
		3:
			_press("LB / L1", 1.0, 0.1)
			_press("Left stick Y (up +)", 1.0, 0.1)
			if _in_stage() > 2.5:
				_next()
		4:
			if _in_stage() > 10.0:
				var gone := _here() - (marks["long0"] as Vector3)
				var dist := Vector2(gone.x, gone.z).length()
				_check(dist > 60.0, "long jump: %.0f m" % dist)
				_check(_upright(), "lands on its feet: pitch %.1f roll %.1f" % [_mech_pitch(), _mech_roll()])
				_check(_broken() == 0, "nothing broken: %d gone" % _broken())
				return true
	return false


# --- Fights ---------------------------------------------------------------

## The enemies' nodes, and the world set up for a fight.
func _fight_setup(with_wanted: bool) -> void:
	base = main.get_node("MilitaryBase")
	jets = main.get_node("EnemyJets")
	fire = main.get_node("EnemyFire")
	sites = main.get_node("GroundTargets")
	wanted = main.get_node("Wanted")
	var EnemyJets = load("res://scripts/enemy_jets.gd")
	var EnemyFire = load("res://scripts/enemy_fire.gd")
	var Wanted = load("res://scripts/wanted.gd")
	EnemyJets.enabled = true
	EnemyFire.enabled = true
	Wanted.enabled = with_wanted
	var Blimps = load("res://scripts/blimps.gd")
	Blimps.enabled = false
	player.damage_enabled = true
	marks["fight_parts"] = spawner.live_parts().size()
	player.hurt_taken.connect(func(amount: float) -> void:
		var cause: String = str(player.last_hurt_cause)
		stats["hurt_" + cause] = float(stats.get("hurt_" + cause, 0.0)) + amount
		if amount >= 3.0:
			print("RAMPART:   hurt %.0f by %s at t %.1f" % [amount, cause, clock]))


func _base_point(local: Vector2) -> Vector3:
	var spot: Vector2 = base.CENTRE + local
	return Vector3(spot.x, 0.0, spot.y)


func _base_down() -> Array:
	var down: Array = []
	var pieces: Dictionary = base.pieces()
	for key in pieces:
		if bool((pieces[key] as Array)[1]):
			down.append(key)
	return down


func _air_near(reach: float) -> int:
	var here := _here()
	var count := 0
	for target in jets.air_targets():
		var at: Vector3 = Origin.to_map((target as Dictionary)["position"])
		if at.distance_to(here) < reach:
			count += 1
	return count


func _fight_log() -> void:
	hp_low = minf(hp_low, float(player.hp))
	if OS.get_environment("RAMPART_MSL") != "" and clock >= float(stats.get("next_msl", 0.0)):
		stats["next_msl"] = clock + 0.25
		var targets: Array = jets.air_targets()
		var jet_at := Vector3.INF if targets.is_empty() else Origin.to_map((targets[0] as Dictionary)["position"])
		var shown := 0
		for body in spawner.all_bodies():
			var rb := body as RigidBody3D
			if not spawner.is_ordnance(rb) or shown >= 3:
				continue
			shown += 1
			var at := Origin.to_map(rb.global_position)
			print("RAMPART:     missile t %.2f at %s v %s (%.0f m/s), to jet %.0f m, ground %.0f" % [clock, str(at.round()), str(rb.linear_velocity.round()),
					rb.linear_velocity.length(), at.distance_to(jet_at), float(main.get_node("Terrain").height_at(at.x, at.z))])
		if jet_at != Vector3.INF:
			print("RAMPART:     jet at %s" % str(jet_at.round()))
	if clock >= float(stats.get("next_fight_log", 0.0)):
		stats["next_fight_log"] = clock + 2.0
		print("RAMPART:   fight t %.0f: stage %d, wanted %d, base pieces down %d, garrison %d, jets %d (near %d), shot down %d, enemy rounds %d missiles %d, parts lost %d, hp %.0f" % [
				clock, stage, int(wanted.level), _base_down().size(), int(base.garrison()), int(jets.jet_count()), _air_near(15000.0),
				int(jets.stats["shot_down"]), int(fire.stats.get("rounds", 0)), int(fire.stats.get("missiles", 0)),
				_structure_lost(), float(player.hp)])


## The flattest 50 m square just outside the base's south fence (map).
func _flat_spot() -> Vector3:
	var terrain: Node = main.get_node("Terrain")
	var best := Vector3.ZERO
	var best_spread := INF
	for zi in 5:
		for xi in 17:
			var local := Vector2(-500.0 + xi * 50.0, 480.0 + zi * 25.0)
			if absf(local.x) < 60.0:
				continue   # clear of the gate
			var centre := _base_point(local)
			var low := INF
			var high := -INF
			for dx in [-25.0, 0.0, 25.0]:
				for dz in [-25.0, 0.0, 25.0]:
					var h: float = terrain.height_at(centre.x + dx, centre.z + dz)
					low = minf(low, h)
					high = maxf(high, h)
			if high - low < best_spread:
				best_spread = high - low
				best = centre
	print("RAMPART:   standing up at %s (ground varies %.1f m)" % [str(best.round()), best_spread])
	return best


## The test pilot aims: a camera of its own at the Rampart's head, looking
## at the nearest of the base's vehicles (or jets, when `air`), so the
## crosshair (the middle of the screen) is on it.
func _aim_at_nearest(air: bool) -> void:
	if not is_instance_valid(chassis):
		return
	var head := chassis.global_position + Vector3.UP * 12.0
	var best := Vector3.INF
	var best_d := INF
	var list: Array = jets.air_targets() if air else sites.ground_targets()
	for target in list:
		var at: Vector3 = (target as Dictionary)["position"]
		var d := at.distance_to(head)
		if d < best_d and d < 3000.0:
			best_d = d
			best = at
	if best == Vector3.INF:
		return
	if not marks.has("aim_cam"):
		var cam := Camera3D.new()
		cam.far = 20000.0
		main.add_child(cam)
		marks["aim_cam"] = cam
	var camera: Camera3D = marks["aim_cam"]
	camera.make_current()
	camera.look_at_from_position(head, best, Vector3.UP)


func _raid() -> bool:
	if stage > 0:
		_fight_log()
	if stage == 2:
		_aim_at_nearest(false)
	match stage:
		0:
			if not marks.has("fight"):
				_fight_setup(true)
				marks["fight"] = true
				# Just south of the south fence, on the flattest ground there,
				# facing north into the base.
				stand_spot = _flat_spot()
				stand_along = Vector3(0, 0, -1)
			if _stand_up(2.0):
				_check(_upright(), "stands up outside the base: pitch %.1f roll %.1f" % [_mech_pitch(), _mech_roll()])
				marks["garrison0"] = int(base.garrison())
				marks["parts_in"] = (marks["structure"] as Array).size() if marks.has("structure") else 1000
				_next()
		1:
			# In on its jets, over the fence.
			_press("RB / R1", 1.0, 0.1)
			_press("Left stick Y (up +)", 0.6, 0.1)
			var inside: Vector3 = (_here() - _base_point(Vector2.ZERO))
			if inside.z < 250.0 or _in_stage() > 20.0:
				_check(inside.z < 430.0, "gets inside the fence (%.0f m from the middle)" % Vector2(inside.x, inside.z).length())
				_next()
		2:
			# Lets it settle, then the guns all through, the chest salvo and
			# its ripple (arms down), then the arms up and the fists; turning
			# slowly across the base.
			_press("A / Cross", 1.0, 0.1)
			if _in_stage() > 2.0 and not marks.has("salvo"):
				_tap("D-pad down")
				marks["salvo"] = true
			if _in_stage() > 3.0 and _in_stage() < 14.0:
				_press("X / Square", 1.0, 0.1)
			if _in_stage() > 15.0:
				_press("LT / L2 trigger", 1.0, 0.1)
				_press("RT / R2 trigger", 1.0, 0.1)
			if _in_stage() > 3.0:
				_press("Left stick X (right +)", 0.35 if fmod(_in_stage(), 16.0) < 8.0 else -0.35, 0.1)
			if _air_near(12000.0) > 0 and not marks.has("aa"):
				_tap("D-pad up")
				marks["aa"] = clock
				print("RAMPART:   anti-air barrage away at t %.0f" % clock)
			if fmod(_in_stage(), 7.0) < 0.05:
				_tap("B / Circle")
			if _in_stage() > 30.0:
				marks["down"] = _base_down()
				print("RAMPART:   base pieces down: ", marks["down"])
				var knocked := int(marks.get("garrison0", 28)) - int(base.garrison())
				var downed := int(jets.stats["shot_down"])
				_check((marks["down"] as Array).size() + knocked + downed >= 8, "takes on the base: %d of its %d pieces down, %d of its garrison and %d jets knocked out" % [
						(marks["down"] as Array).size(), base.pieces().size(), knocked, downed])
				_check(int(wanted.level) >= 4, "the base answers: wanted level %d" % int(wanted.level))
				marks["yaw_turn"] = _out("attitude_m", "yaw")
				_next()
		3:
			# Turns round (toward the south, the way it came).
			var heading: float = fposmod(_out("attitude_m", "yaw"), 360.0)
			_press("Left stick X (right +)", 1.0, 0.1)
			if fmod(_in_stage(), 7.0) < 0.05:
				_tap("B / Circle")
			if absf(wrapf(heading - 180.0, -180.0, 180.0)) < 15.0 or _in_stage() > 15.0:
				marks["escape0"] = _here()
				_next()
		4:
			# And runs for it.
			_press("RB / R1", 1.0, 0.1)
			_press("Left stick Y (up +)", 1.0, 0.1)
			if fmod(_in_stage(), 7.0) < 0.05:
				_tap("B / Circle")
			if _in_stage() > 40.0:
				var from_base: float = Vector2(_here().x, _here().z).distance_to(base.CENTRE)
				var lost: int = _structure_lost()
				_check(from_base > 1500.0, "gets away: %.0f m from the base" % from_base)
				_check(is_instance_valid(chassis), "still in one piece")
				_check(lost < int(marks["parts_in"]) / 10, "minor damage only: %d of %d parts lost (%s)" % [lost, int(marks["parts_in"]), _lost()])
				_check(hp_low > 0.0, "you live through it (lowest health %.0f)" % hp_low)
				var hurts: Array = []
				for key in stats:
					if str(key).begins_with("hurt_"):
						hurts.append("%s %.0f" % [str(key).substr(5), float(stats[key])])
				print("RAMPART:   health taken by: ", ", ".join(hurts))
				print("RAMPART:   wanted level leaving: %d, jets shot down %d, garrison left %d" % [int(wanted.level), int(jets.stats["shot_down"]), int(base.garrison())])
				return true
	return false


func _planes() -> bool:
	if stage > 0:
		_fight_log()
	match stage:
		0:
			if not marks.has("fight"):
				_fight_setup(false)
				marks["fight"] = true
			if _stand_up(2.0):
				var count := int(OS.get_environment("RAMPART_JETS")) if OS.get_environment("RAMPART_JETS") != "" else 1
				var kind := OS.get_environment("RAMPART_JET_KIND") if OS.get_environment("RAMPART_JET_KIND") != "" else "MiG-29"
				var here := _here()
				# Coming at it from 9 km off its nose, 2 km up.
				var from := here + RUNWAY_DIR * 9000.0 + Vector3(0, 2000, 0)
				var heading := atan2(-RUNWAY_DIR.x, RUNWAY_DIR.z)
				jets.add_flight(from, heading, count, true, kind)
				marks["jets_up"] = count
				_structure_lost()
				marks["parts_in"] = (marks["structure"] as Array).size()
				print("RAMPART:   %d %s coming from 9 km" % [count, kind])
				for node in main.get_tree().get_nodes_in_group("air_targets"):
					for t in node.air_targets():
						print("RAMPART:     air target %s: %s at %.0f m" % [node.name, str(t.get("name", "?")), Origin.to_map(t["position"]).distance_to(here)])
				_next()
		1:
			_press("A / Cross", 1.0, 0.1)
			if _air_near(12000.0) > 0 and not marks.has("aa"):
				_tap("D-pad up")
				marks["aa"] = clock
				print("RAMPART:   anti-air barrage away at t %.0f" % clock)
			if fmod(_in_stage(), 6.0) < 0.05:
				_tap("B / Circle")
			if int(jets.stats["shot_down"]) >= int(marks["jets_up"]) or _in_stage() > 60.0:
				var lost: int = _structure_lost()
				_check(int(jets.stats["shot_down"]) >= int(marks["jets_up"]), "shoots down %d of %d jets in %.0f s" % [int(jets.stats["shot_down"]), int(marks["jets_up"]), _in_stage()])
				_check(lost < int(marks["parts_in"]) / 20, "hardly scratched: %d parts lost (%s)" % [lost, _lost()])
				_check(_upright(), "still standing")
				return true
	return false
