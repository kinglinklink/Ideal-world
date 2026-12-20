extends RefCounted
## Pictures of the XQ-92: on the pad, hovering with its louvres open, in fast
## flight from outside, and from its nose camera with the flight HUD.
##     xvfb-run -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 -s tools/shot.gd -- xq92
## XQ92_FILE picks another build file (default saves/XQ-92.json); XQ92_PAD=1
## takes the pad pictures only; XQ92_ONLY=name,name takes only those.

const SaveManager = preload("res://scripts/save_manager.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Combat = preload("res://scripts/combat.gd")
const Origin = preload("res://scripts/origin.gd")
const FlightHud = preload("res://scripts/flight_hud.gd")

## [name, seconds after spawning, camera offset from the body's middle in
## metres (x toward the nose, y up, z to its right) or "cockpit", the point
## it looks at (the same way), HUD on, what the drone is doing]
const VIEWS := [
	["xq92_pad", 2.0, Vector3(11.0, 3.0, -9.0), Vector3(0.5, 0.0, 0.0), false, "pad"],
	["xq92_pad_above", 2.5, Vector3(-8.0, 10.0, 7.0), Vector3(0.5, 0.0, 0.0), false, "pad"],
	["xq92_pad_low", 3.0, Vector3(6.0, 0.4, -6.5), Vector3(0.0, 0.6, 0.0), false, "pad"],
	["xq92_pad_rear", 3.5, Vector3(-11.0, 2.5, 5.0), Vector3(0.0, 0.5, 0.0), false, "pad"],
	["xq92_seat_check", 3.8, Vector3(-6.5, 3.0, -2.5), Vector3(-3.5, 0.5, 0.0), false, "pad"],
	["xq92_hover", 11.0, Vector3(8.0, 4.0, -12.0), Vector3(0.0, 0.0, 0.0), false, "hover"],
	["xq92_hover_top", 11.6, Vector3(-3.0, 9.0, -6.0), Vector3(0.0, 0.0, 0.0), false, "hover"],
	["xq92_fly", 20.0, Vector3(4.0, 2.0, -16.0), Vector3(1.0, 0.0, 0.0), false, "fly"],
	["xq92_fly_above", 20.6, Vector3(-10.0, 8.0, 7.0), Vector3(1.0, 0.0, 0.0), false, "fly"],
	["xq92_hud", 22.0, "cockpit", Vector3.ZERO, true, "fly"],
	["xq92_third", 23.0, "third", Vector3.ZERO, true, "fly"],
]
const HOVER_AT := 4.0
const FLY_AT := 14.0
const HEIGHT := 900.0
const SPEED := 260.0

var view := 0
var start := -1
var camera: Camera3D = null
var placed := ""


## The HUDs a pilot sees (the flight HUD, lock boxes, warnings), not the
## build tools' help and panels.
func _hud(main: Node, on: bool) -> void:
	for child in main.get_children():
		if child is CanvasLayer:
			var flying := ["FlightHud", "TargetingHud", "ThreatHud"].has(str(child.name))
			(child as CanvasLayer).visible = on and flying


func _place(main: Node, spawner: Node, body: RigidBody3D, height: float, speed: float) -> void:
	var pivot := body.global_position
	var forward := body.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized()
	var start_map := Origin.to_map(pivot)
	var ground := float(main.get_node("Terrain").height_at(start_map.x, start_map.z))
	var target := Origin.to_world(Vector3(start_map.x, ground + height, start_map.z))
	var nose := body.global_transform.basis.z
	var level := Basis(nose.cross(Vector3.UP).normalized(), -asin(clampf(nose.y, -1.0, 1.0)))
	spawner.teleport(Transform3D(level, target) * Transform3D(Basis.IDENTITY, -pivot))
	for item in spawner.all_bodies():
		var rb := item as RigidBody3D
		var spin := rb.angular_velocity
		rb.linear_velocity = forward * speed
		rb.angular_velocity = level * spin if rb != body else Vector3.ZERO
	var here := Origin.to_map(body.global_position)
	var right := forward.cross(Vector3.UP)
	main.get_node("Blimps").add_blimp("blimp", here + forward * 3200.0 + right * 110.0 + Vector3(0, 25, 0),
			atan2(forward.x, -forward.z))


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var grid: Node3D = main.get_node("BuildGrid")
	var spawner: Node = main.get_node("Spawner")
	var player: Node = main.get_node("Player")
	var pad_only := OS.get_environment("XQ92_PAD") != ""
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Daylight").set_mode("cycle")
		main.get_node("Daylight").set_time(0.36)
		player.damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		Traffic.enabled = false
		Combat.aim_at_middle = true
		load("res://scripts/enemy_fire.gd").enabled = false
		main.get_node("EnemyJets")._waiting = 1.0e9
		main.get_node("EnemyJets").clear()
		Engine.max_physics_steps_per_frame = 120
		return false
	if frame == 6:
		var layers := []
		for child in main.get_children():
			if child is CanvasLayer:
				layers.append(str(child.name))
		print("SHOT: layers ", layers)
	if frame == 7:
		var path := OS.get_environment("XQ92_FILE")
		if path == "":
			path = ProjectSettings.globalize_path("res://saves/XQ-92.json")
		DirAccess.copy_absolute(path, SaveManager.path_for("_xq92_shot"))
		print("SHOT: loaded ", SaveManager.load_build(grid, "_xq92_shot"))
		DirAccess.remove_absolute(SaveManager.path_for("_xq92_shot"))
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
	var only := OS.get_environment("XQ92_ONLY")
	while view < VIEWS.size() and only != "" and not only.split(",").has(str(VIEWS[view][0])):
		view += 1
	if view >= VIEWS.size() or (pad_only and str(VIEWS[view][5]) != "pad"):
		Gamepad.fake = {}
		return true
	var t := float(Engine.get_physics_frames() - start) / 240.0
	var spec: Array = VIEWS[view]
	Engine.max_physics_steps_per_frame = 2 if t > float(spec[1]) - 0.3 else 120
	var body: RigidBody3D = spawner.heaviest_body()
	if t >= HOVER_AT and placed == "":
		placed = "hover"
		_place(main, spawner, body, 40.0, 0.0)
	if t >= FLY_AT and placed == "hover":
		placed = "fly"
		_place(main, spawner, body, HEIGHT, SPEED)
	var fake := {}
	var basis := body.global_transform.basis.orthonormalized()
	var nose := basis.z
	var roll := rad_to_deg(atan2(basis.x.y, basis.y.y))
	if placed == "hover":
		# Hold RB a moment to start the hover, then let go: it holds.
		if t < HOVER_AT + 0.4:
			fake["RB / R1"] = 1.0
	elif placed == "fly":
		fake["RT / R2 trigger"] = 0.6
		fake["Left stick Y (up +)"] = clampf(-body.linear_velocity.y * 0.05, -1.0, 1.0)
		fake["Left stick X (right +)"] = clampf(-roll * 0.03, -1.0, 1.0)
	Gamepad.fake = fake
	if spec[2] is String:
		player.zoom = 0.0 if spec[2] == "cockpit" else 8.0
		player.yaw = 0.0
		player.pitch = 0.0 if spec[2] == "cockpit" else -0.25
		_hud(main, true)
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
