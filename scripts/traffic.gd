extends Node
## Life on the map: cars driving the roads, cars and lorries on the
## eight-lane highway, and light planes flying between the airports.
##
## Cars: up to MAX_CARS at a time on the main town roads within a couple of
## kilometres of you, each on its own long route, in the right-hand lane at
## its own cruising speed. They slow and stop for anything in front of them
## (your vehicles, you, another car) and are solid, so you can hit them, or
## shove them with something big: they are driven, not pushed, so they are
## as hard to move as a wall. Further away they are taken off and new ones
## put on.
##
## Highway traffic: HIGHWAY_CARS (HIGHWAY_CARS_BUSY with high traffic on)
## cars and lorries on the highways (highways.gd) near you, four lanes each
## way. Each has its own cruising speed, quicker in the inside lanes; it
## follows the one ahead at a safe gap, pulls out to pass a slower one when
## the next lane is clear, keeps right when it can, and brakes (or swerves
## to another lane) for anything else in its way: you. At the Wild Horse
## junction some turn off for the island and some come out onto the loop;
## at the island end of the bridge road they turn round. Turns are driven:
## each follows a curve (car["path"]) round from lane to lane.
##
## Near you (within REAL_NEAR, up to MAX_REAL of them) highway cars are
## real: each kind (traffic_cars.gd) is a build of game parts, spawned with
## its springs, motors and breakable parts, and driven by
## traffic_driver.gd on the same decisions. Hit one and it crashes as your
## builds do; a wrecked car stays where it ends up until you are well away.
## Further off, a car goes back on its rails, drawn as the same parts.
##
## Planes: PLANES light aircraft cruising between random airports at a few
## hundred metres, turning gently onto each new heading. Solid too.

