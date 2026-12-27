extends Node3D
## Build 65 (overhaul package 6): the effects, in one place. Fire, smoke,
## fireballs, missile trails, tracers, flashes and dust used to be made in
## combat.gd, fire_fx.gd, damage_fx.gd and enemy_fire.gd; they are made here
## now, looking as they did.
##
## One Vfx node sits in the main scene (main.gd makes it; anything asking
## for an effect without one makes it then), so the world's origin shifts carry it along with
## everything else. Effects are only looks: nothing here has a collision
## shape that touches a build, and nothing here is read by the physics,
## the damage or the tests' checks.

const Sound = preload("res://scripts/sound.gd")
const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Units = preload("res://scripts/units.gd")
const HitMarks = preload("res://scripts/hit_marks.gd")
const Weather = preload("res://scripts/weather.gd")
const CameraFx = preload("res://scripts/camera_fx.gd")

const TRACER_LIFE := 0.05           # s
const FLASH_LIFE := 0.35            # s
const MAX_TRACERS := 96

static var _inst: Node3D = null
static var _tracer_mesh: Mesh = null
static var _flash_mesh: Mesh = null
static var _dust_mesh: Mesh = null

var _tracers: Array = []   # [node, time left, owner id]
var _flashes: Array = []   # [node, time left, full size, life, owner id]


## The Vfx node, made under the running scene the first time it is wanted.
## Null when `near` is not in a tree.
static func get_node_for(near: Node) -> Node3D:
	if _inst != null and is_instance_valid(_inst) and _inst.is_inside_tree():
		return _inst
	if near == null or not near.is_inside_tree():
		return null
	var tree := near.get_tree()
	var home: Node = tree.current_scene if tree.current_scene != null else tree.root
	var made: Node3D = load("res://scripts/vfx.gd").new()
	made.name = "Vfx"
	home.add_child(made)
	_inst = made
	return made


func _enter_tree() -> void:
	_inst = self


func _exit_tree() -> void:
	if _inst == self:
		_inst = null


func _ready() -> void:
	_setup_weather()
	# Build 67 (overhaul package 7): draw every effect once, tiny, while
	# the title screen is up, so the first explosion or the first rain in
	# play doesn't stall while its shaders are made.
	_warm_up.call_deferred()


var _warm_nodes: Array = []
var warmed := false   # for the tests


func _warm_up() -> void:
	await get_tree().process_frame
	var camera := get_viewport().get_camera_3d()
	if camera == null or level == 0:
		warmed = true
		return
	var keep_mode := process_mode
	process_mode = Node.PROCESS_MODE_ALWAYS   # the title screen pauses the game
	var ahead := camera.global_position - camera.global_basis.z * 6.0
	for kind in POOLS:
		_play(kind, Transform3D(Basis.IDENTITY, ahead), 0.02)
	var flame := MeshInstance3D.new()
	flame.mesh = _mesh("burner")
	add_child(flame)
	flame.global_transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.02), ahead)
	jet_exhaust(flame, 1.0)
	var contrail := _make_contrail()
	flame.add_child(contrail)
	var trail := make_trail(0.02)
	flame.add_child(trail)
	_warm_nodes.append(flame)
	_splashes.emitting = true
	_ash.emitting = true
	_crater(ahead, 0.01)
	_skid(ahead, Vector3(1.0, 0.0, 0.0), 0.01)
	for i in 4:
		await get_tree().process_frame
	for node in _warm_nodes:
		if is_instance_valid(node):
			(node as Node).queue_free()
	_warm_nodes.clear()
	if not _craters.is_empty():
		(_craters.pop_back() as Node).queue_free()
	if not _skids.is_empty():
		((_skids.pop_back() as Array)[0] as Node).queue_free()
	_splashes.emitting = false
	_ash.emitting = false
	process_mode = keep_mode
	warmed = true


func _process(delta: float) -> void:
	_fade(delta)
	_run_lights(delta)
	_run_released(delta)
	_scan_clock -= delta
	if _scan_clock <= 0.0:
		_scan_clock = SCAN_EVERY
		_scan(SCAN_EVERY)
	_slow_clock -= delta
	if _slow_clock <= 0.0:
		_slow_clock = 0.5
		_run_marks(0.5)
		_run_trails()
		_run_weather()


# --- Tracers, flashes and dust (from combat.gd) ------------------------------------

## A tracer: a thin glowing line from `from` to `to` (world) for a moment.
static func tracer(near: Node, from: Vector3, to: Vector3) -> void:
	var fx := get_node_for(near)
	if fx == null:
		return
	fx.call("_add_tracer", from, to, near.get_instance_id())


## A flash: a glowing ball at `at`, swelling to `size` m as it fades.
static func flash(near: Node, at: Vector3, size: float) -> void:
	var fx := get_node_for(near)
	if fx == null:
		return
	fx.call("_add_flash", at, size, near.get_instance_id())


## A cloud of dust where a building piece came down, `size` m across.
static func dust_cloud(near: Node, at: Vector3, size: float = 30.0) -> void:
	var fx := get_node_for(near)
	if fx == null:
		return
	fx.call("_add_dust", at, size, near.get_instance_id())


## A smoke screen: a burst of thick grey smoke at `at` (world) that swells
## and hangs for several seconds. Looks only.
static func smoke_screen(near: Node, at: Vector3, size: float) -> void:
	var fx := get_node_for(near)
	if fx == null:
		return
	var puff := make_smoke(size)
	puff.amount = 16
	puff.lifetime = 9.0
	puff.one_shot = true
	puff.explosiveness = 0.85
	var process: ParticleProcessMaterial = puff.process_material
	process.spread = 180.0
	process.initial_velocity_min = 4.0
	process.initial_velocity_max = 12.0
	process.gravity = Vector3(0.0, 0.4, 0.0)
	var fade := Gradient.new()
	fade.set_color(0, Color(0.55, 0.56, 0.58, 0.85))
	fade.set_color(1, Color(0.6, 0.61, 0.63, 0.0))
	var fade_texture := GradientTexture1D.new()
	fade_texture.gradient = fade
	process.color_ramp = fade_texture
	fx.add_child(puff)
	puff.global_position = at
	puff.emitting = true
	puff.finished.connect(puff.queue_free)


## Takes away the tracers and flashes `near` made (a build put back on the pad).
static func clear_for(near: Node) -> void:
	if _inst == null or not is_instance_valid(_inst):
		return
	_inst.call("_clear_owner", near.get_instance_id())


## The tracers showing that `near` made, for the tests' logs.
static func tracers_of(near: Node) -> Array:
	if _inst == null or not is_instance_valid(_inst):
		return []
	var id := near.get_instance_id()
	return (_inst.get("_tracers") as Array).filter(func(entry: Variant) -> bool: return int(entry[2]) == id)


func _add_tracer(from: Vector3, to: Vector3, owner_id: int) -> void:
	var length: float = from.distance_to(to)
	if length < 0.01:
		return
	if _tracers.size() >= MAX_TRACERS:
		var oldest: Array = _tracers.pop_front()
		var old_node: Node = oldest[0]
		old_node.queue_free()
	if _tracer_mesh == null:
		var box := BoxMesh.new()
		box.size = Vector3.ONE
		box.material = _glow(Color(1.0, 0.85, 0.3, 0.9))
		_tracer_mesh = box
	var direction: Vector3 = (to - from) / length
	var up := Vector3.UP if absf(direction.y) < 0.99 else Vector3.RIGHT
	var look := Basis.looking_at(direction, up)
	var node := MeshInstance3D.new()
	node.mesh = _tracer_mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	node.global_transform = Transform3D(Basis(look.x * 0.02, look.y * 0.02, look.z * length),
			(from + to) * 0.5)
	_tracers.append([node, TRACER_LIFE, owner_id])


func _add_flash(at: Vector3, size: float, owner_id: int) -> void:
	if _flash_mesh == null:
		var ball := SphereMesh.new()
		ball.radius = 0.5
		ball.height = 1.0
		ball.radial_segments = 16
		ball.rings = 8
		ball.material = _glow(Color(1.0, 0.55, 0.1, 0.6))
		_flash_mesh = ball
	var node := MeshInstance3D.new()
	node.mesh = _flash_mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	node.global_position = at
	node.scale = Vector3.ONE * size * 0.3
	_flashes.append([node, FLASH_LIFE, size, FLASH_LIFE, owner_id])


