extends Node3D
## Enemy jets: MiG-29s and Su-47s, in flights of one to three, that dogfight
## you when you fly.
##
## A new flight comes every so often from FLIGHT_NEAR to FLIGHT_FAR m away,
## patrolling between spots round you, the wingmen in formation behind the
## leader. Most flights are one or two jets; now and then three.
##
## Each flies by a point-mass flight model: thrust (an afterburner over the
## top), drag that grows with the square of the speed, and more drag the
## harder it pulls. Lift can only pull it toward its own top side, so to turn
## it rolls first, at its roll rate, and then pulls, up to its g limit, which
## falls with the square of the speed below its corner speed.
##
## Who they go after: you in anything flying (a build FLYING_HEIGHT or more
## over the ground) within SEE m. A build on the ground or the water (a car,
## a boat, a tank) and you on foot they leave alone, until you wipe out a
## ground site (ground_targets.gd): then every jet within AGGRO_REACH of it
## comes after you wherever you are, for AGGRO_TIME (and a pair is scrambled
## if none are near). Then they make gun runs at you on the ground: a dive at
## you, firing in range, a pull-out and a run out to come round again.
##
## In a fight each jet leads you with its guns (30 mm, 25 rounds a second, in
## bursts, when its nose is on the aim point and you are in range) and fires
## missiles: an R-73 from 0.4 to 3.5 km within 35 degrees of its nose, an R-77
## from 3 to 9 km within 30 degrees, after holding a lock on you for a moment
## (you get the warning). enemy_fire.gd flies them. Wingmen spread out to
## come at you from different sides. A jet with you on its tail jinks, and one
## chased by your homing missiles breaks hard across their path. They all keep
## clear of the ground and the world's walls.
##
## Your guns, cannons and blasts wear their health down (combat.gd treats them
## as it treats the blimps); past half, they trail smoke and lose some of
## their thrust and g. At nothing a jet blows up and falls burning, going off
## again where it hits the ground. Seekers set for air targets find them
## through air_targets(), with the blimps.

const Native = preload("res://scripts/native.gd")
const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Units = preload("res://scripts/units.gd")
const Sound = preload("res://scripts/sound.gd")
const Profiler = preload("res://scripts/profiler.gd")
const Vfx = preload("res://scripts/vfx.gd")
const ThrustPlume = preload("res://scripts/thrust_plume.gd")
const EnemyFire = preload("res://scripts/enemy_fire.gd")
const Wanted = preload("res://scripts/wanted.gd")

const GRAVITY := 9.81
const MAX_JETS := 6
const MAX_FLIGHTS := 2
const FLIGHT_NEAR := 9000.0      # m from you: new flights appear between these
const FLIGHT_FAR := 13000.0
const DROP := 30000.0            # m: jets not fighting are cleared past this
const SEE := 12000.0             # m: they come for you flying within this
const LET_GO := 20000.0          # m: and give up past this
const FIRST_FLIGHT := 25.0       # s after starting before the first flight comes
const NEXT_FLIGHT := 50.0        # s after a flight is shot down before another comes
const AGGRO_REACH := 12000.0     # m from a wiped-out site: jets this near come after you
const AGGRO_TIME := 240.0        # s they keep after you
const FLOOR := 260.0             # m: they keep at least this over the ground (gun runs: PULL_OUT)
const PULL_OUT := 300.0
const GUN_RANGE := 1500.0
const MISS_BY := 150.0           # m: they turn away from paths that would pass closer to you than this
const GUN_RATE := 25.0
const GUN_CONE := 2.5            # degrees off the nose the guns can be aimed
const GUN_SPREAD := 0.003        # radians
const BURST := 1.0               # s
const BURST_GAP := 0.7
const MISSILE_GAP := 15.0        # s between one jet's missiles
const ID_START := 1000000        # air target ids apart from the blimps'
## kind: name, length m, span m, health HP, max g, corner speed m/s, thrust
## (full afterburner) and dry thrust in g, drag (m/s² per (m/s)²), roll
## rate (degrees a second), missiles carried, 30 mm rounds carried.
const KINDS := {
	"MiG-29": {"name": "MiG-29", "length": 24.0, "span": 16.0, "health": 500.0, "max_g": 9.0, "corner": 230.0,
			"thrust": 1.2, "dry": 0.7, "drag": 4.35e-5, "roll": 240.0, "missiles": ["R-73", "R-73", "R-77"],
			"rounds": 150},
	"Su-47": {"name": "Su-47", "length": 28.0, "span": 21.0, "health": 750.0, "max_g": 10.0, "corner": 210.0,
			"thrust": 1.3, "dry": 0.75, "drag": 4.07e-5, "roll": 270.0, "missiles": ["R-73", "R-73", "R-77", "R-77"],
			"rounds": 150},
}

static var enabled := true

var terrain: Node = null           # terrain.gd
var player: Node3D = null          # player.gd
var fire: Node = null              # enemy_fire.gd: their rounds and missiles
var wanted: Node = null            # wanted.gd: when it is on, it alone decides who they fight

signal news(text: String, subtitle: String)

var drones: Node = null             # drones.gd: yours, which they turn on when one is on them
var _jets: Array = []              # see add_jet
var _flights: Array = []           # {"id", "kind", "goal" (map), "engaged", "aggro_until", "size"}
var _random := RandomNumberGenerator.new()
var _timer := 1.0
var _waiting := FIRST_FLIGHT
var _next_id := ID_START
var _next_flight := 1
var _clock := 0.0
var _bounds := Rect2(-1.0e9, -1.0e9, 2.0e9, 2.0e9)
var _materials: Dictionary = {}
var _chased: Dictionary = {}       # jet id -> [world points of your missiles after it], refreshed often
var _chase_timer := 0.0
var _calm_until := -1.0            # until then, being shot at does not rouse them (you just came back)
var stats := {"spawned": 0, "shot_down": 0, "crashed": 0, "bursts": 0, "missiles": 0}


func setup() -> void:
	add_to_group("air_targets")
	add_to_group("enemy_jets")
	Native.seed_rng(_random, "enemy_jets.gd")
	if terrain != null and terrain.world.has("walls") and not (terrain.world["walls"] as Array).is_empty():
		var low := Vector2(INF, INF)
		var high := Vector2(-INF, -INF)
		for corner in terrain.world["walls"][0]:
			low = Vector2(minf(low.x, float(corner[0])), minf(low.y, float(corner[1])))
			high = Vector2(maxf(high.x, float(corner[0])), maxf(high.y, float(corner[1])))
		_bounds = Rect2(low + Vector2(2500.0, 2500.0), high - low - Vector2(5000.0, 5000.0))


func jet_count() -> int:
	var count := 0
	for jet in _jets:
		if not bool(jet["dead"]):
			count += 1
	return count


func jets() -> Array:
	return _jets


# --- Targets for seekers --------------------------------------------------------------

## Every jet still flying, in the shape blimps.gd's air_targets() gives.
func air_targets() -> Array:
	var list: Array = []
	for jet in _jets:
		if not bool(jet["dead"]):
			list.append(_target_of(jet))
	return list


func air_target(id: int) -> Dictionary:
	for jet in _jets:
		if int(jet["id"]) == id and not bool(jet["dead"]):
			return _target_of(jet)
	return {}


func _target_of(jet: Dictionary) -> Dictionary:
	var spec: Dictionary = KINDS[jet["kind"]]
	var velocity: Vector3 = jet["velocity"]
	return {"id": jet["id"], "name": spec["name"], "position": Origin.to_world(jet["at"]), "velocity": velocity,
			"health": jet["health"], "max_health": spec["health"], "radius": float(spec["span"]) * 0.3,
			"half_length": float(spec["length"]) * 0.5, "axis": velocity.normalized() if velocity.length() > 1.0 else Vector3.FORWARD}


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
	Profiler.add("enemies", started)


