extends SceneTree
## Tests for the Super Mustang (tools/make_mustang.py):
##     godot --headless --path . -s tools/mustang_test.gd -- <mustang.json> <mode> [nofail]
## (for "saves/Super Mustang.json" the part names come from tools/mustang.names.json)
## Modes:
##   ground   on the pad: the propellers wind up when seated (the rear to
##            PROP_RPM, the front as fast the other way), the plane doesn't
##            roll on its wheels from their torque; stick, rudder and the
##            gear switch move what they should; a burst of throttle.
##   takeoff  from the start of Wild Horse Island's runway: full throttle,
##            lift off, climb; the gear folds by itself.
##   air      at 600 m above the ground and 150 m/s: let go (it holds), pulls,
##            pushes, rolls, yaw, the propeller brake.
##   top      level at MUSTANG_HEIGHT (150 m) over the lowest ground from the
##            pad, full throttle for MUSTANG_TIME (40) s, then the boost on too:
##            the top speed both ways, and the Mach.
##   climb    from 150 m/s, full throttle and boost, straight up: the climb.
##   turn     at 200 m/s, full throttle, full stick back: the turn rate and g.
##   guns     at 1500 m and 200 m/s, an enemy jet 1.8 km ahead and off to the
##            side of the crosshair: the guns lock it and shoot it down.
##   blimp    the same with a blimp.
##   missile  an enemy jet 8 km ahead, beyond the seekers' own cone: one
##            press of Circle.
## Environment: MUSTANG_HEIGHT, MUSTANG_SPEED, MUSTANG_TIME, MUSTANG_FINE=1.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")
const FailureLog = preload("res://scripts/failure_log.gd")

const PITCH := "Left stick Y (up +)"
const ROLL := "Left stick X (right +)"
const RT := "RT / R2 trigger"
const LT := "LT / L2 trigger"
const BRAKE := "RB / R1"
const GUNS := "Y / Triangle"
const MSL := "B / Circle"
const GEAR := "D-pad up"

var main: Node
var spawner: Node
var grid: Node
var combat: Node
var frame := 0
var file := ""
var mode := "ground"
var no_fail := false
var names: Dictionary = {}
var uids: Dictionary = {}
var main_body: RigidBody3D
var clock := 0.0
var total := 0.0
var step := -1
var lost: Array = []
var hold_alt := 400.0
var cruise := 150.0
var stats := {}
var last_vel := Vector3.ZERO
var seen_breaks := 0
var failures := 0
var jets: Node = null
var shot_start := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	file = args[0]
	if args.size() > 1:
		mode = args[1]
	no_fail = args.has("nofail")
	# The names file next to the build, or tools/mustang.names.json for the
	# saves folder's copy.
	var names_path := file + ".names.json"
	if not FileAccess.file_exists(names_path):
		names_path = ProjectSettings.globalize_path("res://tools/mustang.names.json")
	names = JSON.parse_string(FileAccess.get_file_as_string(names_path))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _env(key: String, fallback: float) -> float:
	var v := OS.get_environment(key)
	return float(v) if v != "" else fallback


func _out(name: String, key: String) -> float:
	return float(spawner.outputs_of(int(uids.get(name, 0))).get(key, 0.0))


