extends Node3D
## Ground targets: armoured vehicles at a few sites round you, for bombs,
## guns and ground-seeking weapons to practise on.
##
## Up to MAX_SITES sites at a time, SITE_NEAR to SITE_FAR m from you, on
## open dry ground well away from the towns and airfields. Each site has a
## few vehicles (tanks, armoured carriers, missile launchers and supply
## trucks) driving slowly about it, stopping now and then, following the
## ground and keeping out of the lake. Guns and blasts wear their health
## down; at nothing one blows up and burns out as a blackened wreck. A site
## with nothing left standing is cleared WRECK_TIME later, and a new site
## comes REPLACE_AFTER seconds after one is wiped out. Sites left far behind
## are cleared away.
##
## Seekers set to look for ground targets find them through ground_targets():
## every vehicle still in one piece, in the same shape as blimps.gd's
## air_targets().
##
## They fight back (enemy_fire.gd flies their rounds and missiles). A missile
## launcher's radar locks you when you fly within SAM_RANGE of it, 40 m or
## more over the ground, with no hill between: after LOCK_TIME holding the lock
## (you get the warning) it fires a surface-to-air missile, and again
## SAM_RELOAD later while you stay in reach, four before it must reload.
## Fly low, behind a hill or square across a missile's path to lose it.
## Tanks and armoured carriers shoot you on the ground (on foot, or in a car,
## a boat or a tank of yours) within reach and sight, after a moment to aim:
## the tank its main gun, a shell every TANK_RELOAD; the carrier its 30 mm
## cannon in bursts, which also go up at you flying low and close. Wiping out
## a site sends `site_wiped` (enemy_jets.gd: the jets near it come for you).

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Units = preload("res://scripts/units.gd")
const Sound = preload("res://scripts/sound.gd")
const Profiler = preload("res://scripts/profiler.gd")
const FireFx = preload("res://scripts/fire_fx.gd")
const EnemyFire = preload("res://scripts/enemy_fire.gd")

const MAX_SITES := 3
const SITE_NEAR := 2000.0      # m from you: new sites appear between these
const SITE_FAR := 5000.0
const DROP := 9000.0           # m: and are cleared past this
const SITE_RADIUS := 220.0     # m: how far from its middle a site's vehicles roam
const REPLACE_AFTER := 60.0    # s after a site is wiped out before another comes
const WRECK_TIME := 90.0       # s a wiped-out site's wrecks stay
const BURN_TIME := 40.0        # s a wreck burns before it only smokes
const KEEP_CLEAR := {"town": 1500.0, "runway": 1200.0, "pad": 1800.0}   # m kept from these
const STEEP := 0.3             # rise over run a vehicle won't drive up
const TURN_RATE := 25.0        # degrees a second
const FAR_STEP := 4            # vehicles this far from you move every few steps
const FAR := 2500.0
const SAM_RANGE := 6000.0      # m
const LOCK_TIME := 3.0         # s a launcher holds its lock before it fires
const SAM_RELOAD := 14.0       # s between one launcher's missiles
const SAM_LOAD := 4            # missiles before it must reload them all...
const SAM_RELOAD_ALL := 60.0   # ...which takes this long
const GUN_REACH := 1500.0      # m: the carriers' cannon, at you on the ground
const GUN_AIR_REACH := 2000.0  # m: and at you flying no higher than GUN_AIR_HEIGHT
const GUN_AIR_HEIGHT := 1200.0
const GUN_BURST := 8           # rounds
const GUN_RATE := 6.0          # rounds a second in a burst
const GUN_GAP := 2.5           # s between bursts
const GUN_SPREAD := 0.006      # radians
const TANK_REACH := 2000.0     # m
const TANK_RELOAD := 7.0       # s
const TANK_SPREAD := 0.0015
const AIM_TIME := 2.0          # s from seeing you to the first shot
## kind: [name, length m, width m, height m, health HP, speed m/s]
const KINDS := {
	"tank": ["Tank", 7.6, 3.6, 2.6, 3000.0, 6.0],
	"carrier": ["Armoured carrier", 6.8, 3.0, 2.4, 1800.0, 8.0],
	"launcher": ["Missile launcher", 9.6, 3.0, 3.4, 1500.0, 7.0],
	"truck": ["Supply truck", 8.0, 2.6, 3.1, 900.0, 9.0],
}

static var enabled := true

var terrain: Node = null           # terrain.gd
var player: Node3D = null          # player.gd
var fire: Node = null              # enemy_fire.gd: their rounds and missiles

signal site_wiped(centre: Vector2)

