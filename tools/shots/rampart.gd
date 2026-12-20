extends RefCounted
## Pictures of the Rampart (tools/make_rampart.py) on the Wild Horse Island
## runway: as a car, standing up, standing, and firing.
##     xvfb-run -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 -s tools/shot.gd -- rampart
## (drawn on Medium; SHOT_PRESET=low, high or ultra for another preset)
## Writes /tmp/shots/rampart_*.png.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Combat = preload("res://scripts/combat.gd")
const Settings = preload("res://scripts/settings.gd")

const RUNWAY_MID := Vector3(-303.0, 0.0, 781.0)
const RUNWAY_DIR := Vector3(-0.0872, 0.0, 0.9962)

## [name, seconds after the last shot, camera offset (x along the way it
## faces, y up, z to its right), the point it looks at (the same way), what
## to press for it: a control, or ""]
const VIEWS := [
	["rampart_car", 3.0, Vector3(30.0, 9.0, -26.0), Vector3(0.0, 3.0, 0.0), ""],
	["rampart_car_rear", 1.0, Vector3(-34.0, 8.0, 22.0), Vector3(0.0, 3.0, 0.0), ""],
	["rampart_changing", 7.0, Vector3(40.0, 12.0, -42.0), Vector3(0.0, 8.0, 0.0), "Y / Triangle"],
	["rampart_standing", 12.0, Vector3(46.0, 14.0, -40.0), Vector3(0.0, 14.0, 0.0), ""],
	["rampart_back", 1.0, Vector3(-40.0, 22.0, 30.0), Vector3(0.0, 16.0, 0.0), ""],
	["rampart_aa", 1.6, Vector3(52.0, 10.0, -48.0), Vector3(0.0, 30.0, 0.0), "D-pad up"],
	["rampart_chest", 3.0, Vector3(30.0, 10.0, -60.0), Vector3(40.0, 12.0, 0.0), "D-pad down"],
	["rampart_smoke", 2.0, Vector3(56.0, 14.0, -50.0), Vector3(0.0, 14.0, 0.0), "B / Circle"],
]

var view := 0
var clock := 0.0
var last := 0.0
var pressed := false
var camera: Camera3D = null
var chassis: RigidBody3D = null
var nose := Vector3.ZERO
var right := Vector3.ZERO
var ground := Vector3.ZERO


func _hud(main: Node, on: bool) -> void:
	for child in main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = on


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var grid: Node3D = main.get_node("BuildGrid")
	var spawner: Node = main.get_node("Spawner")
	if frame == 5:
		main.get_node("Menus").start_game()
		# Software drawing is slow: Medium by default (SHOT_PRESET for another).
		var values := Settings.load_settings()
		Settings.use_preset(values, OS.get_environment("SHOT_PRESET") if OS.get_environment("SHOT_PRESET") != "" else "medium")
		Settings.apply(values, main.get_node("Terrain").forest)
		main.get_node("Weather").set_mode("clear")
		main.get_node("Daylight").set_mode("cycle")
		main.get_node("Daylight").set_time(0.2)
		main.get_node("Player").damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		Traffic.enabled = false
		Combat.aim_at_middle = true
		return false
	if frame == 7:
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/Rampart.json"), SaveManager.path_for("_rampart_shot"))
		print("SHOT: loaded ", SaveManager.load_build(grid, "_rampart_shot"))
		DirAccess.remove_absolute(SaveManager.path_for("_rampart_shot"))
		main.get_node("BuildController").toggle_spawn()
		main.get_node("BuildController").sit_in(spawner)
		chassis = spawner.heaviest_body()
		_teleport(main, spawner)
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.fov = 55.0
		camera.far = 20000.0
		main.add_child(camera)
		return false
	if frame < 12:
		return false
	_hud(main, false)
	clock = float(Engine.get_physics_frames()) / 240.0
	if view >= VIEWS.size():
		return true
	var spec: Array = VIEWS[view]
	var control: String = spec[4]
	if control != "" and not pressed:
		Gamepad.fake = {control: 1.0}
		pressed = true
		last = clock
	elif clock - last > 0.15:
		Gamepad.fake = {}
	# The camera goes where the build stands, on the ground's level.
	var middle := Origin.to_world(ground) if not is_instance_valid(chassis) else \
			Vector3(chassis.global_position.x, Origin.to_world(ground).y, chassis.global_position.z)
	var offset: Vector3 = spec[2]
	var look: Vector3 = spec[3]
	camera.make_current()
	camera.look_at_from_position(middle + nose * offset.x + Vector3.UP * offset.y + right * offset.z,
			middle + nose * look.x + Vector3.UP * look.y + right * look.z, Vector3.UP)
	if clock - last >= float(spec[1]):
		Gamepad.fake = {}
		tree.snap(str(spec[0]))
		view += 1
		pressed = false
		last = clock
	return false


## Puts it on the north end of the runway, facing down it.
func _teleport(main: Node, spawner: Node) -> void:
	var spot := RUNWAY_MID - RUNWAY_DIR * 520.0
	var terrain: Node = main.get_node("Terrain")
	var height: float = terrain.height_at(spot.x, spot.z)
	ground = Vector3(spot.x, height, spot.z)
	nose = RUNWAY_DIR.normalized()
	right = nose.cross(Vector3.UP).normalized()
	var low := INF
	for body in spawner.all_bodies():
		low = minf(low, (body as RigidBody3D).global_position.y)
	var drop := chassis.global_position.y - low + 2.6
	var basis := Basis(nose, Vector3.UP, nose.cross(Vector3.UP).normalized())
	var now := Transform3D(chassis.global_transform.basis, chassis.global_position)
	var want := Transform3D(basis, Origin.to_world(Vector3(spot.x, height + drop, spot.z)))
	spawner.teleport(want * now.affine_inverse())
