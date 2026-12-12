extends RefCounted
## Pictures of the highway traffic's real cars: the five kinds lined up on
## the pad, cars near you on the lake loop, and one turning round at the
## island end of the Wild Horse bridge road.
##     xvfb-run -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 -s tools/shot.gd -- traffic
## TRAFFIC_VIEWS=traffic_loop takes only those.

const Origin = preload("res://scripts/origin.gd")
const Highways = preload("res://scripts/highways.gd")
const Traffic = preload("res://scripts/traffic.gd")
const TrafficDriver = preload("res://scripts/traffic_driver.gd")

const VIEWS := ["traffic_lineup", "traffic_lineup_back", "traffic_loop", "traffic_loop_close", "traffic_uturn"]

var view := 0
var wait := 0
var place := ""
var camera: Camera3D = null
var lineup: Array = []     # [spawner, driver]
var watched: Dictionary = {}
var since := 0            # physics frame the place was set up
var found := 0            # physics frame the watched car was picked


func _hud(main: Node, on: bool) -> void:
	for child in main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = on


func _stand(main: Node, spot: Vector3) -> void:
	var terrain: Node = main.get_node("Terrain")
	spot.y = terrain.height_at(spot.x, spot.z) + 1.0
	main._controller.respawn(Origin.to_world(spot), 0.0)
	terrain.highways.build_near(spot, 2600.0)


func _lineup(main: Node) -> void:
	var traffic: Node = main.get_node("Traffic")
	var fleet: Node = main.get_node("Fleet")
	var kit: RefCounted = traffic._kit
	var paints := [Color(0.62, 0.07, 0.07), Color(0.12, 0.24, 0.52), Color(0.85, 0.85, 0.82), Color(0.13, 0.13, 0.14), Color(0.35, 0.37, 0.4)]
	var z := 12.0
	var k := 0
	for name in ["hatch", "sedan", "suv", "pickup", "box"]:
		var spot := Origin.to_world(Vector3(26.0, 0.02, z))
		var where := Transform3D(Basis(Vector3.UP, -PI * 0.5), spot)
		var frame: Node3D = kit.frame_for(name, paints[k], where)
		traffic.add_child(frame)
		var spawner: Node3D = fleet.spawn_traffic(frame)
		traffic.remove_child(frame)
		frame.free()
		var driver: RefCounted = TrafficDriver.new()
		driver.start(spawner, kit.models[name], {"road": 0, "way": 1, "lane": 0, "at": 0.0, "target": 0.0, "speed": 0.0}, 0.0)
		lineup.append([spawner, driver])
		z += 3.4 if name != "pickup" else 3.9
		k += 1


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Daylight").set_mode("cycle")
		main.get_node("Daylight").set_time(0.15)
		main.get_node("Player").damage_enabled = false
		Traffic.enabled = false
		return false
	if frame == 7:
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.fov = 50.0
		camera.far = 20000.0
		main.add_child(camera)
		return false
	if frame < 30:
		return false
	_hud(main, false)
	var only := OS.get_environment("TRAFFIC_VIEWS")
	while only != "" and view < VIEWS.size() and not (str(VIEWS[view]) in only.split(",")):
		view += 1
	if view >= VIEWS.size():
		return true
	var name: String = VIEWS[view]
	var traffic: Node = main.get_node("Traffic")
	var highways: Node = main.get_node("Terrain").highways
	var want_place := "pad" if name.begins_with("traffic_lineup") else ("loop" if name.begins_with("traffic_loop") else "uturn")
	if want_place != place:
		place = want_place
		wait = 0
		watched = {}
		since = Engine.get_physics_frames()
		if place == "pad":
			Traffic.enabled = false
			traffic._clear()
			_stand(main, Vector3(14.0, 0.0, 4.0))
			_lineup(main)
		else:
			for item in lineup:
				main.get_node("Fleet").despawn_traffic(item[0])
			lineup.clear()
			Traffic.enabled = true
			Traffic.busy = true
			traffic.adaptive = false
			traffic._clear()
			if place == "loop":
				var loop: Dictionary = highways.roads[0]
				var near: Array = Highways.nearest(loop, Vector2(2044.0, -6691.0), 4)
				var picked: Array = Highways.sample(loop, float(near[0]))
				_stand(main, (picked[0] as Vector3) + (picked[2] as Vector3) * (float(loop["half"]) + 6.0))
			else:
				var link: Dictionary = highways.roads[1]
				var picked: Array = Highways.sample(link, 20.0)
				_stand(main, (picked[0] as Vector3) + (picked[2] as Vector3) * (float(link["half"]) + 12.0))
	wait += 1
	if place == "pad":
		var middle := Origin.to_world(Vector3(26.0, 0.9, 19.0))
		if name == "traffic_lineup":
			camera.look_at_from_position(middle + Vector3(10.0, 2.2, -11.0), middle + Vector3(0.0, -0.2, 0.5), Vector3.UP)
		else:
			camera.look_at_from_position(middle + Vector3(-10.5, 2.6, 10.0), middle + Vector3(0.0, 0.0, -0.5), Vector3.UP)
		camera.make_current()
		if Engine.get_physics_frames() - since > 240 * 3 and wait > 30:
			since = Engine.get_physics_frames()
			tree.snap(name)
			view += 1
			wait = 0
		return false
	# Out on the highways: find a real car worth a picture.
	if watched.is_empty() or not (watched as Dictionary).has("driver") or not is_instance_valid((watched["driver"] as RefCounted).chassis):
		watched = {}
		if Engine.get_physics_frames() - since < 240 * 12:
			return false
		var best := INF
		for item in traffic._fast:
			var car: Dictionary = item
			if not car.has("driver"):
				continue
			if place == "uturn" and not (car.has("path") and int(car["road"]) == 1 and int(car["way"]) == -1):
				continue
			var chassis: Node3D = (car["driver"] as RefCounted).chassis
			var d := chassis.global_position.distance_to(main.get_node("Player").global_position)
			if place == "loop" and bool(car["lorry"]) != (name == "traffic_loop_close"):
				d += 1000.0
			if d < best:
				best = d
				watched = car
		if watched.is_empty():
			return false
		found = Engine.get_physics_frames()
		wait = 0
	var chassis: Node3D = (watched["driver"] as RefCounted).chassis
	var nose := chassis.global_transform.basis.x
	nose.y = 0.0
	nose = nose.normalized()
	var right := nose.cross(Vector3.UP).normalized()
	var middle := chassis.global_position
	if place == "loop":
		if name == "traffic_loop":
			camera.look_at_from_position(middle - nose * 9.0 + Vector3.UP * 2.6 - right * 4.0, middle + nose * 14.0, Vector3.UP)
		else:
			camera.look_at_from_position(middle + nose * 7.5 + Vector3.UP * 1.6 - right * 4.5, middle - nose * 1.0, Vector3.UP)
	else:
		var link: Dictionary = highways.roads[1]
		var picked: Array = Highways.sample(link, 8.0)
		var end := Origin.to_world(picked[0] as Vector3)
		var across: Vector3 = picked[2]
		camera.look_at_from_position(end + across * 16.0 + Vector3.UP * 9.0 + (picked[1] as Vector3) * 26.0, middle, Vector3.UP)
	camera.make_current()
	var ready := Engine.get_physics_frames() - found > 240 and wait > 20
	if place == "uturn":
		ready = ready and watched.has("path") and traffic._path_progress(watched) > 0.35
	if ready:
		tree.snap(name)
		view += 1
		wait = 0
		watched = {}
	return false