func _physics_tick(delta: float) -> void:
	if terrain == null or player == null:
		return
	_clock += delta
	_waiting = maxf(_waiting - delta, 0.0)
	var here := Origin.to_map(player.global_position)
	_timer -= delta
	if _timer <= 0.0:
		_timer = 2.0
		_tidy(here)
		if enabled and _waiting <= 0.0 and jet_count() < MAX_JETS and _live_flights() < MAX_FLIGHTS:
			_add_flight(here, -1, false)
	_chase_timer -= delta
	if _chase_timer <= 0.0:
		_chase_timer = 0.1
		_find_chasers()
	var aim: Dictionary = fire.target() if fire != null else {}
	for flight in _flights:
		_update_flight(flight, aim)
	for index in range(_jets.size() - 1, -1, -1):
		var jet: Dictionary = _jets[index]
		if bool(jet["dead"]):
			if not _fall(jet, delta):
				_drop(index)
			continue
		var theirs := aim
		if drones != null and bool(aim.get("airborne", true)):
			var drone: Dictionary = drones.aim_for(jet["at"], int(jet["id"]))
			if not drone.is_empty():
				theirs = drone
		_fly(jet, theirs, delta)


func _live_flights() -> int:
	var count := 0
	for flight in _flights:
		if _flight_jets(flight).size() > 0:
			count += 1
	return count


func _flight_of(jet: Dictionary) -> Dictionary:
	for flight in _flights:
		if int(flight["id"]) == int(jet["flight"]):
			return flight
	return {}


func _flight_jets(flight: Dictionary) -> Array:
	var list: Array = []
	for jet in _jets:
		if int(jet["flight"]) == int(flight["id"]) and not bool(jet["dead"]):
			list.append(jet)
	return list


## Clears jets far away and not fighting, and flights with nobody left.
func _tidy(here: Vector3) -> void:
	for index in range(_jets.size() - 1, -1, -1):
		var jet: Dictionary = _jets[index]
		var at: Vector3 = jet["at"]
		var flight := _flight_of(jet)
		var fighting := not flight.is_empty() and bool(flight["engaged"])
		var far := Vector2(at.x, at.z).distance_to(Vector2(here.x, here.z)) > DROP
		if (far and not fighting) or (not enabled and not bool(jet["dead"])):
			_drop(index)
	for index in range(_flights.size() - 1, -1, -1):
		if _flight_jets(_flights[index]).is_empty():
			_flights.remove_at(index)


func _drop(index: int) -> void:
	var jet: Dictionary = _jets[index]
	if is_instance_valid(jet["body"]):
		(jet["body"] as Node).queue_free()
	_jets.remove_at(index)


## Clears every jet at once (the tests, switching them off).
func clear() -> void:
	for index in range(_jets.size() - 1, -1, -1):
		_drop(index)
	_flights.clear()


## Sends a flight of `size` jets (-1: a random size) to a spot FLIGHT_NEAR
## to FLIGHT_FAR m from map point `here`. Returns the flight's id, or -1.
func _add_flight(here: Vector3, size: int, aggro: bool, kind := "") -> int:
	for attempt in 12:
		var angle := _random.randf() * TAU
		var spot := Vector2(here.x, here.z) + Vector2(cos(angle), sin(angle)) * _random.randf_range(FLIGHT_NEAR, FLIGHT_FAR)
		if not _bounds.has_point(spot):
			continue
		var height := _ground(spot) + _random.randf_range(1500.0, 3500.0)
		var toward := Vector2(here.x, here.z) - spot
		var heading := atan2(toward.x, -toward.y) + _random.randf_range(-0.8, 0.8)
		return add_flight(Vector3(spot.x, height, spot.y), heading, size, aggro, kind)
	return -1


## Puts a flight up at map point `at`, heading `heading` (a compass turn: 0
## north, toward -Z). size -1 picks one: mostly one or two, now and then
## three. kind "" picks MiG-29s or Su-47s.
func add_flight(at: Vector3, heading: float, size := -1, aggro := false, kind := "") -> int:
	if size < 1:
		var roll := _random.randf()
		size = 1 if roll < 0.4 else (2 if roll < 0.78 else 3)
	if kind == "":
		kind = "MiG-29" if _random.randf() < 0.6 else "Su-47"
	var id := _next_flight
	_next_flight += 1
	var flight := {"id": id, "kind": kind, "goal": at, "engaged": false, "size": size,
			"aggro_until": _clock + AGGRO_TIME if aggro else -1.0}
	_flights.append(flight)
	var forward := Vector3(sin(heading), 0.0, -cos(heading))
	var right := Vector3(cos(heading), 0.0, sin(heading))
	for slot in size:
		var offset := Vector3.ZERO
		if slot == 1:
			offset = right * 80.0 - forward * 80.0
		elif slot == 2:
			offset = -right * 80.0 - forward * 80.0
		add_jet(kind, at + offset, forward * 230.0, id, slot)
	_pick_goal(flight, at)
	stats["spawned"] = int(stats["spawned"]) + size
	return id


## One jet of `kind` at map point `at`, flying at `velocity`, in flight
## `flight` (slot 0 leads). Returns its id.
func add_jet(kind: String, at: Vector3, velocity: Vector3, flight: int, slot: int) -> int:
	var spec: Dictionary = KINDS[kind]
	var body := AnimatableBody3D.new()
	body.name = "EnemyJet"
	body.collision_layer = Units.LAYER_BODIES
	body.collision_mask = 0
	body.sync_to_physics = false
	body.set_meta("structure", self)
	var length: float = spec["length"]
	var span: float = spec["span"]
	var hull := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = length * 0.06
	capsule.height = length
	hull.shape = capsule
	hull.rotation = Vector3(PI * 0.5, 0.0, 0.0)
	body.add_child(hull)
	var wing := CollisionShape3D.new()
	var plate := BoxShape3D.new()
	plate.size = Vector3(span, length * 0.04, length * 0.28)
	wing.shape = plate
	wing.position = Vector3(0.0, 0.0, length * 0.08)
	body.add_child(wing)
	var tails := CollisionShape3D.new()
	var fin := BoxShape3D.new()
	fin.size = Vector3(length * 0.16, length * 0.2, length * 0.2)
	tails.shape = fin
	tails.position = Vector3(0.0, length * 0.11, length * 0.36)
	body.add_child(tails)
	var look := _build_look(kind)
	body.add_child(look)
	var forward := velocity.normalized()
	var up := (Vector3.UP - forward * forward.dot(Vector3.UP)).normalized()
	body.transform = global_transform.affine_inverse() * Transform3D(_basis(forward, up, 0.0), Origin.to_world(at))
	add_child(body)
	var roar := Sound.make_loop("jet_loop", "Machines")
	if roar != null:
		roar.unit_size = 40.0
		roar.max_distance = 5000.0
		roar.volume_db = 2.0
		body.add_child(roar)
		roar.play()
	var id := _next_id
	_next_id += 1
	_jets.append({"id": id, "kind": kind, "flight": flight, "slot": slot, "body": body, "look": look,
			"at": at, "velocity": velocity, "up": up, "throttle": 0.6, "load": 1.0, "health": float(spec["health"]),
			"dead": false, "fall_time": 0.0, "sound": roar, "smoke": null, "missiles": (spec["missiles"] as Array).duplicate(),
			"rounds": int(spec["rounds"]), "gun_wait": 0.0, "burst": 0.0, "resting": 0.0, "lock": 0.0, "lock_kind": "",
			"next_missile": _clock + 4.0, "run": "in", "run_timer": 0.0, "out_way": Vector3.FORWARD,
			"jink": 1.0, "jink_timer": 0.0, "spread": _random.randf_range(-1.0, 1.0)})
	return id


func _ground(spot: Vector2) -> float:
	var height: float = terrain.height_at(spot.x, spot.y)
	if terrain.is_lake(spot.x, spot.y):
		return maxf(height, MapInfo.LAKE_Y)
	return height