func _add_dust(at: Vector3, size: float, owner_id: int) -> void:
	if _dust_mesh == null:
		var ball := SphereMesh.new()
		ball.radius = 0.5
		ball.height = 1.0
		ball.radial_segments = 12
		ball.rings = 6
		ball.material = _glow(Color(0.55, 0.50, 0.45, 0.55))
		_dust_mesh = ball
	var node := MeshInstance3D.new()
	node.mesh = _dust_mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	node.global_position = at
	_flashes.append([node, FLASH_LIFE * 5.0, size, FLASH_LIFE * 5.0, owner_id])


func _clear_owner(owner_id: int) -> void:
	for list in [_tracers, _flashes]:
		for item in list:
			if int(item[-1]) == owner_id and is_instance_valid(item[0]):
				(item[0] as Node).queue_free()
	_tracers = _tracers.filter(func(entry: Variant) -> bool: return int(entry[-1]) != owner_id)
	_flashes = _flashes.filter(func(entry: Variant) -> bool: return int(entry[-1]) != owner_id)


func _fade(delta: float) -> void:
	var tracers: Array = []
	for item in _tracers:
		var tracer_entry: Array = item
		tracer_entry[1] = float(tracer_entry[1]) - delta
		var node: Node = tracer_entry[0]
		if float(tracer_entry[1]) <= 0.0:
			node.queue_free()
		else:
			tracers.append(tracer_entry)
	_tracers = tracers
	var flashes: Array = []
	for item in _flashes:
		var flash_entry: Array = item
		flash_entry[1] = float(flash_entry[1]) - delta
		var node: Node3D = flash_entry[0]
		if float(flash_entry[1]) <= 0.0:
			node.queue_free()
			continue
		# It swells to full size as it fades.
		var done: float = clampf(1.0 - float(flash_entry[1]) / float(flash_entry[3]), 0.0, 1.0)
		node.scale = Vector3.ONE * float(flash_entry[2]) * lerpf(0.3, 1.0, sqrt(done))
		flashes.append(flash_entry)
	_flashes = flashes


static func _glow(color: Color) -> StandardMaterial3D:
	var look := StandardMaterial3D.new()
	look.albedo_color = color
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if color.a < 1.0:
		look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return look


# --- Fire, smoke and fireballs (from fire_fx.gd, damage_fx.gd, enemy_fire.gd) -------

## Flames `size` m across, rising, with a flickering orange light (a burning
## blimp, jet or ground target).
static func make_fire(size: float, light := true) -> GPUParticles3D:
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
	particles.draw_pass_1 = _mesh("soft_glow")
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-2.0, -2.0, -2.0) * size, Vector3(4.0, 6.0, 4.0) * size)
	if light:
		var lamp := OmniLight3D.new()
		lamp.light_color = Color(1.0, 0.55, 0.2)
		lamp.light_energy = 4.0
		lamp.omni_range = size * 4.0
		lamp.shadow_enabled = false
		particles.add_child(lamp)
	return particles

## Black smoke billowing up and spreading, `size` m across where it starts.
static func make_smoke(size: float) -> GPUParticles3D:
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
	particles.draw_pass_1 = _mesh("soft_lit")
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-4.0, -2.0, -4.0) * size, Vector3(8.0, 10.0, 8.0) * size)
	return particles

## A bang and a ball of flame `size` m across at `at` (world), under
## `parent`, swelling and fading over a second or so.
static func fireball(parent: Node, at: Vector3, size: float, loudness := 10.0, reach := 2500.0) -> void:
	Sound.play_at("explosion", at, loudness, reach, 0.6)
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
	parent.add_child(flash)
	flash.global_position = at
	var tween := flash.create_tween()
	tween.tween_property(flash, "scale", Vector3.ONE * 2.5, 1.2)
	tween.parallel().tween_property(glow, "albedo_color:a", 0.0, 1.2)
	tween.tween_callback(flash.queue_free)
	# Build 65: the rest of an explosion with it (vfx.gd).
	explosion(parent, at, size * 0.5)

## Smoke off a damaged part: light grey at level 1, thick black at 2.
static func make_damage_smoke(level: int) -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.amount = 18 if level == 1 else 34
	particles.lifetime = 2.6 if level == 1 else 4.0
	particles.local_coords = false
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3(0.0, 1.0, 0.0)
	process.spread = 25.0
	process.initial_velocity_min = 1.0
	process.initial_velocity_max = 2.5
	process.gravity = Vector3(0.0, 1.2, 0.0)
	process.damping_min = 0.5
	process.damping_max = 1.0
	process.scale_min = 0.6
	process.scale_max = 1.2
	var growth := Curve.new()
	growth.add_point(Vector2(0.0, 0.4))
	growth.add_point(Vector2(1.0, 2.6 if level == 1 else 4.0))
	var growth_texture := CurveTexture.new()
	growth_texture.curve = growth
	process.scale_curve = growth_texture
	var fade := Gradient.new()
	var shade := Color(0.55, 0.55, 0.55) if level == 1 else Color(0.08, 0.08, 0.08)
	fade.set_color(0, Color(shade, 0.55))
	fade.set_color(1, Color(shade, 0.0))
	var fade_texture := GradientTexture1D.new()
	fade_texture.gradient = fade
	process.color_ramp = fade_texture
	particles.process_material = process
	particles.draw_pass_1 = _mesh("soft_lit")
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return particles

## Flames off a burning fuel tank, bigger the more it holds, with a light.
static func make_damage_fire(capacity: float) -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.amount = 40
	particles.lifetime = 0.7
	particles.local_coords = false
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3(0.0, 1.0, 0.0)
	process.spread = 18.0
	process.initial_velocity_min = 2.0
	process.initial_velocity_max = 4.5
	process.gravity = Vector3(0.0, 3.0, 0.0)
	var size := clampf(0.6 + capacity / 800.0, 0.6, 3.0)
	process.scale_min = size * 0.6
	process.scale_max = size
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = size * 0.4
	var flame := Gradient.new()
	flame.set_color(0, Color(1.0, 0.9, 0.4, 0.95))
	flame.add_point(0.4, Color(1.0, 0.45, 0.08, 0.85))
	flame.set_color(flame.get_point_count() - 1, Color(0.5, 0.1, 0.02, 0.0))
	var flame_texture := GradientTexture1D.new()
	flame_texture.gradient = flame
	process.color_ramp = flame_texture
	particles.process_material = process
	particles.draw_pass_1 = _mesh("soft_glow")
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.55, 0.2)
	light.light_energy = 2.0
	light.omni_range = size * 8.0
	light.shadow_enabled = false
	particles.add_child(light)
	return particles

## A white smoke trail left in the air behind a missile's motor.
static func make_trail(size: float) -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.lifetime = TRAIL_LIFE[level]
	particles.amount = int(40.0 * particles.lifetime)   # 40 a second, as before
	particles.add_to_group("vfx_trail")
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
	if level > 0:
		growth.max_value = 4.0   # widening to four times (Build 65); Low keeps the old curve
		growth.add_point(Vector2(1.0, 4.0))
	else:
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
	particles.draw_pass_1 = _mesh("soft_lit")
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-4000.0, -4000.0, -4000.0), Vector3(8000.0, 8000.0, 8000.0))
	return particles


# === Build 65: the new effects ======================================================
#
# Each kind of short effect (sparks, a puff of smoke, a splash...) has a
# pool of emitters, made as they are first needed, up to a cap set by
# Settings > Display > Effects. Past the cap the oldest is started again in
# the new place, so a salvo of thirty missiles reuses nodes instead of
# making new ones, and the particles never go past the level's budget.

const LEVELS := ["low", "medium", "high"]

## Emitters each kind may have at once on low, medium and high effects.
## Low has none: it looks and costs as before Build 65.
const POOLS := {
	"sparks": [0, 16, 32],      # a round hitting metal
	"dirt": [0, 16, 32],        # ...the ground: dirt and bits of grass
	"splinters": [0, 8, 16],    # ...wood
	"splash": [0, 10, 20],      # ...water
	"chips": [0, 10, 20],       # ...anything else: grey dust and chips
	"puff": [0, 12, 24],        # smoke from a gun's muzzle
	"casings": [0, 12, 24],     # a machine gun's spent cases
	"burst": [0, 6, 12],        # an explosion's flames
	"debris": [0, 6, 12],       # ...the bits it throws
	"column": [0, 4, 8],        # ...the smoke rising after
	"dust": [0, 16, 32],        # off wheels, paws and landings on dirt and grass
	"spray": [0, 8, 16],        # ...on water and wet roads
	"wash": [0, 2, 4],          # under a hovering rotor
}
## Particles in one emitter of each kind.
const AMOUNTS := {
	"sparks": 24, "dirt": 20, "splinters": 12, "splash": 28, "chips": 12, "puff": 8, "casings": 1,
	"burst": 32, "debris": 20, "column": 96, "dust": 10, "spray": 14, "wash": 40,
}
## Every particle the pooled effects can have at once must fit in this, per
## level (the long-lived fires, smoke and trails of burning things, and the
## rain and snow, are on top, as before Build 65).
const BUDGET := [0, 6000, 12000]
const LIGHTS := [0, 6, 12]          # short lights at once: flashes, blasts
const CRATERS := [0, 24, 48]        # scorched craters on the ground at once
const SKIDS := [0, 80, 200]         # tyre marks at once
const SKID_LIFE := 60.0             # s a tyre mark takes to fade away
const TRAIL_LIFE := [4.0, 7.0, 9.0] # s a rocket's smoke trail lasts (4 on low, as before)
const CONTRAIL_HEIGHT := 8000.0     # m above sea level where jets leave contrails
const SCAN_EVERY := 0.1             # s between looks at wheels, landings and rotors
const SCAN_REACH := 160.0           # m from the camera
const MUZZLE_GAP := 0.06            # s: one muzzle flash a gun at most this often

