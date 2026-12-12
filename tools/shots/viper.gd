extends RefCounted
## Pictures of the Dodge Viper: on the pad from all round, then parked in a
## lane of the lake loop among the traffic, and on the Wild Horse bridge.
##     xvfb-run -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 -s tools/shot.gd -- viper
## VIPER_VIEWS=viper_loop,viper_bridge takes only those.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Highways = preload("res://scripts/highways.gd")

## [name, where: "pad", "loop" or "bridge", camera offset from the car's
## middle in metres (x toward the nose, y up, z to its right), the point it
## looks at (the same way)]
const VIEWS := [
	["viper_front", "pad", Vector3(4.6, 1.3, -3.2), Vector3(0.3, 0.1, 0.0)],
	["viper_rear", "pad", Vector3(-5.0, 1.7, 3.0), Vector3(-0.6, 0.2, 0.0)],
	["viper_side", "pad", Vector3(0.2, 0.6, -6.5), Vector3(0.2, 0.0, 0.0)],
	["viper_top", "pad", Vector3(-1.5, 5.5, -2.5), Vector3(0.0, 0.0, 0.0)],
	["viper_loop", "loop", Vector3(-9.0, 2.4, -4.5), Vector3(6.0, 0.0, 0.0)],
	["viper_bridge", "bridge", Vector3(7.0, 1.2, -4.0), Vector3(-6.0, 1.0, 0.0)],
]

var view := 0
var wait := 0
var place := ""
var camera: Camera3D = null


func _hud(main: Node, on: bool) -> void:
	for child in main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = on


## Moves the whole car to a spot on a highway, in a lane, facing along it, stopped.
func _park(main: Node, road_index: int, distance: float, lane: int) -> void:
	var spawner: Node = main.get_node("Spawner")
	var highways: Node = main.get_node("Terrain").highways
	var road: Dictionary = highways.roads[road_index]
	var picked: Array = Highways.sample(road, distance)
	var along: Vector3 = picked[1]
	var spot: Vector3 = (picked[0] as Vector3) + (picked[2] as Vector3) * highways.lane_offset(lane)
	main._controller.respawn(Origin.to_world(spot + Vector3(0, 2, 0)), 0.0)
	highways.build_near(spot, 2600.0)
	var chassis: RigidBody3D = spawner.heaviest_body()
	var basis := Basis(along, Vector3.UP, along.cross(Vector3.UP).normalized())
	var now := Transform3D(chassis.global_transform.basis, chassis.global_position)
	var want := Transform3D(basis, Origin.to_world(spot + Vector3(0.0, 0.62, 0.0)))
	spawner.teleport(want * now.affine_inverse())
	for body in spawner.all_bodies():
		(body as RigidBody3D).linear_velocity = Vector3.ZERO
		(body as RigidBody3D).angular_velocity = Vector3.ZERO
	main.get_node("BuildController").sit_in(spawner)   # a driver in the seat, not stood on the roof
	if road_index == 0:
		_traffic(main, distance)


## Cars and lorries round the spot, in the other lanes.
func _traffic(main: Node, at: float) -> void:
	var traffic: Node = main.get_node("Traffic")
	var random := RandomNumberGenerator.new()
	random.seed = 11
	for k in 22:
		var way := 1 if k % 2 == 0 else -1
		var lane := random.randi() % 4
		if way == 1 and lane == 1:
			continue
		var lorry := random.randf() < 0.18
		var spot := at + float(way) * random.randf_range(-30.0, 160.0) + float(k) * 2.0
		if not traffic._lane_taken(0, way, lane, spot, 30.0):
			traffic._add_highway_car(0, way, lane, spot, lorry if lane >= 2 else false)


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var grid: Node3D = main.get_node("BuildGrid")
	var spawner: Node = main.get_node("Spawner")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Daylight").set_mode("cycle")
		main.get_node("Daylight").set_time(0.16)
		main.get_node("Player").damage_enabled = false
		return false
	if frame == 7:
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/Dodge Viper.json"), SaveManager.path_for("_viper_shot"))
		print("SHOT: loaded ", SaveManager.load_build(grid, "_viper_shot"))
		DirAccess.remove_absolute(SaveManager.path_for("_viper_shot"))
		main.get_node("BuildController").toggle_spawn()
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.fov = 50.0
		camera.far = 20000.0
		main.add_child(camera)
		return false
	if frame < 40:
		return false
	_hud(main, false)
	var only := OS.get_environment("VIPER_VIEWS")
	while only != "" and view < VIEWS.size() and not (str(VIEWS[view][0]) in only.split(",")):
		view += 1
	if view >= VIEWS.size():
		return true
	var spec: Array = VIEWS[view]
	if wait == 0 and str(spec[1]) != place:
		place = str(spec[1])
		var highways: Node = main.get_node("Terrain").highways
		if place == "loop":
			var near: Array = Highways.nearest(highways.roads[0], Vector2(2044.0, -6691.0), 4)
			_park(main, 0, float(near[0]) + 300.0, 1)
		elif place == "bridge":
			var link: Dictionary = highways.roads[1]
			var towers: Array = ((link["bridges"] as Array)[0] as Dictionary)["towers"]
			_park(main, 1, float(towers[0]) * float(link["step"]) - 120.0, 1)
	var chassis: RigidBody3D = spawner.heaviest_body()
	var frame_basis := chassis.global_transform.basis.orthonormalized()
	var nose := frame_basis.x
	var up := Vector3.UP
	var right := nose.cross(up).normalized()
	var flat_nose := up.cross(right).normalized()
	var middle := chassis.global_position
	var eye_offset: Vector3 = spec[2]
	var aim_offset: Vector3 = spec[3]
	var eye := middle + flat_nose * eye_offset.x + up * eye_offset.y + right * eye_offset.z
	var aim := middle + flat_nose * aim_offset.x + up * aim_offset.y + right * aim_offset.z
	camera.make_current()
	camera.look_at_from_position(eye, aim, Vector3.UP)
	wait += 1
	if wait == 60:
		tree.snap(str(spec[0]))
		view += 1
		wait = 0
	return false
