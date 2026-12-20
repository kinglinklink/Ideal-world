extends RefCounted
## Overhaul package 3 (Build 62): one block of every building material in a
## row on the pad, in its own colour, and in front of it the metals painted
## red, so painted edges show. Each block sits on a thin plate of the same
## material, so it is drawn the way a spawned build is (merged into its
## body's mesh, spawner.gd). Views: the whole row at noon and at sunset, a
## close look at the metals and at the woods at noon, and the metals in
## rain. Taken on every preset in SHOT_PRESETS (default "ultra,low"), HUD
## hidden, as
## /tmp/shots/<SHOT_TAG>_<preset>_<view>.png. Run it on the branch before
## and after a change, with the Forward+ renderer:
##     SHOT_TAG=before xvfb-run -a -s "-screen 0 1920x1080x24" godot --path . --rendering-driver vulkan \
##         --resolution 1920x1080 -s tools/shot.gd -- materials
## SHOT_VIEWS=row_noon,close picks some views; SHOT_SET="wear=heavy" changes
## settings on top of the preset, as in overhaul.gd.

const Origin = preload("res://scripts/origin.gd")
const SaveManager = preload("res://scripts/save_manager.gd")
const MaterialLibrary = preload("res://scripts/material_library.gd")
const Settings = preload("res://scripts/settings.gd")
const Traffic = preload("res://scripts/traffic.gd")

## [name, time of day (0.25 noon, 0.5 sunset), weather]
var VIEWS := [["row_noon", 0.25, "clear"], ["row_sunset", 0.47, "clear"], ["close", 0.27, "clear"],
		["close_wood", 0.27, "clear"], ["close_rain", 0.27, "rain"]]
const SETTLE := 30
const STEP := 6.0           # blocks (of 0.25 m) between materials
const SIDE := 4.0           # each block is 1 m

var presets: Array = ["ultra", "low"]
var tag := "now"
var index := 0
var preset := 0
var next_at := 60
var camera: Camera3D = null
var spawned := false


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
		Engine.max_physics_steps_per_frame = 8
	if frame == 10:
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.far = 20000.0
		camera.fov = 50.0
		main.add_child(camera)
		main.get_node("Player").set_physics_process(false)
		_lay_out(main)
	if frame == 20 and not spawned:
		main.get_node("BuildController").toggle_spawn()
		spawned = true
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
	if frame == next_at + SETTLE:
		tree.snap("%s_%s_%s" % [tag, presets[preset], view[0]])
		preset += 1
		if preset >= presets.size():
			preset = 0
			index += 1
		next_at = frame + 2
	return false


## Writes the row as a save and loads it onto the build grid.
func _lay_out(main: Node) -> void:
	var parts: Array = []
	var ids: Array = MaterialLibrary.ids()
	var half := (ids.size() - 1) * 0.5
	for i in ids.size():
		var id: String = ids[i]
		var x := 256.0 + (i - half) * STEP
		var colour := MaterialLibrary.default_color(id)
		_add_block(parts, id, colour, x, 256.0)
		if float(MaterialLibrary.info(id)["metallic"]) >= 0.5:
			_add_block(parts, id, Color(0.72, 0.12, 0.10), x, 256.0 + STEP + 2.0)
	var build := {"format": "ideal-world-build", "version": 1, "name": "materials", "block_size_m": 0.25,
			"pad_width_blocks": 512, "parts": parts}
	var path := SaveManager.path_for("_materials_shot")
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(build))
	file.close()
	print("SHOT: loaded ", SaveManager.load_build(main.get_node("BuildGrid"), "_materials_shot"))
	DirAccess.remove_absolute(path)


## A 1 m block on a thin plate of the same material: two parts welded, so
## the body's mesh is merged as in any spawned build.
func _add_block(parts: Array, id: String, colour: Color, x: float, z: float) -> void:
	var axes := {"x_axis": [1.0, 0.0, 0.0], "y_axis": [0.0, 1.0, 0.0], "z_axis": [0.0, 0.0, 1.0]}
	var plate := {"type": "block", "material": id, "color": "#" + colour.to_html(false), "pos": [x, 0.5, z],
			"size": [SIDE + 1.0, 1.0, SIDE + 1.0]}
	var block := {"type": "block", "material": id, "color": "#" + colour.to_html(false), "pos": [x, 1.0 + SIDE * 0.5, z],
			"size": [SIDE, SIDE, SIDE]}
	plate.merge(axes)
	block.merge(axes)
	parts.append(plate)
	parts.append(block)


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
	# The weather straight away, not over minutes; and in rain, the parts
	# already wet through (daylight.gd takes a minute to wet them).
	var settled: Array = weather.PRESETS[str(view[2])]
	weather.cloud = settled[0]
	weather.precipitation = settled[1]
	weather.haze = settled[4]
	weather.darkness = settled[5]
	var daylight_node: Node = main.get_node("Daylight")
	if daylight_node.get("part_wet") != null:
		daylight_node.set("part_wet", 1.0 if float(settled[1]) > 0.05 else 0.0)
	var daylight: Node = main.get_node("Daylight")
	daylight.mode = "cycle"
	daylight.set_time(float(view[1]))
	daylight.mode = "day"


## The pad's centre is block (256, 256); blocks are 0.25 m.
func _place(main: Node, name: String) -> void:
	var grid: Node3D = main.get_node("BuildGrid")
	var centre := grid.global_position + Vector3(64.0, 0.6, 64.0)   # its minimum corner is the node
	var eye := Vector3.ZERO
	var aim := Vector3.ZERO
	match name:
		"row_noon", "row_sunset":
			# From in front of the row, a little above, the whole row across
			# the picture; the painted metals are the row nearer the camera.
			eye = centre + Vector3(0.0, 6.0, 29.0)
			aim = centre + Vector3(0.0, 0.2, 1.0)
		"close", "close_rain":
			# Steel, brass and copper, close, plain behind and painted in front.
			eye = centre + Vector3(12.5, 2.0, 7.0)
			aim = centre + Vector3(12.8, 0.6, 0.8)
		"close_wood":
			# Cork, wood and oak, then ice and plastic.
			eye = centre + Vector3(-16.5, 2.0, 6.0)
			aim = centre + Vector3(-16.0, 0.6, 0.0)
	camera.make_current()
	camera.look_at_from_position(eye, aim, Vector3.UP)
