extends RefCounted
## The graphics overhaul's five before-and-after views (Build 60 on), the
## same for every package: the pad at noon, a sunset over the lake, the
## forest edge from the ground, Polson at night and a battle with the Wolf
## firing. Each is taken on every preset in SHOT_PRESETS (default
## "ultra,low"), with the HUD hidden, and saved as
## /tmp/shots/<SHOT_TAG>_<preset>_<view>.png (SHOT_TAG defaults to "now").
## Run it on main for "before" and on the package's branch for "after":
##     SHOT_TAG=before xvfb-run -a -s "-screen 0 1920x1080x24" godot --path . --rendering-driver vulkan \
##         --resolution 1920x1080 -s tools/shot.gd -- overhaul
## It needs the Forward+ renderer (vulkan), not opengl3: SSIL, SSR, SMAA and
## volumetric fog are Forward+ only. With no graphics card, Mesa's software
## Vulkan (lavapipe) draws it, at a couple of seconds a frame.
## SHOT_VIEWS=pad,lake picks some views.

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const SaveManager = preload("res://scripts/save_manager.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Combat = preload("res://scripts/combat.gd")
const Settings = preload("res://scripts/settings.gd")

## [name, time of day (0 sunrise, 0.25 noon, 0.5 sunset)]. Where each camera
## stands is worked out in _place, from the map.
var VIEWS := [["pad", 0.25], ["lake", 0.47], ["forest", 0.30], ["town", 0.85], ["battle", 0.30]]
const SETTLE := 24        # frames after a change before the picture (fog and exposure settle)
const FIRE_AT := 0.25     # s after the Wolf is spawned that its guns open up

var presets: Array = ["ultra", "low"]
var tag := "now"
var index := 0
var preset := 0
var next_at := 30
var camera: Camera3D = null
var spawned_at := -1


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
		main.get_node("Weather").set_mode("clear")
		main.get_node("Weather").year_fraction = 0.55   # early summer
		main.get_node("Player").damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		Traffic.enabled = false
		Combat.aim_at_middle = true
		Engine.max_physics_steps_per_frame = 8
	if frame == 10:
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.far = 60000.0
		camera.fov = 65.0
		main.add_child(camera)
		main.get_node("Player").set_physics_process(false)
	if frame < 12:
		return false
	for layer in main.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	if index >= VIEWS.size():
		Gamepad.fake = {}
		return true
	var view: Array = VIEWS[index]
	if frame == next_at:
		_set_up(main, view)
	if frame >= next_at:
		_place(main, str(view[0]))
		if str(view[0]) == "battle":
			_fire(main)
	if frame == next_at + SETTLE:
		tree.snap("%s_%s_%s" % [tag, presets[preset], view[0]])
		preset += 1
		if preset >= presets.size():
			preset = 0
			index += 1
		next_at = frame + 2
	return false


## The preset, the time of day and (for the battle) the Wolf.
func _set_up(main: Node, view: Array) -> void:
	var panel: Node = main.get_node("Menus").settings_panel
	Settings.use_preset(panel.values, str(presets[preset]))
	panel.values["sky"] = "cycle"
	panel.values["frame_mode"] = "unlimited"
	panel.values["auto_quality"] = false
	# SHOT_SET="key=value,key=value" changes settings on top of the preset
	# (true, false, numbers or words), to see what one effect does.
	for pair in OS.get_environment("SHOT_SET").split(",", false):
		var kv := pair.split("=")
		var value: Variant = kv[1]
		if kv[1] == "true" or kv[1] == "false":
			value = kv[1] == "true"
		elif kv[1].is_valid_float():
			value = float(kv[1])
		panel.values[kv[0]] = value
	panel.call("_commit")
	var daylight: Node = main.get_node("Daylight")
	daylight.mode = "cycle"
	daylight.set_time(float(view[1]))
	daylight.mode = "day"
	if str(view[0]) == "battle" and spawned_at < 0:
		var grid: Node3D = main.get_node("BuildGrid")
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/Wolf.json"), SaveManager.path_for("_overhaul_shot"))
		print("SHOT: loaded ", SaveManager.load_build(grid, "_overhaul_shot"))
		DirAccess.remove_absolute(SaveManager.path_for("_overhaul_shot"))
		main.get_node("BuildController").toggle_spawn()
		main.get_node("BuildController").sit_in(main.get_node("Spawner"))
		spawned_at = Engine.get_physics_frames()


## Puts the camera for `name`.
func _place(main: Node, name: String) -> void:
	var terrain: Node = main.get_node("Terrain")
	var eye := Vector3.ZERO
	var aim := Vector3.ZERO
	match name:
		"pad":
			# The build pad and the hangar from a little way off.
			eye = Vector3(45.0, terrain.height_at(45.0, 55.0) + 14.0, 55.0)
			aim = Vector3(0.0, terrain.height_at(0.0, 0.0) + 2.0, 0.0)
		"lake":
			# West over Flathead Lake, into the setting sun.
			eye = Vector3(40.0, MapInfo.LAKE_Y + 45.0, -200.0)
			aim = Vector3(-4000.0, MapInfo.LAKE_Y, -2600.0)
		"forest":
			# From the meadow west of the pad, at head height, toward the
			# trees along the lakeshore.
			eye = Vector3(-80.0, terrain.height_at(-80.0, -90.0) + 1.8, -90.0)
			aim = Vector3(-300.0, terrain.height_at(-300.0, -330.0) + 6.0, -330.0)
		"town":
			# Polson's streets from a rooftop, at night.
			eye = Vector3(4300.0, terrain.height_at(4300.0, 17800.0) + 28.0, 17800.0)
			aim = Vector3(4500.0, terrain.height_at(4500.0, 18000.0), 18000.0)
		"battle":
			var spawner: Node = main.get_node("Spawner")
			var chassis: RigidBody3D = spawner.heaviest_body()
			if chassis == null:
				return
			var basis := chassis.global_transform.basis.orthonormalized()
			var right := basis.x.cross(Vector3.UP).normalized()
			var nose := Vector3.UP.cross(right).normalized()
			camera.make_current()
			# From behind its left shoulder, the Wolf in the lower right and
			# the guns' fire going out ahead.
			camera.look_at_from_position(chassis.global_position - nose * 16.0 + Vector3.UP * 5.0 - right * 9.0,
					chassis.global_position + nose * 25.0, Vector3.UP)
			return
	camera.make_current()
	camera.look_at_from_position(Origin.to_world(eye), Origin.to_world(aim), Vector3.UP)


## The guns held down from FIRE_AT, with one salvo.
func _fire(main: Node) -> void:
	var t := float(Engine.get_physics_frames() - spawned_at) / 240.0
	var fake := {}
	if t > FIRE_AT:
		fake["A / Cross"] = 1.0
		if t < FIRE_AT + 0.15:
			fake["Y / Triangle"] = 1.0   # one salvo
	Gamepad.fake = fake