const Origin = preload("res://scripts/origin.gd")
const Native = preload("res://scripts/native.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Units = preload("res://scripts/units.gd")
const Roads = preload("res://scripts/roads.gd")
const Highways = preload("res://scripts/highways.gd")
const Sound = preload("res://scripts/sound.gd")
const Profiler = preload("res://scripts/profiler.gd")
const MeshKit = preload("res://scripts/mesh_kit.gd")
const TrafficCars = preload("res://scripts/traffic_cars.gd")
const MaterialLibrary = preload("res://scripts/material_library.gd")
const TrafficDriver = preload("res://scripts/traffic_driver.gd")

const MAX_CARS := 18
const FAR := 600.0          # m: past this, cars and planes move every FAR_EVERY ticks
const FAR_EVERY := 4
const CAR_NEAR := 400.0         # metres from you at the closest a new car appears
const CAR_FAR := 2300.0         # and at the furthest
const CAR_DROP := 3000.0        # cars further away than this go
const LANE := 2.2               # metres right of the road's middle
const HIGHWAY_CARS := 30
const HIGHWAY_CARS_BUSY := 90
const HIGHWAY_NEAR := 450.0     # metres from you at the closest a new highway car appears
const HIGHWAY_FAR := 2200.0     # and at the furthest (BUSY_FAR with high traffic)
const BUSY_FAR := 1500.0
const HIGHWAY_DROP := 2800.0
const THINK := 0.1              # seconds between highway drivers' decisions
## A real (built and driven) car's driver steers and works the pedals every
## this many physics ticks, 60 times a second (Build 69); the car's motors,
## brakes and springs still run every tick on what it last set.
const DRIVE_EVERY := 4
const LORRY_SHARE := 0.15
const MAX_REAL := 8             # highway cars real at once (built of parts, driven)
const REAL_NEAR := 190.0        # metres from you at which a highway car becomes real
const REAL_FAR := 270.0         # and goes back on its rails
const WRECK_FAR := 500.0        # a wreck this far from you is cleared away
const MAX_WRECKS := 6
const UTURN_AT := 13.0          # metres from the island end of the bridge road: the middle of the turn round
const UTURN_WAIT := 21.0        # where cars wait their turn to turn round
const PLANES := 6
const PLANE_SPEED := Vector2(55.0, 80.0)
const CAR_COLORS := [Color(0.75, 0.1, 0.1), Color(0.1, 0.25, 0.7), Color(0.9, 0.9, 0.88), Color(0.12, 0.12, 0.13),
		Color(0.55, 0.57, 0.6), Color(0.85, 0.65, 0.1), Color(0.15, 0.45, 0.25)]

## Traffic on the roads and in the air. The settings switch it.
static var enabled := true
## More cars on the highways (the settings).
static var busy := false

var terrain: Node = null        # terrain.gd
var player: Node3D = null       # player.gd
var roads: RefCounted = null    # roads.gd
var wanted: Node = null         # wanted.gd: ramming cars is a crime
var _hit_timer := 0.0

var _cars: Array = []
var _planes: Array = []
var _airports: Array = []       # [map position of the runway's middle, name]
var _random := RandomNumberGenerator.new()
var _spawn_timer := 1.0
var _look_timer := 0.0
var _car_meshes: Array = []
var _plane_mesh: Mesh = null
var _last_offset := Vector3.ZERO
var _nearby: Array = []         # indices of highway stretches near you, found again now and then
var _nearby_timer := 0.0
var highways: Node = null       # highways.gd
var _fast: Array = []           # highway cars: see _add_highway_car
var _kernel: Object = null      # native.gd's WorldKernel, for the highway cars (Build 75)
var _hw_call := ""              # the cross-check: the first call _drive made into this script
var _hw_placed: Variant = null  # the cross-check: what _place_fast set, before any such call
var _spots: Array = []          # [road, metres along] of highway points a fair way from you
var _spots_timer := 0.0
var _fast_timer := 0.5
var _think_timer := 0.0
var _lorry_mesh: Mesh = null
var _kit: RefCounted = null     # traffic_cars.gd: the cars as builds
var _real_count := 0
var _swap_timer := 0.0
var _next_id := 0
var _turning: Dictionary = {}   # area -> the car turning there
var log_swaps := false          # print swaps and wrecks (for tests)
var max_real := MAX_REAL   # how many may be real at once (fewer if the game slows)
var adaptive := true       # max_real follows the frame rate
var _fps := 60.0
var _fps_wait := 0.0
var slowest_swap := 0   # µs: the longest a car took to become real (for tests)
var _wrecks: Array = []         # {"spawner", "driver"}: real cars that crashed
## Build 100: every traffic model has been built once, out of sight, so the
## first real car of each no longer pays for what the game works out once.
static var warm_models := true
var _warmed := false
var warm_usec := 0   # how long the warming took (for tests and the benchmark)


func setup(the_terrain: Node, the_player: Node3D) -> void:
	terrain = the_terrain
	player = the_player
	Native.seed_rng(_random, "traffic.gd")
	highways = terrain.get("highways")
	roads = Roads.new()
	roads.build(terrain.towns, highways)
	for item in terrain.world.get("runways", []):
		var runway: Dictionary = item
		var centre: Array = runway["centre"]
		var at := Vector2(float(centre[0]), float(centre[1]))
		_airports.append([Vector3(at.x, terrain.height_at(at.x, at.y), at.y), str(runway.get("name", ""))])
	for color in CAR_COLORS:
		_car_meshes.append(_make_car_mesh(color))
	_plane_mesh = _make_plane_mesh()
	_lorry_mesh = _make_lorry_mesh()
	_kit = TrafficCars.new()
	_kit.load_models(self)
	# Build 100: while the game loads, not when the first car turns real.
	var fleet := _fleet()
	if fleet != null and not _kit.models.is_empty():
		_warm_models(fleet)


func _physics_process(delta: float) -> void:
	var started := Profiler.start()
	_physics_tick(delta)
	Profiler.add("traffic", started)


func _physics_tick(delta: float) -> void:
	if terrain == null:
		return
	var shifted := Origin.offset != _last_offset
	_last_offset = Origin.offset
	if not enabled:
		if not _cars.is_empty() or not _planes.is_empty() or not _fast.is_empty():
			_clear()
		return
	_spawn_timer -= delta
	if _spawn_timer <= 0.0:
		_spawn_timer = 1.5
		_top_up_cars()
		while _planes.size() < PLANES and _airports.size() >= 2:
			_add_plane()
	_fast_timer -= delta
	if _fast_timer <= 0.0:
		_fast_timer = 0.4
		_top_up_highway()
	_think_timer -= delta
	if _think_timer <= 0.0:
		_think_timer = THINK
		var thinking := Profiler.start()
		_think()
		Profiler.add("traffic (decisions)", thinking)
	_look_timer -= delta
	var look := _look_timer <= 0.0
	if look:
		_look_timer = 0.15
	# Cars and planes far from you move every fourth tick, four ticks' worth
	# at a time: nobody can tell from there, and it spares the physics frames.
	var tick := Engine.get_physics_frames()
	var moving := Profiler.start()
	for index in range(_cars.size() - 1, -1, -1):
		var car: Dictionary = _cars[index]
		var step := _step(car, delta, tick + index, shifted)
		if step < 0.0:
			continue
		if not _run_car(car, step, look, shifted):
			_drop_car(index)
	var terrain_kernel: Variant = terrain.get("_native")
	if terrain_kernel != null and Native.active() and not Native.cross_check:
		# The same loop in C++ (native.gd): it calls back here as the GDScript does.
		if _kernel == null:
			_kernel = Native.make("WorldKernel")
		_kernel.run_planes(_planes, delta, tick, shifted, player != null,
				player.global_position if player != null else Vector3.ZERO, Origin.offset, terrain_kernel, self)
	else:
		var checking := terrain_kernel != null and Native.cross_check and Native.loaded()
		for index in _planes.size():
			var plane: Dictionary = _planes[index]
			var copy := {}
			var native_says: Array = []
			if checking:
				if _kernel == null:
					_kernel = Native.make("WorldKernel")
				copy = plane.duplicate()
				native_says = _kernel.check_plane(copy, delta, tick + index, shifted, player != null,
						player.global_position if player != null else Vector3.ZERO, Origin.offset, terrain_kernel)
				_hw_call = ""
				_hw_placed = null
			var step := _step(plane, delta, tick + index, shifted)
			if step >= 0.0:
				_run_plane(plane, step, shifted)
			if checking:
				Native.cross_planes += 1
				var same: bool = native_says[0] == step and native_says[1] == _hw_call
				if same and _hw_call == "" and step >= 0.0:
					same = native_says[2] == _hw_placed
					for key in ["at", "heading", "bank", "owed"]:
						if plane.get(key) != copy.get(key):
							same = false
				if not same:
					Native.note_difference("plane: native %s, GDScript %s" % [str(native_says), str([step, _hw_call, _hw_placed])])
	Profiler.add("traffic (town cars and planes)", moving)
	var highway := Profiler.start()
	var you := player.global_position if player != null else Vector3.ZERO
	if Native.active() and not Native.cross_check and highways != null:
		# The same loop in C++ (native.gd): it calls back here as the GDScript does.
		if _kernel == null:
			_kernel = Native.make("WorldKernel")
		_kernel.run_highway(_fast, delta, tick, shifted, player != null, you, Origin.offset, highways, self)
	else:
		var checking := Native.cross_check and Native.loaded() and highways != null
		if checking and _kernel == null:
			_kernel = Native.make("WorldKernel")
		for index in range(_fast.size() - 1, -1, -1):
			var car: Dictionary = _fast[index]
			if car.has("driver"):
				# Staggered, so the real cars don't all decide on the same tick.
				var owed := float(car.get("drive_owed", 0.0)) + delta
				if (tick + index) % DRIVE_EVERY != 0:
					car["drive_owed"] = owed
					continue
				car["drive_owed"] = 0.0
				if not _drive_real(car, owed):
					_drop_fast(index)
				continue
			var copy: Dictionary = {}
			var native_says: Array = []
			if checking:
				copy = car.duplicate()
				native_says = _kernel.check_highway_car(copy, delta, tick + index, shifted, player != null, you,
						Origin.offset, highways)
				_hw_call = ""
				_hw_placed = null
			var step := _step(car, delta, tick + index, shifted, 2)
			if step < 0.0:
				if checking:
					_cross_check_highway(native_says, copy, car, step, true)
				continue
			var kept := _drive(car, step, shifted)
			if checking:
				_cross_check_highway(native_says, copy, car, step, kept)
			if not kept:
				_drop_fast(index)
	Profiler.add("traffic (highway cars)", highway)
	_hit_timer -= delta
	if _hit_timer <= 0.0 and wanted != null:
		_hit_timer = 0.1
		_check_hits()
	_swap_timer -= delta
	if _swap_timer <= 0.0:
		_swap_timer = 0.25
		var began := Profiler.start()
		_swap()
		Profiler.add("traffic (swaps)", began)


## Ramming: your build running into a town or highway car at speed is a
## crime (wanted.gd); if a highway car you rammed is wrecked within a few
## seconds, so is that.
func _check_hits() -> void:
	var aim: Dictionary = wanted.you()
	if str(aim.get("kind", "none")) not in ["ride", "test"]:
		return
	var you: Vector3 = aim["position"]
	var your_velocity: Vector3 = aim["velocity"]
	if your_velocity.length() < 7.0:
		return
	var reach: float = float(aim.get("radius", 4.0)) + 4.5
	for list in [_cars, _fast]:
		for car in list:
			var body: Variant = car.get("body", null)
			if body == null or not is_instance_valid(body):
				continue
			var at: Vector3 = (body as Node3D).global_position
			if at.distance_to(you) > reach or (at - you).dot(your_velocity) <= 0.0:
				continue
			car["hit_at"] = Time.get_ticks_msec() / 1000.0
			wanted.report("hit_car", "car%d" % (body as Object).get_instance_id(), at)


## How far to move a car or plane this tick: the tick's time and any it was
## owed, or -1 to leave it for now (far away, and not its turn; or, with
## `near_every` above 1, near but not its turn either).
func _step(mover: Dictionary, delta: float, turn: int, shifted: bool, near_every: int = 1) -> float:
	var owed: float = mover.get("owed", 0.0)
	if not shifted and player != null and owed < 0.1:
		var body: Node3D = mover["body"]
		if is_instance_valid(body):
			var far := body.global_position.distance_squared_to(player.global_position) > FAR * FAR
			if turn % (FAR_EVERY if far else near_every) != 0:
				mover["owed"] = owed + delta
				return -1.0
	mover["owed"] = 0.0
	return delta + owed


func _clear() -> void:
	for index in range(_cars.size() - 1, -1, -1):
		_drop_car(index)
	for index in range(_fast.size() - 1, -1, -1):
		_drop_fast(index)
	for item in _wrecks:
		_despawn_real((item as Dictionary)["spawner"])
	_wrecks.clear()
	_turning.clear()
	for item in _planes:
		var plane: Dictionary = item
		(plane["body"] as Node).queue_free()
	_planes.clear()


# --- Cars --------------------------------------------------------------------------

func _top_up_cars() -> void:
	if player == null or roads.lines.is_empty():
		return
	var here := Origin.to_map(player.global_position)
	var spot := Vector2(here.x, here.z)
	_nearby_timer -= 1.0
	if _nearby_timer <= 0.0:
		_nearby_timer = 4.0
		_nearby.clear()
		for index in roads.lines.size():
			if roads.is_highway(index):
				continue   # highway traffic keeps to its lanes: see below
			var stretch: PackedVector3Array = roads.lines[index]
			for probe in [stretch[0], stretch[stretch.size() >> 1], stretch[stretch.size() - 1]]:
				if Vector2(probe.x, probe.z).distance_to(spot) < CAR_FAR + 500.0:
					_nearby.append(index)
					break
	if _nearby.is_empty():
		return
	for attempt in 4:
		if _cars.size() >= MAX_CARS:
			return
		# A random highway point a fair way off.
		var line_index: int = _nearby[_random.randi() % _nearby.size()]
		var line: PackedVector3Array = roads.lines[line_index]
		var index: int = _random.randi() % line.size()
		var distance := Vector2(line[index].x, line[index].z).distance_to(spot)
		if distance < CAR_NEAR or distance > CAR_FAR:
			continue
		var route: PackedVector3Array = roads.route_from(line_index, index, _random.randf() < 0.5, 7000.0)
		if route.size() < 4:
			continue
		_add_car(route)


func _add_car(route: PackedVector3Array) -> void:
	var body := AnimatableBody3D.new()
	body.sync_to_physics = true
	body.collision_layer = Units.LAYER_BODIES
	body.collision_mask = 0
	var shape := BoxShape3D.new()
	shape.size = Vector3(1.9, 1.5, 4.5)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	collider.position = Vector3(0.0, 0.85, 0.0)
	body.add_child(collider)
	var shown := MeshInstance3D.new()
	shown.mesh = _car_meshes[_random.randi() % _car_meshes.size()]
	body.add_child(shown)
	var sound := Sound.make_loop("car_loop", "Machines")
	if sound != null:
		sound.unit_size = 6.0
		sound.max_distance = 180.0
		sound.volume_db = -6.0
		sound.pitch_scale = _random.randf_range(0.85, 1.2)
		body.add_child(sound)
	add_child(body)
	if sound != null:
		sound.play()
	var cruise := _random.randf_range(20.0, 29.0)
	var car := {"body": body, "route": route, "along": Roads.distances(route), "at": 0.0,
			"speed": cruise, "cruise": cruise, "blocked": false}
	_place_car(car, true)
	_cars.append(car)


func _drop_car(index: int) -> void:
	var car: Dictionary = _cars[index]
	if is_instance_valid(car["body"]):
		(car["body"] as Node).queue_free()
	_cars.remove_at(index)


## Drives one car on. False when it should go (the road ended, or it is far away).
func _run_car(car: Dictionary, delta: float, look: bool, shifted: bool) -> bool:
	var body: AnimatableBody3D = car["body"]
	if not is_instance_valid(body):
		return false
	var along: PackedFloat32Array = car["along"]
	if float(car["at"]) >= along[along.size() - 1] - 1.0:
		return false
	if player != null and body.global_position.distance_to(player.global_position) > CAR_DROP:
		return false
	if look:
		car["blocked"] = _blocked(body)
	var wanted: float = 0.0 if bool(car["blocked"]) else float(car["cruise"])
	var rate := 7.0 if wanted < float(car["speed"]) else 2.5
	car["speed"] = move_toward(float(car["speed"]), wanted, rate * delta)
	car["at"] = float(car["at"]) + float(car["speed"]) * delta
	body.sync_to_physics = not shifted
	_place_car(car, false)
	return true


func _place_car(car: Dictionary, first: bool) -> void:
	var picked: Array = Roads.sample(car["route"], car["along"], float(car["at"]))
	var point: Vector3 = picked[0]
	var ahead: Array = Roads.sample(car["route"], car["along"], float(car["at"]) + 4.0)
	var direction: Vector3 = ((ahead[0] as Vector3) - point)
	if direction.length() < 0.01:
		direction = picked[1]
	direction = direction.normalized()
	var right := direction.cross(Vector3.UP).normalized()
	var place := Origin.to_world(point + right * LANE + Vector3(0.0, 0.05, 0.0))
	var turn := Basis.looking_at(direction, Vector3.UP)
	var body: AnimatableBody3D = car["body"]
	if first:
		body.global_transform = Transform3D(turn, place)
	else:
		body.global_transform = Transform3D(turn, place)


## Something in the way, up to 25 m ahead in its lane.
func _blocked(body: AnimatableBody3D) -> bool:
	var front := body.global_transform.basis.z * -1.0
	var from := body.global_position + Vector3(0.0, 1.0, 0.0) + front * 2.6
	var query := PhysicsRayQueryParameters3D.create(from, from + front * 25.0, Units.LAYER_BODIES | Units.LAYER_PLAYER)
	query.exclude = [body.get_rid()]
	return not body.get_world_3d().direct_space_state.intersect_ray(query).is_empty()


# --- Highway traffic ------------------------------------------------------------------

func _highway_target() -> int:
	return HIGHWAY_CARS_BUSY if busy else HIGHWAY_CARS


func _top_up_highway() -> void:
	if highways == null or player == null or highways.roads.is_empty():
		return
	var here := Origin.to_map(player.global_position)
	var spot := Vector2(here.x, here.z)
	var far := BUSY_FAR if busy else HIGHWAY_FAR
	_spots_timer -= 0.4
	if _spots_timer <= 0.0:
		_spots_timer = 3.0
		_spots.clear()
		for road_index in highways.roads.size():
			var road: Dictionary = highways.roads[road_index]
			var points: PackedVector3Array = road["points"]
			var step: float = road["step"]
			for i in range(0, Highways.segment_count(road), 6):
				var d := Vector2(points[i].x, points[i].z).distance_to(spot)
				if d > HIGHWAY_NEAR and d < far:
					_spots.append([road_index, float(i) * step])
	if _spots.is_empty():
		return
	for attempt in 3:
		if _fast.size() >= _highway_target():
			return
		var picked: Array = _spots[_random.randi() % _spots.size()]
		var road_index: int = picked[0]
		var road: Dictionary = highways.roads[road_index]
		var at: float = float(picked[1]) + _random.randf() * 60.0
		if not road["closed"] and (at < 40.0 or at > Highways.length_of(road) - 40.0):
			continue
		var way := 1 if _random.randf() < 0.5 else -1
		var lanes: int = road["lanes"]
		var lorry := _random.randf() < LORRY_SHARE
		var lane := lanes - 1 - _random.randi() % mini(2, lanes) if lorry else _random.randi() % lanes
		if _lane_taken(road_index, way, lane, at, 45.0):
			continue
		_add_highway_car(road_index, way, lane, at, lorry)


func _lane_taken(road_index: int, way: int, lane: int, at: float, room: float) -> bool:
	var road: Dictionary = highways.roads[road_index]
	var total := Highways.length_of(road)
	for item in _fast:
		var car: Dictionary = item
		if int(car["road"]) != road_index or int(car["way"]) != way or int(car["lane"]) != lane:
			continue
		var gap := float(car["at"]) - at
		if road["closed"]:
			gap = wrapf(gap, -total * 0.5, total * 0.5)
		if absf(gap) < room:
			return true
	return false


## A car (or a lorry) on highway `road_index`, going `way` (+1 along its
## points, -1 against), in `lane` (0 = inside), `at` metres along.
func _add_highway_car(road_index: int, way: int, lane: int, at: float, lorry: bool) -> void:
	var road: Dictionary = highways.roads[road_index]
	var model: String = _kit.pick(lorry, _random) if _kit != null else ""
	var info: Dictionary = _kit.models.get(model, {}) if _kit != null else {}
	var lanes: int = road["lanes"]
	var cruise := _random.randf_range(23.0, 27.0) if lorry \
			else _random.randf_range(28.0, 33.0) + float(lanes - 1 - lane) * 2.2 + _random.randf_range(0.0, 2.0)
	var car := {"road": road_index, "way": way, "lane": lane, "lateral": highways.lane_offset(lane),
			"at": at, "speed": cruise, "cruise": cruise, "target": cruise, "lorry": lorry,
			"length": float(info.get("length", 16.5 if lorry else 4.5)), "change": _random.randf_range(1.0, 4.0),
			"drift": 0.0, "model": model, "id": _next_id,
			"paint": TrafficCars.PAINTS[_random.randi() % TrafficCars.PAINTS.size()],
			"loud": lorry or _random.randf() < 0.35,
			"exit": road["closed"] and _random.randf() < (0.05 if lorry else 0.15)}
	_next_id += 1
	car["body"] = _rail_body(car)
	_place_fast(car)
	_fast.append(car)


## A car's body on its rails: solid, driven, drawn as its build's parts.
func _rail_body(car: Dictionary) -> AnimatableBody3D:
	var lorry: bool = car["lorry"]
	var info: Dictionary = _kit.models.get(str(car["model"]), {}) if _kit != null else {}
	var body := AnimatableBody3D.new()
	body.sync_to_physics = true
	body.collision_layer = Units.LAYER_BODIES
	body.collision_mask = 0
	body.set_meta("traffic", true)
	var shape := BoxShape3D.new()
	var collider := CollisionShape3D.new()
	collider.shape = shape
	var shown := MeshInstance3D.new()
	if info.is_empty():
		shape.size = Vector3(2.5, 3.9, 16.5) if lorry else Vector3(1.9, 1.5, 4.5)
		collider.position = Vector3(0.0, shape.size.y * 0.5 + 0.1, 0.0)
		shown.mesh = _lorry_mesh if lorry else _car_meshes[_random.randi() % _car_meshes.size()]
	else:
		# The model's rail origin is between its axles on the ground; its nose
		# is "nose" metres ahead of that.
		var length: float = info["length"]
		var height: float = info["height"]
		shape.size = Vector3(float(info["width"]), height - 0.25, length)
		collider.position = Vector3(0.0, 0.25 + shape.size.y * 0.5, -(float(info["nose"]) - length * 0.5))
		shown.mesh = info["mesh"]
		if int(info["paint_surface"]) >= 0:
			shown.set_surface_override_material(int(info["paint_surface"]), _kit.paint_material(car["paint"]))
	body.add_child(collider)
	body.add_child(shown)
	var sound: AudioStreamPlayer3D = null
	if bool(car["loud"]):
		sound = Sound.make_loop("car_loop", "Machines")
	if sound != null:
		_tune_sound(sound, lorry)
		body.add_child(sound)
	add_child(body)
	if sound != null:
		sound.play()
	return body


func _tune_sound(sound: AudioStreamPlayer3D, lorry: bool) -> void:
	sound.unit_size = 9.0 if lorry else 6.0
	sound.max_distance = 220.0
	sound.volume_db = -3.0 if lorry else -6.0
	sound.pitch_scale = _random.randf_range(0.6, 0.75) if lorry else _random.randf_range(0.95, 1.3)


func _drop_fast(index: int) -> void:
	var car: Dictionary = _fast[index]
	if car.has("driver"):
		_despawn_real((car["driver"] as RefCounted).spawner)
	elif is_instance_valid(car["body"]):
		(car["body"] as Node).queue_free()
	car["gone"] = true
	_fast.remove_at(index)


## Drives one highway car on its rails. False when it should go (far from you).
func _drive(car: Dictionary, delta: float, shifted: bool) -> bool:
	var body: AnimatableBody3D = car["body"]
	if not is_instance_valid(body):
		return false
	if player != null and body.global_position.distance_to(player.global_position) > HIGHWAY_DROP:
		return false
	var speed: float = car["speed"]
	var target: float = car["target"]
	if car.has("path"):
		target = minf(target, float(car["path_speed"]))
	var rate := 2.8 if target > speed else (9.0 if target < speed - 6.0 else 5.0)
	speed = move_toward(speed, target, rate * delta)
	car["speed"] = speed
	body.sync_to_physics = not shifted
	if car.has("path"):
		car["path_s"] = float(car["path_s"]) + speed * delta
		if float(car["path_s"]) >= float(car["path_length"]):
			_note_call("_end_path")
			_end_path(car)
		_place_fast(car)
		return true
	var road: Dictionary = highways.roads[int(car["road"])]
	var way: int = car["way"]
	var total := Highways.length_of(road)
	var before: float = car["at"]
	var at := before + float(way) * speed * delta
	if road["closed"]:
		at = fposmod(at, total)
	car["at"] = at
	var want: float = highways.lane_offset(int(car["lane"]))
	var lateral: float = car["lateral"]
	var shift := clampf(want - lateral, -2.0 * delta, 2.0 * delta)
	car["lateral"] = lateral + shift
	car["drift"] = shift / maxf(delta, 0.0001)
	_road_ends(car, road, before)
	_place_fast(car)
	return true


## A real car: its driver drives it. False when it is gone.
func _drive_real(car: Dictionary, delta: float) -> bool:
	var driver: RefCounted = car["driver"]
	if not driver.drive(delta, highways):
		return false
	if driver.wrecked:
		return true   # _swap takes it out of the traffic
	if car.has("path"):
		if driver.path_done():
			_end_path(car)
		return true
	var road: Dictionary = highways.roads[int(car["road"])]
	_road_ends(car, road, float(car.get("was_at", car["at"])))
	car["was_at"] = car["at"]
	return true


## What a car does at the ends of its road and passing the junction.
func _road_ends(car: Dictionary, road: Dictionary, before: float) -> void:
	if car.has("path"):
		return
	var at: float = car["at"]
	var way: int = car["way"]
	if road["closed"]:
		_note_turn_off(car, road, before, at)
		_maybe_turn_off(car, road, before, at)
	elif way < 0 and at <= UTURN_WAIT:
		_note_call("_turn_round")
		_turn_round(car, road)
	elif way > 0 and at >= Highways.length_of(road) - 22.0:
		_note_call("_join_loop")
		_join_loop(car, road)


func _place_fast(car: Dictionary) -> void:
	var body: Node3D = car["body"]
	if car.has("driver") or not is_instance_valid(body):
		return
	var made := Transform3D()
	if car.has("path"):
		var spot := _path_point(car["path"], float(car["path_s"]))
		var ahead := _path_point(car["path"], float(car["path_s"]) + 3.0)
		var heading := Vector3(ahead.x - spot.x, 0.0, ahead.z - spot.z)
		if heading.length() < 0.01:
			heading = -body.global_transform.basis.z
		made = Transform3D(Basis.looking_at(heading.normalized(), Vector3.UP), spot + Vector3(0.0, 0.03, 0.0))
	else:
		var road: Dictionary = highways.roads[int(car["road"])]
		var way: int = car["way"]
		var at: float = car["at"]
		var picked: Array = Highways.sample(road, at)
		var ahead: Array = Highways.sample(road, at + float(way) * 4.0)
		var point: Vector3 = picked[0]
		var forward := (ahead[0] as Vector3) - point
		if forward.length() < 0.01:
			forward = (picked[1] as Vector3) * float(way)
		forward = forward.normalized()
		var right: Vector3 = (picked[2] as Vector3) * float(way)
		var place := point + right * float(car["lateral"]) + Vector3(0.0, 0.03, 0.0)
		var heading := (forward + right * (float(car["drift"]) / maxf(float(car["speed"]), 4.0))).normalized()
		made = Transform3D(Basis.looking_at(heading, Vector3.UP), place)
	(body as AnimatableBody3D).global_transform = Transform3D(made.basis, Origin.to_world(made.origin))
	if _hw_call == "" and _hw_placed == null:
		_hw_placed = Transform3D(made.basis, Origin.to_world(made.origin))


# --- Turns: a car follows a curve from one lane to another --------------------------------

## Sets a car off along a curve (map points) at up to `speed` m/s, and onto
## `then` ({"road", "way", "at", "lane"}) at its end.
func _start_path(car: Dictionary, path: PackedVector3Array, speed: float, then: Dictionary, area: String) -> void:
	_turning[area] = car
	var length := 0.0
	for i in path.size() - 1:
		length += path[i].distance_to(path[i + 1])
	car["path"] = path
	car["path_s"] = 0.0
	car["path_length"] = length
	car["path_speed"] = speed
	car["path_then"] = then
	car["target"] = speed
	car.erase("hold")
	if log_swaps:
		print("traffic: t %.1f %s #%d starts a turn (%s, %.0f m)%s" % [Engine.get_physics_frames() / 240.0, car["model"],
				int(car["id"]), area, length, " real" if car.has("driver") else ""])


func _end_path(car: Dictionary) -> void:
	var then: Dictionary = car["path_then"]
	if log_swaps:
		print("traffic: t %.1f %s #%d ends its turn" % [Engine.get_physics_frames() / 240.0, car["model"], int(car["id"])])
	for key in ["path", "path_s", "path_length", "path_speed", "path_then"]:
		car.erase(key)
	car.erase("join_right")
	car["road"] = then["road"]
	car["way"] = then["way"]
	car["at"] = then["at"]
	car["was_at"] = then["at"]
	car["lane"] = then["lane"]
	car["lateral"] = highways.lane_offset(int(then["lane"]))
	car["drift"] = 0.0
	car["target"] = maxf(float(car["target"]), 10.0)


## True if nobody else is turning in `area` ("uturn" at the island end of
## the bridge road, "junction" where it meets the loop): one car at a time,
## so their curves never cross.
func _area_free(area: String, car: Dictionary) -> bool:
	var other: Dictionary = _turning.get(area, {})
	if other.is_empty() or is_same(other, car) or not other.has("path") or other.has("gone"):
		return true
	# Turning round, the next may start once the last is on its way back.
	return area == "uturn" and _path_progress(other) > 0.6


## How far along its turn a car is, 0 to 1.
func _path_progress(car: Dictionary) -> float:
	if car.has("driver"):
		var path: PackedVector3Array = car["path"]
		return float((car["driver"] as RefCounted)._path_index) / maxf(float(path.size() - 1), 1.0)
	return float(car["path_s"]) / maxf(float(car["path_length"]), 0.1)


## True if no car going `way` on the loop is near enough to `at` to hit one
## crossing its lanes.
func _clear_to_cross(road_index: int, way: int, at: float, car: Dictionary) -> bool:
	var road: Dictionary = highways.roads[road_index]
	for lane in int(road["lanes"]):
		if not _room_at(road_index, way, lane, at, 25.0, 70.0, car, 0.0):
			return false
	return true


## The point `s` metres along a path (past its end, on along its last leg).
static func _path_point(path: PackedVector3Array, s: float) -> Vector3:
	var left := s
	for i in path.size() - 1:
		var step := path[i].distance_to(path[i + 1])
		if step >= left:
			return path[i].lerp(path[i + 1], left / maxf(step, 0.001))
		left -= step
	if path.size() < 2:
		return path[0] if path.size() == 1 else Vector3.ZERO
	var last := path[path.size() - 1]
	return last + (last - path[path.size() - 2]).normalized() * left


## A smooth curve from `from` heading `from_dir` to `to` arriving heading
## `to_dir` (map points and level directions), `count` points.
static func _curve(from: Vector3, from_dir: Vector3, to: Vector3, to_dir: Vector3, count: int = 20) -> PackedVector3Array:
	var reach := from.distance_to(to) * 0.42
	var c1 := from + from_dir * reach
	var c2 := to - to_dir * reach
	var path := PackedVector3Array()
	for i in count + 1:
		var t := float(i) / float(count)
		var u := 1.0 - t
		path.append(from * u * u * u + c1 * 3.0 * u * u * t + c2 * 3.0 * u * t * t + to * t * t * t)
	return path


## A lane's middle `at` metres along a road for traffic going `way`.
func _lane_point(road: Dictionary, way: int, lane: int, at: float) -> Vector3:
	var picked: Array = Highways.sample(road, at)
	return (picked[0] as Vector3) + (picked[2] as Vector3) * (float(way) * highways.lane_offset(lane))


## True if nobody in `lane` going `way` on a highway is within `ahead`
## metres in front of `at` or `behind` metres behind it; behind, more for a
## car coming up faster than `speed` (the speed of the one pulling in), so
## it has room to slow down.
func _room_at(road_index: int, way: int, lane: int, at: float, ahead: float, behind: float, skip: Dictionary = {},
		speed: float = INF) -> bool:
	var road: Dictionary = highways.roads[road_index]
	var total := Highways.length_of(road)
	for item in _fast:
		var other: Dictionary = item
		if is_same(other, skip) or int(other["road"]) != road_index or int(other["way"]) != way:
			continue
		if int(other["lane"]) != lane and absf(float(other["lateral"]) - highways.lane_offset(lane)) > 2.9:
			continue
		var gap := (float(other["at"]) - at) * float(way)
		if road["closed"]:
			gap = wrapf(gap, -total * 0.5, total * 0.5)
		var closing := maxf(float(other["speed"]) - speed, 0.0) if speed < INF else 0.0
		var room_behind := behind + closing * closing / 10.0 + closing
		if gap < ahead + float(other["length"]) * 0.5 and gap > -room_behind - float(other["length"]) * 0.5:
			return false
	return true


## Where the Wild Horse junction is on a loop, for a car going `way` at
## `at`: [metres ahead to it (or -1 if none), true if it is on the right].
func _junction_ahead(road: Dictionary, way: int, at: float) -> Array:
	for item in road["junctions"]:
		var junction: Dictionary = item
		var there := float(junction["at"]) * float(road["step"])
		var ahead := fposmod((there - at) * float(way), Highways.length_of(road))
		return [ahead, int(junction["side"]) * way > 0]
	return [-1.0, false]


## Loop cars passing the Wild Horse junction: those heading for the island
## (and now and then one that wasn't) turn off, from the outside lane if it
## is on their right, from the inside lane through the gap in the barrier
## if it is on their left, on a curve onto the bridge road.
## The cross-check's note of the first call _drive makes into this script.
func _note_call(method: String) -> void:
	if _hw_call == "":
		_hw_call = method


## _maybe_turn_off only does anything where the car crosses a junction this
## tick: noted for the cross-check, as the native kernel calls it only then.
func _note_turn_off(car: Dictionary, road: Dictionary, before: float, at: float) -> void:
	if not Native.cross_check or absf(at - before) > 50.0:
		return
	for item in road["junctions"]:
		var junction: Dictionary = item
		var link_index := int(junction.get("road", -1))
		if link_index < 0 or link_index >= highways.roads.size():
			continue
		var there := float(junction["at"]) * float(road["step"])
		if (before - there) * (at - there) > 0.0:
			continue
		_note_call("_maybe_turn_off")
		return


## The cross-check of one rail car (Build 75): the native kernel's _step and
## _drive on a copy of it against the GDScript's on the car itself.
func _cross_check_highway(native_says: Array, copy: Dictionary, car: Dictionary, step: float, kept: bool) -> void:
	Native.cross_highway += 1
	var mine := [step, kept, _hw_call if step >= 0.0 else "", _hw_placed if step >= 0.0 else null]
	var same: bool = native_says.size() == 4 and native_says[0] == mine[0] and native_says[1] == mine[1] \
			and native_says[2] == mine[2]
	if same and mine[2] == "":
		same = native_says[3] == mine[3]
		for key in ["speed", "at", "lateral", "drift", "path_s", "owed"]:
			if car.get(key) != copy.get(key):
				same = false
	if not same:
		Native.note_difference("highway car %s: native %s, GDScript %s" % [str(car.get("id")), str(native_says), str(mine)])


func _maybe_turn_off(car: Dictionary, road: Dictionary, before: float, at: float) -> void:
	if absf(at - before) > 50.0:
		return
	for item in road["junctions"]:
		var junction: Dictionary = item
		var link_index := int(junction.get("road", -1))
		if link_index < 0 or link_index >= highways.roads.size():
			continue
		var there := float(junction["at"]) * float(road["step"])
		if (before - there) * (at - there) > 0.0:
			continue
		var way: int = car["way"]
		var lanes: int = road["lanes"]
		var on_right := int(junction["side"]) * way > 0
		var lane: int = car["lane"]
		var chance := 1.0 if bool(car["exit"]) else 0.1
		if not ((on_right and lane == lanes - 1) or (not on_right and lane == 0)) or _random.randf() >= chance:
			continue
		var link: Dictionary = highways.roads[link_index]
		var link_lane := int(link["lanes"]) - 1 if on_right or bool(car["lorry"]) else 0
		var land := Highways.length_of(link) - 30.0
		if not _area_free("junction", car) or not _room_at(link_index, -1, link_lane, land, 25.0, 15.0, car, 12.0):
			continue
		var road_index: int = car["road"]
		if not on_right and not _clear_to_cross(road_index, -way, there, car):
			continue
		var from := _lane_point(road, way, lane, at)
		var from_dir: Vector3 = (Highways.sample(road, at)[1] as Vector3) * float(way)
		var to := _lane_point(link, -1, link_lane, land)
		var to_dir: Vector3 = -(Highways.sample(link, land)[1] as Vector3)
		_start_path(car, _curve(from, from_dir, to, to_dir), 11.0 if on_right else 9.0,
				{"road": link_index, "way": -1, "at": land, "lane": link_lane}, "junction")
		car["exit"] = false
		return


## A car near the island end of the bridge road turns round across the
## start of the road (no barrier there), when the lane going back is clear;
## until then it waits.
func _turn_round(car: Dictionary, road: Dictionary) -> void:
	var lanes: int = road["lanes"]
	var back_lane := lanes - 1
	var road_index: int = car["road"]
	if not _area_free("uturn", car) or not _room_at(road_index, 1, back_lane, UTURN_AT, 25.0, 25.0, car, 6.0):
		car["hold"] = true
		if not car.has("driver"):
			car["speed"] = 0.0
			car["target"] = 0.0
		return
	var r1: float = highways.lane_offset(int(car["lane"]))
	var r2: float = highways.lane_offset(back_lane)
	var radius := (r1 + r2) * 0.5
	var start: float = maxf(float(car["at"]), UTURN_AT + 0.5)
	var path := PackedVector3Array()
	path.append(_lane_point(road, -1, int(car["lane"]), start))
	for i in 17:
		var turn := PI * float(i) / 16.0
		var u := UTURN_AT - radius * sin(turn)
		var v := -cos(turn) * lerpf(r1, r2, float(i) / 16.0)   # right of the road's middle
		var picked: Array = Highways.sample(road, maxf(u, 0.5))
		path.append((picked[0] as Vector3) + (picked[2] as Vector3) * v)
	path.append(_lane_point(road, 1, back_lane, UTURN_AT + 12.0))
	_start_path(car, path, 5.5, {"road": road_index, "way": 1, "at": UTURN_AT + 12.0, "lane": back_lane}, "uturn")


## A car at the loop end of the bridge road turns onto the loop, right onto
## the near side or left through the gap onto the far side, on a curve.
func _join_loop(car: Dictionary, link: Dictionary) -> void:
	var road_index := -1
	var junction: Dictionary = {}
	for index in highways.roads.size():
		var road: Dictionary = highways.roads[index]
		for item in road["junctions"]:
			if int((item as Dictionary).get("road", -1)) == int(car["road"]):
				road_index = index
				junction = item
	if road_index < 0:
		return
	var start: float = car["at"]
	var loop: Dictionary = highways.roads[road_index]
	var there := float(junction["at"]) * float(loop["step"])
	if not car.has("join_right"):
		car["join_right"] = _random.randf() < 0.6
	var right_turn: bool = car["join_right"]
	var way := int(junction["side"]) * (1 if right_turn else -1)
	var lane := int(loop["lanes"]) - 1 if right_turn or bool(car["lorry"]) else 0
	var land := fposmod(there + float(way) * 35.0, Highways.length_of(loop))
	var free := _area_free("junction", car) and _room_at(road_index, way, lane, land, 30.0, 45.0, car, 10.0)
	if free and not right_turn:
		free = _clear_to_cross(road_index, -way, there, car)
	if not free:
		# Wait at the end of the road for a gap.
		car["hold"] = true
		if not car.has("driver"):
			car["speed"] = 0.0
			car["target"] = 0.0
		return
	var from := _lane_point(link, 1, int(car["lane"]), start)
	var from_dir: Vector3 = Highways.sample(link, start)[1]
	var to := _lane_point(loop, way, lane, land)
	var to_dir: Vector3 = (Highways.sample(loop, land)[1] as Vector3) * float(way)
	_start_path(car, _curve(from, from_dir, to, to_dir), 10.0 if right_turn else 8.0,
			{"road": road_index, "way": way, "at": land, "lane": lane}, "junction")


# --- Real cars near you ------------------------------------------------------------------

## Makes highway cars near you real, puts those that have gone further off
## back on their rails, and clears wrecks once you have left them behind.
func _swap() -> void:
	if player == null or _kit == null or _kit.models.is_empty():
		return
	var fleet := _fleet()
	if fleet == null:
		return
	if not _warmed:
		_warm_models(fleet)
	var here := player.global_position
	# Crashed real cars leave the traffic and become wrecks.
	for index in range(_fast.size() - 1, -1, -1):
		var car: Dictionary = _fast[index]
		if car.has("driver") and bool((car["driver"] as RefCounted).wrecked):
			_wrecks.append({"spawner": (car["driver"] as RefCounted).spawner, "driver": car["driver"]})
			if wanted != null and float(car.get("hit_at", -1.0e9)) > Time.get_ticks_msec() / 1000.0 - 8.0:
				var chassis: Variant = (car["driver"] as RefCounted).chassis
				if is_instance_valid(chassis):
					wanted.report("wreck_car", "car%d" % int(car["id"]), (chassis as Node3D).global_position)
			if log_swaps:
				var chassis: Variant = (car["driver"] as RefCounted).chassis
				print("traffic: t %.1f wrecked %s #%d (%s) at map %s" % [Engine.get_physics_frames() / 240.0, car["model"], int(car["id"]), (car["driver"] as RefCounted).why,
						str(Origin.to_map((chassis as Node3D).global_position).snapped(Vector3.ONE * 0.1)) if is_instance_valid(chassis) else "?"])
				for line in (car["driver"] as RefCounted).trail:
					print("traffic:     ", line)
			car["gone"] = true
			_fast.remove_at(index)
	for index in range(_wrecks.size() - 1, -1, -1):
		var wreck: Dictionary = _wrecks[index]
		var chassis: Variant = (wreck["driver"] as RefCounted).chassis
		var far := not is_instance_valid(chassis) or (chassis as Node3D).global_position.distance_to(here) > WRECK_FAR
		if far or (_wrecks.size() > MAX_WRECKS and index == 0):
			_despawn_real(wreck["spawner"])
			_wrecks.remove_at(index)
	# Real cars gone far: back on their rails.
	_real_count = 0
	for item in _fast:
		var car: Dictionary = item
		if not car.has("driver"):
			continue
		var chassis: Variant = (car["driver"] as RefCounted).chassis
		if is_instance_valid(chassis) and (chassis as Node3D).global_position.distance_to(here) > REAL_FAR \
				and not car.has("path"):
			_make_rail(car, fleet)
		else:
			_real_count += 1
	# Fewer real cars if the game is slowing, more again once it isn't (not
	# in tests that compare two runs, which may run at any speed).
	if adaptive and not Native.repeatable:
		_fps = lerpf(_fps, float(Engine.get_frames_per_second()), 0.25)
		_fps_wait -= 0.25
		if _fps_wait <= 0.0:
			if _fps < 45.0 and max_real > 2:
				max_real -= 1
				_fps_wait = 2.0
			elif _fps > 55.0 and max_real < MAX_REAL:
				max_real += 1
				_fps_wait = 4.0
	var farthest := _farthest_real(here)
	if _real_count > max_real and not farthest.is_empty():
		_make_rail(farthest[1], fleet)
		_real_count -= 1
		farthest = _farthest_real(here)
	# Rail cars come near: real, the nearest first (one at a time: each
	# takes a moment to build).
	var near: Array = []
	for item in _fast:
		var car: Dictionary = item
		if car.has("driver") or car.has("path") or str(car.get("model", "")) == "":
			continue
		var body: Variant = car["body"]
		if not is_instance_valid(body):
			continue
		var d := (body as Node3D).global_position.distance_to(here)
		if d < REAL_NEAR:
			near.append([d, car])
	near.sort_custom(func(x: Array, y: Array) -> bool: return float(x[0]) < float(y[0]))
	# All real already, but one much nearer than the farthest real one: swap them.
	if _real_count >= max_real and max_real > 0 and not near.is_empty() and not farthest.is_empty() \
			and float(near[0][0]) < float(farthest[0]) - 60.0:
		_make_rail(farthest[1], fleet)
		_real_count -= 1
	for pair in near:
		if _real_count >= max_real:
			break
		if _make_real(pair[1], fleet):
			_real_count += 1
			break


## Build 100: builds each traffic model once as a real car, far below the
## map, and takes it apart again in the same call, as the game loads
## (setup; or before the first swap, if the fleet wasn't there yet). The first car of a model used to cost about three times a
## later one (about 18 ms against 6 on the cloud computer), in a single
## frame: working out its weld groups (Spawner._weld_cache), its part
## meshes and shapes (PartLibrary), its looks in every paint
## (MaterialLibrary) and the like, all kept for every later car. Now they
## are made here, while the game loads. Nothing of the warming car is left:
## it is freed at once, so no physics step ever sees it, and nothing it did
## touches the traffic's own random numbers. Every later car is built exactly
## as before, from the same caches.
func _warm_models(fleet: Node) -> void:
	_warmed = true
	if not warm_models:
		return
	var started := Time.get_ticks_usec()
	var below := Transform3D(Basis.IDENTITY, Vector3(0.0, -20000.0, 0.0))
	for key in _kit.models:
		var name: String = key
		var model: Dictionary = _kit.models[name]
		# Its looks in every paint (MaterialLibrary caches them by colour).
		var records: Dictionary = model["records"]
		for uid in records:
			var record: Dictionary = records[uid]
			if record["color"] is Color and (record["color"] as Color).is_equal_approx(TrafficCars.PAINT):
				for paint in TrafficCars.PAINTS:
					MaterialLibrary.surface(str(record["material"]), paint)
		var frame: Node3D = _kit.frame_for(name, TrafficCars.PAINTS[0], below)
		add_child(frame)
		var spawner: Node3D = fleet.spawn_traffic(frame)
		remove_child(frame)
		frame.free()
		if spawner == null:
			continue
		var combat: Node = null
		for item in fleet.traffic:
			if (item as Dictionary)["spawner"] == spawner:
				combat = (item as Dictionary)["combat"]
		fleet.despawn_traffic(spawner)
		# Gone now, not at the end of the frame: no physics step runs with it.
		if is_instance_valid(spawner):
			spawner.free()
		if combat != null and is_instance_valid(combat):
			combat.free()
	warm_usec = Time.get_ticks_usec() - started
	if log_swaps:
		print("traffic: warmed %d models in %.1f ms" % [_kit.models.size(), warm_usec / 1000.0])


## The real car farthest from `here` that isn't turning: [metres, car], or [].
func _farthest_real(here: Vector3) -> Array:
	var found: Array = []
	for item in _fast:
		var car: Dictionary = item
		if car.has("driver") and not car.has("path") and is_instance_valid((car["driver"] as RefCounted).chassis):
			var d := ((car["driver"] as RefCounted).chassis as Node3D).global_position.distance_to(here)
			if found.is_empty() or d > float(found[0]):
				found = [d, car]
	return found


func _fleet() -> Node:
	if get_parent() == null:
		return null
	var fleet := get_parent().get_node_or_null("Fleet")
	return fleet if fleet != null and fleet.has_method("spawn_traffic") else null


## A rail car becomes a real one, where it is, going as fast as it was.
func _make_real(car: Dictionary, fleet: Node) -> bool:
	var started := Time.get_ticks_usec()
	var body: AnimatableBody3D = car["body"]
	_place_fast(car)
	var place := body.global_transform
	if _crowded(body):
		return false
	var speed: float = car["speed"]
	var model: Dictionary = _kit.models[str(car["model"])]
	var frame: Node3D = _kit.frame_for(str(car["model"]), car["paint"], place)
	# The rail body goes first, so the build doesn't spawn inside it.
	remove_child(body)
	body.free()
	add_child(frame)
	var spawner: Node3D = fleet.spawn_traffic(frame)
	remove_child(frame)
	frame.free()
	if spawner == null:
		car["body"] = _rail_body(car)
		_place_fast(car)
		return false
	var driver: RefCounted = TrafficDriver.new()
	driver.keep_trail = log_swaps
	driver.start(spawner, model, car, speed)
	car["driver"] = driver
	car["was_at"] = car["at"]
	slowest_swap = maxi(slowest_swap, Time.get_ticks_usec() - started)
	if log_swaps:
		print("traffic: t %.1f real %s #%d road %d way %d lane %d at %.0f%s, %.1f m/s, at map %s" % [
				Engine.get_physics_frames() / 240.0, car["model"], int(car["id"]),
				int(car["road"]), int(car["way"]), int(car["lane"]), float(car["at"]), " (held)" if car.has("hold") else "",
				speed, str(Origin.to_map(place.origin).snapped(Vector3.ONE * 0.1))])
	if bool(car["loud"]) and is_instance_valid(driver.chassis):
		var sound := Sound.make_loop("car_loop", "Machines")
		if sound != null:
			_tune_sound(sound, bool(car["lorry"]))
			driver.chassis.add_child(sound)
			sound.play()
	return true


## True if a rail car's box overlaps another body (a real car, a wreck, your
## machine, another rail car): it can't become real in there.
func _crowded(body: AnimatableBody3D) -> bool:
	var collider: CollisionShape3D = null
	for child in body.get_children():
		if child is CollisionShape3D:
			collider = child
	if collider == null:
		return false
	var query := PhysicsShapeQueryParameters3D.new()
	var box := BoxShape3D.new()
	box.size = (collider.shape as BoxShape3D).size + Vector3(0.6, 0.0, 1.0)
	query.shape = box
	query.transform = body.global_transform * collider.transform
	query.collision_mask = Units.LAYER_BODIES | Units.LAYER_PLAYER
	query.exclude = [body.get_rid()]
	return not body.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


## A real car goes back on its rails, where it now is along its road.
func _make_rail(car: Dictionary, fleet: Node) -> void:
	var driver: RefCounted = car["driver"]
	var road: Dictionary = highways.roads[int(car["road"])]
	if is_instance_valid(driver.chassis):
		var placed: Array = driver.where_on(road)
		car["at"] = placed[0]
		car["lateral"] = float(placed[1]) * float(car["way"])
		car["speed"] = maxf(float(car["speed"]), 0.0)
	car["drift"] = 0.0
	fleet.despawn_traffic(driver.spawner)
	car.erase("driver")
	car["body"] = _rail_body(car)
	_place_fast(car)


func _despawn_real(spawner: Variant) -> void:
	var fleet := _fleet()
	if fleet != null and spawner != null and is_instance_valid(spawner):
		fleet.despawn_traffic(spawner)


## Every highway driver looks about and decides: how fast, and which lane.
func _think() -> void:
	if highways == null or _fast.is_empty():
		return
	# The cars on each carriageway in order along it, so each driver need
	# only look at the few nearest.
	var groups: Dictionary = {}
	for item in _fast:
		var car: Dictionary = item
		var key := int(car["road"]) * 2 + (1 if int(car["way"]) > 0 else 0)
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append(car)
	for key in groups:
		var list: Array = groups[key]
		list.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
			return float(x["at"]) * float(x["way"]) < float(y["at"]) * float(y["way"]))
		for place in list.size():
			if not (list[place] as Dictionary).has("path"):
				_think_car(list, place)


