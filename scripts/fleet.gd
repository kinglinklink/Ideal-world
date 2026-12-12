extends Node3D
## The fleet: saved builds spawned out into the world as vehicles of their
## own, from the Fleet window. Each stays where it is, working, until it is
## despawned on its own or with all the others, so whole fleets can be left
## parked round the map. The build on the pad is separate and carries on as
## before.
##
## A vehicle is spawned a few metres in front of the character, facing the
## way the character faces, resting on the ground (or floating on the lake).
## Each has its own spawner, logic, engines and guns; you can sit in any of
## their seats.

const Spawner = preload("res://scripts/spawner.gd")
const Logic = preload("res://scripts/logic.gd")
const Engines = preload("res://scripts/engines.gd")
const Combat = preload("res://scripts/combat.gd")
const Rigging = preload("res://scripts/rigging.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")
const SaveManager = preload("res://scripts/save_manager.gd")
const MapInfo = preload("res://scripts/map_info.gd")

const MAX_VEHICLES := 8
const GAP := 6.0    # metres between the character and the near end of a new vehicle

var terrain: Node3D = null    # terrain.gd
var structures: Array = []    # what guns can damage: towns.gd, towers.gd
var vehicles: Array = []      # {"name", "spawner", "logic", "engines", "combat", "parts", "mass"}
var traffic: Array = []       # highway cars spawned real near you by traffic.gd: {"spawner", "combat"}


func _ready() -> void:
	add_to_group("fleet")
var player: Node3D = null     # player.gd: vehicles far from it are parked
var main_spawner: Node = null # the pad's build, parked the same way

const PARK_DISTANCE := 3000.0     # metres from the player at which a vehicle is frozen where it is
const WAKE_DISTANCE := 2500.0     # and set going again
var _park_check := 0.0


## Spawns a saved build in front of `near` (the player). Returns a message to show.
func spawn_save(save_name: String, near: Node3D) -> String:
	var result: Array = _spawn(save_name, near.global_position, near.get_heading(), true)
	return result[0]


## Spawns a saved build with its middle at `world_point` (resting on what is
## under it), facing `heading` (a turn about Y, as the character's). For
## races. Returns [message, spawner.gd or null].
func spawn_save_at(save_name: String, world_point: Vector3, heading: float) -> Array:
	return _spawn(save_name, world_point, heading, false)


func _spawn(save_name: String, near_point: Vector3, heading: float, step_out: bool) -> Array:
	_forget_gone()
	if vehicles.size() >= MAX_VEHICLES:
		return ["The fleet is full (%d vehicles). Despawn one first." % MAX_VEHICLES, null]
	var grid: Node3D = BuildGrid.new()
	grid.visible = false
	add_child(grid)
	var loaded: Dictionary = SaveManager.load_build(grid, save_name)
	if str(loaded.get("error", "")) != "" or grid.part_count() == 0:
		grid.queue_free()
		var error := str(loaded.get("error", ""))
		return [error if error != "" else "\"%s\" has no parts." % save_name, null]
	grid.set_active(false)

	# Where it goes: in front of the character, its forward (a seat's −Z)
	# the way the character faces.
	var bounds := AABB()
	var first := true
	for uid in grid.all_uids():
		var box: AABB = BuildGrid.bounds_of(grid.get_part(uid))
		bounds = box if first else bounds.merge(box)
		first = false
	var turn := Basis(Vector3.UP, heading)
	var forward := turn * Vector3.FORWARD
	var reach := maxf(bounds.size.x, bounds.size.z) * 0.5
	# Try in front of the character first, then further out, until the
	# vehicle's box is clear of other builds, vehicles and buildings.
	var middle_world := Vector3.ZERO
	var floor_y := 0.0
	var placed := false
	for attempt in 6:
		if step_out:
			middle_world = near_point + forward * (GAP + reach + float(attempt) * (reach + 4.0))
		else:
			middle_world = near_point
		floor_y = _rest_height(middle_world, turn, bounds, near_point.y)
		if not step_out or _box_is_clear(middle_world, turn, bounds, floor_y + 0.4):
			placed = true
			break
	if not placed:
		grid.queue_free()
		return ["There is no clear space in front of you for \"%s\". Face open ground and try again." % save_name, null]
	var centre_local := Vector3(bounds.get_center().x, bounds.position.y, bounds.get_center().z)
	var origin := Vector3(middle_world.x, 0.0, middle_world.z) - turn * centre_local
	origin.y = floor_y + 0.4 - bounds.position.y
	grid.global_transform = Transform3D(turn, origin)

	var spawner: Node3D = Spawner.new()
	spawner.name = "Vehicle%d" % Time.get_ticks_msec()
	add_child(spawner)
	spawner.terrain = terrain
	var report: Dictionary = spawner.spawn(grid)
	grid.queue_free()
	var logic: Node3D = Logic.new()
	add_child(logic)
	logic.setup(spawner)
	logic.terrain = terrain
	var engines: Node3D = Engines.new()
	add_child(engines)
	engines.setup(spawner)
	var combat: Node3D = Combat.new()
	add_child(combat)
	combat.resets_world = false   # only Build on the pad puts the world back
	combat.setup(spawner)
	combat.terrain = terrain
	combat.structures = structures
	var rigging: Node = Rigging.new()
	add_child(rigging)
	rigging.setup(spawner)
	if int(report.get("bodies", 1)) == 0:
		spawner.queue_free()
		logic.queue_free()
		engines.queue_free()
		combat.queue_free()
		rigging.queue_free()
		return ["\"%s\" made no bodies when spawned." % save_name, null]
	vehicles.append({"name": save_name, "spawner": spawner, "logic": logic, "engines": engines, "combat": combat,
			"rigging": rigging,
			"parts": int(report.get("parts", 0)), "mass": float(report.get("mass", 0.0))})
	return ["Spawned \"%s\" %.0f m ahead: %d parts, %.0f kg." % [save_name, middle_world.distance_to(near_point),
			int(report.get("parts", 0)), float(report.get("mass", 0.0))], spawner]


