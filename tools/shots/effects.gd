extends RefCounted
## Build 65 (overhaul package 6): pictures of the effects. Each view is set
## up, then pictured a set time after its effect starts, on every preset in
## SHOT_PRESETS (default "ultra,low"), saved as
## /tmp/shots/<SHOT_TAG>_<preset>_<view>.png:
##     SHOT_TAG=after xvfb-run -a -s "-screen 0 1920x1080x24" godot --path . --rendering-driver vulkan \
##         --resolution 1920x1080 -s tools/shot.gd -- effects
## SHOT_VIEWS=blast,guns picks some. blast, blast_smoke, guns and salvo go
## through the game itself (a blast set off by combat.gd, the Wolf firing),
## so they run on a branch from before Build 65 too, for "before" pictures;
## the rest call vfx.gd directly and are skipped where it is missing.
##
## Software rendering takes seconds a frame, so the game's clock is slowed
## to about a thirtieth of a second a frame: each picture is taken at the
## same moment in the effect, however long the frames take.

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const SaveManager = preload("res://scripts/save_manager.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Combat = preload("res://scripts/combat.gd")
const Settings = preload("res://scripts/settings.gd")

## [name, time of day (0.25 noon, 0.47 dusk), seconds from the start of the
## effect to the picture, needs vfx.gd]
var VIEWS := [
	["blast", 0.3, 0.25, false], ["blast_smoke", 0.3, 4.0, false],
	["impacts", 0.3, 0.12, true], ["afterburner", 0.47, 0.5, true], ["contrail", 0.3, 6.0, true],
	["dust", 0.3, 0.5, true], ["rain", 0.3, 1.5, true],
	["guns", 0.3, 0.5, false], ["salvo", 0.3, 1.6, false],
]
const STEP := 1.0 / 30.0  # seconds of game time a frame
const SETTLE := 12        # frames after the set-up before the effect starts

var presets: Array = ["ultra", "low"]
var tag := "now"
var index := 0
var preset := 0
var next_at := 30
var ready_at := -1       # the frame the set-up starts, once the game has unpaused
var camera: Camera3D = null
var spawned_at := -1
var started := -1.0       # game time the effect started, below 0 before
var clock := 0.0          # game time since the view began
var last_usec := 0
var has_vfx := false
var props: Array = []     # nodes a view made, freed after it
var mover: Node3D = null  # the flame flown past in "contrail"


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	# Keep game time to STEP a frame. With SHOT_FIXED set, shots.sh runs with
	# --fixed-fps 30 and every frame is exactly STEP; otherwise the time scale
	# follows the last frame's real length, which drifts when a frame stalls
	# compiling shaders, so effects can linger or skip ahead.
	var now := Time.get_ticks_usec()
	if OS.get_environment("SHOT_FIXED") != "":
		pass
	elif last_usec > 0 and frame > 12:
		var real := maxf(float(now - last_usec) / 1000000.0, 0.0005)
		Engine.time_scale = clampf(STEP / real, 0.0005, 1.0)
	last_usec = now
	if frame == 3:
		main.get_node("Menus").start_game()
	# The game is paused until it has picked its save slot, and picking one
	# sends the character back to the hangar (and stands down any build):
	# set up only after that.
	if ready_at < 0:
		if frame < 10 or tree.paused:
			return false
		ready_at = frame + 20
		next_at = ready_at + 25
	if frame < ready_at:
		return false
	if frame == ready_at:
		has_vfx = ResourceLoader.exists("res://scripts/vfx.gd")
		var wanted := OS.get_environment("SHOT_PRESETS")
		if wanted != "":
			presets = Array(wanted.split(","))
		var name_tag := OS.get_environment("SHOT_TAG")
		if name_tag != "":
			tag = name_tag
		var only := OS.get_environment("SHOT_VIEWS")
		if only != "":
			VIEWS = VIEWS.filter(func(v: Array) -> bool: return str(v[0]) in only.split(","))
		if not has_vfx:
			VIEWS = VIEWS.filter(func(v: Array) -> bool: return not bool(v[3]))
		main.get_node("Weather").set_mode("clear")
		main.get_node("Weather").year_fraction = 0.3
		main.get_node("Player").damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		Traffic.enabled = false
		Combat.aim_at_middle = true
		Engine.max_physics_steps_per_frame = 16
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
		(layer as CanvasLayer).visible = false
	if index >= VIEWS.size():
		Gamepad.fake = {}
		Engine.time_scale = 1.0
		return true
	var view: Array = VIEWS[index]
	var name := str(view[0])
	if frame == next_at:
		_set_up(main, view)
		clock = 0.0
		started = -1.0
	if frame < next_at:
		return false
	clock += STEP
	_place(main, name)
	if frame == next_at + SETTLE:
		started = clock
		_start(main, name)
	if started >= 0.0:
		_run(main, name, clock - started)
		if clock - started >= float(view[2]):
			tree.snap("%s_%s_%s" % [tag, presets[preset], name])
			for node in props:
				if is_instance_valid(node):
					(node as Node).queue_free()
			props.clear()
			Gamepad.fake = {}
			preset += 1
			if preset >= presets.size():
				preset = 0
				index += 1
			next_at = frame + 2
	return false


func _ground(main: Node, x: float, z: float) -> Vector3:
	return Origin.to_world(Vector3(x, main.get_node("Terrain").height_at(x, z), z))


## The preset, the time of day, the weather and (for the guns) the Wolf.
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
	var weather: Node = main.get_node("Weather")
	if str(view[0]) == "rain":
		weather.set_mode("rain")
		weather.precipitation = 0.8
		weather.cloud = 0.85
	else:
		weather.set_mode("clear")
		weather.precipitation = 0.0
		weather.cloud = 0.1
	# The Wolf stands on the pad for every view: combat.gd sets off blasts only
	# while a build is out, and the guns views sit in it.
	if spawned_at < 0:
		var grid: Node3D = main.get_node("BuildGrid")
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/Wolf.json"), SaveManager.path_for("_effects_shot"))
		print("SHOT: loaded ", SaveManager.load_build(grid, "_effects_shot"))
		DirAccess.remove_absolute(SaveManager.path_for("_effects_shot"))
		main.get_node("BuildController").toggle_spawn()
		main.get_node("BuildController").sit_in(main.get_node("Spawner"))
		spawned_at = Engine.get_physics_frames()


## Puts the camera for `name`.
func _place(main: Node, name: String) -> void:
	var eye := Vector3.ZERO
	var aim := Vector3.ZERO
	match name:
		"blast", "blast_smoke", "impacts", "dust", "rain":
			# The meadow west of the pad, about 20 m from the blast, looking north-west.
			eye = _ground(main, -71.0, -56.0) + Vector3(0.0, 4.0, 0.0)
			aim = _ground(main, -83.0, -73.0) + Vector3(0.0, 2.5, 0.0)
		"afterburner":
			eye = _ground(main, -60.0, -40.0) + Vector3(0.0, 4.0, 0.0)
			aim = _ground(main, -64.0, -52.0) + Vector3(0.0, 4.0, 0.0)
		"contrail":
			eye = Origin.to_world(Vector3(0.0, 9200.0 - MapInfo.BASE_ELEVATION, 0.0))
			aim = eye + Vector3(-300.0, 90.0, -400.0)   # up into the blue, where a white trail shows
			camera.make_current()
			camera.look_at_from_position(eye, aim, Vector3.UP)
			return
		"guns", "salvo":
			var spawner: Node = main.get_node("Spawner")
			var chassis: RigidBody3D = spawner.heaviest_body()
			if chassis == null:
				return
			var basis := chassis.global_transform.basis.orthonormalized()
			var right := basis.x.cross(Vector3.UP).normalized()
			var nose := Vector3.UP.cross(right).normalized()
			camera.make_current()
			if name == "guns":
				# Beside it, close: the muzzles, the smoke and the cases.
				camera.look_at_from_position(chassis.global_position + right * 7.0 + nose * 3.0 + Vector3.UP * 2.5,
						chassis.global_position + nose * 4.0 + Vector3.UP * 1.5, Vector3.UP)
			else:
				camera.look_at_from_position(chassis.global_position - nose * 18.0 + Vector3.UP * 6.0 - right * 10.0,
						chassis.global_position + nose * 40.0 + Vector3.UP * 8.0, Vector3.UP)
			return
	camera.make_current()
	camera.look_at_from_position(eye, aim, Vector3.UP)


## Starts the view's effect.
func _start(main: Node, name: String) -> void:
	var vfx: Script = load("res://scripts/vfx.gd") if has_vfx else null
	match name:
		"blast", "blast_smoke":
			(main.get_node("Combat") as Node).call("add_blast", _ground(main, -85.0, -75.0) + Vector3.UP * 0.5, 4.0)
		"impacts":
			# Metal, wood, the ground, the lake and stone, left to right.
			var kinds := ["metal", "wood", "ground", "water", "other"]
			for i in kinds.size():
				var at := _ground(main, -80.0 + i * 3.0, -66.0 + i * 0.5) + Vector3.UP * 0.6
				vfx.call("impact", main, at, Vector3(0.3, 1.0, 0.6).normalized(), kinds[i], 2.0)
		"afterburner":
			var flame: Node3D = main.get_node("Spawner").call("_new_flame", Transform3D.IDENTITY, Vector3(1.2, 1.2, 1.5))
			var holder := Node3D.new()
			main.add_child(holder)
			holder.add_child(flame)
			holder.global_transform = Transform3D(Basis.looking_at(Vector3(1.0, 0.0, 0.25).normalized(), Vector3.UP),
					_ground(main, -64.0, -52.0) + Vector3(0.0, 4.0, 0.0))
			flame.visible = true
			vfx.call("jet_exhaust", flame, 1.0)
			props.append(holder)
		"contrail":
			mover = Node3D.new()
			main.add_child(mover)
			var flame: Node3D = main.get_node("Spawner").call("_new_flame", Transform3D.IDENTITY, Vector3(1.2, 1.2, 1.5))
			mover.add_child(flame)
			flame.visible = true
			props.append(mover)
		"dust":
			var fx: Node = vfx.call("get_node_for", main)
			for i in 6:
				var at := _ground(main, -88.0 + i * 2.5, -70.0)
				fx.call("_play", "dust", fx.call("_facing", at, Vector3(0.4, 0.6, 0.3)), 1.6)
				fx.call("_skid", at + Vector3(0.0, 0.0, 6.0), Vector3(1.0, 0.0, 0.3) * 20.0, 0.3)
			fx.call("_play", "wash", Transform3D(Basis.IDENTITY, _ground(main, -78.0, -84.0) + Vector3.UP * 0.2), 4.0)
		"rain":
			pass   # the weather does it


## Keeps an effect going while its view runs.
func _run(main: Node, name: String, t: float) -> void:
	match name:
		"contrail":
			# A jet crossing ahead at 250 m/s, 160 m above the camera at 9,200 m.
			if is_instance_valid(mover):
				var start := camera.global_position + Vector3(-700.0, 160.0, -450.0)
				mover.global_transform = Transform3D(Basis.looking_at(Vector3(1.0, 0.0, 0.0), Vector3.UP),
						start + Vector3(250.0 * t, 0.0, 0.0))
				var vfx: Script = load("res://scripts/vfx.gd")
				vfx.call("jet_exhaust", mover.get_child(0), 0.6)
		"guns":
			Gamepad.fake = {"A / Cross": 1.0}
		"salvo":
			Gamepad.fake = {"Y / Triangle": 1.0} if t < 0.15 else {}
