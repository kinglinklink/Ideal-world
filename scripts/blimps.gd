extends Node3D
## Blimps: slow targets cruising about the sky, for guns and homing
## missiles (the seeker part) to practise on.
##
## Up to MAX_BLIMPS at a time within NEAR m of you, LOW to HIGH m above the
## ground: small blimps, blimps and big airships, each with its own health.
## Each cruises from one spot to another near you, climbing over hills.
## Guns and blasts wear its health down (combat.gd treats them like the
## boats). At nothing it catches fire, loses its lift and comes down burning,
## nose first, going up in a fireball where it lands. Another takes its place
## REPLACE_AFTER seconds later. Blimps left far behind are cleared away.
##
## Seekers find them through air_targets(): every blimp still flying, with
## where it is, how it moves and how much health it has left.

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Units = preload("res://scripts/units.gd")
const Sound = preload("res://scripts/sound.gd")
const Profiler = preload("res://scripts/profiler.gd")

const MAX_BLIMPS := 5
const NEAR := 4000.0           # m: new blimps appear within this of you
const DROP := 8000.0           # m: and are cleared past this
const REPLACE_AFTER := 60.0    # s after one is shot down before another comes
const LOW := 300.0             # m above the ground
const HIGH := 1500.0
const CLEARANCE := 200.0       # m kept above the ground under it and ahead
const TURN_RATE := 3.0         # degrees a second
const CLIMB_RATE := 4.0        # m/s
## kind: [name, length m, diameter m, health HP, cruise speed m/s, envelope colour, stripe colour]
const KINDS := {
	"small": ["Small blimp", 36.0, 10.0, 1500.0, 14.0, Color(0.93, 0.93, 0.9), Color(0.8, 0.12, 0.1)],
	"blimp": ["Blimp", 60.0, 15.0, 3000.0, 18.0, Color(0.88, 0.88, 0.92), Color(0.1, 0.3, 0.75)],
	"airship": ["Airship", 110.0, 24.0, 6000.0, 22.0, Color(0.7, 0.72, 0.76), Color(0.15, 0.15, 0.17)],
}

static var enabled := true

var terrain: Node = null           # terrain.gd
var player: Node3D = null          # player.gd

var _blimps: Array = []            # see add_blimp
var _random := RandomNumberGenerator.new()
var _timer := 1.0
var _waiting := 0.0                # s before a shot-down blimp is replaced
var _next_id := 1
var _bounds := Rect2(-1.0e9, -1.0e9, 2.0e9, 2.0e9)   # map x, z inside the world's wall, with a margin
var _fire_mesh: QuadMesh = null
var _smoke_mesh: QuadMesh = null


func setup() -> void:
	add_to_group("air_targets")
	_random.randomize()
	if terrain != null and terrain.world.has("walls") and not (terrain.world["walls"] as Array).is_empty():
		var low := Vector2(INF, INF)
		var high := Vector2(-INF, -INF)
		for corner in terrain.world["walls"][0]:
			low = Vector2(minf(low.x, float(corner[0])), minf(low.y, float(corner[1])))
			high = Vector2(maxf(high.x, float(corner[0])), maxf(high.y, float(corner[1])))
		_bounds = Rect2(low + Vector2(1500.0, 1500.0), high - low - Vector2(3000.0, 3000.0))


func blimp_count() -> int:
	var count := 0
	for blimp in _blimps:
		if not bool(blimp["falling"]):
			count += 1
	return count


# --- Targets for seekers --------------------------------------------------------------

## Every blimp still flying: {"id", "name", "position" (world, its middle),
## "velocity", "health", "max_health", "radius", "half_length", "axis"
## (world, nose to tail... its nose way)}.
func air_targets() -> Array:
	var list: Array = []
	for blimp in _blimps:
		if not bool(blimp["falling"]):
			list.append(_target_of(blimp))
	return list


## One blimp by its id, as air_targets() gives it; empty once it is shot down
## or gone.
func air_target(id: int) -> Dictionary:
	for blimp in _blimps:
		if int(blimp["id"]) == id and not bool(blimp["falling"]):
			return _target_of(blimp)
	return {}


