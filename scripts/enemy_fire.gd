extends Node3D
## Enemy fire: the cannon rounds, tank shells and missiles that the enemy
## jets (enemy_jets.gd) and the ground sites (ground_targets.gd) shoot at you,
## and who they are shooting at.
##
## You are the target: the build you sit in, or you on foot. A build counts as
## flying once it is FLYING_HEIGHT or more over the ground (or the water) and
## moving; it is back on the ground once under LANDED_HEIGHT for a moment.
## On the ground within SAFE_ZONE of the build pad nothing shoots at you.
##
## Rounds fly under gravity at their muzzle speed and stop at the first thing
## in their way. A part takes the round's damage, and its high explosive
## splashes the parts round it (an explosive's blast, in little). A round
## that hits you on foot, or bursts by your seat, hurts you.
##
## Missiles: a motor burns for a few seconds, then they coast, slowing with
## drag, and more so as they turn. They steer by proportional navigation
## (turning their path at N times the closing speed times the turn rate of
## the line to you) through an autopilot that takes a moment to answer, no
## harder than their g limit, which falls with the square of their speed
## below FULL_G_SPEED. Their seekers see only so far off the nose (the
## gimbal) and can only follow the line to you turning so fast (the track
## rate): break hard across a missile's path as it closes and it loses you.
## Radar seekers also lose you in the notch: flying square across their line
## of sight, with hardly any of your speed toward or away from them. A missile
## that has lost you flies on blind and blows itself up at the end of its
## life. One that keeps you goes off as soon as you are inside its fuse.
##
## Your defences (defence.gd) work on all of this. Flares and chaff are
## decoys: a heat-seeking missile after you that sees a fresh flare within
## its gimbal may swap to the flare, a radar missile to chaff; it flies at the
## decoy, and when the decoy is spent it has lost you. Jamming (ECM) makes
## radar locks take longer and can make a radar missile lose you, though not
## closer than JAM_BURN_THROUGH, where its radar burns through. Stealth makes
## enemy radars see you only at a share of their range: target()["stealth"].