static var level := 2               # index into LEVELS

static var _round_texture: Texture2D = null
static var _skid_texture: Texture2D = null
static var _meshes: Dictionary = {}

var _pools: Dictionary = {}         # kind -> Array of GPUParticles3D
var _turn: Dictionary = {}          # kind -> index of the next to reuse
var _lights: Array = []             # [OmniLight3D, time left, life, energy]
var _craters: Array = []            # Decal, oldest first
var _skids: Array = []              # [Decal, age]
var _released: Array = []           # [GPUParticles3D, time left]: trails let go
var _trails: Array = []             # GPUParticles3D trails alive, drifting with the wind
var _last_muzzle: Dictionary = {}   # gun key -> time
var _scan_clock := 0.0
var _slow_clock := 0.0
var _bodies: Dictionary = {}        # body id -> vertical speed last look, for landings
var _rotors: Dictionary = {}        # propeller key -> seconds to the next ring
var _part_cache: Dictionary = {}    # spawner id -> [time, wheels, propellers]
var _splashes: GPUParticles3D = null
var _ash: GPUParticles3D = null
var _screen_snow: GPUParticles2D = null
var stats := {"muzzle": 0, "impacts": 0, "explosions": 0, "dust": 0, "skids": 0, "washes": 0, "landings": 0}


## Sets the effects level ("low", "medium", "high"): trims the pools, the
## lights, the craters and the tyre marks to the new caps.
static func set_level(effects: String) -> void:
	level = maxi(LEVELS.find(effects), 0)
	_style_shared()
	if _inst != null and is_instance_valid(_inst):
		_inst.call("_trim")


## The most particles the pools can hold at once on a level: for the tests.
static func pool_budget(on_level: int) -> int:
	var total := 0
	for kind in POOLS:
		total += int(POOLS[kind][on_level]) * int(AMOUNTS[kind])
	return total


func _trim() -> void:
	for kind in _pools:
		var pool: Array = _pools[kind]
		var cap: int = POOLS[kind][level]
		while pool.size() > cap:
			var node: Node = pool.pop_back()
			node.queue_free()
		_turn[kind] = 0
	while _lights.size() > int(LIGHTS[level]):
		var entry: Array = _lights.pop_back()
		(entry[0] as Node).queue_free()
	while _craters.size() > int(CRATERS[level]):
		(_craters.pop_front() as Node).queue_free()
	while _skids.size() > int(SKIDS[level]):
		var entry: Array = _skids.pop_front()
		(entry[0] as Node).queue_free()
	_run_weather()


# --- Starting an effect ---------------------------------------------------------

## Starts a pooled effect of `kind` at `place` (world), `size` times its
## usual size, its particles heading along the place's -Z (or up, for most).
## Returns the emitter, or null if the level has none of this kind.
func _play(kind: String, place: Transform3D, size := 1.0) -> GPUParticles3D:
	var cap: int = POOLS[kind][level]
	if cap <= 0:
		return null
	var pool: Array = _pools.get(kind, [])
	_pools[kind] = pool
	var node: GPUParticles3D
	if pool.size() < cap:
		node = _build(kind)
		add_child(node)
		pool.append(node)
	else:
		var turn: int = int(_turn.get(kind, 0)) % pool.size()
		node = pool[turn]
		_turn[kind] = turn + 1
	node.global_transform = place
	var process: ParticleProcessMaterial = node.process_material
	var base: Array = node.get_meta("base")   # [scale min, scale max, speed min, speed max, emission radius]
	process.scale_min = float(base[0]) * size
	process.scale_max = float(base[1]) * size
	var push := sqrt(size)
	process.initial_velocity_min = float(base[2]) * push
	process.initial_velocity_max = float(base[3]) * push
	if process.emission_shape == ParticleProcessMaterial.EMISSION_SHAPE_SPHERE:
		process.emission_sphere_radius = float(base[4]) * size
	elif process.emission_shape == ParticleProcessMaterial.EMISSION_SHAPE_RING:
		process.emission_ring_radius = float(base[4]) * size
		process.emission_ring_inner_radius = float(base[4]) * size * 0.8
	var reach := maxf(size, 1.0) * float(node.get_meta("reach"))
	node.visibility_aabb = AABB(Vector3(-reach, -reach, -reach), Vector3(reach, reach, reach) * 2.0)
	node.restart()
	node.emitting = true
	return node


## A short light at `at`: `energy`, reaching `reach` m, gone in `life` s.
func _light(at: Vector3, colour: Color, energy: float, reach: float, life: float) -> void:
	var cap: int = LIGHTS[level]
	if cap <= 0:
		return
	var entry: Array
	if _lights.size() < cap:
		var lamp := OmniLight3D.new()
		lamp.shadow_enabled = false
		add_child(lamp)
		entry = [lamp, 0.0, 1.0, 0.0]
		_lights.append(entry)
	else:
		# The one nearest its end gives way.
		entry = _lights[0]
		for item in _lights:
			if float(item[1]) < float(entry[1]):
				entry = item
	var lamp: OmniLight3D = entry[0]
	lamp.global_position = at
	lamp.light_color = colour
	lamp.omni_range = reach
	lamp.light_energy = energy
	lamp.visible = true
	entry[1] = life
	entry[2] = life
	entry[3] = energy


func _run_lights(delta: float) -> void:
	for item in _lights:
		var entry: Array = item
		if float(entry[1]) <= 0.0:
			continue
		entry[1] = float(entry[1]) - delta
		var lamp: OmniLight3D = entry[0]
		if float(entry[1]) <= 0.0:
			lamp.visible = false
		else:
			var left: float = float(entry[1]) / float(entry[2])
			lamp.light_energy = float(entry[3]) * left * left


# --- Guns -----------------------------------------------------------------------

## A gun going off: a flash sized by its bore, a puff of smoke, for a
## machine gun a spent case thrown out to the side, and a short light.
## `key` names the gun, so a fast gun shows at most one every MUZZLE_GAP.
static func muzzle(near: Node, key: String, at: Vector3, direction: Vector3, bore: float, machine_gun: bool) -> void:
	var fx := get_node_for(near)
	if fx == null:
		return
	fx.call("_muzzle", key, at, direction, bore, machine_gun)


func _muzzle(key: String, at: Vector3, direction: Vector3, bore: float, machine_gun: bool) -> void:
	var now := Time.get_ticks_msec() * 0.001
	if now - float(_last_muzzle.get(key, -1.0)) < MUZZLE_GAP:
		return
	_last_muzzle[key] = now
	if _last_muzzle.size() > 256:
		_last_muzzle.clear()
	stats["muzzle"] += 1
	var size := clampf(bore / 0.05, 0.6, 8.0)   # 1 for a one-block machine gun
	if machine_gun and level > 0:
		_add_flash(at + direction * 0.05 * size, 0.12 * size, 0)
	var place := _facing(at, direction)
	_play("puff", place, size)
	if machine_gun:
		var side := direction.cross(Vector3.UP)
		if side.length_squared() < 0.01:
			side = Vector3.RIGHT
		_play("casings", _facing(at - direction * 0.15, (side.normalized() + Vector3.UP * 0.6).normalized()), clampf(size, 0.6, 2.0))
	_light(at + direction * 0.3, Color(1.0, 0.7, 0.35), 1.5 + size, 3.0 + size * 2.0, 0.06)


# --- Hits -------------------------------------------------------------------------

