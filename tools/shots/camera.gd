extends RefCounted
## Build 66 (overhaul package 5): pictures of what the camera does. Each view
## on every preset in SHOT_PRESETS (default "ultra,low"), saved as
## /tmp/shots/<SHOT_TAG>_<preset>_<view>.png:
##     SHOT_TAG=after xvfb-run -a -s "-screen 0 1920x1080x24" godot --path . --rendering-driver vulkan \
##         --resolution 1920x1080 -s tools/shot.gd -- camera
## glare (into the low sun over the lake), far_blur (600 m up, looking
## across the lake), haze (a jet's afterburner close up), lava (the crater's
## lava lake from the rim) and motion (a block flying past at 90 m/s) run
## on a branch from before Build 66 too, for "before" pictures. The photo
## views (each photo filter, and the focus on something near) need Build 66
## and are skipped where camera_fx.gd is missing. SHOT_VIEWS=glare,lava picks some.

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Settings = preload("res://scripts/settings.gd")

## [name, time of day (0.25 noon, 0.47 just before sunset), needs camera_fx.gd]
var VIEWS := [
	["glare", 0.465, false], ["far_blur", 0.3, false], ["haze", 0.3, false], ["lava", 0.35, false], ["motion", 0.3, false],
	["photo_neutral", 0.3, true], ["photo_warm", 0.3, true], ["photo_cool", 0.3, true], ["photo_film", 0.3, true],
	["photo_mono", 0.3, true], ["photo_sepia", 0.3, true], ["photo_vivid", 0.3, true], ["photo_focus", 0.3, true],
]
const SETTLE := 24

var presets: Array = ["ultra", "low"]
var tag := "now"
var index := 0
var preset := 0
var next_at := 30
var ready_at := -1       # the frame the set-up starts, once the game has unpaused
var camera: Camera3D = null
var has_camera_fx := false
var props: Array = []
var block: MeshInstance3D = null
var flame_node: Node3D = null


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame == 3:
		main.get_node("Menus").start_game()
	# The game is paused until it has picked its save slot (and motion blur is
	# off while paused): set up only after that.
	if ready_at < 0:
		if frame < 10 or tree.paused:
			return false
		ready_at = frame + 20
		next_at = ready_at + 25
	if frame < ready_at:
		return false
	if frame == ready_at:
		has_camera_fx = ResourceLoader.exists("res://scripts/camera_fx.gd")
		var wanted := OS.get_environment("SHOT_PRESETS")
		if wanted != "":
			presets = Array(wanted.split(","))
		var name_tag := OS.get_environment("SHOT_TAG")
		if name_tag != "":
			tag = name_tag
		var only := OS.get_environment("SHOT_VIEWS")
		if only != "":
			VIEWS = VIEWS.filter(func(v: Array) -> bool: return str(v[0]) in only.split(","))
		if not has_camera_fx:
			VIEWS = VIEWS.filter(func(v: Array) -> bool: return not bool(v[2]))
		main.get_node("Weather").set_mode("clear")
		main.get_node("Weather").year_fraction = 0.3
		main.get_node("Player").damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		Traffic.enabled = false
		# As if driving: motion blur is off while building (camera_fx.gd).
		main.get_node("BuildController").set("spawned", true)
	if frame == ready_at + 1:
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.far = 60000.0
		camera.fov = 60.0
		main.add_child(camera)
		main.get_node("Player").set_physics_process(false)
	if frame < ready_at + 2:
		return false
	for layer in main.find_children("*", "CanvasLayer", true, false):
		var canvas := layer as CanvasLayer
		# The sun's glare is part of the picture; windows and the HUD aren't.
		canvas.visible = canvas.name == "SunGlare"
	if index >= VIEWS.size():
		return true
	var view: Array = VIEWS[index]
	var name := str(view[0])
	if frame == next_at:
		_set_up(main, view)
	if frame >= next_at:
		_place(main, name, frame - next_at)
	if frame == next_at + SETTLE:
		tree.snap("%s_%s_%s" % [tag, presets[preset], name])
		for node in props:
			if is_instance_valid(node):
				(node as Node).queue_free()
		props.clear()
		var fx: Node = main.get_node_or_null("CameraFx")
		if fx != null:
			fx.call("set_look", "neutral")
			fx.set("photo_focus", false)
		preset += 1
		if preset >= presets.size():
			preset = 0
			index += 1
		next_at = frame + 2
	return false


func _ground(main: Node, x: float, z: float) -> Vector3:
	return Origin.to_world(Vector3(x, main.get_node("Terrain").height_at(x, z), z))


