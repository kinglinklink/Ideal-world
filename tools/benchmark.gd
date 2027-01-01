extends SceneTree
## Frame-time benchmark over four fixed scenes, for before/after numbers:
##     godot --headless --path . -s tools/benchmark.gd -- <scene> [seconds] [preset] [nodes]
##     xvfb-run -a godot --path . --rendering-driver opengl3 -s tools/benchmark.gd -- <scene> [seconds] [preset]
## scene: pad (standing on the build pad, next to the highway), f35_lake
## (the F-35 at 60 m over Flathead Lake at 150 m/s, 60% throttle, held level
## on a rail so every run times the same thing), viper_traffic (the Viper on the lake loop in
## busy traffic) or far_mountains (standing on a summit looking out over the
## far land). Build 60 adds the graphics overhaul's three profiling scenes:
## town_traffic (standing in Polson with busy traffic), jet_forest (the F-35
## held on a rail 60 m over thick forest at 150 m/s) and pad_battle (the
## Wolf on the pad firing its guns and a salvo at ten target cars, the
## Apache parked beside it). preset: low, medium, high or ultra (settings.gd PRESETS), changed by BENCH_SET; none
## leaves the settings as the test runs start them. Add logic_thread to run
## the logic gates on their own thread (Settings > Game).
## Build 79 adds f35_break: f35_lake with a few of the jet's parts broken off
## every 2 s (the same parts every run), for what breaking costs: the
## summary then gives the worst frame within a second of each break.
## Build 97 adds three Montana scenes: helena_town (standing downtown in
## Helena, on Last Chance Gulch, with its streets, buildings and traffic),
## helena_flight (the F-35 on a rail 250 m over Helena and East Helena at
## 150 m/s, heading east) and state_flight (the F-35 on a rail 600 m over
## the ground at 250 m/s from Great Falls toward Lewistown, reading new
## regions of roads and town blocks as it goes).
## Runs as fast as it can (no frame cap), so each frame carries the physics
## ticks that real time asks for: the frame time is what the game would cost
## on this computer. Headless, nothing is drawn, so it measures the CPU side:
## scripts, physics and scene upkeep. Under xvfb it also draws, in software
## (no GPU), which is only good for comparing settings with each other.
## Prints BENCH: lines: every 600 frames the frame time, the four biggest
## Profiler costs and how many highway cars are real; the last line a JSON
## summary; drawn, the summary also has the GPU's mean time a frame
## (gpu_ms, from RenderingServer's measured render time; 0 headless).
## Headless on the cloud computer, about 6.9 ms (145 fps) is the
## fastest a frame ever shows, so a scene at that number is "as fast as it
## measures". With "nodes" last, it then switches each of the game's
## top-level nodes off in turn for a few seconds and prints how much frame
## time that saved: rough, as it can't pin a cost that builds up over time.
## BENCH_F35=<build.json> flies another build in f35_lake and jet_forest
## (Build 80: a copy with its servos made control-surface hinges).
## With "deep" (Build 75) every script's _process and _physics_process is
## timed on its own ("tick: x.gd" and "frame: x.gd" in the profiler), so the
## time no script accounts for is Jolt and the engine; the last lines then
## give the full split, ms per physics tick and ms per frame. The wrapping
## changes nothing but the time it takes: the same calls in the same order.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Profiler = preload("res://scripts/profiler.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Highways = preload("res://scripts/highways.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Settings = preload("res://scripts/settings.gd")
const Logic = preload("res://scripts/logic.gd")
const TrafficDriver = preload("res://scripts/traffic_driver.gd")
const Native = preload("res://scripts/native.gd")

## BENCH_BURN=1 (Build 96) flies f35_lake and jet_forest at full throttle
## and full afterburner (the left trigger) instead of 60% throttle, held
## to 300 m/s on f35_lake's rail so it stays over the water.
var burn := OS.get_environment("BENCH_BURN") != ""

## Seconds before timing starts; BENCH_WARM sets another (drawn in software,
## each frame takes seconds, so a shorter warm-up saves many minutes).
var WARM := 4.0

