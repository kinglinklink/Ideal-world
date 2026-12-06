extends RefCounted
## Pictures for the design document: each plane in the saves folder spawned on
## the build pad, from the front quarter and the rear quarter, in morning
## light with the interface hidden; then the build pad in build mode with the
## interface showing, the island from the air, and the full map.

const SaveManager = preload("res://scripts/save_manager.gd")

## [save name, file tag, how far the camera stands back (m)]
const PLANES := [
	["F-14 Tomcat", "f14", 42.0],
	["F-14 Tomcat Mark 2", "f14mk2", 42.0],
	["B-2 Spirit", "b2", 70.0],
	["SR-71 Blackbird", "sr71", 66.0],
	["J-27", "j27", 60.0],
]

var index := 0
var step_frame := 0      # frames into the current plane
var stage := "planes"


func _hud(main: Node, on: bool) -> void:
	for child in main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = on


func _camera(main: Node) -> Camera3D:
	var camera: Camera3D = main.get_node_or_null("ShotCamera")
	if camera == null:
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.fov = 50.0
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
		main.get_node("Daylight").set_time(0.12)
		main.get_node("Player").damage_enabled = false
		return false
	if frame < 8:
		return false
	match stage:
		"planes":
			var plane: Array = PLANES[index]
			step_frame += 1
			if step_frame == 1:
				if bool(spawner.spawned):
					controller.toggle_spawn()
			if step_frame == 3:
				print("SHOT: loading ", plane[0], " ", SaveManager.load_build(main.get_node("BuildGrid"), plane[0]))
			if step_frame == 5:
				controller.toggle_spawn()
			if step_frame >= 6:
				_hud(main, false)
				var body: RigidBody3D = spawner.heaviest_body()
				var at: Vector3 = body.global_position
				var forward: Vector3 = body.global_transform.basis.z
				forward.y = 0.0
				forward = forward.normalized()
				var right := forward.cross(Vector3.UP)
				var back: float = plane[2]
				var camera := _camera(main)
				if step_frame < 22:
					camera.look_at_from_position(at + forward * back * 0.8 + right * back * 0.55 + Vector3(0, back * 0.32, 0),
							at, Vector3.UP)
				else:
					camera.look_at_from_position(at - forward * back * 0.75 - right * back * 0.6 + Vector3(0, back * 0.18, 0),
							at, Vector3.UP)
			if step_frame == 21:
				tree.snap("doc_%s_front" % plane[1])
			if step_frame == 30:
				tree.snap("doc_%s_rear" % plane[1])
				index += 1
				step_frame = 0
				if index >= PLANES.size():
					stage = "pad"
		"pad":
			step_frame += 1
			if step_frame == 1:
				controller.toggle_spawn()   # back to building, the J-27 on the pad
			if step_frame >= 2:
				_hud(main, true)
				var player: Node3D = main.get_node("Player")
				var camera := _camera(main)
				camera.look_at_from_position(player.global_position + Vector3(-14.0, 22.0, 34.0),
						player.global_position + Vector3(10.0, 0.0, -12.0), Vector3.UP)
			if step_frame == 3:
				controller.set_tool(3)
			if step_frame == 14:
				tree.snap("doc_build_mode")
				step_frame = 0
				stage = "island"
		"island":
			step_frame += 1
			_hud(main, false)
			var player: Node3D = main.get_node("Player")
			var camera := _camera(main)
			camera.look_at_from_position(player.global_position + Vector3(900.0, 520.0, 900.0),
					player.global_position + Vector3(-300.0, -40.0, -200.0), Vector3.UP)
			if step_frame == 16:
				tree.snap("doc_island_air")
				step_frame = 0
				stage = "map"
		"map":
			step_frame += 1
			if step_frame == 1:
				_hud(main, true)
				var player_camera: Camera3D = main.get_node("ShotCamera")
				player_camera.queue_free()
				main.get_node("Hud").toggle_world_map()
			if step_frame == 10:
				tree.snap("doc_full_map")
				return true
	return false