## The height of the top of whatever lies under a vehicle's footprint: the
## ground, the lake, a road, the hangar floor, another build. Rays come down
## over a grid of points from a little above the character, so a vehicle
## spawned indoors rests on the floor and not on the roof.
func _rest_height(middle: Vector3, turn: Basis, bounds: AABB, eye_y: float) -> float:
	var highest := MapInfo.LAKE_Y
	var space := get_world_3d().direct_space_state
	var top := eye_y + bounds.size.y + 1.5
	for i in 5:
		for j in 5:
			var across := (float(i) / 4.0 - 0.5) * bounds.size.x
			var along := (float(j) / 4.0 - 0.5) * bounds.size.z
			var probe := middle + turn * Vector3(across, 0.0, along)
			var ground: float = terrain.ground_at(probe) if terrain != null else eye_y - 1.0
			if ground > eye_y + 3.0:
				ground = eye_y - 60.0   # in a cave: the ground is overhead, find the floor with the ray
			else:
				highest = maxf(highest, ground)
			var ray := PhysicsRayQueryParameters3D.create(Vector3(probe.x, top, probe.z),
					Vector3(probe.x, ground - 1.0, probe.z), 1 | 4)   # the world and bodies
			var hit := space.intersect_ray(ray)
			if not hit.is_empty():
				highest = maxf(highest, (hit["position"] as Vector3).y)
	return highest


## True if a vehicle's box, resting at `bottom_y`, touches no body or building
## (the ground and water under it do not count).
func _box_is_clear(middle: Vector3, turn: Basis, bounds: AABB, bottom_y: float) -> bool:
	var box := BoxShape3D.new()
	box.size = Vector3(bounds.size.x, maxf(bounds.size.y - 0.3, 0.1), bounds.size.z)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = box
	query.transform = Transform3D(turn, Vector3(middle.x, bottom_y + 0.3 + box.size.y * 0.5, middle.z))
	query.collision_mask = 1 | 4
	query.collide_with_areas = false
	for hit in get_world_3d().direct_space_state.intersect_shape(query, 8):
		var thing: Object = (hit as Dictionary).get("collider")
		# Terrain collision squares are ground, which the box is lifted clear of.
		if thing is Node and terrain != null and (thing as Node).get_parent() == terrain:
			continue
		return false
	return true


func despawn(index: int) -> void:
	if index < 0 or index >= vehicles.size():
		return
	var vehicle: Dictionary = vehicles[index]
	if is_instance_valid(vehicle["spawner"]):
		vehicle["spawner"].despawn()
	for key in ["logic", "engines", "combat", "rigging", "spawner"]:
		if is_instance_valid(vehicle[key]):
			(vehicle[key] as Node).queue_free()
	vehicles.remove_at(index)


