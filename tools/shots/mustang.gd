extends RefCounted
## Pictures of the Super Mustang: on the pad with its propellers turning, in
## the air from outside, and from the cockpit with the flight HUD (full, then
## simple) and a gun lock on a blimp ahead.
##     xvfb-run -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 -s tools/shot.gd -- mustang

const SaveManager = preload("res://scripts/save_manager.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Combat = preload("res://scripts/combat.gd")
const Origin = preload("res://scripts/origin.gd")
const FlightHud = preload("res://scripts/flight_hud.gd")

## [name, seconds after spawning, camera offset from the body's middle in
## metres (x toward the nose, y up, z to its right) or "cockpit", the point
## it looks at (the same way), HUD on, HUD simple]
const VIEWS := [
	["mustang_pad", 4.5, Vector3(9.0, 1.2, -8.0), Vector3(0.5, 0.2, 0.0), false, false],
	["mustang_side", 9.0, Vector3(2.0, 1.0, -14.0), Vector3(1.0, 0.0, 0.0), false, false],
	["mustang_above", 10.0, Vector3(-9.0, 7.0, 6.0), Vector3(1.0, 0.0, 0.0), false, false],
	["mustang_hud_full", 12.0, "cockpit", Vector3.ZERO, true, false],
	["mustang_hud_simple", 12.6, "cockpit", Vector3.ZERO, true, true],
]
const FLY_AT := 5.0               # s: put up in the air
const HEIGHT := 900.0
const SPEED := 160.0

var view := 0
var start := -1
var camera: Camera3D = null
var placed := false


func _hud(main: Node, on: bool) -> void:
	for child in main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = on


func _place(main: Node, spawner: Node, body: RigidBody3D) -> void:
	var pivot := body.global_position
	var forward := body.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized()
	var start_map := Origin.to_map(pivot)
	var ground := float(main.get_node("Terrain").height_at(start_map.x, start_map.z))
	var target := Origin.to_world(Vector3(start_map.x, ground + HEIGHT, start_map.z))
	# Level: the tail-down sit on the ground taken out.
	var nose := body.global_transform.basis.z
	var level := Basis(nose.cross(Vector3.UP).normalized(), -asin(clampf(nose.y, -1.0, 1.0)))
	spawner.teleport(Transform3D(level, target) * Transform3D(Basis.IDENTITY, -pivot))
	for item in spawner.all_bodies():
		var rb := item as RigidBody3D
		var spin := rb.angular_velocity
		rb.linear_velocity = forward * SPEED
		rb.angular_velocity = level * spin if rb != body else Vector3.ZERO
	# A blimp ahead, a little to the right of the nose, for the guns to lock.
	var here := Origin.to_map(body.global_position)
	var right := forward.cross(Vector3.UP)
	main.get_node("Blimps").add_blimp("blimp", here + forward * 2600.0 + right * 90.0 + Vector3(0, 25, 0),
			atan2(forward.x, -forward.z))


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var grid: Node3D = main.get_node("BuildGrid")
	var spawner: Node = main.get_node("Spawner")
	var player: Node = main.get_node("Player")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Daylight").set_mode("cycle")
		main.get_node("Daylight").set_time(0.32)
		player.damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		Traffic.enabled = false
		Combat.aim_at_middle = true
		load("res://scripts/enemy_fire.gd").enabled = false
		main.get_node("EnemyJets")._waiting = 1.0e9
		main.get_node("EnemyJets").clear()
		Engine.max_physics_steps_per_frame = 120
		return false
	if frame == 7:
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/Super Mustang.json"), SaveManager.path_for("_mustang_shot"))
		print("SHOT: loaded ", SaveManager.load_build(grid, "_mustang_shot"))
		DirAccess.remove_absolute(SaveManager.path_for("_mustang_shot"))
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
	if view >= VIEWS.size():
		Gamepad.fake = {}
		return true
	var t := float(Engine.get_physics_frames() - start) / 240.0
	var spec: Array = VIEWS[view]
	Engine.max_physics_steps_per_frame = 2 if t > float(spec[1]) - 0.3 else 120
	if int(t) != int(t - 0.5) and frame % 4 == 0:
		print("SHOT: t %.1f" % t)
	var body: RigidBody3D = spawner.heaviest_body()
	if t >= FLY_AT and not placed:
		placed = true
		_place(main, spawner, body)
	var fake := {}
	var basis := body.global_transform.basis.orthonormalized()
	var nose := basis.z
	if placed:
		# Level flight: no climb, wings level, a cruise throttle.
		fake["RT / R2 trigger"] = 0.55
		fake["Left stick Y (up +)"] = clampf(-body.linear_velocity.y * 0.05, -1.0, 1.0)
		var roll := rad_to_deg(atan2(basis.x.y, basis.y.y))
		fake["Left stick X (right +)"] = clampf(-roll * 0.03, -1.0, 1.0)
	Gamepad.fake = fake
	if spec[2] is String:
		# From the pilot's seat: the look along the nose, the HUD on.
		player.zoom = 0.0
		player.yaw = 0.0
		player.pitch = 0.0
		FlightHud.simple = bool(spec[5])
		_hud(main, true)
		main.get_viewport().get_camera_3d()
		if camera.current:
			camera.current = false
	else:
		_hud(main, bool(spec[4]))
		var up := Vector3.UP
		var right := nose.cross(up).normalized()
		var fwd := up.cross(right).normalized()
		var middle := body.global_position
		var eye_offset: Vector3 = spec[2]
		var aim_offset: Vector3 = spec[3]
		var eye := middle + fwd * eye_offset.x + up * eye_offset.y + right * eye_offset.z
		var aim := middle + fwd * aim_offset.x + up * aim_offset.y + right * aim_offset.z
		camera.make_current()
		camera.look_at_from_position(eye, aim, Vector3.UP)
	if t >= float(spec[1]):
		tree.snap(str(spec[0]))
		view += 1
	return false