var _sites: Array = []             # see _add_site
var _vehicles: Array = []          # see _add_vehicle
var _random := RandomNumberGenerator.new()
var _timer := 1.0
var _waiting := 0.0                # s before a wiped-out site is replaced
var _next_id := 1
var _step := 0
var _bounds := Rect2(-1.0e9, -1.0e9, 2.0e9, 2.0e9)
var _avoid: Array = []             # [map Vector2, metres kept clear]
var _materials: Dictionary = {}    # shared looks, by name
var _meshes: Dictionary = {}


func setup() -> void:
	add_to_group("ground_targets")
	_random.randomize()
	if terrain == null:
		return
	var world: Dictionary = terrain.world
	if world.has("walls") and not (world["walls"] as Array).is_empty():
		var low := Vector2(INF, INF)
		var high := Vector2(-INF, -INF)
		for corner in world["walls"][0]:
			low = Vector2(minf(low.x, float(corner[0])), minf(low.y, float(corner[1])))
			high = Vector2(maxf(high.x, float(corner[0])), maxf(high.y, float(corner[1])))
		_bounds = Rect2(low + Vector2(1500.0, 1500.0), high - low - Vector2(3000.0, 3000.0))
	for item in world.get("town_names", []):
		var at: Array = item["at"]
		_avoid.append([Vector2(float(at[0]), float(at[1])), KEEP_CLEAR["town"]])
	for item in world.get("runways", []):
		var centre: Array = item["centre"]
		_avoid.append([Vector2(float(centre[0]), float(centre[1])), KEEP_CLEAR["runway"] + float(item["length"]) * 0.5])
	_avoid.append([Vector2.ZERO, KEEP_CLEAR["pad"]])


func vehicle_count() -> int:
	var count := 0
	for vehicle in _vehicles:
		if not bool(vehicle["dead"]):
			count += 1
	return count


## The middle of every site with something left standing, as map x and z.
func site_spots() -> Array:
	var spots: Array = []
	for site in _sites:
		if int(site["alive"]) > 0:
			spots.append(site["centre"])
	return spots


# --- Targets for seekers --------------------------------------------------------------

## Every vehicle still in one piece: {"id", "name", "position" (world, its
## middle), "velocity", "health", "max_health", "radius", "half_length",
## "axis" (world, its nose way)}.
func ground_targets() -> Array:
	var list: Array = []
	for vehicle in _vehicles:
		if not bool(vehicle["dead"]):
			list.append(_target_of(vehicle))
	return list


## One vehicle by its id, as ground_targets() gives it; empty once it is
## knocked out or gone.
func ground_target(id: int) -> Dictionary:
	for vehicle in _vehicles:
		if int(vehicle["id"]) == id and not bool(vehicle["dead"]):
			return _target_of(vehicle)
	return {}


func _target_of(vehicle: Dictionary) -> Dictionary:
	var spec: Array = KINDS[vehicle["kind"]]
	var body: AnimatableBody3D = vehicle["body"]
	var basis := body.global_transform.basis
	return {"id": vehicle["id"], "name": spec[0], "position": body.global_position + basis.y * float(spec[3]) * 0.5,
			"velocity": vehicle["velocity"], "health": vehicle["health"], "max_health": spec[4],
			"radius": float(spec[2]) * 0.5, "half_length": float(spec[1]) * 0.5, "axis": -basis.z}


## How far a world point is from a target's skin (a capsule along its length).
static func surface_distance(target: Dictionary, point: Vector3) -> float:
	var middle: Vector3 = target["position"]
	var axis: Vector3 = target["axis"]
	var reach: float = maxf(float(target["half_length"]) - float(target["radius"]), 0.0)
	var along := clampf((point - middle).dot(axis), -reach, reach)
	return maxf(point.distance_to(middle + axis * along) - float(target["radius"]), 0.0)


# --- Coming and going -----------------------------------------------------------------

func _physics_process(delta: float) -> void:
	var started := Profiler.start()
	_physics_tick(delta)
	Profiler.add("traffic", started)


func _physics_tick(delta: float) -> void:
	if terrain == null or player == null:
		return
	_step += 1
	_waiting = maxf(_waiting - delta, 0.0)
	var here := Origin.to_map(player.global_position)
	_timer -= delta
	if _timer <= 0.0:
		_timer = 2.0
		_tidy(here)
		if enabled and _waiting <= 0.0 and _live_sites() < MAX_SITES:
			_add_site(here)
	var here_flat := Vector2(here.x, here.z)
	var aim: Dictionary = fire.target() if fire != null else {}
	for vehicle in _vehicles:
		var at: Vector3 = vehicle["at"]
		var far := Vector2(at.x, at.z).distance_to(here_flat) > FAR
		var slot := int(vehicle["id"]) % FAR_STEP
		if far and _step % FAR_STEP != slot:
			continue
		_run(vehicle, delta * (FAR_STEP if far else 1))
		if not bool(vehicle["dead"]) and not aim.is_empty():
			_fight(vehicle, aim, delta * (FAR_STEP if far else 1))