## One driver: the nearest cars ahead and behind in its lane and the lanes
## either side (from `list`, its carriageway in order), then speed and lane.
func _think_car(list: Array, place: int) -> void:
	var car: Dictionary = list[place]
	var road_index: int = car["road"]
	var road: Dictionary = highways.roads[road_index]
	var total := Highways.length_of(road)
	var closed: bool = road["closed"]
	var way: int = car["way"]
	var lanes: int = road["lanes"]
	var lane: int = car["lane"]
	var speed: float = car["speed"]
	var cruise: float = car["cruise"]
	var ahead := [INF, INF, INF]
	var ahead_speed := [0.0, 0.0, 0.0]
	var behind := [INF, INF, INF]
	var behind_speed := [0.0, 0.0, 0.0]
	var count := list.size()
	for direction in [1, -1]:
		for step in range(1, count):
			var other_place: int = place + step * int(direction)
			if closed:
				other_place = posmod(other_place, count)
			elif other_place < 0 or other_place >= count:
				break
			if other_place == place:
				break
			var other: Dictionary = list[other_place]
			var gap := (float(other["at"]) - float(car["at"])) * float(way)
			if closed:
				gap = wrapf(gap, -total * 0.5, total * 0.5)
			if absf(gap) > 250.0:
				break
			var half_lengths := (float(car["length"]) + float(other["length"])) * 0.5
			var other_lane: int = other["lane"]
			var other_lateral: float = other["lateral"]
			for k in 3:
				var l := lane - 1 + k
				# In that lane, or partly in it, changing lanes.
				if l != other_lane and absf(other_lateral - highways.lane_offset(l)) > 2.9:
					continue
				if gap >= 0.0:
					if gap - half_lengths < ahead[k]:
						ahead[k] = gap - half_lengths
						ahead_speed[k] = other["speed"]
				elif -gap - half_lengths < behind[k]:
					behind[k] = -gap - half_lengths
					behind_speed[k] = other["speed"]
	# Anything else in the way: you, or your vehicles.
	var seen: Array = _look_ahead(car)
	var gap: float = ahead[1]
	var lead: float = ahead_speed[1]
	if not seen.is_empty() and float(seen[0]) < gap:
		gap = seen[0]
		lead = seen[1]
	var target := cruise
	if not closed:
		# Slow for the end of the road (the turn at the junction, or turning round).
		var to_end := total - 22.0 - float(car["at"]) if way > 0 else float(car["at"]) - UTURN_WAIT
		target = minf(target, sqrt(2.0 * 2.5 * maxf(to_end, 0.0)) + 5.0)
	var safe := 8.0 + speed * 1.3
	if gap < safe:
		target = minf(target, maxf(lead, 0.0) + (gap - safe * 0.55) * 0.5)
	if gap < 4.0 or car.has("hold"):
		target = 0.0
	car.erase("hold")
	car["target"] = maxf(target, 0.0)
	# Lanes.
	car["change"] = float(car["change"]) - THINK
	var settled := absf(float(car["lateral"]) - highways.lane_offset(lane)) < 0.3
	if not settled and (float(ahead[1]) < 2.0 or float(behind[1]) < 2.0):
		# Someone has come alongside in the lane it is moving into: back
		# into the lane it came from.
		var back := lane + (1 if float(car["lateral"]) > highways.lane_offset(lane) else -1)
		if back >= 0 and back < lanes:
			car["lane"] = back
			car["change"] = 2.0
		return
	if float(car["change"]) > 0.0 or not settled:
		return
	var held := gap < 55.0 + speed and lead < cruise - 1.5
	var lowest := lanes - 2 if bool(car["lorry"]) else 0
	var moved := false
	if bool(car["exit"]) and closed:
		# Heading for the island: over to the side the junction is on.
		var junction := _junction_ahead(road, way, float(car["at"]))
		if float(junction[0]) >= 0.0 and float(junction[0]) < 1200.0:
			var toward := 1 if bool(junction[1]) else -1
			var l := lane + toward
			if l >= 0 and l < lanes:
				var k: int = l - lane + 1
				if float(ahead[k]) > 12.0 + maxf(speed - float(ahead_speed[k]), 0.0) * 2.0 \
						and float(behind[k]) > 10.0 + maxf(float(behind_speed[k]) - speed, 0.0) * 2.0:
					car["lane"] = l
					car["change"] = 1.5
			return
	if held:
		for l in [lane - 1, lane + 1]:
			if l < lowest or l >= lanes:
				continue
			var k: int = l - lane + 1
			var room_ahead := float(ahead[k]) > maxf(gap + 15.0, 20.0 + speed * 0.7)
			var room_behind := float(behind[k]) > 14.0 + maxf(float(behind_speed[k]) - speed, 0.0) * 3.0
			if room_ahead and room_behind:
				car["lane"] = l
				car["change"] = _random.randf_range(3.5, 7.0)
				moved = true
				break
	if not moved and not held and lane < lanes - 1 and _random.randf() < 0.08:
		# Keep right when the lane there is clear.
		if float(ahead[2]) > 70.0 + speed and float(behind[2]) > 25.0 and float(ahead_speed[2]) >= cruise - 3.0 \
				or float(ahead[2]) == INF and float(behind[2]) > 25.0:
			car["lane"] = lane + 1
			car["change"] = _random.randf_range(4.0, 9.0)


