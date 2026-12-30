extends Node3D
## Build 96: the afterburner plume. A 3D flame out of a jet's nozzle and a
## glowing trail behind it, both coloured by how hard the afterburner runs:
## orange as it lights, red at half, purple flat out. Below the afterburner
## it is a short, faint heat glow that grows with the throttle.
##
## Only a look: nothing here touches the physics, and the thrust it shows is
## read from what the thrusters already made this tick (spawner.gd
## _draw_plumes, enemy_jets.gd). Its node's +Z points downstream, out of the
## nozzle, and its origin is the nozzle's exit; `diameter` is the nozzle's.
##
## How much is drawn follows the effects level (vfx.gd), and Ultra's extras:
##   Low     the flame and a short trail: two plain meshes, no light
##   Medium  the flame and a white-hot core with shock diamonds, a short trail
##   High    the same with a longer trail
##   Ultra   the longest trail and a light that throws the flame's colour on
##           the jet's tail and the ground under it
## The trail is a ribbon through where the nozzle was over the last moment
## (TRAIL_LIFE), so it stays one smooth streak at any speed and frame rate:
## behind a jet at 300 m/s on High it reaches about 100 m.

const Vfx = preload("res://scripts/vfx.gd")

const BURN_FROM := 0.8   # a lone engine past this share of its thrust is on its afterburner (as sound.gd and enemy_jets.gd)
const ORANGE := Color(1.0, 0.42, 0.06)
const RED := Color(1.0, 0.07, 0.04)
const PURPLE := Color(0.62, 0.12, 1.0)
const DRY := Color(1.0, 0.55, 0.22)      # the heat glow below the afterburner
const EASE := 8.0                         # 1/s: how fast the look follows the thrust
## Seconds of the nozzle's path the trail shows, per tier (Low, Medium,
## High, Ultra).
const TRAIL_LIFE := [0.15, 0.2, 0.35, 0.5]
const TRAIL_POINTS := 40   # at most, along it
const TRAIL_JUMP := 400.0  # m: a nozzle that moves further in one frame (a world shift, a teleport) starts its trail again

static var ultra := false   # Ultra's extras on (hud.gd, from the ultra_extras setting)
static var _material: ShaderMaterial = null
static var _trail_material: ShaderMaterial = null
static var _mesh: Mesh = null
static var made := 0          # plumes made so far: for the tests
static var _live := 0         # plumes in the tree; the shared looks go with the last

var diameter := 1.0
var start := 0.0   # m from the thruster's back face out to the nozzle's exit (spawner.gd _nozzle_exit)
var held := Vector2(-1.0, -1.0)   # tools/shots/plumes.gd: (dry, afterburner) to show whatever the thrust; below 0 off
var power := 0.0     # eased thrust share below the afterburner, 0 to 1
var burn := 0.0      # eased afterburner, 0 to 1
var _tier := -1
var _seed := 0.0
var _sheath: MeshInstance3D = null
var _core: MeshInstance3D = null
var _trail: MeshInstance3D = null
var _trail_mesh: ImmediateMesh = null
var _path: Array = []   # [world position, seconds ago], newest first
var _light: OmniLight3D = null


func _enter_tree() -> void:
	_live += 1


func _exit_tree() -> void:
	_live -= 1
	if _live <= 0:
		# Let the shared material and meshes go, so none are left at exit.
		_live = 0
		_material = null
		_trail_material = null
		_mesh = null


## The tier drawn now: 0 Low, 1 Medium, 2 High, 3 Ultra.
static func tier() -> int:
	return Vfx.level + (1 if ultra and Vfx.level == 2 else 0)


## The colour of the flame at an afterburner setting (0 to 1): orange, red
## at half, purple at full.
static func colour_at(amount: float) -> Color:
	var a := clampf(amount, 0.0, 1.0)
	if a < 0.5:
		return ORANGE.lerp(RED, a * 2.0)
	return RED.lerp(PURPLE, (a - 0.5) * 2.0)


## A plume for a nozzle `width` m across.
static func make(width: float) -> Node3D:
	var plume: Node3D = load("res://scripts/thrust_plume.gd").new()
	plume.name = "Plume"
	plume.set("diameter", maxf(width, 0.05))
	plume.set("_seed", randf() * 100.0)
	plume.visible = false
	made += 1
	return plume


static func _shared() -> void:
	if _material != null:
		return
	_material = ShaderMaterial.new()
	_material.shader = load("res://shaders/thrust_plume.gdshader")
	var tube := CylinderMesh.new()
	tube.top_radius = 0.5
	tube.bottom_radius = 0.5
	tube.height = 1.0
	tube.radial_segments = 20
	tube.rings = 12
	tube.cap_top = false
	tube.cap_bottom = false
	_mesh = tube
	_trail_material = ShaderMaterial.new()
	_trail_material.shader = load("res://shaders/thrust_trail.gdshader")


## Makes what this tier draws, and drops what it doesn't.
func _build(on_tier: int) -> void:
	_shared()
	_tier = on_tier
	for node in [_sheath, _core, _trail, _light]:
		if node != null and is_instance_valid(node):
			remove_child(node)   # so the new ones get the same names
			(node as Node).queue_free()
	_sheath = null
	_core = null
	_trail = null
	_light = null
	_sheath = _tube()
	if on_tier >= 1:
		_core = _tube()
	_trail_mesh = null
	if float(TRAIL_LIFE[on_tier]) > 0.0:
		var trail := MeshInstance3D.new()
		trail.name = "Trail"
		trail.top_level = true   # drawn in the world's own space, where the nozzle was
		_trail_mesh = ImmediateMesh.new()
		trail.mesh = _trail_mesh
		trail.material_override = _trail_material
		trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		trail.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		add_child(trail)
		trail.global_transform = Transform3D.IDENTITY
		_trail = trail
	if on_tier >= 3:
		var light := OmniLight3D.new()
		light.name = "Glow"
		light.shadow_enabled = false
		light.omni_range = diameter * 7.0
		light.light_energy = 0.0
		light.position = Vector3(0.0, 0.0, diameter * 1.2)
		add_child(light)
		_light = light