func _check(ok: bool, what: String) -> void:
	print("MUSTANG: %s %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		failures += 1


func _map_uids() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
	var parts: Array = data["parts"]
	var width := int(data.get("pad_width_blocks", BuildGrid.OLD_WIDTH))
	var shift := (BuildGrid.SIZE.x - width) / 2 * 200 if width < BuildGrid.SIZE.x else 0
	var by_place := {}
	for uid in spawner._records:
		var record: Dictionary = spawner._records[uid]
		by_place["%s %s" % [record["type"], str(record["pos"])]] = uid
	for name in names:
		var entry: Dictionary = parts[int(names[name])]
		var p: Array = entry["pos"]
		var pos := Vector3i(roundi(float(p[0]) * 200.0) + shift, roundi(float(p[1]) * 200.0), roundi(float(p[2]) * 200.0))
		uids[name] = by_place.get("%s %s" % [entry["type"], str(pos)], 0)
	var missing := []
	for name in uids:
		if int(uids[name]) == 0:
			missing.append(name)
	if not missing.is_empty():
		print("MUSTANG: names not found ", missing)


# --- Where it is and how it's flying -----------------------------------------
func _nose() -> Vector3:
	return main_body.global_transform.basis.z


func _alt() -> float:
	return Origin.to_map(main_body.global_position).y


func _agl() -> float:
	var here := Origin.to_map(main_body.global_position)
	return here.y - float(main.get_node("Terrain").height_at(here.x, here.z))


func _pitch() -> float:
	return rad_to_deg(asin(clampf(_nose().y, -1, 1)))


func _roll() -> float:
	var b := main_body.global_transform.basis
	return rad_to_deg(atan2(b.x.y, b.y.y))


func _aoa() -> float:
	var v := main_body.linear_velocity
	if v.length() < 5.0:
		return 0.0
	var b := main_body.global_transform.basis
	return rad_to_deg(atan2(-v.dot(b.y), v.dot(b.z)))


func _mach() -> float:
	var altitude := _alt() + 900.0
	return main_body.linear_velocity.length() / (20.05 * sqrt(maxf(288.15 - 0.0065 * altitude, 216.65)))


func _line() -> String:
	var v := main_body.linear_velocity
	return "%5.1fs v %6.1f (M %.2f) climb %6.1f alt %5.0f agl %5.0f | pitch %6.1f roll %6.1f aoa %5.1f | g %4.1f | w %s | thr %.2f wep %.2f brk %d | push %5.1fk blade %5.0f pitch %5.1f rpm %5.0f/%5.0f | P %5.1f R %5.1f Y %5.1f fade %.2f gear %d dist %.1f" % [
		clock, v.length(), _mach(), v.y, _alt(), _agl(), _pitch(), _roll(), _aoa(), _out("accel", "acceleration"),
		str((main_body.global_transform.basis.inverse() * main_body.angular_velocity * 57.3).snapped(Vector3.ONE)),
		_out("g_throttle", "result"), _out("g_boost", "result"), int(_out("g_brake", "result")),
		_out("g_push", "result") / 1000.0, _out("g_blade", "result"), _out("g_pitch", "result"),
		_out("motor_a", "shaft_speed"), _out("motor_b", "shaft_speed"),
		_out("g_P", "result"), _out("g_R", "result"), _out("g_Y", "result"), _out("g_fade", "result"),
		int(_out("g_gearup", "result")), _out("dist", "distance")]


# --- The test pilot ------------------------------------------------------------
func _hold(held: Dictionary, alt: float, bank := 0.0) -> void:
	var climb := main_body.linear_velocity.y
	var want := clampf((alt - _alt()) * 0.15, -25.0, 25.0)
	if not held.has(PITCH):
		held[PITCH] = clampf((want - climb) * 0.03, -1.0, 1.0)
	if not held.has(ROLL):
		held[ROLL] = clampf((bank - _roll()) * 0.02, -1.0, 1.0)


func _speed(held: Dictionary, v: float) -> void:
	var gap := v - main_body.linear_velocity.length()
	held[RT] = clampf(gap * 0.05 + 0.3, 0.0, 1.0)


func _place_flying(height: float, speed: float, low := false) -> void:
	var pivot := main_body.global_position
	var forward := main_body.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized()
	var start := Origin.to_map(pivot)
	var dir := forward
	if low:
		# Along whichever heading from the pad has the lowest ground for 40 km.
		var here2 := Vector2(start.x, start.z)
		var best := INF
		for k in 36:
			var d := Vector2(sin(k * TAU / 36.0), cos(k * TAU / 36.0))
			var top2 := -INF
			for m in 80:
				var p2 := here2 + d * (1000.0 + float(m) * 500.0)
				top2 = maxf(top2, float(main.get_node("Terrain").height_at(p2.x, p2.y)))
			if top2 < best:
				best = top2
				dir = Vector3(d.x, 0.0, d.y)
		hold_alt = best + height
		print("MUSTANG: lowest run from the pad: ground up to %.0f m (map)" % best)
	else:
		hold_alt = float(main.get_node("Terrain").height_at(start.x, start.z)) + height
	var target := Origin.to_world(Vector3(start.x, hold_alt, start.z))
	var turn := Basis(Vector3.UP, forward.signed_angle_to(dir, Vector3.UP))
	spawner.teleport(Transform3D(turn, target) * Transform3D(Basis.IDENTITY, -pivot))
	for body in spawner.all_bodies():
		var rb := body as RigidBody3D
		var spin_keep := rb.angular_velocity
		rb.linear_velocity = dir * speed
		rb.angular_velocity = turn * spin_keep if rb != main_body else Vector3.ZERO
	print("MUSTANG: placed at map height %.0f, %.0f m/s" % [hold_alt, speed])


func _to_runway() -> void:
	var terrain: Node = main.get_node("Terrain")
	var runway: Dictionary = terrain.world["runways"][0]
	var centre: Array = runway["centre"]
	var heading := deg_to_rad(float(runway["heading"]))
	var along := Vector2(sin(heading), -cos(heading))
	var start := Vector2(float(centre[0]), float(centre[1])) - along * (float(runway["length"]) * 0.5 - 60.0)
	var ground := float(terrain.height_at(start.x, start.y))
	var low := INF
	for body in spawner.all_bodies():
		low = minf(low, (body as RigidBody3D).global_position.y)
	var pivot: Vector3 = main_body.global_position
	var nose: Vector3 = main_body.global_transform.basis.z
	var turn := Basis(Vector3.UP, atan2(along.x, along.y) - atan2(nose.x, nose.z))
	var target := Origin.to_world(Vector3(start.x, 0.0, start.y))
	target.y = pivot.y + (ground - Origin.to_map(Vector3(0, low, 0)).y) + 0.6
	spawner.teleport(Transform3D(turn, target) * Transform3D(Basis.IDENTITY, -pivot))
	print("MUSTANG: on the runway, %.0f m long" % float(runway["length"]))


func _on_destroyed(uid: int, type: String, _at: Vector3, _props: Dictionary) -> void:
	if spawner.is_dropped_payload(uid):
		return   # a fired missile going off
	lost.append(type)
	if lost.size() <= 10:
		print("MUSTANG:   lost a %s (uid %d) at %.1fs" % [type, uid, clock])


func _report_bodies() -> void:
	var bodies: Array = spawner.all_bodies()
	print("MUSTANG: %d bodies" % bodies.size())
	for body in bodies:
		var kinds := {}
		for piece in spawner._body_pieces.get(body, []):
			var type: String = spawner.record_of(spawner._uid_of(piece))["type"]
			kinds[type] = int(kinds.get(type, 0)) + 1
		var where := ""
		if OS.get_environment("MUSTANG_WHERE") != "" and (body as RigidBody3D).mass < 200.0:
			for piece in spawner._body_pieces.get(body, []):
				var rec: Dictionary = spawner.record_of(spawner._uid_of(piece))
				where += " %s@%s" % [rec["type"], str((Vector3(rec["pos"]) / 200.0 - Vector3(128 + 128, 0, 40)) / 4.0)]
		var drag := ""
		if spawner._drag.has(body):
			for pair in spawner._drag[body]["axes"]:
				drag += " %.2f" % float(pair[0])
		print("MUSTANG:   %7.1f kg outline m2 (x y z)%s %s%s" % [(body as RigidBody3D).mass, drag, str(kinds).left(300), where])


func _quiet_enemies() -> void:
	jets = main.get_node("EnemyJets")
	var sites: Node = main.get_node("GroundTargets")
	load("res://scripts/enemy_fire.gd").enabled = false
	load("res://scripts/enemy_jets.gd").enabled = true
	load("res://scripts/ground_targets.gd").enabled = true
	jets._waiting = 1.0e9
	sites._waiting = 1.0e9
	jets.clear()
	sites.clear()
	var blimps: Node = main.get_node("Blimps")
	blimps.clear()
	blimps._waiting = 1.0e9


func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z).normalized()


