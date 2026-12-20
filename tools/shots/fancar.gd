extends RefCounted
## Pictures of the Spéirling Strike: on the pad from all round, the double
## wishbones close up, the weapons pods up, hovering, the barrage going up,
## and from the driver's seat with the HUD.
##     xvfb-run -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 -s tools/shot.gd -- fancar
## FANCAR_FILE picks another build file (default saves/Speirling Strike.json);
## FANCAR_PAD=1 takes the pad pictures only; FANCAR_ONLY=name,name takes
## just those.

const SaveManager = preload("res://scripts/save_manager.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Combat = preload("res://scripts/combat.gd")
const Origin = preload("res://scripts/origin.gd")

## [name, seconds after spawning, camera offset from the car's middle in
## metres (x toward the nose, y up, z to its right) or "cockpit", the point
## it looks at (the same way), HUD on, what the car is doing]
const VIEWS := [
	["fancar_pad", 2.0, Vector3(5.2, 1.5, -3.8), Vector3(0.2, 0.1, 0.0), false, "pad"],
	["fancar_pad_rear", 2.4, Vector3(-5.0, 1.9, 3.6), Vector3(0.0, 0.2, 0.0), false, "pad"],
	["fancar_wishbones", 2.8, Vector3(1.9, 1.05, -1.55), Vector3(1.35, 0.1, -0.42), false, "pad"],
	["fancar_wishbones_rear", 3.2, Vector3(-0.85, 1.25, -1.45), Vector3(-1.25, 0.1, -0.38), false, "pad"],
	["fancar_top", 3.6, Vector3(0.6, 7.5, 0.2), Vector3(0.0, 0.0, 0.0), false, "pad"],
	["fancar_pods", 6.0, Vector3(4.6, 2.4, -3.2), Vector3(0.6, 0.6, 0.0), false, "pods"],
	["fancar_cockpit_pods", 6.6, "cockpit", Vector3.ZERO, true, "pods"],
	["fancar_hover", 11.0, Vector3(2.0, -1.75, -7.5), Vector3(0.0, -0.2, 0.0), false, "hover"],
	["fancar_hover_low", 11.5, Vector3(5.0, -1.8, 5.0), Vector3(0.0, 0.2, 0.0), false, "hover"],
	["fancar_barrage", 12.55, Vector3(-8.0, 0.5, -6.0), Vector3(1.0, 4.0, 0.0), false, "barrage"],
	["fancar_barrage_wide", 13.2, Vector3(-16.0, 1.0, -12.0), Vector3(10.0, 14.0, 0.0), false, "barrage"],
	["fancar_cockpit", 15.0, "cockpit", Vector3.ZERO, true, "barrage"],
]
const PODS_AT := 4.2
const HOVER_AT := 7.0
const BARRAGE_AT := 12.0

var view := 0
var start := -1
var camera: Camera3D = null
var blimp_set := false
var pressed := {}       # button -> the frame it was pressed on


func _hud(main: Node, on: bool) -> void:
	for child in main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = on


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var grid: Node3D = main.get_node("BuildGrid")
	var spawner: Node = main.get_node("Spawner")
	var player: Node = main.get_node("Player")
	var pad_only := OS.get_environment("FANCAR_PAD") != ""
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Daylight").set_mode("cycle")
		main.get_node("Daylight").set_time(0.38)
		player.damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		Traffic.enabled = false
		Combat.aim_at_middle = true
		load("res://scripts/enemy_fire.gd").enabled = false
		main.get_node("EnemyJets")._waiting = 1.0e9
		main.get_node("EnemyJets").clear()
		main.get_node("Blimps").clear()
		main.get_node("Blimps")._waiting = 1.0e9
		Engine.max_physics_steps_per_frame = 120
		return false
	if frame == 7:
		var path := OS.get_environment("FANCAR_FILE")
		if path == "":
			path = ProjectSettings.globalize_path("res://saves/Speirling Strike.json")
		DirAccess.copy_absolute(path, SaveManager.path_for("_fancar_shot"))
		print("SHOT: loaded ", SaveManager.load_build(grid, "_fancar_shot"))
		DirAccess.remove_absolute(SaveManager.path_for("_fancar_shot"))
		main.get_node("BuildController").toggle_spawn()
		main.get_node("BuildController").sit_in(spawner)
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.fov = 50.0
		camera.far = 20000.0
		main.add_child(camera)
		start = Engine.get_physics_frames()
		return false
	if frame < 9:
		return false
	var only := OS.get_environment("FANCAR_ONLY")
	while only != "" and view < VIEWS.size() and not str(VIEWS[view][0]) in only.split(","):
		view += 1
	if view >= VIEWS.size() or (pad_only and str(VIEWS[view][5]) != "pad"):
		Gamepad.fake = {}
		return true
	var t := float(Engine.get_physics_frames() - start) / 240.0
	var spec: Array = VIEWS[view]
	Engine.max_physics_steps_per_frame = 2 if t > float(spec[1]) - 0.3 else 120
	var body: RigidBody3D = spawner.heaviest_body()
	var basis := body.global_transform.basis.orthonormalized()
	var nose := basis.x     # the build's +X: the nose
	if not blimp_set:
		# A blimp well ahead for the dash seeker to lock and the barrage to
		# go for.
		blimp_set = true
		var here := Origin.to_map(body.global_position)
		var fwd := Vector3(nose.x, 0.0, nose.z).normalized()
		main.get_node("Blimps").add_blimp("blimp", here + fwd * 1100.0 + Vector3(0, 70, 0), atan2(fwd.x, -fwd.z))
	# Each button pressed for one frame once its time comes (a frame can be
	# half a second of the car's time), then let go.
	var fake := {}
	for item in [["LB / L1", PODS_AT], ["Y / Triangle", HOVER_AT], ["D-pad up", BARRAGE_AT]]:
		if t >= float(item[1]) and not pressed.has(item[0]):
			pressed[item[0]] = frame
		if int(pressed.get(item[0], -10)) == frame:
			fake[item[0]] = 1.0
	Gamepad.fake = fake
	if OS.get_environment("FANCAR_SHOT_DEBUG") != "":
		print("SHOT: t %.2f frame %d fake %s y %.2f" % [t, frame, str(fake), Origin.to_map(body.global_position).y])
	# The crosshair along the nose, as a driver's would be.
	player.yaw = atan2(-nose.x, -nose.z)
	player.pitch = 0.05
	if spec[2] is String:
		# Through the seat's camera the look is measured from the camera's
		# own forward (which is the nose), not the world's.
		player.zoom = 0.0
		player.yaw = 0.0
		player.pitch = 0.0
		_hud(main, true)
		if camera.current:
			camera.current = false
	else:
		_hud(main, bool(spec[4]))
		var up := Vector3.UP
		var right := nose.cross(up).normalized()
		var fwd2 := up.cross(right).normalized()
		var middle := body.global_position
		var eye_offset: Vector3 = spec[2]
		var aim_offset: Vector3 = spec[3]
		var eye := middle + fwd2 * eye_offset.x + up * eye_offset.y + right * eye_offset.z
		var aim := middle + fwd2 * aim_offset.x + up * aim_offset.y + right * aim_offset.z
		camera.make_current()
		camera.look_at_from_position(eye, aim, Vector3.UP)
	if t >= float(spec[1]):
		tree.snap(str(spec[0]))
		view += 1
	return false