func _target_of(blimp: Dictionary) -> Dictionary:
	var spec: Array = KINDS[blimp["kind"]]
	var body: AnimatableBody3D = blimp["body"]
	return {"id": blimp["id"], "name": spec[0], "position": body.global_position, "velocity": blimp["velocity"],
			"health": blimp["health"], "max_health": spec[3], "radius": float(spec[2]) * 0.5,
			"half_length": float(spec[1]) * 0.5, "axis": -body.global_transform.basis.z}


## How far a world point is from a target's skin (a capsule round its axis).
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
	_waiting = maxf(_waiting - delta, 0.0)
	_timer -= delta
	if _timer <= 0.0:
		_timer = 2.0
		var here := Origin.to_map(player.global_position)
		for index in range(_blimps.size() - 1, -1, -1):
			var blimp: Dictionary = _blimps[index]
			var at: Vector3 = blimp["at"]
			var far := Vector2(at.x, at.z).distance_to(Vector2(here.x, here.z)) > DROP
			if far or (not enabled and not bool(blimp["falling"])):
				_drop(index)
		if enabled and _waiting <= 0.0 and blimp_count() < MAX_BLIMPS:
			_top_up(here)
	for index in range(_blimps.size() - 1, -1, -1):
		if not _run(_blimps[index], delta):
			_drop(index)


func _top_up(here: Vector3) -> void:
	for attempt in 8:
		var angle := _random.randf() * TAU
		var spot := Vector2(here.x, here.z) + Vector2(cos(angle), sin(angle)) * _random.randf_range(1500.0, NEAR)
		if not _bounds.has_point(spot):
			continue
		var roll := _random.randf()
		var kind := "small" if roll < 0.35 else ("blimp" if roll < 0.8 else "airship")
		var ground := _ground(spot)
		var at := Vector3(spot.x, ground + _random.randf_range(LOW, HIGH), spot.y)
		add_blimp(kind, at, _random.randf() * TAU)
		return


## Puts a blimp of `kind` up at map point `at` (its middle), heading
## `heading` (radians, as a compass: 0 north, toward -Z). Returns its id.
func add_blimp(kind: String, at: Vector3, heading: float) -> int:
	var spec: Array = KINDS[kind]
	var length: float = spec[1]
	var diameter: float = spec[2]
	var body := AnimatableBody3D.new()
	body.name = "Blimp"
	body.collision_layer = Units.LAYER_BODIES
	body.collision_mask = 0
	body.sync_to_physics = false
	body.set_meta("structure", self)
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = diameter * 0.5
	capsule.height = length
	shape.shape = capsule
	shape.rotation = Vector3(PI * 0.5, 0.0, 0.0)
	body.add_child(shape)
	var gondola_shape := CollisionShape3D.new()
	var gondola_box := BoxShape3D.new()
	gondola_box.size = Vector3(diameter * 0.28, diameter * 0.2, length * 0.22)
	gondola_shape.shape = gondola_box
	gondola_shape.position = Vector3(0.0, -diameter * 0.55, -length * 0.05)
	body.add_child(gondola_shape)
	body.add_child(_build_look(kind))
	add_child(body)
	body.global_transform = Transform3D(Basis.from_euler(Vector3(0.0, -heading, 0.0)), Origin.to_world(at))
	var id := _next_id
	_next_id += 1
	var hum := Sound.make_loop("prop_loop", "Machines")
	if hum != null:
		hum.unit_size = 6.0
		hum.max_distance = 900.0
		hum.pitch_scale = 0.55
		hum.volume_db = -6.0
		body.add_child(hum)
		hum.play()
	var blimp := {"id": id, "kind": kind, "body": body, "at": at, "heading": heading, "speed": float(spec[4]),
			"climb": 0.0, "velocity": Vector3.ZERO, "height": at.y - _ground(Vector2(at.x, at.z)),
			"target": Vector2(at.x, at.z), "health": float(spec[3]), "falling": false, "fall_time": 0.0,
			"pitch": 0.0, "roll": 0.0, "sound": hum, "fire": null}
	_pick_target(blimp)
	_blimps.append(blimp)
	return id