## A ray straight ahead for anything that is not highway traffic: [metres to
## it, its speed this way], or empty.
func _look_ahead(car: Dictionary) -> Array:
	var body: Variant = car["body"]
	if not is_instance_valid(body) or not (body as Node3D).is_inside_tree():
		return []
	var forward := -(body as Node3D).global_transform.basis.z
	if car.has("driver"):
		forward = (body as Node3D).global_transform.basis.x   # a build's nose is its +X
	var reach := clampf(float(car["speed"]) * 2.2 + 10.0, 25.0, 100.0)
	var from := (body as Node3D).global_position + Vector3(0.0, 0.9, 0.0) + forward * (float(car["length"]) * 0.5 + 0.3)
	var query := PhysicsRayQueryParameters3D.create(from, from + forward * reach, Units.LAYER_BODIES | Units.LAYER_PLAYER)
	query.exclude = [(body as CollisionObject3D).get_rid()]
	var hit := (body as Node3D).get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return []
	var thing: Object = hit["collider"]
	if thing != null and thing.has_meta("traffic"):
		return []
	var moving := 0.0
	if thing is RigidBody3D:
		moving = (thing as RigidBody3D).linear_velocity.dot(forward)
	return [from.distance_to(hit["position"]), moving]


# --- Planes --------------------------------------------------------------------------------