const Origin = preload("res://scripts/origin.gd")
const Units = preload("res://scripts/units.gd")
const Sound = preload("res://scripts/sound.gd")
const FireFx = preload("res://scripts/fire_fx.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Profiler = preload("res://scripts/profiler.gd")
const PartLibrary = preload("res://scripts/part_library.gd")

const GRAVITY := 9.81
const FLYING_HEIGHT := 25.0      # m over the ground (or water): you are flying
const LANDED_HEIGHT := 8.0       # m: under this for LANDED_TIME and you are on the ground again
const LANDED_TIME := 2.0
const BLAST_HP_PER_METRE := 1000.0   # as combat.gd: D0 = this x blast radius
const MAX_CHASING := 2           # missiles after you at once, from everything together
const LAUNCH_GAP := 6.0          # s between any two launches at you
const NAV_GAIN := 4.0            # proportional navigation's N
const NOTCH_SPEED := 35.0        # m/s: less of your speed than this along a radar's line of sight...
const NOTCH_TIME := 1.2          # s: ...for this long and it loses you
const ARM_TIME := 0.4            # s after launch before a missile's fuse is live
const MAX_ROUNDS := 260
const INSIDE_SHARE := 0.2        # logic parts and sensors sit inside a build: they take this share of enemy damage
const SAFE_ZONE := 500.0         # m round the build pad: on the ground there, nothing shoots at you
const LEAD_TURN := 40.0          # degrees a missile may leave the rail turned toward its lead
const FLARE_LIFE := 4.0          # s a flare burns
const CHAFF_LIFE := 5.0          # s a chaff cloud hangs
const FLARE_PULL := 0.3          # chance one fresh flare in its gimbal takes a heat seeker off you
const CHAFF_PULL := 0.25         # and one chaff cloud a radar seeker
const DECOY_FRESH := 0.6         # s: a decoy can only pull a missile away this soon after it is let go
const JAM_BURN_THROUGH := 2000.0 # m: closer than this a radar seeker sees through jamming
const JAM_LOSE_RATE := 0.3       # chance a second that a jammed radar missile loses you
const JAM_LOCK_RATE := 0.5       # radar locks build at this share of their speed while you jam

## Missiles. boost: the motor's push in g, for burn s; max_g at full_g_speed
## m/s or faster; gimbal: degrees off the nose the seeker sees; track: degrees
## a second it can follow; fuse and blast in m; drag: the slowing in m/s² per
## (m/s)²; lag: the autopilot's time to answer, s; radar: a radar seeker (it
## can be notched); length: m, for the look.
const MISSILES := {
	"R-73": {"name": "R-73 missile", "who": "an R-73 missile", "boost": 20.0, "burn": 3.0, "max_g": 28.0, "full_g_speed": 750.0,
			"gimbal": 60.0, "track": 50.0, "life": 22.0, "fuse": 5.0, "blast": 10.0, "drag": 8.0e-5,
			"lag": 0.6, "radar": false, "length": 4.4, "width": 0.25},
	"R-77": {"name": "R-77 missile", "who": "an R-77 missile", "boost": 13.0, "burn": 6.0, "max_g": 25.0, "full_g_speed": 800.0,
			"gimbal": 55.0, "track": 35.0, "life": 40.0, "fuse": 7.0, "blast": 12.0, "drag": 6.5e-5,
			"lag": 0.7, "radar": true, "length": 5.4, "width": 0.3},
	"SAM": {"name": "surface-to-air missile", "who": "a surface-to-air missile", "boost": 16.0, "burn": 5.0, "max_g": 22.0, "full_g_speed": 800.0,
			"gimbal": 55.0, "track": 30.0, "life": 30.0, "fuse": 9.0, "blast": 14.0, "drag": 7.0e-5,
			"lag": 0.8, "radar": true, "length": 7.5, "width": 0.5},
}
## Rounds. speed m/s; part: HP to the part hit; splash m and splash_hp at its
## middle; hurt: HP to you hit on foot (or that much, less with distance, by
## your seat); life s; tracer: its streak's thickness, m.
const ROUNDS := {
	"30mm": {"speed": 880.0, "part": 250.0, "splash": 1.5, "splash_hp": 400.0, "hurt": 34.0, "life": 2.6,
			"tracer": 0.22, "sound": "gunshot"},
	"tank": {"speed": 900.0, "part": 2500.0, "splash": 3.5, "splash_hp": 3500.0, "hurt": 95.0, "life": 4.5,
			"tracer": 0.4, "sound": "cannon", "big": true},
	# The wanted system's: soldiers' and police rifles, police pistols, and
	# the frigate's deck gun.
	"rifle": {"speed": 850.0, "part": 45.0, "splash": 0.3, "splash_hp": 0.0, "hurt": 14.0, "life": 1.4,
			"tracer": 0.1, "sound": "gunshot"},
	"pistol": {"speed": 380.0, "part": 15.0, "splash": 0.2, "splash_hp": 0.0, "hurt": 9.0, "life": 1.2,
			"tracer": 0.06, "sound": "gunshot"},
	"76mm": {"speed": 920.0, "part": 1800.0, "splash": 3.0, "splash_hp": 2600.0, "hurt": 80.0, "life": 6.0,
			"tracer": 0.35, "sound": "cannon", "big": true},
}

static var enabled := true       # settings.gd: "Enemies fire back"
## Tests: a stand-in for you, {"position" (map), "velocity", "radius",
## "airborne"}; missiles and rounds go after it instead.
static var test_target: Dictionary = {}

var terrain: Node = null         # terrain.gd
var player: Node3D = null        # player.gd

var _rounds: Array = []          # {"at" (map), "velocity", "kind", "life", "skip", "node", "who"}
var _missiles: Array = []        # see launch()
var _locks: Dictionary = {}      # key -> {"name", "at" (map), "kind", "frame"}
var _effects: Array = []         # [node, time left, full time] fading puffs
var _decoys: Array = []          # {"kind": "flare" or "chaff", "at" (map), "velocity", "age", "node"}
var _breaks: Array = []          # [what broke a lock, seconds the message stays]
var _target: Dictionary = {}
var _target_frame := -1
var _flying := false
var _low_time := 0.0
var _radius_cache: Dictionary = {}   # spawner instance id -> [generation, radius]
var _last_launch := -100.0
var _clock := 0.0
var _tracer_pool: Array = []
var _tracer_mesh: BoxMesh = null
var _tracer_look: StandardMaterial3D = null
var _puff_mesh: SphereMesh = null
var _sound_count := 0
var stats := {"rounds": 0, "round_hits": 0, "missiles": 0, "missile_hits": 0, "lost": {}}


func setup() -> void:
	add_to_group("enemy_fire")


# --- Who is the target ---------------------------------------------------------------

## You, as the enemies see you this tick: {"kind": "none", "foot", "ride" or
## "test"; "position" (world, the middle), "velocity", "airborne", "height"
## (m over the ground or water), "radius" (m, about the middle), "spawner"
## and "body" for a ride}.
func target() -> Dictionary:
	var frame := Engine.get_physics_frames()
	if frame == _target_frame:
		return _target
	_target_frame = frame
	_target = _find_target()
	if str(_target.get("kind", "none")) in ["foot", "ride"] and not bool(_target["airborne"]):
		var at := Origin.to_map(_target["position"])
		if Vector2(at.x, at.z).length() < SAFE_ZONE:
			_target = {"kind": "none", "safe": true}
	return _target


func _find_target() -> Dictionary:
	if not test_target.is_empty():
		var at: Vector3 = test_target["position"]
		return {"kind": "test", "position": Origin.to_world(at), "velocity": test_target.get("velocity", Vector3.ZERO),
				"airborne": bool(test_target.get("airborne", true)), "height": at.y - _floor(at),
				"radius": float(test_target.get("radius", 8.0)), "spawner": null, "body": null,
				"stealth": float(test_target.get("stealth", 1.0)), "jamming": bool(test_target.get("jamming", false))}
	if player == null or bool(player.get("dead")):
		return {"kind": "none", "stealth": 1.0, "jamming": false}
	if bool(player.get("seated")):
		for node in get_tree().get_nodes_in_group("combat"):
			var spawner: Node = node.spawner
			if spawner == null or not bool(spawner.spawned) or int(spawner.occupied_seat) == 0:
				continue
			var body: RigidBody3D = spawner.heaviest_body()
			if body == null or not is_instance_valid(body):
				continue
			var at := Origin.to_map(body.global_position)
			var height := at.y - _floor(at)
			_update_flying(height, body.linear_velocity.length())
			var stealth := 1.0
			var jamming := false
			for brain in get_tree().get_nodes_in_group("logic"):
				if brain.spawner == spawner and brain.defence != null:
					stealth = brain.defence.stealth_share()
					jamming = brain.defence.jamming()
					break
			return {"kind": "ride", "position": body.global_position, "velocity": body.linear_velocity,
					"airborne": _flying, "height": height, "radius": _ride_radius(spawner, body),
					"spawner": spawner, "body": body, "combat": node, "stealth": stealth, "jamming": jamming}
	_flying = false
	_low_time = 0.0
	var middle := player.global_position + Vector3(0.0, 0.9, 0.0)
	var velocity: Vector3 = player.get("velocity") if player.get("velocity") != null else Vector3.ZERO
	var map_at := Origin.to_map(middle)
	return {"kind": "foot", "position": middle, "velocity": velocity, "airborne": false,
			"height": map_at.y - _floor(map_at), "radius": 0.5, "spawner": null, "body": null,
			"stealth": 1.0, "jamming": false}


func _update_flying(height: float, speed: float) -> void:
	if height >= FLYING_HEIGHT and speed > 15.0:
		_flying = true
		_low_time = 0.0
	elif _flying and height < LANDED_HEIGHT:
		_low_time += 1.0 / float(Engine.physics_ticks_per_second)
		if _low_time >= LANDED_TIME:
			_flying = false
	else:
		_low_time = 0.0


## The ground, or the water where there is a lake, under a map point.
func _floor(at: Vector3) -> float:
	if terrain == null:
		return 0.0
	var ground: float = terrain.height_at(at.x, at.z)
	if terrain.is_lake(at.x, at.z):
		return maxf(ground, MapInfo.LAKE_Y)
	return ground


## How far the parts of a build reach from its main body's middle, worked out
## once a spawn.
func _ride_radius(spawner: Node, body: RigidBody3D) -> float:
	var key := spawner.get_instance_id()
	var generation := int(spawner.generation)
	if _radius_cache.has(key) and int(_radius_cache[key][0]) == generation:
		return float(_radius_cache[key][1])
	var reach := 2.0
	for uid in spawner.live_parts():
		var place: Array = spawner.part_place(uid)
		if not place.is_empty():
			reach = maxf(reach, (place[0] as Vector3).distance_to(body.global_position))
	_radius_cache[key] = [generation, reach]
	return reach


## True if no hill is between `from` and `to` (both world): the line
## between them stays above the ground, away from its two ends.
func clear_line(from: Vector3, to: Vector3) -> bool:
	if terrain == null:
		return true
	var a := Origin.to_map(from)
	var b := Origin.to_map(to)
	var length := a.distance_to(b)
	var steps := clampi(int(length / 50.0), 2, 80)
	for index in range(1, steps):
		var share := float(index) / float(steps)
		if share * length < 25.0 or (1.0 - share) * length < 25.0:
			continue
		var point := a.lerp(b, share)
		if point.y < float(terrain.height_at(point.x, point.z)) + 0.5:
			return false
	return true


# --- Locks and launches ----------------------------------------------------------------

## A radar is locked on you: call every tick while it is. `key` names the
## radar; `at` is where it is (world); kind: "jet" or "sam".
func lock(key: String, name: String, at: Vector3, kind: String) -> void:
	_locks[key] = {"name": name, "at": Origin.to_map(at), "kind": kind, "frame": Engine.get_physics_frames()}


func locks() -> Array:
	var list: Array = []
	var frame := Engine.get_physics_frames()
	for key in _locks:
		var item: Dictionary = _locks[key]
		if frame - int(item["frame"]) <= 30:
			list.append({"name": item["name"], "position": Origin.to_world(item["at"]), "kind": item["kind"]})
	return list


## How far an enemy radar sees you, as a share of its range: your stealth.
func radar_share() -> float:
	return clampf(float(target().get("stealth", 1.0)), 0.0, 1.0)


## How fast a radar lock on you builds, as a share: slower while you jam.
func radar_lock_rate() -> float:
	return JAM_LOCK_RATE if bool(target().get("jamming", false)) else 1.0


## Missiles still after you.
func chasing() -> int:
	var count := 0
	for missile in _missiles:
		if not bool(missile["lost"]) and not bool(missile["done"]):
			count += 1
	return count


## Whether another missile may go at you now: not too many after you at once,
## and not two launched together.
func can_launch() -> bool:
	return enabled and chasing() < MAX_CHASING and _clock - _last_launch >= LAUNCH_GAP


## Fires a missile of `kind` (MISSILES) from `from` (world), moving at
## `velocity`, at you. `who` names the shooter, for what killed you; `skip`
## are bodies it passes through (the shooter's own). It leaves the rail
## turned (up to LEAD_TURN) toward where it would meet you, as a launch with a
## good lead does.
func launch(kind: String, from: Vector3, velocity: Vector3, who: String, skip: Array = []) -> void:
	var spec: Dictionary = MISSILES[kind]
	velocity = lead_launch(kind, Origin.to_map(from), velocity, target())
	_last_launch = _clock
	stats["missiles"] = int(stats["missiles"]) + 1
	var node := _missile_look(spec)
	add_child(node)
	node.global_position = from
	var skip_rids: Array[RID] = []
	for item in skip:
		skip_rids.append(item)
	_missiles.append({"kind": kind, "at": Origin.to_map(from), "velocity": velocity, "accel": Vector3.ZERO,
			"age": 0.0, "lost": false, "done": false, "over": 0.0, "notched": 0.0, "node": node, "who": who,
			"skip": skip_rids, "why": "", "closest": INF, "closing": 0.0, "distance": INF, "decoy": {},
			"seen_decoys": {}})
	Sound.play_at("fire_whoosh", from, 4.0, 300.0, 0.8)


## A launch velocity turned toward where a missile would meet `aim`.
static func lead_launch(kind: String, at: Vector3, velocity: Vector3, aim: Dictionary) -> Vector3:
	if aim.is_empty() or str(aim.get("kind", "none")) == "none":
		return velocity
	var spec: Dictionary = MISSILES[kind]
	var speed := maxf(velocity.length(), 1.0)
	# The missile's average speed over a short shot: its launch speed and the
	# most of what its motor adds.
	var average := speed + float(spec["boost"]) * GRAVITY * float(spec["burn"]) * 0.6
	var where := Origin.to_map(aim["position"])
	var meet := intercept(where - at, aim["velocity"], average)
	if meet < 0.0:
		return velocity
	var lead := (where + (aim["velocity"] as Vector3) * meet - at).normalized()
	var forward := velocity / speed
	var angle := forward.angle_to(lead)
	if angle < 0.001:
		return velocity
	var axis := forward.cross(lead).normalized()
	return forward.rotated(axis, minf(angle, deg_to_rad(LEAD_TURN))) * speed


## When something at `speed` from the origin meets a point now at `offset`
## moving at `velocity`: the time, or -1 if it never can.
static func intercept(offset: Vector3, velocity: Vector3, speed: float) -> float:
	var a := velocity.dot(velocity) - speed * speed
	var b := 2.0 * offset.dot(velocity)
	var c := offset.dot(offset)
	if absf(a) < 0.001:
		return -c / b if b < 0.0 else -1.0
	var root := b * b - 4.0 * a * c
	if root < 0.0:
		return -1.0
	var t1 := (-b - sqrt(root)) / (2.0 * a)
	var t2 := (-b + sqrt(root)) / (2.0 * a)
	var best := INF
	for t in [t1, t2]:
		if float(t) > 0.0:
			best = minf(best, float(t))
	return best if best < INF else -1.0


## Missiles after you, for the warning: {"position" (world), "distance",
## "time" (s to reach you), "name"}.
func threats() -> Array:
	var list: Array = []
	for missile in _missiles:
		if bool(missile["lost"]) or bool(missile["done"]) or not (missile["decoy"] as Dictionary).is_empty():
			continue
		var closing: float = missile["closing"]
		var distance: float = missile["distance"]
		list.append({"position": Origin.to_world(missile["at"]), "distance": distance,
				"time": distance / closing if closing > 1.0 else INF, "name": MISSILES[missile["kind"]]["name"]})
	return list


## Every missile in the air: tests.
func missiles() -> Array:
	return _missiles


# --- Decoys and jamming ------------------------------------------------------------------

## Lets go a decoy: kind "flare" or "chaff", at `from` (world), moving at
## `velocity`.
func drop_decoy(kind: String, from: Vector3, velocity: Vector3) -> void:
	if _decoys.size() > 80:
		var old: Dictionary = _decoys.pop_front()
		if is_instance_valid(old["node"]):
			(old["node"] as Node).queue_free()
	var node := _decoy_look(kind)
	add_child(node)
	node.global_position = from
	_decoys.append({"kind": kind, "at": Origin.to_map(from), "velocity": velocity, "age": 0.0, "node": node,
			"id": randi()})


## Decoys in the air: tests.
func decoys() -> Array:
	return _decoys


## Locks you broke lately, for the warning: [{"why": "flare", "chaff" or
## "jamming"}].
func lock_breaks() -> Array:
	var list: Array = []
	for item in _breaks:
		list.append({"why": item[0]})
	return list


func _run_decoys(delta: float) -> void:
	for index in range(_decoys.size() - 1, -1, -1):
		var decoy: Dictionary = _decoys[index]
		var flare := str(decoy["kind"]) == "flare"
		decoy["age"] = float(decoy["age"]) + delta
		var velocity: Vector3 = decoy["velocity"]
		# A flare is light and slows hard; chaff stops almost at once and drifts down.
		velocity *= exp(-delta * (1.5 if flare else 4.0))
		velocity += Vector3.DOWN * (GRAVITY * 0.6 if flare else 1.5) * delta
		decoy["velocity"] = velocity
		decoy["at"] = (decoy["at"] as Vector3) + velocity * delta
		var node: Node3D = decoy["node"]
		var life := FLARE_LIFE if flare else CHAFF_LIFE
		if float(decoy["age"]) >= life:
			if is_instance_valid(node):
				node.queue_free()
			_decoys.remove_at(index)
			continue
		if is_instance_valid(node):
			node.global_position = Origin.to_world(decoy["at"])
			var left := 1.0 - float(decoy["age"]) / life
			if flare:
				node.scale = Vector3.ONE * (0.6 + left)
			else:
				node.scale = Vector3.ONE * (1.0 + float(decoy["age"]) * 3.0)
	for index in range(_breaks.size() - 1, -1, -1):
		_breaks[index][1] = float(_breaks[index][1]) - delta
		if float(_breaks[index][1]) <= 0.0:
			_breaks.remove_at(index)


## A missile after you looks at the fresh decoys of its kind that it can see:
## each may pull it off you. Jamming works on a radar missile here too.
func _seduce(missile: Dictionary, aim: Dictionary, delta: float) -> void:
	var spec: Dictionary = MISSILES[missile["kind"]]
	var radar := bool(spec["radar"])
	var at: Vector3 = missile["at"]
	var velocity: Vector3 = missile["velocity"]
	var forward := velocity.normalized()
	var seen: Dictionary = missile["seen_decoys"]
	for item in _decoys:
		var decoy: Dictionary = item
		if (str(decoy["kind"]) == "chaff") != radar or float(decoy["age"]) > DECOY_FRESH:
			continue
		if seen.has(decoy["id"]):
			continue
		var to := (decoy["at"] as Vector3) - at
		if rad_to_deg(forward.angle_to(to)) > float(spec["gimbal"]):
			continue
		seen[decoy["id"]] = true
		if randf() < (CHAFF_PULL if radar else FLARE_PULL):
			missile["decoy"] = decoy
			_breaks.append(["chaff" if radar else "flare", 2.5])
			return
	if radar and bool(aim.get("jamming", false)) and float(missile["distance"]) > JAM_BURN_THROUGH:
		if randf() < JAM_LOSE_RATE * delta:
			_lose(missile, "jamming")
			_breaks.append(["jamming", 2.5])


func _decoy_alive(id: int) -> bool:
	for item in _decoys:
		if int(item["id"]) == id:
			return true
	return false


func _decoy_look(kind: String) -> Node3D:
	var node := MeshInstance3D.new()
	var ball := SphereMesh.new()
	ball.radial_segments = 8
	ball.rings = 4
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if kind == "flare":
		ball.radius = 0.8
		ball.height = 1.6
		look.albedo_color = Color(1.0, 0.85, 0.45, 0.95)
		look.emission_enabled = true
		look.emission = Color(1.0, 0.7, 0.3)
		look.emission_energy_multiplier = 6.0
		var glow := OmniLight3D.new()
		glow.light_color = Color(1.0, 0.75, 0.4)
		glow.light_energy = 4.0
		glow.omni_range = 40.0
		node.add_child(glow)
	else:
		ball.radius = 2.0
		ball.height = 4.0
		look.albedo_color = Color(0.75, 0.78, 0.82, 0.45)
	node.mesh = ball
	node.material_override = look
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return node


# --- Rounds ----------------------------------------------------------------------------

## Fires one round of `kind` (ROUNDS) from `from` (world) along `direction`,
## carried along at `carried` (the gun's own velocity).
func fire_round(kind: String, from: Vector3, direction: Vector3, carried: Vector3, who: String, skip: Array = []) -> void:
	if not enabled:
		return
	var spec: Dictionary = ROUNDS[kind]
	if _rounds.size() >= MAX_ROUNDS:
		_drop_round(0)
	stats["rounds"] = int(stats["rounds"]) + 1
	var skip_rids: Array[RID] = []
	for item in skip:
		skip_rids.append(item)
	var node := _tracer(float(spec["tracer"]))
	_rounds.append({"at": Origin.to_map(from), "velocity": carried + direction.normalized() * float(spec["speed"]),
			"kind": kind, "life": float(spec["life"]), "skip": skip_rids, "node": node, "who": who})
	_sound_count += 1
	if bool(spec.get("big", false)):
		Sound.play_at("cannon", from, 8.0, 400.0, 0.7)
		_puff(from + direction.normalized() * 3.0, 3.0, Color(0.9, 0.7, 0.4, 0.8), 0.25)
	elif _sound_count % 3 == 0:
		Sound.play_at("gunshot", from, 2.0, 150.0, 0.7)


func _drop_round(index: int) -> void:
	var node: MeshInstance3D = _rounds[index]["node"]
	if node != null and is_instance_valid(node):
		node.visible = false
		_tracer_pool.append(node)
	_rounds.remove_at(index)


# --- Every tick ------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	var started := Profiler.start()
	_clock += delta
	_run_rounds(delta)
	_run_decoys(delta)
	_run_missiles(delta)
	_fade(delta)
	Profiler.add("enemies", started)


func _run_rounds(delta: float) -> void:
	if _rounds.is_empty():
		return
	var space := get_world_3d().direct_space_state
	for index in range(_rounds.size() - 1, -1, -1):
		var shot: Dictionary = _rounds[index]
		var at: Vector3 = shot["at"]
		var velocity: Vector3 = shot["velocity"]
		velocity += Vector3.DOWN * GRAVITY * delta
		var next := at + velocity * delta
		shot["velocity"] = velocity
		shot["life"] = float(shot["life"]) - delta
		var from := Origin.to_world(at)
		var to := Origin.to_world(next)
		var query := PhysicsRayQueryParameters3D.create(from, to, Units.LAYER_WORLD | Units.LAYER_BODIES | Units.LAYER_PLAYER)
		query.exclude = shot["skip"]
		var hit := space.intersect_ray(query)
		var ground := false
		if hit.is_empty() and terrain != null and next.y < float(terrain.height_at(next.x, next.z)):
			ground = true
		if not hit.is_empty() or ground:
			var where: Vector3 = hit["position"] if not hit.is_empty() else to
			_round_hit(shot, hit, where)
			_drop_round(index)
			continue
		if float(shot["life"]) <= 0.0:
			_drop_round(index)
			continue
		shot["at"] = next
		var node: MeshInstance3D = shot["node"]
		if velocity.length_squared() > 1.0:
			node.global_transform = Transform3D(Basis.looking_at(velocity.normalized(), _side_up(velocity)), to)


static func _side_up(direction: Vector3) -> Vector3:
	return Vector3.RIGHT if absf(direction.normalized().y) > 0.98 else Vector3.UP


func _round_hit(shot: Dictionary, hit: Dictionary, where: Vector3) -> void:
	var spec: Dictionary = ROUNDS[shot["kind"]]
	var collider: Object = hit.get("collider", null)
	var who: String = shot["who"]
	if collider != null and collider is Node and (collider as Node).is_in_group("player"):
		if player != null:
			player.hurt(float(spec["hurt"]), who)
		stats["round_hits"] = int(stats["round_hits"]) + 1
		_puff(where, 0.6, Color(0.8, 0.1, 0.05, 0.8), 0.3)
		return
	if collider != null and collider.has_meta("structure"):
		# Another enemy, a building: it stops there.
		_puff(where, float(spec["splash"]), Color(1.0, 0.7, 0.3, 0.9), 0.25)
		return
	if collider != null:
		for node in get_tree().get_nodes_in_group("combat"):
			var spawner: Node = node.spawner
			if spawner == null or not bool(spawner.spawned):
				continue
			var part: int = spawner.part_of_shape(collider, int(hit.get("shape", 0)))
			if part == 0:
				continue
			stats["round_hits"] = int(stats["round_hits"]) + 1
			if not spawner.is_payload(part):
				spawner.damage_part(part, float(spec["part"]) * _share(spawner, part))
			_damage_build(spawner, where, float(spec["splash"]), float(spec["splash_hp"]))
			_hurt_by_seat(where, float(spec["splash"]) + 1.5, float(spec["hurt"]), who)
			_puff(where, float(spec["splash"]), Color(1.0, 0.75, 0.3, 0.95), 0.2)
			if bool(spec.get("big", false)):
				FireFx.fireball(self, where, 3.0, 4.0, 600.0)
			else:
				Sound.play_at("spark", where, 0.0, 60.0, randf_range(0.8, 1.1))
			return
	# The ground, a tree, a building's wall.
	var near := player != null and where.distance_to(player.global_position) < 2500.0
	if bool(spec.get("big", false)):
		FireFx.fireball(self, where, 3.0, 4.0, 600.0)
		_hurt_near(where, float(spec["splash"]), who)
		_damage_builds(where, float(spec["splash"]), float(spec["splash_hp"]))
	elif near:
		_puff(where, 1.2, Color(0.45, 0.38, 0.28, 0.8), 0.6)


## A blast's damage to the parts of every build round it, as combat.gd's
## damage_near, less the bombs and missiles they carry: those are not set off
## by enemy fire (a hit would otherwise turn every loaded bomber into a
## fireball). Logic parts and sensors, inside the build, take INSIDE_SHARE of
## it.
func _damage_builds(centre: Vector3, radius: float, peak: float) -> void:
	for node in get_tree().get_nodes_in_group("combat"):
		var spawner: Node = node.spawner
		if spawner != null and bool(spawner.spawned):
			_damage_build(spawner, centre, radius, peak)


func _damage_build(spawner: Node, centre: Vector3, radius: float, peak: float) -> void:
	var damage: Dictionary = {}
	for key in spawner.live_parts():
		var uid: int = key
		if spawner.is_payload(uid):
			continue
		var place: Array = spawner.part_place(uid)
		if place.is_empty():
			continue
		var point: Vector3 = place[0]
		var distance: float = point.distance_to(centre)
		if distance >= radius:
			continue
		var dealt: float = peak * (1.0 - distance / radius)
		damage[uid] = float(damage.get(uid, 0.0)) + dealt * _share(spawner, uid)
		var body: RigidBody3D = place[1]
		if body != null and not body.freeze:
			var away: Vector3 = point - centre
			if away.length_squared() < 0.000001:
				away = Vector3.UP
			body.sleeping = false
			body.apply_impulse(away.normalized() * dealt * 1.0, point - body.global_position)
	if not damage.is_empty():
		spawner.damage_parts(damage)


func _share(spawner: Node, uid: int) -> float:
	var type := str(spawner.record_of(uid).get("type", ""))
	return INSIDE_SHARE if PartLibrary.category(type) == "Logic" else 1.0


## A burst by your seat hurts you: `amount` at the burst, less out to `reach`.
func _hurt_by_seat(where: Vector3, reach: float, amount: float, who: String) -> void:
	if player == null or not bool(player.get("seated")):
		return
	var distance := (player.global_position + Vector3(0.0, 0.9, 0.0)).distance_to(where)
	if distance < reach:
		player.hurt(amount * (1.0 - distance / reach), who)


## A blast near you: on foot as combat.gd's, out to half again its radius
## and a metre, up to 120 HP; in a seat the build round you takes the most of
## it, so half that, out to its radius and a metre.
func _hurt_near(centre: Vector3, radius: float, who: String) -> void:
	if player == null:
		return
	var seated := bool(player.get("seated"))
	var reach := radius + 1.0 if seated else radius * 1.5 + 1.0
	var most := 60.0 if seated else 120.0
	var distance := (player.global_position + Vector3(0.0, 0.9, 0.0)).distance_to(centre)
	if distance < reach:
		player.hurt(most * (1.0 - distance / reach), who)


# --- Missiles --------------------------------------------------------------------------

func _run_missiles(delta: float) -> void:
	if _missiles.is_empty():
		return
	var aim := target()
	var space := get_world_3d().direct_space_state
	for index in range(_missiles.size() - 1, -1, -1):
		var missile: Dictionary = _missiles[index]
		if bool(missile["done"]):
			_missiles.remove_at(index)
			continue
		_steer(missile, aim, delta)
		var at: Vector3 = missile["at"]
		var velocity: Vector3 = missile["velocity"]
		var next := at + velocity * delta
		var from := Origin.to_world(at)
		var to := Origin.to_world(next)
		missile["at"] = next
		missile["age"] = float(missile["age"]) + delta
		var spec: Dictionary = MISSILES[missile["kind"]]
		var node: Node3D = missile["node"]
		if is_instance_valid(node) and velocity.length_squared() > 1.0:
			node.global_transform = Transform3D(Basis.looking_at(velocity.normalized(), _side_up(velocity)), to)
			if float(missile["age"]) > float(spec["burn"]):
				var flame := node.get_node_or_null("Flame") as Node3D
				if flame != null and flame.visible:
					flame.visible = false
					var trail := node.get_node_or_null("Trail") as GPUParticles3D
					if trail != null:
						trail.emitting = false
		# Into the ground, or into something solid.
		var query := PhysicsRayQueryParameters3D.create(from, to, Units.LAYER_WORLD | Units.LAYER_BODIES | Units.LAYER_PLAYER)
		query.exclude = missile["skip"]
		var hit := space.intersect_ray(query)
		if not hit.is_empty() and not (hit["collider"] as Object).has_meta("structure"):
			_explode(missile, hit["position"])
			continue
		if terrain != null and next.y < float(terrain.height_at(next.x, next.z)):
			_explode(missile, to)
			continue
		if float(missile["age"]) >= float(spec["life"]):
			_explode(missile, to)
			continue
		# The fuse works whether or not the seeker still has you; a missile
		# that has swapped to a decoy goes off at the decoy instead.
		var on_decoy: Dictionary = missile["decoy"]
		if not on_decoy.is_empty():
			if float(missile["age"]) >= ARM_TIME and next.distance_to(on_decoy["at"]) <= float(spec["fuse"]):
				_explode(missile, to)
			continue
		if float(missile["age"]) >= ARM_TIME and _in_fuse(missile, aim, to, space):
			_explode(missile, to)


## One tick of a missile's flight: the motor, drag and gravity, and the turn
## its seeker and autopilot ask for.
func _steer(missile: Dictionary, aim: Dictionary, delta: float) -> void:
	var spec: Dictionary = MISSILES[missile["kind"]]
	var at: Vector3 = missile["at"]
	var velocity: Vector3 = missile["velocity"]
	var speed := maxf(velocity.length(), 1.0)
	var forward := velocity / speed
	var wanted := Vector3.ZERO
	if not bool(missile["lost"]) and (missile["decoy"] as Dictionary).is_empty() and float(missile["age"]) > 0.3:
		_seduce(missile, aim, delta)
	var decoy: Dictionary = missile["decoy"]
	if not decoy.is_empty() and not bool(missile["lost"]):
		if not _decoy_alive(int(decoy["id"])):
			_lose(missile, str(decoy["kind"]))   # the decoy is spent: you are gone
		else:
			aim = {"kind": "decoy", "position": Origin.to_world(decoy["at"]), "velocity": decoy["velocity"]}
	if not bool(missile["lost"]):
		if aim.is_empty() or str(aim.get("kind", "none")) == "none":
			_lose(missile, "no target")
		else:
			var to_target := Origin.to_map(aim["position"]) - at
			var distance := maxf(to_target.length(), 0.1)
			var line := to_target / distance
			var relative: Vector3 = (aim["velocity"] as Vector3) - velocity
			var turn := to_target.cross(relative) / (distance * distance)   # the line's turn rate, rad/s
			missile["closing"] = -relative.dot(line)
			missile["distance"] = distance
			missile["closest"] = minf(float(missile["closest"]), distance)
			if rad_to_deg(forward.angle_to(line)) > float(spec["gimbal"]) and float(missile["age"]) > 0.3:
				_lose(missile, "gimbal")
			if turn.length() > deg_to_rad(float(spec["track"])):
				missile["over"] = float(missile["over"]) + delta
			else:
				missile["over"] = maxf(float(missile["over"]) - delta, 0.0)
			if float(missile["over"]) > 0.2:
				_lose(missile, "track rate")
			if bool(spec["radar"]):
				# The notch: square across the line of sight, with the ground
				# behind you as the radar looks down at you.
				var across := absf((aim["velocity"] as Vector3).dot(line))
				if across < NOTCH_SPEED and line.y < -0.1 and (aim["velocity"] as Vector3).length() > 60.0:
					missile["notched"] = float(missile["notched"]) + delta
				else:
					missile["notched"] = maxf(float(missile["notched"]) - delta * 0.5, 0.0)
				if float(missile["notched"]) > NOTCH_TIME:
					_lose(missile, "notch")
			if not bool(missile["lost"]) and float(missile["age"]) > 0.15:
				wanted = NAV_GAIN * float(missile["closing"]) * turn.cross(line) + Vector3.UP * GRAVITY
				wanted -= forward * wanted.dot(forward)
	var most := float(spec["max_g"]) * GRAVITY * minf(1.0, pow(speed / float(spec["full_g_speed"]), 2.0))
	if wanted.length() > most:
		wanted = wanted.normalized() * most
	var accel: Vector3 = missile["accel"]
	accel = accel.lerp(wanted, minf(1.0, delta / float(spec["lag"])))
	accel -= forward * accel.dot(forward)
	missile["accel"] = accel
	var push := float(spec["boost"]) * GRAVITY if float(missile["age"]) < float(spec["burn"]) else 0.0
	var along := push - float(spec["drag"]) * speed * speed - 0.12 * accel.length()
	missile["velocity"] = velocity + (accel + forward * along + Vector3.DOWN * GRAVITY) * delta


func _lose(missile: Dictionary, why: String) -> void:
	if bool(missile["lost"]):
		return
	missile["lost"] = true
	missile["why"] = why
	var lost: Dictionary = stats["lost"]
	lost[why] = int(lost.get(why, 0)) + 1


## Whether you are inside a missile's fuse.
func _in_fuse(missile: Dictionary, aim: Dictionary, point: Vector3, space: PhysicsDirectSpaceState3D) -> bool:
	var spec: Dictionary = MISSILES[missile["kind"]]
	var fuse: float = spec["fuse"]
	var kind := str(aim.get("kind", "none"))
	if kind == "none":
		return false
	var middle: Vector3 = aim["position"]
	var distance := point.distance_to(middle)
	if kind != "ride":
		return distance <= fuse + float(aim["radius"])
	if distance > float(aim["radius"]) + fuse + 5.0:
		return false
	var ball := SphereShape3D.new()
	ball.radius = fuse
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = ball
	query.transform = Transform3D(Basis.IDENTITY, point)
	query.collision_mask = Units.LAYER_BODIES
	var spawner: Node = aim["spawner"]
	for found in space.intersect_shape(query, 16):
		if spawner.part_of_shape(found["collider"], int(found["shape"])) != 0:
			return true
	return false


## A missile goes off: a blast that damages the parts of every build round it
## and hurts you if you are close.
func _explode(missile: Dictionary, where: Vector3) -> void:
	var spec: Dictionary = MISSILES[missile["kind"]]
	missile["done"] = true
	var radius: float = spec["blast"]
	var aim := target()
	if not aim.is_empty() and str(aim.get("kind", "none")) != "none":
		var middle: Vector3 = aim["position"]
		if where.distance_to(middle) < radius + float(aim["radius"]):
			stats["missile_hits"] = int(stats["missile_hits"]) + 1
	_damage_builds(where, radius, BLAST_HP_PER_METRE * radius)
	_hurt_near(where, radius, str(spec["who"]))
	FireFx.fireball(self, where, radius * 0.7, 8.0, 2500.0)
	var node: Node3D = missile["node"]
	if is_instance_valid(node):
		# The smoke trail stays a while after the missile is gone.
		var trail := node.get_node_or_null("Trail") as GPUParticles3D
		if trail != null:
			trail.emitting = false
			var keep := trail.global_transform
			node.remove_child(trail)
			add_child(trail)
			trail.global_transform = keep
			_effects.append([trail, trail.lifetime, -1.0])
		node.queue_free()


# --- Looks -----------------------------------------------------------------------------

func _tracer(thickness: float) -> MeshInstance3D:
	if _tracer_mesh == null:
		_tracer_mesh = BoxMesh.new()
		_tracer_mesh.size = Vector3(1.0, 1.0, 14.0)
		_tracer_look = StandardMaterial3D.new()
		_tracer_look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_tracer_look.albedo_color = Color(1.0, 0.55, 0.2)
		_tracer_look.emission_enabled = true
		_tracer_look.emission = Color(1.0, 0.5, 0.15)
		_tracer_look.emission_energy_multiplier = 4.0
	var node: MeshInstance3D
	if not _tracer_pool.is_empty():
		node = _tracer_pool.pop_back()
		node.visible = true
	else:
		node = MeshInstance3D.new()
		node.mesh = _tracer_mesh
		node.material_override = _tracer_look
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(node)
	node.scale = Vector3(thickness, thickness, 1.0)
	return node


func _missile_look(spec: Dictionary) -> Node3D:
	var look := Node3D.new()
	look.name = "Missile"
	var length: float = spec["length"]
	var width: float = spec["width"]
	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.86, 0.87, 0.85)
	white.roughness = 0.5
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.2, 0.2, 0.22)
	var body := MeshInstance3D.new()
	var tube := CylinderMesh.new()
	tube.top_radius = width * 0.5
	tube.bottom_radius = width * 0.5
	tube.height = length
	tube.radial_segments = 10
	tube.rings = 1
	body.mesh = tube
	body.rotation = Vector3(PI * 0.5, 0.0, 0.0)
	body.material_override = white
	look.add_child(body)
	var nose := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = width * 0.5
	cone.height = width * 2.0
	cone.radial_segments = 10
	cone.rings = 1
	nose.mesh = cone
	nose.rotation = Vector3(-PI * 0.5, 0.0, 0.0)
	nose.position = Vector3(0.0, 0.0, -length * 0.5 - width)
	nose.material_override = dark
	look.add_child(nose)
	for turn in [0.0, PI * 0.5]:
		var fins := MeshInstance3D.new()
		var plate := BoxMesh.new()
		plate.size = Vector3(width * 3.2, 0.03, width * 2.2)
		fins.mesh = plate
		fins.rotation = Vector3(0.0, 0.0, float(turn))
		fins.position = Vector3(0.0, 0.0, length * 0.5 - width * 1.2)
		fins.material_override = dark
		look.add_child(fins)
	var flame := MeshInstance3D.new()
	flame.name = "Flame"
	var jet := CylinderMesh.new()
	jet.top_radius = width * 0.45
	jet.bottom_radius = 0.0
	jet.height = width * 7.0
	jet.radial_segments = 8
	jet.rings = 1
	flame.mesh = jet
	flame.rotation = Vector3(PI * 0.5, 0.0, 0.0)
	flame.position = Vector3(0.0, 0.0, length * 0.5 + width * 3.5)
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.albedo_color = Color(1.0, 0.75, 0.35)
	glow.emission_enabled = true
	glow.emission = Color(1.0, 0.6, 0.2)
	glow.emission_energy_multiplier = 6.0
	flame.material_override = glow
	look.add_child(flame)
	var trail := _smoke_trail(width * 4.0)
	trail.name = "Trail"
	trail.position = Vector3(0.0, 0.0, length * 0.5 + width)
	look.add_child(trail)
	return look


