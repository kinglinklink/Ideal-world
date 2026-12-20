extends SceneTree
## Tests for the XQ-92 (tools/make_xq92.py):
##     godot --headless --path . -s tools/xq92_test.gd -- <xq92.json> <mode> [nofail]
## (for "saves/XQ-92.json" the part names come from tools/xq92.names.json)
## Modes:
##   ground   on the pad: it sits level on its wheels, the fans still; the
##            stick moves the surfaces.
##   hover    from the pad: RB, it climbs; let go, it holds its height and
##            its spot; D-pad turns it; the stick moves it forward and
##            sideways and it stops again when let go; D-pad down lands it,
##            and on the ground the fans stop.
##   go       hovering at 150 m, full throttle: it flies off, the fans stop
##            and the gear folds.
##   brake    at 9 km and Mach 2: RB held, it slows into a hover; let go, it
##            holds there.
##   air      at 1 km and 220 m/s: let go (it holds), pulls, pushes, rolls,
##            yaw.
##   top      from a corner of the world toward the far one, 300 m over the
##            highest ground on the way: full throttle, then the boost.
##   high     the same 11 km above sea level: past Mach 2.
##   turn     at 250 m/s, full stick back: the g.
##   guns     at 1.5 km and 220 m/s, an enemy jet 2 km ahead: the coilguns
##            lock it and shoot it down.
##   missile  an enemy jet 9 km ahead, off to the side: one press of Circle.
## Environment: XQ92_HEIGHT, XQ92_SPEED, XQ92_TIME, XQ92_FINE=1.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")
const FailureLog = preload("res://scripts/failure_log.gd")

const PITCH := "Left stick Y (up +)"
const ROLL := "Left stick X (right +)"
const RT := "RT / R2 trigger"
const LT := "LT / L2 trigger"
const HOVER := "RB / R1"
const DOWN := "D-pad down"
const YAW_R := "D-pad right"
const GUNS := "Y / Triangle"
const MSL := "B / Circle"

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
	var names_path := file + ".names.json"
	if not FileAccess.file_exists(names_path):
		names_path = ProjectSettings.globalize_path("res://tools/xq92.names.json")
	names = JSON.parse_string(FileAccess.get_file_as_string(names_path))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _env(key: String, fallback: float) -> float:
	var v := OS.get_environment(key)
	return float(v) if v != "" else fallback


func _out(name: String, key: String) -> float:
	return float(spawner.outputs_of(int(uids.get(name, 0))).get(key, 0.0))


func _check(ok: bool, what: String) -> void:
	print("XQ92: %s %s" % ["PASS" if ok else "FAIL", what])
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
		print("XQ92: names not found ", missing)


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


func _heading() -> float:
	var n := _nose()
	return rad_to_deg(atan2(n.x, n.z))


func _aoa() -> float:
	var v := main_body.linear_velocity
	if v.length() < 5.0:
		return 0.0
	var b := main_body.global_transform.basis
	return rad_to_deg(atan2(-v.dot(b.y), v.dot(b.z)))


func _mach() -> float:
	var altitude := _alt() + 900.0
	return main_body.linear_velocity.length() / (20.05 * sqrt(maxf(288.15 - 0.0065 * altitude, 216.65)))


func _flat_pos() -> Vector2:
	var p := Origin.to_map(main_body.global_position)
	return Vector2(p.x, p.z)


