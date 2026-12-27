extends SceneTree
## Checks that the native sim kernel (native/, scripts/native.gd) gives
## exactly what the GDScript gives (Build 70). Like tools/logic_match_test.gd,
## the two are compared in step: every physics tick both ways run, and
##   - the gates: the old way and the native GateVM (Logic.cross_check), every
##     gate's outputs and memory the same to the last bit;
##   - the wings and body drag: the native AeroKernel works its forces out
##     without putting them on, then the GDScript runs as always, and every
##     body's push and twist, every panel's force (what the stress model
##     reads), every drag push and the bodies it wakes must be the same.
##     godot --headless --path . -s tools/native_match_test.gd -- [seconds] [build.json ...]
## With no builds named it runs every save in saves/, each in its own run of
## the game: driven on the pad, then (if anything on it flies) from 900 m at
## 160 m/s, and the ones in LOW 12 m over the lake (ground effect), all with
## the same stick, triggers and buttons each time; halfway a
## few gates and panels are destroyed. Prints PASS or FAIL per run and exits
## 1 if any differ. One run on its own:
##     godot --headless --fixed-fps 60 --path . -s tools/native_match_test.gd -- run <build.json> <seconds> ground|air|low

const SaveManager = preload("res://scripts/save_manager.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Logic = preload("res://scripts/logic.gd")
const Native = preload("res://scripts/native.gd")
const Origin = preload("res://scripts/origin.gd")
const Weather = preload("res://scripts/weather.gd")
const PartLibrary = preload("res://scripts/part_library.gd")

## Flown low over the lake too, for the ground effect.
const LOW := ["Skimmer.json", "Dart.json", "F-35 Lightning II.json", "Super Mustang.json", "B-2 Spirit.json"]
const FLYING := ["thruster", "nozzle", "propeller"]

var main: Node
var spawner: Node
var logic: Node
var frame := 0
var file := ""
var how := "air"
var running := false
var broke := false
var seconds := 6.0
var started := -1
var clock := 0.0
var tracing := false
var traced := -1


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and args[0] == "run":
		# With "trace" last (Build 77): no comparing; a fingerprint of every
		# body each second instead, for two runs of the game to be compared
		# (the same build, the same stick, so the same flight to the last bit).
		tracing = args.size() > 4 and args[4] == "trace"
		if OS.get_environment("IW_SEED") != "":
			seed(hash(OS.get_environment("IW_SEED")))
		Logic.cross_check = not tracing
		Native.cross_check = not tracing
		file = args[1]
		seconds = float(args[2])
		how = args[3]
		running = true
		main = load("res://scenes/main.tscn").instantiate()
		root.add_child(main)
		return
	if not Native.loaded():
		print("NATIVE MATCH: FAIL the native library didn't load")
		quit(1)
		return
	if args.size() > 0:
		seconds = float(args[0])
	var builds: Array = []
	for index in range(1, args.size()):
		builds.append(args[index])
	if builds.is_empty():
		for name in DirAccess.get_files_at("res://saves"):
			if name.ends_with(".json") and not name.begins_with("example") and not name.begins_with("ring"):
				builds.append(ProjectSettings.globalize_path("res://saves/" + name))
	var runs: Array = []
	for build in builds:
		runs.append([build, "ground"])
		runs.append([build, "air"])
		if LOW.has((build as String).get_file()):
			runs.append([build, "low"])
	var failed := 0
	for item in runs:
		var output: Array = []
		OS.execute(OS.get_executable_path(), ["--headless", "--fixed-fps", "60", "--path",
				ProjectSettings.globalize_path("res://"), "-s", "res://tools/native_match_test.gd", "--", "run",
				item[0], str(seconds), item[1]], output, true)
		var text := "".join(output)
		var result := ""
		for line in text.split("\n"):
			if line.begins_with("NATIVE MATCH:"):
				result = line
				print(line)
		if not result.contains(" PASS ") and not result.contains(" SKIP "):
			failed += 1
			if result == "":
				print("NATIVE MATCH: FAIL %s (%s): the run gave no result" % [(item[0] as String).get_file(), item[1]])
				print(text.right(3000))
	print("NATIVE MATCH: %s" % ("all the same" if failed == 0 else "%d runs differ" % failed))
	quit(1 if failed > 0 else 0)


func _flies() -> bool:
	for key in spawner.all_records():
		var type := str((spawner.all_records()[key] as Dictionary)["type"])
		if FLYING.has(type) or PartLibrary.is_aero_panel(type):
			return true
	return false


func _process(delta: float) -> bool:
	if not running:
		return false
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		spawner = main.get_node("Spawner")
		DirAccess.copy_absolute(file, SaveManager.path_for("_native_match"))
		SaveManager.load_build(main.get_node("BuildGrid"), "_native_match")
		DirAccess.remove_absolute(SaveManager.path_for("_native_match"))
		main.get_node("BuildController").toggle_spawn()
		main.get_node("BuildController").sit_in(spawner)
		main.get_node("Player").damage_enabled = false
		logic = main.get_node("Logic")
	if frame == 10:
		if spawner.all_records().is_empty():
			print("NATIVE MATCH: SKIP %s (%s): it has no parts" % [file.get_file(), how])
			return true
		if how != "ground" and not _flies():
			print("NATIVE MATCH: SKIP %s (%s): nothing on it flies" % [file.get_file(), how])
			return true
		var body: RigidBody3D = spawner.heaviest_body()
		var forward: Vector3 = body.global_transform.basis.x
		if how == "ground":
			# Ground targets all round, so the seekers have something to
			# choose between whichever way they look (logic.gd
			# _choose_target): supply trucks in a ring 100 m out, every 30
			# degrees, and a tank 300 m out every 90.
			var targets: Node = main.get_node("GroundTargets")
			var here := Origin.to_map(body.global_position)
			var middle := Vector2(here.x, here.z)
			var site: int = targets.add_base_site(middle)
			for n in 12:
				targets.add_unit(site, "truck", middle + Vector2.from_angle(deg_to_rad(30.0 * n)) * 100.0, 0.0)
			for n in 4:
				targets.add_unit(site, "tank", middle + Vector2.from_angle(deg_to_rad(90.0 * n + 45.0)) * 300.0, 0.0)
		if how == "air":
			for item in spawner.all_bodies():
				var rb := item as RigidBody3D
				rb.global_position += Vector3(0, 900.0, 0)
				rb.linear_velocity = forward * 160.0
				rb.angular_velocity = Vector3.ZERO
		elif how == "low":
			var terrain: Node = main.get_node("Terrain")
			var lake := _find_lake(terrain)
			var level: float = Weather.water_height(Origin.to_world(Vector3(lake.x, 0, lake.y)))
			var shift: Vector3 = Origin.to_world(Vector3(lake.x, level + 12.0, lake.y)) - body.global_position
			for item in spawner.all_bodies():
				var rb := item as RigidBody3D
				rb.global_position += shift
				rb.linear_velocity = forward * 90.0
				rb.angular_velocity = Vector3.ZERO
		started = Engine.get_physics_frames()
	if started < 0:
		return false
	clock += delta
	_drive()
	if tracing:
		_trace()
		return false
	if clock >= seconds * 0.5 and not broke:
		# Halfway: break off a few gates and panels, so the program and the
		# kernel are set up again.
		broke = true
		var gates: Array = (logic.get("_gates") as Array).duplicate()
		gates.sort()
		var picked: Array = []
		for index in range(0, gates.size(), maxi(gates.size() / 6, 1)):
			picked.append(gates[index])
		var panels: Array = []
		for key in spawner.all_records():
			if PartLibrary.is_aero_panel(str((spawner.all_records()[key] as Dictionary)["type"])):
				panels.append(int(key))
		panels.sort()
		for index in range(0, panels.size(), maxi(panels.size() / 5, 1)):
			picked.append(panels[index])
		# And some of the turning joints (motors, servos, wheels, hinges).
		var joints: Array = []
		for item in spawner.turners():
			joints.append(int(item["uid"]))
		joints.sort()
		for index in range(0, joints.size(), maxi(joints.size() / 4, 1)):
			picked.append(joints[index])
		for uid in picked:
			if not spawner.record_of(int(uid)).is_empty():
				spawner.destroy_part(int(uid))
	if clock >= seconds:
		var gates := (logic.get("_gates") as Array).size()
		var ok := Logic.cross_differences == 0 and Native.cross_differences == 0 and Native.cross_ticks > 0 \
				and Native.cross_drive_ticks > 0
		print("NATIVE MATCH: %s %s (%s): %d gates, %d joints, %d gate ticks, %d air ticks (%d in ground effect) and %d drivetrain ticks compared (%d waiting reload gates and rockets, %d seeker searches, %d finding something, %d seeker ticks whole with %d homing pushes, %d stress checks, %d stress loops whole, %d crash ticks (%d knocks read, hard ones and settled ones), %d impact detector ticks; the world (Build 75): %d heights, %d highway car, %d town car and %d plane ticks, %d lamps, %d ground target, %d boat, %d blimp and %d bird group moves; the machine's own (Build 77): %d input ticks, %d sensor ticks, %d thruster ticks, %d floating checks, %d target lists, %d rocket ticks, %d body refreshes; breaks (Build 79): %d weld regroupings, %d load trees, %d outlines, %d respawns; combat (Build 80): %d gun ticks, %d explosive ticks), %d gate and %d air and drivetrain differences%s%s" % [
				"PASS" if ok else "FAIL", file.get_file(), how, gates, spawner.turners().size() + spawner.sliders().size(), Logic.cross_ticks,
				Native.cross_ticks, Native.cross_ground_ticks, Native.cross_drive_ticks, Native.cross_held, Native.cross_seeks, Native.cross_seek_hits, Native.cross_seek_ticks, Native.cross_seek_pushes, Native.cross_stress, Native.cross_stress_runs, Native.cross_crash_ticks, Native.cross_crash_events, Native.cross_detectors,
				Native.cross_heights, Native.cross_highway, Native.cross_town, Native.cross_planes, Native.cross_lamps,
				Native.cross_ground, Native.cross_boats, Native.cross_blimps, Native.cross_birds, Native.cross_inputs, Native.cross_sensors, Native.cross_thrusters, Native.cross_floats, Native.cross_targets, Native.cross_rockets, Native.cross_refreshes, Native.cross_regroups, Native.cross_trees, Native.cross_drags, Native.cross_respawns, Native.cross_guns, Native.cross_explosives,
				Logic.cross_differences, Native.cross_differences,
				"" if Logic.cross_first == "" else "; first gate: " + Logic.cross_first.left(400),
				"" if Native.cross_first == "" else "; first native: " + Native.cross_first.left(400)])
		return true
	return false


## Trace mode: every body's place and speed, hashed, once a second, and the
## end of the run.
func _trace() -> void:
	var second := int(clock)
	if second == traced and clock < seconds:
		return
	traced = second
	var text := ""
	for item in spawner.all_bodies():
		var rb := item as RigidBody3D
		if is_instance_valid(rb):
			text += var_to_str([rb.global_transform, rb.linear_velocity, rb.angular_velocity])
	if OS.get_environment("IW_TRACE_TEXT") == "1":
		print(text.left(600))
	print("NATIVE TRACE: %s %s native=%s t=%d bodies=%d %s" % [file.get_file(), how, Native.active(), second, spawner.all_bodies().size(),
			text.sha256_text()])
	if clock >= seconds:
		quit(0)


## The middle of the lake near the pad (as tools/ground_effect_test.gd finds it).
func _find_lake(terrain: Node) -> Vector2:
	var best := Vector2.ZERO
	var best_clear := -1.0
	for gx in range(-40, 41):
		for gz in range(-40, 41):
			var x := 128.0 * gx
			var z := 128.0 * gz
			if not terrain.is_lake(x, z):
				continue
			var clear := 0.0
			for ring in [16.0, 32.0, 64.0, 128.0, 256.0]:
				var all_lake := true
				for turn in 8:
					var a := TAU * turn / 8.0
					if not terrain.is_lake(x + cos(a) * ring, z + sin(a) * ring):
						all_lake = false
						break
				if not all_lake:
					break
				clear = ring
			if clear > best_clear:
				best_clear = clear
				best = Vector2(x, z)
			if best_clear >= 256.0:
				return best
	return best


## The same stick, triggers and buttons in every run, by time since the start.
func _drive() -> void:
	var t := clock
	var fake := {
		"Left stick X (right +)": 0.6 * sin(t * 1.3),
		"Left stick Y (up +)": 0.5 * sin(t * 0.9 + 1.0),
		"Right stick X (right +)": 0.4 * sin(t * 0.5),
		"Right stick Y (up +)": 0.3 * cos(t * 0.7),
		"RT / R2 trigger": 0.5 + 0.5 * sin(t * 0.4),
		"LT / L2 trigger": 1.0 if fmod(t, 3.0) < 0.3 else 0.0,
	}
	var presses := {"B / Circle": [1.0, 3.5], "X / Square": [2.0], "A / Cross": [1.5, 4.0], "Y / Triangle": [2.5],
			"RB / R1": [3.0], "LB / L1": [4.5], "D-pad up": [0.5], "D-pad down": [5.0], "D-pad left": [2.2],
			"D-pad right": [3.8]}
	for control in presses:
		for at in presses[control]:
			if t >= at and t < at + 0.2:
				fake[control] = 1.0
	Gamepad.fake = fake
