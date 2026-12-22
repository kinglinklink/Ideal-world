extends SceneTree
## Tests the Kestrel: tools/make_kestrel.py's car that stands up into a mech.
##     godot --headless --path . -s tools/kestrel_test.gd -- <mode>
## bodies: spawned as a jet, every joint joins two different bodies and the
##   jet sits level on its four wheels.
## drive: taxis on a little throttle, steers, brakes with the throttle shut.
## change: Y: it stands up, upright on its feet; Y again: back on its wheels.
## Flight (KESTREL_HEIGHT, KESTREL_SPEED):
## takeoff: from the Wild Horse Island runway, full afterburner, rotate, climb.
## top: the Dart's own speed course (tools/racer_test.gd top): from the map's
##   south-west corner at 300 m/s, 200 m over the highest ground on the
##   diagonal, full afterburner, the height held: its top speed.
## bench: the F-35 benchmark's turns (tools/f35_test.gd bench): turn, pitch,
##   roll and yaw at 250 m/s from 3000 m, and a fast turn at 600 m/s.
## airchange: flying at 250 m/s 600 m up, Y: it swings upright and comes down
##   on its feet; then a jump and Y: a jet again, flying away.
## dogfight: flying at 2000 m, KESTREL_JETS MiG-29s (2) coming from 8 km: the
##   test pilot turns onto each, fires the anti-air barrage and the guns.
## strike: as a jet over the military base at 300 m, the belly barrage into
##   it, the anti-air barrage at the jets that come, away at full burner.
## walk: stands up, walks forward, runs, turns, stops.
## jump: stands up, a high jump, then a long jump, landing on its feet.
## raid: outside the military base's south fence, with the wanted system on:
##   stands up, runs in on its jets, empties its chest barrage, guns and
##   fists into the base, fires the anti-air barrage at any jets that come,
##   smokes itself, turns and runs for it. How much of the base came down,
##   what it lost, and how far it got.
## board: getting in and out on foot (see _board), KESTREL_TRACE to follow,
##   KESTREL_KEYS=1 with the keyboard's Space and E for the pad's View and Y.
## planes: on the Wild Horse Island runway, standing, a MiG-29 coming for
##   it (KESTREL_JETS for more, KESTREL_JET_KIND for another kind): the
##   anti-air barrage and the guns against it.
## Prints KESTREL: ok / FAIL lines, and a log line every half second
## (KESTREL_LOGDT sets how often). KESTREL_FILE / KESTREL_NAMES point it at
## another build.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const FailureLog = preload("res://scripts/failure_log.gd")
const Combat = preload("res://scripts/combat.gd")
const MapInfo = preload("res://scripts/map_info.gd")