## What a round hit, for its effect: "metal", "wood", "ground", "water" or
## "other", from the part's material or where on the map it is.
static func surface_of(material: String, at: Vector3, on_ground: bool, near: Node) -> String:
	if material != "":
		if ["steel", "aluminum", "titanium", "cast_iron", "brass", "copper", "tungsten", "magnesium", "lead",
				"silver", "gold", "depleted_uranium", "cobalt_titanium"].has(material):
			return "metal"
		if ["wood", "oak", "balsa", "cork"].has(material):
			return "wood"
		return "other"
	if on_ground:
		var ground: Node = near.get_tree().get_first_node_in_group("terrain") if near != null and near.is_inside_tree() else null
		if ground != null and Origin.to_map(at).y < MapInfo.LAKE_Y + 1.0 and bool(ground.call("lake_at", at)):
			return "water"
		return "ground"
	return "other"


## A round or shell landing at `at` on `surface` (see surface_of), the hit
## face pointing along `normal`; `size` 1 for a bullet, more for shells.
static func impact(near: Node, at: Vector3, normal: Vector3, surface: String, size := 1.0) -> void:
	var fx := get_node_for(near)
	if fx == null:
		return
	fx.call("_impact", at, normal, surface, size)


func _impact(at: Vector3, normal: Vector3, surface: String, size: float) -> void:
	stats["impacts"] += 1
	if normal.length_squared() < 0.01:
		normal = Vector3.UP
	var place := _facing(at + normal * 0.02, normal)
	match surface:
		"metal":
			_play("sparks", place, size)
		"wood":
			_play("splinters", place, size)
		"water":
			_play("splash", _facing(at, Vector3.UP), size)
		"ground":
			_play("dirt", place, size)
		_:
			_play("chips", place, size)


# --- Explosions -------------------------------------------------------------------

## A blast `radius` m across at `at`: flames, a bright light, a ring
## running out over the ground when it is near it, bits flung out, smoke
## rising after, and a scorched crater on the ground that stays.
static func explosion(near: Node, at: Vector3, radius: float) -> void:
	var fx := get_node_for(near)
	if fx == null:
		return
	fx.call("_explosion", at, radius)


func _explosion(at: Vector3, radius: float) -> void:
	stats["explosions"] += 1
	CameraFx.blast(at, radius)   # Build 66: the camera shakes, more the nearer
	var size := clampf(radius, 0.5, 40.0)
	var up := Transform3D(Basis.IDENTITY, at)
	_play("burst", up, size)
	_play("debris", up, size)
	_play("column", Transform3D(Basis.IDENTITY, at + Vector3.UP * size * 0.3), size)
	_light(at + Vector3.UP * size * 0.4, Color(1.0, 0.6, 0.25), 6.0 + size * 2.0, size * 10.0 + 6.0, 0.35)
	var ground := _ground_under(at)
	if ground == INF or at.y - ground > size * 1.5:
		return
	var floor_point := Vector3(at.x, ground, at.z)
	if not _on_lake(floor_point):
		_ring(floor_point, size)
		_crater(floor_point, size)
	else:
		_play("splash", _facing(floor_point, Vector3.UP), size * 2.0)


func _ground_under(at: Vector3) -> float:
	var ground: Node = get_tree().get_first_node_in_group("terrain")
	if ground == null:
		return INF
	return float(ground.call("ground_at", at))


func _on_lake(at: Vector3) -> bool:
	var ground: Node = get_tree().get_first_node_in_group("terrain")
	return ground != null and Origin.to_map(at).y < MapInfo.LAKE_Y + 1.0 and bool(ground.call("lake_at", at))


## A pale ring of dust and air running out over the ground from a blast.
func _ring(at: Vector3, size: float) -> void:
	if level == 0:
		return
	var ring := MeshInstance3D.new()
	ring.mesh = _mesh("ring")
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var look: StandardMaterial3D = ((_mesh("ring") as PrimitiveMesh).material as StandardMaterial3D).duplicate()
	ring.material_override = look
	add_child(ring)
	ring.global_position = at + Vector3.UP * 0.3
	ring.scale = Vector3.ONE * size
	var tween := ring.create_tween()
	tween.tween_property(ring, "scale", Vector3(size * 6.0, size, size * 6.0), 0.6).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(look, "albedo_color:a", 0.0, 0.6)
	tween.tween_callback(ring.queue_free)


## A scorched crater left on the ground: the oldest goes past the cap.
func _crater(at: Vector3, size: float) -> void:
	var cap: int = CRATERS[level]
	if cap <= 0:
		return
	while _craters.size() >= cap:
		var oldest: Variant = _craters.pop_front()
		if is_instance_valid(oldest):
			(oldest as Node).queue_free()
	var mark := Decal.new()
	mark.name = "Crater"
	mark.texture_albedo = HitMarks.picture("scorch")[0]
	var across := clampf(size * 1.6, 1.5, 30.0)
	mark.size = Vector3(across, maxf(across * 0.5, 2.0), across)
	mark.upper_fade = 0.3
	mark.lower_fade = 0.3
	mark.distance_fade_enabled = true
	mark.distance_fade_begin = 250.0
	mark.distance_fade_length = 80.0
	add_child(mark)
	mark.global_transform = Transform3D(Basis(Vector3.UP, randf() * TAU), at)
	_craters.append(mark)


# --- Rockets and engines -------------------------------------------------------------

## A smoke trail behind a burning rocket: put under `flame` (spawner.gd's
## flame on the rocket part), `size` m across where it leaves the nozzle.
static func add_rocket_trail(flame: Node3D, size: float) -> GPUParticles3D:
	var trail := make_trail(size)
	trail.name = "RocketTrail"
	flame.add_child(trail)
	# The flame is a unit cone along its own +Y (spawner._new_flame), the
	# tip at +0.5: the smoke starts there.
	trail.position = Vector3(0.0, 0.5, 0.0)
	# Its particles leave along its own +Z: point that out of the nozzle.
	var out := flame.global_basis.y.normalized()
	trail.global_basis = _facing(Vector3.ZERO, -out).basis
	if CameraFx.haze_on():
		var haze := CameraFx.make_haze(0.008)
		flame.add_child(haze)
		haze.position = Vector3(0.0, 1.5, 0.0)
		haze.scale = Vector3(1.8, 3.0, 1.8)
		haze.visible = true
	return trail


## A trail stops: its smoke stays in the air where it is until it has gone.
static func release_trail(trail: GPUParticles3D) -> void:
	if trail == null or not is_instance_valid(trail):
		return
	trail.emitting = false
	var fx := get_node_for(trail)
	if fx == null:
		trail.queue_free()
		return
	var keep := trail.global_transform
	trail.get_parent().remove_child(trail)
	fx.add_child(trail)
	trail.global_transform = keep
	(fx.get("_released") as Array).append([trail, trail.lifetime])


func _run_released(delta: float) -> void:
	if _released.is_empty():
		return
	var left: Array = []
	for item in _released:
		var entry: Array = item
		entry[1] = float(entry[1]) - delta
		if float(entry[1]) <= 0.0 or not is_instance_valid(entry[0]):
			if is_instance_valid(entry[0]):
				(entry[0] as Node).queue_free()
		else:
			left.append(entry)
	_released = left


## Keeps a jet's exhaust looking right for how hard it runs: `share` is the
## fuel it burns over the most it can (0 to 1). Near full, the flame grows
## into an afterburner cone with shock diamonds; above CONTRAIL_HEIGHT a
## thin white contrail streams behind it.
static func jet_exhaust(flame: Node3D, share: float) -> void:
	if flame == null or not is_instance_valid(flame) or not flame.visible:
		return
	var burner: Node3D = flame.get_node_or_null("Burner")
	if burner == null:
		burner = _make_burner()
		flame.add_child(burner)
	burner.visible = share > 0.95 and level > 0
	# Build 66: heat haze behind the exhaust (High and Ultra, camera_fx.gd).
	var haze: Node3D = flame.get_node_or_null("Haze")
	if haze == null and CameraFx.haze_on():
		haze = CameraFx.make_haze()
		flame.add_child(haze)
		haze.position = Vector3(0.0, 1.5, 0.0)   # from the nozzle's end out to three flames' length
		haze.scale = Vector3(1.5, 3.0, 1.5)
	if haze != null:
		haze.visible = share > 0.3 and CameraFx.haze_on()
	var fx := get_node_for(flame)
	if fx == null or level == 0:
		return
	var contrail: GPUParticles3D = flame.get_node_or_null("Contrail")
	var high := Origin.to_map(flame.global_position).y + MapInfo.BASE_ELEVATION > CONTRAIL_HEIGHT
	if high and contrail == null:
		contrail = _make_contrail()
		flame.add_child(contrail)
		contrail.position = Vector3(0.0, 0.5, 0.0)
		contrail.global_basis = Basis.IDENTITY
	if contrail != null:
		contrail.emitting = high


