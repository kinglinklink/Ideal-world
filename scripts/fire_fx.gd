extends RefCounted
## Fire, smoke and fireballs for things that burn: shot-down blimps and
## knocked-out ground targets. The quads they draw with are made once and
## shared.

const Sound = preload("res://scripts/sound.gd")

static var _fire_mesh: QuadMesh = null
static var _smoke_mesh: QuadMesh = null


## Flames `size` m across, rising, with a flickering orange light.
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
