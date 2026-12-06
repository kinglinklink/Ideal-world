extends RefCounted
## Pictures for the design document: each plane in the saves folder spawned,
## lifted 300 m and held still in the air, photographed close from the front
## quarter, from the side, and from straight above (its planform), in morning
## light with the interface hidden.

const SaveManager = preload("res://scripts/save_manager.gd")

## [save name, file tag, how far the camera stands off (m)]
const PLANES := [
	["SR-71 Blackbird", "sr71b", 58.0],
	["J-27", "j27b", 42.0],
]
const OLD_PLANES := [
	["F-14 Tomcat", "f14", 30.0],
	["F-14 Tomcat Mark 2", "f14mk2", 30.0],
	["B-2 Spirit", "b2", 62.0],
	["SR-71 Blackbird", "sr71", 44.0],
	["J-27", "j27", 34.0],
]
const LIFT := 300.0

var index := 0
var step_frame := 0      # frames into the current plane


func _hud(main: Node, on: bool) -> void:
	for child in main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = on


func _camera(main: Node) -> Camera3D:
	var camera: Camera3D = main.get_node_or_null("ShotCamera")
	if camera == null:
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.fov = 45.0
		camera.far = 20000.0
		main.add_child(camera)
	camera.make_current()
	return camera


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var spawner: Node = main.get_node("Spawner")
	var controller: Node = main.get_node("BuildController")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Daylight").set_mode("cycle")
		main.get_node("Daylight").set_time(0.14)
		main.get_node("Player").damage_enabled = false
		return false
	if frame < 8:
		return false
	var plane: Array = PLANES[index]
	step_frame += 1
	if step_frame == 1 and bool(spawner.spawned):
		controller.toggle_spawn()
	if step_frame == 3:
		print("SHOT: loading ", plane[0], " ", SaveManager.load_build(main.get_node("BuildGrid"), plane[0]))
	if step_frame == 5:
		controller.toggle_spawn()
	if step_frame == 10:
		for item in spawner.all_bodies():
			var rb := item as RigidBody3D
			rb.global_position += Vector3(0.0, LIFT, 0.0)
	if step_frame >= 10:
		# Held still in the air for the picture.
		for item in spawner.all_bodies():
			var rb := item as RigidBody3D
			rb.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
			rb.freeze = true
			rb.linear_velocity = Vector3.ZERO
			rb.angular_velocity = Vector3.ZERO
	if step_frame >= 11:
		_hud(main, false)
		var body: RigidBody3D = spawner.heaviest_body()
		var at: Vector3 = body.global_position
		var forward: Vector3 = body.global_transform.basis.z
		forward.y = 0.0
		forward = forward.normalized()
		var right := forward.cross(Vector3.UP)
		var off: float = plane[2]
		var camera := _camera(main)
		if step_frame < 24:
			camera.look_at_from_position(at + (forward * 0.78 + right * 0.52 + Vector3(0, 0.26, 0)).normalized() * off,
					at, Vector3.UP)
		elif step_frame < 34:
			camera.look_at_from_position(at + (right + Vector3(0, 0.12, 0)).normalized() * off * 1.08, at, Vector3.UP)
		else:
			camera.look_at_from_position(at + Vector3(0, off * 1.12, 0), at, forward)
	if step_frame == 23:
		tree.snap("air_%s_front" % plane[1])
	if step_frame == 33:
		tree.snap("air_%s_side" % plane[1])
	if step_frame == 43:
		tree.snap("air_%s_top" % plane[1])
		index += 1
		step_frame = 0
		if index >= PLANES.size():
			return true
	return false
