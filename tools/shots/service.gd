extends RefCounted
## The Heavy Tank on Polson airport's service pad, counting down (Build 51).

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")

var eye: Camera3D = null
var pad := 0
var lift := 0.0


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var spawner: Node = main.get_node("Spawner")
	var service: Node = main.get_node("ServicePads")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Player").damage_enabled = false
	if frame == 8:
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/Heavy Tank.json"), SaveManager.path_for("_service_shot"))
		SaveManager.load_build(main.get_node("BuildGrid"), "_service_shot")
		DirAccess.remove_absolute(SaveManager.path_for("_service_shot"))
	if frame == 12:
		main.get_node("BuildController").toggle_spawn()
	if frame == 40:
		for index in service.pads.size():
			if str(service.pads[index]["name"]) == "Polson airport service":
				pad = index
		var body: RigidBody3D = spawner.heaviest_body()
		var here := Origin.to_map(body.global_position)
		var ground: float = main.get_node("Terrain").height_at(here.x, here.z)
		lift = here.y - ground
		var at: Vector3 = Origin.to_world(service.pads[pad]["at"])
		spawner.set_parked(true)
		spawner.teleport(Transform3D(Basis.IDENTITY, at + Vector3.UP * (lift + 0.4) - body.global_position))
		main.get_node("BuildController").sit_in(spawner)
	if frame == 160:
		spawner.set_parked(false)
	if frame >= 40:
		var at: Vector3 = Origin.to_world(service.pads[pad]["at"])
		if eye == null:
			eye = Camera3D.new()
			eye.far = 20000.0
			main.add_child(eye)
		eye.global_position = at + Vector3(38.0, 20.0, 42.0)
		eye.look_at(at + Vector3(0.0, 4.0, 0.0), Vector3.UP)
		eye.current = true
	if frame == 300:
		tree.snap("service_pad")
		return true
	return false