func _live_sites() -> int:
	var count := 0
	for site in _sites:
		if int(site["alive"]) > 0:
			count += 1
	return count


## Clears sites left far behind, wiped-out sites whose wrecks have stood
## long enough, and everything when targets are switched off.
func _tidy(here: Vector3) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	for index in range(_sites.size() - 1, -1, -1):
		var site: Dictionary = _sites[index]
		var centre: Vector2 = site["centre"]
		var far := centre.distance_to(Vector2(here.x, here.z)) > DROP
		var done := int(site["alive"]) <= 0 and now - float(site["wiped_at"]) > WRECK_TIME
		if far or done or not enabled:
			_drop_site(index)


func _drop_site(index: int) -> void:
	var site: Dictionary = _sites[index]
	for v_index in range(_vehicles.size() - 1, -1, -1):
		var vehicle: Dictionary = _vehicles[v_index]
		if int(vehicle["site"]) == int(site["id"]):
			if is_instance_valid(vehicle["body"]):
				(vehicle["body"] as Node).queue_free()
			_vehicles.remove_at(v_index)
	_sites.remove_at(index)


## Clears every site at once (the tests, and switching them off).
func clear() -> void:
	for index in range(_sites.size() - 1, -1, -1):
		_drop_site(index)


## True if a map point is somewhere a vehicle can be: dry, not steep, inside
## the world.
func _drivable(spot: Vector2) -> bool:
	if not _bounds.has_point(spot):
		return false
	var height: float = terrain.height_at(spot.x, spot.y)
	if height < MapInfo.LAKE_Y + 1.0 or terrain.is_lake(spot.x, spot.y):
		return false
	var dx: float = terrain.height_at(spot.x + 6.0, spot.y) - terrain.height_at(spot.x - 6.0, spot.y)
	var dz: float = terrain.height_at(spot.x, spot.y + 6.0) - terrain.height_at(spot.x, spot.y - 6.0)
	return Vector2(dx, dz).length() / 12.0 < STEEP


func _clear_of_places(spot: Vector2) -> bool:
	for item in _avoid:
		var place: Array = item
		if spot.distance_to(place[0]) < float(place[1]):
			return false
	for site in _sites:
		if spot.distance_to(site["centre"]) < SITE_RADIUS * 4.0:
			return false
	return true


func _add_site(here: Vector3) -> int:
	for attempt in 16:
		var angle := _random.randf() * TAU
		var spot := Vector2(here.x, here.z) + Vector2(cos(angle), sin(angle)) * _random.randf_range(SITE_NEAR, SITE_FAR)
		if not _clear_of_places(spot) or not _drivable(spot):
			continue
		return add_site(spot, _random.randi_range(4, 6))
	return -1


## Puts a site of `count` vehicles round map point `centre` (x, z). Returns
## its id, or -1 if no ground there would take them.
func add_site(centre: Vector2, count: int) -> int:
	var id := _next_id
	_next_id += 1
	var site := {"id": id, "centre": centre, "alive": 0, "wiped_at": 0.0}
	_sites.append(site)
	var kinds := ["tank", "tank", "carrier", "launcher", "truck", "carrier"]
	for index in count:
		for attempt in 12:
			var offset := Vector2(_random.randf_range(-1.0, 1.0), _random.randf_range(-1.0, 1.0)) * SITE_RADIUS * 0.6
			var spot := centre + offset
			if _drivable(spot):
				_add_vehicle(site, str(kinds[index % kinds.size()]), spot, _random.randf() * TAU)
				break
	if int(site["alive"]) == 0:
		_sites.erase(site)
		return -1
	return id