func _set_up_targets() -> void:
	var here := Origin.to_map(main_body.global_position)
	var fwd := _flat(main_body.global_transform.basis.z)
	var right := fwd.cross(Vector3.UP)
	var h := atan2(fwd.x, -fwd.z)
	match mode:
		"guns":
			# Off to the right of the crosshair by about 4 degrees, flying the
			# same way, a little slower: the lock has to find it.
			jets.add_flight(here + fwd * 1800.0 + right * 120.0 + Vector3(0, 30, 0), h, 1, false, "MiG-29")
		"blimp":
			main.get_node("Blimps").add_blimp("blimp", here + fwd * 2200.0 - right * 120.0 + Vector3(0, 40, 0), h)
		"missile":
			jets.add_flight(here + fwd * 8000.0 + right * 2500.0 + Vector3(0, 200, 0), h + PI, 1, false, "MiG-29")
	shot_start = int(jets.stats["shot_down"])
	for node in main.get_tree().get_nodes_in_group("air_targets"):
		for t in node.air_targets():
			var rel: Vector3 = main_body.global_transform.affine_inverse() * (t["position"] as Vector3)
			print("MUSTANG: target %s at %s (own frame, m)" % [str(t.get("name", "?")), str(rel.snapped(Vector3.ONE))])


func _process(delta: float) -> bool:
	frame += 1
	var log_node = FailureLog.instance
	if log_node != null:
		var entries: Array = log_node._entries
		while seen_breaks < entries.size():
			print("MUSTANG: [failure log %.1fs] %s" % [clock, entries[seen_breaks]["text"]])
			seen_breaks += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		if no_fail:
			load("res://scripts/stress.gd").failure = false
		var weather: Node = main.get_node("Weather")
		weather.wind_override = 0.0
		weather.gust = 0.0
		var save_name := "_mustang_test"
		DirAccess.copy_absolute(file, SaveManager.path_for(save_name))
		print("MUSTANG: loaded ", SaveManager.load_build(grid, save_name))
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("MUSTANG: centre of lift ", grid.center_of_lift())
		main.get_node("BuildController").toggle_spawn()
		main_body = spawner.heaviest_body()
		_map_uids()
		spawner.part_destroyed.connect(_on_destroyed)
		main.get_node("Player").damage_enabled = false
		load("res://scripts/combat.gd").aim_at_middle = true
		combat = get_first_node_in_group("combat") if false else main.get_tree().get_first_node_in_group("combat")
		var origin: Vector3 = spawner.body_origin_in_grid(main_body)
		print("MUSTANG: main body %.0f kg, centre of mass (grid m) %s, inertia %s, %d bodies" % [main_body.mass,
				str(origin.snapped(Vector3.ONE * 0.01)), str(main_body.inertia.snapped(Vector3.ONE * 100.0)),
				spawner.all_bodies().size()])
		if mode == "ground":
			_report_bodies()
		print("MUSTANG: seated ", main.get_node("BuildController").sit_in(spawner))
	if frame <= 12:
		if frame == 12:
			_setup_mode()
		return false
	if not is_instance_valid(main_body):
		print("MUSTANG: the main body is gone")
		return true
	return _run(delta)


