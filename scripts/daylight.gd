extends Node3D
## Day and night. A whole day lasts CYCLE seconds of play: ten minutes of
## daylight from sunrise to sunset, then ten minutes of night under the moon
## and stars. The sun rises in the east, crosses the southern sky (at most 60°
## up, about right for a Montana summer) and sets in the west; the moon
## follows the opposite path.
##
## This node owns the sky, the sun, the moon and the haze. It also turns on
## everything in the "night_lights" group (runway lights) after dusk.
##
## Settings can hold it at day or at night, and jump to a time.
##
## The haze (Build 57). Far things fade into the colour of the sky behind
## them, the way air does, but only in the distance: near and middle ground
## stays clear, and the higher you climb the clearer the air below you looks.
## The fade is always complete by the edge of the world and by the camera's
## far plane, so the wall and the end of the land never show against the sky. Weather, ash and caves still
## close it in. Settings > Display > Atmosphere picks how much more is drawn:
## Low the haze alone, Medium adds the sky's scattering (a bright halo round
## the sun, the horizon dropping and the sky deepening to dark blue as you
## climb), High adds volumetric haze near the ground that the sun shines
## through in shafts (the only one of the three that costs the graphics card
## anything more).

const SKY_SHADER = preload("res://shaders/sky.gdshader")
const Weather = preload("res://scripts/weather.gd")
const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const MIST_DEPTH := 60.0         # m above the lake that morning mist fills
const MIST_DENSITY := 0.004      # how thick it is at its thickest

const CYCLE := 1200.0            # seconds in a whole day and night
const START := 0.08              # where in the day a new game starts: 08:00
const MAX_SUN_HEIGHT := 60.0     # degrees above the southern horizon at noon
const FIXED_DAY := 0.2           # the time held by "Always day": 10:48
const FIXED_NIGHT := 0.75        # the time held by "Always night": midnight
const SKY_EVERY := 0.5           # seconds between updates of the sky's colours
const MOON_MONTH := 8.0          # game days from one full moon to the next

const DAY_TOP := Color(0.17, 0.42, 0.87)
const DAY_HORIZON := Color(0.64, 0.79, 0.94)
const DAY_GROUND := Color(0.30, 0.42, 0.30)
const DUSK_TOP := Color(0.24, 0.32, 0.62)
const DUSK_HORIZON := Color(0.96, 0.62, 0.38)
const NIGHT_TOP := Color(0.010, 0.016, 0.045)
const NIGHT_HORIZON := Color(0.04, 0.06, 0.12)
const NIGHT_GROUND := Color(0.02, 0.03, 0.03)
const DAY_AMBIENT := Color(0.62, 0.70, 0.82)
const NIGHT_AMBIENT := Color(0.10, 0.12, 0.21)
const DAY_FOG := Color(0.70, 0.80, 0.90)
const DUSK_FOG := Color(0.85, 0.62, 0.48)
const NIGHT_FOG := Color(0.03, 0.04, 0.08)
const ATMOSPHERES := ["low", "medium", "high"]
## How far you can see in clear air, in metres, at the ground and high up:
## by this distance the land has faded fully into the sky.
const CLEAR_REACH := 70000.0
const CLEAR_REACH_HIGH := 140000.0
const HIGH_AIR := 9000.0         # metres above the valley where the air is at its clearest
## The shape of the fade: above 1 the near and middle distance stay clear
## and the haze builds late; the air is clearer still high up.
const HAZE_CURVE := 1.5
const HAZE_CURVE_HIGH := 2.4
const VOLUMETRIC_REACH := 1500.0 # metres of volumetric haze drawn round you on High

var mode := "cycle"              # "cycle", "day" or "night"
var day_fraction := START        # 0 sunrise, 0.25 noon, 0.5 sunset, 0.75 midnight