func _pick_target(blimp: Dictionary) -> void:
	var here: Vector3 = Origin.to_map(player.global_position) if player != null else blimp["at"]
	var at: Vector3 = blimp["at"]
	for attempt in 10:
		var angle := _random.randf() * TAU
		var spot := Vector2(here.x, here.z) + Vector2(cos(angle), sin(angle)) * _random.randf_range(500.0, NEAR)
		if _bounds.has_point(spot) and spot.distance_to(Vector2(at.x, at.z)) > 800.0:
			blimp["target"] = spot
			return
	blimp["target"] = Vector2(at.x, at.z) + Vector2(_random.randf_range(-1500.0, 1500.0), _random.randf_range(-1500.0, 1500.0))


## The ground (or the lake) under a map point.
func _ground(spot: Vector2) -> float:
	return maxf(terrain.height_at(spot.x, spot.y), MapInfo.LAKE_Y)


func _run(blimp: Dictionary, delta: float) -> bool:
	var body: AnimatableBody3D = blimp["body"]
	if not is_instance_valid(body):
		return false
	var spec: Array = KINDS[blimp["kind"]]
	var at: Vector3 = blimp["at"]
	var heading: float = blimp["heading"]
	var forward := Vector3(sin(heading), 0.0, -cos(heading))
	if bool(blimp["falling"]):
		return _fall(blimp, delta)
	# Cruise toward its spot, turning slowly; a new spot once there.
	var target: Vector2 = blimp["target"]
	var to_target := target - Vector2(at.x, at.z)
	if to_target.length() < 200.0:
		_pick_target(blimp)
		to_target = (blimp["target"] as Vector2) - Vector2(at.x, at.z)
	var want_heading := atan2(to_target.x, -to_target.y)
	var turn := wrapf(want_heading - heading, -PI, PI)
	var rate := deg_to_rad(TURN_RATE) * delta
	heading += clampf(turn, -rate, rate)
	blimp["heading"] = heading
	forward = Vector3(sin(heading), 0.0, -cos(heading))
	var speed: float = spec[4]
	# Hold its height above the ground, looking ahead for hills.
	var ground := _ground(Vector2(at.x, at.z))
	for ahead in [150.0, 400.0, 800.0]:
		var spot := Vector3(at.x, 0.0, at.z) + forward * float(ahead)
		ground = maxf(ground, _ground(Vector2(spot.x, spot.z)))
	var want_y := maxf(ground + CLEARANCE, _ground(Vector2(at.x, at.z)) + float(blimp["height"]))
	var climb := clampf((want_y - at.y) * 0.1, -CLIMB_RATE, CLIMB_RATE)
	blimp["climb"] = move_toward(float(blimp["climb"]), climb, 1.0 * delta)
	var velocity := forward * speed + Vector3(0.0, float(blimp["climb"]), 0.0)
	at += velocity * delta
	blimp["at"] = at
	blimp["velocity"] = velocity
	# A gentle nod with the climb, and a lean into turns.
	blimp["pitch"] = lerpf(float(blimp["pitch"]), atan2(float(blimp["climb"]), speed), 0.02)
	blimp["roll"] = lerpf(float(blimp["roll"]), clampf(turn, -0.3, 0.3) * 0.3, 0.02)
	body.global_transform = Transform3D(Basis.from_euler(Vector3(float(blimp["pitch"]), -heading, float(blimp["roll"]))),
			Origin.to_world(at))
	return true