func _pick_goal(flight: Dictionary, near: Vector3) -> void:
	var here := Origin.to_map(player.global_position) if player != null else near
	for attempt in 10:
		var angle := _random.randf() * TAU
		var spot := Vector2(here.x, here.z) + Vector2(cos(angle), sin(angle)) * _random.randf_range(4000.0, 11000.0)
		if _bounds.has_point(spot):
			flight["goal"] = Vector3(spot.x, _ground(spot) + _random.randf_range(1500.0, 4000.0), spot.y)
			return
	flight["goal"] = Vector3(_bounds.get_center().x, 3000.0, _bounds.get_center().y)


# --- Who they fight -------------------------------------------------------------------

## A ground site was wiped out at map point `centre` (x, z): every jet within
## AGGRO_REACH comes after you. With none near, a pair is scrambled.
func alert(centre: Vector2) -> void:
	if not enabled:
		return
	var roused := 0
	for flight in _flights:
		for jet in _flight_jets(flight):
			var at: Vector3 = jet["at"]
			if Vector2(at.x, at.z).distance_to(centre) < AGGRO_REACH:
				flight["aggro_until"] = _clock + AGGRO_TIME
				roused += 1
				break
	if roused == 0 and jet_count() < MAX_JETS:
		var at := Vector3(centre.x, 0.0, centre.y)
		if _add_flight(at, 2, true, "MiG-29") >= 0:
			news.emit("Enemy jets scrambled", "A pair of MiG-29s is coming for you")
			return
	if roused > 0:
		news.emit("Enemy jets alerted", "Jets nearby are coming for you")


## Back to patrolling: you died and came back.
func calm() -> void:
	_calm_until = _clock + 10.0
	for flight in _flights:
		flight["aggro_until"] = -1.0
		flight["engaged"] = false


func _aggro(flight: Dictionary) -> bool:
	return float(flight["aggro_until"]) > _clock


## Whether a flight goes after you this tick.
func _update_flight(flight: Dictionary, aim: Dictionary) -> void:
	var members := _flight_jets(flight)
	if members.is_empty():
		flight["engaged"] = false
		return
	var kind := str(aim.get("kind", "none"))
	if kind == "none" or not EnemyFire.enabled:
		flight["engaged"] = false
		flight["searching"] = false
		return
	if wanted != null and Wanted.enabled:
		_wanted_flight(flight, members)
		return
	var where := Origin.to_map(aim["position"])
	var nearest := INF
	for jet in members:
		nearest = minf(nearest, (jet["at"] as Vector3).distance_to(where))
	if _aggro(flight):
		flight["engaged"] = nearest < LET_GO * 1.5
	elif bool(aim["airborne"]):
		if not bool(flight["engaged"]) and nearest < SEE * (fire.radar_share() if fire != null else 1.0):
			flight["engaged"] = true
			var name := str(KINDS[flight["kind"]]["name"])
			var many := members.size()
			news.emit("Enemy jets" if many > 1 else "Enemy jet",
					"%s %s%s coming at you" % ["A" if many == 1 else ("Two" if many == 2 else "Three"), name,
					"" if many == 1 else "s", ])
		elif nearest > LET_GO:
			flight["engaged"] = false
	else:
		flight["engaged"] = false


## With the wanted system on: a flight fights you only while one of its
## jets is after you and sees you (or hears where you are by radio); after
## you but not knowing where you are, it flies to where you were last seen
## and circles there; otherwise it patrols, peacefully.
func _wanted_flight(flight: Dictionary, members: Array) -> void:
	var best := {}
	for jet in members:
		var stance: Dictionary = wanted.stance(_key_of(jet), "air", jet["at"])
		jet["state"] = stance["state"]
		if not bool(stance["hostile"]):
			continue
		if best.is_empty() or str(stance["state"]) in ["attack", "pursue"]:
			best = stance
	var was := bool(flight["engaged"])
	if best.is_empty():
		flight["engaged"] = false
		if bool(flight.get("searching", false)):
			flight["searching"] = false
			_pick_goal(flight, (members[0] as Dictionary)["at"])
		return
	if str(best["state"]) in ["attack", "pursue"]:
		flight["engaged"] = true
		flight["searching"] = false
		if not was:
			var name := str(KINDS[flight["kind"]]["name"])
			news.emit("Enemy jets" if members.size() > 1 else "Enemy jet", "%s coming at you" % name)
		return
	flight["engaged"] = false
	if best.get("go") != null:
		var go: Vector3 = best["go"]
		flight["searching"] = true
		flight["goal"] = Vector3(go.x, _ground(Vector2(go.x, go.z)) + 1200.0, go.z)


func _key_of(jet: Dictionary) -> String:
	return "ej%d" % int(jet["id"])


## For wanted.gd: every jet in the air, {"key", "cls", "sensor", "at", "eye"}.
func wanted_units() -> Array:
	var list: Array = []
	for jet in _jets:
		if bool(jet["dead"]):
			continue
		list.append({"key": _key_of(jet), "cls": "air", "sensor": "air", "at": jet["at"],
				"eye": Origin.to_world(jet["at"]), "state": jet.get("state", "patrol")})
	return list


## For wanted.gd: if the level calls for more jets than are after you, a
## pair (or one) is scrambled from the base's runway if it is within reach,
## or else comes in from out of sight. They are enlisted: after you
## wherever they start.
func dispatch(from_wanted: Node, toward: Vector3) -> void:
	if not enabled or terrain == null:
		return
	var needed: int = from_wanted.wanted_responders("air")
	if needed <= 0:
		return
	var busy := 0
	for jet in _jets:
		if not bool(jet["dead"]) and str(jet.get("state", "patrol")) not in ["patrol", "observe"]:
			busy += 1
	var count := mini(needed - busy, 2)
	if count <= 0 or jet_count() + count > MAX_JETS + 2:
		return
	var id := -1
	var base: Node = from_wanted.base
	if base != null and is_instance_valid(base) and base.has_method("scramble_point"):
		var start: Array = base.scramble_point()
		var from: Vector3 = start[0]
		if Vector2(from.x, from.z).distance_to(Vector2(toward.x, toward.z)) < 40000.0:
			id = add_flight(from, float(start[1]), count, false, "MiG-29")
			if id >= 0:
				from_wanted.note("jets scrambled from the base: %d" % count)
				news.emit("Jets scrambled", "Fighters are taking off from the military base")
	if id < 0:
		id = _add_flight(toward, count, false)
		if id >= 0:
			from_wanted.note("jets sent from out of sight: %d" % count)
	if id < 0:
		return
	for jet in _jets:
		if int(jet["flight"]) == id:
			from_wanted.enlist(_key_of(jet))


## Your homing missiles in the air and which jets they are after.
func _find_chasers() -> void:
	_chased.clear()
	if _jets.is_empty():
		return
	for node in get_tree().get_nodes_in_group("logic"):
		if not node.has_method("chasing"):
			continue
		for jet in _jets:
			if bool(jet["dead"]):
				continue
			var points: Array = node.chasing(int(jet["id"]))
			if not points.is_empty():
				var list: Array = _chased.get(int(jet["id"]), [])
				list.append_array(points)
				_chased[int(jet["id"])] = list


# --- Flying ---------------------------------------------------------------------------