var environment: Environment
var _sky_material: ShaderMaterial
var _sun: DirectionalLight3D
var _moon: DirectionalLight3D
var _sky_timer := 0.0
var _lights_on := false
var _cloud_shift := Vector2.ZERO
var _last_flash := 0.0
## Set by disasters.gd while a volcano erupts: [direction toward the ash in
## the world, how thick it is here, 0 to 1].
var ash_direction := Vector3.ZERO
var ash_amount := 0.0
## Set by caves.gd: 1 deep in a cave, where no daylight reaches.
var underground := 0.0
var atmosphere := "medium"       # Settings > Display > Atmosphere: "low", "medium" or "high"
var _reach := CLEAR_REACH         # metres; where the haze is complete now
var _volume: FogVolume = null     # the ground haze on High
var _volume_material: FogMaterial = null
var _sky_height := 0.0            # the camera's height the sky was last drawn for


func _ready() -> void:
	add_to_group("daylight")
	_sky_material = ShaderMaterial.new()
	_sky_material.shader = SKY_SHADER
	var sky := Sky.new()
	sky.sky_material = _sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_64

	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	# Ambient light from the sky itself, mixed with a colour: shaded sides
	# facing the sky are blue-lit, those facing the ground darker and warmer,
	# rather than all one flat grey.
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_sky_contribution = 0.65
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.tonemap_exposure = 1.0
	environment.tonemap_white = 6.0
	# Haze, so the far mountains fade into the sky, glowing toward the sun;
	# and mist that lies low over the lake on cool mornings (_apply_mist).
	# Depth haze: none near, complete at _reach (see _apply_haze), in the
	# colour of the sky behind each thing.
	environment.fog_enabled = true
	environment.fog_mode = Environment.FOG_MODE_DEPTH
	environment.fog_density = 1.0
	environment.fog_depth_begin = 0.0
	environment.fog_depth_end = CLEAR_REACH
	environment.fog_depth_curve = HAZE_CURVE
	environment.fog_sky_affect = 0.0
	environment.fog_aerial_perspective = 0.85
	environment.fog_sun_scatter = 0.3
	environment.fog_height_density = 0.0
	# Volumetric haze, for High: thin, lit by the sun and lamps, so light
	# comes through gaps in shafts. Only as deep as VOLUMETRIC_REACH.
	environment.volumetric_fog_enabled = false
	environment.volumetric_fog_density = 0.0
	environment.volumetric_fog_albedo = Color(0.9, 0.93, 1.0)
	environment.volumetric_fog_anisotropy = 0.4
	environment.volumetric_fog_length = VOLUMETRIC_REACH
	environment.volumetric_fog_detail_spread = 2.0
	environment.volumetric_fog_ambient_inject = 0.3
	environment.volumetric_fog_sky_affect = 0.0
	environment.volumetric_fog_temporal_reprojection_enabled = true
	# Soft contact shadows where things meet (with the Shadows setting), and
	# a little glow round the sun, lamps and lava.
	environment.ssao_enabled = true
	environment.ssao_radius = 1.5
	environment.ssao_intensity = 1.6
	environment.ssao_light_affect = 0.15
	environment.glow_enabled = true
	environment.glow_intensity = 0.35
	environment.glow_bloom = 0.03
	environment.glow_hdr_threshold = 1.2

	var world_environment := WorldEnvironment.new()
	world_environment.name = "WorldEnvironment"
	world_environment.environment = environment
	add_child(world_environment)

	_sun = DirectionalLight3D.new()
	_sun.name = "Sun"
	_sun.shadow_enabled = true
	_sun.directional_shadow_max_distance = 250.0
	# Two shadow cascades rather than four: over 250 m they look the same,
	# and every part of a big build is drawn into each cascade it is in, so
	# this halves that work.
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	_sun.directional_shadow_split_1 = 0.2   # the sharp one out to 50 m: a big plane seen from behind
	add_child(_sun)

	_moon = DirectionalLight3D.new()
	_moon.name = "Moon"
	_moon.light_color = Color(0.62, 0.72, 1.0)
	_moon.shadow_enabled = false
	add_child(_moon)
	_apply(true)


