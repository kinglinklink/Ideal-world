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
const Vfx = preload("res://scripts/vfx.gd")
const EnemyFire = preload("res://scripts/enemy_fire.gd")
const Wanted = preload("res://scripts/wanted.gd")
const Native = preload("res://scripts/native.gd")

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
## The wanted system (wanted.gd decides who is after you; this is how they go
## about it). How far from home a vehicle will chase you, by wanted level, m.
const LEASH := [0.0, 2500.0, 4000.0, 8000.0, 15000.0, 1.0e9]
## How close each kind comes before it stops to shoot, m.
const STANDOFF := {"tank": 900.0, "carrier": 600.0, "launcher": 1.0e9, "truck": 0.0, "soldier": 180.0,
		"police": 60.0, "patrol_boat": 700.0, "frigate": 2500.0}
const PURSUE_SPEED := 1.4      # times their own speed, chasing
const RIFLE_REACH := 450.0     # m: soldiers' rifles at you on the ground
const RIFLE_AIR_REACH := 350.0 # m: and at you flying no higher than this over them
const RIFLE_GAP := 0.9         # s between a soldier's shots
const RIFLE_SPREAD := 0.012
const MAX_CONVOY := 4          # vehicles in one dispatched convoy
const CONVOY_FAR := 2500.0     # m from you, at least, a convoy starts (when not from the base)
## kind: [name, length m, width m, height m, health HP, speed m/s]
const KINDS := {
	"tank": ["Tank", 7.6, 3.6, 2.6, 3000.0, 6.0],
	"carrier": ["Armoured carrier", 6.8, 3.0, 2.4, 1800.0, 8.0],
	"launcher": ["Missile launcher", 9.6, 3.0, 3.4, 1500.0, 7.0],
	"truck": ["Supply truck", 8.0, 2.6, 3.1, 900.0, 9.0],
	"soldier": ["Soldier", 0.6, 0.6, 1.8, 120.0, 2.0],
	"police": ["Police car", 4.8, 1.9, 1.5, 700.0, 16.0],
	"patrol_boat": ["Patrol boat", 14.0, 4.0, 3.2, 1600.0, 12.0],
	"frigate": ["Frigate", 60.0, 9.0, 12.0, 9000.0, 8.0],
}
## Each kind's class for the wanted system.
const CLASSES := {"tank": "ground", "carrier": "ground", "launcher": "aa", "truck": "ground", "soldier": "guard",
		"police": "police", "patrol_boat": "naval", "frigate": "naval"}
## Kinds that sail the lake instead of driving.
const BOATS := ["patrol_boat", "frigate"]
## Kinds that never fire unless the wanted system says they are after you
## (the military's own kinds fire on sight when it is switched off).
const LAWFUL := ["police", "patrol_boat", "frigate"]
const POLICE_REACH := 300.0     # m: the officers' pistols, at you on the ground
const POLICE_GAP := 0.7         # s between shots
const POLICE_SPREAD := 0.02
const FRIGATE_REACH := 4000.0   # m: its 76 mm gun, at you on the water or the ground...
const FRIGATE_AIR_HEIGHT := 150.0   # ...or flying no higher than this (higher, it fires missiles)
const FRIGATE_RELOAD := 1.5     # s between 76 mm shells
const BOAT_DRAFT := 0.6         # m a boat sits below the water
const PATROL_TOWN := 2500.0     # m from a town: police cars patrol there
const PATROL_LAKE := 5000.0     # m from the lake's open water: warships patrol it
const PATROL_ROAM := {"police": 700.0, "naval": 1800.0}

static var enabled := true

var terrain: Node = null           # terrain.gd
var player: Node3D = null          # player.gd
var fire: Node = null              # enemy_fire.gd: their rounds and missiles
var wanted: Node = null            # wanted.gd: whether they are after you
var road_router: Node = null        # police_plus.gd: road_goal() for police chases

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
var _towns: Array = []             # map Vector2 of every town (police patrols)
var _materials: Dictionary = {}    # shared looks, by name
var _meshes: Dictionary = {}
var _kernel: Object = null         # native.gd's WorldKernel (Build 75)
var _gt_call := ""                 # the cross-check: the first call or random number _drive_vehicle took
var _gt_placed: Variant = null     # the cross-check: what _place set, before any such call


func setup() -> void:
	add_to_group("ground_targets")
	Native.seed_rng(_random, "ground_targets.gd")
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
		_towns.append(Vector2(float(at[0]), float(at[1])))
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
		if int(site["alive"]) > 0 and _ordinary(site):
			spots.append(site["centre"])
	return spots


## True for the enemy's own sites (not the base's garrison, a dispatched
## convoy or a police or navy patrol).
static func _ordinary(site: Dictionary) -> bool:
	return not bool(site.get("base", false)) and not bool(site.get("convoy", false)) and not site.has("patrol")


## Keeps new sites `metres` from map point `centre` (x, z): the military base.
func avoid(centre: Vector2, metres: float) -> void:
	_avoid.append([centre, metres])


# --- The wanted system ---------------------------------------------------------------

