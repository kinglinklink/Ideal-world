extends RefCounted
## Build 57: the player character's new look, from the front, the side, the
## back and three-quarters, a close-up of the face, and mid-stride, on the
## grass near the hangar at midday, and sitting as in a seat.

const Origin = preload("res://scripts/origin.gd")

## [name, angle round the figure (0 in front), distance, height of the camera, height it looks at, pose]
const VIEWS := [
	["front", 0.0, 3.4, 1.0, 0.8, "stand"],
	["three_quarter", 0.7, 3.4, 1.1, 0.8, "stand"],
	["side", 1.5708, 3.4, 1.0, 0.8, "stand"],
	["back", 3.1416, 3.4, 1.1, 0.8, "stand"],
	["face", 0.35, 0.95, 1.42, 1.38, "stand"],
	["stride", 0.9, 3.6, 1.0, 0.75, "walk"],
	["seated", 0.6, 3.0, 0.9, 0.55, "sit"],
]

var index := 0
var started := 40


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var player: Node = main.get_node("Player")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 20:
		var terrain: Node = main.get_node("Terrain")
		var x := -520.0
		var z := 900.0
		main._controller.respawn(Origin.to_world(Vector3(x, terrain.height_at(x, z) + 0.05, z)), 0.0)
		var panel: Node = main.get_node("Menus").settings_panel
		panel.values["sky"] = "day"
		panel.call("_commit")
		var camera := Camera3D.new()
		camera.name = "ShotCamera"
		camera.far = 30000.0
		camera.fov = 40.0
		main.add_child(camera)
		for layer in main.find_children("*", "CanvasLayer", true, false):
			(layer as CanvasLayer).visible = false
	if frame == 30:
		player.set_physics_process(false)
		player.set_process(false)   # hold the pose each view sets
		player.set("zoom", 6.0)
	if frame < 31:
		return false
	var only := OS.get_environment("CHARACTER_VIEWS")   # e.g. "front,face" to take just those
	while index < VIEWS.size() and only != "" and not (str(VIEWS[index][0]) in only.split(",")):
		index += 1
	if index >= VIEWS.size():
		return true
	var view: Array = VIEWS[index]
	var model: Node3D = player.get_node("Model")
	model.visible = true
	if str(view[5]) == "walk":
		player.call("_pose", 0.55, -0.5, -0.1, -0.7, -0.45, 0.4, 0.35, 0.45, -0.08, 0.93)
	elif str(view[5]) == "sit":
		player.call("_pose", 1.45, 1.45, -1.45, -1.45, 0.45, 0.45, 0.7, 0.7, 0.0, 0.95)   # as in a seat
	else:
		player.call("_pose", 0.0, 0.0, -0.05, -0.05, 0.05, -0.05, 0.2, 0.2, 0.0, 0.95)
	var camera: Camera3D = main.get_node("ShotCamera")
	camera.make_current()
	var feet := model.global_position
	var facing := -model.global_transform.basis.z.normalized()
	var round := facing.rotated(Vector3.UP, float(view[1]))
	var scale := model.scale.y
	var eye := feet + round * float(view[2]) + Vector3.UP * float(view[3]) * scale / 0.85
	camera.look_at_from_position(eye, feet + Vector3.UP * float(view[4]) * scale / 0.85, Vector3.UP)
	if frame == started + 30:
		tree.snap("character_%s" % view[0])
		index += 1
		started = frame + 2
	return false