func _add_plane() -> void:
	var from: Array = _airports[_random.randi() % _airports.size()]
	var start: Vector3 = from[0]
	var heading := _random.randf() * TAU
	var body := AnimatableBody3D.new()
	body.sync_to_physics = true
	body.collision_layer = Units.LAYER_BODIES
	body.collision_mask = 0
	for box in [[Vector3(1.6, 1.6, 9.0), Vector3.ZERO], [Vector3(12.0, 0.3, 1.8), Vector3(0.0, 0.3, -0.5)]]:
		var shape := BoxShape3D.new()
		shape.size = box[0]
		var collider := CollisionShape3D.new()
		collider.shape = shape
		collider.position = box[1]
		body.add_child(collider)
	var shown := MeshInstance3D.new()
	shown.mesh = _plane_mesh
	body.add_child(shown)
	var sound := Sound.make_loop("plane_loop", "Machines")
	if sound != null:
		sound.unit_size = 25.0
		sound.max_distance = 3500.0
		sound.pitch_scale = _random.randf_range(0.9, 1.15)
		body.add_child(sound)
	add_child(body)
	if sound != null:
		sound.play()
	var plane := {"body": body, "at": start + Vector3(0.0, _random.randf_range(250.0, 500.0), 0.0),
			"heading": heading, "speed": _random.randf_range(PLANE_SPEED.x, PLANE_SPEED.y), "bank": 0.0}
	_next_destination(plane)
	_planes.append(plane)


