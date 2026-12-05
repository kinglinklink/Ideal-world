extends SceneTree
## Which of the game's nodes cost the most each tick: spawns a build in
## flight, then switches each node's physics and frame callbacks off in turn
## for a stretch and times the ticks against stretches with everything on.
##     godot --headless --fixed-fps 60 --path . -s tools/perf_nodes.gd -- <build.json> [all]
## With "all", every one of them at once (but the character) against the
## baseline. Timings wander by a few tenths of a millisecond as the flight
## goes on, so small differences are noise.

const SaveManager = preload("res://scripts/save_manager.gd")
const Gamepad = preload("res://scripts/gamepad.gd")

const NODES := ["Weather", "Sound", "Player", "Combat", "Engines", "Rigging", "Terrain", "Fleet", "Scenery",
		"BuildController", "Hud", "GameHud", "Replay", "Disasters", "Traffic", "Races", "Birds", "Boats", "Blimps",
		"Ice", "Flowers", "Fuel", "DamageFx", "TargetingHud", "Inspector", "PerfOverlay", "TestStand", "Missions",
		"Daylight", "Hangar"]
const STRETCH := 360   # ticks

var main: Node
var spawner: Node
var file := ""
var frame := 0
var index := -1        # into plan: "" is a stretch with everything on (the baseline)
var plan: Array = []
var stretch_start_tick := -1
var stretch_start_usec := 0
var baseline: Array = []
var results: Dictionary = {}
var counts: Dictionary = {}


func _initialize() -> void:
	file = OS.get_cmdline_user_args()[0]
	plan = [""]
	if OS.get_cmdline_user_args().size() > 1 and OS.get_cmdline_user_args()[1] == "all":
		plan = ["", "*", "", "*", "", "*", ""]
	else:
		for round in 2:
			for i in NODES.size():
				plan.append(NODES[i])
				if i % 4 == 3:
					plan.append("")
		plan.append("")
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _set_node(name: String, on: bool) -> void:
	if name == "*":
		for each in NODES:
			if each != "Player":
				_set_node(each, on)
		return
	var node: Node = main.get_node_or_null(name)
	if node == null:
		return
	node.set_physics_process(on)
	node.set_process(on)


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		spawner = main.get_node("Spawner")
		DirAccess.copy_absolute(file, SaveManager.path_for("_bench"))
		SaveManager.load_build(main.get_node("BuildGrid"), "_bench")
		DirAccess.remove_absolute(SaveManager.path_for("_bench"))
		main.get_node("BuildController").toggle_spawn()
		main.get_node("BuildController").sit_in(spawner)
		main.get_node("Player").damage_enabled = false
	if frame == 12:
		var body: RigidBody3D = spawner.heaviest_body()
		var forward: Vector3 = body.global_transform.basis.z
		for item in spawner.all_bodies():
			var rb := item as RigidBody3D
			rb.global_position += Vector3(0, 1500, 0)
			rb.linear_velocity = forward * 200.0
	if frame < 12 + 120:
		return false
	Gamepad.fake = {"RT / R2 trigger": 0.6}
	var ticks := Engine.get_physics_frames()
	if stretch_start_tick < 0:
		stretch_start_tick = ticks
		stretch_start_usec = Time.get_ticks_usec()
		return false
	if ticks - stretch_start_tick < STRETCH:
		return false
	var ms := float(Time.get_ticks_usec() - stretch_start_usec) / 1000.0 / float(ticks - stretch_start_tick)
	if index >= 0:
		var name: String = plan[index]
		if name == "":
			baseline.append(ms)
		else:
			results[name] = float(results.get(name, 0.0)) + ms
			counts[name] = int(counts.get(name, 0)) + 1
			_set_node(name, true)
	index += 1
	if index >= plan.size():
		var base := 0.0
		for value in baseline:
			base += float(value)
		base /= baseline.size()
		print("NODES: baseline %.3f ms a tick (%s)" % [base, str(baseline)])
		var names := results.keys()
		for name in names:
			results[name] = float(results[name]) / int(counts[name])
		names.sort_custom(func(x, y) -> bool: return float(results[x]) < float(results[y]))
		for name in names:
			print("NODES: %-16s off: %.3f ms a tick, saves %.3f" % [name, float(results[name]), base - float(results[name])])
		return true
	if plan[index] != "":
		_set_node(plan[index], false)
	stretch_start_tick = ticks
	stretch_start_usec = Time.get_ticks_usec()
	return false