func _setup_mode() -> void:
	if mode in ["air", "turn", "top", "climb", "guns", "blimp", "missile"]:
		return   # placed once the propellers have wound up (_place_now)
	match mode:
		"takeoff":
			_to_runway()
		"air":
			_place_flying(_env("MUSTANG_HEIGHT", 600.0), _env("MUSTANG_SPEED", 150.0))
		"turn":
			_place_flying(_env("MUSTANG_HEIGHT", 1200.0), _env("MUSTANG_SPEED", 200.0))
		"top":
			_place_flying(_env("MUSTANG_HEIGHT", 150.0), _env("MUSTANG_SPEED", 200.0), true)
		"climb":
			_place_flying(_env("MUSTANG_HEIGHT", 300.0), 150.0)
		"guns", "blimp", "missile":
			_quiet_enemies()
			_place_flying(_env("MUSTANG_HEIGHT", 1500.0), _env("MUSTANG_SPEED", 200.0))
	cruise = main_body.linear_velocity.length()
	last_vel = main_body.linear_velocity


func _place_now() -> void:
	match mode:
		"air":
			_place_flying(_env("MUSTANG_HEIGHT", 600.0), _env("MUSTANG_SPEED", 150.0))
		"turn":
			_place_flying(_env("MUSTANG_HEIGHT", 1200.0), _env("MUSTANG_SPEED", 200.0))
		"top":
			_place_flying(_env("MUSTANG_HEIGHT", 150.0), _env("MUSTANG_SPEED", 200.0), true)
		"climb":
			_place_flying(_env("MUSTANG_HEIGHT", 300.0), 150.0)
		"guns", "blimp", "missile":
			_quiet_enemies()
			_place_flying(_env("MUSTANG_HEIGHT", 1500.0), _env("MUSTANG_SPEED", 200.0))
	cruise = main_body.linear_velocity.length()
	last_vel = main_body.linear_velocity


# Each phase: [seconds, controls held, label, what the pilot does]
func _script() -> Array:
	var flying: Array = _flying_script()
	if not flying.is_empty():
		return [[3.0, {}, "wind up on the pad", "wind"]] + flying
	match mode:
		"ground":
			return [[5.0, {}, "idle: wind up", ""], [1.0, {PITCH: 1.0}, "stick back", ""],
				[1.0, {ROLL: 1.0}, "stick right", ""], [1.0, {"D-pad right": 1.0}, "rudder right", ""],
				[1.5, {RT: 0.5}, "half throttle", ""], [1.5, {BRAKE: 1.0}, "propeller brake", ""],
				[1.0, {}, "done", ""]]
		"takeoff":
			return [[3.0, {}, "idle: wind up", ""], [10.0, {RT: 1.0}, "full throttle roll", "roll"],
				[14.0, {RT: 1.0}, "climb out", "climb"], [3.0, {RT: 0.5}, "done", "level"]]
	return []