func _add_vehicle(site: Dictionary, kind: String, spot: Vector2, heading: float) -> int:
	var spec: Array = KINDS[kind]
	var length: float = spec[1]
	var width: float = spec[2]
	var height: float = spec[3]
	var body := AnimatableBody3D.new()
	body.name = "GroundTarget"
	body.collision_layer = Units.LAYER_BODIES
	body.collision_mask = 0
	body.sync_to_physics = false
	body.set_meta("structure", self)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(width, height, length)
	shape.shape = box
	shape.position = Vector3(0.0, height * 0.5, 0.0)
	body.add_child(shape)
	body.add_child(_build_look(kind))
	var id := _next_id
	_next_id += 1
	var at := Vector3(spot.x, terrain.height_at(spot.x, spot.y), spot.y)
	var vehicle := {"id": id, "kind": kind, "site": site["id"], "body": body, "at": at, "heading": heading,
			"speed": 0.0, "velocity": Vector3.ZERO, "goal": spot, "pause": _random.randf_range(0.0, 8.0),
			"health": float(spec[4]), "dead": false, "dead_at": 0.0, "fire": null, "sound": null,
			"basis": Basis.from_euler(Vector3(0.0, -heading, 0.0)), "lean_timer": 0.0,
			"reload": _random.randf_range(1.0, 4.0), "lock": 0.0, "shots": SAM_LOAD, "aimed": 0.0, "burst": 0,
			"gun_wait": 0.0, "seen": false, "look_timer": 0.0}
	_lean(vehicle)
	# In place before it joins the world: a moving body put in at the
	# origin and then moved would sweep through whatever is there (the build
	# pad) at thousands of metres a second.
	body.transform = global_transform.affine_inverse() * _transform_of(vehicle)
	add_child(body)
	_vehicles.append(vehicle)
	site["alive"] = int(site["alive"]) + 1
	return id


func _site_of(vehicle: Dictionary) -> Dictionary:
	for site in _sites:
		if int(site["id"]) == int(vehicle["site"]):
			return site
	return {}


func _pick_goal(vehicle: Dictionary) -> void:
	var site := _site_of(vehicle)
	if site.is_empty():
		return
	var centre: Vector2 = site["centre"]
	for attempt in 8:
		var angle := _random.randf() * TAU
		var spot := centre + Vector2(cos(angle), sin(angle)) * _random.randf_range(20.0, SITE_RADIUS)
		if _drivable(spot):
			vehicle["goal"] = spot
			return
	vehicle["goal"] = centre


## Drives one vehicle along: toward its goal, turning, slowing for its turn,
## stopping now and then; a new goal when there, or when the way ahead is
## water or too steep.
func _run(vehicle: Dictionary, delta: float) -> void:
	var body: AnimatableBody3D = vehicle["body"]
	if not is_instance_valid(body):
		return
	if bool(vehicle["dead"]):
		_burn(vehicle)
		return
	var spec: Array = KINDS[vehicle["kind"]]
	var at: Vector3 = vehicle["at"]
	var heading: float = vehicle["heading"]
	var want := 0.0
	if float(vehicle["pause"]) > 0.0:
		vehicle["pause"] = float(vehicle["pause"]) - delta
	else:
		var goal: Vector2 = vehicle["goal"]
		var to_goal := goal - Vector2(at.x, at.z)
		if to_goal.length() < 12.0:
			_pick_goal(vehicle)
			if _random.randf() < 0.5:
				vehicle["pause"] = _random.randf_range(4.0, 20.0)
			to_goal = (vehicle["goal"] as Vector2) - Vector2(at.x, at.z)
		var turn := wrapf(atan2(to_goal.x, -to_goal.y) - heading, -PI, PI)
		var rate := deg_to_rad(TURN_RATE) * delta
		heading += clampf(turn, -rate, rate)
		vehicle["heading"] = heading
		want = float(spec[5]) * clampf(1.0 - absf(turn) / PI * 1.5, 0.2, 1.0)
		# Look ahead for water and hills.
		var forward := Vector2(sin(heading), -cos(heading))
		if not _drivable(Vector2(at.x, at.z) + forward * (float(spec[1]) + 6.0)):
			_pick_goal(vehicle)
			want = 0.0
			vehicle["heading"] = heading + PI * 0.5 * (1.0 if _random.randf() < 0.5 else -1.0)
	vehicle["speed"] = move_toward(float(vehicle["speed"]), want, 2.0 * delta)
	var speed: float = vehicle["speed"]
	var step := Vector3(sin(heading), 0.0, -cos(heading)) * speed * delta
	at += step
	var ground: float = terrain.height_at(at.x, at.z)
	var climb := (ground - at.y) / maxf(delta, 0.0001)
	at.y = ground
	vehicle["at"] = at
	vehicle["velocity"] = Vector3(step.x / maxf(delta, 0.0001), clampf(climb, -20.0, 20.0), step.z / maxf(delta, 0.0001))
	vehicle["lean_timer"] = float(vehicle["lean_timer"]) - delta
	if float(vehicle["lean_timer"]) <= 0.0:
		vehicle["lean_timer"] = 0.2
		_lean(vehicle)
	_place(vehicle)