static func _make_burner() -> Node3D:
	var burner := Node3D.new()
	burner.name = "Burner"
	burner.visible = false
	# The flame is a unit cone along +Y, its wide end (the nozzle) at -0.5.
	var cone := MeshInstance3D.new()
	cone.mesh = _mesh("burner")
	cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cone.position = Vector3(0.0, 0.55, 0.0)
	cone.scale = Vector3(0.8, 2.1, 0.8)
	burner.add_child(cone)
	for i in 4:
		var diamond := MeshInstance3D.new()
		diamond.mesh = _mesh("diamond")
		diamond.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		diamond.position = Vector3(0.0, -0.15 + i * 0.42, 0.0)
		var shrink := 1.0 - i * 0.18
		diamond.scale = Vector3(0.42 * shrink, 0.14, 0.42 * shrink)
		burner.add_child(diamond)
	return burner


static func _make_contrail() -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.name = "Contrail"
	particles.amount = 900      # 75 a second: a puff every 3 m or so at 250 m/s
	particles.lifetime = 12.0
	particles.local_coords = false
	particles.fixed_fps = 30
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3(0.0, 0.0, 1.0)
	process.spread = 2.0
	process.initial_velocity_min = 0.0
	process.initial_velocity_max = 1.0
	process.gravity = Vector3.ZERO
	process.scale_min = 6.0     # wide enough that a frame's puffs (8 m apart at 250 m/s) join up
	process.scale_max = 8.0
	var growth := Curve.new()
	growth.max_value = 3.0   # a Curve stops at 1 unless told otherwise
	growth.add_point(Vector2(0.0, 1.0))
	growth.add_point(Vector2(1.0, 3.0))
	var growth_texture := CurveTexture.new()
	growth_texture.curve = growth
	process.scale_curve = growth_texture
	process.color_ramp = _fade_ramp(Color(1.0, 1.0, 1.0, 0.0), Color(1.0, 1.0, 1.0, 0.55), Color(0.95, 0.96, 1.0, 0.0))
	particles.process_material = process
	particles.draw_pass_1 = _mesh("soft_lit")
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-4000.0, -4000.0, -4000.0), Vector3(8000.0, 8000.0, 8000.0))
	return particles


## Rocket trails drift with the wind as they spread.
func _run_trails() -> void:
	_trails = _trails.filter(func(trail: Variant) -> bool: return is_instance_valid(trail))
	for node in get_tree().get_nodes_in_group("vfx_trail"):
		if not _trails.has(node):
			_trails.append(node)
	for item in _trails:
		var trail: GPUParticles3D = item
		var wind := Weather.wind_at(trail.global_position)
		var process: ParticleProcessMaterial = trail.process_material
		process.gravity = Vector3(0.0, 0.6, 0.0) + (wind * 0.12 if level > 0 else Vector3.ZERO)


# --- Wheels, paws, landings and rotors --------------------------------------------------

## Looks over the builds near the camera: dust or spray off rolling wheels,
## tyre marks where they slide on a road, a puff where something lands, and
## a ring of dust or spray under a rotor near the ground.
func _scan(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var eye := camera.global_position
	var ground: Node = get_tree().get_first_node_in_group("terrain")
	var space := get_world_3d().direct_space_state
	var seen: Dictionary = {}
	for node in get_tree().get_nodes_in_group("combat"):
		var spawner: Node = node.get("spawner")
		if spawner == null or not is_instance_valid(spawner) or not bool(spawner.get("spawned")):
			continue
		var parts: Array = _parts_of(spawner) if level > 0 else [0.0, [], []]
		for item in parts[1]:
			_wheel(spawner, int(item), eye, ground, space)
		for item in parts[2]:
			_rotor(spawner, int(item), eye, ground, delta)
		for child in spawner.get_children():
			var body := child as RigidBody3D
			if body == null or body.freeze or body.global_position.distance_to(eye) > SCAN_REACH:
				continue
			_landing(body, seen, space, ground)
	for key in _bodies.keys():
		if not seen.has(key):
			_bodies.erase(key)


## [time, wheel uids, propeller uids] of a build, looked up every 2 s.
func _parts_of(spawner: Node) -> Array:
	var id := spawner.get_instance_id()
	var now := Time.get_ticks_msec() * 0.001
	var cached: Array = _part_cache.get(id, [])
	if not cached.is_empty() and now - float(cached[0]) < 2.0:
		return cached
	var wheels: Array = []
	var rotors: Array = []
	for key in spawner.call("live_parts"):
		var uid: int = key
		var type := str((spawner.call("record_of", uid) as Dictionary).get("type", ""))
		if type == "wheel" or type == "wheel_block":
			wheels.append(uid)
		elif type == "propeller":
			rotors.append(uid)
	cached = [now, wheels, rotors]
	_part_cache[id] = cached
	return cached


func _wheel(spawner: Node, uid: int, eye: Vector3, ground: Node, space: PhysicsDirectSpaceState3D) -> void:
	var centre: Vector3
	var velocity: Vector3
	var radius: float
	var width: float
	var axle: Vector3
	var record: Dictionary = spawner.call("record_of", uid)
	if str(record.get("type", "")) == "wheel_block":
		# A wheel block's wheel: where its suspension and steering have it.
		var pose: Array = spawner.call("wheel_pose", uid)
		if pose.is_empty() or (pose[0] as Vector3).distance_to(eye) > SCAN_REACH:
			return
		centre = pose[0]
		axle = pose[1]
		velocity = pose[2]
		radius = pose[3]
		width = pose[4]
	else:
		var frame: Array = spawner.call("part_frame", uid)
		if frame.is_empty():
			return
		var place: Transform3D = frame[0]
		if place.origin.distance_to(eye) > SCAN_REACH:
			return
		var body: RigidBody3D = spawner.call("piece_body", uid * 8 + 1)
		if body == null:
			body = frame[1]
		if body == null or not is_instance_valid(body) or body.freeze:
			return
		var size_m: Vector3 = Units.to_metres(record["size"] as Vector3i)
		radius = maxf(size_m.y, size_m.z) * 0.5
		width = size_m.x
		centre = place.origin
		axle = place.basis.x.normalized()
		velocity = body.linear_velocity + body.angular_velocity.cross(centre - body.global_position)
	var speed := velocity.length()
	if speed < 3.0:
		return
	var down := PhysicsRayQueryParameters3D.create(centre, centre + Vector3.DOWN * (radius + 0.35), Units.LAYER_WORLD)
	var hit := space.intersect_ray(down)
	if hit.is_empty():
		return
	var contact: Vector3 = hit["position"]
	var kind := 0
	var on_lake := false
	if ground != null:
		var map := Origin.to_map(contact)
		kind = (ground.call("surface_at", map.x, map.z) as Vector2i).x
		on_lake = map.y < MapInfo.LAKE_Y + 0.6 and bool(ground.call("lake_at", contact))
	var wet := Weather.instance != null and float(Weather.instance.get("precipitation")) > 0.3
	var behind := -velocity.normalized()
	var size := clampf(radius * 2.0, 0.4, 3.0) * clampf(speed / 15.0, 0.4, 1.6)
	if on_lake or (kind != 0 and wet):
		if randf() < 0.6:
			_play("spray", _facing(contact, (behind + Vector3.UP * 0.8).normalized()), size)
			stats["dust"] += 1
	elif kind == 0:
		if randf() < 0.5:
			_play("dust", _facing(contact, (behind + Vector3.UP * 0.5).normalized()), size)
			stats["dust"] += 1
	# Tyre marks where it slides on a hard surface.
	if kind == 0 and not on_lake:
		return
	var sideways := absf(velocity.dot(axle))
	var spin := absf(float((spawner.call("outputs_of", uid) as Dictionary).get("speed", 0.0))) * TAU / 60.0 * radius
	var along := (velocity - axle * velocity.dot(axle)).length()
	var skid := absf(along - spin) if (spawner.call("outputs_of", uid) as Dictionary).has("speed") else 0.0
	if maxf(sideways, skid * 0.5) > 4.0 and not on_lake:
		_skid(contact, velocity, clampf(width, 0.12, 0.8))


func _skid(at: Vector3, velocity: Vector3, width: float) -> void:
	var cap: int = SKIDS[level]
	if cap <= 0:
		return
	while _skids.size() >= cap:
		var oldest: Array = _skids.pop_front()
		if is_instance_valid(oldest[0]):
			(oldest[0] as Node).queue_free()
	var length := clampf(velocity.length() * SCAN_EVERY, 0.3, 4.0)
	var mark := Decal.new()
	mark.name = "Skid"
	mark.texture_albedo = _skid_picture()
	mark.size = Vector3(width, 0.6, length)
	mark.upper_fade = 0.3
	mark.lower_fade = 0.3
	mark.distance_fade_enabled = true
	mark.distance_fade_begin = 80.0
	mark.distance_fade_length = 30.0
	add_child(mark)
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	if flat.length_squared() < 0.01:
		flat = Vector3.FORWARD
	var basis := Basis.looking_at(flat.normalized(), Vector3.UP)
	mark.global_transform = Transform3D(basis, at - flat.normalized() * length * 0.5)
	_skids.append([mark, 0.0])
	stats["skids"] += 1


## Tyre marks and craters age: tyre marks fade over SKID_LIFE.
func _run_marks(delta: float) -> void:
	var left: Array = []
	for item in _skids:
		var entry: Array = item
		entry[1] = float(entry[1]) + delta
		var mark: Decal = entry[0]
		if not is_instance_valid(mark):
			continue
		if float(entry[1]) >= SKID_LIFE:
			mark.queue_free()
			continue
		mark.modulate.a = 1.0 - float(entry[1]) / SKID_LIFE
		left.append(entry)
	_skids = left


## A body that was coming down fast and has just stopped, near the ground:
## a foot, a paw or wheels landing.
func _landing(body: RigidBody3D, seen: Dictionary, space: PhysicsDirectSpaceState3D, ground: Node) -> void:
	var id := body.get_instance_id()
	seen[id] = true
	var now := body.linear_velocity.y
	var before: float = _bodies.get(id, now)
	_bodies[id] = now
	if before > -2.0 or now < -0.6:
		return
	var from := body.global_position
	var down := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 2.5, Units.LAYER_WORLD)
	var hit := space.intersect_ray(down)
	if hit.is_empty():
		return
	var at: Vector3 = hit["position"]
	var size := clampf(-before / 4.0, 0.5, 3.0)
	stats["landings"] += 1
	CameraFx.thump(at, clampf((-before - 2.0) / 6.0, 0.0, 1.0) * clampf(body.mass / 200.0, 0.2, 1.0))   # Build 66
	if _on_lake(at):
		_play("spray", _facing(at, Vector3.UP), size)
		return
	if ground != null:
		var map := Origin.to_map(at)
		if (ground.call("surface_at", map.x, map.z) as Vector2i).x != 0:
			return   # a road or a town: no dust
	_play("dust", _facing(at, Vector3.UP), size)


