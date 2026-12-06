extends RefCounted
## Pictures of the B-1B Lancer: held still 300 m up with its wings spread
## (front quarter, side, top) and swept back (top, front quarter); flying at
## a ground target site with the afterburners lit and the ground radar's lock
## box on screen; and a ground target site seen up close.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")

const NAME := "B-1B Lancer"
const OFF := 64.0          # m the camera stands off
const LIFT := 300.0
const DIVE := 9.0          # degrees nose down on the run at the site

var stage := int(OS.get_environment("B1_SHOT_STAGE")) if OS.get_environment("B1_SHOT_STAGE") != "" else 0
var frames := 0


func _hud(main: Node, on: bool) -> void:
	for child in main.get_children():
		if child is CanvasLayer and child.name != "PerfOverlay":
			(child as CanvasLayer).visible = on
	var overlay: CanvasLayer = main.get_node("PerfOverlay")
	overlay.visible = false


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


func _drop_camera(main: Node) -> void:
	var shot: Node = main.get_node_or_null("ShotCamera")
	if shot != null:
		main.remove_child(shot)
		shot.free()
	var player_camera: Camera3D = main.get_node("Player").get("_camera")
	if player_camera != null:
		player_camera.make_current()


func _freeze(spawner: Node, still: bool) -> void:
	for item in spawner.all_bodies():
		var rb := item as RigidBody3D
		rb.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		rb.freeze = still
		rb.linear_velocity = Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO


func _lift(spawner: Node) -> void:
	for item in spawner.all_bodies():
		(item as RigidBody3D).global_position += Vector3(0.0, LIFT, 0.0)


## The camera round the bomber: "front" (front left quarter, a little
## above), "side" or "top".
func _look(main: Node, view: String) -> void:
	var body: RigidBody3D = main.get_node("Spawner").heaviest_body()
	var at: Vector3 = body.global_transform * body.center_of_mass
	var forward: Vector3 = body.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized()
	var left := Vector3.UP.cross(forward)
	var camera := _camera(main)
	match view:
		"front":
			camera.look_at_from_position(at + (forward * 0.75 + left * 0.55 + Vector3(0, 0.3, 0)).normalized() * OFF,
					at, Vector3.UP)
		"side":
			camera.look_at_from_position(at + (left + Vector3(0, 0.1, 0)).normalized() * OFF * 1.05, at, Vector3.UP)
		"top":
			camera.look_at_from_position(at + Vector3(0, OFF * 1.2, 0), at, forward)


func _spawn_seated(main: Node) -> void:
	var controller: Node = main.get_node("BuildController")
	var spawner: Node = main.get_node("Spawner")
	if bool(spawner.spawned):
		controller.toggle_spawn()
	controller.toggle_spawn()
	controller.sit_in(spawner)