## Tilts a vehicle to the ground under it: the slope along and across.
func _lean(vehicle: Dictionary) -> void:
	var spec: Array = KINDS[vehicle["kind"]]
	var at: Vector3 = vehicle["at"]
	var heading: float = vehicle["heading"]
	var half_length: float = float(spec[1]) * 0.5
	var half_width: float = float(spec[2]) * 0.5
	var forward := Vector2(sin(heading), -cos(heading))
	var right := Vector2(cos(heading), sin(heading))
	var front: float = terrain.height_at(at.x + forward.x * half_length, at.z + forward.y * half_length)
	var back: float = terrain.height_at(at.x - forward.x * half_length, at.z - forward.y * half_length)
	var left: float = terrain.height_at(at.x - right.x * half_width, at.z - right.y * half_width)
	var right_h: float = terrain.height_at(at.x + right.x * half_width, at.z + right.y * half_width)
	var along := Vector3(forward.x * half_length * 2.0, front - back, forward.y * half_length * 2.0).normalized()
	var across := Vector3(right.x * half_width * 2.0, right_h - left, right.y * half_width * 2.0).normalized()
	var up := across.cross(along).normalized()
	var back_axis := (-along - up * (-along).dot(up)).normalized()
	vehicle["basis"] = Basis(up.cross(back_axis), up, back_axis)


func _place(vehicle: Dictionary) -> void:
	(vehicle["body"] as AnimatableBody3D).global_transform = _transform_of(vehicle)


## Where a vehicle is (world): at its spot, leaning to the ground and facing
## its heading.
func _transform_of(vehicle: Dictionary) -> Transform3D:
	var heading: float = vehicle["heading"]
	var lean: Basis = vehicle["basis"]
	# The lean was worked out for an older heading: turn it to the new one.
	var old_forward := -lean.z
	var old_heading := atan2(old_forward.x, -old_forward.z)
	var basis := Basis(Vector3.UP, -(heading - old_heading)) * lean
	return Transform3D(basis.orthonormalized(), Origin.to_world(vehicle["at"]))


# --- Fighting back ---------------------------------------------------------------------

## One vehicle's weapons this tick, at you (`aim`: enemy_fire.gd's target()).
func _fight(vehicle: Dictionary, aim: Dictionary, delta: float) -> void:
	var kind := str(vehicle["kind"])
	if kind == "truck" or fire == null or not EnemyFire.enabled or str(aim.get("kind", "none")) == "none":
		return
	var spec: Array = KINDS[kind]
	var body: AnimatableBody3D = vehicle["body"]
	var top := body.global_position + body.global_transform.basis.y * float(spec[3])
	var where: Vector3 = aim["position"]
	var distance := top.distance_to(where)
	var airborne := bool(aim["airborne"])
	vehicle["reload"] = float(vehicle["reload"]) - delta
	var reach := 0.0
	match kind:
		"launcher":
			reach = SAM_RANGE * fire.radar_share() if airborne and float(aim["height"]) >= 40.0 else 0.0
		"carrier":
			if not airborne:
				reach = GUN_REACH
			elif float(aim["height"]) <= GUN_AIR_HEIGHT:
				reach = GUN_AIR_REACH
		"tank":
			reach = TANK_REACH if not airborne else 0.0
	if distance > reach:
		vehicle["lock"] = 0.0
		vehicle["aimed"] = 0.0
		return
	# Whether a hill is in the way: looked at a few times a second.
	vehicle["look_timer"] = float(vehicle["look_timer"]) - delta
	if float(vehicle["look_timer"]) <= 0.0:
		vehicle["look_timer"] = 0.25
		vehicle["seen"] = fire.clear_line(top, where)
	if not bool(vehicle["seen"]):
		vehicle["lock"] = 0.0
		vehicle["aimed"] = 0.0
		return
	_turn_top(vehicle, where)
	if kind == "launcher":
		_launch_sam(vehicle, aim, top, delta)
		return
	vehicle["aimed"] = float(vehicle["aimed"]) + delta
	if float(vehicle["aimed"]) < AIM_TIME or float(vehicle["reload"]) > 0.0:
		return
	var shell := "tank" if kind == "tank" else "30mm"
	var speed: float = EnemyFire.ROUNDS[shell]["speed"]
	var flight_time := distance / speed
	var lead: Vector3 = where + (aim["velocity"] as Vector3) * flight_time + Vector3.UP * 0.5 * 9.81 * flight_time * flight_time
	var spread := TANK_SPREAD if kind == "tank" else GUN_SPREAD
	var muzzle := top + (lead - top).normalized() * 3.0
	if kind == "tank":
		vehicle["reload"] = TANK_RELOAD
		_fire_one(vehicle, shell, muzzle, lead, spread, "a tank")
		return
	vehicle["gun_wait"] = float(vehicle["gun_wait"]) - delta
	while float(vehicle["gun_wait"]) <= 0.0:
		vehicle["gun_wait"] = float(vehicle["gun_wait"]) + 1.0 / GUN_RATE
		_fire_one(vehicle, shell, muzzle, lead, spread, "an armoured carrier's cannon")
		vehicle["burst"] = int(vehicle["burst"]) + 1
		if int(vehicle["burst"]) >= GUN_BURST:
			vehicle["burst"] = 0
			vehicle["gun_wait"] = 0.0
			vehicle["reload"] = GUN_GAP
			break


