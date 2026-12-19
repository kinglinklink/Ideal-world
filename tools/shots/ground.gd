extends RefCounted
## Overhaul package 4 (Build 63): the ground close up. Views: the meadow
## west of the pad at head height (grass, stones and flowers), the forest
## floor under the trees, a lakeshore looking down into shallow water (the
## bed through it), the same shore in rain (rings on the water), and the
## nearest cliff (rock laid along the slope). Taken on every preset in
## SHOT_PRESETS (default "ultra,low"), HUD hidden, as
## /tmp/shots/<SHOT_TAG>_<preset>_<view>.png. Run it on the branch before
## and after a change, with the Forward+ renderer:
##     SHOT_TAG=after xvfb-run -a -s "-screen 0 1920x1080x24" godot --path . --rendering-driver vulkan \
##         --resolution 1920x1080 -s tools/shot.gd -- ground
## SHOT_VIEWS=meadow,shore picks some views; SHOT_SET="grass=long" changes
## settings on top of the preset, as in overhaul.gd. The shore and the
## cliff are found from the map when the plan starts, so the plan also
## works on builds without grass.

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Settings = preload("res://scripts/settings.gd")
const Traffic = preload("res://scripts/traffic.gd")

## [name, time of day (0.25 noon, 0.5 sunset), weather]
var VIEWS := [["meadow", 0.30, "clear"], ["forest_floor", 0.28, "clear"], ["shore", 0.32, "clear"],
		["shore_rain", 0.32, "rain"], ["cliff", 0.36, "clear"]]
const SETTLE := 30

var presets: Array = ["ultra", "low"]
var tag := "now"
var index := 0
var preset := 0
var next_at := 40
var camera: Camera3D = null
var shore := Vector3.ZERO      # a point on the waterline, map metres
var shore_out := Vector3.ZERO  # from it, the way out over the water
var cliff := Vector3.ZERO      # the foot of the steepest slope found
var cliff_down := Vector3.ZERO # the way down that slope


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame == 5:
		var wanted := OS.get_environment("SHOT_PRESETS")
		if wanted != "":
			presets = Array(wanted.split(","))
		var name_tag := OS.get_environment("SHOT_TAG")
		if name_tag != "":
			tag = name_tag
		var only := OS.get_environment("SHOT_VIEWS")
		if only != "":
			VIEWS = VIEWS.filter(func(v: Array) -> bool: return str(v[0]) in only.split(","))
		main.get_node("Menus").start_game()
		main.get_node("Weather").year_fraction = 0.55
		main.get_node("Player").damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		Traffic.enabled = false
	if frame == 10:
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.far = 20000.0
		camera.fov = 60.0
		main.add_child(camera)
		main.get_node("Player").set_physics_process(false)
		_find_places(main.get_node("Terrain"))
	if frame < 22:
		return false
	for layer in main.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	if index >= VIEWS.size():
		return true
	var view: Array = VIEWS[index]
	if frame == next_at:
		_set_up(main, view)
	if frame >= next_at:
		_place(main, str(view[0]))
	if frame == next_at + 2:
		_fill_grass(main)
	if frame == next_at + SETTLE:
		tree.snap("%s_%s_%s" % [tag, presets[preset], view[0]])
		preset += 1
		if preset >= presets.size():
			preset = 0
			index += 1
		next_at = frame + 2
	return false