## For wanted.gd: every vehicle and soldier that can see, {"key", "cls",
## "sensor", "at" (map), "eye" (world)}.
func wanted_units() -> Array:
	var list: Array = []
	for vehicle in _vehicles:
		if bool(vehicle["dead"]) or not is_instance_valid(vehicle["body"]):
			continue
		var kind := str(vehicle["kind"])
		var spec: Array = KINDS[kind]
		var body: AnimatableBody3D = vehicle["body"]
		var cls: String = CLASSES[kind]
		var sensor := "aa" if kind == "launcher" else ("guard" if kind == "soldier" else "ground")
		if kind == "police":
			sensor = "police"
		elif kind in BOATS:
			sensor = "naval"
		list.append({"key": vehicle["key"], "cls": cls, "sensor": sensor, "at": vehicle["at"],
				"eye": body.global_position + Vector3.UP * (float(spec[3]) + 0.5), "state": vehicle["state"]})
	return list


## For wanted.gd: sends more of each class the level calls for than are
## already after you: a convoy of tanks and armoured carriers (from the
## base's motor pool if the base is near enough, or else from somewhere out
## of your sight CONVOY_FAR or more away), police cars (from out of sight a
## kilometre or two off) and warships (on the lake, if you are near it).
func dispatch(from_wanted: Node, toward: Vector3) -> void:
	if not enabled or terrain == null:
		return
	for cls in ["ground", "police", "naval"]:
		_send(from_wanted, toward, str(cls))


## Police chasing from farther than this follow the roads (police_plus.gd).
const ROAD_CHASE := 160.0

const SENT := {"ground": ["tank", "carrier", "carrier", "tank"], "police": ["police"],
		"naval": ["patrol_boat", "patrol_boat", "frigate", "patrol_boat"]}
const SENT_GAP := {"ground": 18.0, "police": 14.0, "naval": 70.0}
## How far off reinforcements start, m: [nearest, farthest].
const SENT_FROM := {"ground": [CONVOY_FAR, CONVOY_FAR * 2.0], "police": [1000.0, 2000.0], "naval": [1500.0, 4000.0]}


func _send(from_wanted: Node, toward: Vector3, cls: String) -> void:
	var wanted_count: int = from_wanted.wanted_responders(cls)
	if wanted_count <= 0:
		return
	var busy := 0
	for vehicle in _vehicles:
		if bool(vehicle["dead"]) or CLASSES[vehicle["kind"]] != cls:
			continue
		if bool(vehicle["convoy"]) or bool((vehicle.get("stance", {}) as Dictionary).get("hostile", false)):
			busy += 1
	var count := mini(wanted_count - busy, MAX_CONVOY)
	if count <= 0:
		return
	var kinds: Array = SENT[cls]
	var first := str(kinds[0])
	var start := Vector2.INF
	var from_base := false
	var base: Node = from_wanted.base
	if cls == "ground" and base != null and is_instance_valid(base) and base.has_method("motor_pool"):
		var pool: Vector2 = base.motor_pool()
		if pool.distance_to(Vector2(toward.x, toward.z)) < LEASH[4]:
			start = pool
			from_base = true
	if start == Vector2.INF:
		start = _out_of_sight(toward, first, float(SENT_FROM[cls][0]), float(SENT_FROM[cls][1]))
	if start == Vector2.INF:
		return
	var id := _next_id
	_next_id += 1
	var site := {"id": id, "centre": start, "alive": 0, "wiped_at": 0.0, "convoy": true}
	_sites.append(site)
	var way := (Vector2(toward.x, toward.z) - start).normalized()
	var heading := atan2(way.x, -way.y)
	var gap: float = SENT_GAP[cls]
	for index in count:
		var kind := str(kinds[index % kinds.size()])
		for attempt in 10:
			var spot := start - way * gap * index + Vector2(_random.randf_range(-8.0, 8.0), _random.randf_range(-8.0, 8.0))
			if _passable(kind, spot):
				_add_vehicle(site, kind, spot, heading)
				break
	if int(site["alive"]) == 0:
		_sites.erase(site)
		return
	for vehicle in _vehicles:
		if int(vehicle["site"]) == id:
			from_wanted.enlist(str(vehicle["key"]))
	var what := {"ground": "ground convoy", "police": "police cars", "naval": "warships"}
	from_wanted.note("%s of %d from %s" % [what[cls], int(site["alive"]), "the base" if from_base else "out of sight"])


## A map spot a `kind` can be at, `near` to `far` from `toward`, with a hill
## between it and you if one can be found.
func _out_of_sight(toward: Vector3, kind := "tank", near := CONVOY_FAR, far := CONVOY_FAR * 2.0) -> Vector2:
	var you: Vector3 = Origin.to_world(toward) + Vector3.UP * 2.0
	if fire != null:
		var aim: Dictionary = fire.target()
		if str(aim.get("kind", "none")) != "none":
			you = aim["position"]
	var fallback := Vector2.INF
	for attempt in 32:
		var angle := _random.randf() * TAU
		var spot := Vector2(toward.x, toward.z) + Vector2(cos(angle), sin(angle)) * _random.randf_range(near, far)
		if not _passable(kind, spot):
			continue
		var eye := Origin.to_world(Vector3(spot.x, _surface_y(kind, spot.x, spot.y) + 3.0, spot.y))
		if fire == null or not fire.clear_line(eye, you):
			return spot
		if fallback == Vector2.INF:
			fallback = spot
	return fallback


