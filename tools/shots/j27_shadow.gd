extends RefCounted
## The J-27 spawned on the pad, seen from behind and above as the chase
## camera would, for checking the sun's shadows.

const SaveManager = preload("res://scripts/save_manager.gd")


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var spawner: Node = main.get_node("Spawner")
	if frame == 5:
		main.get_node("Menus").start_game()
		var daylight: Node = main.get_node("Daylight")
		daylight.set_mode("day")
	if frame == 8:
		SaveManager.load_build(main.get_node("BuildGrid"), "J-27")
		main.get_node("BuildController").toggle_spawn()
		var camera := Camera3D.new()
		camera.name = "ShotCamera"
		main.add_child(camera)
		camera.make_current()
	if frame > 8:
		var body: RigidBody3D = spawner.heaviest_body()
		var camera: Camera3D = main.get_node("ShotCamera")
		var at := body.global_position
		var back: Vector3 = -body.global_transform.basis.z
		camera.look_at_from_position(at + back * 34.0 + Vector3(12.0, 14.0, 0.0), at, Vector3.UP)
	if frame == 40:
		tree.snap("j27_shadow_" + OS.get_environment("SHOT_TAG"))
		return true
	return false