## A white smoke trail left in the air behind a missile's motor.
static func _smoke_trail(size: float) -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.amount = 160
	particles.lifetime = 4.0
	particles.local_coords = false
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3(0.0, 0.0, 1.0)
	process.spread = 6.0
	process.initial_velocity_min = 2.0
	process.initial_velocity_max = 6.0
	process.gravity = Vector3(0.0, 0.6, 0.0)
	process.damping_min = 0.5
	process.damping_max = 1.0
	process.scale_min = size * 0.6
	process.scale_max = size
	var growth := Curve.new()
	growth.add_point(Vector2(0.0, 0.4))
	growth.add_point(Vector2(1.0, 2.5))
	var growth_texture := CurveTexture.new()
	growth_texture.curve = growth
	process.scale_curve = growth_texture
	var fade := Gradient.new()
	fade.set_color(0, Color(0.95, 0.95, 0.95, 0.75))
	fade.set_color(1, Color(0.8, 0.8, 0.82, 0.0))
	var fade_texture := GradientTexture1D.new()
	fade_texture.gradient = fade
	process.color_ramp = fade_texture
	particles.process_material = process
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	var look := StandardMaterial3D.new()
	look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	look.vertex_color_use_as_albedo = true
	look.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	quad.material = look
	particles.draw_pass_1 = quad
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-4000.0, -4000.0, -4000.0), Vector3(8000.0, 8000.0, 8000.0))
	return particles