## Down in flames: the lift goes, the nose drops and it comes down faster
## and faster, then goes up in a fireball where it lands.
func _fall(blimp: Dictionary, delta: float) -> bool:
	var body: AnimatableBody3D = blimp["body"]
	var spec: Array = KINDS[blimp["kind"]]
	var at: Vector3 = blimp["at"]
	var heading: float = blimp["heading"]
	var forward := Vector3(sin(heading), 0.0, -cos(heading))
	blimp["fall_time"] = float(blimp["fall_time"]) + delta
	var velocity: Vector3 = blimp["velocity"]
	var flat := Vector3(velocity.x, 0.0, velocity.z).move_toward(forward * 4.0, 2.0 * delta)
	velocity = Vector3(flat.x, maxf(velocity.y - 5.0 * delta, -55.0), flat.z)
	at += velocity * delta
	blimp["at"] = at
	blimp["velocity"] = velocity
	blimp["pitch"] = move_toward(float(blimp["pitch"]), -0.6, 0.12 * delta)
	blimp["roll"] = float(blimp["roll"]) + 0.05 * delta
	body.global_transform = Transform3D(Basis.from_euler(Vector3(float(blimp["pitch"]), -heading, float(blimp["roll"]))),
			Origin.to_world(at))
	var nose := at + forward * float(spec[1]) * 0.5 * cos(float(blimp["pitch"])) \
			+ Vector3(0.0, float(spec[1]) * 0.5 * sin(float(blimp["pitch"])), 0.0)
	if nose.y <= _ground(Vector2(nose.x, nose.z)) or at.y <= _ground(Vector2(at.x, at.z)) + float(spec[2]) * 0.3 \
			or float(blimp["fall_time"]) > 120.0:
		_fireball(Origin.to_world(at), float(spec[2]))
		return false
	return true


func _drop(index: int) -> void:
	var blimp: Dictionary = _blimps[index]
	if is_instance_valid(blimp["body"]):
		(blimp["body"] as Node).queue_free()
	_blimps.remove_at(index)


## Clears every blimp at once (the tests, and switching them off).
func clear() -> void:
	for index in range(_blimps.size() - 1, -1, -1):
		_drop(index)


# --- Damage (combat.gd treats blimps like buildings) ---------------------------------

func _blimp_of(collider: Object) -> Dictionary:
	for blimp in _blimps:
		if blimp["body"] == collider:
			return blimp
	return {}


func damage_piece(collider: Object, _shape: int, amount: float) -> Array:
	var blimp := _blimp_of(collider)
	if not blimp.is_empty():
		_hurt(blimp, amount)
	return []


## A blast hurts each blimp by how near it comes to the skin, as it does a
## part: its full strength at the skin, nothing at its radius.
func blast(centre: Vector3, radius: float, peak: float) -> Array:
	for blimp in _blimps:
		if bool(blimp["falling"]) or not is_instance_valid(blimp["body"]):
			continue
		var distance := surface_distance(_target_of(blimp), centre)
		if distance < radius:
			_hurt(blimp, peak * (1.0 - distance / radius))
	return []


func _hurt(blimp: Dictionary, amount: float) -> void:
	if bool(blimp["falling"]):
		return
	blimp["health"] = maxf(float(blimp["health"]) - amount, 0.0)
	if float(blimp["health"]) <= 0.0:
		_shoot_down(blimp)


func _shoot_down(blimp: Dictionary) -> void:
	blimp["falling"] = true
	_waiting = REPLACE_AFTER
	var body: AnimatableBody3D = blimp["body"]
	var spec: Array = KINDS[blimp["kind"]]
	var sound: Node = blimp["sound"]
	if sound != null and is_instance_valid(sound):
		sound.queue_free()
	blimp["sound"] = null
	Sound.play_at("explosion", body.global_position, 6.0, 1500.0, 0.7)
	var length: float = spec[1]
	var diameter: float = spec[2]
	# Flames along the top of the envelope, and black smoke trailing.
	for along in [-0.25, 0.05, 0.3]:
		var fire := _make_fire(diameter)
		fire.position = Vector3(0.0, diameter * 0.35, length * float(along))
		body.add_child(fire)
	var smoke := _make_smoke(diameter)
	smoke.position = Vector3(0.0, diameter * 0.3, length * 0.1)
	body.add_child(smoke)
	var roar := Sound.make_loop("fire_loop", "Effects")
	if roar != null:
		roar.unit_size = 10.0
		roar.max_distance = 1200.0
		body.add_child(roar)
		roar.play()
	# The envelope scorches.
	var look: Node = body.get_node_or_null("Look")
	if look != null:
		var envelope := look.get_node_or_null("Envelope") as MeshInstance3D
		if envelope != null:
			var burnt := StandardMaterial3D.new()
			burnt.albedo_color = Color(0.18, 0.15, 0.13)
			burnt.roughness = 1.0
			envelope.material_override = burnt