## Puts the bomber 1.5 km above the ground, `back` m short of the ground
## target site with the most vehicles, heading for it at `speed` m/s.
func _at_the_site(main: Node, back: float, speed: float) -> void:
	var spawner: Node = main.get_node("Spawner")
	var targets: Node = main.get_node("GroundTargets")
	var terrain: Node = spawner.terrain
	var body: RigidBody3D = spawner.heaviest_body()
	var here := Origin.to_map(body.global_position)
	if targets._sites.is_empty():
		targets._add_site(here)
	var best: Dictionary = targets._sites[0]
	for site in targets._sites:
		if int(site["alive"]) > int(best["alive"]):
			best = site
	var centre: Vector2 = best["centre"]
	var from := centre - (centre - Vector2(here.x, here.z)).normalized() * back
	var dir := Vector3(centre.x - from.x, 0.0, centre.y - from.y).normalized()
	var height: float = maxf(float(terrain.height_at(from.x, from.y)), float(terrain.height_at(centre.x, centre.y))) + 1500.0
	var forward0: Vector3 = body.global_transform.basis.z
	forward0.y = 0.0
	forward0 = forward0.normalized()
	# Nosed down a little toward the site, so the lock box is in view over
	# the nose.
	var left := Vector3.UP.cross(dir).normalized()
	var turn := Basis(left, deg_to_rad(DIVE)) * Basis(Vector3.UP, forward0.signed_angle_to(dir, Vector3.UP))
	var pivot: Vector3 = body.global_position
	spawner.teleport(Transform3D(turn, Origin.to_world(Vector3(from.x, height, from.y))) * Transform3D(Basis.IDENTITY, -pivot))
	var path := (Basis(left, deg_to_rad(DIVE)) * dir).normalized()
	for item in spawner.all_bodies():
		(item as RigidBody3D).linear_velocity = path * speed
	print("SHOT: heading for site #%d (%d vehicles), %.0f m out" % [int(best["id"]), int(best["alive"]), back])


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var spawner: Node = main.get_node("Spawner")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Daylight").set_mode("cycle")
		main.get_node("Daylight").set_time(0.14)
		main.get_node("Player").damage_enabled = false
		var overlay: Node = main.get_node("PerfOverlay")
		if overlay.visible:
			overlay.toggle()
		return false
	if frame < 8:
		return false
	frames += 1
	match stage:
		0:   # spawn, seated, settle on the pad
			if frames == 1:
				print("SHOT: loading ", SaveManager.load_build(main.get_node("BuildGrid"), NAME))
			if frames == 3:
				_spawn_seated(main)
			if frames == 12:
				_lift(spawner)
				_freeze(spawner, true)
				_hud(main, false)
				_look(main, "front")
			if frames == 24:
				tree.snap("b1_front")
				_look(main, "side")
			if frames == 34:
				tree.snap("b1_side")
				_look(main, "top")
			if frames == 44:
				tree.snap("b1_top")
				stage = 1
				frames = 0
		1:   # spawn again, sweep the wings on the pad
			if frames == 1:
				_freeze(spawner, false)
				_spawn_seated(main)
				Engine.max_physics_steps_per_frame = 40
			if frames == 6:
				Gamepad.fake = {"LB / L1": 1.0}
			if frames == 8:
				Gamepad.fake = {}
			if frames == 50:
				Engine.max_physics_steps_per_frame = 8
				_lift(spawner)
				_freeze(spawner, true)
				_look(main, "top")
			if frames == 60:
				tree.snap("b1_swept_top")
				_look(main, "front")
			if frames == 70:
				tree.snap("b1_swept_front")
				stage = 2
				frames = 0
		2:   # flying at a ground target site, afterburners lit, the HUD on
			if frames == 1:
				print("SHOT: loading ", SaveManager.load_build(main.get_node("BuildGrid"), NAME))
				_freeze(spawner, false)
				_spawn_seated(main)
				Engine.max_physics_steps_per_frame = 24
			if frames == 4:
				_at_the_site(main, 8000.0, 220.0)
				_drop_camera(main)
				# The chase camera behind the bomber, a little above.
				var player: Node = main.get_node("Player")
				var fwd: Vector3 = spawner.heaviest_body().global_transform.basis.z
				player.yaw = atan2(-fwd.x, -fwd.z) + deg_to_rad(18.0)
				player.pitch = -0.22
				player.zoom = 62.0
				_hud(main, true)
				Gamepad.fake = {"RT / R2 trigger": 1.0, "LT / L2 trigger": 1.0}
			if frames == 22:
				tree.snap("b1_hud")
				Gamepad.fake = {}
				stage = 3
				frames = 0
		3:   # a ground target site up close
			if frames == 1:
				var targets: Node = main.get_node("GroundTargets")
				var list: Array = targets.ground_targets()
				if list.is_empty():
					return true
				var first: Dictionary = list[0]
				var at: Vector3 = first["position"]
				var camera := _camera(main)
				camera.look_at_from_position(at + Vector3(45.0, 22.0, 35.0), at, Vector3.UP)
				_hud(main, false)
			if frames == 12:
				tree.snap("b1_site")
				return true
	return false
