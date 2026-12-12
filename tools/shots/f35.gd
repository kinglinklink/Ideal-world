extends RefCounted
## Pictures of a build file on the pad, in build mode, from all round: for
## checking a new plane's looks while making it.
##     F35_FILE=/tmp/f35.json F35_TAG=f35 xvfb-run -s "-screen 0 1280x720x24" godot --path . \
##         --rendering-driver opengl3 -s tools/shot.gd -- f35
## F35_CENTRE: the build's middle in cells as "x,y,z" (default 256,30,140);
## F35_BACK: how far the camera stands back, m (default 80); F35_SPAWN=1
## spawns it first (on its wheels, if it has them).

const SaveManager = preload("res://scripts/save_manager.gd")

## [name, camera offset as shares of F35_BACK (x left, y up, z forward)]
const VIEWS := [
	["front_quarter", Vector3(0.55, 0.32, 0.8)],
	["rear_quarter", Vector3(-0.6, 0.22, -0.75)],
	["side", Vector3(1.0, 0.06, 0.0)],
	["top", Vector3(0.0, 1.15, 0.001)],
	["front", Vector3(0.0, 0.1, 1.0)],
	["below", Vector3(0.45, -0.3, 0.55)],
	["rear", Vector3(0.0, 0.18, -1.0)],
]

var view := 0
var step_frame := 0
var tag := "f35"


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
		main.get_node("Daylight").set_time(0.14)
		main.get_node("Player").damage_enabled = false
		tag = OS.get_environment("F35_TAG") if OS.get_environment("F35_TAG") != "" else "f35"
		return false
	if frame == 7:
		var file := OS.get_environment("F35_FILE") if OS.get_environment("F35_FILE") != "" else "/tmp/f35.json"
		DirAccess.copy_absolute(file, SaveManager.path_for("_f35_shot"))
		print("SHOT: loaded ", SaveManager.load_build(grid, "_f35_shot"))
		DirAccess.remove_absolute(SaveManager.path_for("_f35_shot"))
		if OS.get_environment("F35_SPAWN") != "":
			main.get_node("BuildController").toggle_spawn()
		return false
	if frame < 12:
		return false
	_hud(main, false)
	var centre_cells := Vector3(256, 30, 140)
	var text := OS.get_environment("F35_CENTRE")
	if text != "":
		var bits := text.split(",")
		centre_cells = Vector3(float(bits[0]), float(bits[1]), float(bits[2]))
	var at: Vector3 = grid.global_transform * (centre_cells * 0.25)
	var basis := grid.global_transform.basis
	if OS.get_environment("F35_SPAWN") != "" and spawner.heaviest_body() != null:
		var body: RigidBody3D = spawner.heaviest_body()
		at = body.global_position
		basis = body.global_transform.basis
	var back := float(OS.get_environment("F35_BACK")) if OS.get_environment("F35_BACK") != "" else 80.0
	var only := OS.get_environment("F35_VIEWS")
	while only != "" and view < VIEWS.size() and not (VIEWS[view][0] in only.split(",")):
		view += 1
	if view >= VIEWS.size():
		return true
	var offset: Vector3 = VIEWS[view][1]
	var camera: Camera3D = main.get_node_or_null("ShotCamera")
	if camera == null:
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.fov = 45.0
		camera.far = 4000.0
		main.add_child(camera)
	camera.make_current()
	var from: Vector3 = at + basis * (offset * back)
	var up := Vector3.UP if absf(offset.normalized().y) < 0.95 else basis.z
	camera.look_at_from_position(from, at, up)
	step_frame += 1
	if step_frame == 10:
		tree.snap("%s_%s" % [tag, VIEWS[view][0]])
		view += 1
		step_frame = 0
	return false
