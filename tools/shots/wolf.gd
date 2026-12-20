extends RefCounted
## Pictures of the Wolf: standing on the pad, trotting, and a salvo with
## the guns going.
##     xvfb-run -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 -s tools/shot.gd -- wolf
##     WOLF_VIEWS=wolf_trot takes only that one (the others still run, unpictured)

const SaveManager = preload("res://scripts/save_manager.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Combat = preload("res://scripts/combat.gd")

## [name, seconds after spawning, camera offset from the body's middle in
## metres (x toward the snout, y up, z to its right), the point it looks at
## (the same way)]
const VIEWS := [
	["wolf_stand", 4.0, Vector3(10.0, 0.5, -9.0), Vector3(0.0, -0.3, 0.0)],
	["wolf_trot", 10.3, Vector3(2.0, -0.8, -13.0), Vector3(0.5, -0.6, 0.0)],
	["wolf_salvo", 16.25, Vector3(-9.0, 2.2, -6.0), Vector3(30.0, -3.0, 0.0)],
]
const WALK := [5.0, 12.0]         # seconds the stick is held forward for
const FIRE := 16.0                # the salvo and the guns

var view := 0
var start := -1
var camera: Camera3D = null


func _hud(main: Node, on: bool) -> void:
	for child in main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = on


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var grid: Node3D = main.get_node("BuildGrid")
	var spawner: Node = main.get_node("Spawner")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Daylight").set_mode("cycle")
		main.get_node("Daylight").set_time(0.30)
		main.get_node("Player").damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		Traffic.enabled = false
		Combat.aim_at_middle = true
		# Drawing a frame in software is slow: let the physics run many
		# steps at a time between frames.
		Engine.max_physics_steps_per_frame = 120
		return false
	if frame == 7:
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/Wolf.json"), SaveManager.path_for("_wolf_shot"))
		print("SHOT: loaded ", SaveManager.load_build(grid, "_wolf_shot"))
		DirAccess.remove_absolute(SaveManager.path_for("_wolf_shot"))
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
	_hud(main, false)
	if view >= VIEWS.size():
		Gamepad.fake = {}
		return true
	var t := float(Engine.get_physics_frames() - start) / 240.0
	# Near each picture, a frame every couple of steps: the presses and the
	# picture land when they should.
	var spec: Array = VIEWS[view]
	if t > float(spec[1]) - 0.3:
		Engine.max_physics_steps_per_frame = 2
	else:
		Engine.max_physics_steps_per_frame = 120
	if int(t) != int(t - 0.5) and frame % 4 == 0:
		print("SHOT: t %.1f" % t)
	var fake := {}
	if t > WALK[0] and t < WALK[1]:
		fake["Left stick Y (up +)"] = 1.0
	if t > FIRE and t < FIRE + 0.15:
		fake["Y / Triangle"] = 1.0
	if t > FIRE:
		fake["A / Cross"] = 1.0
	Gamepad.fake = fake
	var chassis: RigidBody3D = spawner.heaviest_body()
	var frame_basis := chassis.global_transform.basis.orthonormalized()
	var up := Vector3.UP
	var right := frame_basis.x.cross(up).normalized()
	var nose := up.cross(right).normalized()
	var middle := chassis.global_position
	var eye_offset: Vector3 = spec[2]
	var aim_offset: Vector3 = spec[3]
	var eye := middle + nose * eye_offset.x + up * eye_offset.y + right * eye_offset.z
	var aim := middle + nose * aim_offset.x + up * aim_offset.y + right * aim_offset.z
	camera.make_current()
	camera.look_at_from_position(eye, aim, Vector3.UP)
	if t >= float(spec[1]):
		var only := OS.get_environment("WOLF_VIEWS")
		if only == "" or str(spec[0]) in only.split(","):
			tree.snap(str(spec[0]))
		view += 1
	return false
