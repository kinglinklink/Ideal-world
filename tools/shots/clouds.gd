extends RefCounted
## Build 61: the volumetric clouds (clouds.gd) in a few weathers, from the
## ground and from the air, at each Clouds setting in CLOUD_LEVELS (default
## "flat,volumetric_low,volumetric"). Saves clouds_<view>_<level>.png and
## prints each picture's time in milliseconds. CLOUD_MSAA=off (or any edge
## smoothing) overrides Ultra's; CLOUD_VIEWS=cloudy_ground picks views.
##     xvfb-run -a -s "-screen 0 1920x1080x24" godot --path . --rendering-driver vulkan \
##         --resolution 1920x1080 -s tools/shot.gd -- clouds

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Settings = preload("res://scripts/settings.gd")
const Traffic = preload("res://scripts/traffic.gd")

## [name, weather, eye (map metres, y above the lake), where it looks, time of day]
var VIEWS := [
	["cloudy_ground", "cloudy", Vector3(40.0, 30.0, 80.0), Vector3(-4000.0, 1500.0, 9000.0), 0.22],
	["clear_ground", "clear", Vector3(40.0, 30.0, 80.0), Vector3(-4000.0, 1200.0, 9000.0), 0.22],
	["storm_ground", "storm", Vector3(40.0, 30.0, 80.0), Vector3(-4000.0, 2500.0, 9000.0), 0.22],
	["cloudy_air", "cloudy", Vector3(0.0, 5200.0, 0.0), Vector3(9000.0, 2500.0, -12000.0), 0.22],
	["cloudy_inside", "cloudy", Vector3(0.0, 2000.0, 0.0), Vector3(9000.0, 2000.0, -12000.0), 0.22],
	["cloudy_sunset", "cloudy", Vector3(40.0, 120.0, 80.0), Vector3(-30000.0, 2500.0, 2000.0), 0.46],
]
const SETTLE := 20

var levels: Array = ["flat", "volumetric_low", "volumetric"]
var index := 0
var level := 0
var next_at := 20
var camera: Camera3D
var started_usec := 0


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame == 5:
		var only := OS.get_environment("CLOUD_VIEWS")
		if only != "":
			VIEWS = VIEWS.filter(func(v: Array) -> bool: return str(v[0]) in only.split(","))
		var wanted := OS.get_environment("CLOUD_LEVELS")
		if wanted != "":
			levels = Array(wanted.split(","))
		main.get_node("Menus").start_game()
		main.get_node("Player").damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		Traffic.enabled = false
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.far = 60000.0
		camera.fov = 70.0
		main.add_child(camera)
		main.get_node("Player").set_physics_process(false)
	if frame < 12:
		return false
	for layer in main.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	if index >= VIEWS.size():
		return true
	var view: Array = VIEWS[index]
	camera.make_current()
	var eye: Vector3 = view[2]
	eye.y += MapInfo.LAKE_Y
	var aim: Vector3 = view[3]
	aim.y += MapInfo.LAKE_Y
	camera.look_at_from_position(Origin.to_world(eye), Origin.to_world(aim), Vector3.UP)
	if frame == next_at:
		var panel: Node = main.get_node("Menus").settings_panel
		Settings.use_preset(panel.values, "ultra")
		panel.values["clouds"] = levels[level]
		if OS.get_environment("CLOUD_MSAA") != "":
			panel.values["msaa"] = OS.get_environment("CLOUD_MSAA")
		panel.values["frame_mode"] = "unlimited"
		panel.values["auto_quality"] = false
		panel.call("_commit")
		var weather: Node = main.get_node("Weather")
		weather.set_mode(str(view[1]))
		var target: Array = weather.PRESETS[view[1]]
		weather.cloud = target[0]
		weather.precipitation = target[1]
		weather.haze = target[4]
		weather.darkness = target[5]
		var daylight: Node = main.get_node("Daylight")
		daylight.mode = "cycle"
		daylight.set_time(float(view[4]))
		daylight.mode = "day"
	if frame == next_at + SETTLE - 1:
		started_usec = Time.get_ticks_usec()
	if frame == next_at + SETTLE:
		var ms := float(Time.get_ticks_usec() - started_usec) / 1000.0
		tree.snap("clouds_%s_%s" % [view[0], levels[level]])
		print("CLOUDS: %s %s frame %.0f ms" % [view[0], levels[level], ms])
		level += 1
		if level >= levels.size():
			level = 0
			index += 1
		next_at = frame + 2
	return false