## The way a jet wants to go this tick (a unit vector, map) and its throttle,
## then the flight model moves it there as best it can.
func _fly(jet: Dictionary, aim: Dictionary, delta: float) -> void:
	var spec: Dictionary = KINDS[jet["kind"]]
	var flight := _flight_of(jet)
	var at: Vector3 = jet["at"]
	var velocity: Vector3 = jet["velocity"]
	var speed := maxf(velocity.length(), 1.0)
	var forward := velocity / speed
	var want := forward
	var throttle := 0.6
	var hard := false   # pull as hard as it can
	var firing := false
	var fighting := not flight.is_empty() and bool(flight["engaged"]) and str(aim.get("kind", "none")) != "none"
	if fighting:
		var plan := _fight(jet, flight, aim, delta)
		want = plan[0]
		throttle = plan[1]
		hard = plan[2]
		firing = plan[3]
	else:
		jet["lock"] = 0.0
		var plan := _patrol(jet, flight)
		want = plan[0]
		throttle = plan[1]
	# Keep off the ground, out of the walls and below the ceiling: these
	# come before anything else.
	var height := at.y - _ground(Vector2(at.x, at.z))
	var running_in := fighting and not bool(aim["airborne"]) and str(jet["run"]) == "in"
	var ahead := at + velocity * (2.5 if running_in else 4.0)
	var height_ahead := ahead.y - _ground(Vector2(ahead.x, ahead.z))
	var lowest := PULL_OUT * 0.6 if running_in else FLOOR
	if height < lowest or height_ahead < lowest * 0.6:
		var level := Vector3(forward.x, 0.0, forward.z).normalized()
		want = (level + Vector3.UP * (2.0 if height < lowest * 0.5 else 1.0)).normalized()
		hard = true
		throttle = 1.0
		firing = false
	elif at.y > 9000.0 and want.y > 0.0:
		want = Vector3(want.x, -0.1, want.z).normalized()
	var flat := Vector2(at.x, at.z)
	if not _bounds.has_point(flat):
		var home := _bounds.get_center() - flat
		var back := Vector3(home.x, 0.0, home.y).normalized()
		want = (back + Vector3.UP * 0.1).normalized()
		hard = true
	if speed < 110.0 and forward.y > 0.2:
		want = (Vector3(forward.x, 0.0, forward.z).normalized() + Vector3.DOWN * 0.4).normalized()
		throttle = 1.0
	_move(jet, want, throttle, hard, delta)
	if firing:
		_shoot(jet, aim, delta)
	else:
		jet["burst"] = 0.0
		jet["gun_wait"] = maxf(float(jet["gun_wait"]) - delta, 0.0)
	_place(jet)


## Patrolling: the leader to its goal, then a new one; the wingmen in their
## places behind it.
func _patrol(jet: Dictionary, flight: Dictionary) -> Array:
	var at: Vector3 = jet["at"]
	var velocity: Vector3 = jet["velocity"]
	var leader := {}
	for other in _flight_jets(flight):
		if int(other["slot"]) < int(jet["slot"]) and (leader.is_empty() or int(other["slot"]) < int(leader["slot"])):
			leader = other
	if leader.is_empty() or flight.is_empty():
		var goal: Vector3 = flight.get("goal", at + velocity)
		if Vector2(goal.x, goal.z).distance_to(Vector2(at.x, at.z)) < 1500.0 and not flight.is_empty() \
				and not bool(flight.get("searching", false)):
			_pick_goal(flight, at)
			goal = flight["goal"]
		var to_goal := goal - at
		var level := Vector3(to_goal.x, 0.0, to_goal.z).normalized()
		var climb := clampf((goal.y - at.y) / 2000.0, -0.25, 0.25)
		var speed := velocity.length()
		return [(level + Vector3.UP * climb).normalized(), clampf(0.55 + (230.0 - speed) / 100.0, 0.3, 1.0)]
	# In formation: back and out to one side of the leader.
	var lead_velocity: Vector3 = leader["velocity"]
	var lead_forward := lead_velocity.normalized()
	var lead_right := lead_forward.cross(Vector3.UP).normalized()
	var side := 1.0 if int(jet["slot"]) % 2 == 1 else -1.0
	var place: Vector3 = (leader["at"] as Vector3) + lead_right * side * 90.0 * ceil(float(jet["slot"]) / 2.0) - lead_forward * 90.0
	var to_place := place - at
	var aim_point := place + lead_forward * 600.0
	var want := (aim_point - at).normalized()
	var behind := to_place.dot(lead_forward)   # + : the place is ahead of it
	var throttle := clampf(0.55 + behind / 150.0 + (lead_velocity.length() - velocity.length()) / 60.0, 0.2, 1.0)
	return [want, throttle]


## Fighting: [way to go, throttle, pull hard, fire the guns].
func _fight(jet: Dictionary, flight: Dictionary, aim: Dictionary, delta: float) -> Array:
	var spec: Dictionary = KINDS[jet["kind"]]
	var at: Vector3 = jet["at"]
	var velocity: Vector3 = jet["velocity"]
	var speed := maxf(velocity.length(), 1.0)
	var forward := velocity / speed
	var where := Origin.to_map(aim["position"])
	var their_velocity: Vector3 = aim["velocity"]
	var to := where - at
	var distance := maxf(to.length(), 1.0)
	var line := to / distance
	var airborne := bool(aim["airborne"])
	# Where to point the guns: where you will be when the rounds get there,
	# and a little above for their drop.
	var flight_time := distance / (880.0 + maxf(speed * forward.dot(line), 0.0))
	var lead := where + their_velocity * flight_time + Vector3.UP * 0.5 * GRAVITY * flight_time * flight_time
	var to_lead := (lead - at).normalized()
	# Your homing missiles after it: break hard across their path.
	var chasers: Array = _chased.get(int(jet["id"]), [])
	for point in chasers:
		var from := Origin.to_map(point)
		var gap := at.distance_to(from)
		if gap < 3000.0:
			var away := (at - from) / maxf(gap, 1.0)
			var across := away.cross(Vector3.UP)
			if across.length() < 0.1:
				across = forward.cross(Vector3.UP)
			across = across.normalized()
			if across.dot(forward) < 0.0:
				across = -across
			jet["lock"] = 0.0
			return [(across + Vector3.DOWN * 0.15).normalized(), 1.0, true, false]
	if not airborne:
		return _gun_run(jet, aim, where, lead, distance)
	var throttle := clampf((330.0 - speed) / 60.0, 0.5, 1.0)
	if distance > 5000.0:
		throttle = 0.95
	var want := to_lead if distance < 2500.0 else (where + their_velocity * minf(distance / 700.0, 6.0) - at).normalized()
	var hard := distance < 4000.0
	# You on its tail with your nose on it: jink, switching sides.
	var their_forward := their_velocity.normalized() if their_velocity.length() > 20.0 else Vector3.ZERO
	var on_tail := distance < 1800.0 and their_forward.dot(-line) > 0.94 and forward.dot(line) < 0.3
	if on_tail:
		jet["jink_timer"] = float(jet["jink_timer"]) - delta
		if float(jet["jink_timer"]) <= 0.0:
			jet["jink_timer"] = _random.randf_range(1.5, 3.0)
			jet["jink"] = -float(jet["jink"])
		var across := forward.cross(Vector3.UP).normalized() * float(jet["jink"])
		want = (across + Vector3.UP * _random.randf_range(-0.2, 0.4) * 0.5).normalized()
		throttle = 1.0
		hard = true
	elif distance > 3500.0:
		# Wingmen fan out to come from the sides.
		var slot := int(jet["slot"])
		if slot > 0:
			var side := 1.0 if slot % 2 == 1 else -1.0
			want = want.rotated(Vector3.UP, side * 0.45).normalized()
	# Not into you: if the two paths will pass within MISS_BY in the next few
	# seconds, break away from where you will be.
	var head_on := false
	var relative := their_velocity - velocity
	if relative.length_squared() > 1.0:
		var meet := -to.dot(relative) / relative.length_squared()
		var passing := to + relative * meet
		if meet > 0.0 and meet < 3.0 and passing.length() < MISS_BY:
			var away := -passing
			if away.length() < 5.0:
				away = (forward.cross(Vector3.UP) + Vector3.UP * 0.5) * (1.0 if int(jet["id"]) % 2 == 0 else -1.0)
			away = away - forward * away.dot(forward)
			want = (forward + away.normalized() * 2.0).normalized()
			hard = true
			head_on = true
	# Keep apart from the others in the flight.
	for other in _flight_jets(flight):
		if other == jet:
			continue
		var gap: Vector3 = at - (other["at"] as Vector3)
		if gap.length() < 300.0:
			want = (want + gap.normalized() * 0.6).normalized()
	_missiles(jet, aim, distance, forward, line)
	var gun_ok := distance < GUN_RANGE and rad_to_deg(forward.angle_to(to_lead)) < GUN_CONE and not on_tail and not head_on
	return [want, throttle, hard, gun_ok]


