extends SceneTree
## Systems and flight test for the B-1B build (tools/make_b1.py):
##     godot --headless --path . -s tools/b1_test.gd -- <b1.json> [ground|takeoff|air|fast|bomb|homing|gear|ladder] [nofail]
## Loads it, spawns it, sits in it and works its controls through a fake
## controller, printing what every system does and every part that breaks.
## ground: on the pad; takeoff: from the start of Wild Horse Island's runway;
## air: from 600 m at 150 m/s with a test pilot holding height; fast: flat
## out with the afterburners from the south-west corner, 1 km up; bomb:
## 1.5 km above the ground 6 km short of a ground target site, heading for
## it: one guided bomb, then the rest; homing: four blimps put up ahead,
## then RB; gear: over the lake, the gear by itself and by hand; ladder: on
## foot, up the boarding ladder to the seat.
## B1_HEIGHT=<m> changes the test pilot's height, B1_STRESS=1 prints the
## most loaded joints, B1_FINE=1 prints ten times a second.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const FailureLog = preload("res://scripts/failure_log.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")
const Units = preload("res://scripts/units.gd")
const Profiler = preload("res://scripts/profiler.gd")

var main: Node
var spawner: Node
var grid: Node
var frame := 0
var file := ""
var mode := "ground"
var no_fail := false
var names: Dictionary = {}
var uids: Dictionary = {}
var main_body: RigidBody3D
var step := -1
var clock := 0.0
var seen_breaks := 0
var start_speed := 150.0
var cruise := 150.0
var blasts: Array = []        # [radius, distance from the jet, from the seat, map position]
var shots := {"missile": 0, "bomb": 0}
var was_loaded := {}
var jet_lost: Array = []
var duds := 0
var top_speed := 0.0
var site_centre := Vector2.ZERO
var tick_ms: Array = []
var _last_violent := -100000
var runway_start := Vector2.ZERO   # map x, z where the takeoff starts
var runway_along := Vector2.ZERO   # the runway's direction, map x, z
var last_off := 999.0             # the nose's angle off the runway last frame