func reset_damage() -> void:
	pass


# --- Looks -----------------------------------------------------------------------------

func _build_look(kind: String) -> Node3D:
	var spec: Array = KINDS[kind]
	var length: float = spec[1]
	var diameter: float = spec[2]
	var look := Node3D.new()
	look.name = "Look"
	var skin := StandardMaterial3D.new()
	skin.albedo_color = spec[5]
	skin.roughness = 0.55
	var stripe := StandardMaterial3D.new()
	stripe.albedo_color = spec[6]
	stripe.roughness = 0.6
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.16, 0.17, 0.19)
	dark.roughness = 0.5
	# The envelope: a stretched sphere along its length (its nose is -Z).
	var envelope := MeshInstance3D.new()
	envelope.name = "Envelope"
	var ball := SphereMesh.new()
	ball.radius = 0.5
	ball.height = 1.0
	ball.radial_segments = 48
	ball.rings = 24
	envelope.mesh = ball
	envelope.scale = Vector3(diameter, diameter, length)
	envelope.material_override = skin
	look.add_child(envelope)
	# Two bands of colour round it: short rings just outside the envelope,
	# each end the envelope's own width there.
	for along in [-0.18, 0.12]:
		var band := MeshInstance3D.new()
		var ring := CylinderMesh.new()
		var width := length * 0.05
		var front := 2.0 * (float(along) - 0.025)
		var back := 2.0 * (float(along) + 0.025)
		ring.bottom_radius = diameter * 0.5 * sqrt(maxf(1.0 - front * front, 0.0)) * 1.015
		ring.top_radius = diameter * 0.5 * sqrt(maxf(1.0 - back * back, 0.0)) * 1.015
		ring.height = width
		ring.radial_segments = 48
		ring.cap_top = false
		ring.cap_bottom = false
		band.mesh = ring
		band.rotation = Vector3(PI * 0.5, 0.0, 0.0)
		band.position = Vector3(0.0, 0.0, length * float(along))
		band.material_override = stripe
		look.add_child(band)
	# Four fins at the tail.
	for side in [Vector2(0, 1), Vector2(0, -1), Vector2(1, 0), Vector2(-1, 0)]:
		var fin := MeshInstance3D.new()
		var plate := BoxMesh.new()
		var span := diameter * 0.42
		if side.x == 0.0:
			plate.size = Vector3(diameter * 0.03, span, length * 0.17)
		else:
			plate.size = Vector3(span, diameter * 0.03, length * 0.17)
		fin.mesh = plate
		fin.position = Vector3(side.x * diameter * 0.42, side.y * diameter * 0.42, length * 0.4)
		fin.material_override = stripe
		look.add_child(fin)
	# The gondola under the front half, with an engine each side.
	var gondola := MeshInstance3D.new()
	var cabin := BoxMesh.new()
	cabin.size = Vector3(diameter * 0.28, diameter * 0.2, length * 0.22)
	gondola.mesh = cabin
	gondola.position = Vector3(0.0, -diameter * 0.55, -length * 0.05)
	gondola.material_override = dark
	look.add_child(gondola)
	for side in [-1.0, 1.0]:
		var pod := MeshInstance3D.new()
		var can := CylinderMesh.new()
		can.top_radius = diameter * 0.05
		can.bottom_radius = diameter * 0.05
		can.height = length * 0.06
		pod.mesh = can
		pod.rotation = Vector3(PI * 0.5, 0.0, 0.0)
		pod.position = Vector3(side * diameter * 0.24, -diameter * 0.5, length * 0.02)
		pod.material_override = dark
		look.add_child(pod)
	return look