## A rotor spinning fast near the ground blows a ring of dust or spray.
func _rotor(spawner: Node, uid: int, eye: Vector3, ground: Node, delta: float) -> void:
	var frame: Array = spawner.call("part_frame", uid)
	if frame.is_empty() or ground == null:
		return
	var place: Transform3D = frame[0]
	if place.origin.distance_to(eye) > SCAN_REACH * 2.0:
		return
	var body: RigidBody3D = spawner.call("piece_body", uid * 8 + 1)
	if body == null:
		body = frame[1]
	if body == null or not is_instance_valid(body):
		return
	# Blows down when its spin axis is near upright and it turns fast.
	var axis := place.basis.z.normalized()
	if absf(axis.y) < 0.8 or absf(body.angular_velocity.dot(axis)) < 15.0:
		return
	var floor_y := float(ground.call("ground_at", place.origin))
	var height := place.origin.y - floor_y
	var record: Dictionary = spawner.call("record_of", uid)
	var span := maxf(Units.to_metres(record["size"] as Vector3i).x, Units.to_metres(record["size"] as Vector3i).y)
	if height > maxf(span * 3.0, 12.0) or height < -1.0:
		return
	var key := "%d:%d" % [spawner.get_instance_id(), uid]
	var wait: float = float(_rotors.get(key, 0.0)) - delta
	if wait > 0.0:
		_rotors[key] = wait
		return
	_rotors[key] = 0.35
	var below := Vector3(place.origin.x, floor_y + 0.2, place.origin.z)
	var size := clampf(span * 0.5, 1.0, 8.0) * (1.0 - height / maxf(span * 3.0, 12.0) * 0.6)
	stats["washes"] += 1
	var wash := _play("wash", Transform3D(Basis.IDENTITY, below), size)
	if wash != null:
		var process: ParticleProcessMaterial = wash.process_material
		var water := _on_lake(below)
		process.color_ramp = _fade_ramp(Color(0.9, 0.93, 0.95, 0.0), Color(0.9, 0.93, 0.95, 0.5), Color(0.9, 0.93, 0.95, 0.0)) \
				if water else _fade_ramp(Color(0.55, 0.48, 0.38, 0.0), Color(0.55, 0.48, 0.38, 0.45), Color(0.6, 0.55, 0.45, 0.0))


# --- Weather -----------------------------------------------------------------------

## Splashes round you in the rain, ash falling near the volcano while it
## erupts, and in a snowstorm flakes blown past the screen.
func _setup_weather() -> void:
	_splashes = _make_splashes()
	add_child(_splashes)
	_ash = _make_ash()
	add_child(_ash)
	var layer := CanvasLayer.new()
	layer.name = "ScreenSnow"
	layer.layer = 1
	add_child(layer)
	_screen_snow = _make_screen_snow()
	layer.add_child(_screen_snow)


func _run_weather() -> void:
	if _splashes == null:
		return
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	var weather: Node = Weather.instance
	if camera == null or weather == null:
		_splashes.emitting = false
		_ash.emitting = false
		_screen_snow.emitting = false
		return
	var eye := camera.global_position
	var amount := clampf(float(weather.get("precipitation")), 0.0, 1.0)
	var snowing := float(weather.get("cold")) > 0.6 or Origin.to_map(eye).y + MapInfo.BASE_ELEVATION > float(weather.get("snow_line"))
	var floor_y := _ground_under(eye)
	var low_enough := floor_y != INF and eye.y - floor_y < 30.0
	_splashes.emitting = level > 0 and amount > 0.15 and not snowing and low_enough
	if _splashes.emitting:
		_splashes.amount_ratio = amount
		_splashes.global_position = Vector3(eye.x, floor_y + 0.05, eye.z)
	var wind: Vector3 = Weather.wind_at(eye)
	_screen_snow.emitting = level > 0 and snowing and amount > 0.4 and wind.length() > 9.0
	if _screen_snow.emitting:
		var size := get_viewport().get_visible_rect().size
		_screen_snow.position = Vector2(size.x * 0.5, -20.0)
		var process: ParticleProcessMaterial = _screen_snow.process_material
		process.emission_box_extents = Vector3(size.x * 0.7, 10.0, 1.0)
		var across := wind.dot(camera.global_basis.x)
		process.direction = Vector3(clampf(across / 20.0, -0.8, 0.8), 1.0, 0.0).normalized()
	# Ash near the volcano while it erupts.
	var disasters: Node = get_parent().get_node_or_null("Disasters") if get_parent() != null else null
	var erupting := disasters != null and float(disasters.get("_eruption")) > 8.0
	var volcano: Node = get_tree().get_first_node_in_group("terrain")
	var close := false
	if erupting and volcano != null and volcano.get("volcano") != null:
		var crater: Vector2 = (volcano.get("volcano") as Node).call("centre")
		var map := Origin.to_map(eye)
		close = Vector2(map.x, map.z).distance_to(crater) < 20000.0
	_ash.emitting = level > 0 and close
	if _ash.emitting:
		_ash.global_position = eye + Vector3(0.0, 20.0, 0.0) - wind * 4.0


# --- How each effect looks -------------------------------------------------------------

static func _facing(at: Vector3, direction: Vector3) -> Transform3D:
	var way := direction.normalized() if direction.length_squared() > 0.0001 else Vector3.UP
	var up := Vector3.UP if absf(way.y) < 0.99 else Vector3.RIGHT
	# The particles go along -Z of the emitter (ParticleProcessMaterial
	# direction is (0, 0, -1) below), so -Z points along `direction`.
	return Transform3D(Basis.looking_at(way, up), at)