## Settings > Display > Atmosphere: "low", "medium" or "high" (see the top
## of this file). Takes effect at once.
func set_atmosphere(level: String) -> void:
	atmosphere = level if ATMOSPHERES.has(level) else "medium"
	var volumetric := atmosphere == "high"
	environment.volumetric_fog_enabled = volumetric
	_sun.light_volumetric_fog_energy = 0.6
	if volumetric and _volume == null:
		# A box of thin haze that travels with you, thickest low down and
		# thinning out a few hundred metres up (FogMaterial.height_falloff).
		_volume_material = FogMaterial.new()
		_volume_material.density = 0.0
		_volume_material.albedo = Color(0.92, 0.94, 1.0)
		_volume_material.height_falloff = 0.004
		_volume_material.edge_fade = 0.3
		_volume = FogVolume.new()
		_volume.name = "GroundHaze"
		_volume.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
		_volume.size = Vector3(VOLUMETRIC_REACH * 2.0, 800.0, VOLUMETRIC_REACH * 2.0)
		_volume.material = _volume_material
		add_child(_volume)
	if _volume != null:
		_volume.visible = volumetric
	_sky_material.set_shader_parameter("detail", 0.0 if atmosphere == "low" else 1.0)
	_apply(true)


func set_shadows(on: bool) -> void:
	_sun.shadow_enabled = on


var _ssao := true


## Ambient occlusion (the soft shading in corners). Since Build 56 it is
## its own setting, with or without shadows.
func set_ssao(on: bool) -> void:
	_ssao = on
	environment.ssao_enabled = on


## How far out the sun's shadows reach, in metres (250 by default). Past
## 300 m it uses four cascades so the near ones stay sharp.
func set_shadow_distance(metres: float) -> void:
	_sun.directional_shadow_max_distance = clampf(metres, 50.0, 1000.0)
	if metres > 300.0:
		_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		_sun.directional_shadow_split_1 = 0.06
		_sun.directional_shadow_split_2 = 0.18
		_sun.directional_shadow_split_3 = 0.45
	else:
		_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		_sun.directional_shadow_split_1 = 0.2


## "Sharpest shadows and haze" (Settings > Display > Lighting; the
## ultra_extras setting), for a strong graphics card: the sharpest sun
## shadows (an 8K shadow map, softest filtering, soft edges like the real
## sun's), full-size ambient occlusion at its best quality, and finer
## volumetric haze. Until Build 60 this also turned on SSIL and SSR; those
## are now set_gi and set_reflections. Only the GPU's work changes; off puts
## every one of them back to how the project starts.
var _extras := false
var _project_defaults := {}


## A rendering setting as the project starts (Godot's own default when a
## Godot version doesn't list it), read once.
func _project_default(key: String) -> Variant:
	if _project_defaults.is_empty():
		var defaults := {"rendering/environment/ssao/quality": 2, "rendering/environment/ssao/half_size": true,
				"rendering/environment/ssao/adaptive_target": 0.5, "rendering/environment/ssao/blur_passes": 2,
				"rendering/environment/ssao/fadeout_from": 50.0, "rendering/environment/ssao/fadeout_to": 300.0,
				"rendering/environment/ssil/quality": 2, "rendering/environment/ssil/half_size": true,
				"rendering/environment/ssil/adaptive_target": 0.5, "rendering/environment/ssil/blur_passes": 4,
				"rendering/environment/ssil/fadeout_from": 50.0, "rendering/environment/ssil/fadeout_to": 300.0,
				"rendering/environment/screen_space_reflection/half_size": true,
				"rendering/lights_and_shadows/directional_shadow/size": 4096,
				"rendering/lights_and_shadows/directional_shadow/16_bits": true,
				"rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality": 2,
				"rendering/environment/volumetric_fog/volume_size": 64, "rendering/environment/volumetric_fog/volume_depth": 64}
		for name in defaults:
			var value: Variant = ProjectSettings.get_setting(name, defaults[name])
			_project_defaults[name] = value if value != null else defaults[name]
	return _project_defaults[key]