## Police cars round the town you are near, and warships on the lake when
## you are near its open water: they only watch until the wanted system
## says they are after you.
func _patrols(here: Vector3) -> void:
	var flat := Vector2(here.x, here.z)
	var police_near := false
	var navy_near := false
	for site in _sites:
		if not site.has("patrol"):
			continue
		var distance := (site["centre"] as Vector2).distance_to(flat)
		if str(site["patrol"]) == "police" and distance < 3000.0:
			police_near = true
		elif str(site["patrol"]) == "naval" and distance < 8000.0:
			navy_near = true
	if not police_near:
		for town in _towns:
			if (town as Vector2).distance_to(flat) < PATROL_TOWN:
				_add_patrol("police", town, ["police", "police"], 300.0, 900.0)
				break
	if not navy_near:
		for attempt in 10:
			var angle := _random.randf() * TAU
			var spot := flat + Vector2(cos(angle), sin(angle)) * _random.randf_range(500.0, PATROL_LAKE)
			if _sailable(spot):
				var fleet := ["patrol_boat", "patrol_boat"]
				if _random.randf() < 0.5:
					fleet.append("frigate")
				_add_patrol("naval", spot, fleet, 0.0, 1200.0)
				break


func _add_patrol(kind_of: String, centre: Vector2, kinds: Array, near: float, far: float) -> void:
	var id := _next_id
	_next_id += 1
	var site := {"id": id, "centre": centre, "alive": 0, "wiped_at": 0.0, "patrol": kind_of,
			"roam": float(PATROL_ROAM[kind_of])}
	_sites.append(site)
	for kind in kinds:
		for attempt in 16:
			var angle := _random.randf() * TAU
			var spot := centre + Vector2(cos(angle), sin(angle)) * _random.randf_range(near, far)
			if _passable(str(kind), spot):
				_add_vehicle(site, str(kind), spot, _random.randf() * TAU)
				break
	if int(site["alive"]) == 0:
		_sites.erase(site)


## Convoys drop away once nobody is after you and you are well clear of
## them, or once they are burnt-out wrecks.
func _tidy_convoys(here: Vector3) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	for index in range(_sites.size() - 1, -1, -1):
		var site: Dictionary = _sites[index]
		if not bool(site.get("convoy", false)):
			continue
		var calm := wanted == null or int(wanted.level) <= 0
		var near := false
		for vehicle in _vehicles:
			if int(vehicle["site"]) != int(site["id"]):
				continue
			var at: Vector3 = vehicle["at"]
			if Vector2(at.x, at.z).distance_to(Vector2(here.x, here.z)) < 1500.0:
				near = true
		var done := int(site["alive"]) <= 0 and now - float(site["wiped_at"]) > WRECK_TIME
		if done or (calm and not near) or not enabled:
			_drop_site(index)


## A roadblock (police_plus.gd): police cars parked at `spots` (map) facing
## `headings`, held there for as long as the site stands. Dropped like a
## patrol once nobody is after you and you are far off, or by drop_site().
func add_roadblock(centre: Vector2, spots: Array, headings: Array) -> int:
	var id := _next_id
	_next_id += 1
	var site := {"id": id, "centre": centre, "alive": 0, "wiped_at": 0.0, "patrol": "roadblock", "roam": 40.0}
	_sites.append(site)
	for index in spots.size():
		var spot: Vector2 = spots[index]
		_add_vehicle(site, "police", spot, float(headings[index]))
		var vehicle: Dictionary = _vehicles[_vehicles.size() - 1]
		vehicle["blockade"] = true
		vehicle["pause"] = 0.0
	return id


## Every police car's map position and whether it is chasing you (tests).
func police_cars() -> Array:
	var list: Array = []
	for vehicle in _vehicles:
		if str(vehicle["kind"]) == "police" and not bool(vehicle["dead"]):
			list.append(vehicle)
	return list


## A site of its own for the military base's garrison (military_base.gd):
## kept until drop_site(), never counted with the ordinary sites.
func add_base_site(centre: Vector2) -> int:
	var id := _next_id
	_next_id += 1
	_sites.append({"id": id, "centre": centre, "alive": 0, "wiped_at": 0.0, "base": true})
	return id


## One vehicle or soldier at base site `site_id`: `extra` may give "post"
## (map Vector2 it stands at) or "route" (map Vector2 points it walks round).
func add_unit(site_id: int, kind: String, spot: Vector2, heading: float, extra := {}) -> int:
	for site in _sites:
		if int(site["id"]) == site_id:
			var id := _add_vehicle(site, kind, spot, heading)
			var vehicle: Dictionary = _vehicles[_vehicles.size() - 1]
			for key in extra:
				vehicle[key] = extra[key]
			return id
	return -1


func drop_site(site_id: int) -> void:
	for index in range(_sites.size() - 1, -1, -1):
		if int(_sites[index]["id"]) == site_id:
			_drop_site(index)


## How many of a site's vehicles and soldiers are still standing.
func site_alive(site_id: int) -> int:
	for site in _sites:
		if int(site["id"]) == site_id:
			return int(site["alive"])
	return 0


