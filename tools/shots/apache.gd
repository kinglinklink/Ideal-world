extends RefCounted
## Pictures of the Apache: on the pad with its rotor turning, hovering, and
## a salvo with the guns going.
##     xvfb-run -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 -s tools/shot.gd -- apache
##     APACHE_VIEWS=apache_hover takes only that one (the others still fly, unpictured)

const SaveManager = preload("res://scripts/save_manager.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Combat = preload("res://scripts/combat.gd")

## [name, seconds after spawning, camera offset from the helicopter's middle
## in metres (x toward the nose, y up, z to its right), the point it looks at
## (the same way)]
const VIEWS := [
	["apache_pad", 9.5, Vector3(11.0, 2.5, -9.0), Vector3(0.0, 2.0, 0.0)],
	["apache_hover", 24.0, Vector3(13.0, -1.5, 11.0), Vector3(0.0, 1.5, 0.0)],
	["apache_salvo", 30.18, Vector3(-4.5, 0.6, -6.5), Vector3(45.0, -9.0, -2.0)],
]
const CLIMB := [10.0, 12.6]       # seconds RT is held for
const FIRE := 30.0                # the salvo and the guns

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
		main.get_node("Daylight").set_time(0.16)
		main.get_node("Player").damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		Traffic.enabled = false
		Combat.aim_at_middle = true
		# Drawing a frame in software is slow: let the physics catch up many
		# steps at a time between frames, or the half minute of flying here
		# takes hours.
		Engine.max_physics_steps_per_frame = 120
		return false
	if frame == 7:
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/Apache.json"), SaveManager.path_for("_apache_shot"))
		print("SHOT: loaded ", SaveManager.load_build(grid, "_apache_shot"))
		DirAccess.remove_absolute(SaveManager.path_for("_apache_shot"))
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
	# Near the firing, a frame every couple of steps again: the presses and
	# the picture land when they should.
	if t > FIRE - 1.0:
		Engine.max_physics_steps_per_frame = 2
	if int(t) != int(t - 0.5) and frame % 4 == 0:
		print("SHOT: t %.1f" % t)
	# The picture's camera is the one the aim goes through, so the nose is
	# told not to follow it (D-pad down, once); then up it goes, and fires.
	var fake := {}
	if t < 0.2:
		fake["D-pad down"] = 1.0
	if t > CLIMB[0] and t < CLIMB[1]:
		fake["RT / R2 trigger"] = 1.0
	if t > FIRE and t < FIRE + 0.15:
		fake["Y / Triangle"] = 1.0
	if t > FIRE:
		fake["A / Cross"] = 1.0
	Gamepad.fake = fake
	var spec: Array = VIEWS[view]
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
		var only := OS.get_environment("APACHE_VIEWS")
		if only == "" or str(spec[0]) in only.split(","):
			tree.snap(str(spec[0]))
		view += 1
	return false