func set_extras(on: bool) -> void:
	_extras = on
	var ssao_quality: int = RenderingServer.ENV_SSAO_QUALITY_ULTRA if on else int(_project_default("rendering/environment/ssao/quality"))
	RenderingServer.environment_set_ssao_quality(ssao_quality, false if on else bool(_project_default("rendering/environment/ssao/half_size")),
			float(_project_default("rendering/environment/ssao/adaptive_target")), int(_project_default("rendering/environment/ssao/blur_passes")),
			float(_project_default("rendering/environment/ssao/fadeout_from")), float(_project_default("rendering/environment/ssao/fadeout_to")))
	RenderingServer.directional_shadow_atlas_set_size(8192 if on else int(_project_default("rendering/lights_and_shadows/directional_shadow/size")),
			bool(_project_default("rendering/lights_and_shadows/directional_shadow/16_bits")))
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_ULTRA if on
			else int(_project_default("rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality")))
	RenderingServer.environment_set_volumetric_fog_volume_size(256 if on else int(_project_default("rendering/environment/volumetric_fog/volume_size")),
			256 if on else int(_project_default("rendering/environment/volumetric_fog/volume_depth")))
	_sun.light_angular_distance = 0.5 if on else 0.0   # soft shadow edges, like the real sun's


var gi_mode := "off"


## Bounce light (Settings > Display > Lighting; the gi setting): "off",
## "ssil" (light bouncing off the ground and walls into shade, worked out
## from what is on screen; the old Ultra extras), or "sdfgi_half" / "sdfgi".
## Until SDFGI is built (the next graphics build), the two SDFGI choices
## draw SSIL, so every choice but off lights the shade.
func set_gi(mode: String) -> void:
	gi_mode = mode
	var on := mode != "off"
	RenderingServer.environment_set_ssil_quality(RenderingServer.ENV_SSIL_QUALITY_HIGH if on else int(_project_default("rendering/environment/ssil/quality")),
			bool(_project_default("rendering/environment/ssil/half_size")), float(_project_default("rendering/environment/ssil/adaptive_target")),
			int(_project_default("rendering/environment/ssil/blur_passes")), float(_project_default("rendering/environment/ssil/fadeout_from")),
			float(_project_default("rendering/environment/ssil/fadeout_to")))
	environment.ssil_enabled = on
	environment.ssil_radius = 6.0
	environment.ssil_intensity = 0.8


var reflections_mode := "off"


## Reflections (Settings > Display > Lighting; the reflections setting):
## "off", "probes" (reflection probes only; there are none yet, so the same
## as off), "ssr_half" or "ssr": reflections of the sky and the world in
## water and shiny metal, worked out from the screen at half or full size.
## Full size is what the old Ultra extras drew.
func set_reflections(mode: String) -> void:
	reflections_mode = mode
	var on := mode == "ssr" or mode == "ssr_half"
	RenderingServer.environment_set_ssr_half_size(mode == "ssr_half" if on
			else bool(_project_default("rendering/environment/screen_space_reflection/half_size")))
	environment.ssr_enabled = on
	environment.ssr_max_steps = 96
	environment.ssr_fade_in = 0.15
	environment.ssr_fade_out = 2.0
	environment.ssr_depth_tolerance = 0.3


## How bright light is fitted to the screen (the tonemap setting): "filmic",
## as the game always has, or "agx", which keeps bright painted colours from
## washing out at noon. AgX's tuning comes with the lighting build.
func set_tonemap(mode: String) -> void:
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX if mode == "agx" else Environment.TONE_MAPPER_FILMIC
	environment.tonemap_white = 6.0