func _next_destination(plane: Dictionary) -> void:
	var here: Vector3 = plane["at"]
	for attempt in 8:
		var to: Array = _airports[_random.randi() % _airports.size()]
		var target: Vector3 = to[0]
		if Vector2(target.x, target.z).distance_to(Vector2(here.x, here.z)) > 3000.0:
			# Cruise high enough to clear the ground on the way.
			var highest := maxf(here.y - 300.0, target.y)
			for step in 12:
				var spot := here.lerp(target, float(step) / 11.0)
				highest = maxf(highest, terrain.height_at(spot.x, spot.z))
			plane["target"] = Vector3(target.x, highest + _random.randf_range(250.0, 450.0), target.z)
			return
	plane["target"] = here + Vector3(cos(float(plane["heading"])), 0.0, sin(float(plane["heading"]))) * 5000.0


func _run_plane(plane: Dictionary, delta: float, shifted: bool) -> void:
	var at: Vector3 = plane["at"]
	var target: Vector3 = plane["target"]
	var flat := Vector2(target.x - at.x, target.z - at.z)
	if flat.length() < 900.0:
		_note_call("_next_destination")
		_next_destination(plane)
		return
	var wanted := flat.angle()
	var heading: float = plane["heading"]
	var turn := clampf(wrapf(wanted - heading, -PI, PI), -deg_to_rad(4.0) * delta, deg_to_rad(4.0) * delta)
	heading += turn
	plane["heading"] = heading
	plane["bank"] = lerpf(float(plane["bank"]), clampf(turn / maxf(delta, 0.0001) * 6.0, -0.6, 0.6), 1.0 - exp(-delta * 2.0))
	var speed: float = plane["speed"]
	var forward := Vector3(cos(heading), 0.0, sin(heading))
	var climb := clampf(target.y - at.y, -6.0, 6.0)
	at += forward * speed * delta + Vector3(0.0, climb * delta, 0.0)
	# Never into the ground.
	var ground: float = terrain.height_at(at.x, at.z)
	at.y = maxf(at.y, maxf(ground, MapInfo.LAKE_Y) + 120.0)
	plane["at"] = at
	var body: AnimatableBody3D = plane["body"]
	body.sync_to_physics = not shifted
	var pitch_dir := (forward * speed + Vector3(0.0, climb, 0.0)).normalized()
	var basis := Basis.looking_at(pitch_dir, Vector3.UP) * Basis(Vector3.FORWARD, float(plane["bank"]))
	body.global_transform = Transform3D(basis, Origin.to_world(at))
	if _hw_call == "" and _hw_placed == null:
		_hw_placed = Transform3D(basis, Origin.to_world(at))