func _fire_one(vehicle: Dictionary, shell: String, muzzle: Vector3, lead: Vector3, spread: float, who: String) -> void:
	var way := (lead - muzzle).normalized()
	way = (way + Vector3(_random.randfn(0.0, spread), _random.randfn(0.0, spread), _random.randfn(0.0, spread))).normalized()
	fire.fire_round(shell, muzzle, way, vehicle["velocity"], who, [(vehicle["body"] as AnimatableBody3D).get_rid()])


## The launcher's radar holds you; after LOCK_TIME a missile goes.
func _launch_sam(vehicle: Dictionary, aim: Dictionary, top: Vector3, delta: float) -> void:
	fire.lock("sam%d" % int(vehicle["id"]), "SAM site", top, "sam")
	vehicle["lock"] = float(vehicle["lock"]) + delta * fire.radar_lock_rate()
	if float(vehicle["lock"]) < LOCK_TIME or float(vehicle["reload"]) > 0.0 or not fire.can_launch():
		return
	var where: Vector3 = aim["position"]
	var to := where - top
	# Up the rail toward you, at least 25 degrees up.
	var flat := Vector3(to.x, 0.0, to.z).normalized()
	var rise := maxf(atan2(to.y, Vector2(to.x, to.z).length()), deg_to_rad(25.0))
	var way := (flat * cos(rise) + Vector3.UP * sin(rise)).normalized()
	fire.launch("SAM", top + way * 4.0, way * 45.0, "a surface-to-air missile", [(vehicle["body"] as AnimatableBody3D).get_rid()])
	vehicle["shots"] = int(vehicle["shots"]) - 1
	if int(vehicle["shots"]) <= 0:
		vehicle["shots"] = SAM_LOAD
		vehicle["reload"] = SAM_RELOAD_ALL
	else:
		vehicle["reload"] = SAM_RELOAD


## Turns a vehicle's turret (or its launcher's rails) toward a world point.
func _turn_top(vehicle: Dictionary, where: Vector3) -> void:
	var body: AnimatableBody3D = vehicle["body"]
	var look: Node = body.get_node_or_null("Look")
	if look == null:
		return
	var top := look.get_node_or_null("Top") as Node3D
	if top == null or str(vehicle["kind"]) == "truck":
		return
	var local := body.global_transform.basis.inverse() * (where - top.global_position)
	var turn := atan2(-local.x, -local.z)
	top.rotation = Vector3(top.rotation.x, turn, 0.0)


# --- Damage (combat.gd treats these like buildings) ------------------------------------

func _vehicle_of(collider: Object) -> Dictionary:
	for vehicle in _vehicles:
		if vehicle["body"] == collider:
			return vehicle
	return {}


func damage_piece(collider: Object, _shape: int, amount: float) -> Array:
	var vehicle := _vehicle_of(collider)
	if not vehicle.is_empty():
		_hurt(vehicle, amount)
	return []


## A blast hurts each vehicle by how near it comes to its skin, as it does a
## part: its full strength at the skin, nothing at its radius.
func blast(centre: Vector3, radius: float, peak: float) -> Array:
	for vehicle in _vehicles:
		if bool(vehicle["dead"]) or not is_instance_valid(vehicle["body"]):
			continue
		var distance := surface_distance(_target_of(vehicle), centre)
		if distance < radius:
			_hurt(vehicle, peak * (1.0 - distance / radius))
	return []


func _hurt(vehicle: Dictionary, amount: float) -> void:
	if bool(vehicle["dead"]):
		return
	vehicle["health"] = maxf(float(vehicle["health"]) - amount, 0.0)
	if float(vehicle["health"]) <= 0.0:
		_knock_out(vehicle)


