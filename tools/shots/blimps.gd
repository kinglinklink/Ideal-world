extends RefCounted
## The J-27 at 400 m with blimps ahead: the lock box, a blimp close up, the
## missiles homing, and one coming down in flames.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")

var start := -1
var fired := -1
var saved_camera: Camera3D = null
var stage := 0


func _t() -> float:
	return float(Engine.get_physics_frames() - start) / 240.0


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var spawner: Node = main.get_node("Spawner")
	var blimps: Node = main.get_node("Blimps")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		print("SHOT: loaded ", SaveManager.load_build(main.get_node("BuildGrid"), "J-27"))
		main.get_node("BuildController").toggle_spawn()
		main.get_node("BuildController").sit_in(spawner)
		main.get_node("Player").damage_enabled = false
	if frame == 12:
		var body: RigidBody3D = spawner.heaviest_body()
		var forward: Vector3 = body.global_transform.basis.z
		for item in spawner.all_bodies():
			var rb := item as RigidBody3D
			rb.global_position += Vector3(0, 400, 0)
			rb.linear_velocity = forward * 150.0
		start = Engine.get_physics_frames()
	if frame == 14:
		var body: RigidBody3D = spawner.heaviest_body()
		blimps.clear()
		blimps._waiting = 1.0e9
		var forward: Vector3 = body.global_transform.basis.z
		forward.y = 0.0
		forward = forward.normalized()
		var right := forward.cross(Vector3.UP)
		var here := Origin.to_map(body.global_position)
		var spots := [[1100.0, -120.0, 40.0, "small"], [1500.0, 160.0, -10.0, "blimp"], [2200.0, -300.0, 90.0, "airship"],
				[2600.0, 420.0, 20.0, "blimp"]]
		for spot in spots:
			var at: Vector3 = here + forward * float(spot[0]) + right * float(spot[1]) + Vector3(0, float(spot[2]), 0)
			blimps.add_blimp(str(spot[3]), at, atan2(right.x, -right.z))
	if start < 0:
		return false
	var t := _t()
	var body: RigidBody3D = spawner.heaviest_body()
	if fired < 0 or t < 3.0:
		Gamepad.fake = {"RT / R2 trigger": 0.45}
	match stage:
		0:
			if t >= 1.5:
				tree.snap("blimps_lock")
				stage = 1
		1:
			# A blimp close up, from the side.
			saved_camera = main.get_viewport().get_camera_3d()
			var camera := Camera3D.new()
			camera.name = "ShotCamera"
			main.add_child(camera)
			camera.make_current()
			var target: Dictionary = blimps.air_targets()[2]
			var at: Vector3 = target["position"]
			var axis: Vector3 = target["axis"]
			var side := axis.cross(Vector3.UP).normalized()
			camera.look_at_from_position(at + side * 150.0 + axis * 60.0 + Vector3(0, 25, 0), at, Vector3.UP)
			stage = 2
		2:
			if t >= 1.7:
				tree.snap("blimps_close")
				main.get_node("ShotCamera").queue_free()
				saved_camera.make_current()
				stage = 3
		3:
			if t >= 2.0:
				Gamepad.fake = {"RT / R2 trigger": 0.45, "RB / R1": 1.0}
				fired = Engine.get_physics_frames()
				stage = 4
		4:
			if t >= 2.1:
				Gamepad.fake = {"RT / R2 trigger": 0.45}
			if t >= 3.6:
				tree.snap("blimps_homing")
				if OS.get_environment("SHOT_SHORT") != "":
					return true
				stage = 5
		5:
			# The first one down: follow it a moment in flames.
			for item in blimps._blimps:
				if bool(item["falling"]) and float(item["fall_time"]) > 2.5:
					var camera := Camera3D.new()
					camera.name = "ShotCamera"
					main.add_child(camera)
					camera.make_current()
					var at: Vector3 = (item["body"] as Node3D).global_position
					var axis: Vector3 = -(item["body"] as Node3D).global_transform.basis.z
					var side := axis.cross(Vector3.UP).normalized()
					camera.look_at_from_position(at + side * 120.0 + Vector3(0, 10, 0), at, Vector3.UP)
					stage = 6
					break
			if t > 20.0:
				print("SHOT: nothing came down")
				return true
		6:
			stage = 7
		7:
			tree.snap("blimps_burning")
			return true
	return false