var main: Node
var spawner: Node
var grid: Node
var player: Node
var frame := 0
var mode := ""
var file := "res://saves/Kestrel.json"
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
	if OS.get_environment("KESTREL_FILE") != "":
		file = OS.get_environment("KESTREL_FILE")
	var names_path := OS.get_environment("KESTREL_NAMES") if OS.get_environment("KESTREL_NAMES") != "" else ProjectSettings.globalize_path("res://tools/kestrel.names.json")
	names = JSON.parse_string(FileAccess.get_file_as_string(names_path))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("KESTREL: ", "ok    " if ok else "FAIL  ", text)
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
		var save_name := "_kestrel_test_%d" % OS.get_process_id()
		DirAccess.copy_absolute(ProjectSettings.globalize_path(file) if file.begins_with("res://") else file, SaveManager.path_for(save_name))
		var result: Dictionary = SaveManager.load_build(grid, save_name)
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("KESTREL: loaded ", result)
		_map_uids()
		main.get_node("BuildController").toggle_spawn()
		chassis = _body_of("torso")
		var total := 0.0
		for body in spawner.all_bodies():
			total += (body as RigidBody3D).mass
		print("KESTREL: %d bodies, %d parts, %.1f t, torso %.1f t" % [spawner.all_bodies().size(),
				spawner.live_parts().size(), total / 1000.0, chassis.mass / 1000.0])
		print("KESTREL: seated ", main.get_node("BuildController").sit_in(spawner))
		player.damage_enabled = false
		if OS.get_environment("KESTREL_NO_CRASH") != "":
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
		if logged < entries.size() and OS.get_environment("KESTREL_WHO") != "":
			_who_touches()
			print("KESTREL:   lost so far: ", _lost())
		while logged < entries.size():
			print("KESTREL: failure log t %.1f: %s" % [clock, entries[logged]["text"]])
			logged += 1
	if not is_instance_valid(chassis):
		_check(false, "the torso is still there")
		print("KESTREL: %d failures" % failures)
		return true
	clock += delta
	_watch_knocks()
	_hold_inputs()
	if clock >= next_log:
		next_log = clock + float(OS.get_environment("KESTREL_LOGDT") if OS.get_environment("KESTREL_LOGDT") != "" else "0.5")
		_log()
	if not marks.has("wall0"):
		marks["wall0"] = Time.get_ticks_usec()
		marks["ticks0"] = Engine.get_physics_frames()
	if _run(delta):
		var wall := float(Time.get_ticks_usec() - int(marks["wall0"])) / 1.0e6
		var ticks := Engine.get_physics_frames() - int(marks["ticks0"])
		print("KESTREL: %d physics ticks (%.0f s of game) took %.0f s here: %.2f ms a tick" % [ticks, ticks / 240.0, wall, wall * 1000.0 / maxf(ticks, 1)])
		Gamepad.fake = {}
		if _broken() > 0:
			print("KESTREL: lost: ", _lost())
		print("KESTREL: %d failures" % failures)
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
	print("KESTREL: t %5.2f b%d | head %5.1f m | mech pitch %6.1f roll %6.1f | car pitch %6.1f roll %6.1f yaw %6.1f | fwd %6.2f up %5.2f | moved %7.2f %7.2f %6.2f | feet %5.2f %5.2f | hip %6.1f %6.1f knee %6.1f %6.1f ankle %6.1f %6.1f | gyro %4.2f | seat %6.1f" % [
		clock, spawner.all_bodies().size(), _head_height(), _mech_pitch(), _mech_roll(), _out("attitude", "pitch"), _out("attitude", "roll"),
		yaw, fwd, up, travel.x, travel.z, travel.y,
		_out("foot_sensor_L", "distance"), _out("foot_sensor_R", "distance"),
		_out("hip_L", "angle"), _out("hip_R", "angle"), _out("knee_L", "angle"), _out("knee_R", "angle"),
		_out("ankle_L", "angle"), _out("ankle_R", "angle"), _out("gyro", "effort"), _out("seat_servo", "angle")])
	var peaks: Array = []
	for name in ["foot_L", "foot_R", "shin_L", "shin_R", "torso"]:
		peaks.append("%s %.0f" % [name, float(stats.get("g_" + name, 0.0))])
		stats["g_" + name] = 0.0
	print("KESTREL:   peak g: ", ", ".join(peaks))
	var flying := 0
	for body in spawner.all_bodies():
		if spawner.is_ordnance(body):
			flying += 1
	if OS.get_environment("KESTREL_SMALL") != "":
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
			print("KESTREL:   small %.2f t, %d pieces, map y %.1f (ground %.1f) %s ord %s frozen %s" % [rb.mass / 1000.0, pieces.size(), at.y,
					float(main.get_node("Terrain").height_at(at.x, at.z)), first, spawner.is_ordnance(rb), rb.freeze])
	if flying != int(stats.get("ordnance", 0)):
		print("KESTREL:   let go so far: %d (was %d)" % [flying, int(stats.get("ordnance", 0))])
		stats["ordnance"] = flying
	if OS.get_environment("KESTREL_SET") != "":
		print("KESTREL:   sign ", spawner._turn_sign, " known ", spawner._turn_sign_known, " ", _setpoint("hip_L"), " | ", _setpoint("knee_L"), " | ", _setpoint("shoulder_L"), " | ", _setpoint("elbow_L"))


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
		if rb.mass < float(OS.get_environment("KESTREL_WHO_MIN") if OS.get_environment("KESTREL_WHO_MIN") != "" else "100000"):
			continue
		var state := PhysicsServer3D.body_get_direct_state(rb.get_rid())
		for i in state.get_contact_count():
			if own.has(state.get_contact_collider_id(i)):
				continue
			print("KESTREL:   %.0f t body touches %s at %s" % [rb.mass / 1000.0, str(state.get_contact_collider_object(i)),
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
		print("KESTREL:   knock on %.1f t body at %s (map y %.1f, ground %.1f)" % [rb.mass / 1000.0, str(point), world.y,
				float(main.get_node("Terrain").height_at(world.x, world.z))])
		var what: Array = []
		for piece in (spawner._body_pieces.get(rb, []) as Array).slice(0, 4):
			var uid: int = spawner._uid_of(piece)
			var rec: Dictionary = grid.get_part(uid)
			var p: Vector3 = Vector3(rec["pos"]) / 800.0
			what.append("%s a%.1f w%.1f h%.1f" % [rec["type"], (320.0 / 4.0) - p.x, 64.0 - p.z, p.y])
		print("KESTREL:     (it holds ", ", ".join(what), ")")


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


const CHANGE_WAIT := 20.0


func _run(delta: float) -> bool:
	match mode:
		"takeoff":
			return _takeoff()
		"top":
			return _top()
		"bench":
			return _bench()
		"airchange":
			return _airchange()
		"dogfight":
			return _dogfight()
		"strike":
			return _strike()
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
	var push := clampf(away.length() / 1.5, 0.35, 1.0)
	var local: Vector3 = Basis(Vector3.UP, float(player.yaw)).inverse() * away.normalized() * push
	_press("Left stick X (right +)", local.x, 0.1)
	_press("Left stick Y (up +)", -local.z, 0.1)
	return away.length()


## A press of a pad button as a real pad's event: the controller's own
## Y (sit) and View (stand up) buttons are read from events.
func _key_event(code: Key, down: bool) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.physical_keycode = code
	key.pressed = down
	Input.parse_input_event(key)


func _pad_button(button: JoyButton) -> void:
	if OS.get_environment("KESTREL_KEYS") != "" and button in [JOY_BUTTON_BACK, JOY_BUTTON_Y]:
		# The keyboard's own: Space stands you up (read as held, so it is
		# let go a moment later, in _board), E sits you down.
		var code := KEY_SPACE if button == JOY_BUTTON_BACK else KEY_E
		_key_event(code, true)
		marks["key_up"] = code
		marks["key_up_at"] = clock + 0.15
		return
	for down in [true, false]:
		var ev := InputEventJoypadButton.new()
		ev.device = 0
		ev.button_index = button
		ev.pressed = down
		Input.parse_input_event(ev)


func _walk_route(route: Array) -> int:
	var leg := int(stats.get("leg", 0))
	if leg < route.size():
		if _walk_to(_world_of(route[leg][0], route[leg][1], route[leg][2])) < 0.2:
			stats["leg"] = leg + 1
			return leg + 1
	return leg


## Getting in and out on foot. As a jet: off the seat (the pad's View), out
## the canopy's doorway, along the wing root to the right intake, down and
## back up its ladder, in again, and sit (the pad's Y). Then standing as
## the mech: off the seat inside the cockpit, back on with Y, and down
## again as a jet. KESTREL_TRACE prints where the character is.
func _board() -> bool:
	var controller: Node = main.get_node("BuildController")
	if marks.has("key_up_at") and clock >= float(marks["key_up_at"]):
		_key_event(int(marks["key_up"]), false)
		marks.erase("key_up_at")
	if OS.get_environment("KESTREL_TRACE") != "" and marks.has("key_up_at"):
		print("KESTREL:   key %d held: seat request %s, near seat %d, focus %s" % [int(marks["key_up"]), str(controller._seat_request),
				int(controller.near_seat_uid), str(main.get_viewport().gui_get_focus_owner())])
	stats["trace_n"] = int(stats.get("trace_n", 0)) + 1
	if OS.get_environment("KESTREL_TRACE") != "" and int(stats["trace_n"]) % 30 == 0:
		var f := _frame_of(player.global_position)
		print("KESTREL:   stage %d leg %d feet a %.2f w %.2f h %.2f floor %s ladder %s seated %s v %.2f" % [stage, int(stats.get("leg", 0)), f.x, f.y, f.z,
				str(player.is_on_floor()), str(player._ladder != Vector3.ZERO), str(player.seated), player.velocity.length()])
	match stage:
		0:
			if _in_stage() > 3.0:
				_pad_button(JOY_BUTTON_BACK)
				_next()
		1:
			if _in_stage() > 0.6:
				var f := _frame_of(player.global_position)
				_check(controller.seat_uid == 0 and not player.seated, "View stands you up")
				_check(f.z > 2.3 and f.z < 3.6 and absf(f.y) < 1.0 and f.x > 9.6 and f.x < 11.6,
						"you stand up in the cockpit, down in the body (a %.1f w %.1f h %.1f)" % [f.x, f.y, f.z])
				stats.erase("leg")
				_next()
		2:
			# Off the seat's front, up the shaft's ladder into the room under
			# the canopy, out the doorway, forward along the wing root beside
			# the missile pack, and down onto the intake.
			var route := [[10.0, 0.0, 2.4], [9.0, 0.0, 5.15], [8.6, -1.9, 5.15], [7.4, -3.55, 5.15],
					[5.3, -3.6, 5.15], [5.3, -4.5, 4.75]]
			var leg := _walk_route(route)
			if leg >= route.size() or _in_stage() > 30.0:
				var f := _frame_of(player.global_position)
				_check(leg >= route.size(), "climbs the shaft, walks out the doorway and along the wing root to the ladder (%d of %d legs, at a %.1f w %.1f h %.1f)" % [
						leg, route.size(), f.x, f.y, f.z])
				_next()
		3:
			# Down to the ground by the ladder's foot, then up it.
			if _in_stage() < 0.3:
				player.teleport(_world_of(5.6, -6.0, 0.3), player.yaw)
			elif not stats.has("on"):
				_walk_to(_world_of(5.6, -4.0, 0.3))
				if player._ladder != Vector3.ZERO:
					stats["on"] = true
			else:
				_walk_to(_world_of(5.6, -4.0, 0.3))
			var top_y := _world_of(5.6, -4.5, 4.75).y
			if player.is_on_floor() and player.global_position.y > top_y - 0.3 or _in_stage() > 15.0:
				_check(stats.has("on"), "gets on the ladder from the ground")
				_check(player.global_position.y > top_y - 0.3, "climbs it onto the intake (feet %.1f m up of %.1f)" % [
						player.global_position.y - _world_of(5.6, -6.0, 0.0).y, top_y - _world_of(5.6, -6.0, 0.0).y])
				stats.erase("leg")
				_next()
		4:
			if OS.get_environment("KESTREL_TRACE") != "" and int(stats["trace_n"]) % 60 == 0:
				var here: Transform3D = player.global_transform
				var to: Vector3 = _world_of(5.3, -3.6, 5.15) - player.global_position
				to.y = 0.0
				var fwd := to.normalized() * 0.05
				var c1 := KinematicCollision3D.new()
				var hit_f: bool = player.test_move(here, fwd, c1)
				var c2 := KinematicCollision3D.new()
				var hit_u: bool = player.test_move(here, Vector3(0, 0.55, 0), c2)
				var c3 := KinematicCollision3D.new()
				var hit_rf: bool = player.test_move(here.translated(Vector3(0, 0.55, 0)), fwd, c3)
				print("KESTREL:   step test fwd %s %s n %s | up %s %s at %s | raised fwd %s %s" % [str(hit_f), str(c1.get_collider()) if hit_f else "", str(c1.get_normal()) if hit_f else "",
						str(hit_u), str(c2.get_collider()) if hit_u else "", str(_frame_of(c2.get_position())) if hit_u else "", str(hit_rf), str(c3.get_collider()) if hit_rf else ""])
			var route := [[5.3, -4.4, 4.75], [5.3, -3.6, 5.15], [7.4, -3.55, 5.15], [8.6, -1.9, 5.15],
					[9.0, 0.0, 5.15], [10.2, 0.0, 5.15]]
			var leg := _walk_route(route)
			if leg >= route.size() and not stats.has("in_at"):
				stats["in_at"] = _in_stage()
			if leg >= route.size() and _in_stage() - float(stats.get("in_at", 1e9)) > 1.5 or _in_stage() > 30.0:
				var f := _frame_of(player.global_position)
				_check(leg >= route.size(), "walks back in at the doorway and drops down the shaft (%d of %d legs, at a %.1f w %.1f h %.1f, health %.0f)" % [
						leg, route.size(), f.x, f.y, f.z, float(player.hp)])
				_check(controller._nearest_seat() != 0, "the seat is in reach")
				_pad_button(JOY_BUTTON_Y)
				_next()
		5:
			if _in_stage() > 1.0:
				_check(controller.seat_uid != 0 and player.seated, "Y sits you in the seat")
				_tap("Y / Triangle")
				_next()
		6:
			# Standing up as the mech, then off the seat inside the cockpit.
			if _in_stage() > CHANGE_WAIT:
				_check(_phase() > 0.99, "stands up as the mech (change %.2f)" % _phase())
				_pad_button(JOY_BUTTON_BACK)
				_next()
		7:
			if _in_stage() > 1.5:
				var f := _frame_of(player.global_position)
				var ground_h: float = player.global_position.y - float(main.get_node("Terrain").height_at(player.global_position.x, player.global_position.z))
				_check(not player.seated and f.x > 6.0 and f.x < 12.5 and absf(f.y) < 1.4 and f.z > 2.2 and f.z < 7.6,
						"standing as the mech, you stay inside the cockpit (a %.1f w %.1f h %.1f, %.0f m up)" % [f.x, f.y, f.z, ground_h])
				_check(controller._nearest_seat() != 0, "the seat is still in reach")
				_pad_button(JOY_BUTTON_Y)
				_next()
		8:
			if _in_stage() > 1.0:
				_check(controller.seat_uid != 0 and player.seated, "Y sits you back in")
				_tap("Y / Triangle")
				_next()
		9:
			if _in_stage() > CHANGE_WAIT:
				_check(_phase() < 0.02, "lies back down as a jet (change %.2f)" % _phase())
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
				# The run leans it forward into a 24 degree skim on purpose.
				_check(float(stats["worst"]) < 30.0, "upright running (worst lean %.1f, the skim is 24)" % float(stats["worst"]))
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
	if OS.get_environment("KESTREL_WHO_MIN") != "":
		_who_touches()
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
			print("KESTREL:   empty gate at a%.1f w%.1f h%.1f" % [(320.0 / 4.0) - p.x, 64.0 - p.z, p.y])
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
				low = minf(low, (body as RigidBody3D).global_position.y - 1.2)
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
			_press("RT / R2 trigger", 0.12 if _out("speed", "forward") < 12.0 else 0.0, 0.1)
			if _in_stage() > 10.0:
				marks["v12"] = _out("speed", "forward")
				_check(marks["v12"] > 8.0, "taxis on a little throttle: %.0f km/h after 10 s" % (marks["v12"] * 3.6))
				_check(_on_wheels(), "stays level: pitch %.1f roll %.1f" % [_out("attitude", "pitch"), _out("attitude", "roll")])
				marks["yaw0"] = _out("attitude", "yaw")
				_next()
		2:
			# A turn while taxiing.
			_press("RT / R2 trigger", 0.1 if _out("speed", "forward") < 12.0 else 0.0, 0.1)
			_press("Left stick X (right +)", 1.0, 0.1)
			if fmod(_in_stage(), 1.0) < 0.01:
				print("KESTREL:   steering %.1f %.1f at %.1f m/s, yaw %.1f" % [_out("steer_L", "angle"), _out("steer_R", "angle"), _out("speed", "forward"), _out("attitude", "yaw")])
				var fm := _body_of("front_motor_L")
				var up := _body_of("upper_L")
				if fm != null and up != null:
					print("KESTREL:     front motor body %.1f t, its x %s vs arm x %s, torso x %s, w %s" % [fm.mass / 1000.0, str(fm.global_transform.basis.x.snapped(Vector3.ONE * 0.01)), str(up.global_transform.basis.x.snapped(Vector3.ONE * 0.01)), str(chassis.global_transform.basis.x.snapped(Vector3.ONE * 0.01)), str(fm.angular_velocity.snapped(Vector3.ONE * 0.01))])
			if _in_stage() > 8.0:
				var turned := wrapf(_out("attitude", "yaw") - float(marks["yaw0"]), -180.0, 180.0)
				_check(turned > 30.0, "steers right: %.0f degrees in 8 s" % turned)
				_check(_on_wheels(), "upright through the turn: roll %.1f" % _out("attitude", "roll"))
				_next()
		3:
			# The throttle shut: the wheel brakes.
			if not marks.has("v_brake"):
				marks["v_brake"] = _out("speed", "forward")
			if _in_stage() > 12.0:
				_check(absf(_out("speed", "forward")) < maxf(0.5, float(marks["v_brake"]) * 0.5), "brakes with the throttle shut: %.1f m/s to %.1f m/s in 12 s" % [float(marks["v_brake"]), _out("speed", "forward")])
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
			marks["ground"] = _at("attitude").y - 5.3   # the sensor rides on its back
			_tap("Y / Triangle")
			marks["asked_up"] = clock
		return false
	var since := clock - float(marks["asked_up"])
	if since > 12.0 + settle:
		return true
	return false


func _change() -> bool:
	match stage:
		0:
			if _stand_up(4.0):
				_check(_upright(), "stands upright: pitch %.1f roll %.1f" % [_mech_pitch(), _mech_roll()])
				_check(_head_height() > 22.0, "head up high: %.1f m" % _head_height())
				_check(_broken() == 0, "nothing broken: %d gone" % _broken())
				var drift := Vector2(_moved().x, _moved().z).length()
				print("KESTREL: moved %.1f m while standing up" % drift)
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
	spawner.part_destroyed.connect(_on_lost_part)
	player.hurt_taken.connect(func(amount: float) -> void:
		var cause: String = str(player.last_hurt_cause)
		stats["hurt_" + cause] = float(stats.get("hurt_" + cause, 0.0)) + amount
		if amount >= 3.0:
			print("KESTREL:   hurt %.0f by %s at t %.1f" % [amount, cause, clock]))


## Fights: where its own parts are lost (not the missiles it lets go), and
## what was flying near, to find what broke them.
func _on_lost_part(uid: int, type: String, at: Vector3, _props: Dictionary) -> void:
	if spawner.is_dropped_payload(uid) or int(stats.get("lost_logged", 0)) > 40:
		return
	stats["lost_logged"] = int(stats.get("lost_logged", 0)) + 1
	var seat_at := Vector3.INF
	var frame_and_body: Array = spawner.part_frame(int(uids.get("seat", 0)))
	if not frame_and_body.is_empty():
		seat_at = (frame_and_body[0] as Transform3D).origin
	var rec: Dictionary = grid.get_part(uid)
	var p: Vector3 = Vector3(rec.get("pos", Vector3.ZERO)) / 800.0
	if rec.is_empty():
		# A part added after the spawn (a reloaded missile): where it is in
		# the build, from the torso's frame now.
		var torso_uid := int(uids.get("torso", 0))
		var t_rec: Dictionary = grid.get_part(torso_uid)
		var t_frame: Array = spawner.part_frame(torso_uid)
		if not t_rec.is_empty() and not t_frame.is_empty():
			p = Vector3(t_rec.get("pos", Vector3.ZERO)) / 800.0 + (t_frame[0] as Transform3D).affine_inverse() * at
	var near: Array = []
	for body in spawner.all_bodies():
		var rb := body as RigidBody3D
		if spawner.is_ordnance(rb) and rb.global_position.distance_to(at) < 30.0:
			var where := ""
			var tu := int(uids.get("torso", 0))
			var tr: Dictionary = grid.get_part(tu)
			var tf: Array = spawner.part_frame(tu)
			if not tr.is_empty() and not tf.is_empty():
				var q: Vector3 = Vector3(tr.get("pos", Vector3.ZERO)) / 800.0 + (tf[0] as Transform3D).affine_inverse() * rb.global_position
				var vq: Vector3 = (tf[0] as Transform3D).basis.inverse() * rb.linear_velocity
				where = " (a%.1f w%.1f h%.1f, v a%.0f w%.0f h%.0f)" % [80.0 - q.x, 64.0 - q.z, q.y, -vq.x, -vq.z, vq.y]
			near.append("%.0f m at %.0f m/s%s" % [rb.global_position.distance_to(at), rb.linear_velocity.length(), where])
	print("KESTREL:   lost %s a%.1f w%.1f h%.1f at t %.2f, %.1f m from the seat; ordnance near: %s" % [type, (320.0 / 4.0) - p.x, 64.0 - p.z, p.y, clock,
			at.distance_to(seat_at), ", ".join(near)])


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
	if OS.get_environment("KESTREL_GUNS") != "" and clock >= float(stats.get("next_guns", 0.0)):
		stats["next_guns"] = clock + 1.0
		var groups := {}
		for uid in grid.all_uids():
			if grid.type_of(uid) != "hitscan_gun":
				continue
			var rec: Dictionary = grid.get_part(uid)
			var p: Vector3 = Vector3(rec.get("pos", Vector3.ZERO)) / 800.0
			var a: float = 80.0 - p.x
			var name := "nose" if a < 6.0 else ("knee" if absf(64.0 - p.z) < 3.0 else "arm")
			var out: Dictionary = spawner.outputs_of(uid)
			var cmb: Node = main.get_tree().get_first_node_in_group("combat")
			var aimd: Dictionary = cmb.get("_aim_cached") if cmb != null else {}
			var mz: Array = cmb._muzzle(uid, rec) if cmb != null else []
			if not mz.is_empty() and aimd.has("point"):
				groups[name + "_deg"] = snappedf(rad_to_deg((mz[1] as Vector3).angle_to((aimd["point"] as Vector3) - (mz[0] as Vector3))), 1.0)
			var g: Array = groups.get(name, [0, 0, 0.0])
			g[0] += 1
			g[1] += int(float(out.get("firing", 0.0)) > 0.5)
			g[2] = maxf(float(g[2]), float(out.get("hit_distance", 0.0)))
			groups[name] = g
		print("KESTREL:   guns t %.1f: change %.3f %s" % [clock, _phase(), str(groups)])
	if OS.get_environment("KESTREL_MSL") != "" and clock >= float(stats.get("next_msl", 0.0)):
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
			print("KESTREL:     missile t %.2f at %s v %s (%.0f m/s), to jet %.0f m, ground %.0f" % [clock, str(at.round()), str(rb.linear_velocity.round()),
					rb.linear_velocity.length(), at.distance_to(jet_at), float(main.get_node("Terrain").height_at(at.x, at.z))])
		if jet_at != Vector3.INF:
			print("KESTREL:     jet at %s" % str(jet_at.round()))
	if clock >= float(stats.get("next_fight_log", 0.0)):
		stats["next_fight_log"] = clock + 2.0
		print("KESTREL:   fight t %.0f: stage %d, wanted %d, base pieces down %d, garrison %d, jets %d (near %d), shot down %d, enemy rounds %d missiles %d, parts lost %d, hp %.0f" % [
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
	print("KESTREL:   standing up at %s (ground varies %.1f m)" % [str(best.round()), best_spread])
	return best


## The test pilot aims: a camera of its own at the Kestrel's head, looking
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
				# Turns to face what it aims at (the nearest of the base's
				# guns and vehicles), so its arm and knee guns bear.
				_press("Left stick X (right +)", _turn_to_aim(), 0.1)
			if _air_near(12000.0) > 0 and not marks.has("aa"):
				_tap("D-pad up")
				marks["aa"] = clock
				print("KESTREL:   anti-air barrage away at t %.0f" % clock)
			if fmod(_in_stage(), 7.0) < 0.05:
				_tap("B / Circle")
			if _in_stage() > 30.0:
				marks["down"] = _base_down()
				print("KESTREL:   base pieces down: ", marks["down"])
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
			# And runs for it on its jets, as the Rampart does
			# (KESTREL_FLY_AWAY=1: a jump, Y at the top of it, and off as a
			# jet low on its afterburner).
			if OS.get_environment("KESTREL_FLY_AWAY") == "":
				_press("RB / R1", 1.0, 0.1)
				_press("Left stick Y (up +)", 1.0, 0.1)
			elif not marks.has("away_y"):
				_press("LB / L1", 1.0, 0.1)
				if _in_stage() > 2.5:
					_tap("Y / Triangle")
					marks["away_y"] = clock
			else:
				_press(RT, 1.0, 0.1)
				if _phase() < 0.02:
					_press(LT, 1.0, 0.1)
					_pilot(_alt() - _agl() + 250.0)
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
				print("KESTREL:   health taken by: ", ", ".join(hurts))
				print("KESTREL:   wanted level leaving: %d, jets shot down %d, garrison left %d" % [int(wanted.level), int(jets.stats["shot_down"]), int(base.garrison())])
				return true
	return false


## Stick across to turn the mech toward the aim point: the angle between
## where its knee guns point and the aim, flat, over 30 degrees.
func _turn_to_aim() -> float:
	var cmb: Node = main.get_tree().get_first_node_in_group("combat")
	if cmb == null:
		return 0.0
	var aimd: Dictionary = cmb.get("_aim_cached")
	if not aimd.has("point"):
		return 0.0
	if not marks.has("knee_gun"):
		for uid in grid.all_uids():
			if grid.type_of(uid) == "hitscan_gun":
				var p: Vector3 = Vector3(grid.get_part(uid).get("pos", Vector3.ZERO)) / 800.0
				if absf(64.0 - p.z) < 3.0 and 80.0 - p.x > 20.0:
					marks["knee_gun"] = uid
					break
	var uid: int = int(marks.get("knee_gun", 0))
	var mz: Array = cmb._muzzle(uid, grid.get_part(uid))
	if mz.is_empty():
		return 0.0
	var facing: Vector3 = (mz[1] as Vector3) * Vector3(1, 0, 1)
	var to: Vector3 = ((aimd["point"] as Vector3) - (mz[0] as Vector3)) * Vector3(1, 0, 1)
	if facing.length() < 0.01 or to.length() < 0.01:
		return 0.0
	var off: float = rad_to_deg(facing.signed_angle_to(to, Vector3.UP))
	return clampf(-off / 30.0, -1.0, 1.0)


func _planes() -> bool:
	if stage > 0:
		_fight_log()
	match stage:
		0:
			if not marks.has("fight"):
				_fight_setup(false)
				marks["fight"] = true
			if _stand_up(2.0):
				var count := int(OS.get_environment("KESTREL_JETS")) if OS.get_environment("KESTREL_JETS") != "" else 1
				var kind := OS.get_environment("KESTREL_JET_KIND") if OS.get_environment("KESTREL_JET_KIND") != "" else "MiG-29"
				var here := _here()
				# Coming at it from 9 km off its nose, 2 km up.
				var from := here + RUNWAY_DIR * 9000.0 + Vector3(0, 2000, 0)
				var heading := atan2(-RUNWAY_DIR.x, RUNWAY_DIR.z)
				jets.add_flight(from, heading, count, true, kind)
				marks["jets_up"] = count
				_structure_lost()
				marks["parts_in"] = (marks["structure"] as Array).size()
				print("KESTREL:   %d %s coming from 9 km" % [count, kind])
				for node in main.get_tree().get_nodes_in_group("air_targets"):
					for t in node.air_targets():
						print("KESTREL:     air target %s: %s at %.0f m" % [node.name, str(t.get("name", "?")), Origin.to_map(t["position"]).distance_to(here)])
				_next()
		1:
			_press("A / Cross", 1.0, 0.1)
			if _air_near(12000.0) > 0 and not marks.has("aa"):
				_tap("D-pad up")
				marks["aa"] = clock
				print("KESTREL:   anti-air barrage away at t %.0f" % clock)
			if fmod(_in_stage(), 6.0) < 0.05:
				_tap("B / Circle")
			if int(jets.stats["shot_down"]) >= int(marks["jets_up"]) or _in_stage() > 60.0:
				var lost: int = _structure_lost()
				_check(int(jets.stats["shot_down"]) >= int(marks["jets_up"]), "shoots down %d of %d jets in %.0f s" % [int(jets.stats["shot_down"]), int(marks["jets_up"]), _in_stage()])
				_check(lost < int(marks["parts_in"]) / 20, "hardly scratched: %d parts lost (%s)" % [lost, _lost()])
				_check(_upright(), "still standing")
				return true
	return false


# --- Flight -----------------------------------------------------------------

const PY := "Left stick Y (up +)"
const PX := "Left stick X (right +)"
const RT := "RT / R2 trigger"
const LT := "LT / L2 trigger"
var samples: Array = []
var hold_alt := 0.0


func _env(key: String, fallback: float) -> float:
	var v := OS.get_environment(key)
	return float(v) if v != "" else fallback


func _nose() -> Vector3:
	return chassis.global_transform.basis.x


func _alt() -> float:
	return Origin.to_map(chassis.global_position).y


func _agl() -> float:
	var at := Origin.to_map(chassis.global_position)
	return at.y - float(main.get_node("Terrain").height_at(at.x, at.z))


func _jet_pitch() -> float:
	return rad_to_deg(asin(clampf(_nose().y, -1.0, 1.0)))


func _jet_roll() -> float:
	var b := chassis.global_transform.basis
	return rad_to_deg(atan2(-b.z.y, b.y.y))


## The body rates (deg/s): x roll, y yaw, z pitch.
func _rates() -> Vector3:
	return (chassis.global_transform.basis.inverse() * chassis.angular_velocity) * 57.2958


## Puts it level as a jet at a map point heading along `dir`, every body
## moving at `speed` along it, nothing turning.
func _place_flying(map_point: Vector3, dir: Vector3, speed: float) -> void:
	# The sudden speed would count as a crash for you in the seat: hurt is
	# off while it is placed, and back on (in a fight) a moment later.
	marks["hurt_was"] = bool(player.damage_enabled) or bool(marks.get("hurt_was", false))
	player.damage_enabled = false
	marks["hurt_back_at"] = clock + 2.0
	dir = Vector3(dir.x, 0.0, dir.z).normalized()
	var want_basis := Basis(dir, Vector3.UP, dir.cross(Vector3.UP).normalized())
	var now := Transform3D(chassis.global_transform.basis, chassis.global_position)
	var want := Transform3D(want_basis, Origin.to_world(map_point))
	spawner.teleport(want * now.affine_inverse())
	for body in spawner.all_bodies():
		(body as RigidBody3D).linear_velocity = dir * speed
		(body as RigidBody3D).angular_velocity = Vector3.ZERO
	start_spot = _here()
	hold_alt = map_point.y
	print("KESTREL: placed flying at map %s, %.0f m/s" % [str(map_point.round()), speed])


## The test pilot: holds `height` (map) and the wings level with the stick,
## unless the controls asked for already hold the stick.
func _pilot(height: float, keep_x := false) -> void:
	var v := maxf(chassis.linear_velocity.length(), 40.0)
	var alt := _alt()
	var want_climb := clampf((height - alt) * 0.15, -25.0, 25.0)
	var gamma := rad_to_deg(asin(clampf(want_climb / v, -0.5, 0.5)))
	var path := rad_to_deg(asin(clampf(chassis.linear_velocity.y / v, -1.0, 1.0)))
	var roll := _jet_roll()
	if not held.has(PY) or float((held[PY] as Array)[1]) < clock:
		# The flight path toward the climb it wants: a pitch rate, as the
		# stick's share of what the jet's controller allows at this speed.
		var allowed := minf(50.0, 24.0 * 9.81 * 57.3 / v)
		var cmd := (gamma - path) * 0.8 / allowed
		if absf(roll) > 60.0:
			cmd = 0.0
		_press(PY, _stick(clampf(cmd, -0.6, 0.6)), 0.05)
	if not keep_x and (not held.has(PX) or float((held[PX] as Array)[1]) < clock):
		_press(PX, _stick(clampf(-roll * 0.012, -0.6, 0.6)), 0.05)


## A stick value past the jet's 0.12 deadzone that comes out as `c`.
func _stick(c: float) -> float:
	if absf(c) < 0.001:
		return 0.0
	return signf(c) * (0.12 + minf(absf(c), 1.0) * 0.88)


func _sample() -> void:
	samples.append([_in_stage(), chassis.linear_velocity, _alt(), _rates(), _jet_pitch()])


func _flight_log() -> void:
	if marks.has("hurt_back_at") and clock >= float(marks["hurt_back_at"]):
		player.damage_enabled = bool(marks.get("hurt_was", false))
		marks.erase("hurt_back_at")
	if clock >= float(stats.get("next_flight_log", 0.0)):
		stats["next_flight_log"] = clock + float(OS.get_environment("KESTREL_FLOGDT") if OS.get_environment("KESTREL_FLOGDT") != "" else "1.0")
		var r := _rates()
		print("KESTREL: fly t %5.1f st %d | v %6.1f fwd %6.1f | alt %6.0f agl %5.0f | pitch %6.1f roll %6.1f | rates p %6.1f r %6.1f y %6.1f | change %.2f | thr %.2f | pcs %.2f roll %.2f yaw %.2f assist %.2f | lost %d" % [
			clock, stage, chassis.linear_velocity.length(), _out("speed", "forward"), _alt(), _agl(), _jet_pitch(), _jet_roll(),
			r.z, r.x, r.y, _phase(), _out("main_L", "thrust") / maxf(1.0, float(marks.get("main_rating", 1.0))),
			_out("pitch_rcs", "thrust") / maxf(1.0, float(marks.get("pitch_rating", 1.0))), _out("roll_rcs_L", "thrust") / maxf(1.0, float(marks.get("roll_rating", 1.0))),
			_out("yaw_rcs", "thrust") / maxf(1.0, float(marks.get("yaw_rating", 1.0))), _out("assist", "thrust") / maxf(1.0, float(marks.get("assist_rating", 1.0))), _structure_lost()])


## How far through its change it is, 0 a jet, 1 standing (from the seat's servo).
func _phase() -> float:
	return clampf(-_out("seat_servo", "angle") / 90.0, 0.0, 1.0)


func _ratings() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path(file) if file.begins_with("res://") else file))
	var parts: Array = data["parts"]
	for pair in [["main_L", "main_rating"], ["pitch_rcs", "pitch_rating"], ["roll_rcs_L", "roll_rating"], ["yaw_rcs", "yaw_rating"], ["assist", "assist_rating"]]:
		marks[pair[1]] = float((parts[int(names[pair[0]])] as Dictionary)["settings"]["thrust"])


func _flight_start() -> bool:
	if not marks.has("rated"):
		_ratings()
		marks["rated"] = true
		_structure_lost()
		marks["parts_in"] = (marks["structure"] as Array).size()
	return _in_stage() > 1.0


# Takeoff: on the runway's start, full afterburner, rotate at ROTATE m/s.
func _takeoff() -> bool:
	_flight_log()
	match stage:
		0:
			if _flight_start() and not marks.has("moved_out"):
				_teleport(RUNWAY_MID - RUNWAY_DIR * 560.0, RUNWAY_DIR)
				marks["moved_out"] = true
			if _in_stage() > 4.0:
				marks["roll0"] = _here()
				_next()
		1:
			_press(RT, 1.0, 0.1)
			if _env("KESTREL_BURN_TO", 0.0) > 0.0:
				_press(LT, 1.0, 0.1)
			if _out("speed", "forward") > _env("KESTREL_ROTATE", 110.0):
				_press(PY, clampf((14.0 - _jet_pitch()) * 0.06, -0.5, 0.8), 0.05)
			if not marks.has("liftoff") and _out("foot_sensor_L", "distance") > 3.0:
				marks["liftoff"] = true
				var rolled := (_here() - (marks["roll0"] as Vector3))
				print("KESTREL: off the ground at %.1f s, %.0f m/s, %.0f m rolled" % [_in_stage(), chassis.linear_velocity.length(), Vector2(rolled.x, rolled.z).length()])
				stats["lift_t"] = _in_stage()
				stats["lift_v"] = chassis.linear_velocity.length()
				stats["lift_d"] = Vector2(rolled.x, rolled.z).length()
			if marks.has("liftoff") and _agl() > 150.0 or _in_stage() > 40.0:
				_check(marks.has("liftoff"), "takes off: %.1f s, %.0f m/s, %.0f m of runway" % [float(stats.get("lift_t", -1)), float(stats.get("lift_v", -1)), float(stats.get("lift_d", -1))])
				_check(_structure_lost() == 0, "nothing broken: %d gone" % _structure_lost())
				marks["climb0"] = _alt()
				_next()
		2:
			_press(RT, 1.0, 0.1)
			_pilot(float(marks["climb0"]) + 300.0)
			if _in_stage() > 10.0:
				_check(absf(_jet_roll()) < 15.0 and _agl() > 150.0, "climbs away level: %.0f m up, roll %.1f" % [_agl(), _jet_roll()])
				return true
	return false


# The Dart's own course for top speed.
func _top() -> bool:
	_flight_log()
	match stage:
		0:
			if _flight_start():
				var low := Vector2(MapInfo.EDGE.x, MapInfo.EDGE.y) + Vector2(3000.0, 3000.0)
				var high := Vector2(MapInfo.EDGE.z, MapInfo.EDGE.w) - Vector2(3000.0, 3000.0)
				var dir := Vector3(high.x - low.x, 0.0, high.y - low.y).normalized()
				var top := 0.0
				for k in 200:
					var p := low + Vector2(dir.x, dir.z) * float(k) * 1000.0
					top = maxf(top, float(main.get_node("Terrain").height_at(p.x, p.y)))
				print("KESTREL: highest ground on the run %.0f m (map)" % top)
				_place_flying(Vector3(low.x, top + 200.0, low.y), dir, _env("KESTREL_SPEED", 300.0))
				_next()
		1:
			_press(RT, 1.0, 0.1)
			_press(LT, 1.0, 0.1)
			_pilot(hold_alt)
			var v := chassis.linear_velocity.length()
			stats["top"] = maxf(float(stats.get("top", 0.0)), v)
			if v >= 1000.0 and not stats.has("t1000"):
				stats["t1000"] = _in_stage()
				print("KESTREL: *** 1000 m/s at %.1f s, map height %.0f" % [_in_stage(), _alt()])
			if _in_stage() > _env("KESTREL_TIME", 30.0):
				_check(float(stats["top"]) > 1100.0, "top speed %.0f m/s (the Dart: 1,134 on this course), 1000 m/s at %.1f s (the Dart: 11.7 s), height now %.0f (held at %.0f)" % [float(stats["top"]), float(stats.get("t1000", -1.0)), _alt(), hold_alt])
				_check(_structure_lost() == 0, "nothing broken at top speed: %d gone (%s)" % [_structure_lost(), _lost()])
				return true
	return false


# The F-35 benchmark's turns, each from the same level start.
const BENCH := [
	["turn", 3000.0, 250.0, 4.0, {RT: 1.0, PY: 1.0}],
	["turn_fast", 3000.0, 600.0, 4.0, {RT: 1.0, LT: 1.0, PY: 1.0}],
	["pitch", 3000.0, 250.0, 1.0, {RT: 1.0, PY: 1.0}],
	["roll", 3000.0, 250.0, 1.5, {RT: 1.0, PX: 1.0}],
	["yaw", 3000.0, 250.0, 1.5, {RT: 1.0, "D-pad right": 1.0}],
]
var bench_i := -1
var bench_dir := Vector3.ZERO
var bench_xz := Vector3.ZERO
var results := {}


func _bench() -> bool:
	_flight_log()
	if stage == 0:
		if not _flight_start():
			return false
		bench_dir = Vector3(_nose().x, 0.0, _nose().z).normalized()
		bench_xz = _here()
		_next()
	var only := OS.get_environment("KESTREL_ONLY")
	if stage == 1:
		bench_i += 1
		while bench_i < BENCH.size() and only != "" and String(BENCH[bench_i][0]) != only:
			bench_i += 1
		if bench_i >= BENCH.size():
			print("KESTREL: BENCH RESULTS ", JSON.stringify(results))
			_check(_structure_lost() == 0, "nothing broken in the bench: %d gone (%s)" % [_structure_lost(), _lost()])
			return true
		var spec: Array = BENCH[bench_i]
		held = {}
		_place_flying(Vector3(bench_xz.x, float(spec[1]), bench_xz.z), bench_dir, float(spec[2]))
		samples = []
		print("KESTREL: === %s from %.0f m at %.0f m/s" % [spec[0], spec[1], spec[2]])
		_next()
	if stage == 2:
		# Settle level.
		_press(RT, 1.0, 0.1)
		_pilot(float(BENCH[bench_i][1]))
		if _in_stage() > 3.0:
			held = {}
			_next()
	if stage == 3:
		var spec: Array = BENCH[bench_i]
		for control in spec[4]:
			_press(control, float(spec[4][control]), 0.05)
		_sample()
		if _in_stage() > float(spec[3]):
			_bench_result(String(spec[0]))
			held = {}
			stage = 1
			stage_at = clock
	return false


func _bench_result(name: String) -> void:
	var r := {}
	var first: Array = samples[0]
	var last: Array = samples[-1]
	if name.begins_with("turn"):
		var best := 0.0
		var speed_at := 0.0
		for i in range(samples.size()):
			var j := i
			while j < samples.size() and float(samples[j][0]) - float(samples[i][0]) < 0.5:
				j += 1
			if j >= samples.size():
				break
			var a := (samples[i][1] as Vector3)
			var c := (samples[j][1] as Vector3)
			var rate := rad_to_deg(a.angle_to(c)) / (float(samples[j][0]) - float(samples[i][0]))
			if rate > best:
				best = rate
				speed_at = (a.length() + c.length()) * 0.5
		r["peak_turn_rate"] = best
		r["speed_then"] = speed_at
		r["turned_in_4s"] = rad_to_deg((first[1] as Vector3).angle_to(last[1] as Vector3))
		r["speed_lost"] = (first[1] as Vector3).length() - (last[1] as Vector3).length()
		var g := 0.0
		for i in range(6, samples.size()):
			var dt := float(samples[i][0]) - float(samples[i - 6][0])
			if dt > 0.0:
				g = maxf(g, (((samples[i][1] as Vector3) - (samples[i - 6][1] as Vector3)) / dt + Vector3(0, 9.81, 0)).length() / 9.81)
		r["peak_g"] = g
	else:
		var axis: int = {"pitch": 2, "roll": 0, "yaw": 1}[name]
		var peak := 0.0
		for smp in samples:
			peak = maxf(peak, absf(float((smp[3] as Vector3)[axis])))
		r["peak_rate"] = peak
		var total := 0.0
		for i in range(1, samples.size()):
			if float(samples[i][0]) > 1.0:
				break
			total += float((samples[i][3] as Vector3)[axis]) * (float(samples[i][0]) - float(samples[i - 1][0]))
		r["angle_after_1s"] = absf(total)
	results[name] = r
	print("KESTREL: RESULT %s %s" % [name, JSON.stringify(r)])


# Changing in the air, both ways.
func _airchange() -> bool:
	_flight_log()
	match stage:
		0:
			if _flight_start():
				var spot := RUNWAY_MID - RUNWAY_DIR * 3000.0
				var ground: float = main.get_node("Terrain").height_at(spot.x, spot.z)
				_place_flying(Vector3(spot.x, ground + _env("KESTREL_HEIGHT", 600.0), spot.z), RUNWAY_DIR, _env("KESTREL_SPEED", 250.0))
				_next()
		1:
			_press(RT, 0.6, 0.1)
			_pilot(hold_alt)
			if _in_stage() > 3.0:
				_tap("Y / Triangle")
				marks["air_y"] = clock
				_next()
		2:
			stats["worst_g"] = maxf(float(stats.get("worst_g", 0.0)), float(stats.get("g_torso", 0.0)))
			if not marks.has("upright_at") and _upright():
				marks["upright_at"] = _in_stage()
				print("KESTREL: upright %.1f s after Y, %.0f m up, %.0f m/s" % [_in_stage(), _agl(), chassis.linear_velocity.length()])
			if _out("foot_sensor_L", "distance") < 2.5 and _out("foot_sensor_R", "distance") < 2.5 and absf(chassis.linear_velocity.y) < 2.0 and _in_stage() > 6.0 and not marks.has("down_at"):
				marks["down_at"] = _in_stage()
			if marks.has("down_at") and _in_stage() > float(marks["down_at"]) + 4.0 or _in_stage() > 90.0:
				_check(marks.has("upright_at"), "swings upright in the air: %.1f s" % float(marks.get("upright_at", -1.0)))
				_check(marks.has("down_at"), "comes down on its feet: %.1f s after Y" % float(marks.get("down_at", -1.0)))
				_check(_upright(), "standing: pitch %.1f roll %.1f" % [_mech_pitch(), _mech_roll()])
				_check(_structure_lost() == 0, "nothing broken: %d gone (%s)" % [_structure_lost(), _lost()])
				var gone := _here() - start_spot
				print("KESTREL: came down %.0f m from where it changed" % Vector2(gone.x, gone.z).length())
				_next()
		3:
			# A jump, and Y at the top.
			_press("LB / L1", 1.0, 0.1)
			if _in_stage() > 2.5:
				_tap("Y / Triangle")
				marks["jump_y"] = _here()
				_next()
		4:
			_press(RT, 1.0, 0.1)
			if _phase() < 0.02 and _in_stage() > 1.0:
				_pilot(maxf(_alt(), float(marks.get("ground", 0.0)) + 300.0))
			if _in_stage() > 25.0:
				_check(_phase() < 0.02, "a jet again: change %.2f" % _phase())
				_check(_agl() > 40.0 and chassis.linear_velocity.length() > 120.0, "flying away: %.0f m up at %.0f m/s" % [_agl(), chassis.linear_velocity.length()])
				_check(_structure_lost() == 0, "nothing broken: %d gone (%s)" % [_structure_lost(), _lost()])
				return true
	return false


# --- Fights in the air --------------------------------------------------------

## The test pilot's pursuit: banks the target onto its lift line and pulls,
## yaws onto it, keeping clear of the ground.
func _pursue(at: Vector3) -> float:
	var b := chassis.global_transform.basis
	var d := (b.inverse() * (at - chassis.global_position)).normalized()
	var off := rad_to_deg(acos(clampf(d.x, -1.0, 1.0)))
	var bank := rad_to_deg(atan2(d.z, d.y))
	if _agl() < 500.0 and _jet_pitch() < 10.0:
		_press(PX, _stick(clampf(-_jet_roll() * 0.03, -1.0, 1.0)), 0.05)
		_press(PY, 1.0 if absf(_jet_roll()) < 60.0 else 0.0, 0.05)
		return off
	if off > 4.0:
		_press(PX, _stick(clampf(bank * 0.03, -1.0, 1.0)), 0.05)
		_press(PY, _stick(clampf(off * 0.08, 0.0, 1.0)) if absf(bank) < 70.0 else 0.0, 0.05)
	else:
		_press(PY, _stick(clampf(rad_to_deg(atan2(d.y, d.x)) * 0.15, -1.0, 1.0)), 0.05)
		_press("D-pad right" if d.z > 0.0 else "D-pad left", clampf(absf(rad_to_deg(atan2(d.z, d.x))) * 0.2, 0.0, 1.0), 0.05)
	return off


func _nearest_jet() -> Vector3:
	var best := Vector3.INF
	var best_d := INF
	for target in jets.air_targets():
		var at: Vector3 = (target as Dictionary)["position"]
		var dd := at.distance_to(chassis.global_position)
		if dd < best_d:
			best_d = dd
			best = at
	return best


## The guns fire at the crosshair: the test's own camera looks from the
## cockpit at what is ahead.
func _aim_cam(at: Vector3) -> void:
	if not marks.has("aim_cam"):
		var cam := Camera3D.new()
		cam.far = 20000.0
		main.add_child(cam)
		marks["aim_cam"] = cam
	var camera: Camera3D = marks["aim_cam"]
	camera.make_current()
	var from := chassis.global_position + chassis.global_transform.basis.y * 8.0
	camera.look_at_from_position(from, at, Vector3.UP if absf((at - from).normalized().y) < 0.95 else Vector3.FORWARD)


func _dogfight() -> bool:
	if stage > 0:
		_fight_log()
	_flight_log()
	match stage:
		0:
			if not marks.has("fight"):
				_fight_setup(false)
				marks["fight"] = true
			if _flight_start():
				var spot := RUNWAY_MID + RUNWAY_DIR * 4000.0
				var ground: float = main.get_node("Terrain").height_at(spot.x, spot.z)
				_place_flying(Vector3(spot.x, ground + 2000.0, spot.z), RUNWAY_DIR, 250.0)
				var count := int(_env("KESTREL_JETS", 2.0))
				var kind := OS.get_environment("KESTREL_JET_KIND") if OS.get_environment("KESTREL_JET_KIND") != "" else "MiG-29"
				var from := _here() + RUNWAY_DIR * 8000.0 + Vector3(1500, 300, 0)
				jets.add_flight(from, atan2(-RUNWAY_DIR.x, RUNWAY_DIR.z), count, true, kind)
				marks["jets_up"] = count
				print("KESTREL:   %d %s coming from 8 km" % [count, kind])
				_next()
		1:
			var target := _nearest_jet()
			_press(RT, 1.0, 0.1)
			var off := 180.0
			if target != Vector3.INF:
				off = _pursue(target)
				_aim_cam(target)
				var dist := target.distance_to(chassis.global_position)
				if dist < 3000.0 and off < 20.0:
					_press("A / Cross", 1.0, 0.1)
				if dist < 15000.0 and off < 45.0 and clock >= float(stats.get("next_aa", 0.0)):
					_tap("D-pad up")
					stats["next_aa"] = clock + 8.0
					print("KESTREL:   anti-air barrage away at %.1f s, %.0f m, %.0f deg off the nose" % [_in_stage(), dist, off])
				if dist > 4000.0:
					_press(LT, 1.0, 0.1)
			else:
				_pilot(_alt())
			if not fire.threats().is_empty() and clock >= float(stats.get("next_flare", 0.0)):
				_tap("B / Circle")
				stats["next_flare"] = clock + 3.0
			stats["min_hp"] = minf(float(stats.get("min_hp", 100.0)), float(player.hp))
			if int(jets.stats["shot_down"]) >= int(marks["jets_up"]) or _in_stage() > _env("KESTREL_TIME", 120.0):
				var lost: int = _structure_lost()
				_check(int(jets.stats["shot_down"]) >= int(marks["jets_up"]), "shoots down %d of %d jets in %.0f s" % [int(jets.stats["shot_down"]), int(marks["jets_up"]), _in_stage()])
				_check(lost < int(marks["parts_in"]) / 20, "hardly scratched: %d parts lost (%s)" % [lost, _lost()])
				_check(float(stats["min_hp"]) > 0.0, "you live through it (lowest health %.0f)" % float(stats["min_hp"]))
				return true
	return false


func _strike() -> bool:
	if stage > 0:
		_fight_log()
		marks["garrison_top"] = maxi(int(marks.get("garrison_top", 0)), int(base.garrison()))
	_flight_log()
	match stage:
		0:
			if not marks.has("fight"):
				_fight_setup(true)
				marks["fight"] = true
			if _flight_start():
				# 5 km south of the base, flying north toward it, 300 m over it.
				var centre := _base_point(Vector2.ZERO)
				var ground: float = main.get_node("Terrain").height_at(centre.x, centre.z)
				_place_flying(Vector3(centre.x, ground + _env("KESTREL_HEIGHT", 300.0), centre.z + 5000.0), Vector3(0, 0, -1), 200.0)
				marks["garrison0"] = int(base.garrison())
				_next()
		1:
			_press(RT, 0.7, 0.1)
			_pilot(hold_alt)
			_press("A / Cross", 1.0, 0.1)
			_aim_cam(_base_point(Vector2.ZERO) * Vector3(1, 0, 1) + Vector3.UP * float(main.get_node("Terrain").height_at(_base_point(Vector2.ZERO).x, _base_point(Vector2.ZERO).z)))
			var to_base := Vector2(_here().x, _here().z).distance_to(base.CENTRE)
			if to_base < _env("KESTREL_DROP", 600.0) and not marks.has("salvo"):
				_tap("D-pad down")
				marks["salvo"] = clock
				print("KESTREL:   belly salvo away at %.0f m from the middle, %.0f m up" % [to_base, _agl()])
			if marks.has("salvo") and clock - float(marks["salvo"]) < 6.0:
				_press("X / Square", 1.0, 0.1)
			if _air_near(12000.0) > 0 and clock >= float(stats.get("next_aa", 0.0)):
				_tap("D-pad up")
				stats["next_aa"] = clock + 10.0
			if marks.has("salvo") and clock - float(marks["salvo"]) > 8.0:
				_next()
		2:
			# Away, low and fast, then back round for a second pass.
			_press(RT, 1.0, 0.1)
			_press(LT, 1.0, 0.1)
			_pilot(hold_alt + 200.0)
			if _air_near(12000.0) > 0 and clock >= float(stats.get("next_aa", 0.0)):
				_tap("D-pad up")
				stats["next_aa"] = clock + 10.0
			if not fire.threats().is_empty() and clock >= float(stats.get("next_flare", 0.0)):
				_tap("B / Circle")
				stats["next_flare"] = clock + 3.0
			stats["min_hp"] = minf(float(stats.get("min_hp", 100.0)), float(player.hp))
			if _in_stage() > 25.0:
				marks["down"] = _base_down()
				var knocked := int(marks.get("garrison_top", 0)) - int(base.garrison())
				var downed := int(jets.stats["shot_down"])
				var from_base: float = Vector2(_here().x, _here().z).distance_to(base.CENTRE)
				print("KESTREL:   base pieces down: ", marks["down"])
				_check((marks["down"] as Array).size() + knocked + downed >= 6, "one pass hits the base: %d of its %d pieces down, %d of its garrison and %d jets knocked out" % [(marks["down"] as Array).size(), base.pieces().size(), knocked, downed])
				_check(from_base > 5000.0, "gets away: %.0f m from the base" % from_base)
				_check(_structure_lost() < int(marks["parts_in"]) / 20, "hardly scratched: %d parts lost (%s)" % [_structure_lost(), _lost()])
				_check(float(stats.get("min_hp", 100.0)) > 0.0, "you live through it (lowest health %.0f)" % float(stats.get("min_hp", 100.0)))
				return true
	return false