func _tube() -> MeshInstance3D:
	var tube := MeshInstance3D.new()
	tube.mesh = _mesh
	tube.material_override = _material
	tube.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tube.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(tube)
	return tube


## Lays a tube along +Z from the nozzle, `length` long and `width` across.
static func _lay(tube: MeshInstance3D, width: float, length: float) -> void:
	# The mesh runs along its own +Y with the nozzle end at -0.5: turn +Y onto +Z.
	tube.transform = Transform3D(Basis(Vector3.RIGHT, PI * 0.5) * Basis.from_scale(Vector3(width, length, width)),
			Vector3(0.0, 0.0, length * 0.5))


## Shows the plume for this frame. `dry`: the share (0 to 1) of the engine's
## dry thrust it makes now; `burner`: how hard its afterburner runs (0 to 1).
## `delta`: seconds since the last frame, for the easing.
func show_thrust(dry: float, burner: float, delta: float) -> void:
	if held.x >= 0.0:
		dry = held.x
		burner = held.y
	var ease := clampf(delta * EASE, 0.0, 1.0)
	power += (clampf(dry, 0.0, 1.0) - power) * ease
	burn += (clampf(burner, 0.0, 1.0) - burn) * clampf(delta * EASE * (1.0 if burner > burn else 1.6), 0.0, 1.0)
	if dry <= 0.0 and burner <= 0.0 and power < 0.03 and burn < 0.01:
		power = 0.0
		burn = 0.0
		visible = false
		_path.clear()
		return
	var on_tier := tier()
	if on_tier != _tier:
		_build(on_tier)
	visible = true
	var lit := smoothstep(0.0, 0.06, burn)   # how far the afterburner has lit
	# Dry: a glow about a nozzle long at full throttle. Lit: a flame out to
	# eight nozzles at full afterburner.
	var length := diameter * lerpf(0.4 + 1.2 * power, 2.8 + 5.4 * burn, lit)
	var colour: Color = DRY.lerp(colour_at(burn), lit)
	var bright := lerpf(0.35 * power, 1.8 + 2.4 * burn, lit)
	var core_share := lerpf(0.25, 0.85, lit)
	_lay(_sheath, diameter, length)
	_sheath.set_instance_shader_parameter("tint", Color(colour.r, colour.g, colour.b, bright))
	_sheath.set_instance_shader_parameter("shape", Vector4(0.72, 0.0, _seed, core_share if _core == null else 0.15))
	if _core != null:
		_core.visible = lit > 0.01
		_lay(_core, diameter * 0.55, length * 0.72)
		var hot: Color = colour.lerp(Color(1.0, 0.9, 0.85), 0.35)
		_core.set_instance_shader_parameter("tint", Color(hot.r, hot.g, hot.b, bright * 1.3 * lit))
		# Shock diamonds about a nozzle apart, more the harder it burns.
		_core.set_instance_shader_parameter("shape", Vector4(0.55, 3.0 + 3.0 * burn, _seed + 7.0, 0.9))
	if _trail != null:
		_trail.set_instance_shader_parameter("tint", Color(colour.r, colour.g, colour.b, (0.9 + 1.4 * burn) * lit))
		_draw_trail(delta, float(TRAIL_LIFE[_tier]) * (0.5 + 0.5 * burn), burn > 0.02)
	if _light != null:
		_light.light_color = colour
		_light.light_energy = 2.5 * burn * lit


## Adds where the nozzle is now to the trail's path, drops what is older
## than `life`, and lays the ribbon along it, facing the camera, widening and
## fading as it goes back.
func _draw_trail(delta: float, life: float, lit: bool) -> void:
	var here := global_position
	if not _path.is_empty() and (_path[0][0] as Vector3).distance_to(here) > TRAIL_JUMP:
		_path.clear()
	for point in _path:
		point[1] = float(point[1]) + delta
	if lit:
		_path.push_front([here, 0.0])
	while not _path.is_empty() and float(_path[-1][1]) > life:
		_path.pop_back()
	while _path.size() > TRAIL_POINTS:
		_path.remove_at(TRAIL_POINTS / 2)   # thin the middle, keep both ends
	_trail_mesh.clear_surfaces()
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	if _path.size() < 2 or camera == null or life <= 0.0:
		return
	var eye := camera.global_position
	_trail_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for n in _path.size():
		var at: Vector3 = _path[n][0]
		var age := clampf(float(_path[n][1]) / life, 0.0, 1.0)
		var along: Vector3 = (_path[maxi(n - 1, 0)][0] as Vector3) - (_path[mini(n + 1, _path.size() - 1)][0] as Vector3)
		if along.length_squared() < 1e-6:
			along = global_basis.z
		var side := along.cross(eye - at).normalized()
		if side.length_squared() < 0.5:
			side = global_basis.x
		var half := diameter * (0.35 + 0.8 * age)
		var fade := pow(1.0 - age, 1.6)
		_trail_mesh.surface_set_color(Color(1.0, 1.0, 1.0, fade))
		_trail_mesh.surface_set_uv(Vector2(0.0, age))
		_trail_mesh.surface_add_vertex(at - side * half)
		_trail_mesh.surface_set_color(Color(1.0, 1.0, 1.0, fade))
		_trail_mesh.surface_set_uv(Vector2(1.0, age))
		_trail_mesh.surface_add_vertex(at + side * half)
	_trail_mesh.surface_end()