func _fireball(at: Vector3, size: float) -> void:
	Sound.play_at("explosion", at, 10.0, 2500.0, 0.6)
	var flash := MeshInstance3D.new()
	var ball := SphereMesh.new()
	ball.radius = size * 0.8
	ball.height = size * 1.6
	flash.mesh = ball
	var glow := StandardMaterial3D.new()
	glow.albedo_color = Color(1.0, 0.55, 0.15, 0.85)
	glow.emission_enabled = true
	glow.emission = Color(1.0, 0.5, 0.1)
	glow.emission_energy_multiplier = 3.0
	glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flash.material_override = glow
	add_child(flash)
	flash.global_position = at
	var tween := flash.create_tween()
	tween.tween_property(flash, "scale", Vector3.ONE * 2.5, 1.2)
	tween.parallel().tween_property(glow, "albedo_color:a", 0.0, 1.2)
	tween.tween_callback(flash.queue_free)


func _make_fire(size: float) -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.amount = 60
	particles.lifetime = 1.0
	particles.local_coords = false
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3(0.0, 1.0, 0.0)
	process.spread = 25.0
	process.initial_velocity_min = 4.0
	process.initial_velocity_max = 9.0
	process.gravity = Vector3(0.0, 4.0, 0.0)
	process.scale_min = size * 0.25
	process.scale_max = size * 0.5
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = size * 0.3
	var flame := Gradient.new()
	flame.set_color(0, Color(1.0, 0.9, 0.4, 0.95))
	flame.add_point(0.4, Color(1.0, 0.45, 0.08, 0.85))
	flame.set_color(flame.get_point_count() - 1, Color(0.5, 0.1, 0.02, 0.0))
	var flame_texture := GradientTexture1D.new()
	flame_texture.gradient = flame
	process.color_ramp = flame_texture
	particles.process_material = process
	if _fire_mesh == null:
		_fire_mesh = QuadMesh.new()
		_fire_mesh.size = Vector2(1.0, 1.0)
		var look := StandardMaterial3D.new()
		look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		look.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		look.vertex_color_use_as_albedo = true
		look.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_fire_mesh.material = look
	particles.draw_pass_1 = _fire_mesh
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-2.0, -2.0, -2.0) * size, Vector3(4.0, 6.0, 4.0) * size)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.55, 0.2)
	light.light_energy = 4.0
	light.omni_range = size * 4.0
	light.shadow_enabled = false
	particles.add_child(light)
	return particles


func _make_smoke(size: float) -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.amount = 50
	particles.lifetime = 6.0
	particles.local_coords = false
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3(0.0, 1.0, 0.0)
	process.spread = 30.0
	process.initial_velocity_min = 2.0
	process.initial_velocity_max = 5.0
	process.gravity = Vector3(0.0, 1.5, 0.0)
	process.damping_min = 0.3
	process.damping_max = 0.6
	process.scale_min = size * 0.3
	process.scale_max = size * 0.6
	var growth := Curve.new()
	growth.add_point(Vector2(0.0, 0.5))
	growth.add_point(Vector2(1.0, 3.0))
	var growth_texture := CurveTexture.new()
	growth_texture.curve = growth
	process.scale_curve = growth_texture
	var fade := Gradient.new()
	fade.set_color(0, Color(0.06, 0.06, 0.06, 0.7))
	fade.set_color(1, Color(0.1, 0.1, 0.1, 0.0))
	var fade_texture := GradientTexture1D.new()
	fade_texture.gradient = fade
	process.color_ramp = fade_texture
	particles.process_material = process
	if _smoke_mesh == null:
		_smoke_mesh = QuadMesh.new()
		_smoke_mesh.size = Vector2(1.0, 1.0)
		var look := StandardMaterial3D.new()
		look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		look.vertex_color_use_as_albedo = true
		look.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_smoke_mesh.material = look
	particles.draw_pass_1 = _smoke_mesh
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-4.0, -2.0, -4.0) * size, Vector3(8.0, 10.0, 8.0) * size)
	return particles