# Each phase: [seconds, controls held, label, test pilot holds height, height above the ground]
const GROUND := [
	[1.5, {}, "idle"],
	[1.0, {"Left stick Y (up +)": 1.0}, "stick back"],
	[1.0, {"Left stick Y (up +)": -1.0}, "stick forward"],
	[1.0, {"Left stick X (right +)": 1.0}, "stick right"],
	[1.0, {"D-pad down": 1.0}, "air brake"],
	[1.0, {"D-pad right": 1.0}, "rudder right"],
	[0.2, {"D-pad up": 1.0}, "gear up asked, on the ground"],
	[2.0, {}, "gear should stay down"],
	[0.2, {"LB / L1": 1.0}, "wings back"],
	[7.0, {}, "sweeping"],
	[0.2, {"LB / L1": 1.0}, "wings forward"],
	[7.0, {}, "sweeping"],
	[0.5, {"RT / R2 trigger": 0.5}, "half throttle"],
	[0.3, {"RT / R2 trigger": 1.0}, "full throttle"],
	[1.5, {}, "throttle off"],
	[0.3, {"Y / Triangle": 1.0}, "bomb button on the ground (nothing)"],
	[1.0, {}, "done"],
]
const TAKEOFF := [
	[3.0, {}, "idle on the runway"],
	[10.0, {"RT / R2 trigger": 1.0}, "full throttle roll"],
	[3.0, {"RT / R2 trigger": 1.0, "Left stick Y (up +)": 0.5}, "rotate"],
	[2.0, {"RT / R2 trigger": 1.0}, "climb out"],
	[10.0, {"RT / R2 trigger": 0.8}, "climbing: the gear goes up by itself past 50 m"],
	[1.0, {"RT / R2 trigger": 0.5}, "done"],
]
const AIR := [
	[3.0, {}, "level", true],
	[8.0, {}, "the gear went up by itself", true],
	[1.0, {"Left stick Y (up +)": 1.0}, "pull", false],
	[3.0, {}, "let go", true],
	[1.0, {"Left stick Y (up +)": -1.0}, "push", false],
	[3.0, {}, "let go", true],
	[1.0, {"Left stick X (right +)": 1.0}, "roll right", false],
	[3.0, {}, "let go", true],
	[1.0, {"Left stick X (right +)": -1.0}, "roll left", false],
	[3.0, {}, "let go", true],
	[1.5, {"D-pad right": 1.0}, "yaw right", false],
	[3.0, {}, "let go", true],
	[0.2, {"LB / L1": 1.0}, "wings back", true],
	[7.0, {}, "swept", true],
	[1.0, {"Left stick Y (up +)": 1.0}, "pull, swept", false],
	[3.0, {}, "let go", true],
	[1.0, {"Left stick X (right +)": 1.0}, "roll right, swept", false],
	[3.0, {}, "let go", true],
	[0.2, {"LB / L1": 1.0}, "wings forward", true],
	[7.0, {}, "spread", true],
	[2.0, {"D-pad down": 1.0}, "air brake", true],
	[2.0, {}, "let go", true],
	[0.2, {"D-pad up": 1.0}, "gear down", true],
	[8.0, {}, "gear coming down", true],
	[1.0, {}, "done", true],
]
const FAST := [
	[2.0, {}, "level", true],
	[30.0, {"RT / R2 trigger": 1.0, "LT / L2 trigger": 1.0}, "full afterburner", true],
	[12.0, {"RT / R2 trigger": 1.0, "LT / L2 trigger": 1.0}, "full afterburner", true],
	[2.0, {"RT / R2 trigger": 1.0, "LT / L2 trigger": 1.0, "Left stick Y (up +)": 0.5}, "pull at speed", false],
	[3.0, {"RT / R2 trigger": 1.0, "LT / L2 trigger": 1.0}, "let go", true],
	[2.0, {"RT / R2 trigger": 1.0, "LT / L2 trigger": 1.0, "Left stick X (right +)": 1.0}, "roll at speed", false],
	[3.0, {"RT / R2 trigger": 1.0, "LT / L2 trigger": 1.0}, "let go", true],
	[1.0, {"RT / R2 trigger": 1.0, "LT / L2 trigger": 1.0, "D-pad right": 1.0}, "yaw at speed", false],
	[3.0, {"RT / R2 trigger": 1.0, "LT / L2 trigger": 1.0}, "let go", true],
	[10.0, {}, "throttle off", true],
	[4.0, {"D-pad down": 1.0}, "air brake", true],
	[1.0, {}, "done", true],
]
const BOMB := [
	[3.0, {}, "level, heading for the site", true],
	[0.2, {"Y / Triangle": 1.0}, "Y: one guided bomb", true],
	[20.0, {}, "away", true],
	[0.2, {"X / Square": 1.0}, "X: every bomb left", true],
	[25.0, {}, "away", true],
	[1.0, {}, "done", true],
]
const HOMING := [
	[2.0, {}, "level, the radar looking", true],
	[0.2, {"RB / R1": 1.0}, "RB: all four, split over the blimps", true],
	[14.0, {}, "homing", true],
	[1.0, {}, "done", true],
]
const GEAR := [
	[4.0, {}, "at 80 m: the gear went up by itself", true, 80.0],
	[16.0, {}, "down to 25 m: the gear comes down by itself below 35 m", true, 25.0],
	[16.0, {}, "back up to 80 m: the gear goes up by itself past 50 m", true, 80.0],
	[0.2, {"D-pad up": 1.0}, "D-pad up at 80 m: gear down by hand", true, 80.0],
	[8.0, {}, "stays down", true, 80.0],
	[0.2, {"D-pad up": 1.0}, "D-pad up again: gear up by hand", true, 80.0],
	[8.0, {}, "up", true, 80.0],
	[1.0, {}, "done", true, 80.0],
]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	file = args[0]
	for arg in args:
		if arg in ["air", "ground", "takeoff", "fast", "bomb", "homing", "gear", "ladder"]:
			mode = arg
	no_fail = args.has("nofail")
	if mode == "fast":
		start_speed = 200.0
		cruise = 200.0
	if mode == "bomb":
		start_speed = 220.0
		cruise = 220.0
	names = JSON.parse_string(FileAccess.get_file_as_string(file + ".names.json"))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _out(name: String) -> Dictionary:
	return spawner._outputs.get(int(uids.get(name, 0)), {})


func _angle(name: String) -> String:
	return "%5.1f" % float(_out(name).get("angle", 0.0))


func _length(name: String) -> String:
	var uid := int(uids.get(name, 0))
	for item in spawner.sliders():
		if int(item["uid"]) == uid:
			return "%4.1f" % ((float(item["start"]) + float(item["setpoint"])) / Units.CELL)
	return "  - "


func _agl() -> float:
	return float(spawner.outputs_of(int(uids.get("dist", 0))).get("distance", 0.0))


func _attitude() -> String:
	var b := main_body.global_transform.basis
	var nose := b.z
	var up := b.y
	var right := -b.x
	var pitch := rad_to_deg(asin(clampf(nose.y, -1, 1)))
	var roll := rad_to_deg(atan2(-right.y, up.y))
	var heading := rad_to_deg(atan2(nose.x, nose.z))
	var v := main_body.linear_velocity
	var alt := Origin.to_map(main_body.global_position).y
	var aoa := rad_to_deg(atan2(-v.dot(up), maxf(v.dot(nose), 1.0)))
	return "pitch %6.1f roll %6.1f hdg %6.1f aoa %5.1f | v %6.1f fwd %6.1f climb %6.1f | alt %5.0f agl %5.0f" % [
		pitch, roll, heading, aoa, v.length(), v.dot(nose), v.y, alt, _agl()]