## A new pooled emitter of `kind`, with its own process material so each
## one can be sized as it is started.
func _build(kind: String) -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.name = kind.capitalize()
	particles.one_shot = true
	particles.emitting = false
	particles.local_coords = false
	particles.amount = AMOUNTS[kind]
	particles.explosiveness = 0.95
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3(0.0, 0.0, -1.0)
	var base := [0.1, 0.2, 1.0, 2.0, 0.1]
	var reach := 4.0
	var gravity := Vector3(0.0, -9.8, 0.0)
	match kind:
		"sparks":
			particles.lifetime = 0.45
			process.spread = 55.0
			base = [0.03, 0.06, 5.0, 14.0, 0.02]
			process.color_ramp = _fade_ramp(Color(1.0, 0.95, 0.7, 1.0), Color(1.0, 0.6, 0.2, 1.0), Color(0.8, 0.2, 0.05, 0.0))
			particles.draw_pass_1 = _mesh("streak")
			process.particle_flag_align_y = true
		"dirt":
			particles.lifetime = 1.1
			process.spread = 30.0
			base = [0.06, 0.16, 3.0, 7.0, 0.05]
			process.color_ramp = _fade_ramp(Color(0.35, 0.28, 0.2, 1.0), Color(0.4, 0.38, 0.22, 0.9), Color(0.42, 0.36, 0.26, 0.0))
			particles.draw_pass_1 = _mesh("chunk")
			process.angle_min = -180.0
			process.angle_max = 180.0
		"splinters":
			particles.lifetime = 1.2
			process.spread = 45.0
			base = [0.6, 1.2, 3.0, 8.0, 0.03]
			process.angular_velocity_min = -720.0
			process.angular_velocity_max = 720.0
			particles.draw_pass_1 = _mesh("splinter")
			process.particle_flag_rotate_y = true
		"splash":
			particles.lifetime = 1.1
			process.spread = 18.0
			base = [0.12, 0.3, 3.0, 7.0, 0.1]
			process.color_ramp = _fade_ramp(Color(0.95, 0.97, 1.0, 0.8), Color(0.85, 0.9, 0.95, 0.6), Color(0.85, 0.9, 0.95, 0.0))
			particles.draw_pass_1 = _mesh("soft_lit")
		"chips":
			particles.lifetime = 0.8
			process.spread = 40.0
			base = [0.05, 0.12, 2.0, 5.0, 0.03]
			process.color_ramp = _fade_ramp(Color(0.6, 0.6, 0.58, 0.9), Color(0.55, 0.55, 0.52, 0.6), Color(0.55, 0.55, 0.52, 0.0))
			particles.draw_pass_1 = _mesh("soft_lit")
		"puff":
			particles.lifetime = 1.4
			process.spread = 25.0
			gravity = Vector3(0.0, 0.4, 0.0)
			base = [0.12, 0.25, 1.0, 3.0, 0.02]
			process.damping_min = 2.0
			process.damping_max = 3.0
			process.scale_curve = _curve(0.5, 3.0)
			process.color_ramp = _fade_ramp(Color(0.8, 0.8, 0.8, 0.0), Color(0.75, 0.75, 0.74, 0.45), Color(0.7, 0.7, 0.7, 0.0))
			particles.draw_pass_1 = _mesh("soft_lit")
		"casings":
			particles.lifetime = 1.0
			particles.explosiveness = 1.0
			process.spread = 15.0
			base = [1.0, 1.0, 2.5, 4.0, 0.0]
			process.angular_velocity_min = -900.0
			process.angular_velocity_max = 900.0
			particles.draw_pass_1 = _mesh("casing")
			process.particle_flag_rotate_y = true
		"burst":
			particles.lifetime = 0.9
			process.direction = Vector3(0.0, 1.0, 0.0)
			process.spread = 180.0
			gravity = Vector3(0.0, 3.0, 0.0)
			base = [0.5, 0.9, 2.0, 6.0, 0.35]
			process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
			process.damping_min = 3.0
			process.damping_max = 5.0
			process.scale_curve = _curve(0.6, 1.6)
			process.color_ramp = _fade_ramp(Color(1.0, 0.95, 0.6, 1.0), Color(1.0, 0.5, 0.1, 0.9), Color(0.3, 0.08, 0.02, 0.0))
			particles.draw_pass_1 = _mesh("soft_glow")
			reach = 3.0
		"debris":
			particles.lifetime = 2.2
			process.direction = Vector3(0.0, 1.0, 0.0)
			process.spread = 70.0
			base = [0.04, 0.12, 4.0, 10.0, 0.2]
			process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
			process.angular_velocity_min = -540.0
			process.angular_velocity_max = 540.0
			particles.draw_pass_1 = _mesh("rock")
			process.particle_flag_rotate_y = true
			reach = 8.0
		"column":
			particles.lifetime = 9.0
			particles.explosiveness = 0.8
			process.direction = Vector3(0.0, 1.0, 0.0)
			process.spread = 12.0
			gravity = Vector3(0.0, 0.5, 0.0)
			base = [0.8, 1.4, 0.5, 1.4, 0.8]
			process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
			process.damping_min = 0.3
			process.damping_max = 0.6
			process.scale_curve = _curve(0.7, 3.0)
			process.color_ramp = _fade_ramp(Color(0.2, 0.18, 0.16, 0.0), Color(0.24, 0.22, 0.2, 0.85), Color(0.45, 0.44, 0.43, 0.0))
			particles.draw_pass_1 = _mesh("soft_lit")
			reach = 12.0
		"dust":
			particles.lifetime = 1.6
			process.spread = 35.0
			gravity = Vector3(0.0, 0.3, 0.0)
			base = [0.3, 0.6, 1.0, 2.5, 0.2]
			process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
			process.damping_min = 1.5
			process.damping_max = 2.5
			process.scale_curve = _curve(0.6, 2.5)
			process.color_ramp = _fade_ramp(Color(0.55, 0.48, 0.38, 0.0), Color(0.55, 0.48, 0.38, 0.4), Color(0.6, 0.55, 0.45, 0.0))
			particles.draw_pass_1 = _mesh("soft_lit")
		"spray":
			particles.lifetime = 0.9
			process.spread = 30.0
			base = [0.15, 0.35, 2.0, 5.0, 0.15]
			process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
			process.scale_curve = _curve(0.7, 2.0)
			process.color_ramp = _fade_ramp(Color(0.92, 0.95, 1.0, 0.0), Color(0.92, 0.95, 1.0, 0.45), Color(0.92, 0.95, 1.0, 0.0))
			particles.draw_pass_1 = _mesh("soft_lit")
		"wash":
			particles.lifetime = 1.4
			particles.explosiveness = 0.8
			process.direction = Vector3(1.0, 0.15, 0.0)
			process.spread = 180.0
			process.flatness = 0.9
			gravity = Vector3(0.0, 0.2, 0.0)
			base = [0.5, 1.0, 4.0, 8.0, 1.0]
			process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
			process.emission_ring_axis = Vector3.UP
			process.emission_ring_height = 0.1
			process.radial_velocity_min = 3.0
			process.radial_velocity_max = 6.0
			process.damping_min = 2.0
			process.damping_max = 3.0
			process.scale_curve = _curve(0.5, 2.5)
			process.color_ramp = _fade_ramp(Color(0.55, 0.48, 0.38, 0.0), Color(0.55, 0.48, 0.38, 0.45), Color(0.6, 0.55, 0.45, 0.0))
			particles.draw_pass_1 = _mesh("soft_lit")
			reach = 6.0
	process.gravity = gravity
	process.scale_min = base[0]
	process.scale_max = base[1]
	process.initial_velocity_min = base[2]
	process.initial_velocity_max = base[3]
	if process.emission_shape == ParticleProcessMaterial.EMISSION_SHAPE_SPHERE:
		process.emission_sphere_radius = base[4]
	particles.process_material = process
	particles.set_meta("base", base)
	particles.set_meta("reach", reach)
	return particles


static func _curve(start: float, end: float) -> CurveTexture:
	var growth := Curve.new()
	growth.max_value = maxf(start, end)
	growth.add_point(Vector2(0.0, start))
	growth.add_point(Vector2(1.0, end))
	var texture := CurveTexture.new()
	texture.curve = growth
	return texture


static func _fade_ramp(start: Color, middle: Color, end: Color) -> GradientTexture1D:
	var ramp := Gradient.new()
	ramp.set_color(0, start)
	ramp.add_point(0.15, middle)
	ramp.set_color(ramp.get_point_count() - 1, end)
	var texture := GradientTexture1D.new()
	texture.gradient = ramp
	return texture


## A soft round blob, white in the middle fading to nothing at the edge,
## for smoke, dust and spray (they were plain squares before Build 65).
static func round_texture() -> Texture2D:
	if _round_texture == null:
		var size := 64
		var image := Image.create(size, size, true, Image.FORMAT_RGBA8)
		var noise := FastNoiseLite.new()
		noise.seed = 11
		noise.frequency = 0.08
		for y in size:
			for x in size:
				var d := Vector2(x - size * 0.5 + 0.5, y - size * 0.5 + 0.5) / (size * 0.5)
				var r := d.length() * (1.0 + noise.get_noise_2d(x, y) * 0.3)
				var a := clampf(1.0 - r, 0.0, 1.0)
				image.set_pixel(x, y, Color(1.0, 1.0, 1.0, a * a * (3.0 - 2.0 * a)))
		image.generate_mipmaps()
		_round_texture = ImageTexture.create_from_image(image)
	return _round_texture