## Every vehicle and soldier, for the tests: {"key", "kind", "at", "state", "dead", "convoy", "base"}.
func debug_units() -> Array:
	var list: Array = []
	for vehicle in _vehicles:
		list.append({"key": vehicle["key"], "kind": vehicle["kind"], "at": vehicle["at"], "state": vehicle["state"],
				"dead": vehicle["dead"], "convoy": vehicle["convoy"], "base": vehicle["base"], "id": vehicle["id"]})
	return list


# --- Targets for seekers --------------------------------------------------------------

## Every vehicle still in one piece: {"id", "name", "position" (world, its
## middle), "velocity", "health", "max_health", "radius", "half_length",
## "axis" (world, its nose way)}.
func ground_targets() -> Array:
	var terrain_kernel: Variant = terrain.get("_native") if terrain != null else null
	if terrain_kernel != null and Native.active():
		if _kernel == null:
			_kernel = Native.make("WorldKernel")
		var made: Array = _kernel.ground_list(_vehicles, KINDS)
		if not Native.cross_check:
			return made
		var mine := _ground_targets_gd()
		Native.cross_ground_lists += 1
		if str(made) != str(mine) or made != mine:
			Native.note_difference("ground targets: native %s, GDScript %s" % [str(made), str(mine)])
		return mine
	return _ground_targets_gd()


## The seekers' copy of ground_targets() (logic.gd, Build 77): the same
## targets, put straight into the native SeekKernel.
func seek_targets_into(seek: Object) -> void:
	seek.add_ground_vehicles(_vehicles, KINDS)


func _ground_targets_gd() -> Array:
	var list: Array = []
	for vehicle in _vehicles:
		if not bool(vehicle["dead"]) and str(vehicle["kind"]) != "soldier":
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
		if enabled and wanted != null and Wanted.enabled:
			_patrols(here)
	var here_flat := Vector2(here.x, here.z)
	var aim: Dictionary = fire.target() if fire != null else {}
	var terrain_kernel: Variant = terrain.get("_native")
	if terrain_kernel != null and Native.active() and not Native.cross_check:
		# The same loop in C++ (native.gd): it calls back here as the GDScript does.
		if _kernel == null:
			_kernel = Native.make("WorldKernel")
		_kernel.run_ground(_vehicles, delta, _step, here, aim, Origin.offset, terrain_kernel, wanted, _random,
				[KINDS, _bounds, wanted != null and Wanted.enabled, CLASSES], self)
		_tidy_convoys(here)
		return
	for vehicle in _vehicles:
		var at: Vector3 = vehicle["at"]
		var far := Vector2(at.x, at.z).distance_to(here_flat) > FAR
		var slot := int(vehicle["id"]) % FAR_STEP
		if far and _step % FAR_STEP != slot:
			continue
		if wanted != null and Wanted.enabled and not bool(vehicle["dead"]):
			vehicle["stance"] = wanted.stance(str(vehicle["key"]), str(CLASSES[vehicle["kind"]]), at)
		else:
			vehicle.erase("stance")
		_run(vehicle, delta * (FAR_STEP if far else 1))
		if not bool(vehicle["dead"]) and not aim.is_empty():
			_fight(vehicle, aim, delta * (FAR_STEP if far else 1))
	_tidy_convoys(here)


func _live_sites() -> int:
	var count := 0
	for site in _sites:
		if int(site["alive"]) > 0 and _ordinary(site):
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
		if bool(site.get("base", false)) or bool(site.get("convoy", false)):
			continue   # the base garrison (military_base.gd) and convoys (_tidy_convoys) come and go by their own rules
		if site.has("patrol"):
			var calm := wanted == null or int(wanted.level) <= 0
			if done or not enabled or wanted == null or not Wanted.enabled or (far and calm):
				_drop_site(index)
			continue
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


## True if a map point is open lake water deep enough for a boat.
func _sailable(spot: Vector2) -> bool:
	if not _bounds.has_point(spot):
		return false
	return terrain.is_lake(spot.x, spot.y) and terrain.height_at(spot.x, spot.y) < MapInfo.LAKE_Y - 4.0


## Whether a `kind` can be at a map point: boats on the water, the rest on land.
func _passable(kind: String, spot: Vector2) -> bool:
	return _sailable(spot) if kind in BOATS else _drivable(spot)


## The height a `kind` rides at, at map point (x, z).
func _surface_y(kind: String, x: float, z: float) -> float:
	return MapInfo.LAKE_Y - BOAT_DRAFT if kind in BOATS else terrain.height_at(x, z)