## A gun run at you on the ground: dive in, fire in range, pull out, run out
## a few km and come round again.
func _gun_run(jet: Dictionary, aim: Dictionary, where: Vector3, lead: Vector3, distance: float) -> Array:
	var at: Vector3 = jet["at"]
	var velocity: Vector3 = jet["velocity"]
	var forward := velocity.normalized()
	var height := at.y - _ground(Vector2(at.x, at.z))
	jet["lock"] = 0.0
	if str(jet["run"]) == "in":
		var to_lead := (lead - at).normalized()
		if distance < 600.0 or (height < PULL_OUT and forward.y < -0.1):
			jet["run"] = "out"
			jet["run_timer"] = 10.0
			var level := Vector3(forward.x, 0.0, forward.z)
			jet["out_way"] = level.normalized() if level.length() > 0.1 else Vector3.FORWARD
			return [(Vector3(forward.x, 0.0, forward.z).normalized() + Vector3.UP).normalized(), 1.0, true, false]
		var throttle := clampf((260.0 - velocity.length()) / 60.0, 0.3, 1.0)
		var gun_ok := distance < GUN_RANGE and rad_to_deg(forward.angle_to(to_lead)) < GUN_CONE
		# From far off, or turning back round toward you, come in level at a
		# good height before the dive.
		if distance > 4000.0 or forward.dot((where - at).normalized()) < 0.5:
			var flat := Vector3(where.x - at.x, 0.0, where.z - at.z).normalized()
			var climb := clampf((where.y + 1500.0 - at.y) / 1500.0, -0.3, 0.3)
			return [(flat + Vector3.UP * climb).normalized(), 0.9, false, false]
		return [to_lead, throttle, true, gun_ok]
	jet["run_timer"] = float(jet["run_timer"]) - 1.0 / float(Engine.physics_ticks_per_second)
	if float(jet["run_timer"]) <= 0.0 or (distance > 4500.0 and height > 900.0):
		jet["run"] = "in"
	var out_way: Vector3 = jet["out_way"]
	var climb := 0.35 if height < 1200.0 else 0.0
	return [(out_way + Vector3.UP * climb).normalized(), 1.0, false, false]


## The flight model: roll toward the pull wanted, pull up to the g it can,
## thrust and drag along the way it flies.
func _move(jet: Dictionary, want: Vector3, throttle: float, hard: bool, delta: float) -> void:
	var spec: Dictionary = KINDS[jet["kind"]]
	var velocity: Vector3 = jet["velocity"]
	var speed := maxf(velocity.length(), 1.0)
	var forward := velocity / speed
	var up: Vector3 = jet["up"]
	var worn := 0.8 if float(jet["health"]) < float(spec["health"]) * 0.5 else 1.0
	var most_g := float(spec["max_g"]) * minf(1.0, pow(speed / float(spec["corner"]), 2.0)) * worn
	# The turn wanted: a rate in proportion to how far off it points.
	var angle := forward.angle_to(want)
	var across := want - forward * want.dot(forward)
	var turn := Vector3.ZERO
	if across.length() < 0.0001 and angle > 3.0:
		across = up
	if across.length() > 0.0001 and angle > 0.0005:
		var rate := minf(angle * (3.5 if hard else 1.6), most_g * GRAVITY / speed)
		turn = across.normalized() * rate * speed
	var gravity := Vector3.DOWN * GRAVITY
	var lift := turn - (gravity - forward * gravity.dot(forward))
	# Roll toward the lift wanted, unless it is a gentle push (then go a little negative).
	var lift_size := lift.length()
	if lift_size > 0.5:
		var lift_way := lift / lift_size
		var roll_to := atan2(forward.dot(up.cross(lift_way)), up.dot(lift_way))
		if not (absf(roll_to) > deg_to_rad(120.0) and lift_size < 2.5 * GRAVITY):
			var step := deg_to_rad(float(spec["roll"])) * worn * delta
			up = up.rotated(forward, clampf(roll_to, -step, step))
	var load := clampf(lift.dot(up) / GRAVITY, -2.5, most_g)
	jet["load"] = load
	# Thrust: dry up to 0.8 throttle, the afterburner above.
	jet["throttle"] = move_toward(float(jet["throttle"]), throttle, delta * 0.8)
	var power: float = jet["throttle"]
	var thrust := float(spec["dry"]) * power / 0.8 if power <= 0.8 else lerpf(float(spec["dry"]), float(spec["thrust"]), (power - 0.8) / 0.2)
	var corner: float = spec["corner"]
	var induced := 2.2 * GRAVITY * pow(load / float(spec["max_g"]), 2.0) * pow(corner / maxf(speed, 60.0), 2.0)
	var along := thrust * GRAVITY * worn - float(spec["drag"]) * speed * speed - induced
	velocity += (up * load * GRAVITY + gravity + forward * along) * delta
	jet["velocity"] = velocity
	var new_forward := velocity.normalized()
	up = (up - new_forward * up.dot(new_forward)).normalized()
	jet["up"] = up
	jet["at"] = (jet["at"] as Vector3) + velocity * delta
	var at: Vector3 = jet["at"]
	if at.y < _ground(Vector2(at.x, at.z)) + 2.0:
		stats["crashed"] = int(stats["crashed"]) + 1
		_shoot_down(jet)


static func _basis(forward: Vector3, up: Vector3, attack: float) -> Basis:
	var right := forward.cross(up).normalized()
	var nose := forward.rotated(right, attack)
	var top := up.rotated(right, attack)
	return Basis(right, top, -nose).orthonormalized()


func _place(jet: Dictionary) -> void:
	var body: AnimatableBody3D = jet["body"]
	if not is_instance_valid(body):
		return
	var spec: Dictionary = KINDS[jet["kind"]]
	var velocity: Vector3 = jet["velocity"]
	var speed := maxf(velocity.length(), 1.0)
	var attack := deg_to_rad(clampf(float(jet["load"]) * 1.4 * pow(float(spec["corner"]) / speed, 2.0), -4.0, 22.0))
	body.global_transform = Transform3D(_basis(velocity / speed, jet["up"], attack), Origin.to_world(jet["at"]))
	var burner := float(jet["throttle"]) > 0.82
	var look: Node3D = jet["look"]
	# Build 96: the plumes (thrust_plume.gd) show the throttle, dry up to 0.8
	# and the afterburner above, where the flight model lights it; the old
	# afterburner cones stay hidden under them.
	var throttle := 0.0 if bool(jet.get("dead", false)) else clampf(float(jet["throttle"]), 0.0, 1.0)
	var dry := minf(throttle / ThrustPlume.BURN_FROM, 1.0)
	var burn := clampf((throttle - ThrustPlume.BURN_FROM) / (1.0 - ThrustPlume.BURN_FROM), 0.0, 1.0)
	var delta := get_physics_process_delta_time()
	for flame in look.get_children():
		var named := str(flame.name)
		if named.begins_with("Burner"):
			(flame as Node3D).visible = burner and not flame.has_meta("plume")
		elif named.begins_with("Plume"):
			flame.call("show_thrust", dry, burn, delta)
	var sound: AudioStreamPlayer3D = jet["sound"]
	if sound != null and is_instance_valid(sound):
		sound.pitch_scale = 0.7 + float(jet["throttle"]) * 0.5