## A tyre mark: a dark streak with ragged edges, along its length.
static func _skid_picture() -> Texture2D:
	if _skid_texture == null:
		var image := Image.create(32, 64, true, Image.FORMAT_RGBA8)
		var noise := FastNoiseLite.new()
		noise.seed = 5
		noise.frequency = 0.2
		for y in 64:
			for x in 32:
				var across := absf((x + 0.5) / 16.0 - 1.0)
				var a := clampf((1.0 - across) * 3.0, 0.0, 1.0) * (0.55 + noise.get_noise_2d(x * 3.0, y) * 0.35)
				image.set_pixel(x, y, Color(0.04, 0.04, 0.04, clampf(a, 0.0, 0.8)))
		image.generate_mipmaps()
		_skid_texture = ImageTexture.create_from_image(image)
	return _skid_texture


## The meshes the effects draw with, made once and shared.
static func _mesh(kind: String) -> Mesh:
	if _meshes.has(kind):
		return _meshes[kind]
	var mesh: Mesh
	match kind:
		"soft_lit":
			var quad := QuadMesh.new()
			quad.size = Vector2.ONE
			quad.material = _smoke_look()
			mesh = quad
		"soft_glow":
			var quad := QuadMesh.new()
			quad.size = Vector2.ONE
			var look := StandardMaterial3D.new()
			look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			look.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			look.vertex_color_use_as_albedo = true
			look.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
			look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			look.set_meta("glow", true)
			_style_one(look)
			quad.material = look
			mesh = quad
		"streak":
			var quad := QuadMesh.new()
			quad.size = Vector2(0.4, 3.0)
			var look := StandardMaterial3D.new()
			look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			look.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			look.vertex_color_use_as_albedo = true
			look.albedo_color = Color(3.0, 3.0, 3.0)
			look.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
			look.billboard_keep_scale = true
			look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			quad.material = look
			mesh = quad
		"chunk", "rock":
			var box := BoxMesh.new()
			box.size = Vector3(1.0, 0.7, 0.9)
			var look := StandardMaterial3D.new()
			look.vertex_color_use_as_albedo = true
			look.albedo_color = Color(1.0, 1.0, 1.0) if kind == "chunk" else Color(0.34, 0.28, 0.22)
			look.roughness = 0.95
			box.material = look
			mesh = box
		"splinter":
			var box := BoxMesh.new()
			box.size = Vector3(0.02, 0.12, 0.02)
			var look := StandardMaterial3D.new()
			look.albedo_color = Color(0.72, 0.56, 0.36)
			look.roughness = 0.9
			box.material = look
			mesh = box
		"casing":
			var tube := CylinderMesh.new()
			tube.top_radius = 0.006
			tube.bottom_radius = 0.006
			tube.height = 0.05
			tube.radial_segments = 6
			tube.rings = 1
			var look := StandardMaterial3D.new()
			look.albedo_color = Color(0.85, 0.66, 0.3)
			look.metallic = 1.0
			look.roughness = 0.35
			tube.material = look
			mesh = tube
		"ring":
			var torus := TorusMesh.new()
			torus.inner_radius = 0.85
			torus.outer_radius = 1.0
			torus.rings = 32
			torus.ring_segments = 6
			var look := StandardMaterial3D.new()
			look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			look.albedo_color = Color(0.85, 0.82, 0.75, 0.45)
			look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			torus.material = look
			mesh = torus
		"burner":
			var cone := CylinderMesh.new()
			cone.height = 1.0
			cone.bottom_radius = 0.5
			cone.top_radius = 0.02
			cone.radial_segments = 16
			cone.rings = 1
			var look := StandardMaterial3D.new()
			look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			look.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			look.albedo_color = Color(1.4, 0.75, 0.5, 0.55)
			look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			cone.material = look
			mesh = cone
		"diamond":
			var ball := SphereMesh.new()
			ball.radius = 0.5
			ball.height = 1.0
			ball.radial_segments = 12
			ball.rings = 6
			var look := StandardMaterial3D.new()
			look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			look.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			look.albedo_color = Color(2.2, 1.9, 2.6, 0.8)
			look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			ball.material = look
			mesh = ball
	_meshes[kind] = mesh
	return mesh


## Smoke, dust and spray, lit by the sun. Medium and up fade softly where
## they meet the ground (no hard line); high also takes shadows.
static func _smoke_look() -> StandardMaterial3D:
	var look := StandardMaterial3D.new()
	look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	look.vertex_color_use_as_albedo = true
	look.albedo_texture = round_texture()
	look.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	look.roughness = 1.0
	look.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	look.set_meta("smoke", true)
	_style_one(look)
	return look


static func _style_one(look: StandardMaterial3D) -> void:
	# Low effects puts back exactly the look from before Build 65: plain
	# unlit squares, flames no brighter than white.
	look.albedo_texture = round_texture() if level > 0 else null
	# A particle billboard drops each particle's own size unless told to keep
	# it, so before this every puff was 1 m whatever its emitter asked for.
	# Low keeps that look.
	look.billboard_keep_scale = level > 0
	if look.has_meta("glow"):
		look.albedo_color = Color(2.5, 2.5, 2.5) if level > 0 else Color(1.0, 1.0, 1.0)   # brighter than white feeds the glow
		return
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED if level == 0 else BaseMaterial3D.SHADING_MODE_PER_PIXEL
	look.proximity_fade_enabled = level > 0
	look.proximity_fade_distance = 0.8
	look.disable_receive_shadows = level < 2


## The shared smoke looks follow the level.
static func _style_shared() -> void:
	for kind in _meshes:
		var mesh: Mesh = _meshes[kind]
		var look := (mesh as PrimitiveMesh).material as StandardMaterial3D
		if look != null and (look.has_meta("smoke") or look.has_meta("glow")):
			_style_one(look)


# --- Weather looks ---------------------------------------------------------------------

static func _make_splashes() -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.name = "RainSplashes"
	particles.amount = 300
	particles.lifetime = 0.35
	particles.local_coords = false
	particles.emitting = false
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(14.0, 0.02, 14.0)
	process.direction = Vector3(0.0, 1.0, 0.0)
	process.spread = 30.0
	process.initial_velocity_min = 0.6
	process.initial_velocity_max = 1.4
	process.gravity = Vector3(0.0, -9.8, 0.0)
	process.scale_min = 0.08
	process.scale_max = 0.16
	process.scale_curve = _curve(0.5, 1.4)
	process.color_ramp = _fade_ramp(Color(0.8, 0.85, 0.9, 0.35), Color(0.8, 0.85, 0.9, 0.25), Color(0.8, 0.85, 0.9, 0.0))
	particles.process_material = process
	particles.draw_pass_1 = _mesh("soft_lit")
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-16.0, -2.0, -16.0), Vector3(32.0, 4.0, 32.0))
	return particles


static func _make_ash() -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.name = "Ash"
	particles.amount = 900
	particles.lifetime = 9.0
	particles.local_coords = false
	particles.emitting = false
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(40.0, 4.0, 40.0)
	process.direction = Vector3(0.0, -1.0, 0.0)
	process.spread = 20.0
	process.initial_velocity_min = 1.0
	process.initial_velocity_max = 2.5
	process.gravity = Vector3(0.0, -0.6, 0.0)
	process.turbulence_enabled = true
	process.turbulence_noise_strength = 0.6
	process.scale_min = 0.04
	process.scale_max = 0.1
	process.color_ramp = _fade_ramp(Color(0.3, 0.3, 0.3, 0.0), Color(0.32, 0.31, 0.3, 0.85), Color(0.3, 0.3, 0.3, 0.0))
	particles.process_material = process
	particles.draw_pass_1 = _mesh("soft_lit")
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-60.0, -40.0, -60.0), Vector3(120.0, 60.0, 120.0))
	return particles


static func _make_screen_snow() -> GPUParticles2D:
	var particles := GPUParticles2D.new()
	particles.name = "Flakes"
	particles.amount = 60
	particles.lifetime = 0.9
	particles.emitting = false
	var process := ParticleProcessMaterial.new()
	process.particle_flag_disable_z = true
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(1000.0, 10.0, 1.0)
	process.direction = Vector3(0.3, 1.0, 0.0)
	process.spread = 10.0
	process.initial_velocity_min = 900.0
	process.initial_velocity_max = 1500.0
	process.gravity = Vector3.ZERO
	process.scale_min = 0.15
	process.scale_max = 0.45
	process.color_ramp = _fade_ramp(Color(1.0, 1.0, 1.0, 0.0), Color(1.0, 1.0, 1.0, 0.6), Color(1.0, 1.0, 1.0, 0.0))
	particles.process_material = process
	particles.texture = round_texture()
	return particles