## How far round its site's middle a vehicle roams.
func _roam(vehicle: Dictionary) -> float:
	return float(_site_of(vehicle).get("roam", SITE_RADIUS))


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
	var at := Vector3(spot.x, _surface_y(kind, spot.x, spot.y), spot.y)
	var vehicle := {"id": id, "kind": kind, "site": site["id"], "body": body, "at": at, "heading": heading,
			"speed": 0.0, "velocity": Vector3.ZERO, "goal": spot, "pause": _random.randf_range(0.0, 8.0),
			"health": float(spec[4]), "dead": false, "dead_at": 0.0, "fire": null, "sound": null,
			"basis": Basis.from_euler(Vector3(0.0, -heading, 0.0)), "lean_timer": 0.0,
			"reload": _random.randf_range(1.0, 4.0), "lock": 0.0, "shots": SAM_LOAD, "aimed": 0.0, "burst": 0,
			"gun_wait": 0.0, "seen": false, "look_timer": 0.0, "key": "gt%d" % id, "home": spot,
			"state": "patrol", "detour": 0.0, "detour_side": 1.0, "route_at": 0,
			"base": bool(site.get("base", false)), "convoy": bool(site.get("convoy", false))}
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
		var spot := centre + Vector2(cos(angle), sin(angle)) * _random.randf_range(20.0, _roam(vehicle))
		if _passable(str(vehicle["kind"]), spot):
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
		if str(vehicle["kind"]) in BOATS:
			# A sunk boat settles into the water, burning down to its deck.
			var sunk: Vector3 = vehicle["at"]
			var low := MapInfo.LAKE_Y - float(KINDS[vehicle["kind"]][3]) * 0.6
			if sunk.y > low:
				sunk.y = move_toward(sunk.y, low, 0.25 * delta)
				vehicle["at"] = sunk
				_place(vehicle)
		return
	var order := _orders(vehicle)
	var terrain_kernel: Variant = terrain.get("_native")
	if Native.cross_check and terrain_kernel != null and Native.loaded():
		if _kernel == null:
			_kernel = Native.make("WorldKernel")
		var copy := vehicle.duplicate()
		var native_says: Array = _kernel.check_ground_vehicle(copy, delta, order, Origin.offset, terrain_kernel,
				[KINDS, _bounds])
		_gt_call = ""
		_gt_placed = null
		_drive_vehicle(vehicle, delta, order)
		Native.cross_ground += 1
		var mine := [_gt_call, _gt_placed]
		var same: bool = native_says[0] == mine[0]
		if same and _gt_call == "":
			same = native_says[1] == mine[1]
			for key in ["at", "heading", "speed", "velocity", "pause", "detour", "lean_timer", "basis", "goal"]:
				if vehicle.get(key) != copy.get(key):
					same = false
		if not same:
			Native.note_difference("ground vehicle %s: native %s, GDScript %s" % [str(vehicle.get("id")),
					str(native_says), str(mine)])
		return
	_drive_vehicle(vehicle, delta, order)


## _run for a living vehicle, after its orders: the drive (Build 75: split
## off, so the native kernel can be checked against it).
func _drive_vehicle(vehicle: Dictionary, delta: float, order: String) -> void:
	var spec: Array = KINDS[vehicle["kind"]]
	var at: Vector3 = vehicle["at"]
	var heading: float = vehicle["heading"]
	var want := 0.0
	if order == "hold":
		vehicle["pause"] = 0.0
	elif order == "wander" and float(vehicle["pause"]) > 0.0:
		vehicle["pause"] = float(vehicle["pause"]) - delta
	else:
		var goal: Vector2 = vehicle["goal"]
		var to_goal := goal - Vector2(at.x, at.z)
		if order == "wander" and to_goal.length() < 12.0:
			_note_call("_pick_goal")
			_pick_goal(vehicle)
			if _random.randf() < 0.5:
				vehicle["pause"] = _random.randf_range(4.0, 20.0)
			to_goal = (vehicle["goal"] as Vector2) - Vector2(at.x, at.z)
		var aim_heading := atan2(to_goal.x, -to_goal.y)
		if float(vehicle["detour"]) > 0.0:
			# Round something in the way: off to one side for a while.
			vehicle["detour"] = float(vehicle["detour"]) - delta
			aim_heading += PI * 0.5 * float(vehicle["detour_side"])
		var turn := wrapf(aim_heading - heading, -PI, PI)
		var rate := deg_to_rad(TURN_RATE * (2.0 if str(vehicle["kind"]) == "soldier" else 1.0)) * delta
		heading += clampf(turn, -rate, rate)
		vehicle["heading"] = heading
		want = float(spec[5]) * clampf(1.0 - absf(turn) / PI * 1.5, 0.2, 1.0)
		if order == "chase":
			want *= PURSUE_SPEED * clampf(to_goal.length() / 30.0, 0.0, 1.0)
		# Look ahead for water and hills.
		var forward := Vector2(sin(heading), -cos(heading))
		if not _passable(str(vehicle["kind"]), Vector2(at.x, at.z) + forward * (float(spec[1]) + 6.0)):
			want = 0.0
			if order == "wander":
				_note_call("_pick_goal")
				_pick_goal(vehicle)
				vehicle["heading"] = heading + PI * 0.5 * (1.0 if _random.randf() < 0.5 else -1.0)
			elif float(vehicle["detour"]) <= 0.0:
				_note_call("randf")
				vehicle["detour"] = _random.randf_range(2.0, 4.0)
				vehicle["detour_side"] = 1.0 if _random.randf() < 0.5 else -1.0
	vehicle["speed"] = move_toward(float(vehicle["speed"]), want, 2.0 * delta)
	var speed: float = vehicle["speed"]
	var step := Vector3(sin(heading), 0.0, -cos(heading)) * speed * delta
	at += step
	var ground: float = _surface_y(str(vehicle["kind"]), at.x, at.z)
	var climb := (ground - at.y) / maxf(delta, 0.0001)
	at.y = ground
	vehicle["at"] = at
	vehicle["velocity"] = Vector3(step.x / maxf(delta, 0.0001), clampf(climb, -20.0, 20.0), step.z / maxf(delta, 0.0001))
	vehicle["lean_timer"] = float(vehicle["lean_timer"]) - delta
	if float(vehicle["lean_timer"]) <= 0.0:
		vehicle["lean_timer"] = 0.2
		_lean(vehicle)
	_place(vehicle)