func _systems() -> String:
	var line := "in L %s/%s R %s/%s out L %s/%s R %s/%s | stab %s %s rud %s noz %s %s steer %s | wing %s %s | gear %s %s %s door %s %s %s" % [
		_angle("inner_L_top"), _angle("inner_L_bottom"), _angle("inner_R_top"), _angle("inner_R_bottom"),
		_angle("outer_L_top"), _angle("outer_L_bottom"), _angle("outer_R_top"), _angle("outer_R_bottom"),
		_angle("stab_L"), _angle("stab_R"), _angle("rudder"), _angle("nozzle_L"), _angle("nozzle_R"), _angle("steer"),
		_angle("pivot_L"), _angle("pivot_R"),
		_length("gear_0"), _length("gear_1"), _length("gear_2"), _length("door_0"), _length("door_1"), _length("door_2")]
	line += " | bays %s %s %s" % [_angle("bay_front_0"), _angle("bay_middle_0"), _angle("bay_aft_0")]
	var thrust: Dictionary = _out("thrust_L")
	var burner: Dictionary = _out("burner_L")
	line += " | thrust %.0fk + %.0fk" % [float(thrust.get("thrust", 0.0)) / 1000.0, float(burner.get("thrust", 0.0)) / 1000.0]
	var racks := ""
	for name in _rack_names():
		if str(name).begins_with("bomb") and not racks.contains(" "):
			racks += " bombs "
		racks += "%d" % int(float(spawner.outputs_of(int(uids.get(name, 0))).get("loaded", 0.0)))
	line += " | racks %s" % racks
	var ladder: Dictionary = spawner.record_of(int(uids.get("ladder", 0)))
	if not ladder.is_empty():
		line += " ladder %s" % ("away" if spawner.input_value(ladder.get("links", {}), "stowed", 0.0) != 0.0 else "out")
	var tip: Array = spawner.part_frame(int(uids.get("tip_L", 0)))
	if not tip.is_empty():
		var local: Vector3 = main_body.global_transform.affine_inverse() * (tip[0] as Transform3D).origin
		line += " | left tip x %.1f z %.1f" % [local.x / 0.25, local.z / 0.25]
	return line


func _radar_line() -> String:
	var line := ""
	for name in ["air_radar", "ground_radar"]:
		var out: Dictionary = _out(name)
		line += "%s lock %d %.0f m hp %.0f | " % [name, int(out.get("locked", 0.0)), float(out.get("distance", 0.0)),
				float(out.get("health", 0.0))]
	return line


func _map_uids() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
	var parts: Array = data["parts"]
	# A build from before the wider pad loads moved across into its middle.
	var width := int(data.get("pad_width_blocks", BuildGrid.OLD_WIDTH))
	var shift := (BuildGrid.SIZE.x - width) / 2 * 200 if width < BuildGrid.SIZE.x else 0
	var by_place := {}
	for uid in grid.all_uids():
		var record: Dictionary = grid.get_part(uid)
		by_place["%s %s" % [record["type"], str(record["pos"])]] = uid
	for name in names:
		var entry: Dictionary = parts[int(names[name])]
		var p: Array = entry["pos"]
		var pos := Vector3i(roundi(float(p[0]) * 200.0) + shift, roundi(float(p[1]) * 200.0), roundi(float(p[2]) * 200.0))
		uids[name] = by_place.get("%s %s" % [entry["type"], str(pos)], 0)


func _report_build() -> void:
	var mass := 0.0
	var moment := Vector3.ZERO
	for uid in grid.all_uids():
		var record: Dictionary = grid.get_part(uid)
		if BuildGrid.is_hidden_control(record):
			continue
		var m := BuildGrid.mass_of(record)
		mass += m
		moment += BuildGrid.centroid_of(record) * m
	var cg := moment / mass / Units.CELL
	print("B1: build mass %.0f kg, centre of mass (cells) %s" % [mass, str(cg.snapped(Vector3.ONE * 0.1))])
	print("B1: centre of lift ", grid.center_of_lift())


func _report_bodies() -> void:
	var bodies: Array = spawner.all_bodies()
	print("B1: %d bodies" % bodies.size())
	for body in bodies:
		var rb := body as RigidBody3D
		if rb.mass < 2000.0 and mode != "ground":
			continue
		var kinds := {}
		for piece in spawner._body_pieces.get(body, []):
			var type: String = spawner.record_of(spawner._uid_of(piece))["type"]
			kinds[type] = int(kinds.get(type, 0)) + 1
		var where := Origin.to_map(rb.global_position)
		print("B1:   %7.0f kg %s %s" % [rb.mass, str(where.snapped(Vector3.ONE * 0.1)), str(kinds)])