## The bright glow round the sun, lights and flames.
func set_glow(on: bool) -> void:
	environment.glow_enabled = on


func set_mode(new_mode: String) -> void:
	mode = new_mode if ["cycle", "day", "night"].has(new_mode) else "cycle"
	if mode == "day":
		day_fraction = FIXED_DAY
	elif mode == "night":
		day_fraction = FIXED_NIGHT
	_apply(true)


## Jumps to a time of day: 0 sunrise, 0.25 noon, 0.5 sunset, 0.75 midnight.
func set_time(fraction: float) -> void:
	day_fraction = fposmod(fraction, 1.0)
	_apply(true)


## The time as a 24-hour clock, sunrise at 06:00.
func clock_text() -> String:
	var hours := fposmod(6.0 + day_fraction * 24.0, 24.0)
	return "%02d:%02d" % [int(hours), int(fposmod(hours * 60.0, 60.0))]


## 0 in daylight, 1 at full night, between at dusk and dawn.
func night_amount() -> float:
	return 1.0 - smoothstep(-0.16, 0.02, _sun_direction().y)


func is_night() -> bool:
	return _sun_direction().y < -0.02


func _process(delta: float) -> void:
	if mode == "cycle":
		day_fraction = fposmod(day_fraction + delta / CYCLE, 1.0)
	var weather: Node = Weather.instance
	if weather != null:
		var blowing: Vector3 = Weather.wind_at(Vector3(0.0, 300.0, 0.0))
		_cloud_shift += Vector2(blowing.x, blowing.z) * delta * 0.00025
		if absf(float(weather.flash) - _last_flash) > 0.002:
			_last_flash = float(weather.flash)
			_sky_material.set_shader_parameter("flash", _last_flash)
	_sky_timer -= delta
	_apply(_sky_timer <= 0.0)
	_apply_haze()


## Where the haze is complete, and how late it builds, from where the camera
## is: farther and later high up, where you look down through thin air;
## always by the edge of the world; much nearer in fog, rain, snow and ash.
## Changes each frame, since a jet climbs fast. Costs nothing to draw: it
## only moves the fog's numbers.
func _apply_haze() -> void:
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	var eye := Origin.to_map(camera.global_position) if camera != null else Vector3.ZERO
	var height := maxf(eye.y - MapInfo.LAKE_Y, 0.0)
	var high := smoothstep(0.0, HIGH_AIR, height)
	var reach := lerpf(CLEAR_REACH, CLEAR_REACH_HIGH, high)
	# The nearest edge of the world, across the ground and down to it.
	var edge := MapInfo.EDGE
	var across := maxf(minf(minf(eye.x - edge.x, edge.z - eye.x), minf(eye.z - edge.y, edge.w - eye.z)), 0.0)
	reach = minf(reach, maxf(sqrt(across * across + height * height), 6000.0))
	# And by the camera's far plane, so the land never ends in a line short
	# of the sky.
	if camera != null:
		reach = minf(reach, camera.far * 0.97)
	var weather: Node = Weather.instance
	var haze := 0.0
	var rain := 0.0
	if weather != null:
		haze = float(weather.haze)
		rain = float(weather.precipitation)
	var thick := 1.0 + 80.0 * haze * haze + 3.0 * rain + 40.0 * ash_amount + 30.0 * underground
	_reach = reach / thick
	environment.fog_depth_end = _reach
	# In weather the haze starts close by, like real fog, not late.
	var closing := clampf(haze * 1.5 + rain + ash_amount * 2.0 + underground, 0.0, 1.0)
	environment.fog_depth_curve = lerpf(lerpf(HAZE_CURVE, HAZE_CURVE_HIGH, high), 0.7, closing)
	# Real fog is grey all round, not the blue of the sky behind it, and
	# hides the sky overhead too.
	environment.fog_aerial_perspective = lerpf(0.85, 0.15, closing)
	environment.fog_sky_affect = clampf(haze * 0.8 + ash_amount, 0.0, 1.0) * (1.0 - underground)
	if absf(height - _sky_height) > 40.0:
		_sky_height = height
		_sky_material.set_shader_parameter("altitude", height)
	if _volume != null and _volume.visible and camera != null:
		# The haze box follows you, its floor at the valley; nothing to
		# shine through once you're far above it.
		var floor_y := Origin.to_world(Vector3(0.0, MapInfo.LAKE_Y - 100.0, 0.0)).y
		_volume.global_position = Vector3(camera.global_position.x, floor_y + 400.0, camera.global_position.z)
		_volume_material.density = (0.00025 + 0.004 * haze + 0.0015 * rain) * (1.0 - underground)


