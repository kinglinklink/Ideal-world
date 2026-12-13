extends RefCounted
## The F-35's pilot ejects over Flathead Lake and hangs under the parachute,
## the jet flying on without a canopy (Build 49).

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")

var opened := -1


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var player: Node = main.get_node("Player")
	var spawner: Node = main.get_node("Spawner")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
	if frame == 8:
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/F-35 Lightning II.json"), SaveManager.path_for("_eject_shot"))
		SaveManager.load_build(main.get_node("BuildGrid"), "_eject_shot")
		DirAccess.remove_absolute(SaveManager.path_for("_eject_shot"))
		player.damage_enabled = false
	if frame == 12:
		main.get_node("BuildController").toggle_spawn()
	if frame == 16:
		print("SHOT: seated ", main.get_node("BuildController").sit_in(spawner))
		var body: RigidBody3D = spawner.heaviest_body()
		var map_at := Origin.to_map(body.global_position)
		var ground := float(main.get_node("Terrain").height_at(map_at.x, map_at.z))
		var dir := Vector3(body.global_transform.basis.z.x, 0.0, body.global_transform.basis.z.z).normalized()
		var now := Transform3D(body.global_transform.basis, body.global_position)
		var want := Transform3D(Basis(Vector3.UP.cross(dir).normalized(), Vector3.UP, dir),
				Origin.to_world(Vector3(map_at.x, ground + 250.0, map_at.z)))
		spawner.teleport(want * now.affine_inverse())
		for item in spawner.all_bodies():
			(item as RigidBody3D).linear_velocity = dir * 90.0
			(item as RigidBody3D).angular_velocity = Vector3.ZERO
		spawner._speed_history.clear()
	if frame == 30:
		print("SHOT: ejected ", main.get_node("BuildController").eject())
		player.zoom = 9.0
	if frame > 30 and opened < 0 and bool(player.parachute):
		opened = frame
	if opened > 0 and frame == opened + 90:
		tree.snap("eject_chute")
		return true
	if frame % 60 == 0:
		print("SHOT: f%d chute %s vy %.1f" % [frame, str(player.parachute), player.velocity.y])
	return frame > 900