func _flying_script() -> Array:
	match mode:
		"air":
			return [[3.0, {}, "level", "level"], [4.0, {}, "hands off", "trim"],
				[1.0, {PITCH: 1.0}, "pull", "speed"], [3.0, {}, "let go", "level"],
				[1.0, {PITCH: -1.0}, "push", "speed"], [3.0, {}, "let go", "level"],
				[1.0, {ROLL: 1.0}, "roll right", "speed"], [3.0, {}, "let go", "level"],
				[1.5, {"D-pad right": 1.0}, "yaw right", "speed"], [3.0, {}, "let go", "level"],
				[4.0, {BRAKE: 1.0}, "propeller brake", "hold"], [3.0, {}, "let go", "level"],
				[1.0, {}, "done", "level"]]
		"top":
			return [[_env("MUSTANG_TIME", 40.0), {RT: 1.0}, "full throttle", "hold"],
				[_env("MUSTANG_TIME", 40.0), {RT: 1.0, LT: 1.0}, "full throttle and boost", "hold"],
				[3.0, {RT: 1.0, LT: 1.0, ROLL: 1.0}, "full roll at speed", "pitch"],
				[3.0, {RT: 1.0, LT: 1.0}, "let go", "hold"],
				[6.0, {BRAKE: 1.0}, "propeller brake from top speed", "hold"], [1.0, {}, "done", "level"]]
		"climb":
			return [[2.0, {RT: 1.0, LT: 1.0}, "full power", "level"],
				[25.0, {RT: 1.0, LT: 1.0}, "straight up", "vertical"], [1.0, {}, "done", ""]]
		"turn":
			return [[2.0, {RT: 1.0}, "full throttle", "level"],
				[_env("MUSTANG_TIME", 8.0), {RT: 1.0, PITCH: 1.0}, "full stick back", "wings"],
				[4.0, {RT: 1.0}, "let go", "level"], [1.0, {}, "done", "level"]]
		"guns", "blimp":
			return [[1.0, {}, "level", "level"], [0.5, {}, "targets up", "setup"],
				[3.0, {}, "turn toward it, watch the lock", "chase"],
				[12.0, {GUNS: 1.0}, "guns", "chase"], [2.0, {}, "done", "level"]]
		"missile":
			return [[1.0, {}, "level", "level"], [0.5, {}, "targets up", "setup"],
				[2.0, {}, "watch the radar", "level"],
				[0.2, {MSL: 1.0}, "one missile", "level"], [25.0, {}, "watch it go", "level"], [1.0, {}, "done", "level"]]
	return []