var main: Node
var all_parts := {}   # Profiler totals of the windows already printed
var spawner: Node
var scene := "pad"
var seconds := 10.0
var preset := "none"
var logic_thread := false
var frame := 0
var clock := 0.0
var times: PackedFloat32Array = []
var last_usec := 0
var started_ticks := 0
var started_usec := 0
var phys_usec := 0
var proc_usec := 0
var chassis: RigidBody3D = null
var frame_clocks: Array = []   # f35_break: the clock at each timed frame
var breaks: Array = []         # f35_break: [clock, parts broken] of each break
var next_break := 0.0
## BENCH_SPIKES=<ms> (Build 99): each frame over that many ms prints a SPIKE
## line with the six subsystems (Profiler, and with "deep" each script) that
## took the most of it; the rest of the report is as without it.
var spike_ms := float(OS.get_environment("BENCH_SPIKES")) if OS.get_environment("BENCH_SPIKES") != "" else 0.0
var spike_totals := {}   # the frame-by-frame Profiler totals, handed back every 600 frames
var by_node := false
var node_list: Array = []
var node_index := -1
var node_times: Dictionary = {}
var node_clock := 0.0
var node_sum := 0.0
var node_frames := 0
var gpu_sum := 0.0
var deep := false
var frame_total := 0.0   # ms, every timed frame


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		scene = args[0]
	if args.size() > 1:
		seconds = float(args[1])
	if args.size() > 2:
		preset = args[2]
	by_node = args.has("nodes")
	if OS.get_environment("BENCH_WARM") != "":
		WARM = float(OS.get_environment("BENCH_WARM"))
	logic_thread = args.has("logic_thread")
	deep = args.has("deep")
	if deep:
		_wrap_scripts()
	# "cross": the world's AI both ways, compared every tick (Build 75; the
	# times then mean nothing). The last line says what was compared.
	if args.has("cross"):
		Native.cross_check = true

	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _process(delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
		spawner = main.get_node("Spawner")
		if preset != "none":
			var values := Settings.load_settings()
			Settings.use_preset(values, preset)
			values["frame_mode"] = "unlimited"
			# BENCH_SET="key=value,key=value" changes settings on top of the preset,
			# e.g. BENCH_SET="render_scale=77,upscaler=fsr2,msaa=off".
			for pair in OS.get_environment("BENCH_SET").split(",", false):
				var kv := pair.split("=")
				var value: Variant = kv[1]
				if kv[1] == "true" or kv[1] == "false":
					value = kv[1] == "true"
				elif kv[1].is_valid_float():
					value = float(kv[1])
				values[kv[0]] = value
			Settings.apply(values, main.get_node("Terrain").forest)
			var hud: Node = main.get_node("Hud")
			if hud.has_method("_on_settings_changed"):
				hud.call("_on_settings_changed", values)
		Engine.max_fps = 0
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	if frame == 8:
		Logic.own_thread = logic_thread   # Settings > Game: logic gates on their own thread
		_set_up()
	if frame < 10:
		return false
	clock += delta
	_drive()
	var now := Time.get_ticks_usec()
	if clock < WARM:
		last_usec = now
		started_ticks = Engine.get_physics_frames()
		started_usec = now
		Profiler.on = true
		Profiler.take()
		return false
	times.append(float(now - last_usec) / 1000.0)
	frame_clocks.append(clock)
	frame_total += float(now - last_usec) / 1000.0
	gpu_sum += RenderingServer.viewport_get_measured_render_time_gpu(root.get_viewport_rid())
	if spike_ms > 0.0:
		_note_spike(float(now - last_usec) / 1000.0)
	if times.size() % 600 == 0:
		var window := 0.0
		for index in range(times.size() - 600, times.size()):
			window += times[index]
		var parts := Profiler.take()
		for key in parts:
			all_parts[key] = int(all_parts.get(key, 0)) + int(parts[key])
		var keys := parts.keys()
		keys.sort_custom(func(a, b) -> bool: return int(parts[a]) > int(parts[b]))
		var top: Array = []
		for key in keys.slice(0, 4):
			top.append("%s %.1f" % [key, float(parts[key]) / 1000.0 / 600.0])
		print("BENCH:   at %.0f s: %.2f ms a frame over the last 600 frames; ms a frame: %s; %d nodes; %s" % [clock, window / 600.0,
				", ".join(top), Performance.get_monitor(Performance.OBJECT_NODE_COUNT), _traffic_line()])
	last_usec = now
	phys_usec += int(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1e6)
	proc_usec += int(Performance.get_monitor(Performance.TIME_PROCESS) * 1e6)
	if clock < WARM + seconds:
		return false
	if node_index == -1:
		_report()
		if not by_node:
			return true
		for child in main.get_children():
			if child is Node and child.name != "Player" and child.name != "Spawner" and child.name != "BuildGrid":
				node_list.append(child)
		var total := 0.0
		for t in times:
			total += t
		node_times["(all on)"] = total / maxf(times.size(), 1)
		node_index = 0
		node_clock = 0.0
		node_sum = 0.0
		node_frames = 0
		return false
	var now_ms := float(times[times.size() - 1])
	return _node_step(delta, now_ms)


## Each node off for 3 s (the first second not counted), then back on.
func _node_step(delta: float, frame_ms: float) -> bool:
	if node_index >= node_list.size():
		var base := float(node_times.get("(all on)", 0.0))
		var names := node_times.keys()
		names.sort_custom(func(a, b) -> bool: return float(node_times[a]) < float(node_times[b]))
		var lines: Array = []
		for key in names:
			lines.append("%s %+.2f" % [key, base - float(node_times[key])])
		print("BENCH: ms a frame saved with each node off (all on: %.2f): %s" % [base, ", ".join(lines)])
		return true
	var node: Node = node_list[node_index]
	if node_clock == 0.0:
		node.process_mode = Node.PROCESS_MODE_DISABLED
	node_clock += delta
	if node_clock > 1.0:
		node_sum += frame_ms
		node_frames += 1
	if node_clock >= 3.0:
		node_times[str(node.name)] = node_sum / maxf(node_frames, 1)
		node.process_mode = Node.PROCESS_MODE_INHERIT
		node_index += 1
		node_clock = 0.0
		node_sum = 0.0
		node_frames = 0
	return false


func _set_up() -> void:
	var player: Node3D = main.get_node("Player")
	var terrain: Node = main.get_node("Terrain")
	match scene:
		"pad":
			pass
		"f35_lake", "f35_break":
			_load(_f35())
			var spot := _lake_spot(terrain)
			var along := Vector3(1, 0, 0)
			_move_build(Origin.to_world(Vector3(spot.x, MapInfo.LAKE_Y + 60.0, spot.z)), along, 150.0)
		"viper_traffic":
			Traffic.enabled = true
			Traffic.busy = true
			_load("res://saves/Dodge Viper.json")
			var highways: Node = terrain.highways
			var road: Dictionary = highways.roads[0]
			highways.build_near(Highways.sample(road, 2000.0)[0], 1500.0)
			var picked: Array = Highways.sample(road, 2000.0)
			var spot: Vector3 = (picked[0] as Vector3) + (picked[2] as Vector3) * highways.lane_offset(1)
			_move_build(Origin.to_world(spot + Vector3(0, 1.0, 0)), picked[1], 25.0)
		"town_traffic":
			# Polson's main street, with the highways busy.
			Traffic.enabled = true
			Traffic.busy = true
			var spot := Vector2(4400.0, 17900.0)
			player.global_position = Origin.to_world(Vector3(spot.x, terrain.height_at(spot.x, spot.y) + 2.0, spot.y))
		"jet_forest":
			_load(_f35())
			var woods := _forest_spot(terrain)
			_move_build(Origin.to_world(Vector3(woods.x, woods.y + 60.0, woods.z)), Vector3(1, 0, 0), 150.0)
		"pad_battle":
			_load("res://saves/Wolf.json")
			DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/Apache.json"), SaveManager.path_for("_bench_apache"))
			var beside := chassis.global_position + Vector3(0, 0, 25.0)
			var made: Array = main.get_node("Fleet").spawn_save_at("_bench_apache", beside, 0.0)
			DirAccess.remove_absolute(SaveManager.path_for("_bench_apache"))
			print("BENCH: Apache beside the Wolf: %s" % str(made[0]))
			var ahead := Origin.to_map(chassis.global_position)
			for i in 10:
				var at := ahead + Vector3(60.0 + 12.0 * float(i % 5), 0.0, -24.0 if i < 5 else 24.0)
				at.y = terrain.height_at(at.x, at.z) + 1.0
				_target_car(at, Vector3(0, 0, 1))
		"helena_town":
			Traffic.enabled = true
			var spot := _montana_spot(terrain, "helena", Vector2(162866.0, 140664.0))
			player.global_position = Origin.to_world(Vector3(spot.x, terrain.height_at(spot.x, spot.y) + 2.0, spot.y))
		"helena_flight":
			_load(_f35())
			var spot := _montana_spot(terrain, "helena", Vector2(162866.0, 140664.0)) - Vector2(3000.0, 0.0)
			_move_build(Origin.to_world(Vector3(spot.x, terrain.height_at(spot.x, spot.y) + 250.0, spot.y)), Vector3(1, 0, 0), 150.0)
		"state_flight":
			_load(_f35())
			# Great Falls, heading east-south-east toward Lewistown.
			var spot := Vector2(218015.0, 39143.0)
			_move_build(Origin.to_world(Vector3(spot.x, terrain.height_at(spot.x, spot.y) + 600.0, spot.y)), Vector3(0.944, 0, 0.331).normalized(), 250.0)
		"far_mountains":
			var best := Vector3.ZERO
			for gx in range(-20, 21):
				for gz in range(-20, 21):
					var x := gx * 250.0
					var z := gz * 250.0
					var h: float = terrain.height_at(x, z)
					if h > best.y:
						best = Vector3(x, h, z)
			player.global_position = Origin.to_world(best + Vector3(0, 2, 0))
			print("BENCH: standing on %s" % str(best))
	print("BENCH: scene %s, preset %s, %s" % [scene, preset, "drawn (software)" if DisplayServer.get_name() != "headless" else "headless (CPU only)"])


func _drive() -> void:
	match scene:
		"f35_lake", "f35_break":
			if scene == "f35_break" and clock >= WARM and clock >= next_break:
				next_break = clock + 2.0
				_break_some()
			Gamepad.fake = {"RT / R2 trigger": 1.0, "LT / L2 trigger": 1.0} if burn else {"RT / R2 trigger": 0.6}
			# Held on a level rail over the water, so every run times the
			# same thing (a free jet may climb, dive or hit the lake).
			if chassis != null and is_instance_valid(chassis):
				var high := Origin.to_world(Vector3(0, MapInfo.LAKE_Y + 60.0, 0)).y
				for body in spawner.all_bodies():
					var rb := body as RigidBody3D
					rb.angular_velocity = Vector3.ZERO
					var flat := Vector2(rb.linear_velocity.x, rb.linear_velocity.z)
					if burn:
						flat = flat.limit_length(300.0)   # the afterburner would carry it off the lake
					rb.linear_velocity = Vector3(flat.x, (high - chassis.global_position.y) * 2.0, flat.y)
		"viper_traffic":
			if chassis != null and is_instance_valid(chassis):
				Gamepad.fake = {"RT / R2 trigger": 0.25 if chassis.linear_velocity.length() < 25.0 else 0.0}
		"helena_flight", "state_flight":
			Gamepad.fake = {"RT / R2 trigger": 0.6}
			# Held on a rail over the ground, at the scene's speed.
			if chassis != null and is_instance_valid(chassis):
				var here := Origin.to_map(chassis.global_position)
				var lift := 250.0 if scene == "helena_flight" else 600.0
				var speed := 150.0 if scene == "helena_flight" else 250.0
				var high := Origin.to_world(Vector3(0, (main.get_node("Terrain").height_at(here.x, here.z) as float) + lift, 0)).y
				for body in spawner.all_bodies():
					var rb := body as RigidBody3D
					rb.angular_velocity = Vector3.ZERO
					var flat := Vector2(rb.linear_velocity.x, rb.linear_velocity.z)
					if flat.length() > 1.0:
						flat = flat.normalized() * speed
					rb.linear_velocity = Vector3(flat.x, (high - chassis.global_position.y) * 2.0, flat.y)
		"jet_forest":
			Gamepad.fake = {"RT / R2 trigger": 1.0, "LT / L2 trigger": 1.0} if burn else {"RT / R2 trigger": 0.6}
			if chassis != null and is_instance_valid(chassis):
				var woods := Origin.to_map(chassis.global_position)
				var high := Origin.to_world(Vector3(0, (main.get_node("Terrain").height_at(woods.x, woods.z) as float) + 60.0, 0)).y
				for body in spawner.all_bodies():
					var rb := body as RigidBody3D
					rb.angular_velocity = Vector3.ZERO
					rb.linear_velocity = Vector3(rb.linear_velocity.x, (high - chassis.global_position.y) * 2.0, rb.linear_velocity.z)
		"pad_battle":
			# The guns held down all along, and a salvo every 10 s.
			var fake := {"A / Cross": 1.0}
			if fmod(clock, 10.0) < 0.15:
				fake["Y / Triangle"] = 1.0
			Gamepad.fake = fake


## A place from montana_places.json (Build 97), or `fallback` (map x, z).
func _montana_spot(terrain: Node, key: String, fallback: Vector2) -> Vector2:
	var places: Dictionary = terrain.towns.montana
	var at: Array = places.get(key, [])
	if at.size() >= 2:
		return Vector2(float(at[0]), float(at[1]))
	return fallback


## f35_break: breaks off 3 of the build's parts, picked the same way every
## run (spread through the parts in uid order, skipping seats), as the stress
## check or a hit would.
func _break_some() -> void:
	var uids: Array = []
	for key in spawner.all_records():
		var type := str((spawner.all_records()[key] as Dictionary)["type"])
		if not type.contains("seat"):
			uids.append(int(key))
	uids.sort()
	var broken := 0
	for n in 3:
		if uids.is_empty():
			break
		var uid: int = uids[(breaks.size() * 3 + n) * 37 % uids.size()]
		if not spawner.record_of(uid).is_empty():
			spawner.destroy_part(uid)
			broken += 1
	breaks.append([clock, broken])


func _load(file: String) -> void:
	var save_name := "_bench"
	DirAccess.copy_absolute(ProjectSettings.globalize_path(file), SaveManager.path_for(save_name))
	SaveManager.load_build(main.get_node("BuildGrid"), save_name)
	DirAccess.remove_absolute(SaveManager.path_for(save_name))
	main.get_node("BuildController").toggle_spawn()
	main.get_node("BuildController").sit_in(spawner)
	main.get_node("Player").damage_enabled = false
	chassis = spawner.heaviest_body()


## The build's nose (+X here, as the Viper and the jets are built) along
## `along`, its heaviest body at `where`, moving at `speed`.
func _move_build(where: Vector3, along: Vector3, speed: float) -> void:
	along = Vector3(along.x, 0, along.z).normalized()
	var basis := Basis(along, Vector3.UP, along.cross(Vector3.UP).normalized())
	var now := Transform3D(chassis.global_transform.basis, chassis.global_position)
	spawner.teleport(Transform3D(basis, where) * now.affine_inverse())
	for body in spawner.all_bodies():
		var rb := body as RigidBody3D
		rb.linear_velocity = chassis.global_transform.basis.x.normalized() * speed if speed > 0.0 else Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO
	main.get_node("Player").global_position = chassis.global_position


## A traffic car standing at `spot` (map), its nose along `facing`, as a
## target (as apache_test.gd places them).
func _target_car(spot: Vector3, facing: Vector3) -> void:
	var traffic: Node = main.get_node("Traffic")
	var kit: RefCounted = traffic._kit
	var place := Transform3D(Basis.looking_at(facing.normalized(), Vector3.UP), Origin.to_world(spot))
	var frame_node: Node3D = kit.frame_for("sedan", Color(0.7, 0.7, 0.72), place)
	traffic.add_child(frame_node)
	var car: Node = main.get_node("Fleet").spawn_traffic(frame_node)
	traffic.remove_child(frame_node)
	frame_node.free()
	TrafficDriver.new().start(car, kit.models["sedan"], {"road": 0, "way": 1, "lane": 0, "at": 0.0, "target": 0.0, "speed": 0.0}, 0.0)


## The middle of the thickest forest square within 6 km of the pad (map
## metres, its ground height as y).
func _forest_spot(terrain: Node) -> Vector3:
	var forest: Node = terrain.forest
	var best := Vector3.ZERO
	var most := -1
	for gx in range(-47, 48):
		for gz in range(-47, 48):
			var x := gx * 128.0 + 64.0
			var z := gz * 128.0 + 64.0
			var count: int = forest.trees_in_tile(x, z) if forest != null else 0
			if count > most:
				most = count
				best = Vector3(x, terrain.height_at(x, z), z)
	print("BENCH: over the forest at %s (%d trees in its square)" % [str(best), most])
	return best


func _lake_spot(terrain: Node) -> Vector3:
	var best := Vector3.ZERO
	var best_d := INF
	for gx in range(-40, 41):
		for gz in range(-40, 41):
			var x := gx * 200.0
			var z := gz * 200.0
			# Deep enough on all sides to be open water.
			if terrain.height_at(x, z) < MapInfo.LAKE_Y - 3.0 and terrain.height_at(x + 600, z) < MapInfo.LAKE_Y - 1.0 \
					and terrain.height_at(x + 1200, z) < MapInfo.LAKE_Y - 1.0 \
					and terrain.height_at(x + 1800, z) < MapInfo.LAKE_Y - 1.0 and terrain.height_at(x + 2400, z) < MapInfo.LAKE_Y - 1.0:
				var d := Vector2(x, z).length()
				if d < best_d:
					best_d = d
					best = Vector3(x, 0, z)
	print("BENCH: over the lake at %s" % str(best))
	return best


func _report() -> void:
	for key in spike_totals:
		Profiler.totals[key] = int(Profiler.totals.get(key, 0)) + int(spike_totals[key])
	spike_totals = {}
	var sorted := times.duplicate()
	sorted.sort()
	var n := sorted.size()
	var total := 0.0
	for t in sorted:
		total += t
	var mean := total / maxf(n, 1)
	var median: float = sorted[int(n * 0.5)] if n > 0 else 0.0
	var p95: float = sorted[int(n * 0.95)] if n > 0 else 0.0
	var p99: float = sorted[int(n * 0.99)] if n > 0 else 0.0
	var ticks := Engine.get_physics_frames() - started_ticks
	var totals := Profiler.take()
	for key in all_parts:
		totals[key] = int(totals.get(key, 0)) + int(all_parts[key])
	var keys := totals.keys()
	keys.sort_custom(func(a, b) -> bool: return int(totals[a]) > int(totals[b]))
	var lines: Array = []
	for key in keys.slice(0, 8):
		lines.append("%s %.3f" % [key, float(totals[key]) / 1000.0 / maxf(ticks, 1)])
	if scene == "f35_break":
		var worst_each: Array = []
		for item in breaks:
			var worst := 0.0
			for index in times.size():
				var at: float = frame_clocks[index]
				if at >= float(item[0]) and at < float(item[0]) + 1.0:
					worst = maxf(worst, float(times[index]))
			worst_each.append("%.0f" % worst)
		print("BENCH: %d breaks; worst frame within a second of each, ms: %s" % [breaks.size(), ", ".join(worst_each)])
	var result := {"scene": scene, "preset": preset, "frames": n, "mean_ms": snappedf(mean, 0.01), "median_ms": snappedf(median, 0.01), "p95_ms": snappedf(p95, 0.01),
			"p99_ms": snappedf(p99, 0.01), "worst_ms": snappedf(sorted[n - 1] if n > 0 else 0.0, 0.01), "fps": snappedf(1000.0 / maxf(mean, 0.001), 0.1),
			"physics_ticks_per_frame": snappedf(float(ticks) / maxf(n, 1), 0.01),
			"process_ms": snappedf(float(proc_usec) / 1000.0 / maxf(n, 1), 0.01),
			"physics_ms": snappedf(float(phys_usec) / 1000.0 / maxf(n, 1), 0.01),
			"gpu_ms": snappedf(gpu_sum / maxf(n, 1), 0.01),
			"driver": RenderingServer.get_current_rendering_driver_name(), "card": RenderingServer.get_video_adapter_name()}
	print("BENCH: profiled ms per tick: ", ", ".join(lines))
	var frame_lines: Array = []
	for key in keys:
		frame_lines.append("%s %.3f" % [key, float(totals[key]) / 1000.0 / maxf(n, 1)])
	print("BENCH: profiled ms per frame (all): ", ", ".join(frame_lines))
	if deep:
		_deep_report(totals, ticks, n)
	if Native.cross_check:
		print("BENCH: CROSS lamps %d, highway %d, town %d, heights %d, ground hits %d, ground %d, ground lists %d, boats %d, water %d, blimps %d, blimp lists %d, planes %d, birds %d, differences %d %s" % [
				Native.cross_lamps, Native.cross_highway, Native.cross_town, Native.cross_heights, Native.cross_ground_hits,
				Native.cross_ground, Native.cross_ground_lists, Native.cross_boats, Native.cross_water, Native.cross_blimps,
				Native.cross_blimp_lists, Native.cross_planes, Native.cross_birds,
				Native.cross_differences,
				Native.cross_first])
		print("BENCH: CROSS machines (Build 77): inputs %d, sensors %d, thrusters %d, floating checks %d, target lists %d, rocket ticks %d, body refreshes %d; weld regroupings (Build 79) %d, load trees %d, outlines %d, respawns %d; combat (Build 80): gun ticks %d, explosive ticks %d" % [Native.cross_inputs, Native.cross_sensors, Native.cross_thrusters, Native.cross_floats, Native.cross_targets, Native.cross_rockets, Native.cross_refreshes, Native.cross_regroups, Native.cross_trees, Native.cross_drags, Native.cross_respawns, Native.cross_guns, Native.cross_explosives])
	print("BENCH: RESULT ", JSON.stringify(result))


## BENCH_SPIKES: this frame's Profiler totals, kept for the 600-frame
## report, and a SPIKE line if the frame took over spike_ms.
func _note_spike(ms: float) -> void:
	var parts := Profiler.take()
	for key in parts:
		spike_totals[key] = int(spike_totals.get(key, 0)) + int(parts[key])
	if ms > spike_ms:
		var keys := parts.keys()
		keys.sort_custom(func(a, b) -> bool: return int(parts[a]) > int(parts[b]))
		var top: Array = []
		for key in keys.slice(0, 6):
			top.append("%s %.1f" % [key, float(parts[key]) / 1000.0])
		print("BENCH: SPIKE %.1f ms at %.2f s: %s" % [ms, clock, ", ".join(top)])
	if times.size() % 600 == 0:
		Profiler.totals = spike_totals
		spike_totals = {}


## "deep": each game script's _physics_process and _process renamed and
## called from a wrapper that times it, before anything runs. Same calls,
## same order; only the time it takes changes.
func _wrap_scripts() -> void:
	var wrapped := 0
	for file in DirAccess.get_files_at("res://scripts"):
		if not file.ends_with(".gd") or file == "profiler.gd":
			continue
		var script: GDScript = load("res://scripts/" + file)
		var source := script.source_code
		var added := ""
		for kind in [["_physics_process", "tick"], ["_process", "frame"]]:
			var head := RegEx.create_from_string("(?m)^func %s\\((.*)\\)(\\s*->\\s*[A-Za-z]+)?:" % kind[0])
			var found := head.search(source)
			if found == null:
				continue
			var param := found.get_string(1).split(":")[0].split("=")[0].strip_edges()
			source = source.substr(0, found.get_start()) + "func _bench%s(%s)%s:" % [kind[0], found.get_string(1),
					found.get_string(2)] + source.substr(found.get_end())
			added += "\n\nfunc %s(%s)%s:\n\tvar __bench_started: int = preload(\"res://scripts/profiler.gd\").start()\n\t_bench%s(%s)\n\tpreload(\"res://scripts/profiler.gd\").add(\"%s: %s\", __bench_started)\n" % [
					kind[0], found.get_string(1), found.get_string(2), kind[0], param, kind[1], file]
		if added == "":
			continue
		script.source_code = source + added
		if script.reload() != OK:
			print("BENCH: could not time %s" % file)
			continue
		wrapped += 1
	print("BENCH: deep: timing %d scripts' _process and _physics_process" % wrapped)


## "deep": the full split. Each script's tick and frame time, grouped, and
## what no script accounts for (Jolt, the physics server, the scene tree's
## own upkeep and, drawn, the rendering): ms per physics tick and per frame.
func _deep_report(totals: Dictionary, ticks: int, frames: int) -> void:
	var machines := ["spawner.gd", "logic.gd", "engines.gd", "rigging.gd", "test_stand.gd"]
	var world := ["traffic.gd", "town_traffic.gd", "ground_targets.gd", "boats.gd", "blimps.gd", "enemy_jets.gd",
			"enemy_fire.gd", "fleet.gd", "military_base.gd", "carrier_ops.gd", "police_plus.gd", "wanted.gd", "towers.gd"]
	var groups := {"machines": 0.0, "traffic and enemies": 0.0, "other scripts": 0.0}
	var tick_sum := 0.0
	var frame_sum := 0.0
	var tick_lines: Array = []
	var frame_lines: Array = []
	var keys := totals.keys()
	keys.sort_custom(func(a, b) -> bool: return int(totals[a]) > int(totals[b]))
	for key in keys:
		var name := str(key)
		var ms := float(totals[key]) / 1000.0
		if name.begins_with("tick: "):
			var file := name.substr(6)
			tick_sum += ms
			var group := "machines" if file in machines else ("traffic and enemies" if file in world else "other scripts")
			groups[group] = float(groups[group]) + ms
			if ms / maxf(ticks, 1) >= 0.005:
				tick_lines.append("%s %.3f" % [file, ms / maxf(ticks, 1)])
		elif name.begins_with("frame: "):
			frame_sum += ms
			if ms / maxf(frames, 1) >= 0.01:
				frame_lines.append("%s %.3f" % [name.substr(7), ms / maxf(frames, 1)])
	var engine := frame_total - tick_sum - frame_sum
	print("BENCH: DEEP %d frames, %d ticks (%.2f a frame), %.2f ms a frame" % [frames, ticks, float(ticks) / maxf(frames, 1),
			frame_total / maxf(frames, 1)])
	print("BENCH: DEEP ms per tick: machines %.3f, traffic and enemies %.3f, other scripts %.3f, Jolt and the engine %.3f (all scripts' ticks %.3f)" % [
			float(groups["machines"]) / maxf(ticks, 1), float(groups["traffic and enemies"]) / maxf(ticks, 1),
			float(groups["other scripts"]) / maxf(ticks, 1), engine / maxf(ticks, 1), tick_sum / maxf(ticks, 1)])
	print("BENCH: DEEP ms per frame: scripts' frames %.3f, scripts' ticks %.3f, Jolt and the engine %.3f" % [
			frame_sum / maxf(frames, 1), tick_sum / maxf(frames, 1), engine / maxf(frames, 1)])
	# Round 2's targets (ms per tick: machines, traffic and enemies, other
	# scripts, Jolt and the engine), for the scenes they were set for.
	var targets := {"f35_lake": [0.4, 0.3, 0.15, 0.9], "pad_battle": [1.0, 0.35, 0.4, 2.1], "viper_traffic": [0.3, 0.4, 0.15, 1.3]}
	if targets.has(scene):
		var aim: Array = targets[scene]
		print("BENCH: DEEP targets, ms per tick: machines %.2f, traffic and enemies %.2f, other scripts %.2f, Jolt and the engine %.2f" % aim)
	print("BENCH: DEEP each script's tick, ms per tick: ", ", ".join(tick_lines))
	print("BENCH: DEEP each script's frame, ms per frame: ", ", ".join(frame_lines))


## How many highway cars are real, and how many wrecks lie about (for the window lines).
func _traffic_line() -> String:
	var traffic: Node = main.get_node_or_null("Traffic")
	var fleet: Node = main.get_node_or_null("Fleet")
	if traffic == null or fleet == null:
		return "no traffic"
	var moving := 0
	for item in fleet.traffic:
		var spawner: Node = item["spawner"]
		for body in spawner.all_bodies():
			if not (body as RigidBody3D).sleeping:
				moving += 1
				break
	return "%d real (cap %d), %d wrecks, %d real builds awake" % [int(traffic.get("_real_count")), int(traffic.get("max_real")),
			(traffic.get("_wrecks") as Array).size(), moving]


## The build f35_lake and jet_forest fly: BENCH_F35, or the F-35.
func _f35() -> String:
	var other := OS.get_environment("BENCH_F35")
	return other if other != "" else "res://saves/F-35 Lightning II.json"
