extends RefCounted
## Pictures of the enemies: a MiG-29 and an Su-47 up close (held still), a
## dogfight seen from behind the J-27 with the warnings on the screen (a jet
## marked ahead, a missile coming, the gun sight), and a SAM going up from a
## ground site.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const EnemyJets = preload("res://scripts/enemy_jets.gd")
const EnemyFire = preload("res://scripts/enemy_fire.gd")

var stage := 0
var frames := 0
var site_spot := Vector2.ZERO


func _hud(main: Node, on: bool) -> void:
	for child in main.get_children():
		if child is CanvasLayer and child.name != "PerfOverlay":
			(child as CanvasLayer).visible = on
	(main.get_node("PerfOverlay") as CanvasLayer).visible = false


func _camera(main: Node) -> Camera3D:
	var camera: Camera3D = main.get_node_or_null("ShotCamera")
	if camera == null:
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.fov = 40.0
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


## One jet of `kind` held still at map point `at`, flying north, banked a
## little, with the afterburners lit.
func _pose(main: Node, kind: String, at: Vector3) -> Dictionary:
	var jets: Node = main.get_node("EnemyJets")
	jets.clear()
	jets.add_flight(at, 0.0, 1, false, kind)
	var jet: Dictionary = jets.jets()[0]
	jet["velocity"] = Vector3(0.0, 0.0, -230.0)
	jet["up"] = Vector3(0.0, 1.0, 0.0).rotated(Vector3(0.0, 0.0, -1.0), deg_to_rad(-12.0))
	jet["throttle"] = 1.0
	jet["load"] = 1.0
	jets._place(jet)
	jets.set_physics_process(false)
	return jet