## A puff that swells and fades: a hit's burst, dust off the ground.
func _puff(at: Vector3, size: float, color: Color, seconds: float) -> void:
	if _effects.size() > 120:
		return
	if _puff_mesh == null:
		_puff_mesh = SphereMesh.new()
		_puff_mesh.radius = 0.5
		_puff_mesh.height = 1.0
		_puff_mesh.radial_segments = 8
		_puff_mesh.rings = 4
	var node := MeshInstance3D.new()
	node.mesh = _puff_mesh
	var look := StandardMaterial3D.new()
	look.albedo_color = color
	look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	node.material_override = look
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	node.global_position = at
	node.scale = Vector3.ONE * size
	_effects.append([node, seconds, seconds])


func _fade(delta: float) -> void:
	for index in range(_effects.size() - 1, -1, -1):
		var effect: Array = _effects[index]
		var node: Node3D = effect[0]
		effect[1] = float(effect[1]) - delta
		if not is_instance_valid(node):
			_effects.remove_at(index)
			continue
		if float(effect[1]) <= 0.0:
			node.queue_free()
			_effects.remove_at(index)
			continue
		var full: float = effect[2]
		if full > 0.0 and node is MeshInstance3D:
			var share := float(effect[1]) / full
			node.scale *= 1.0 + delta * 3.0
			((node as MeshInstance3D).material_override as StandardMaterial3D).albedo_color.a = share * 0.8


## Everything in the air gone: a respawn, the tests.
func clear() -> void:
	for index in range(_rounds.size() - 1, -1, -1):
		_drop_round(index)
	for missile in _missiles:
		var node: Node = missile["node"]
		if is_instance_valid(node):
			node.queue_free()
	_missiles.clear()
	_locks.clear()
	for decoy in _decoys:
		if is_instance_valid(decoy["node"]):
			(decoy["node"] as Node).queue_free()
	_decoys.clear()
	_breaks.clear()
