extends RefCounted
## Build 61's SDFGI spike: does SDFGI see the hills (the ground gets its
## heights in the vertex shader), and does a world-origin shift make the
## light flash? Takes, looking across a slope at noon on Ultra:
##   spike_off          bounce light off
##   spike_sdfgi        SDFGI, settled
##   spike_sdf_debug    the SDFGI distance field itself (Viewport debug draw)
##   spike_shift_N      N frames after main.gd shifts the world 1024 m
##   spike_late         well after the shift, for comparison
##     xvfb-run -a -s "-screen 0 1920x1080x24" godot --path . --rendering-driver vulkan \
##         --resolution 1920x1080 -s tools/shot.gd -- sdfgi_spike
## It prints SPIKE: lines with each picture's mean brightness.

const Origin = preload("res://scripts/origin.gd")
const Settings = preload("res://scripts/settings.gd")
const Traffic = preload("res://scripts/traffic.gd")

const EYE := Vector3(40.0, 8.0, 80.0)        # above the ground under it
const AIM := Vector3(-200.0, 30.0, 500.0)    # toward the wooded hill south of the pad
const SHIFT_SNAPS := [1, 2, 4, 8, 16]

var camera: Camera3D
var shifted_at := -1


func _bright(tree: SceneTree) -> float:
	var image := tree.root.get_viewport().get_texture().get_image()
	image.resize(64, 36)
	var sum := 0.0
	for y in 36:
		for x in 64:
			sum += image.get_pixel(x, y).get_luminance()
	return sum / (64.0 * 36.0)


func _snap(tree: SceneTree, name: String) -> void:
	tree.snap(name)
	print("SPIKE: %s brightness %.4f" % [name, _bright(tree)])


func _place(main: Node) -> void:
	var terrain: Node = main.get_node("Terrain")
	var eye := EYE + Vector3(0, terrain.height_at(EYE.x, EYE.z), 0)
	var aim := AIM + Vector3(0, terrain.height_at(AIM.x, AIM.z), 0)
	camera.make_current()
	camera.look_at_from_position(Origin.to_world(eye), Origin.to_world(aim), Vector3.UP)


func _gi(main: Node, mode: String) -> void:
	var panel: Node = main.get_node("Menus").settings_panel
	panel.values["gi"] = mode
	panel.call("_commit")


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Player").damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		Traffic.enabled = false
		var panel: Node = main.get_node("Menus").settings_panel
		Settings.use_preset(panel.values, "ultra")
		panel.values["frame_mode"] = "unlimited"
		panel.values["auto_quality"] = false
		panel.values["gi"] = "off"
		panel.call("_commit")
		var daylight: Node = main.get_node("Daylight")
		daylight.mode = "cycle"
		daylight.set_time(0.25)
		daylight.mode = "day"
	if frame == 8:
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.far = 60000.0
		camera.fov = 65.0
		main.add_child(camera)
		main.get_node("Player").set_physics_process(false)
	if frame < 10:
		return false
	for layer in main.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	_place(main)
	match frame:
		30:
			_snap(tree, "spike_off")
			_gi(main, "sdfgi")
		70:
			_snap(tree, "spike_sdfgi")
			tree.root.debug_draw = Viewport.DEBUG_DRAW_SDFGI
		74:
			_snap(tree, "spike_sdf_debug")
			tree.root.debug_draw = Viewport.DEBUG_DRAW_DISABLED
		78:
			_snap(tree, "spike_before_shift")
			main.call("_shift_world", Vector3(Origin.SHIFT_STEP, 0.0, 0.0))
			shifted_at = frame
	if shifted_at > 0:
		var since := frame - shifted_at
		if since in SHIFT_SNAPS:
			_snap(tree, "spike_shift_%d" % since)
		if since == 40:
			_snap(tree, "spike_late")
			return true
	return false
