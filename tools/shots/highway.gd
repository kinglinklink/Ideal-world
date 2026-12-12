extends RefCounted
## The highways: the Wild Horse bridge, the road off the pad, the junction
## with the lake loop, the loop's eight lanes and the Polson bridge.

const Origin = preload("res://scripts/origin.gd")
const Highways = preload("res://scripts/highways.gd")

var views: Array = []       # [name, map eye, map target]
var index := 0
var wait := 0
var camera: Camera3D = null


func _views(main: Node) -> void:
	var terrain: Node = main.get_node("Terrain")
	var highways: Node = terrain.highways
	var loop: Dictionary = highways.roads[0]
	var link: Dictionary = highways.roads[1]
	var step: float = link["step"]
	var bridge: Dictionary = (link["bridges"] as Array)[0]
	var towers: Array = bridge["towers"]
	var mid: Array = Highways.sample(link, (float(towers[0]) + float(towers[1])) * 0.5 * step)
	var mid_point: Vector3 = mid[0]
	var mid_right: Vector3 = mid[2]
	views.append(["highway_bridge_side", mid_point + mid_right * 900.0 + Vector3(0, 60, 0), mid_point + Vector3(0, 30, 0)])
	views.append(["highway_bridge_low", mid_point + mid_right * 260.0 - (mid[1] as Vector3) * 500.0 + Vector3(0, -12, 0),
			mid_point + Vector3(0, 10, 0)])
	var start: Array = Highways.sample(link, 30.0)
	views.append(["highway_off_pad", (start[0] as Vector3) + (start[2] as Vector3) * 5.5 + Vector3(0, 1.6, 0),
			(start[0] as Vector3) + (start[1] as Vector3) * 400.0 + Vector3(0, 8, 0)])
	var deck: Array = Highways.sample(link, float(towers[0]) * step - 150.0)
	views.append(["highway_on_bridge", (deck[0] as Vector3) + (deck[2] as Vector3) * 5.5 + Vector3(0, 1.6, 0),
			(deck[0] as Vector3) + (deck[1] as Vector3) * 300.0 + Vector3(0, 25, 0)])
	var junction: Dictionary = (loop["junctions"] as Array)[0]
	var j: Array = Highways.sample(loop, float(junction["at"]) * float(loop["step"]))
	views.append(["highway_junction", (j[0] as Vector3) + (j[2] as Vector3) * float(junction["side"]) * 160.0
			- (j[1] as Vector3) * 120.0 + Vector3(0, 90, 0), j[0]])
	# The loop at driver's height, somewhere straight: near Rollins.
	var near: Array = Highways.nearest(loop, Vector2(2044.0, -6691.0), 4)
	var lane_view: Array = Highways.sample(loop, float(near[0]) + 300.0)
	views.append(["highway_lanes", (lane_view[0] as Vector3) + (lane_view[2] as Vector3) * 9.0 + Vector3(0, 1.6, 0),
			(lane_view[0] as Vector3) + (lane_view[1] as Vector3) * 300.0 + (lane_view[2] as Vector3) * 9.0 + Vector3(0, 1.0, 0),
			float(near[0]) + 300.0])
	views.append(["highway_lanes_above", (lane_view[0] as Vector3) - (lane_view[1] as Vector3) * 60.0 + (lane_view[2] as Vector3) * 40.0
			+ Vector3(0, 35, 0), (lane_view[0] as Vector3) + (lane_view[1] as Vector3) * 120.0, float(near[0]) + 300.0])
	for item in loop["bridges"]:
		var span: Dictionary = item
		if str(span["name"]).begins_with("Polson"):
			var p: Array = Highways.sample(loop, (float(span["first"]) + float(span["last"])) * 0.5 * float(loop["step"]))
			views.append(["highway_polson", (p[0] as Vector3) + (p[2] as Vector3) * 420.0 + Vector3(0, 40, 0), p[0]])
	# The east shore from the air.
	var east: Array = Highways.nearest(loop, Vector2(14432.0, -2777.0), 4)
	var e: Array = Highways.sample(loop, float(east[0]))
	views.append(["highway_air", (e[0] as Vector3) + Vector3(-1500, 700, 1500), e[0]])


## Cars and lorries in every lane round a point on the loop, for the picture.
func _traffic(main: Node, at: float) -> void:
	var traffic: Node = main.get_node("Traffic")
	var random := RandomNumberGenerator.new()
	random.seed = 7
	for k in 26:
		var way := 1 if k % 2 == 0 else -1
		var lane := random.randi() % 4
		var lorry := random.randf() < 0.18
		var spot := at + float(way) * random.randf_range(-40.0, 420.0) + float(k) * 3.0
		if not traffic._lane_taken(0, way, lane, spot, 30.0):
			traffic._add_highway_car(0, way, lane, spot, lorry if lane >= 2 else false)


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 10:
		_views(main)
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.far = 20000.0
		main.add_child(camera)
		wait = 0
	if frame < 12 or views.is_empty():
		return false
	if index >= views.size():
		return true
	var view: Array = views[index]
	var terrain: Node = main.get_node("Terrain")
	if wait == 0:
		var eye: Vector3 = view[1]
		main._controller.respawn(Origin.to_world(eye + Vector3(0, 2, 0)), 0.0)
	if wait == 3:
		terrain.highways.build_near(view[1], 2600.0)
		if view.size() > 3:
			_traffic(main, float(view[3]))
	if wait >= 3:
		camera.make_current()
		camera.look_at_from_position(Origin.to_world(view[1]), Origin.to_world(view[2]), Vector3.UP)
	wait += 1
	if wait == 45:
		tree.snap(str(view[0]))
		index += 1
		wait = 0
	return false