func _run(delta: float) -> bool:
	var script := _script()
	if step == -1 or clock >= float(script[step][0]):
		_phase_end()
		step += 1
		clock = 0.0
		if step >= script.size():
			_finish()
			return true
		print("MUSTANG: --- ", script[step][2])
		stats["phase_start_v"] = main_body.linear_velocity
		stats["phase_start_nose"] = _nose()
		stats["phase_start_alt"] = _alt()
		stats["peak_g"] = 0.0
		stats["peak_turn"] = 0.0
		stats["peak_w"] = Vector3.ZERO
		if script[step][3] == "setup":
			_set_up_targets()
		if step == 1 and script[0][3] == "wind":
			_place_now()
	var held: Dictionary = (script[step][1] as Dictionary).duplicate()
	var pilot: String = script[step][3]
	match pilot:
		"roll":
			held[ROLL] = clampf(-_roll() * 0.02, -1.0, 1.0)
			if stats.has("liftoff"):
				held[PITCH] = clampf((15.0 - _pitch()) * 0.08, -1.0, 1.0)
			elif main_body.linear_velocity.length() > 50.0:
				held[PITCH] = clampf((12.0 - _pitch()) * 0.05, -1.0, 1.0)
		"climb":
			held[PITCH] = clampf((15.0 - _pitch()) * 0.08, -1.0, 1.0)
			held[ROLL] = clampf(-_roll() * 0.02, -1.0, 1.0)
		"level":
			if mode != "takeoff":
				_speed(held, cruise)
			_hold(held, hold_alt if mode != "takeoff" else _alt())
		"hold":
			_hold(held, hold_alt)
		"trim":
			pass
		"speed":
			if not held.has(RT):
				_speed(held, cruise)
		"wings":
			if not held.has(ROLL):
				held[ROLL] = clampf(-_roll() * 0.02, -1.0, 1.0) if absf(_pitch()) < 60.0 and absf(_roll()) < 90.0 else 0.0
		"pitch":
			var b := {}
			_hold(b, hold_alt)
		"vertical":
			held[PITCH] = clampf((88.0 - _pitch()) * 0.04, -1.0, 1.0)
			held[ROLL] = clampf(-_roll() * 0.02, -1.0, 1.0) if _pitch() < 70.0 else 0.0
		"setup":
			_speed(held, cruise)
			_hold(held, hold_alt)
		"wind":
			pass
		"chase":
			_chase(held)
	Gamepad.fake = held
	if mode in ["guns", "blimp", "missile"]:
		_look_ahead()
	clock += delta
	total += delta
	_watch(delta)
	var every := 0.1 if OS.get_environment("MUSTANG_FINE") != "" else 0.5
	if fmod(clock, every) < delta:
		print("MUSTANG: ", _line())
		if OS.get_environment("MUSTANG_TAIL") != "":
			var line := "MUSTANG:   small bodies (own frame):"
			for body in spawner.all_bodies():
				var rb := body as RigidBody3D
				if rb != main_body and rb.mass < 60.0 and rb.mass > 0.5:
					var rel: Vector3 = main_body.global_transform.affine_inverse() * rb.global_position
					if rel.z < -3.0 or rel.y < -1.0:
						line += " [%.1f kg %s]" % [rb.mass, str(rel.snapped(Vector3.ONE * 0.01))]
			print(line)
		if mode in ["guns", "blimp", "missile"] and combat != null:
			var lock: Dictionary = combat.gun_lock()
			var hud_lock: Array = (main.get_node("FlightHud")._read as Dictionary).get("gun_lock", [])
			if not lock.is_empty():
				stats["locked_seen"] = true
				if not hud_lock.is_empty():
					stats["hud_diamond"] = true
			if OS.get_environment("MUSTANG_DEBUG") != "":
				var gid := int(uids.get("gun_0", 0))
				var rec: Dictionary = spawner.record_of(gid)
				var aim: Dictionary = combat._aim_point()
				var cam := main.get_viewport().get_camera_3d()
				var muz: Array = combat._muzzle(gid, rec)
				print("MUSTANG:   body at %s nose %s, gun body %s" % [str(main_body.global_position), str(_nose().snapped(Vector3.ONE * 0.01)), str(muz[2] == main_body if muz.size() > 2 else "-")])
				print("MUSTANG:   debug aims=%s aim=%s cam=%s fwd=%s muzzle=%s list=%d lock_for=%s" % [str(rec.get("props", {}).get("aims", "?")), str(aim), str(cam.get_path() if cam else "none"),
						str((-cam.global_transform.basis.z).snapped(Vector3.ONE * 0.01)) if cam else "-", str(muz.slice(0, 2)), combat._lock_targets().size(), str(combat._lock_for(gid, rec, aim)).left(120)])
			var targets := []
			for node in main.get_tree().get_nodes_in_group("air_targets"):
				for t in node.air_targets():
					targets.append("%s %.0f m" % [str(t.get("name", "?")), (t["position"] as Vector3).distance_to(main_body.global_position)])
			if mode == "missile":
				print("MUSTANG:   ", _missiles_line())
			print("MUSTANG:   gun lock %s | gun0 locked %d dist %.0f firing %d | off nose %.1f deg %s | targets %s | shot down %d | msl %d" % [
					str(lock.get("name", "-")), int(_out("gun_0", "locked")), _out("gun_0", "lock_distance"), int(_out("gun_0", "firing")),
					float(stats.get("off", -1.0)), str(stats.get("chase", "")), str(targets),
					int(jets.stats["shot_down"]) - shot_start if jets != null else 0, _loaded()])
	return false


## Points the nose at the nearest air target: rolls it above the nose and
## pulls, or near enough, nudges it in with the stick and rudder.
func _chase(held: Dictionary) -> void:
	var best := {}
	var best_d := INF
	for node in main.get_tree().get_nodes_in_group("air_targets"):
		for t in node.air_targets():
			var dd := (t["position"] as Vector3).distance_to(main_body.global_position)
			if dd < best_d:
				best_d = dd
				best = t
	held[RT] = 1.0
	if best.is_empty():
		_hold(held, hold_alt)
		return
	var dl: Vector3 = main_body.global_transform.basis.inverse() * ((best["position"] as Vector3) - main_body.global_position)
	var off := rad_to_deg(atan2(Vector2(dl.x, dl.y).length(), dl.z))
	var up_err := rad_to_deg(atan2(dl.y, dl.z))
	var side_err := rad_to_deg(atan2(-dl.x, dl.z))      # + right
	var roll_err := rad_to_deg(atan2(-dl.x, dl.y))
	if off < 3.0:
		held[PITCH] = clampf(up_err * 0.3, -1.0, 1.0)
		held[ROLL] = clampf(-_roll() * 0.02 + side_err * 0.1, -1.0, 1.0)
		held["D-pad right" if side_err > 0.0 else "D-pad left"] = clampf(absf(side_err) * 0.5, 0.0, 1.0)
	else:
		held[ROLL] = clampf(roll_err * 0.03, -1.0, 1.0)
		held[PITCH] = clampf(off * 0.1, 0.0, 1.0) if absf(roll_err) < 45.0 else 0.0
	stats["off"] = off
	stats["chase"] = "roll_err %.0f pitch %.2f roll %.2f" % [roll_err, float(held.get(PITCH, 0.0)), float(held.get(ROLL, 0.0))]


