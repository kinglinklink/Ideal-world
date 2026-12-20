extends SceneTree
## Build 67 (overhaul package 7): what the part shader's wear costs on a big
## build. Lays 2,000 blocks in a wall of mixed materials on the pad (a block
## of each of 10 materials in turn), fills the screen with it, and times the
## drawing with wear off, light and heavy, the detailed textures on (High):
##     xvfb-run -a godot --path . --rendering-driver vulkan --resolution 1920x1080 -s tools/wear_cost.gd
## Prints WEAR: lines with the median frame and GPU times for each. The
## brief's limit: wear costs no more than 10% over wear off.

const BuildGrid = preload("res://scripts/build_grid.gd")
const Settings = preload("res://scripts/settings.gd")
const MaterialLibrary = preload("res://scripts/material_library.gd")
const Origin = preload("res://scripts/origin.gd")

const MATERIALS := ["steel", "aluminum", "wood", "concrete", "brick", "plastic", "rubber", "copper", "titanium", "glass"]
const ROWS := 40
const COLUMNS := 50
const SAMPLES := 12           # frames timed for each wear level
const SETTLE := 6             # frames after a change before timing

var main: Node
var frame := 0
var levels := ["off", "light", "heavy", "off"]   # off twice: the first and last bracket any drift
var level := 0
var started := 0
var times: Array = []
var gpu: Array = []
var results: Array = []
var camera: Camera3D


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 10:
		var panel: Node = main.get_node("Menus").settings_panel
		Settings.use_preset(panel.values, "high")
		panel.values["frame_mode"] = "unlimited"
		panel.values["auto_quality"] = false
		panel.call("_commit")
		var grid: Node = main.get_node("BuildGrid")
		var c := 200
		var h := c / 2
		var placed := 0
		for row in ROWS:
			for column in COLUMNS:
				var material: String = MATERIALS[(row * COLUMNS + column) % MATERIALS.size()]
				if grid.add_part(BuildGrid.make_record("block", Vector3i(column * c + h, row * c + h, 30 * c + h),
						Basis.IDENTITY, Vector3i(c, c, c), material, Color.WHITE)) != 0:
					placed += 1
		print("WEAR: %d blocks placed" % placed)
		camera = Camera3D.new()
		camera.fov = 60.0
		main.add_child(camera)
		camera.make_current()
		main.get_node("Player").set_physics_process(false)
		started = frame + 20
	if frame < 30:
		return false
	# The wall is 12.5 m wide and 10 m tall, 7.5 m out from the grid's corner
	# (the grid's cells start at its corner): fill the screen with it.
	var wall_middle: Vector3 = (main.get_node("BuildGrid") as Node3D).global_transform * Vector3(6.25, 5.0, 7.5)
	camera.look_at_from_position(wall_middle + Vector3(0.0, 0.0, -9.5), wall_middle, Vector3.UP)
	for layer in main.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	if frame < started:
		return false
	var step := frame - started
	if step == 0:
		MaterialLibrary.set_wear(levels[level])
		times.clear()
		gpu.clear()
	elif step > SETTLE:
		times.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(root.get_viewport_rid()))
	if step >= SETTLE + SAMPLES:
		times.sort()
		gpu.sort()
		var frame_ms: float = 1000.0 / maxf(Engine.get_frames_per_second(), 0.001)
		results.append([levels[level], gpu[gpu.size() / 2], frame_ms])
		print("WEAR: wear %-5s GPU %.1f ms (median of %d frames)" % [levels[level], gpu[gpu.size() / 2], SAMPLES])
		level += 1
		started = frame + 1
		if level >= levels.size():
			var off := (float(results[0][1]) + float(results[3][1])) * 0.5
			for item in results.slice(1, 3):
				print("WEAR: %s costs %+.1f%% over off" % [item[0], (float(item[1]) / maxf(off, 0.001) - 1.0) * 100.0])
			return true
	return false
