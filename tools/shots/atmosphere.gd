extends RefCounted
## Build 57: the haze and sky from the ground, from a low flight and from
## high up, at noon and at sunset, at each Atmosphere setting (Low, Medium,
## High), and in fog, rain and at night. Set ATMO_LEVELS=low,medium to pick
## some levels and ATMO_VIEWS=fog,night to pick some views.

const Origin = preload("res://scripts/origin.gd")

## [name, camera (map metres), where it looks (map metres), time of day, weather]
var VIEWS := [
	["ground", Vector3(30.0, 40.0, 60.0), Vector3(24000.0, 600.0, -8000.0), 0.22],
	["valley", Vector3(-2000.0, 300.0, 6000.0), Vector3(-1500.0, -50.0, -30000.0), 0.18],
	["flight", Vector3(0.0, 2500.0, 0.0), Vector3(10000.0, 1200.0, -40000.0), 0.22],
	["high", Vector3(0.0, 12000.0, 0.0), Vector3(30000.0, 4000.0, -60000.0), 0.22],
	["sunset", Vector3(30.0, 200.0, 60.0), Vector3(-30000.0, 400.0, 2000.0), 0.47],
	["fog", Vector3(30.0, 40.0, 60.0), Vector3(24000.0, 600.0, -8000.0), 0.22, "fog"],
	["rain", Vector3(0.0, 600.0, 0.0), Vector3(10000.0, 200.0, -40000.0), 0.22, "rain"],
	["night", Vector3(0.0, 2500.0, 0.0), Vector3(10000.0, 1200.0, -40000.0), 0.85],
]
var levels: Array = ["low", "medium", "high"]
var index := 0
var level := 0
var started := 30


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var daylight: Node = main.get_tree().get_first_node_in_group("daylight")
	var weather: Node = main.get_node("Weather")
	if frame == 5:
		var wanted := OS.get_environment("ATMO_LEVELS")
		if wanted != "":
			levels = Array(wanted.split(","))
		var only := OS.get_environment("ATMO_VIEWS")
		if only != "":
			VIEWS = VIEWS.filter(func(v: Array) -> bool: return str(v[0]) in only.split(","))
		main.get_node("Menus").start_game()
	if frame == 10:
		weather.year_fraction = 0.55
		var camera := Camera3D.new()
		camera.name = "ShotCamera"
		camera.far = 60000.0
		camera.fov = 70.0
		main.add_child(camera)
		main.get_node("Player").set_physics_process(false)
	if frame < 12:
		return false
	if frame == 12:
		for layer in main.find_children("*", "CanvasLayer", true, false):
			(layer as CanvasLayer).visible = false
	if index >= VIEWS.size():
		return true
	var view: Array = VIEWS[index]
	var camera: Camera3D = main.get_node("ShotCamera")
	camera.make_current()
	camera.look_at_from_position(Origin.to_world(view[1]), Origin.to_world(view[2]), Vector3.UP)
	var at := started + level * 40
	if frame == at:
		var panel: Node = main.get_node("Menus").settings_panel
		if panel.values.has("atmosphere"):
			panel.values["atmosphere"] = levels[level]
		panel.values["sky"] = "cycle"
		panel.call("_commit")
		weather.set_mode(str(view[4]) if view.size() > 4 else "clear")
		if view.size() > 4:
			# Straight into it, not drifting there over a minute.
			var target: Array = weather.PRESETS[view[4]]
			weather.cloud = target[0]
			weather.precipitation = target[1]
			weather.haze = target[4]
			weather.darkness = target[5]
		daylight.mode = "cycle"
		daylight.set_time(float(view[3]))
		daylight.mode = "day"
	if frame == at + 35:
		tree.snap("atmo_%s_%s" % [view[0], levels[level]])
		level += 1
		if level >= levels.size():
			level = 0
			index += 1
			started = frame + 5
	return false
