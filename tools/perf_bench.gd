extends SceneTree
## Performance benchmark: spawns a build in flight and measures how long each
## physics tick takes on the CPU, by subsystem. Run with a fixed frame rate
## so every frame steps the physics the same number of times:
##     godot --headless --fixed-fps 60 --path . -s tools/perf_bench.gd -- <build.json> [seconds] [height] [speed]
## Prints ms per physics tick: the game's own subsystems (the F3 overlay's
## lines), everything else (Jolt's step and the rest of the engine), and
## the real time each simulated second took.

const SaveManager = preload("res://scripts/save_manager.gd")
const Profiler = preload("res://scripts/profiler.gd")
const Gamepad = preload("res://scripts/gamepad.gd")

var main: Node
var spawner: Node
var file := ""
var seconds := 10.0
var height := 1500.0
var speed := 200.0
var frame := 0
var started_ticks := -1
var started_usec := 0
var warm := 2.0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	file = args[0]
	if args.size() > 1:
		seconds = float(args[1])
	if args.size() > 2:
		height = float(args[2])
	if args.size() > 3:
		speed = float(args[3])
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		spawner = main.get_node("Spawner")
		DirAccess.copy_absolute(file, SaveManager.path_for("_bench"))
		var result: Dictionary = SaveManager.load_build(main.get_node("BuildGrid"), "_bench")
		DirAccess.remove_absolute(SaveManager.path_for("_bench"))
		print("BENCH: loaded ", result)
		main.get_node("BuildController").toggle_spawn()
		main.get_node("BuildController").sit_in(spawner)
		main.get_node("Player").damage_enabled = false
	if frame == 12:
		var body: RigidBody3D = spawner.heaviest_body()
		var forward: Vector3 = body.global_transform.basis.z
		for item in spawner.all_bodies():
			var rb := item as RigidBody3D
			rb.global_position += Vector3(0, height, 0)
			rb.linear_velocity = forward * speed
		print("BENCH: %d bodies, %d parts" % [spawner.all_bodies().size(), spawner.live_parts().size()])
	if frame == 14:
		for node in get_nodes_in_group("logic"):
			if node.spawner != spawner:
				continue
			var kinds := {}
			var stirred := 0
			for entry in node._compiled:
				var kind: int = entry[1]
				kinds[kind] = int(kinds.get(kind, 0)) + 1
				if bool(entry[entry.size() - 1]):
					stirred += 1
			print("BENCH: gates %d by kind %s, stirred %d; sensors %d, detectors %d, lights %d, props %d, graphs %d" % [
					node._compiled.size(), str(kinds), stirred, node._sensors.size(), node._detectors.size(),
					node._lights.size(), node._props.size(), node._graphs.size()])
	if frame < 12:
		return false
	Gamepad.fake = {"RT / R2 trigger": 0.6}
	var ticks := Engine.get_physics_frames()
	if started_ticks < 0:
		if frame > 12 + int(warm * 60.0):
			started_ticks = ticks
			started_usec = Time.get_ticks_usec()
			Profiler.on = true
			Profiler.take()
		return false
	var done := float(ticks - started_ticks) / float(Engine.physics_ticks_per_second)
	if done >= seconds:
		var wall_ms := float(Time.get_ticks_usec() - started_usec) / 1000.0
		var totals := Profiler.take()
		var n := float(ticks - started_ticks)
		var ours := 0.0
		var lines: Array = []
		var keys := totals.keys()
		keys.sort_custom(func(a, b) -> bool: return int(totals[a]) > int(totals[b]))
		for key in keys:
			var ms := float(totals[key]) / 1000.0 / n
			ours += ms
			lines.append("%s %.3f" % [key, ms])
		print("BENCH: %.0f ticks in %.0f ms real: %.3f ms a tick, %.2f s real per simulated second (%.0f%% of real time)" % [
				n, wall_ms, wall_ms / n, wall_ms / 1000.0 / seconds, 100.0 * wall_ms / 1000.0 / seconds])
		print("BENCH: profiled %.3f ms a tick: %s" % [ours, ", ".join(lines)])
		print("BENCH: everything else (Jolt, engine, unprofiled scripts) %.3f ms a tick" % (wall_ms / n - ours))
		var body: RigidBody3D = spawner.heaviest_body()
		print("BENCH: end speed %.0f m/s, %d bodies" % [body.linear_velocity.length(), spawner.all_bodies().size()])
		return true
	return false