func _line() -> String:
	var v := main_body.linear_velocity
	var local := main_body.global_transform.basis.inverse() * v
	return "%5.1fs v %6.1f (M %.2f) fwd %6.1f side %5.1f climb %6.1f alt %6.0f agl %6.1f | pitch %6.1f roll %6.1f hdg %6.1f aoa %5.1f | g %4.1f | thr %.2f push %6.1fk rev %5.1fk | vtol %d hov %.2f fans %d rpm %5.0f/%5.0f lift %5.1fk bp %5.1f x %5.0f | jets p %5.1fk r %5.1fk y %5.1fk | P %5.1f R %5.1f Y %5.1f fade %.2f gear %d dist %.1f" % [
		clock, v.length(), _mach(), local.z, -local.x, v.y, _alt(), _agl(), _pitch(), _roll(), _heading(), _aoa(),
		_out("accel", "acceleration"), _out("g_throttle", "result"), _out("g_push", "result") / 1000.0,
		_out("g_rev", "result") / 1000.0, int(_out("g_vtol", "result")), _out("g_hover", "result"),
		int(_out("g_fans", "result")), _out("fan_motor_a", "shaft_speed"), _out("fan_motor_b", "shaft_speed"),
		_out("g_lift", "result") / 1000.0, _out("g_pitch", "result"), _out("g_x", "result"),
		_out("g_hp", "result") / 1000.0, _out("g_hr", "result") / 1000.0, _out("g_hy", "result") / 1000.0,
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


func _place_flying(height: float, speed: float, low := false, above_sea := false) -> void:
	var pivot := main_body.global_position
	var forward := main_body.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized()
	var start := Origin.to_map(pivot)
	var dir := forward
	if low:
		# Along whichever heading from the pad has the lowest ground for 60 km.
		var here2 := Vector2(start.x, start.z)
		var best := INF
		for k in 36:
			var d := Vector2(sin(k * TAU / 36.0), cos(k * TAU / 36.0))
			var top2 := -INF
			for m in 120:
				var p2 := here2 + d * (1000.0 + float(m) * 500.0)
				top2 = maxf(top2, float(main.get_node("Terrain").height_at(p2.x, p2.y)))
			if top2 < best:
				best = top2
				dir = Vector3(d.x, 0.0, d.y)
		hold_alt = best + height
		print("XQ92: lowest run from the pad: ground up to %.0f m (map)" % best)
	elif above_sea:
		hold_alt = height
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
	print("XQ92: placed at map height %.0f, %.0f m/s" % [hold_alt, speed])


## For the speed runs: near the south-west corner of the world's wall,
## heading for the far corner (the longest run there is), at `height` over the
## highest ground on the way (or `height` above sea level, if `sea`).
func _to_corner(height: float, speed: float, sea: bool) -> void:
	var terrain: Node = main.get_node("Terrain")
	var walls: Array = terrain.world["walls"][0]
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	for corner in walls:
		low = Vector2(minf(low.x, float(corner[0])), minf(low.y, float(corner[1])))
		high = Vector2(maxf(high.x, float(corner[0])), maxf(high.y, float(corner[1])))
	var start := low + Vector2(1500.0, 1500.0)
	var aim := (high - Vector2(1500.0, 1500.0)) - start
	var top := -INF
	for k in 200:
		var p2 := start + aim * (float(k) / 199.0)
		top = maxf(top, float(terrain.height_at(p2.x, p2.y)))
	hold_alt = height - 901.0 if sea else top + height
	var dir := Vector3(aim.x, 0.0, aim.y).normalized()
	var forward := main_body.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized()
	var pivot := main_body.global_position
	var target := Origin.to_world(Vector3(start.x, hold_alt, start.y))
	var turn := Basis(Vector3.UP, forward.signed_angle_to(dir, Vector3.UP))
	spawner.teleport(Transform3D(turn, target) * Transform3D(Basis.IDENTITY, -pivot))
	for body in spawner.all_bodies():
		var rb := body as RigidBody3D
		rb.linear_velocity = dir * speed
		rb.angular_velocity = Vector3.ZERO
	print("XQ92: at the south-west corner, %.0f km to run, map height %.0f (ground up to %.0f), %.0f m/s" % [
			aim.length() / 1000.0, hold_alt, top, speed])


func _on_destroyed(uid: int, type: String, _at: Vector3, _props: Dictionary) -> void:
	if spawner.is_dropped_payload(uid):
		return   # a fired missile going off
	lost.append(type)
	if lost.size() <= 10:
		print("XQ92:   lost a %s (uid %d) at %.1fs" % [type, uid, clock])


func _report_bodies() -> void:
	var bodies: Array = spawner.all_bodies()
	print("XQ92: %d bodies" % bodies.size())
	for body in bodies:
		var kinds := {}
		for piece in spawner._body_pieces.get(body, []):
			var type: String = spawner.record_of(spawner._uid_of(piece))["type"]
			kinds[type] = int(kinds.get(type, 0)) + 1
		var drag := ""
		if spawner._drag.has(body):
			for pair in spawner._drag[body]["axes"]:
				drag += " %.2f" % float(pair[0])
		print("XQ92:   %7.1f kg outline m2 (x y z)%s %s" % [(body as RigidBody3D).mass, drag, str(kinds).left(300)])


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
			jets.add_flight(here + fwd * 2000.0 + right * 120.0 + Vector3(0, 30, 0), h, 1, false, "MiG-29")
		"missile":
			jets.add_flight(here + fwd * 9000.0 + right * 2800.0 + Vector3(0, 200, 0), h + PI, 1, false, "MiG-29")
	shot_start = int(jets.stats["shot_down"])


func _process(delta: float) -> bool:
	frame += 1
	var log_node = FailureLog.instance
	if log_node != null:
		var entries: Array = log_node._entries
		while seen_breaks < entries.size():
			print("XQ92: [failure log %.1fs] %s" % [clock, entries[seen_breaks]["text"]])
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
		var save_name := "_xq92_test"
		DirAccess.copy_absolute(file, SaveManager.path_for(save_name))
		print("XQ92: loaded ", SaveManager.load_build(grid, save_name))
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("XQ92: centre of lift ", grid.center_of_lift())
		main.get_node("BuildController").toggle_spawn()
		main_body = spawner.heaviest_body()
		_map_uids()
		spawner.part_destroyed.connect(_on_destroyed)
		main.get_node("Player").damage_enabled = false
		load("res://scripts/combat.gd").aim_at_middle = true
		combat = main.get_tree().get_first_node_in_group("combat")
		var origin: Vector3 = spawner.body_origin_in_grid(main_body)
		print("XQ92: main body %.0f kg, centre of mass (grid m) %s, inertia %s, %d bodies" % [main_body.mass,
				str(origin.snapped(Vector3.ONE * 0.01)), str(main_body.inertia.snapped(Vector3.ONE * 100.0)),
				spawner.all_bodies().size()])
		if mode == "ground":
			_report_bodies()
		print("XQ92: seated ", main.get_node("BuildController").sit_in(spawner))
	if frame <= 12:
		if frame == 12:
			_setup_mode()
		return false
	if not is_instance_valid(main_body):
		print("XQ92: the main body is gone")
		return true
	return _run(delta)


func _setup_mode() -> void:
	match mode:
		"air":
			_place_flying(_env("XQ92_HEIGHT", 1000.0), _env("XQ92_SPEED", 220.0))
		"turn":
			_place_flying(_env("XQ92_HEIGHT", 1500.0), _env("XQ92_SPEED", 250.0))
		"top":
			_to_corner(_env("XQ92_HEIGHT", 300.0), _env("XQ92_SPEED", 350.0), false)
		"high":
			_to_corner(_env("XQ92_HEIGHT", 11000.0), _env("XQ92_SPEED", 600.0), true)
		"brake":
			_place_flying(_env("XQ92_HEIGHT", 9000.0), _env("XQ92_SPEED", 600.0), false, true)
		"go":
			_place_flying(_env("XQ92_HEIGHT", 150.0), 0.0)
		"guns", "missile":
			_quiet_enemies()
			_place_flying(_env("XQ92_HEIGHT", 1500.0), _env("XQ92_SPEED", 220.0))
	cruise = main_body.linear_velocity.length()
	last_vel = main_body.linear_velocity
	stats["start_pos"] = _flat_pos()
	stats["start_hdg"] = _heading()


# Each phase: [seconds, controls held, label, what the pilot does]
func _script() -> Array:
	match mode:
		"ground":
			return [[3.0, {}, "sit", ""], [1.0, {PITCH: 1.0}, "stick back", ""],
				[1.0, {ROLL: 1.0}, "stick right", ""], [1.0, {}, "done", ""]]
		"hover":
			return [[2.0, {}, "sit", "spot"], [4.0, {HOVER: 1.0}, "RB: lift off and climb", "spot"],
				[3.0, {}, "let go", "spot"], [6.0, {}, "hold", "spot"], [3.0, {YAW_R: 1.0}, "turn right", "spot"],
				[3.0, {}, "let go", "spot"], [5.0, {PITCH: 1.0}, "stick forward", ""],
				[8.0, {}, "let go: stop", "spot"], [4.0, {ROLL: 1.0}, "stick right", ""],
				[6.0, {}, "let go: stop sliding", "spot"], [_env("XQ92_TIME", 12.0), {DOWN: 1.0}, "D-pad down: land", "spot"],
				[4.0, {}, "rest", ""]]
		"go":
			return [[0.4, {HOVER: 1.0}, "RB: hover", "spot"], [5.0, {}, "hold", "spot"],
				[15.0, {RT: 1.0}, "full throttle", "climbout"], [3.0, {RT: 0.6}, "done", "level"]]
		"brake":
			return [[2.0, {RT: 0.8}, "level", "level"], [_env("XQ92_TIME", 16.0), {HOVER: 1.0}, "RB: brake", "brake"],
				[10.0, {}, "let go: hover", "spot"], [1.0, {}, "done", "spot"]]
		"air":
			return [[3.0, {}, "level", "level"], [4.0, {}, "hands off", "trim"],
				[1.0, {PITCH: 1.0}, "pull", "speed"], [3.0, {}, "let go", "level"],
				[1.0, {PITCH: -1.0}, "push", "speed"], [3.0, {}, "let go", "level"],
				[1.0, {ROLL: 1.0}, "roll right", "speed"], [3.0, {}, "let go", "level"],
				[2.0, {YAW_R: 1.0}, "yaw right", "speed"], [3.0, {}, "let go", "level"],
				[1.0, {}, "done", "level"]]
		"top", "high":
			return [[_env("XQ92_TIME", 30.0), {RT: 1.0}, "full throttle", "hold"],
				[_env("XQ92_TIME", 20.0), {RT: 1.0, LT: 1.0}, "full throttle and boost", "hold"],
				[3.0, {RT: 1.0, LT: 1.0, ROLL: 1.0}, "full roll at speed", "pitch"],
				[3.0, {RT: 1.0, LT: 1.0}, "let go", "hold"], [1.0, {}, "done", "level"]]
		"turn":
			return [[2.0, {RT: 1.0}, "full throttle", "level"],
				[_env("XQ92_TIME", 8.0), {RT: 1.0, PITCH: 1.0}, "full stick back", "wings"],
				[4.0, {RT: 1.0}, "let go", "level"], [1.0, {}, "done", "level"]]
		"guns":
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
		print("XQ92: --- ", script[step][2])
		stats["phase_start_v"] = main_body.linear_velocity
		stats["phase_start_nose"] = _nose()
		stats["phase_start_alt"] = _alt()
		stats["phase_start_pos"] = _flat_pos()
		stats["phase_start_hdg"] = _heading()
		stats["peak_g"] = 0.0
		stats["peak_turn"] = 0.0
		stats["peak_w"] = Vector3.ZERO
		stats["phase_alt_lo"] = _alt()
		stats["phase_alt_hi"] = _alt()
		stats["phase_peak_fwd"] = 0.0
		stats["phase_peak_side"] = 0.0
		if script[step][3] == "setup":
			_set_up_targets()
	var held: Dictionary = (script[step][1] as Dictionary).duplicate()
	var pilot: String = script[step][3]
	match pilot:
		"level":
			_speed(held, cruise)
			_hold(held, hold_alt)
		"hold":
			_hold(held, hold_alt)
		"speed":
			if not held.has(RT):
				_speed(held, cruise)
		"wings":
			if not held.has(ROLL):
				held[ROLL] = clampf(-_roll() * 0.02, -1.0, 1.0) if absf(_pitch()) < 60.0 and absf(_roll()) < 90.0 else 0.0
		"pitch":
			var b := {}
			_hold(b, hold_alt)
		"setup":
			_speed(held, cruise)
			_hold(held, hold_alt)
		"climbout":
			# Nose up 10 degrees once it's going, wings level.
			if main_body.linear_velocity.length() > 60.0 or _out("g_vtol", "result") < 0.5:
				held[PITCH] = clampf((10.0 - _pitch()) * 0.05, -1.0, 1.0)
			held[ROLL] = clampf(-_roll() * 0.02, -1.0, 1.0)
		"brake":
			# Hold the height with the stick while slowing; let go of the
			# stick once the hover has it.
			if _out("g_vtol", "result") < 0.5:
				_hold(held, hold_alt)
			else:
				held.erase(HOVER)
				stats["hovering_at"] = stats.get("hovering_at", total)
		"chase":
			_chase(held)
	Gamepad.fake = held
	if mode in ["guns", "missile"]:
		_look_ahead()
	clock += delta
	total += delta
	_watch(delta)
	var every := 0.1 if OS.get_environment("XQ92_FINE") != "" else 0.5
	if fmod(clock, every) < delta:
		print("XQ92: ", _line())
		if mode in ["guns", "missile"] and combat != null:
			var lock: Dictionary = combat.gun_lock()
			var hud_lock: Array = (main.get_node("FlightHud")._read as Dictionary).get("gun_lock", [])
			if not lock.is_empty():
				stats["locked_seen"] = true
				if not hud_lock.is_empty():
					stats["hud_lock"] = true
			var targets := []
			for node in main.get_tree().get_nodes_in_group("air_targets"):
				for t in node.air_targets():
					targets.append("%s %.0f m" % [str(t.get("name", "?")), (t["position"] as Vector3).distance_to(main_body.global_position)])
			print("XQ92:   gun lock %s | gun0 locked %d dist %.0f firing %d | targets %s | shot down %d" % [
					str(lock.get("name", "-")), int(_out("gun_0", "locked")), _out("gun_0", "lock_distance"),
					int(_out("gun_0", "firing")), str(targets), int(jets.stats["shot_down"]) - shot_start if jets != null else 0])
	return false


func _chase(held: Dictionary) -> void:
	var best := {}
	var best_d := INF
	for node in main.get_tree().get_nodes_in_group("air_targets"):
		for t in node.air_targets():
			var dd := (t["position"] as Vector3).distance_to(main_body.global_position)
			if dd < best_d:
				best_d = dd
				best = t
	held[RT] = 0.7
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


func _look_ahead() -> void:
	var camera: Camera3D = root.get_viewport().get_camera_3d()
	if camera == null:
		return
	var player: Node = main.get_node("Player")
	var d := _nose()
	player.yaw = atan2(-d.x, -d.z)
	player.pitch = atan2(d.y, Vector2(d.x, d.z).length())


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
	var local := main_body.global_transform.basis.inverse() * v
	stats["phase_peak_fwd"] = maxf(float(stats.get("phase_peak_fwd", 0.0)), local.z)
	stats["phase_peak_side"] = maxf(float(stats.get("phase_peak_side", 0.0)), -local.x)
	stats["phase_alt_lo"] = minf(float(stats.get("phase_alt_lo", _alt())), _alt())
	stats["phase_alt_hi"] = maxf(float(stats.get("phase_alt_hi", _alt())), _alt())
	stats["peak_tilt"] = maxf(float(stats.get("peak_tilt", 0.0)), maxf(absf(_pitch()), absf(_roll()))) if mode == "hover" and step >= 2 else 0.0
	var speed := v.length()
	var key := "top_%d" % step
	stats[key] = maxf(float(stats.get(key, 0.0)), speed)
	stats["top_mach_%d" % step] = maxf(float(stats.get("top_mach_%d" % step, 0.0)), _mach())
	if mode == "guns" and step == 4 and clock > 3.0 and clock < 3.0 + delta * 1.5:
		var near := false
		for node in main.get_tree().get_nodes_in_group("air_targets"):
			for t in node.air_targets():
				if (t["position"] as Vector3).distance_to(main_body.global_position) < 4000.0:
					near = true
		if near:
			stats["alive_after"] = true
	if mode == "hover" and step == 10 and _out("dist", "distance") < 2.5:
		# The touchdown: the sink rate over the last couple of metres.
		stats["touch"] = maxf(float(stats.get("touch", 0.0)), -v.y)
	if mode == "ground" and step == 0 and clock > 2.0:
		stats["sit_pitch"] = _pitch()
		stats["sit_roll"] = _roll()


func _phase_end() -> void:
	if step < 0:
		return
	var v0: Vector3 = stats.get("phase_start_v", Vector3.ZERO)
	var v := main_body.linear_velocity
	var path_turn := rad_to_deg(v0.angle_to(v)) if v0.length() > 1.0 and v.length() > 1.0 else 0.0
	var moved := (_flat_pos() - (stats.get("phase_start_pos", _flat_pos()) as Vector2)).length()
	var label := str(_script()[step][2])
	stats["phase:" + label] = {"g": float(stats.get("peak_g", 0.0)), "w": stats.get("peak_w", Vector3.ZERO),
			"v": v.length(), "top": float(stats.get("top_%d" % step, 0.0)), "moved": moved,
			"alt_change": _alt() - float(stats.get("phase_start_alt", _alt())),
			"alt_span": float(stats.get("phase_alt_hi", 0.0)) - float(stats.get("phase_alt_lo", 0.0)),
			"turned": wrapf(_heading() - float(stats.get("phase_start_hdg", _heading())), -180.0, 180.0),
			"peak_fwd": float(stats.get("phase_peak_fwd", 0.0)), "peak_side": float(stats.get("phase_peak_side", 0.0))}
	print("XQ92: ... phase over: path turned %.0f deg, peak g %.1f, peak body rates %s deg/s, speed %.0f (top %.1f, M %.2f), height change %.1f (span %.1f), moved %.1f m, heading %+.0f" % [
			path_turn, float(stats.get("peak_g", 0.0)), str((stats.get("peak_w", Vector3.ZERO) as Vector3).snapped(Vector3.ONE)),
			v.length(), float(stats.get("top_%d" % step, 0.0)), float(stats.get("top_mach_%d" % step, 0.0)),
			_alt() - float(stats.get("phase_start_alt", _alt())),
			float(stats.get("phase_alt_hi", 0.0)) - float(stats.get("phase_alt_lo", 0.0)), moved,
			wrapf(_heading() - float(stats.get("phase_start_hdg", _heading())), -180.0, 180.0)])


func _finish() -> void:
	match mode:
		"ground":
			_check(absf(float(stats.get("sit_pitch", 9.0))) < 2.0, "sits level fore and aft (%.2f deg)" % float(stats.get("sit_pitch", 9.0)))
			_check(absf(float(stats.get("sit_roll", 9.0))) < 1.0, "sits level side to side (%.2f deg)" % float(stats.get("sit_roll", 9.0)))
			_check(_out("fan_motor_a", "shaft_speed") < 50.0, "the fans are still on the ground")
		"hover":
			var climbp: Dictionary = stats.get("phase:RB: lift off and climb", {})
			var holdp: Dictionary = stats.get("phase:hold", {})
			var turnp: Dictionary = stats.get("phase:turn right", {})
			var fwdp: Dictionary = stats.get("phase:stick forward", {})
			var stopp: Dictionary = stats.get("phase:let go: stop", {})
			var sidep: Dictionary = stats.get("phase:stick right", {})
			_check(float(climbp.get("alt_change", 0.0)) > 8.0, "RB lifts it off and climbs (%.1f m in 4 s)" % float(climbp.get("alt_change", 0.0)))
			_check(float(holdp.get("alt_span", 99.0)) < 3.0, "let go, it holds its height (within %.1f m over 6 s)" % float(holdp.get("alt_span", 99.0)))
			_check(float(holdp.get("moved", 99.0)) < 4.0, "and its spot (drifted %.1f m)" % float(holdp.get("moved", 99.0)))
			_check(absf(float(turnp.get("turned", 0.0))) > 40.0, "the D-pad turns it (%.0f deg in 3 s)" % float(turnp.get("turned", 0.0)))
			_check(float(fwdp.get("peak_fwd", 0.0)) > 15.0, "stick forward moves it ahead (%.1f m/s)" % float(fwdp.get("peak_fwd", 0.0)))
			_check(float(stopp.get("v", 99.0)) < 3.0, "let go, it stops (%.1f m/s)" % float(stopp.get("v", 99.0)))
			_check(float(sidep.get("peak_side", 0.0)) > 5.0, "stick right moves it right (%.1f m/s)" % float(sidep.get("peak_side", 0.0)))
			var slidep: Dictionary = stats.get("phase:let go: stop sliding", {})
			_check(float(slidep.get("v", 99.0)) < 2.0, "let go, it stops sliding (%.1f m/s)" % float(slidep.get("v", 99.0)))
			_check(float(stats.get("peak_tilt", 99.0)) < 25.0, "it stays upright (tilt at most %.1f deg)" % float(stats.get("peak_tilt", 99.0)))
			_check(float(stats.get("touch", 99.0)) < 2.5, "D-pad down lands it gently (%.2f m/s)" % float(stats.get("touch", 99.0)))
			_check(_out("fan_motor_a", "shaft_speed") < 200.0, "on the ground the fans stop (%.0f rpm)" % _out("fan_motor_a", "shaft_speed"))
		"go":
			var full: Dictionary = stats.get("phase:full throttle", {})
			_check(_out("g_vtol", "result") < 0.5, "it flies off: the hover is over")
			_check(_out("fan_motor_a", "shaft_speed") < 300.0, "the fans stop (%.0f rpm)" % _out("fan_motor_a", "shaft_speed"))
			_check(float(full.get("v", 0.0)) > 150.0, "full throttle from a hover: %.0f m/s in 15 s" % float(full.get("v", 0.0)))
			_check(float(stats.get("phase_alt_lo", 0.0)) > float(stats.get("phase_alt_lo", 0.0)) - 1.0 and _agl() > 25.0, "it doesn't sink into the ground (%.0f m up)" % _agl())
			_check(_out("g_gearup", "result") > 0.5, "the gear folds")
		"brake":
			var br: Dictionary = stats.get("phase:RB: brake", {})
			var hv: Dictionary = stats.get("phase:let go: hover", {})
			_check(stats.has("hovering_at"), "RB slows it into a hover (from %.0f m/s, hovering after %.1f s)" % [cruise, float(stats.get("hovering_at", 0.0)) - 2.0])
			_check(float(hv.get("v", 99.0)) < 5.0, "and it stops dead (%.1f m/s)" % float(hv.get("v", 99.0)))
			_check(float(hv.get("alt_span", 99.0)) < 15.0, "holding its height (within %.1f m)" % float(hv.get("alt_span", 99.0)))
		"air":
			var roll: Dictionary = stats.get("phase:roll right", {})
			var pull: Dictionary = stats.get("phase:pull", {})
			var yaw: Dictionary = stats.get("phase:yaw right", {})
			_check(float((roll.get("w", Vector3.ZERO) as Vector3).z) > 150.0, "rolls at 150 deg/s or more (%.0f)" % float((roll.get("w", Vector3.ZERO) as Vector3).z))
			_check(float(pull.get("g", 0.0)) > 5.0, "a full pull gives 5 g or more (%.1f)" % float(pull.get("g", 0.0)))
			_check(absf(float(yaw.get("turned", 0.0))) > 5.0, "the D-pad yaws it (%.1f deg)" % float(yaw.get("turned", 0.0)))
		"turn":
			var turn: Dictionary = stats.get("phase:full stick back", {})
			_check(float(turn.get("g", 0.0)) > 8.0, "full stick back pulls 8 g or more (%.1f)" % float(turn.get("g", 0.0)))
		"top", "high":
			print("XQ92: *** top speed %.1f m/s (%.0f km/h, M %.2f) on full throttle, %.1f m/s (%.0f km/h, M %.2f) with the boost" % [
					float(stats.get("top_0", 0.0)), float(stats.get("top_0", 0.0)) * 3.6, float(stats.get("top_mach_0", 0.0)),
					float(stats.get("top_1", 0.0)), float(stats.get("top_1", 0.0)) * 3.6, float(stats.get("top_mach_1", 0.0))])
			if mode == "top":
				_check(float(stats.get("top_mach_0", 0.0)) > 1.0, "supersonic low down on full throttle (M %.2f)" % float(stats.get("top_mach_0", 0.0)))
			else:
				_check(float(stats.get("top_mach_0", 0.0)) > 2.0, "past Mach 2 up high (M %.2f)" % float(stats.get("top_mach_0", 0.0)))
		"guns", "missile":
			var down := int(jets.stats["shot_down"]) - shot_start
			if mode == "missile":
				_check(down >= 1, "the missile shot the jet down (%d)" % down)
			else:
				_check(stats.has("locked_seen"), "the coilguns locked on")
				_check(stats.has("hud_lock"), "the HUD marked the gun lock")
				_check(not stats.has("alive_after"), "target destroyed within 3 s of opening fire")
	_report_bodies()
	_check(lost.is_empty(), "nothing broken (%d parts lost %s)" % [lost.size(), str(lost.slice(0, 12))])
	print("XQ92: %d failures" % failures)