# --- Models --------------------------------------------------------------------------------

## A saloon car, 4.4 m long, front toward -Z: a body with a sloping bonnet
## and boot, a cabin with dark glass all round, four wheels with hubs, and
## lights.
func _make_car_mesh(paint: Color) -> Mesh:
	var surface := MeshKit.new_surface()
	var glass := Color(0.08, 0.11, 0.14)
	surface.set_color(paint)
	_side_shape(surface, [Vector2(-2.2, 0.3), Vector2(2.2, 0.3), Vector2(2.2, 1.0), Vector2(1.95, 1.1),
			Vector2(-1.95, 1.08), Vector2(-2.2, 0.85)], 1.84)
	surface.set_color(paint.darkened(0.1))
	_side_shape(surface, [Vector2(-0.95, 1.07), Vector2(1.55, 1.07), Vector2(0.95, 1.62), Vector2(-0.4, 1.62)], 1.56)
	surface.set_color(glass)
	_side_shape(surface, [Vector2(-0.86, 1.12), Vector2(1.45, 1.12), Vector2(0.9, 1.56), Vector2(-0.37, 1.56)], 1.6)
	for corner in [Vector3(-0.86, 0.36, -1.38), Vector3(0.86, 0.36, -1.38), Vector3(-0.86, 0.36, 1.38), Vector3(0.86, 0.36, 1.38)]:
		surface.set_color(Color(0.06, 0.06, 0.06))
		MeshKit.add_cylinder(surface, corner, 0, 0.36, 0.26, 14)
		surface.set_color(Color(0.6, 0.6, 0.62))
		MeshKit.add_cylinder(surface, corner + Vector3(signf(corner.x) * 0.02, 0.0, 0.0), 0, 0.2, 0.26, 10)
	for side in [-1.0, 1.0]:
		surface.set_color(Color(1.0, 0.95, 0.8))
		MeshKit.add_box(surface, Vector3(0.6 * side, 0.8, -2.21), Vector3(0.38, 0.14, 0.03))
		surface.set_color(Color(0.9, 0.1, 0.05))
		MeshKit.add_box(surface, Vector3(0.62 * side, 0.85, 2.21), Vector3(0.35, 0.12, 0.03))
	surface.set_color(Color(0.15, 0.15, 0.16))
	MeshKit.add_box(surface, Vector3(0.0, 0.45, -2.22), Vector3(1.7, 0.18, 0.06))   # bumpers
	MeshKit.add_box(surface, Vector3(0.0, 0.45, 2.22), Vector3(1.7, 0.18, 0.06))
	return _finish(surface)