## Keeps the camera (the crosshair) looking straight along the nose, as a
## pilot does.
func _look_ahead() -> void:
	var camera: Camera3D = root.get_viewport().get_camera_3d()
	if camera == null:
		return
	var player: Node = main.get_node("Player")
	var d := _nose()
	player.yaw = atan2(-d.x, -d.z)
	player.pitch = atan2(d.y, Vector2(d.x, d.z).length())


## The fired missiles: speed, and distance to the nearest air target.
func _missiles_line() -> String:
	var out := ""
	for body in spawner.all_bodies():
		var rb := body as RigidBody3D
		if not spawner.is_ordnance(rb):
			continue
		var near := INF
		for node in main.get_tree().get_nodes_in_group("air_targets"):
			for t in node.air_targets():
				near = minf(near, (t["position"] as Vector3).distance_to(rb.global_position))
		out += " [v %.0f, %.0f m to target]" % [rb.linear_velocity.length(), near]
	var seekers := ""
	for name in uids:
		if str(name).begins_with("mseeker_"):
			var o: Dictionary = spawner.outputs_of(int(uids[name]))
			if float(o.get("locked", 0.0)) > 0.5:
				seekers += " %s:%.0fm" % [name, float(o.get("distance", 0.0))]
	return "missiles%s | on-rail seekers locked:%s" % [out, seekers]


func _loaded() -> int:
	var n := 0
	for name in uids:
		if str(name).begins_with("mrack_"):
			n += int(_out(name, "loaded"))
	return n


func _watch(delta: float) -> void:
	var v := main_body.linear_velocity
	var g := _out("accel", "acceleration")
	stats["peak_g"] = maxf(float(stats.get("peak_g", 0.0)), g)
	if last_vel.length() > 5.0 and v.length() > 5.0:
		var rate := rad_to_deg(last_vel.angle_to(v)) / delta
		var smooth := lerpf(float(stats.get("turn_s", rate)), rate, 0.02)
		stats["turn_s"] = smooth
		stats["peak_turn"] = maxf(float(stats.get("peak_turn", 0.0)), smooth)
	var w := (main_body.global_transform.basis.inverse() * main_body.angular_velocity) * 57.2958
	var pw: Vector3 = stats.get("peak_w", Vector3.ZERO)
	stats["peak_w"] = Vector3(maxf(pw.x, absf(w.x)), maxf(pw.y, absf(w.y)), maxf(pw.z, absf(w.z)))
	last_vel = v
	var speed := v.length()
	var key := "top_%d" % step
	stats[key] = maxf(float(stats.get(key, 0.0)), speed)
	stats["top_mach_%d" % step] = maxf(float(stats.get("top_mach_%d" % step, 0.0)), _mach())
	if mode in ["guns", "blimp"] and step == 4 and clock > 3.0 and clock < 3.0 + delta * 1.5:
		var near := false
		for node in main.get_tree().get_nodes_in_group("air_targets"):
			for t in node.air_targets():
				if (t["position"] as Vector3).distance_to(main_body.global_position) < 4000.0:
					near = true
		if near:
			stats["alive_after"] = true
	if mode == "takeoff" and not stats.has("liftoff") and _out("dist", "distance") > 3.0 and step >= 1:
		stats["liftoff"] = [total, speed]
		print("MUSTANG: *** lift-off at %.1f m/s after %.1f s of throttle" % [speed, total - 3.0])
	if mode == "ground" and step == 0 and clock > 4.5 and not stats.has("rpm"):
		stats["rpm"] = [_out("motor_a", "shaft_speed"), _out("motor_b", "shaft_speed"), _out("prop_a", "speed"), _out("prop_b", "speed")]
	if mode == "ground" and step == 0 and clock > 3.5:
		stats["spin"] = maxf(float(stats.get("spin", 0.0)), absf(_roll()))
		if not stats.has("pitch_35"):
			stats["pitch_35"] = _pitch()
		stats["pitch_drift"] = absf(_pitch() - float(stats["pitch_35"]))