# --- Weapons --------------------------------------------------------------------------

## Locks and missiles: a lock held a moment (you are warned), then a launch.
func _missiles(jet: Dictionary, aim: Dictionary, distance: float, forward: Vector3, line: Vector3) -> void:
	var left: Array = jet["missiles"]
	if aim.has("drone") or left.is_empty() or fire == null or _clock < float(jet["next_missile"]):
		jet["lock"] = 0.0
		return
	var off := rad_to_deg(forward.angle_to(line))
	var kind := ""
	if left.has("R-73") and distance > 400.0 and distance < 3500.0 and off < 35.0:
		kind = "R-73"
	elif left.has("R-77") and distance > 3000.0 and distance < 9000.0 * fire.radar_share() and off < 30.0:
		kind = "R-77"
	if kind == "" or (kind != str(jet["lock_kind"]) and float(jet["lock"]) > 0.0):
		jet["lock"] = 0.0
		jet["lock_kind"] = kind
		return
	jet["lock_kind"] = kind
	var spec: Dictionary = KINDS[jet["kind"]]
	var body: AnimatableBody3D = jet["body"]
	fire.lock("jet%d" % int(jet["id"]), str(spec["name"]), body.global_position, "jet")
	# Jamming slows a radar lock; the R-73 looks for your heat, not with radar.
	var rate: float = fire.radar_lock_rate() if kind == "R-77" else 1.0
	jet["lock"] = float(jet["lock"]) + rate / float(Engine.physics_ticks_per_second)
	var hold := 1.5 if kind == "R-73" else 2.5
	if float(jet["lock"]) >= hold and fire.can_launch():
		left.erase(kind)
		jet["lock"] = 0.0
		jet["next_missile"] = _clock + MISSILE_GAP
		stats["missiles"] = int(stats["missiles"]) + 1
		var down := -(jet["up"] as Vector3) * 2.0
		fire.launch(kind, body.global_position + down + forward * float(spec["length"]) * 0.1,
				jet["velocity"] as Vector3, "a %s's %s" % [spec["name"], kind], [body.get_rid()])


## The guns, in bursts.
func _shoot(jet: Dictionary, aim: Dictionary, delta: float) -> void:
	if fire == null or int(jet["rounds"]) <= 0:
		return
	if float(jet["resting"]) > 0.0:
		jet["resting"] = float(jet["resting"]) - delta
		return
	jet["burst"] = float(jet["burst"]) + delta
	if float(jet["burst"]) > BURST:
		jet["burst"] = 0.0
		jet["resting"] = BURST_GAP
		stats["bursts"] = int(stats["bursts"]) + 1
		return
	jet["gun_wait"] = float(jet["gun_wait"]) - delta
	var spec: Dictionary = KINDS[jet["kind"]]
	var body: AnimatableBody3D = jet["body"]
	var velocity: Vector3 = jet["velocity"]
	var forward := velocity.normalized()
	var at := body.global_position
	var where: Vector3 = aim["position"]
	var to := where - at
	var flight_time := to.length() / 880.0
	var lead: Vector3 = where + (aim["velocity"] as Vector3) * flight_time + Vector3.UP * 0.5 * GRAVITY * flight_time * flight_time
	var right := forward.cross(jet["up"] as Vector3).normalized()
	var muzzle := at + forward * float(spec["length"]) * 0.3 - right * 1.2
	while float(jet["gun_wait"]) <= 0.0 and int(jet["rounds"]) > 0:
		jet["gun_wait"] = float(jet["gun_wait"]) + 1.0 / GUN_RATE
		jet["rounds"] = int(jet["rounds"]) - 1
		var way := (lead - muzzle).normalized()
		if rad_to_deg(way.angle_to(forward)) > GUN_CONE:
			way = forward
		way = (way + Vector3(_random.randfn(0.0, GUN_SPREAD), _random.randfn(0.0, GUN_SPREAD), _random.randfn(0.0, GUN_SPREAD))).normalized()
		fire.fire_round("30mm", muzzle, way, velocity, "a %s's cannon" % spec["name"], [body.get_rid()])


# --- Damage (combat.gd treats these like the blimps) ----------------------------------

func _jet_of(collider: Object) -> Dictionary:
	for jet in _jets:
		if jet["body"] == collider:
			return jet
	return {}


func damage_piece(collider: Object, _shape: int, amount: float) -> Array:
	var jet := _jet_of(collider)
	if not jet.is_empty():
		_hurt(jet, amount)
		_crime(jet)
	return []


func blast(centre: Vector3, radius: float, peak: float) -> Array:
	for jet in _jets:
		if bool(jet["dead"]) or not is_instance_valid(jet["body"]):
			continue
		var distance := surface_distance(_target_of(jet), centre)
		if distance < radius:
			_hurt(jet, peak * (1.0 - distance / radius))
			_crime(jet)
	return []


## You hit one (Wanted.by_player is set while your weapons do damage).
func _crime(jet: Dictionary) -> void:
	if wanted == null or Wanted.by_player <= 0:
		return
	var dead := bool(jet["dead"])
	if dead and bool(jet.get("reported_dead", false)):
		return
	if dead:
		jet["reported_dead"] = true
	wanted.report("destroy_aircraft" if dead else "attack_aircraft", _key_of(jet), Origin.to_world(jet["at"]), _key_of(jet))


func _hurt(jet: Dictionary, amount: float) -> void:
	if bool(jet["dead"]):
		return
	var spec: Dictionary = KINDS[jet["kind"]]
	var was := float(jet["health"])
	jet["health"] = maxf(was - amount, 0.0)
	var half := float(spec["health"]) * 0.5
	if was > half and float(jet["health"]) <= half and float(jet["health"]) > 0.0:
		var smoke := Vfx.make_smoke(2.0)
		smoke.position = Vector3(0.0, 0.5, float(spec["length"]) * 0.4)
		(jet["body"] as Node3D).add_child(smoke)
		jet["smoke"] = smoke
	# Shot at: the whole flight comes after you for a while, wherever you
	# are (not for the wreck of your last build going off after you died).
	var flight := _flight_of(jet)
	var someone := fire != null and str(fire.target().get("kind", "none")) != "none"
	if (wanted == null or not Wanted.enabled) and someone and _clock > _calm_until and not flight.is_empty() \
			and float(flight["aggro_until"]) < _clock + 60.0:
		flight["aggro_until"] = _clock + 60.0
	if float(jet["health"]) <= 0.0:
		stats["shot_down"] = int(stats["shot_down"]) + 1
		_shoot_down(jet)


func _shoot_down(jet: Dictionary) -> void:
	if bool(jet["dead"]):
		return
	jet["dead"] = true
	jet["fall_time"] = 0.0
	jet["lock"] = 0.0
	var spec: Dictionary = KINDS[jet["kind"]]
	var body: AnimatableBody3D = jet["body"]
	Vfx.fireball(self, body.global_position, float(spec["span"]) * 0.6, 10.0, 3000.0)
	var flames := Vfx.make_fire(float(spec["span"]) * 0.25, true)
	flames.position = Vector3(0.0, 0.0, float(spec["length"]) * 0.2)
	body.add_child(flames)
	if jet["smoke"] == null:
		var smoke := Vfx.make_smoke(3.0)
		smoke.position = Vector3(0.0, 0.5, float(spec["length"]) * 0.4)
		body.add_child(smoke)
	var sound: Node = jet["sound"]
	if sound != null and is_instance_valid(sound):
		sound.queue_free()
	jet["sound"] = null
	var burnt := _material("burnt", Color(0.12, 0.11, 0.1), 1.0)
	for child in (jet["look"] as Node).find_children("*", "MeshInstance3D", true, false):
		if not str(child.name).begins_with("Burner") and not str(child.get_parent().name).begins_with("Plume"):
			(child as MeshInstance3D).material_override = burnt
	var flight := _flight_of(jet)
	if not flight.is_empty() and _flight_jets(flight).is_empty():
		_waiting = maxf(_waiting, NEXT_FLIGHT)
	collision_off(body)