## An articulated lorry, 16.5 m long, front toward -Z: a cab with a dark
## windscreen and a long box trailer, on ten wheels.
func _make_lorry_mesh() -> Mesh:
	var surface := MeshKit.new_surface()
	var cab_paint: Color = [Color(0.75, 0.12, 0.1), Color(0.12, 0.25, 0.6), Color(0.92, 0.92, 0.9)][_random.randi() % 3]
	surface.set_color(cab_paint)
	MeshKit.add_box(surface, Vector3(0.0, 1.95, -6.95), Vector3(2.45, 2.7, 2.6))
	surface.set_color(Color(0.08, 0.11, 0.14))
	MeshKit.add_box(surface, Vector3(0.0, 2.55, -8.27), Vector3(2.2, 1.0, 0.06))
	surface.set_color(Color(0.2, 0.2, 0.21))
	MeshKit.add_box(surface, Vector3(0.0, 0.75, -5.0), Vector3(1.0, 0.5, 2.0))   # the coupling
	surface.set_color(Color(0.86, 0.86, 0.84))
	MeshKit.add_box(surface, Vector3(0.0, 2.35, 1.95), Vector3(2.55, 3.0, 12.6))   # the trailer
	surface.set_color(Color(0.3, 0.3, 0.32))
	MeshKit.add_box(surface, Vector3(0.0, 0.7, 1.95), Vector3(2.3, 0.3, 12.6))
	for z in [-7.2, -4.6, -3.4, 5.6, 6.8]:
		for side in [-1.0, 1.0]:
			surface.set_color(Color(0.06, 0.06, 0.06))
			MeshKit.add_cylinder(surface, Vector3(float(side) * 1.05, 0.5, float(z)), 0, 0.5, 0.4, 12)
	for side in [-1.0, 1.0]:
		surface.set_color(Color(1.0, 0.95, 0.8))
		MeshKit.add_box(surface, Vector3(0.85 * side, 0.9, -8.27), Vector3(0.4, 0.2, 0.05))
		surface.set_color(Color(0.9, 0.1, 0.05))
		MeshKit.add_box(surface, Vector3(1.05 * side, 0.9, 8.27), Vector3(0.3, 0.2, 0.05))
	return _finish(surface)


## A light high-wing plane, nose toward -Z: a round fuselage tapering to the
## tail, tapered wings, tailplane and fin, a windscreen, a propeller and
## a stripe.
func _make_plane_mesh() -> Mesh:
	var surface := MeshKit.new_surface()
	var white := Color(0.93, 0.93, 0.92)
	var stripe := Color(0.8, 0.15, 0.1)
	surface.set_color(white)
	MeshKit.add_frustum(surface, Vector3(0.0, 0.0, -3.95), 2, 0.2, 0.7, 0.9, 14)
	MeshKit.add_cylinder(surface, Vector3(0.0, 0.0, -1.0), 2, 0.72, 5.0, 14)
	MeshKit.add_frustum(surface, Vector3(0.0, 0.1, 3.2), 2, 0.72, 0.2, 3.4, 14)
	surface.set_color(stripe)
	MeshKit.add_cylinder(surface, Vector3(0.0, 0.0, -0.4), 2, 0.735, 0.5, 14)
	surface.set_color(Color(0.15, 0.2, 0.25))
	MeshKit.add_extruded_polygon(surface, [Vector3(-0.62, 0.35, -2.6), Vector3(0.62, 0.35, -2.6),
			Vector3(0.55, 0.75, -2.0), Vector3(-0.55, 0.75, -2.0)], Vector3(0.0, 0.0, 0.05))
	surface.set_color(white)
	for side in [-1.0, 1.0]:
		# A wing, root chord 2 m, tip 1.1 m, 6 m long, on top of the cabin.
		MeshKit.add_extruded_polygon(surface, [Vector3(0.0, 0.8, -1.9), Vector3(0.0, 0.8, 0.1),
				Vector3(6.0 * side, 0.9, -0.1), Vector3(6.0 * side, 0.9, -1.2)], Vector3(0.0, 0.16, 0.0))
		MeshKit.add_extruded_polygon(surface, [Vector3(0.0, 0.25, 3.3), Vector3(0.0, 0.25, 4.3),
				Vector3(2.0 * side, 0.25, 4.3), Vector3(2.0 * side, 0.25, 3.7)], Vector3(0.0, 0.1, 0.0))
		surface.set_color(stripe)
		MeshKit.add_box(surface, Vector3(5.6 * side, 0.98, -0.65), Vector3(0.8, 0.18, 1.12))   # wing tips
		surface.set_color(white)
	surface.set_color(stripe)
	MeshKit.add_extruded_polygon(surface, [Vector3(-0.06, 0.4, 3.0), Vector3(-0.06, 0.4, 4.35),
			Vector3(-0.06, 2.0, 4.45), Vector3(-0.06, 1.9, 3.85)], Vector3(0.12, 0.0, 0.0))
	surface.set_color(Color(0.2, 0.2, 0.2))
	MeshKit.add_frustum(surface, Vector3(0.0, 0.0, -4.5), 2, 0.05, 0.2, 0.3, 10)   # spinner
	MeshKit.add_box(surface, Vector3(0.0, 0.0, -4.42), Vector3(2.2, 0.15, 0.06))
	surface.set_color(Color(0.1, 0.1, 0.1))
	for at in [Vector3(-1.1, -1.05, -1.2), Vector3(1.1, -1.05, -1.2), Vector3(0.0, -1.0, -3.3)]:
		MeshKit.add_cylinder(surface, at, 0, 0.25, 0.15, 10)
	surface.set_color(Color(0.5, 0.5, 0.52))
	MeshKit.add_box(surface, Vector3(-0.6, -0.65, -1.2), Vector3(0.06, 0.8, 0.12))   # gear legs
	MeshKit.add_box(surface, Vector3(0.6, -0.65, -1.2), Vector3(0.06, 0.8, 0.12))
	MeshKit.add_box(surface, Vector3(0.0, -0.6, -3.3), Vector3(0.06, 0.7, 0.1))
	return _finish(surface)


## A side outline (z along, y up) made solid `width` across, centred on x = 0.
static func _side_shape(surface: SurfaceTool, outline: Array, width: float) -> void:
	var points: Array = []
	for corner in outline:
		points.append(Vector3(-width * 0.5, (corner as Vector2).y, (corner as Vector2).x))
	MeshKit.add_extruded_polygon(surface, points, Vector3(width, 0.0, 0.0))


static func _box(surface: SurfaceTool, centre: Vector3, size: Vector3, color: Color) -> void:
	var h := size * 0.5
	var corners := []
	for corner in [Vector3(-1, -1, -1), Vector3(1, -1, -1), Vector3(1, 1, -1), Vector3(-1, 1, -1),
			Vector3(-1, -1, 1), Vector3(1, -1, 1), Vector3(1, 1, 1), Vector3(-1, 1, 1)]:
		corners.append(centre + (corner as Vector3) * h)
	surface.set_color(color)
	for face in [[0, 1, 2, 3], [5, 4, 7, 6], [4, 0, 3, 7], [1, 5, 6, 2], [3, 2, 6, 7], [4, 5, 1, 0]]:
		var f: Array = face
		for index in [0, 1, 2, 0, 2, 3]:
			surface.add_vertex(corners[f[index]])


static func _finish(surface: SurfaceTool) -> Mesh:
	surface.generate_normals()
	var mesh := surface.commit()
	var look := StandardMaterial3D.new()
	look.vertex_color_use_as_albedo = true
	look.roughness = 0.5
	look.metallic = 0.2
	look.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, look)
	return mesh


## Where the traffic is, for the minimap: map positions of cars and planes.
func positions() -> Array:
	var list: Array = []
	for item in _planes:
		list.append((item as Dictionary)["at"])
	return list