func _process(delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		if no_fail:
			load("res://scripts/stress.gd").failure = false
		var save_name := "_b1_test_%d" % OS.get_process_id()   # two runs at once mustn't load each other's build
		DirAccess.copy_absolute(file, SaveManager.path_for(save_name))
		var result: Dictionary = SaveManager.load_build(grid, save_name)
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("B1: loaded ", result)
		_map_uids()
		_report_build()
		main.get_node("BuildController").message.connect(func(text: String) -> void:
			print("B1: says: ", text.replace("\n", " | ")))
		main.get_node("BuildController").toggle_spawn()
		main_body = spawner.heaviest_body()
		spawner.part_destroyed.connect(_on_destroyed)
		_report_bodies()
		if mode != "ladder":
			print("B1: seated ", main.get_node("BuildController").sit_in(spawner))
		main.get_node("Player").damage_enabled = false
	if frame == 12 and mode == "takeoff":
		_to_runway()
	if frame == 12 and _flying():
		var lift := Vector3(0, _cruise_height(), 0)
		var forward: Vector3 = main_body.global_transform.basis.z
		if mode == "gear":
			forward = _over_the_lake()
			lift = Vector3.ZERO
		elif mode == "fast":
			forward = _to_the_corner()
			lift = Vector3.ZERO
		elif mode == "bomb":
			forward = _to_the_site()
			lift = Vector3.ZERO
		for body in spawner.all_bodies():
			var rb := body as RigidBody3D
			rb.global_position += lift
			rb.linear_velocity = forward * start_speed
	if frame == 14 and mode == "homing":
		_put_up_blimps()
	if frame >= 9 and OS.get_environment("B1_JUMP") != "" and (_last_violent < 0 or frame - _last_violent < 3):
		var logic: Node = main.get_node("Logic")
		var violent := false
		for entry in logic._detectors:
			var out: Dictionary = entry[2]
			if float(out.get("acceleration", 0.0)) > 15.0:
				violent = true
				print("B1: f%d detector %d %.1f g %s" % [frame, int(entry[0]), float(out["acceleration"]), _describe(int(entry[0]))])
		if not violent:
			for body in spawner.all_bodies():
				var rbody := body as RigidBody3D
				if rbody.angular_velocity.length() > 6.0 or rbody.linear_velocity.length() > 40.0:
					violent = true
					print("B1: f%d fast body %.0f kg" % [frame, rbody.mass])
					break
		if violent or (frame - _last_violent) < 3:
			if violent:
				_last_violent = frame
			for body in spawner.all_bodies():
				var rb := body as RigidBody3D
				var kinds := {}
				for piece in spawner._body_pieces.get(body, []):
					var type: String = spawner.record_of(spawner._uid_of(piece))["type"]
					kinds[type] = int(kinds.get(type, 0)) + 1
				print("B1:    body %.0f kg v %s w %s at %s %s" % [rb.mass, str(rb.linear_velocity.snapped(Vector3.ONE * 0.01)),
						str(rb.angular_velocity.snapped(Vector3.ONE * 0.01)), str(Origin.to_map(rb.global_position).snapped(Vector3.ONE * 0.01)),
						str(kinds).substr(0, 80)])
			print("B1:    origin offset ", Origin.offset, " player ", main.get_node("Player").global_position)
		for i in 4:
			var o: Dictionary = spawner.outputs_of(int(uids.get("bomb_seeker_%d" % i, 0)))
			if float(o.get("near", 0.0)) != 0.0:
				print("B1: f%d bomb seeker %d %s" % [frame, i, str(o)])
	if frame <= 12:
		return false
	if mode == "ladder":
		return _ladder_test(delta)
	var script: Array = {"ground": GROUND, "takeoff": TAKEOFF, "air": AIR, "fast": FAST, "bomb": BOMB,
			"homing": HOMING, "gear": GEAR}[mode]
	if not is_instance_valid(main_body):
		print("B1: the main body is gone")
		var gone_log = FailureLog.instance
		if gone_log != null:
			for entry in (gone_log._entries as Array).slice(seen_breaks):
				print("B1:   BREAK ", entry["text"])
		return true
	if step == -1 or clock >= float(script[step][0]):
		step += 1
		clock = 0.0
		if step >= script.size():
			_report_bodies()
			_report_weapons()
			if mode == "bomb":
				_report_site()
			if mode == "homing":
				_report_blimps()
			if not tick_ms.is_empty():
				var total := 0.0
				for t in tick_ms:
					total += float(t)
				print("B1: === physics step %.2f ms on average over %d frames" % [total / tick_ms.size(), tick_ms.size()])
			print("B1: === top speed %.0f m/s" % top_speed)
			return true
		if mode in ["gear", "takeoff", "air"]:
			print("B1: (gear %s)" % ("down" if float(_length("gear_0")) > 4.0 else "up"))
		print("B1: --- ", script[step][2])
	var held: Dictionary = (script[step][1] as Dictionary).duplicate()
	if _flying() and not held.has("RT / R2 trigger"):
		var fwd := main_body.linear_velocity.dot(main_body.global_transform.basis.z)
		held["RT / R2 trigger"] = clampf((cruise - fwd) * 0.08 + 0.45, 0.0, 1.0)
	if _flying() and bool(script[step].size() > 3 and script[step][3]):
		var b := main_body.global_transform.basis
		var right := -b.x
		var roll := rad_to_deg(atan2(-right.y, b.y.y))
		var climb := main_body.linear_velocity.y
		var alt: float = Origin.to_map(main_body.global_position).y
		var want_climb := clampf((_hold_height() - alt) * 0.1, -10.0, 10.0)
		if script[step].size() > 4:
			want_climb = clampf((float(script[step][4]) - _agl()) * 0.25, -4.0, 6.0)
		if not held.has("Left stick Y (up +)"):
			var firm := 0.1 if script[step].size() > 4 else 0.04
			held["Left stick Y (up +)"] = clampf((want_climb - climb) * firm, -0.6, 0.6)
		if not held.has("Left stick X (right +)"):
			held["Left stick X (right +)"] = clampf(-roll * 0.02, -0.6, 0.6)
	# On the takeoff roll the test pilot keeps the jet on the centre line with
	# the nose wheel (the roll stick steers it on the ground), as a pilot
	# would: left alone, the heading wanders a few degrees over the roll, and
	# 20 m off the centre line a wing tip reaches the ground beside the runway.
	if mode == "takeoff" and runway_along != Vector2.ZERO and _agl() < 6.0 and not held.has("Left stick X (right +)"):
		var here: Vector3 = Origin.to_map(main_body.global_position)
		var rel := Vector2(here.x, here.z) - runway_start
		var side := rel.x * runway_along.y - rel.y * runway_along.x
		var z := main_body.global_transform.basis.z
		var nose := Vector2(z.x, z.z).normalized()
		var off := rad_to_deg(atan2(runway_along.x * nose.y - runway_along.y * nose.x, runway_along.dot(nose)))
		# Aim back at the centre line, steadied by how fast the nose is swinging.
		var swing := (off - last_off) / maxf(delta, 0.001) if last_off < 900.0 else 0.0
		last_off = off
		var want := clampf(side * 0.5, -5.0, 5.0) - off - 1.5 * swing   # > 0: steer right
		held["Left stick X (right +)"] = clampf(want * 0.1, -0.4, 0.4)
		# Past 40 m/s only the rudder pedals (D-pad) steer the nose wheel.
		if absf(want) > 0.4:
			held["D-pad right" if want > 0.0 else "D-pad left"] = 1.0
		if fmod(clock, 0.5) < delta:
			print("B1:   centre line: %.1f m off, nose %.1f deg off" % [side, off])
	Gamepad.fake = held
	clock += delta
	top_speed = maxf(top_speed, main_body.linear_velocity.length())
	_count_shots()
	if frame > 60 and frame % 8 == 0:
		tick_ms.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
	if OS.get_environment("B1_STRESS") != "" and fmod(clock, 1.0) < delta:
		_stress_report()
	if OS.get_environment("B1_PIVOT") != "" and fmod(clock, 1.0) < delta:
		for turner in spawner.turners():
			if int(turner["uid"]) == int(uids.get("pivot_L", 0)):
				print("B1:   pivot angle %.1f setpoint %.1f rate %.2f spin %.2f asked %.2f grip %.0f" % [rad_to_deg(float(turner["angle"])),
						rad_to_deg(float(turner["setpoint"])), float(turner["rate"]), float(turner["spin"]),
						float(turner["asked"]), float(turner["grip"])])
	if fmod(clock, 0.1 if OS.get_environment("B1_FINE") != "" else 0.5) < delta:
		print("B1: %4.1fs %s" % [clock, _attitude()])
		print("B1:        %s" % _systems())
		if mode in ["bomb", "homing"]:
			print("B1:        %s" % _radar_line())
		if mode == "bomb":
			_bomb_line()
		var log_node = FailureLog.instance
		if log_node != null:
			var entries: Array = log_node._entries
			while seen_breaks < entries.size():
				var text: String = entries[seen_breaks]["text"]
				var found := RegEx.create_from_string("\\(part (\\d+)\\)").search(text)
				if found != null:
					var record: Dictionary = grid.get_part(int(found.get_string(1)))
					if not record.is_empty():
						text += "  [%s @ %s]" % [record["type"], str(Vector3(record["pos"]) / 200.0)]
				print("B1:   BREAK ", text)
				seen_breaks += 1
	return false


func _stress_report() -> void:
	var st: Node = spawner.stress
	var list: Array = []
	for body in spawner.all_bodies():
		var tree: Dictionary = st._trees.get(body, {})
		if tree.is_empty():
			continue
		var parent: Dictionary = tree["parent"]
		for piece in parent:
			if int(parent[piece]) >= 0 and st._ratio.has(piece):
				list.append([float(st._ratio[piece]), piece, int(parent[piece])])
	list.sort_custom(func(a, b_): return a[0] > b_[0])
	for item in list.slice(0, 6):
		print("B1:   ratio %7.3f %s <- %s" % [item[0], _describe(int(item[1]) >> 3), _describe(int(item[2]) >> 3)])


func _describe(uid: int) -> String:
	var record: Dictionary = spawner.record_of(uid)
	if record.is_empty():
		return "?"
	var pos: Vector3 = Vector3(record["pos"]) / 200.0
	return "%s@(%.1f,%.1f,%.1f)" % [record["type"], pos.x, pos.y, pos.z]


func _to_runway() -> void:
	var terrain: Node = main.get_node("Terrain")
	var runway: Dictionary = terrain.world["runways"][0]
	var centre: Array = runway["centre"]
	var heading := deg_to_rad(float(runway["heading"]))
	var along := Vector2(sin(heading), -cos(heading))
	var start := Vector2(float(centre[0]), float(centre[1])) - along * (float(runway["length"]) * 0.5 - 80.0)
	runway_start = start
	runway_along = along
	var ground := float(terrain.height_at(start.x, start.y))
	var low := INF
	for body in spawner.all_bodies():
		low = minf(low, (body as RigidBody3D).global_position.y)
		for piece in spawner._body_pieces.get(body, []):   # a wheel block's wheel: its centre, not the body's
			if spawner.record_of(spawner._uid_of(piece)).get("type", "") == "wheel_block":
				low = minf(low, (spawner.part_place(spawner._uid_of(piece))[0] as Vector3).y)
	var pivot: Vector3 = main_body.global_position
	var nose: Vector3 = main_body.global_transform.basis.z
	var turn := Basis(Vector3.UP, atan2(along.x, along.y) - atan2(nose.x, nose.z))
	var target := Origin.to_world(Vector3(start.x, 0.0, start.y))
	target.y = pivot.y + (ground - Origin.to_map(Vector3(0, low, 0)).y) + 0.8
	for body in spawner.all_bodies():
		var rb := body as RigidBody3D
		var rel: Vector3 = rb.global_position - pivot
		rb.global_transform = Transform3D(turn * rb.global_transform.basis, target + turn * rel)
		rb.linear_velocity = Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO
	main.get_node("Player").global_position += target - pivot
	print("B1: on the runway at map (%.0f, %.0f), ground %.1f m, %.0f m long" % [start.x, start.y, ground, float(runway["length"])])


func _rack_names() -> Array:
	var list: Array = []
	for i in 8:
		if uids.has("rack_%d" % i):
			list.append("rack_%d" % i)
	for i in 8:
		if uids.has("bomb_rack_%d" % i):
			list.append("bomb_rack_%d" % i)
	return list


func _count_shots() -> void:
	for name in _rack_names():
		var loaded := float(spawner.outputs_of(int(uids.get(name, 0))).get("loaded", 0.0)) != 0.0
		if bool(was_loaded.get(name, false)) and not loaded:
			shots["bomb" if str(name).begins_with("bomb") else "missile"] += 1
		was_loaded[name] = loaded


func _on_destroyed(uid: int, type: String, at: Vector3, props: Dictionary) -> void:
	if not spawner.is_payload(uid):
		jet_lost.append(type)
	if type != "explosive_block":
		return
	if spawner.is_dropped_payload(uid) and spawner.is_payload_safe(uid):
		duds += 1
		return
	var seat_at: Vector3 = main.get_node("Player").global_position
	var from_jet := at.distance_to(main_body.global_position) if is_instance_valid(main_body) else -1.0
	var map := Origin.to_map(at)
	blasts.append([float(props.get("blast_radius", 0.0)), from_jet, at.distance_to(seat_at), map])
	var note := ""
	if mode == "bomb":
		note = ", %.0f m from the site's middle" % Vector2(map.x, map.z).distance_to(site_centre)
	print("B1:   blast %.0f m, %.0f m from the jet, %.0f m from the pilot (map y %.0f)%s" % [
			float(props.get("blast_radius", 0.0)), from_jet, at.distance_to(seat_at), map.y, note])


func _report_weapons() -> void:
	var nearest_jet := INF
	var nearest_pilot := INF
	for item in blasts:
		nearest_jet = minf(nearest_jet, float(item[1]))
		nearest_pilot = minf(nearest_pilot, float(item[2]))
	print("B1: === shots: %d missiles, %d bombs | blasts %d, duds %d | nearest blast to the jet %.0f m, to the pilot %.0f m" % [
			shots["missile"], shots["bomb"], blasts.size(), duds, nearest_jet, nearest_pilot])
	var lost := {}
	for type in jet_lost:
		lost[type] = int(lost.get(type, 0)) + 1
	print("B1: === the bomber's own parts destroyed: %d %s" % [jet_lost.size(), str(lost)])


func _over_the_lake() -> Vector3:
	var terrain: Node = spawner.terrain
	var forward0: Vector3 = main_body.global_transform.basis.z
	forward0.y = 0.0
	forward0 = forward0.normalized()
	var pivot: Vector3 = main_body.global_position
	var centre := Origin.to_map(pivot)
	var best_start := centre
	var best_dir := forward0
	var best_run := -1.0
	for gx in range(-10, 11):
		for gz in range(-10, 11):
			var x0 := centre.x + gx * 500.0
			var z0 := centre.z + gz * 500.0
			if float(terrain.height_at(x0, z0)) >= MapInfo.LAKE_Y - 0.5:
				continue
			for i in 12:
				var dir := Vector3(sin(TAU * i / 12.0), 0.0, cos(TAU * i / 12.0))
				var run := 0.0
				while run < 9000.0 and float(terrain.height_at(x0 + dir.x * run, z0 + dir.z * run)) < MapInfo.LAKE_Y - 0.5:
					run += 100.0
				if run > best_run:
					best_run = run
					best_dir = dir
					best_start = Vector3(x0, 0.0, z0)
	print("B1: over the lake: %.0f m of open water ahead" % best_run)
	var target := Origin.to_world(Vector3(best_start.x, MapInfo.LAKE_Y + 82.0, best_start.z))
	var turn := Basis(Vector3.UP, forward0.signed_angle_to(best_dir, Vector3.UP))
	spawner.teleport(Transform3D(turn, target) * Transform3D(Basis.IDENTITY, -pivot))
	return best_dir


func _to_the_corner() -> Vector3:
	var terrain: Node = spawner.terrain
	var walls: Array = terrain.world["walls"][0]
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	for corner in walls:
		low = Vector2(minf(low.x, float(corner[0])), minf(low.y, float(corner[1])))
		high = Vector2(maxf(high.x, float(corner[0])), maxf(high.y, float(corner[1])))
	var start := low + Vector2(1500.0, 1500.0)
	var aim := (high - Vector2(1500.0, 1500.0)) - start
	var best_dir := Vector3(aim.x, 0.0, aim.y).normalized()
	var forward0: Vector3 = main_body.global_transform.basis.z
	forward0.y = 0.0
	forward0 = forward0.normalized()
	var pivot: Vector3 = main_body.global_position
	var pad_y := Origin.to_map(pivot).y
	var target := Origin.to_world(Vector3(start.x, pad_y + _cruise_height(), start.y))
	var turn := Basis(Vector3.UP, forward0.signed_angle_to(best_dir, Vector3.UP))
	spawner.teleport(Transform3D(turn, target) * Transform3D(Basis.IDENTITY, -pivot))
	print("B1: at the south-west corner, %.0f km to run" % (aim.length() / 1000.0))
	return best_dir


## For the bomb test: 1.5 km above the ground, 6 km short of the nearest
## ground target site with the most vehicles, heading straight for it.
func _to_the_site() -> Vector3:
	var targets: Node = main.get_node("GroundTargets")
	var terrain: Node = spawner.terrain
	var pivot: Vector3 = main_body.global_position
	var here := Origin.to_map(pivot)
	if targets._sites.is_empty():
		targets._add_site(here)
	var best: Dictionary = targets._sites[0]
	for site in targets._sites:
		if int(site["alive"]) > int(best["alive"]):
			best = site
	site_centre = best["centre"]
	var from := site_centre - (site_centre - Vector2(here.x, here.z)).normalized() * 6000.0
	var dir := Vector3(site_centre.x - from.x, 0.0, site_centre.y - from.y).normalized()
	var ground := maxf(float(terrain.height_at(from.x, from.y)), float(terrain.height_at(site_centre.x, site_centre.y)))
	var height := ground + 1500.0
	_held_height = height
	var forward0: Vector3 = main_body.global_transform.basis.z
	forward0.y = 0.0
	forward0 = forward0.normalized()
	var target := Origin.to_world(Vector3(from.x, height, from.y))
	var turn := Basis(Vector3.UP, forward0.signed_angle_to(dir, Vector3.UP))
	spawner.teleport(Transform3D(turn, target) * Transform3D(Basis.IDENTITY, -pivot))
	print("B1: heading for site #%d (%d vehicles), 6 km ahead, %.0f m up" % [int(best["id"]), int(best["alive"]), height])
	return dir


var _held_height := -1.0


func _hold_height() -> float:
	return _held_height if _held_height > 0.0 else _cruise_height()


func _bomb_line() -> void:
	var line := ""
	for i in 4:
		var uid := int(uids.get("bomb_seeker_%d" % i, 0))
		var out: Dictionary = spawner.outputs_of(uid)
		var dropped: bool = spawner.is_dropped_payload(uid)
		var frame_body: Array = spawner.part_frame(uid) if not spawner.record_of(uid).is_empty() else []
		var agl := -1.0
		if not frame_body.is_empty() and dropped:
			var at := Origin.to_map((frame_body[0] as Transform3D).origin)
			agl = at.y - float(spawner.terrain.height_at(at.x, at.z))
		line += " b%d%s %s %.0f m b%.0f e%.0f agl %.0f |" % [i, "*" if dropped else "",
				"L" if float(out.get("locked", 0.0)) != 0.0 else "-", float(out.get("distance", 0.0)),
				float(out.get("bearing", 0.0)), float(out.get("elevation", 0.0)), agl]
	var targets: Node = main.get_node("GroundTargets")
	line += " standing %d" % targets.vehicle_count()
	print("B1:        ", line)


func _report_site() -> void:
	var targets: Node = main.get_node("GroundTargets")
	for site in targets._sites:
		var centre: Vector2 = site["centre"]
		print("B1: === site #%d %.0f m from the target site: %d standing" % [int(site["id"]),
				centre.distance_to(site_centre), int(site["alive"])])


func _put_up_blimps() -> void:
	var blimps: Node = main.get_node("Blimps")
	blimps.clear()
	blimps._waiting = 1.0e9
	var forward: Vector3 = main_body.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized()
	var right := forward.cross(Vector3.UP)
	var here := Origin.to_map(main_body.global_position)
	var kinds := ["small", "blimp", "airship", "blimp"]
	for i in 4:
		var ahead := 1600.0 + 600.0 * i
		var across: float = [-250.0, 300.0, -500.0, 600.0][i]
		var at: Vector3 = here + forward * ahead + right * across + Vector3(0.0, [60.0, -40.0, 120.0, 20.0][i], 0.0)
		var heading := atan2(right.x, -right.z) if i % 2 == 0 else atan2(-right.x, right.z)
		var id: int = blimps.add_blimp(kinds[i], at, heading)
		print("B1: blimp %d (%s) %.0f m ahead, %.0f m across" % [id, kinds[i], ahead, across])


func _report_blimps() -> void:
	var blimps: Node = main.get_node("Blimps")
	var down := 0
	for item in blimps._blimps:
		if bool(item["falling"]):
			down += 1
	print("B1: === blimps shot down %d, still flying %d" % [down, blimps.blimp_count()])


func _flying() -> bool:
	return mode in ["air", "fast", "bomb", "homing", "gear"]


func _cruise_height() -> float:
	var asked := OS.get_environment("B1_HEIGHT")
	if asked != "":
		return float(asked)
	return 1000.0 if mode == "fast" else 600.0


var _ladder_out := Vector3.ZERO
var _ladder_top := 0.0
var _ladder_best := 0.0
var _ladder_climbed := false


func _ladder_test(delta: float) -> bool:
	var player: Node = main.get_node("Player")
	var controller: Node = main.get_node("BuildController")
	if step == -1:
		var ladder: Array = spawner.part_frame(int(uids.get("ladder", 0)))
		var seat: Array = spawner.seat_frame(int(uids.get("seat", 0)))
		var at: Vector3 = (ladder[0] as Transform3D).origin
		var side := (main_body.global_transform.affine_inverse() * at).x - (main_body.global_transform.affine_inverse() * (seat[0] as Transform3D).origin).x
		_ladder_out = main_body.global_transform.basis.x.normalized() * signf(side)
		_ladder_out.y = 0.0
		_ladder_out = _ladder_out.normalized()
		_ladder_top = at.y + 2.5
		var feet := at + _ladder_out * 0.9 - Vector3(0, 2.5, 0)
		player.teleport(feet, atan2(_ladder_out.x, _ladder_out.z))
		_ladder_best = feet.y
		print("B1: --- on foot by the ladder, feet y %.2f, ladder top y %.2f" % [feet.y, _ladder_top])
		step = 0
		clock = 0.0
		return false
	clock += delta
	var y: float = player.global_position.y
	_ladder_best = maxf(_ladder_best, y)
	if step == 0:
		Gamepad.fake = {} if clock < 1.0 else {"Left stick Y (up +)": 1.0}
		if fmod(clock, 0.25) < delta:
			var hits := ""
			for index in player.get_slide_collision_count():
				var hit: KinematicCollision3D = player.get_slide_collision(index)
				var who: Object = hit.get_collider()
				var kind := "?"
				if who is RigidBody3D:
					var part_uid: int = spawner.part_of_shape(who, hit.get_collider_shape_index())
					kind = str(spawner.record_of(part_uid).get("type", "?")) + "@" + str((Vector3(spawner.record_of(part_uid).get("pos", Vector3i.ZERO)) / 200.0).snapped(Vector3.ONE * 0.1))
				hits += " %s n%s" % [kind, str(hit.get_normal().snapped(Vector3.ONE * 0.01))]
			print("B1:  %.2fs feet y %.2f on ladder %s |%s" % [clock, y, str(player._ladder != Vector3.ZERO), hits])
		if player._ladder != Vector3.ZERO:
			_ladder_climbed = true
		if clock >= 7.0:
			Gamepad.fake = {}
			print("B1: --- climbed: %s, highest feet y %.2f (ladder top %.2f)" % [str(_ladder_climbed), _ladder_best, _ladder_top])
			controller._seat_request = true
			step = 1
			clock = 0.0
		return false
	if clock >= 0.2:
		print("B1: --- asked for the seat: seated %s" % str(player.seated))
		return true
	return false


## Per physics tick, with B1_JUMP set: the first tick any body spins past
## 8 rad/s or runs past 60 m/s more than the main body, and the tick before.
var _tick := 0
var _prev_lines: Array = []
var _caught := false


func _physics_process(_delta: float) -> bool:
	_tick += 1
	if OS.get_environment("B1_JUMP") == "" or _caught or spawner == null or not is_instance_valid(main_body):
		return false
	var lines: Array = []
	var bad := false
	for body in spawner.all_bodies():
		var rb := body as RigidBody3D
		var dv := (rb.linear_velocity - main_body.linear_velocity).length()
		var kinds := {}
		for piece in spawner._body_pieces.get(body, []):
			var type: String = spawner.record_of(spawner._uid_of(piece))["type"]
			kinds[type] = int(kinds.get(type, 0)) + 1
		var line := "B1: t%d %6.0f kg dv %7.2f w %7.2f at %s %s" % [_tick, rb.mass, dv, rb.angular_velocity.length(),
				str(Origin.to_map(rb.global_position).snapped(Vector3.ONE * 0.01)), str(kinds).substr(0, 70)]
		lines.append(line)
		if (rb.angular_velocity.length() > 8.0 and not kinds.has("wheel")) or dv > 60.0:
			bad = true
	if bad:
		_caught = true
		print("B1: === blow-up at physics tick %d (frame %d); the tick before:" % [_tick, frame])
		for line in _prev_lines:
			print(line)
		print("B1: --- this tick:")
		for line in lines:
			print(line)
	_prev_lines = lines
	return false