func _knock_out(vehicle: Dictionary) -> void:
	vehicle["dead"] = true
	vehicle["dead_at"] = Time.get_ticks_msec() / 1000.0
	vehicle["speed"] = 0.0
	vehicle["velocity"] = Vector3.ZERO
	var site := _site_of(vehicle)
	if not site.is_empty():
		site["alive"] = int(site["alive"]) - 1
		if int(site["alive"]) <= 0:
			site["wiped_at"] = Time.get_ticks_msec() / 1000.0
			_waiting = REPLACE_AFTER
			site_wiped.emit(site["centre"])
	var body: AnimatableBody3D = vehicle["body"]
	var spec: Array = KINDS[vehicle["kind"]]
	var size: float = spec[2]
	FireFx.fireball(self, body.global_position + Vector3.UP * float(spec[3]) * 0.5, size * 1.5, 8.0, 2000.0)
	var fire := FireFx.make_fire(size * 0.8, false)
	fire.position = Vector3(0.0, float(spec[3]), 0.0)
	body.add_child(fire)
	vehicle["fire"] = fire
	var smoke := FireFx.make_smoke(size)
	smoke.position = Vector3(0.0, float(spec[3]), 0.0)
	body.add_child(smoke)
	var roar := Sound.make_loop("fire_loop", "Effects")
	if roar != null:
		roar.unit_size = 6.0
		roar.max_distance = 600.0
		body.add_child(roar)
		roar.play()
		vehicle["sound"] = roar
	var look: Node = body.get_node_or_null("Look")
	if look != null:
		var burnt: Material = _material("burnt", Color(0.13, 0.12, 0.11), 1.0)
		for child in look.find_children("*", "MeshInstance3D", true, false):
			(child as MeshInstance3D).material_override = burnt
		# The turret or the load is blown askew.
		var top := look.get_node_or_null("Top") as Node3D
		if top != null:
			top.rotation += Vector3(_random.randf_range(-0.3, 0.3), _random.randf_range(-0.8, 0.8), _random.randf_range(-0.3, 0.3))
			top.position += Vector3(0.0, 0.3, 0.0)


## A wreck: the flames die down after BURN_TIME, leaving the smoke.
func _burn(vehicle: Dictionary) -> void:
	var fire: Node = vehicle["fire"]
	if fire == null or not is_instance_valid(fire):
		return
	if Time.get_ticks_msec() / 1000.0 - float(vehicle["dead_at"]) > BURN_TIME:
		fire.queue_free()
		vehicle["fire"] = null
		var sound: Node = vehicle["sound"]
		if sound != null and is_instance_valid(sound):
			sound.queue_free()
		vehicle["sound"] = null


func reset_damage() -> void:
	pass


# --- Looks -----------------------------------------------------------------------------

func _material(key: String, color: Color, roughness: float) -> StandardMaterial3D:
	if not _materials.has(key):
		var look := StandardMaterial3D.new()
		look.albedo_color = color
		look.roughness = roughness
		_materials[key] = look
	return _materials[key]


func _box(look: Node3D, size: Vector3, at: Vector3, material: Material, name := "") -> MeshInstance3D:
	var key := "box%s" % str(size)
	if not _meshes.has(key):
		var mesh := BoxMesh.new()
		mesh.size = size
		_meshes[key] = mesh
	var piece := MeshInstance3D.new()
	piece.mesh = _meshes[key]
	piece.position = at
	piece.material_override = material
	if name != "":
		piece.name = name
	look.add_child(piece)
	return piece


func _round(look: Node3D, radius: float, length: float, at: Vector3, turn: Vector3, material: Material) -> MeshInstance3D:
	var key := "cyl%s_%s" % [str(radius), str(length)]
	if not _meshes.has(key):
		var mesh := CylinderMesh.new()
		mesh.top_radius = radius
		mesh.bottom_radius = radius
		mesh.height = length
		mesh.radial_segments = 12
		mesh.rings = 1
		_meshes[key] = mesh
	var piece := MeshInstance3D.new()
	piece.mesh = _meshes[key]
	piece.position = at
	piece.rotation = turn
	piece.material_override = material
	look.add_child(piece)
	return piece