static func collision_off(body: CollisionObject3D) -> void:
	body.collision_layer = 0


## A wreck falls, rolling, until it hits the ground and goes off. False once
## it is gone.
func _fall(jet: Dictionary, delta: float) -> bool:
	var body: AnimatableBody3D = jet["body"]
	if not is_instance_valid(body):
		return false
	jet["fall_time"] = float(jet["fall_time"]) + delta
	var at: Vector3 = jet["at"]
	var ground := _ground(Vector2(at.x, at.z))
	if at.y <= ground + 1.0:
		if float(jet["fall_time"]) < 1000.0:
			jet["fall_time"] = 1000.0
			Vfx.fireball(self, Origin.to_world(Vector3(at.x, ground + 3.0, at.z)), 18.0, 12.0, 3000.0)
			body.visible = false
		return float(jet["fall_time"]) < 1003.0
	var velocity: Vector3 = jet["velocity"]
	var speed := velocity.length()
	velocity += (Vector3.DOWN * GRAVITY * 0.85 - velocity * speed * 2.5e-5) * delta
	jet["velocity"] = velocity
	var up: Vector3 = jet["up"]
	if speed > 1.0:
		var way := velocity.normalized()     # (speed is from before this tick's push)
		up = up.rotated(way, deg_to_rad(150.0) * delta)
		up = (up - way * up.dot(way)).normalized()
	jet["up"] = up
	at += velocity * delta
	jet["at"] = at
	jet["load"] = 0.0
	_place(jet)
	return jet["fall_time"] < 120.0


func reset_damage() -> void:
	pass


# --- Looks -----------------------------------------------------------------------------

func _material(key: String, color: Color, roughness: float, metal := 0.3) -> StandardMaterial3D:
	if not _materials.has(key):
		var look := StandardMaterial3D.new()
		look.albedo_color = color
		look.roughness = roughness
		look.metallic = metal
		_materials[key] = look
	return _materials[key]


## A flat plate of `points` (x across, z along, in m) `thickness` thick, as
## a mesh: wings, fins and stars.
static func _plate_mesh(points: PackedVector2Array, thickness: float) -> ArrayMesh:
	var corners := Geometry2D.triangulate_polygon(points)
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := thickness * 0.5
	for index in range(0, corners.size(), 3):
		var a := points[corners[index]]
		var b := points[corners[index + 1]]
		var c := points[corners[index + 2]]
		# Top face, facing up; bottom, facing down.
		var top := [Vector3(a.x, half, a.y), Vector3(b.x, half, b.y), Vector3(c.x, half, c.y)]
		var normal: Vector3 = ((top[1] as Vector3) - (top[0] as Vector3)).cross((top[2] as Vector3) - (top[0] as Vector3))
		if normal.y < 0.0:
			top = [top[0], top[2], top[1]]
		for corner in [top[0], top[2], top[1]]:
			tool.set_normal(Vector3.UP)
			tool.add_vertex(corner)
		for corner in [top[0], top[1], top[2]]:
			tool.set_normal(Vector3.DOWN)
			tool.add_vertex((corner as Vector3) - Vector3(0.0, thickness, 0.0))
	# The edges.
	var count := points.size()
	var area := 0.0
	for index in count:
		var p := points[index]
		var q := points[(index + 1) % count]
		area += p.x * q.y - q.x * p.y
	for index in count:
		var a := points[index]
		var b := points[(index + 1) % count]
		var out := Vector3(b.y - a.y, 0.0, a.x - b.x).normalized()
		if area < 0.0:
			out = -out
		var quad := [Vector3(a.x, half, a.y), Vector3(b.x, half, b.y), Vector3(b.x, -half, b.y), Vector3(a.x, -half, a.y)]
		var order := [0, 1, 2, 0, 2, 3]
		var face_normal: Vector3 = ((quad[1] as Vector3) - (quad[0] as Vector3)).cross((quad[2] as Vector3) - (quad[0] as Vector3))
		if face_normal.dot(out) > 0.0:
			order = [0, 2, 1, 0, 3, 2]
		for corner in order:
			tool.set_normal(out)
			tool.add_vertex(quad[corner])
	return tool.commit()


func _plate(look: Node3D, points: PackedVector2Array, thickness: float, material: Material, at := Vector3.ZERO,
		turn := Vector3.ZERO, name := "") -> MeshInstance3D:
	var piece := MeshInstance3D.new()
	piece.mesh = _plate_mesh(points, thickness)
	piece.material_override = material
	piece.position = at
	piece.rotation = turn
	if name != "":
		piece.name = name
	look.add_child(piece)
	return piece


func _tube(look: Node3D, radius_front: float, radius_back: float, z_front: float, z_back: float, at: Vector2,
		material: Material, name := "", squash := 1.0) -> MeshInstance3D:
	var piece := MeshInstance3D.new()
	var tube := CylinderMesh.new()
	tube.top_radius = radius_front
	tube.bottom_radius = radius_back
	tube.height = absf(z_back - z_front)
	tube.radial_segments = 16
	tube.rings = 1
	piece.mesh = tube
	piece.material_override = material
	# A cylinder stands along Y: lay it along Z, its top to the front (-Z).
	piece.rotation = Vector3(-PI * 0.5, 0.0, 0.0)
	piece.position = Vector3(at.x, at.y, (z_front + z_back) * 0.5)
	piece.scale = Vector3(1.0, 1.0, squash)
	if name != "":
		piece.name = name
	look.add_child(piece)
	return piece