func _phase_end() -> void:
	if step < 0:
		return
	var v0: Vector3 = stats.get("phase_start_v", Vector3.ZERO)
	var v := main_body.linear_velocity
	var path_turn := rad_to_deg(v0.angle_to(v)) if v0.length() > 1.0 and v.length() > 1.0 else 0.0
	var nose_turn := rad_to_deg((stats.get("phase_start_nose", _nose()) as Vector3).angle_to(_nose()))
	stats["phase:" + str(_script()[step][2])] = {"g": float(stats.get("peak_g", 0.0)),
			"w": stats.get("peak_w", Vector3.ZERO), "v": v.length(), "top": float(stats.get("top_%d" % step, 0.0))}
	print("MUSTANG: ... phase over: path turned %.0f deg (%.1f deg/s), nose %.0f deg, peak path rate %.1f deg/s, peak g %.1f, peak body rates %s deg/s, speed %.0f (top %.1f, M %.2f), height change %.0f" % [
			path_turn, path_turn / maxf(clock, 0.01), nose_turn, float(stats.get("peak_turn", 0.0)),
			float(stats.get("peak_g", 0.0)), str((stats.get("peak_w", Vector3.ZERO) as Vector3).snapped(Vector3.ONE)),
			v.length(), float(stats.get("top_%d" % step, 0.0)), float(stats.get("top_mach_%d" % step, 0.0)),
			_alt() - float(stats.get("phase_start_alt", _alt()))])


func _finish() -> void:
	match mode:
		"ground":
			var rpm: Array = stats.get("rpm", [0, 0, 0, 0])
			_check(absf(float(rpm[0]) - 1700.0) < 60.0, "rear propeller at 1700 rpm (%.0f)" % float(rpm[0]))
			_check(absf(float(rpm[1]) + 3400.0) < 120.0, "front motor at -3400 rpm against the hub (%.0f)" % float(rpm[1]))
			_check(float(stats.get("spin", 9.0)) < 1.0, "their torque doesn't roll the plane (bank within %.2f deg)" % float(stats.get("spin", 9.0)))
			_check(float(stats.get("pitch_drift", 9.0)) < 1.0, "it sits steady on its tail wheel (within %.2f deg over 1.5 s)" % float(stats.get("pitch_drift", 9.0)))
		"takeoff":
			_check(stats.has("liftoff"), "lifts off (%s)" % str(stats.get("liftoff", "-")))
			_check(_out("g_gearup", "result") > 0.5, "gear up by itself")
		"air":
			var roll: Dictionary = stats.get("phase:roll right", {})
			var pull: Dictionary = stats.get("phase:pull", {})
			var brake: Dictionary = stats.get("phase:propeller brake", {})
			_check(float((roll.get("w", Vector3.ZERO) as Vector3).z) > 150.0, "rolls at 150 deg/s or more (%.0f)" % float((roll.get("w", Vector3.ZERO) as Vector3).z))
			_check(float(pull.get("g", 0.0)) > 6.0, "a full pull at ~110 m/s gives 6 g or more (%.1f)" % float(pull.get("g", 0.0)))
			_check(float(brake.get("v", 999.0)) < 80.0, "the propeller brake slows it from ~145 to under 80 m/s in 4 s (%.0f)" % float(brake.get("v", 999.0)))
		"turn":
			var turn: Dictionary = stats.get("phase:full stick back", {})
			_check(float(turn.get("g", 0.0)) > 9.0, "full stick back pulls 9 g or more (%.1f)" % float(turn.get("g", 0.0)))
		"top":
			_check(float(stats.get("top_1", 0.0)) > 270.0, "over 270 m/s on full throttle (%.0f)" % float(stats.get("top_1", 0.0)))
			_check(float(stats.get("top_mach_2", 0.0)) > 1.0, "supersonic with the boost (M %.2f)" % float(stats.get("top_mach_2", 0.0)))
			print("MUSTANG: *** top speed %.1f m/s (%.0f km/h, M %.2f) on full throttle, %.1f m/s (%.0f km/h, M %.2f) with the boost" % [
					float(stats.get("top_1", 0.0)), float(stats.get("top_1", 0.0)) * 3.6, float(stats.get("top_mach_1", 0.0)),
					float(stats.get("top_2", 0.0)), float(stats.get("top_2", 0.0)) * 3.6, float(stats.get("top_mach_2", 0.0))])
		"guns", "blimp", "missile":
			var down := int(jets.stats["shot_down"]) - shot_start
			var left := 0
			for node in main.get_tree().get_nodes_in_group("air_targets"):
				left += (node.air_targets() as Array).size()
			if mode == "missile":
				_check(down >= 1, "the missile shot the jet down (%d)" % down)
			else:
				_check(stats.has("locked_seen"), "the guns locked on")
				_check(stats.has("hud_diamond"), "the HUD marked the gun lock")
				_check(not stats.has("alive_after"), "target destroyed within 3 s of opening fire")
	_report_bodies()
	_check(lost.is_empty(), "nothing broken (%d parts lost %s)" % [lost.size(), str(lost.slice(0, 12))])
	print("MUSTANG: %d failures" % failures)