## What a vehicle does this tick, from the wanted system's stance: "chase"
## (its goal set to where it is going), "hold" (stand and shoot, or stand
## guard) or "wander" (its own patrol round its site). Sets vehicle["state"].
func _orders(vehicle: Dictionary) -> String:
	var kind := str(vehicle["kind"])
	var stance: Dictionary = vehicle.get("stance", {})
	var at: Vector3 = vehicle["at"]
	var flat := Vector2(at.x, at.z)
	var home: Vector2 = vehicle["home"]
	var level: int = int(wanted.level) if wanted != null else 0
	var hostile := bool(stance.get("hostile", false))
	if bool(vehicle.get("blockade", false)):
		# A roadblock (police_plus.gd): parked across the road, whatever happens.
		vehicle["state"] = str(stance["state"]) if hostile else "guard"
		return "hold"
	if hostile and stance.get("go") != null and kind != "launcher" and kind != "truck":
		var go: Vector3 = stance["go"]
		var target := Vector2(go.x, go.z)
		var leash: float = LEASH[clampi(level, 0, 5)]
		if bool(vehicle["convoy"]):
			leash = 1.0e9
		elif bool(vehicle["base"]):
			leash = maxf(leash * 0.5, 1500.0)
		if target.distance_to(home) > leash:
			target = home + (target - home).normalized() * leash
		vehicle["state"] = stance["state"]
		var stand: float = STANDOFF[kind] if str(stance["state"]) == "attack" else 25.0
		if flat.distance_to(target) <= stand:
			return "hold"
		if kind == "police" and road_router != null and flat.distance_to(target) > ROAD_CHASE:
			target = road_router.road_goal(vehicle, flat, target)
		vehicle["goal"] = target
		return "chase"
	if hostile:
		vehicle["state"] = stance["state"]
	elif not stance.is_empty():
		vehicle["state"] = "observe" if bool(stance.get("see", false)) else "patrol"
	# Back home after a chase (convoys go back the way they came).
	if not hostile and flat.distance_to(home) > _roam(vehicle) * 1.5:
		vehicle["state"] = "return"
		vehicle["goal"] = home
		return "chase"
	if vehicle.has("post"):
		var post: Vector2 = vehicle["post"]
		if flat.distance_to(post) < 3.0:
			if not hostile:
				vehicle["state"] = "guard"
			return "hold"
		vehicle["goal"] = post
		return "chase"
	if vehicle.has("route"):
		var route: Array = vehicle["route"]
		var next: Vector2 = route[int(vehicle["route_at"]) % route.size()]
		if flat.distance_to(next) < 6.0:
			vehicle["route_at"] = int(vehicle["route_at"]) + 1
			next = route[int(vehicle["route_at"]) % route.size()]
		vehicle["goal"] = next
		return "chase"
	return "wander"


## Tilts a vehicle to the ground under it: the slope along and across.
func _lean(vehicle: Dictionary) -> void:
	var spec: Array = KINDS[vehicle["kind"]]
	if str(vehicle["kind"]) in BOATS:
		# On the water: level, rolling a little as it turns.
		vehicle["basis"] = Basis.from_euler(Vector3(0.0, -float(vehicle["heading"]), 0.0))
		return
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
	var made := _transform_of(vehicle)
	(vehicle["body"] as AnimatableBody3D).global_transform = made
	if _gt_call == "" and _gt_placed == null:
		_gt_placed = made