static func _scaled(points: PackedVector2Array, by: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for point in points:
		out.append(point * by)
	return out


static func _mirror(points: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for index in range(points.size() - 1, -1, -1):
		out.append(Vector2(-points[index].x, points[index].y))
	return out


static func _star(radius: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	for index in 10:
		var angle := -PI * 0.5 + float(index) * PI / 5.0
		var reach := radius if index % 2 == 0 else radius * 0.4
		points.append(Vector2(cos(angle), sin(angle)) * reach)
	return points


## A jet's look, its nose toward -Z, its middle at 0, from flat plates for the
## wings and fins and tubes for the body, the engines and the nose.
func _build_look(kind: String) -> Node3D:
	var look := Node3D.new()
	look.name = "Look"
	if kind == "Su-47":
		_su47(look)
	else:
		_mig29(look)
	return look


func _burners(look: Node3D, xs: Array, z: float, radius: float, length: float) -> void:
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.albedo_color = Color(1.0, 0.6, 0.3, 0.85)
	glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glow.emission_enabled = true
	glow.emission = Color(1.0, 0.5, 0.2)
	glow.emission_energy_multiplier = 5.0
	var index := 0
	for x in xs:
		var flame := _tube(look, radius, radius * 0.15, z, z + length, Vector2(float(x), -0.35 * radius / 0.45), glow, "Burner%d" % index)
		flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		flame.visible = false
		# Build 96: a plume out of the same nozzle, along +Z (downstream).
		flame.set_meta("plume", true)
		var plume: Node3D = ThrustPlume.make(radius * 2.0)
		plume.name = "Plume%d" % index
		plume.position = Vector3(float(x), -0.35 * radius / 0.45, z)
		look.add_child(plume)
		index += 1


func _mig29(look: Node3D) -> void:
	var s := 24.0 / 17.3   # the real MiG-29, scaled up to the J-27's size
	var grey := _material("mig_grey", Color(0.58, 0.64, 0.7), 0.55)
	var dark := _material("mig_dark", Color(0.42, 0.47, 0.53), 0.6)
	var radome := _material("radome", Color(0.85, 0.86, 0.84), 0.5)
	var metal := _material("nozzle", Color(0.22, 0.22, 0.24), 0.4, 0.8)
	var glass := _material("glass", Color(0.08, 0.1, 0.13), 0.1, 0.5)
	var red := _material("star", Color(0.8, 0.08, 0.06), 0.6)
	# Nose and forward body.
	_tube(look, 0.0, 0.55 * s, -8.65 * s, -6.6 * s, Vector2(0.0, 0.1 * s), radome)
	_tube(look, 0.55 * s, 0.75 * s, -6.6 * s, -2.5 * s, Vector2(0.0, 0.1 * s), grey, "", 1.0)
	var canopy := MeshInstance3D.new()
	var bubble := SphereMesh.new()
	bubble.radius = 0.55 * s
	bubble.height = 0.8 * s
	canopy.mesh = bubble
	canopy.scale = Vector3(1.0, 1.0, 3.2)
	canopy.position = Vector3(0.0, 0.62 * s, -4.9 * s)
	canopy.material_override = glass
	look.add_child(canopy)
	# Middle body between the engines, and the engines.
	_plate(look, _scaled(PackedVector2Array([Vector2(-1.3, -2.8), Vector2(1.3, -2.8), Vector2(1.2, 6.5), Vector2(-1.2, 6.5)]), s),
			0.9 * s, grey, Vector3(0.0, 0.15 * s, 0.0))
	for x in [-1.05, 1.05]:
		_tube(look, 0.62 * s, 0.6 * s, -3.2 * s, 7.6 * s, Vector2(float(x) * s, -0.35 * s), dark)
		_tube(look, 0.58 * s, 0.5 * s, 7.6 * s, 8.65 * s, Vector2(float(x) * s, -0.35 * s), metal)
	_burners(look, [-1.05 * s, 1.05 * s], 8.65 * s, 0.45 * s, 3.5 * s)
	# Wings with the long root extensions forward along the body.
	var wing := _scaled(PackedVector2Array([Vector2(0.7, -5.2), Vector2(1.6, -2.2), Vector2(5.7, 3.4), Vector2(5.7, 4.5),
			Vector2(1.6, 5.0), Vector2(0.7, 5.0)]), s)
	_plate(look, wing, 0.18 * s, grey, Vector3(0.0, 0.05 * s, 0.0))
	_plate(look, _mirror(wing), 0.18 * s, grey, Vector3(0.0, 0.05 * s, 0.0))
	# Tailplanes.
	var tail := _scaled(PackedVector2Array([Vector2(1.6, 5.6), Vector2(4.4, 7.6), Vector2(4.4, 8.5), Vector2(1.6, 8.4)]), s)
	_plate(look, tail, 0.12 * s, dark, Vector3(0.0, -0.2 * s, 0.0))
	_plate(look, _mirror(tail), 0.12 * s, dark, Vector3(0.0, -0.2 * s, 0.0))
	# Twin fins, leaning out a little, with red stars.
	var fin := _scaled(PackedVector2Array([Vector2(0.0, 3.6), Vector2(3.0, 6.6), Vector2(3.0, 7.9), Vector2(0.0, 8.2)]), s)
	for side in [-1.0, 1.0]:
		var holder := Node3D.new()
		holder.position = Vector3(float(side) * 1.3 * s, 0.5 * s, 0.0)
		holder.rotation = Vector3(0.0, 0.0, PI * 0.5 - deg_to_rad(8.0) * float(side))
		look.add_child(holder)
		_plate(holder, fin, 0.14 * s, grey)
		_plate(holder, _star(0.55 * s), 0.16 * s, red, Vector3(1.9 * s, 0.0, 6.4 * s))


func _su47(look: Node3D) -> void:
	var s := 28.0 / 22.6   # the real Su-47, scaled up to the J-27's size
	var navy := _material("su_navy", Color(0.11, 0.14, 0.22), 0.45)
	var blue := _material("su_blue", Color(0.17, 0.22, 0.33), 0.5)
	var radome := _material("su_radome", Color(0.3, 0.32, 0.35), 0.5)
	var metal := _material("nozzle", Color(0.22, 0.22, 0.24), 0.4, 0.8)
	var glass := _material("glass", Color(0.08, 0.1, 0.13), 0.1, 0.5)
	var red := _material("star", Color(0.8, 0.08, 0.06), 0.6)
	_tube(look, 0.0, 0.6 * s, -11.3 * s, -8.8 * s, Vector2(0.0, 0.1 * s), radome)
	_tube(look, 0.6 * s, 0.85 * s, -8.8 * s, -3.0 * s, Vector2(0.0, 0.1 * s), navy)
	var canopy := MeshInstance3D.new()
	var bubble := SphereMesh.new()
	bubble.radius = 0.55 * s
	bubble.height = 0.8 * s
	canopy.mesh = bubble
	canopy.scale = Vector3(1.0, 1.0, 3.4)
	canopy.position = Vector3(0.0, 0.7 * s, -6.6 * s)
	canopy.material_override = glass
	look.add_child(canopy)
	_plate(look, _scaled(PackedVector2Array([Vector2(-1.5, -3.5), Vector2(1.5, -3.5), Vector2(1.4, 8.6), Vector2(-1.4, 8.6)]), s),
			1.0 * s, navy, Vector3(0.0, 0.15 * s, 0.0))
	for x in [-1.15, 1.15]:
		_tube(look, 0.7 * s, 0.65 * s, -3.6 * s, 9.6 * s, Vector2(float(x) * s, -0.35 * s), blue)
		_tube(look, 0.62 * s, 0.55 * s, 9.6 * s, 10.9 * s, Vector2(float(x) * s, -0.35 * s), metal)
	_burners(look, [-1.15 * s, 1.15 * s], 10.9 * s, 0.5 * s, 4.0 * s)
	# The forward-swept wings: the tips well ahead of the roots.
	var wing := _scaled(PackedVector2Array([Vector2(1.4, 0.5), Vector2(8.35, -2.2), Vector2(8.35, -0.9), Vector2(3.0, 5.6),
			Vector2(1.4, 6.2)]), s)
	_plate(look, wing, 0.2 * s, navy, Vector3(0.0, 0.1 * s, 0.0))
	_plate(look, _mirror(wing), 0.2 * s, navy, Vector3(0.0, 0.1 * s, 0.0))
	# Canards beside the cockpit.
	var canard := _scaled(PackedVector2Array([Vector2(1.0, -5.6), Vector2(3.6, -4.2), Vector2(3.6, -3.5), Vector2(1.0, -3.6)]), s)
	_plate(look, canard, 0.12 * s, blue, Vector3(0.0, 0.3 * s, 0.0))
	_plate(look, _mirror(canard), 0.12 * s, blue, Vector3(0.0, 0.3 * s, 0.0))
	# Tailplanes on booms past the engines.
	var tail := _scaled(PackedVector2Array([Vector2(1.9, 7.6), Vector2(4.6, 9.6), Vector2(4.6, 10.6), Vector2(1.9, 10.6)]), s)
	_plate(look, tail, 0.12 * s, blue, Vector3(0.0, -0.1 * s, 0.0))
	_plate(look, _mirror(tail), 0.12 * s, blue, Vector3(0.0, -0.1 * s, 0.0))
	var fin := _scaled(PackedVector2Array([Vector2(0.0, 5.2), Vector2(3.4, 8.2), Vector2(3.4, 9.5), Vector2(0.0, 10.2)]), s)
	for side in [-1.0, 1.0]:
		var holder := Node3D.new()
		holder.position = Vector3(float(side) * 1.6 * s, 0.55 * s, 0.0)
		holder.rotation = Vector3(0.0, 0.0, PI * 0.5 - deg_to_rad(12.0) * float(side))
		look.add_child(holder)
		_plate(holder, fin, 0.14 * s, navy)
		_plate(holder, _star(0.6 * s), 0.16 * s, red, Vector3(2.1 * s, 0.0, 8.3 * s))
