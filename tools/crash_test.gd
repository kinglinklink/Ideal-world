extends SceneTree
## Tests contact crash damage: a knock harms the parts near where it lands.
##     godot --headless --path . -s tools/crash_test.gd -- <mode>
## rear_end: a sedan runs into the back of a parked one at 25 m/s. The
##   striker loses parts at its front, the other at its back.
## bump: the same at 3 m/s: nothing breaks.
## tank: a sedan runs into the Heavy Tank at 25 m/s: the tank loses nothing.
## wingtip: the F-35 at 80 m/s clips a tree trunk with one wingtip: it loses
##   parts out at that tip and nothing near the fuselage.
## Prints CRASH: ok / FAIL lines and CRASH: N failures.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Units = preload("res://scripts/units.gd")
const FailureLog = preload("res://scripts/failure_log.gd")

var main: Node
var grid: Node
var spawner: Node
var frame := 0
var mode := ""
var failures := 0
var clock := 0.0
var stage := 0
var cars: Array = []          # [spawner, nose, label]
var lost: Dictionary = {}     # label -> Array of [type, along, across]
var spot := Vector3.ZERO      # world point on the runway the test happens at
var along := Vector3.ZERO     # world direction down the runway
var tip_side := 1.0
var half_span := 0.0
var centre_offset := 0.0    # how far right of the jet's mass middle its wings' centre line runs


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	mode = args[0] if not args.is_empty() else "rear_end"
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("CRASH: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _process(delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
	if frame == 5:
		main.get_node("Menus").start_game()
		Traffic.enabled = false
		main.get_node("Player").damage_enabled = false
	if frame == 8:
		_find_runway()
		if mode != "tank":
			main.get_node("Player").global_position = spot + Vector3(0, 2, 0) + along.cross(Vector3.UP) * 25.0
		_set_up()
	if frame < 9:
		return false
	clock += delta
	return _run(delta)


func _find_runway() -> void:
	var terrain: Node = main.get_node("Terrain")
	var runway: Dictionary = terrain.world["runways"][0]
	var centre: Array = runway["centre"]
	var heading := deg_to_rad(float(runway["heading"]))
	var flat := Vector2(sin(heading), -cos(heading))
	along = Vector3(flat.x, 0.0, flat.y)
	var at := Origin.to_world(Vector3(float(centre[0]), 0.0, float(centre[1])))
	at.y = _surface(at + Vector3.UP * 500.0)
	spot = at


## The height of the first surface below a world point.
func _surface(point: Vector3) -> float:
	var space: PhysicsDirectSpaceState3D = (main as Node3D).get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(point, point + Vector3.DOWN * 2000.0)
	var hit := space.intersect_ray(ray)
	return float((hit["position"] as Vector3).y) if not hit.is_empty() else point.y - 500.0


func _car(at: Vector3, nose: Vector3, label: String) -> Node:
	var traffic: Node = main.get_node("Traffic")
	var fleet: Node = main.get_node("Fleet")
	var kit: RefCounted = traffic._kit
	var place := Transform3D(Basis.looking_at(nose, Vector3.UP), at + Vector3.UP * 0.6)
	var frame_node: Node3D = kit.frame_for("sedan", Color(0.7, 0.7, 0.72), place)
	traffic.add_child(frame_node)
	var car: Node = fleet.spawn_traffic(frame_node)
	traffic.remove_child(frame_node)
	frame_node.free()
	_watch(car, nose, label)
	return car


func _watch(car: Node, nose: Vector3, label: String) -> void:
	cars.append([car, nose, label])
	lost[label] = []
	car.part_destroyed.connect(func(uid: int, type: String, at_pos: Vector3, _props: Dictionary) -> void:
		if car.is_payload(uid):
			return
		var middle: Vector3 = _middle(car)
		var rel: Vector3 = at_pos - middle
		var facing: Vector3 = nose
		for entry in cars:
			if entry[0] == car:
				facing = entry[1]
		var side := facing.cross(Vector3.UP).normalized()
		(lost[label] as Array).append([type, rel.dot(facing), rel.dot(side) - (centre_offset if label == "jet" else 0.0)]))


## The mass-weighted middle of a machine, world space.
func _middle(car: Node) -> Vector3:
	var sum := Vector3.ZERO
	var mass := 0.0
	for item in car.all_bodies():
		var body := item as RigidBody3D
		if is_instance_valid(body):
			sum += body.global_position * body.mass
			mass += body.mass
	return sum / maxf(mass, 0.001)


func _load(file: String) -> void:
	var save_name := "_crash_test"
	DirAccess.copy_absolute(ProjectSettings.globalize_path(file), SaveManager.path_for(save_name))
	print("CRASH: loaded ", SaveManager.load_build(grid, save_name))
	DirAccess.remove_absolute(SaveManager.path_for(save_name))
	main.get_node("BuildController").toggle_spawn()


func _set_up() -> void:
	match mode:
		"rear_end", "bump":
			_car(spot, along, "parked")
			_car(spot - along * 14.0, along, "striker")
		"tank":
			_load("res://saves/Heavy Tank.json")
			var body: RigidBody3D = spawner.heaviest_body()
			var here: Vector3 = body.global_position
			var nose := -body.global_transform.basis.z
			nose.y = 0.0
			nose = nose.normalized()
			_watch(spawner, nose, "tank")
			var ground := _surface(here - nose * 18.0 + Vector3.UP * 30.0)
			var start := here - nose * 18.0
			start.y = ground
			_car(start, nose, "striker")
		"wingtip":
			_load("res://saves/F-35 Lightning II.json")
			main.get_node("BuildController").sit_in(spawner)
			_watch(spawner, Vector3.ZERO, "jet")


## Sets a machine moving, its wheels spinning to match so they roll.
func _launch(car: Node, velocity: Vector3) -> void:
	for item in car.all_bodies():
		var body := item as RigidBody3D
		body.linear_velocity = velocity
		for piece in car._body_pieces.get(body, []):
			var record: Dictionary = car.record_of(car._uid_of(piece))
			if str(record.get("type", "")) == "wheel":
				var size: Vector3 = Units.to_metres(record["size"])
				var radius := maxf(size.x, maxf(size.y, size.z)) * 0.5
				body.angular_velocity = Vector3.UP.cross(velocity) / radius
				break
	car._speed_history.clear()   # a set speed is not a knock


func _run(_delta: float) -> bool:
	match mode:
		"rear_end", "bump":
			var speed := 25.0 if mode == "rear_end" else 3.0
			if stage == 0 and clock > 1.5:
				_launch(cars[1][0], along * speed)
				stage = 1
				clock = 0.0
			if stage == 1 and clock > 2.5:
				_report_cars(mode == "rear_end")
				return true
		"tank":
			if stage == 0 and clock > 2.0:
				_launch(cars[1][0], cars[0][1] * 25.0)
				stage = 1
				clock = 0.0
			if stage == 1 and clock > 2.5:
				var tank_lost: Array = lost["tank"]
				print("CRASH: tank lost %s; the sedan lost %d parts" % [str(tank_lost), (lost["striker"] as Array).size()])
				_check(tank_lost.is_empty(), "the Heavy Tank shrugs off a sedan at 25 m/s")
				_check((lost["striker"] as Array).size() >= 2, "the sedan's front is smashed")
				return _done()
		"wingtip":
			if stage == 0 and clock > 1.0:
				_aloft()
				stage = 1
				clock = 0.0
			if stage == 1 and clock > 1.5:
				var jet_lost: Array = lost["jet"]
				var near_tip := 0
				var inboard := 0
				for item in jet_lost:
					var across: float = float(item[2])
					if absf(across) > half_span - 3.5:
						near_tip += 1
					elif absf(across) < half_span - 4.5:
						inboard += 1
				print("CRASH: the jet lost %d parts, %d out at the tip, %d inboard; half span %.1f m" % [jet_lost.size(), near_tip, inboard, half_span])
				for item in jet_lost:
					print("CRASH:   lost %s %.1f m along, %.1f m across" % [item[0], item[1], item[2]])
				_check(near_tip >= 1, "the wingtip that clipped the tree is lost")
				_check(inboard == 0, "nothing inboard of the tip breaks")
				_check(jet_lost.size() < 60, "the rest of the jet holds together")
				return _done()
	return false


## Puts the F-35 300 m over the runway at 80 m/s with a tree trunk ahead,
## lined up 1 m in from its right wingtip.
func _aloft() -> void:
	var body: RigidBody3D = spawner.heaviest_body()
	var nose := -body.global_transform.basis.z
	nose.y = 0.0
	nose = nose.normalized()
	var right := nose.cross(Vector3.UP).normalized()
	var middle := _middle(spawner)
	# The wings' reach either side, from the aero panels (the logic sits
	# off to one side of the build and would skew a plain bounding box).
	var low := INF
	var high_side := -INF
	for item in spawner.all_records():
		var uid: int = item
		if not str(spawner.record_of(uid).get("type", "")).begins_with("aero_panel"):
			continue
		var place: Array = spawner.part_frame(uid)
		if place.is_empty():
			continue
		var across: float = ((place[0] as Transform3D).origin - middle).dot(right)
		low = minf(low, across)
		high_side = maxf(high_side, across)
	var centre_line := (low + high_side) * 0.5
	middle += right * centre_line
	half_span = (high_side - low) * 0.5
	centre_offset = centre_line
	cars[0][1] = nose
	var high := middle + Vector3.UP * 300.0
	spawner.teleport(Transform3D(Basis.IDENTITY, high - middle))
	_launch(spawner, nose * 80.0)
	for item in spawner.all_bodies():
		(item as RigidBody3D).angular_velocity = Vector3.ZERO
	var tree := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var round := CylinderShape3D.new()
	round.radius = 0.35
	round.height = 80.0
	shape.shape = round
	tree.add_child(shape)
	main.add_child(tree)
	tree.global_position = high + nose * 30.0 + right * (half_span - 1.0)
	print("CRASH: half span %.1f m; trunk 30 m ahead, 1 m in from the right tip" % half_span)


func _report_cars(hard: bool) -> void:
	for item in cars:
		var label: String = item[2]
		var parts: Array = lost[label]
		var front := 0
		var back := 0
		for one in parts:
			if float(one[1]) > 0.0:
				front += 1
			else:
				back += 1
		print("CRASH: %s lost %d parts (%d front, %d back): %s" % [label, parts.size(), front, back, str(parts.map(func(p): return p[0]))])
		if not hard:
			_check(parts.is_empty(), "%s: a gentle bump breaks nothing" % label)
		elif label == "striker":
			_check(front >= 2 and front >= back * 4, "the striker's front is smashed, not its back")
		else:
			_check(back >= 2 and back >= front * 4, "the parked car's back is smashed, not its front")
	_done()


func _done() -> bool:
	var log_node = FailureLog.instance
	if log_node != null:
		for entry in log_node._entries:
			print("CRASH:   log ", entry["text"])
	print("CRASH: %d failures" % failures)
	return true