## The waterline nearest the pad going west, and the steepest slope within
## a few kilometres of it.
func _find_places(terrain: Node) -> void:
	var start := Vector2(-80.0, -90.0)
	var way := Vector2(-220.0, -240.0).normalized()
	for i in 4000:
		var at := start + way * float(i)
		if float(terrain.height_at(at.x, at.y)) < MapInfo.LAKE_Y:
			shore = Vector3(at.x, MapInfo.LAKE_Y, at.y)
			shore_out = Vector3(way.x, 0.0, way.y)
			break
	var steepest := 0.0
	for gx in range(-60, 61):
		for gz in range(-60, 61):
			var x := float(gx) * 40.0
			var z := float(gz) * 40.0
			var h := float(terrain.height_at(x, z))
			if h < MapInfo.LAKE_Y + 2.0:
				continue
			var dx := float(terrain.height_at(x + 8.0, z)) - float(terrain.height_at(x - 8.0, z))
			var dz := float(terrain.height_at(x, z + 8.0)) - float(terrain.height_at(x, z - 8.0))
			var slope := Vector2(dx, dz).length() / 16.0
			if slope > steepest:
				steepest = slope
				cliff = Vector3(x, h, z)
				cliff_down = -Vector3(dx, 0.0, dz).normalized()
	print("SHOT: shore at %s, cliff at %s (slope %.2f)" % [shore, cliff, steepest])


func _set_up(main: Node, view: Array) -> void:
	var panel: Node = main.get_node("Menus").settings_panel
	Settings.use_preset(panel.values, str(presets[preset]))
	panel.values["sky"] = "cycle"
	panel.values["frame_mode"] = "unlimited"
	panel.values["auto_quality"] = false
	for pair in OS.get_environment("SHOT_SET").split(",", false):
		var kv := pair.split("=")
		var value: Variant = kv[1]
		if kv[1] == "true" or kv[1] == "false":
			value = kv[1] == "true"
		elif kv[1].is_valid_float():
			value = float(kv[1])
		panel.values[kv[0]] = value
	panel.call("_commit")
	var weather: Node = main.get_node("Weather")
	weather.set_mode(str(view[2]))
	var settled: Array = weather.PRESETS[str(view[2])]
	weather.cloud = settled[0]
	weather.precipitation = settled[1]
	weather.haze = settled[4]
	weather.darkness = settled[5]
	var daylight: Node = main.get_node("Daylight")
	daylight.mode = "cycle"
	daylight.set_time(float(view[1]))
	daylight.mode = "day"


## Builds every grass square in reach now, not a few a frame.
func _fill_grass(main: Node) -> void:
	var grass: Variant = main.get_node("Terrain").get("grass")
	if grass == null:
		return
	for i in 120:
		(grass as Node).call("_process", 0.0)


func _place(main: Node, name: String) -> void:
	var terrain: Node = main.get_node("Terrain")
	var eye := Vector3.ZERO
	var aim := Vector3.ZERO
	match name:
		"meadow":
			# West of the pad at head height, looking down the slope a little.
			eye = Vector3(-60.0, terrain.height_at(-60.0, -40.0) + 1.6, -40.0)
			aim = Vector3(-90.0, terrain.height_at(-90.0, -70.0) + 0.6, -70.0)
		"forest_floor":
			# In among the trees toward the lake, looking at the ground ahead.
			var at := Vector3(-80.0, 0.0, -90.0) + (shore - Vector3(-80.0, 0.0, -90.0)) * 0.7
			at.y = terrain.height_at(at.x, at.z)
			eye = at + Vector3(0.0, 1.7, 0.0)
			var ahead := at + shore_out * 14.0
			aim = Vector3(ahead.x, terrain.height_at(ahead.x, ahead.z) + 0.3, ahead.z)
		"shore", "shore_rain":
			# Standing back from the waterline, looking down into the shallows.
			var back := shore - shore_out * 6.0
			eye = Vector3(back.x, maxf(terrain.height_at(back.x, back.z), MapInfo.LAKE_Y) + 2.2, back.z)
			aim = shore + shore_out * 8.0
		"cliff":
			# From below the slope, looking up it.
			var foot := cliff + cliff_down * 45.0
			eye = Vector3(foot.x, terrain.height_at(foot.x, foot.z) + 1.8, foot.z)
			aim = cliff + Vector3(0.0, 4.0, 0.0)
	camera.make_current()
	camera.look_at_from_position(Origin.to_world(eye), Origin.to_world(aim), Vector3.UP)