## The cross-check's note of the first call _drive_vehicle makes.
func _note_call(what: String) -> void:
	if _gt_call == "":
		_gt_call = what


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
	if kind in LAWFUL and (wanted == null or not Wanted.enabled):
		return
	if wanted != null and Wanted.enabled and not bool((vehicle.get("stance", {}) as Dictionary).get("hostile", false)):
		# Not after you: guns stay as they are.
		vehicle["lock"] = 0.0
		vehicle["aimed"] = 0.0
		return
	var spec: Array = KINDS[kind]
	var body: AnimatableBody3D = vehicle["body"]
	var top := body.global_position + body.global_transform.basis.y * float(spec[3])
	var where: Vector3 = aim["position"]
	var distance := top.distance_to(where)
	var airborne := bool(aim["airborne"])
	vehicle["reload"] = float(vehicle["reload"]) - delta
	var reach := 0.0
	var missiles := false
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
		"soldier":
			if not airborne:
				reach = RIFLE_REACH
			elif float(aim["height"]) <= RIFLE_AIR_REACH:
				reach = RIFLE_AIR_REACH
		"police":
			reach = POLICE_REACH if not airborne or float(aim["height"]) <= 40.0 else 0.0
		"patrol_boat":
			if not airborne:
				reach = GUN_REACH
			elif float(aim["height"]) <= GUN_AIR_HEIGHT:
				reach = GUN_AIR_REACH
		"frigate":
			if airborne and float(aim["height"]) > FRIGATE_AIR_HEIGHT:
				missiles = true
				reach = SAM_RANGE * 1.3 * fire.radar_share()
			else:
				reach = FRIGATE_REACH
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
	if kind == "launcher" or missiles:
		_launch_sam(vehicle, aim, top, delta)
		return
	vehicle["aimed"] = float(vehicle["aimed"]) + delta
	if float(vehicle["aimed"]) < AIM_TIME or float(vehicle["reload"]) > 0.0:
		return
	var shell: String = {"tank": "tank", "soldier": "rifle", "police": "pistol", "frigate": "76mm"}.get(kind, "30mm")
	var speed: float = EnemyFire.ROUNDS[shell]["speed"]
	var flight_time := distance / speed
	var lead: Vector3 = where + (aim["velocity"] as Vector3) * flight_time + Vector3.UP * 0.5 * 9.81 * flight_time * flight_time
	var spread := TANK_SPREAD if kind == "tank" else GUN_SPREAD
	var muzzle := top + (lead - top).normalized() * 3.0
	if kind == "tank":
		vehicle["reload"] = TANK_RELOAD
		_fire_one(vehicle, shell, muzzle, lead, spread, "a tank")
		return
	if kind == "soldier":
		vehicle["reload"] = RIFLE_GAP * _random.randf_range(0.7, 1.4)
		_fire_one(vehicle, shell, muzzle, lead, RIFLE_SPREAD, "a soldier")
		return
	if kind == "police":
		vehicle["reload"] = POLICE_GAP * _random.randf_range(0.7, 1.5)
		_fire_one(vehicle, shell, muzzle, lead, POLICE_SPREAD, "the police")
		return
	if kind == "frigate":
		vehicle["reload"] = FRIGATE_RELOAD
		_fire_one(vehicle, shell, muzzle + Vector3.UP * 2.0, lead, TANK_SPREAD * 2.0, "a frigate's gun")
		return
	vehicle["gun_wait"] = float(vehicle["gun_wait"]) - delta
	while float(vehicle["gun_wait"]) <= 0.0:
		vehicle["gun_wait"] = float(vehicle["gun_wait"]) + 1.0 / GUN_RATE
		_fire_one(vehicle, shell, muzzle, lead, spread, "a patrol boat's cannon" if kind == "patrol_boat" else "an armoured carrier's cannon")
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
	fire.lock("sam%d" % int(vehicle["id"]), "Frigate" if str(vehicle["kind"]) == "frigate" else "SAM site", top, "sam")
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
	if str(vehicle["kind"]) == "soldier":
		var to := where - body.global_position
		vehicle["heading"] = atan2(to.x, -to.z)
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
		_crime(vehicle)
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
			_crime(vehicle)
	return []