func despawn_all() -> void:
	while not vehicles.is_empty():
		despawn(vehicles.size() - 1)


func _forget_gone() -> void:
	for index in range(vehicles.size() - 1, -1, -1):
		if not is_instance_valid(vehicles[index]["spawner"]):
			vehicles.remove_at(index)


## Spawns a highway car near you as a real vehicle: `frame` (traffic_cars.gd)
## hands over its parts, placed. No logic and no engines: its driver
## (traffic_driver.gd) works its motors. It isn't listed in the Fleet
## window, but it is solid, breaks, smokes and moves with the world as the
## fleet's vehicles do. Returns its spawner, or null.
func spawn_traffic(frame: Node3D) -> Node3D:
	var spawner: Node3D = Spawner.new()
	spawner.name = "TrafficCar%d" % Time.get_ticks_usec()
	add_child(spawner)
	spawner.terrain = terrain
	var report: Dictionary = spawner.spawn(frame)
	if int(report.get("bodies", 1)) == 0:
		spawner.queue_free()
		return null
	var combat: Node3D = Combat.new()
	add_child(combat)
	combat.resets_world = false
	combat.setup(spawner)
	combat.terrain = terrain
	combat.structures = structures
	traffic.append({"spawner": spawner, "combat": combat})
	return spawner


func despawn_traffic(spawner: Node3D) -> void:
	for index in range(traffic.size() - 1, -1, -1):
		var item: Dictionary = traffic[index]
		if item["spawner"] != spawner:
			continue
		if is_instance_valid(spawner):
			spawner.despawn()
			spawner.queue_free()
		if is_instance_valid(item["combat"]):
			(item["combat"] as Node).queue_free()
		traffic.remove_at(index)


## The spawners of every vehicle in the fleet, and of the real traffic.
func spawners() -> Array:
	var list: Array = []
	for item in vehicles:
		if is_instance_valid(item["spawner"]):
			list.append(item["spawner"])
	for item in traffic:
		if is_instance_valid(item["spawner"]):
			list.append(item["spawner"])
	return list


## Every fleet body's place and speed, for the ground to stay solid under them.
func body_motions() -> Array:
	var motions: Array = []
	for spawner in spawners():
		motions.append_array(spawner.body_motions())
	return motions


## Where each vehicle is: [world position, name], for the maps.
func positions() -> Array:
	var list: Array = []
	for item in vehicles:
		if not is_instance_valid(item["spawner"]):
			continue
		var spawner: Node = item["spawner"]
		var motions: Array = spawner.body_motions()
		if motions.is_empty():
			continue
		var first_motion: Array = motions[0]
		list.append([first_motion[0], str(item["name"])])
	return list


## Vehicles far from the player freeze where they are, keeping their speed,
## and carry on as they were when the player comes back: so a fleet parked
## round the map costs nothing while you are away.
func _physics_process(delta: float) -> void:
	_park_check -= delta
	if _park_check > 0.0 or player == null:
		return
	_park_check = 0.5
	var all: Array = spawners()
	if main_spawner != null and bool(main_spawner.spawned):
		all.append(main_spawner)
	for item in all:
		var spawner: Node = item
		if bool(spawner.race_hold):
			continue   # held still at a race start; races.gd lets it go
		var at: Variant = spawner.where()
		if at == null:
			continue
		var distance: float = (at as Vector3).distance_to(player.global_position)
		if not bool(spawner.parked) and distance > PARK_DISTANCE:
			spawner.set_parked(true)
		elif bool(spawner.parked) and distance < WAKE_DISTANCE:
			spawner.set_parked(false)


## Moves every vehicle with the rest of the world when main.gd re-centres it.
func shift_origin(shift: Vector3) -> void:
	for item in traffic:
		if is_instance_valid(item["spawner"]):
			item["spawner"].shift_origin(shift)
		if is_instance_valid(item["combat"]):
			var traffic_combat: Node3D = item["combat"]
			traffic_combat.position -= shift
			traffic_combat.shift_origin(shift)
	for item in vehicles:
		if is_instance_valid(item["spawner"]):
			item["spawner"].shift_origin(shift)
		if is_instance_valid(item["combat"]):
			var combat: Node3D = item["combat"]
			combat.position -= shift
			combat.shift_origin(shift)
		if is_instance_valid(item.get("rigging")):
			item["rigging"].shift_origin(shift)