## The look of one kind, its nose toward -Z and its bottom at 0.
func _build_look(kind: String) -> Node3D:
	var spec: Array = KINDS[kind]
	var length: float = spec[1]
	var width: float = spec[2]
	var look := Node3D.new()
	look.name = "Look"
	var olive := _material("olive", Color(0.30, 0.33, 0.20), 0.85)
	var tan := _material("tan", Color(0.55, 0.49, 0.33), 0.85)
	var dark := _material("dark", Color(0.10, 0.10, 0.10), 0.9)
	var metal := _material("metal", Color(0.25, 0.26, 0.24), 0.6)
	var canvas := _material("canvas", Color(0.40, 0.42, 0.30), 1.0)
	var glass := _material("glass", Color(0.12, 0.16, 0.2), 0.2)
	var side := PI * 0.5
	match kind:
		"tank":
			# Tracks, the hull between them, a turret and a long gun.
			for s in [-1.0, 1.0]:
				_box(look, Vector3(0.8, 1.0, length), Vector3(s * (width * 0.5 - 0.4), 0.5, 0.0), dark)
			_box(look, Vector3(width - 1.6, 0.9, length * 0.95), Vector3(0.0, 0.75, 0.0), olive)
			_box(look, Vector3(width, 0.5, length * 0.9), Vector3(0.0, 1.35, 0.1), olive)
			var top := Node3D.new()
			top.name = "Top"
			top.position = Vector3(0.0, 1.6, 0.6)
			look.add_child(top)
			_box(top, Vector3(2.4, 0.8, 3.0), Vector3(0.0, 0.4, 0.0), olive)
			_round(top, 0.13, 4.6, Vector3(0.0, 0.45, -3.6), Vector3(side, 0.0, 0.0), metal)
			_round(top, 0.35, 0.4, Vector3(0.6, 0.95, 0.5), Vector3.ZERO, olive)
		"carrier":
			# A boxy hull on four wheels a side, the front sloped.
			for s in [-1.0, 1.0]:
				for along in [-0.36, -0.12, 0.12, 0.36]:
					_round(look, 0.55, 0.5, Vector3(s * (width * 0.5 - 0.25), 0.55, length * float(along)),
							Vector3(0.0, 0.0, side), dark)
			_box(look, Vector3(width - 0.4, 1.3, length * 0.8), Vector3(0.0, 1.2, 0.4), olive)
			_box(look, Vector3(width - 0.4, 0.8, length * 0.25), Vector3(0.0, 1.0, -length * 0.4), olive)
			var top := Node3D.new()
			top.name = "Top"
			top.position = Vector3(0.0, 1.85, -0.5)
			look.add_child(top)
			_box(top, Vector3(1.2, 0.45, 1.2), Vector3(0.0, 0.22, 0.0), olive)
			_round(top, 0.07, 2.0, Vector3(0.0, 0.3, -1.2), Vector3(side, 0.0, 0.0), metal)
		"launcher":
			# A truck: the cab in front, and on the back a frame of missile
			# tubes raised toward the sky.
			for s in [-1.0, 1.0]:
				for along in [-0.35, 0.1, 0.35]:
					_round(look, 0.55, 0.45, Vector3(s * (width * 0.5 - 0.25), 0.55, length * float(along)),
							Vector3(0.0, 0.0, side), dark)
			_box(look, Vector3(width - 0.6, 0.5, length * 0.95), Vector3(0.0, 1.0, 0.0), metal)
			_box(look, Vector3(width - 0.3, 1.5, 2.0), Vector3(0.0, 1.95, -length * 0.5 + 1.0), tan)
			_box(look, Vector3(width - 0.4, 0.5, 0.05), Vector3(0.0, 2.3, -length * 0.5 - 0.01), glass)
			var top := Node3D.new()
			top.name = "Top"
			top.position = Vector3(0.0, 1.4, length * 0.25)
			top.rotation = Vector3(deg_to_rad(35.0), 0.0, 0.0)
			look.add_child(top)
			for column in [-0.55, 0.55]:
				for row in [0.35, 1.05]:
					_round(top, 0.32, 5.0, Vector3(float(column), float(row), -1.0), Vector3(side, 0.0, 0.0), tan)
		_:
			# A supply truck: the cab and a canvas-covered load.
			for s in [-1.0, 1.0]:
				for along in [-0.35, 0.15, 0.35]:
					_round(look, 0.5, 0.4, Vector3(s * (width * 0.5 - 0.2), 0.5, length * float(along)),
							Vector3(0.0, 0.0, side), dark)
			_box(look, Vector3(width - 0.6, 0.4, length * 0.95), Vector3(0.0, 0.95, 0.0), metal)
			_box(look, Vector3(width - 0.2, 1.4, 1.8), Vector3(0.0, 1.85, -length * 0.5 + 0.9), olive)
			_box(look, Vector3(width - 0.4, 0.5, 0.05), Vector3(0.0, 2.15, -length * 0.5 - 0.01), glass)
			var top := Node3D.new()
			top.name = "Top"
			top.position = Vector3(0.0, 1.15, length * 0.12)
			look.add_child(top)
			_box(top, Vector3(width, 1.9, length * 0.68), Vector3(0.0, 0.95, 0.0), canvas)
	return look
