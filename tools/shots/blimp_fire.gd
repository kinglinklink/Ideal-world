extends RefCounted
## An airship close up, then shot down and coming down in flames.

const Origin = preload("res://scripts/origin.gd")

var blast_at := -1
var id := -1


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var blimps: Node = main.get_node("Blimps")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		blimps.clear()
		blimps._waiting = 1.0e9
		var player: Node3D = main.get_node("Player")
		var here := Origin.to_map(player.global_position)
		id = blimps.add_blimp("airship", here + Vector3(0.0, 160.0, -260.0), PI * 0.5)
		var camera := Camera3D.new()
		camera.name = "ShotCamera"
		main.add_child(camera)
		camera.make_current()
	if frame > 8 and blast_at < 0:
		var target: Dictionary = blimps.air_target(id)
		var at: Vector3 = target["position"]
		var camera: Camera3D = main.get_node("ShotCamera")
		camera.look_at_from_position(at + Vector3(-40.0, -30.0, 190.0), at, Vector3.UP)
	if frame == 14:
		tree.snap("blimp_airship")
		var target: Dictionary = blimps.air_target(id)
		blimps.blast(target["position"] + Vector3(0, 20, 0), 40.0, 40000.0)
		blast_at = Engine.get_physics_frames()
	if blast_at >= 0:
		for item in blimps._blimps:
			if int(item["id"]) == id:
				var body: Node3D = item["body"]
				var camera: Camera3D = main.get_node("ShotCamera")
				camera.look_at_from_position(body.global_position + Vector3(-40.0, -10.0, 190.0), body.global_position, Vector3.UP)
		if Engine.get_physics_frames() - blast_at > 240 * 3:
			tree.snap("blimp_falling")
			return true
	return false