## Metres to where the haze is complete now (for tests).
func haze_reach() -> float:
	return _reach


## Toward the sun, as a direction in the world: east at sunrise, south and
## high at noon, west at sunset, below the horizon at night.
func _sun_direction() -> Vector3:
	var angle := day_fraction * TAU
	var tilt := deg_to_rad(MAX_SUN_HEIGHT)
	return Vector3(cos(angle), sin(angle) * sin(tilt), sin(angle) * cos(tilt)).normalized()


func _apply(colours_too: bool) -> void:
	var toward_sun := _sun_direction()
	var height := toward_sun.y
	var day := smoothstep(-0.10, 0.15, height)          # 1 in full day
	var night := 1.0 - smoothstep(-0.16, 0.02, height)  # 1 in full night
	var dusk := (1.0 - smoothstep(0.0, 0.32, absf(height))) * (1.0 - night)   # 1 at sunrise and sunset

	# The sun shines while it is up; the moon at night. Each points along -Z.
	_sun.visible = height > -0.06
	if _sun.visible:
		_sun.basis = Basis.looking_at(-toward_sun, Vector3.UP if absf(height) < 0.99 else Vector3.FORWARD)
		_sun.light_energy = 1.2 * smoothstep(-0.04, 0.22, height) * _shade()
		_sun.light_color = Color(1.0, 0.68, 0.42).lerp(Color(1.0, 0.98, 0.95), smoothstep(0.02, 0.35, height))
	var toward_moon := -toward_sun
	_moon.visible = night > 0.01
	if _moon.visible:
		_moon.basis = Basis.looking_at(-toward_moon, Vector3.UP if absf(toward_moon.y) < 0.99 else Vector3.FORWARD)
		_moon.light_energy = 0.14 * night * _shade() * (0.25 + 0.75 * moon_lit())

	var lights := night > 0.3
	if lights != _lights_on:
		_lights_on = lights
		for node in get_tree().get_nodes_in_group("night_lights"):
			(node as Node3D).visible = lights

	if not colours_too:
		return
	_sky_timer = SKY_EVERY
	var top := NIGHT_TOP.lerp(DAY_TOP, day).lerp(DUSK_TOP, dusk * 0.6)
	var horizon := NIGHT_HORIZON.lerp(DAY_HORIZON, day).lerp(DUSK_HORIZON, dusk * 0.8)
	var ground := NIGHT_GROUND.lerp(DAY_GROUND, day)
	_sky_material.set_shader_parameter("top_color", Vector3(top.r, top.g, top.b))
	_sky_material.set_shader_parameter("horizon_color", Vector3(horizon.r, horizon.g, horizon.b))
	_sky_material.set_shader_parameter("ground_color", Vector3(ground.r, ground.g, ground.b))
	_sky_material.set_shader_parameter("sun_direction", toward_sun)
	_sky_material.set_shader_parameter("moon_direction", toward_moon)
	_sky_material.set_shader_parameter("moon_phase", moon_phase())
	_sky_material.set_shader_parameter("night", night)
	environment.ambient_light_color = NIGHT_AMBIENT.lerp(DAY_AMBIENT, day)
	environment.ambient_light_energy = 1.0
	# The haze takes the colour of the sky at the horizon, so far land melts
	# into the sky with no seam.
	environment.fog_light_color = horizon.lerp(NIGHT_FOG.lerp(DAY_FOG, day).lerp(DUSK_FOG, dusk * 0.5), 0.25)
	_apply_weather(day)