## You hurt one (Wanted.by_player is set while your weapons do damage): an
## attack on the military, or on the base if it is the garrison's.
func _crime(vehicle: Dictionary) -> void:
	if wanted == null or Wanted.by_player <= 0:
		return
	var dead := bool(vehicle["dead"])
	if dead and bool(vehicle.get("reported_dead", false)):
		return
	if dead:
		vehicle["reported_dead"] = true
	var body: AnimatableBody3D = vehicle["body"]
	var where := body.global_position if is_instance_valid(body) else Origin.to_world(vehicle["at"])
	var cls: String = CLASSES[vehicle["kind"]]
	var offence := "destroy_ground" if dead else "attack_ground"
	if cls == "police":
		offence = "destroy_police" if dead else "attack_police"
	elif cls == "naval":
		offence = "sink_ship" if dead else "attack_ship"
	wanted.report(offence, str(vehicle["key"]), where, str(vehicle["key"]), bool(vehicle.get("base", false)))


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
			if _ordinary(site):
				_waiting = REPLACE_AFTER
				site_wiped.emit(site["centre"])
	var body: AnimatableBody3D = vehicle["body"]
	var spec: Array = KINDS[vehicle["kind"]]
	if str(vehicle["kind"]) == "soldier":
		var fallen: Node3D = body.get_node_or_null("Look")
		if fallen != null:
			fallen.rotation = Vector3(-PI * 0.5, 0.0, 0.0)
			fallen.position = Vector3(0.0, 0.3, 0.9)
		body.collision_layer = 0
		return
	var size: float = spec[2]
	Vfx.fireball(self, body.global_position + Vector3.UP * float(spec[3]) * 0.5, size * 1.5, 8.0, 2000.0)
	var fire := Vfx.make_fire(size * 0.8, false)
	fire.position = Vector3(0.0, float(spec[3]), 0.0)
	body.add_child(fire)
	vehicle["fire"] = fire
	var smoke := Vfx.make_smoke(size)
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
		"police":
			# A saloon in black and white with a light bar.
			var black := _material("police_black", Color(0.05, 0.05, 0.06), 0.4)
			var white := _material("police_white", Color(0.92, 0.92, 0.92), 0.4)
			for s in [-1.0, 1.0]:
				for along in [-0.32, 0.32]:
					_round(look, 0.33, 0.25, Vector3(s * (width * 0.5 - 0.12), 0.33, length * float(along)),
							Vector3(0.0, 0.0, side), dark)
			_box(look, Vector3(width, 0.6, length), Vector3(0.0, 0.62, 0.0), black)
			_box(look, Vector3(width + 0.02, 0.35, length * 0.45), Vector3(0.0, 0.7, 0.0), white)
			_box(look, Vector3(width - 0.2, 0.5, length * 0.5), Vector3(0.0, 1.15, 0.2), black)
			_box(look, Vector3(width - 0.3, 0.42, 0.05), Vector3(0.0, 1.15, -length * 0.05 - 0.01), glass)
			var red_light := _material("police_red", Color(1.0, 0.1, 0.1), 0.3)
			red_light.emission_enabled = true
			red_light.emission = Color(1.0, 0.1, 0.1)
			var blue_light := _material("police_blue", Color(0.15, 0.3, 1.0), 0.3)
			blue_light.emission_enabled = true
			blue_light.emission = Color(0.15, 0.3, 1.0)
			_box(look, Vector3(0.5, 0.12, 0.25), Vector3(-0.3, 1.46, 0.2), red_light)
			_box(look, Vector3(0.5, 0.12, 0.25), Vector3(0.3, 1.46, 0.2), blue_light)
		"patrol_boat":
			# A grey hull, a cabin and a cannon on the foredeck.
			var grey := _material("navy_grey", Color(0.45, 0.48, 0.5), 0.6)
			_box(look, Vector3(width, 1.6, length * 0.8), Vector3(0.0, 0.8, length * 0.1), grey)
			_box(look, Vector3(width * 0.6, 1.4, length * 0.2), Vector3(0.0, 0.9, -length * 0.4), grey)
			_box(look, Vector3(width * 0.7, 1.6, length * 0.3), Vector3(0.0, 2.4, length * 0.1), grey)
			_box(look, Vector3(width * 0.6, 0.4, 0.05), Vector3(0.0, 2.8, -length * 0.05 - 0.01), glass)
			var top := Node3D.new()
			top.name = "Top"
			top.position = Vector3(0.0, 1.6, -length * 0.3)
			look.add_child(top)
			_box(top, Vector3(1.0, 0.6, 1.0), Vector3(0.0, 0.3, 0.0), grey)
			_round(top, 0.07, 2.0, Vector3(0.0, 0.4, -1.2), Vector3(side, 0.0, 0.0), metal)
		"frigate":
			# A long grey hull, a superstructure with a mast and radar, the
			# gun turret forward and missile cells aft.
			var grey := _material("navy_grey", Color(0.45, 0.48, 0.5), 0.6)
			_box(look, Vector3(width, 4.0, length * 0.85), Vector3(0.0, 2.0, length * 0.05), grey)
			_box(look, Vector3(width * 0.5, 3.0, length * 0.12), Vector3(0.0, 1.8, -length * 0.45), grey)
			_box(look, Vector3(width * 0.75, 4.0, length * 0.3), Vector3(0.0, 6.0, length * 0.05), grey)
			_box(look, Vector3(width * 0.6, 0.8, 0.05), Vector3(0.0, 7.2, -length * 0.1 - 0.01), glass)
			_box(look, Vector3(0.6, 8.0, 0.6), Vector3(0.0, 12.0, length * 0.05), metal)
			_box(look, Vector3(3.0, 1.0, 0.3), Vector3(0.0, 14.5, length * 0.05), metal)
			_box(look, Vector3(width * 0.6, 1.0, 6.0), Vector3(0.0, 4.5, length * 0.32), metal)
			var top := Node3D.new()
			top.name = "Top"
			top.position = Vector3(0.0, 4.0, -length * 0.28)
			look.add_child(top)
			_box(top, Vector3(3.0, 1.6, 3.6), Vector3(0.0, 0.8, 0.0), grey)
			_round(top, 0.18, 5.0, Vector3(0.0, 1.0, -3.8), Vector3(side, 0.0, 0.0), metal)
		"soldier":
			# Legs, a body in a vest, a helmeted head and a rifle held across.
			var fatigues := _material("fatigues", Color(0.33, 0.36, 0.24), 0.95)
			var skin := _material("skin", Color(0.72, 0.56, 0.44), 0.8)
			for s in [-0.12, 0.12]:
				_box(look, Vector3(0.16, 0.85, 0.2), Vector3(float(s), 0.43, 0.0), fatigues)
			_box(look, Vector3(0.46, 0.62, 0.28), Vector3(0.0, 1.17, 0.0), olive)
			_box(look, Vector3(0.2, 0.22, 0.22), Vector3(0.0, 1.6, 0.0), skin)
			_box(look, Vector3(0.28, 0.12, 0.3), Vector3(0.0, 1.74, 0.0), olive)
			_box(look, Vector3(0.06, 0.08, 0.9), Vector3(0.18, 1.2, -0.3), dark, "Rifle")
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