func _look_at_jet(main: Node, jet: Dictionary, offset: Vector3) -> void:
	var at := Origin.to_world(jet["at"])
	_camera(main).look_at_from_position(at + offset, at, Vector3.UP)


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var spawner: Node = main.get_node("Spawner")
	var jets: Node = main.get_node("EnemyJets")
	var fire: Node = main.get_node("EnemyFire")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Daylight").set_mode("cycle")
		main.get_node("Daylight").set_time(0.16)
		main.get_node("Player").damage_enabled = false
		var overlay: Node = main.get_node("PerfOverlay")
		if overlay.visible:
			overlay.toggle()
		return false
	if frame < 8:
		return false
	frames += 1
	var here := Origin.to_map(main.get_node("Player").global_position)
	match stage:
		0:   # the MiG-29 and the Su-47 up close
			if frames == 1:
				EnemyJets.enabled = true
				EnemyFire.enabled = true
				jets.set("_waiting", 1.0e9)
				main.get_node("GroundTargets").set("_waiting", 1.0e9)
				_hud(main, false)
				var jet := _pose(main, "MiG-29", here + Vector3(0.0, 900.0, -600.0))
				_look_at_jet(main, jet, Vector3(-30.0, 9.0, -34.0))
			if frames == 8:
				tree.snap("enemy_mig29_front")
				_look_at_jet(main, jets.jets()[0], Vector3(0.0, 48.0, 0.01))
			if frames == 14:
				tree.snap("enemy_mig29_top")
				var jet := _pose(main, "Su-47", here + Vector3(0.0, 900.0, -600.0))
				_look_at_jet(main, jet, Vector3(-34.0, 10.0, -38.0))
			if frames == 22:
				tree.snap("enemy_su47_front")
				_look_at_jet(main, jets.jets()[0], Vector3(0.0, 56.0, 0.01))
			if frames == 28:
				tree.snap("enemy_su47_top")
				_look_at_jet(main, jets.jets()[0], Vector3(26.0, -4.0, 40.0))
			if frames == 34:
				tree.snap("enemy_su47_rear")
				jets.clear()
				jets.set_physics_process(true)
				stage = 1
				frames = 0
		1:   # a dogfight from behind the J-27
			if frames == 1:
				print("SHOT: loading ", SaveManager.load_build(main.get_node("BuildGrid"), "J-27"))
				var controller: Node = main.get_node("BuildController")
				controller.toggle_spawn()
				controller.sit_in(spawner)
				Engine.max_physics_steps_per_frame = 8
			if frames == 4:
				var body: RigidBody3D = spawner.heaviest_body()
				for item in spawner.all_bodies():
					var rb := item as RigidBody3D
					rb.global_position += Vector3(0.0, 2500.0, 0.0)
					rb.linear_velocity = body.global_transform.basis.z * 230.0
				var nose: Vector3 = body.global_transform.basis.z
				var flat := Vector3(nose.x, 0.0, nose.z).normalized()
				var side := flat.cross(Vector3.UP)
				var at := Origin.to_map(body.global_position + Vector3(0.0, 2500.0, 0.0))
				# A MiG-29 ahead and a little to the right, flying the same way;
				# an Su-47 off to the left behind, which fires an R-73.
				jets.add_flight(at + flat * 900.0 + side * 60.0 + Vector3(0.0, 25.0, 0.0), atan2(flat.x, -flat.z), 1, false, "MiG-29")
				jets.add_flight(at - flat * 1800.0 - side * 1200.0, atan2(flat.x, -flat.z), 1, false, "Su-47")
				for jet in jets.jets():
					jet["velocity"] = flat * 220.0
				_drop_camera(main)
				var player: Node = main.get_node("Player")
				player.yaw = atan2(-nose.x, -nose.z) + deg_to_rad(8.0)
				player.pitch = -0.12
				player.zoom = 55.0
				_hud(main, true)
			if frames == 6:
				var body: RigidBody3D = spawner.heaviest_body()
				var jet: Dictionary = jets.jets()[1]
				fire.launch("R-73", Origin.to_world(jet["at"]), jet["velocity"], "a test R-73", [])
			if frames == 30:
				main.get_node("ThreatHud").set("_flash", 0.0)
				tree.snap("enemy_dogfight_hud")
				stage = 2
				frames = 0
		2:   # a SAM going up from a site
			if frames == 1:
				var sites: Node = main.get_node("GroundTargets")
				var body: RigidBody3D = spawner.heaviest_body()
				var at := Origin.to_map(body.global_position)
				# A site 3 km off the J-27's left.
				var nose: Vector3 = body.global_transform.basis.z
				var flat := Vector3(nose.x, 0.0, nose.z).normalized()
				var spot := Vector2(at.x, at.z) + Vector2(-flat.z, flat.x) * 3000.0
				for attempt in 24:
					if sites._drivable(spot):
						break
					spot += Vector2(flat.x, flat.z) * 400.0
				site_spot = spot
				sites.add_site(spot, 4)
				for vehicle in sites.get("_vehicles"):
					if str(vehicle["kind"]) == "launcher":
						vehicle["lock"] = 10.0
						vehicle["reload"] = 0.0
				fire.set("_last_launch", -100.0)
				fire.clear()
			if frames == 14:
				var sites: Node = main.get_node("GroundTargets")
				for vehicle in sites.get("_vehicles"):
					if str(vehicle["kind"]) == "launcher":
						var launcher: Vector3 = (vehicle["body"] as Node3D).global_position
						var missiles: Array = fire.missiles()
						if not missiles.is_empty():
							var up: Vector3 = Origin.to_world(missiles[0]["at"])
							var away := Vector3(launcher.x - up.x, 0.0, launcher.z - up.z).normalized()
							_camera(main).look_at_from_position(launcher + away * 70.0 + Vector3(0.0, 45.0, 0.0),
									up.lerp(launcher, 0.35), Vector3.UP)
						else:
							_camera(main).look_at_from_position(launcher + Vector3(30.0, 10.0, 30.0), launcher, Vector3.UP)
						break
				_hud(main, false)
			if frames == 20:
				tree.snap("enemy_sam")
				return true
	return false