func _set_up(main: Node, view: Array) -> void:
	var panel: Node = main.get_node("Menus").settings_panel
	Settings.use_preset(panel.values, str(presets[preset]))
	panel.values["sky"] = "cycle"
	panel.values["frame_mode"] = "unlimited"
	panel.values["auto_quality"] = false
	panel.call("_commit")
	var daylight: Node = main.get_node("Daylight")
	daylight.mode = "cycle"
	daylight.set_time(float(view[1]))
	daylight.mode = "day"
	var name := str(view[0])
	var fx: Node = main.get_node_or_null("CameraFx")
	if name.begins_with("photo_") and fx != null:
		# Photo mode's grade and focus, as photo_camera.gd sets them.
		var look := name.substr(6)
		fx.call("set_look", "neutral" if look == "focus" else look)
		fx.set("photo_focus", true)
		fx.set("photo_blur", 4 if look == "focus" else 2)
	if name == "haze":
		var flame: Node3D = main.get_node("Spawner").call("_new_flame", Transform3D.IDENTITY, Vector3(1.2, 1.2, 1.5))
		var holder := Node3D.new()
		main.add_child(holder)
		holder.add_child(flame)
		holder.global_transform = Transform3D(Basis.looking_at(Vector3(1.0, 0.0, 0.25).normalized(), Vector3.UP),
				_ground(main, -64.0, -52.0) + Vector3(0.0, 3.0, 0.0))
		flame.visible = true
		flame_node = flame
		props.append(holder)
	if name == "motion" or name == "photo_focus":
		block = MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(4.0, 1.5, 1.5)
		var look := StandardMaterial3D.new()
		look.albedo_color = Color(0.8, 0.15, 0.1)
		box.material = look
		# Solid, so photo mode's focus ray finds it, as it would a build or a car.
		var solid := StaticBody3D.new()
		var shape := CollisionShape3D.new()
		var cube := BoxShape3D.new()
		cube.size = box.size
		shape.shape = cube
		solid.add_child(shape)
		block.mesh = box
		block.add_child(solid)
		main.add_child(block)
		props.append(block)


func _place(main: Node, name: String, t: int) -> void:
	var eye := Vector3.ZERO
	var aim := Vector3.ZERO
	var terrain: Node = main.get_node("Terrain")
	match name:
		"glare":
			# West over the lake into the low sun.
			eye = Vector3(40.0, MapInfo.LAKE_Y + 25.0, -200.0)
			aim = Vector3(-4000.0, MapInfo.LAKE_Y + 150.0, -900.0)
		"far_blur":
			eye = Vector3(-500.0, MapInfo.LAKE_Y + 620.0, -600.0)
			aim = Vector3(-6000.0, MapInfo.LAKE_Y, -7000.0)
		"haze":
			eye = Vector3(-60.0, terrain.height_at(-60.0, -40.0) + 3.0, -40.0)
			aim = Vector3(-64.0, terrain.height_at(-64.0, -52.0) + 3.0, -52.0) + Vector3(5.0, 0.0, 1.0)
			var vfx: Script = load("res://scripts/vfx.gd") if ResourceLoader.exists("res://scripts/vfx.gd") else null
			if vfx != null and is_instance_valid(flame_node):
				vfx.call("jet_exhaust", flame_node, 1.0)
		"lava":
			var middle := Vector2(-10688.0, -17664.0)
			var volcano: Node = terrain.get("volcano")
			if volcano != null:
				middle = volcano.call("centre")
			var floor_y: float = float(volcano.get("floor_y")) if volcano != null else 2500.0
			eye = Vector3(middle.x + 380.0, floor_y + 140.0, middle.y + 380.0)
			aim = Vector3(middle.x - 300.0, floor_y + 40.0, middle.y - 300.0)
		"motion":
			eye = Vector3(-60.0, terrain.height_at(-60.0, -40.0) + 2.0, -40.0)
			aim = Vector3(-70.0, terrain.height_at(-70.0, -70.0) + 2.0, -70.0)
			if is_instance_valid(block):
				# Across the view at 90 m/s, 25 m away.
				var across := Vector3(1.0, 0.0, -0.33).normalized()
				var middle := Origin.to_world(Vector3(-68.0, terrain.height_at(-68.0, -64.0) + 2.0, -64.0))
				var along := (float(t) - SETTLE) * 3.0   # 3 m a frame: 90 m/s at 30 frames a second
				block.global_position = middle + across * along
		_:
			# The photo views: the pad and the hangar, with something near
			# in the middle for the focus.
			eye = Vector3(30.0, terrain.height_at(30.0, 40.0) + 2.0, 40.0)
			aim = Vector3(0.0, terrain.height_at(0.0, 0.0) + 3.0, 0.0)
			if is_instance_valid(block):
				var near := Origin.to_world(Vector3(24.0, terrain.height_at(24.0, 32.0) + 1.5, 32.0))
				block.global_position = near
				aim = Vector3(24.0, terrain.height_at(24.0, 32.0) + 1.5, 32.0)
	camera.make_current()
	camera.look_at_from_position(Origin.to_world(eye), Origin.to_world(aim), Vector3.UP)