## How thick the morning mist is, 0 to 1: it forms over the lake before
## dawn, is thickest at sunrise and burns off by mid-morning; it is thickest
## in spring and autumn, after rain, and thin in high summer.
func mist_amount(rain: float = 0.0) -> float:
	var weather: Node = Weather.instance
	var cool := 0.5
	if weather != null:
		cool = clampf(0.3 + float(weather.autumn) * 0.6 + float(weather.spring) * 0.4 + float(weather.cold) * 0.25, 0.1, 1.0)
	# day_fraction: 0 sunrise, 0.25 noon, 0.75 midnight.
	var morning := 0.0
	if day_fraction > 0.85:
		morning = smoothstep(0.85, 1.0, day_fraction)
	elif day_fraction < 0.14:
		morning = 1.0 - smoothstep(0.03, 0.14, day_fraction)
	return clampf(morning * cool + rain * 0.3, 0.0, 1.0)


## Low mist over the lake: fog that thickens below MIST_DEPTH above the
## water, lit the colour of the morning light.
func _apply_mist(day: float, rain: float) -> void:
	var amount := mist_amount(rain) * (1.0 - underground)
	environment.fog_height = Origin.to_world(Vector3(0.0, MapInfo.LAKE_Y + MIST_DEPTH, 0.0)).y
	environment.fog_height_density = MIST_DENSITY * amount
	if amount > 0.0:
		environment.fog_light_color = environment.fog_light_color.lerp(Color(0.86, 0.86, 0.88).lerp(DUSK_FOG, 0.3) * maxf(day, 0.25), amount * 0.6)


## Where the moon is in its month: 0 new, 0.5 full. A full moon on the first
## night of a new game.
func moon_phase() -> float:
	var weather: Node = Weather.instance
	var days := float(weather.day) if weather != null else 0.0
	return fposmod(0.5 + (days + day_fraction) / MOON_MONTH, 1.0)


## How much of the moon's face is lit, 0 to 1.
func moon_lit() -> float:
	return 0.5 - 0.5 * cos(moon_phase() * TAU)


## How much the weather (cloud, ash) and being underground cut the light.
func _shade() -> float:
	var weather: Node = Weather.instance
	var dark := 0.0
	if weather != null:
		dark = float(weather.darkness)
	return (1.0 - dark * 0.75) * (1.0 - ash_amount * 0.7) * (1.0 - underground)


func _apply_weather(day: float) -> void:
	var weather: Node = Weather.instance
	var cover := 0.1
	var dark := 0.0
	var haze := 0.0
	var rain := 0.0
	if weather != null:
		cover = weather.cloud
		dark = weather.darkness
		haze = weather.haze
		rain = weather.precipitation
	_sky_material.set_shader_parameter("cloud_cover", cover)
	_sky_material.set_shader_parameter("overcast", clampf(dark + ash_amount * 0.5, 0.0, 1.0))
	_sky_material.set_shader_parameter("cloud_shift", _cloud_shift)
	_sky_material.set_shader_parameter("ash", ash_direction * ash_amount)
	environment.ambient_light_energy = (1.0 - dark * 0.45) * (1.0 - ash_amount * 0.5) * (1.0 - underground * 0.85)
	_apply_mist(day, rain)
	var grey := Color(0.5, 0.53, 0.57).lerp(NIGHT_FOG, 1.0 - day)
	environment.fog_light_color = environment.fog_light_color.lerp(grey, clampf(dark + haze * 0.6, 0.0, 1.0))
	if ash_amount > 0.0:
		environment.fog_light_color = environment.fog_light_color.lerp(Color(0.22, 0.18, 0.15), ash_amount)
