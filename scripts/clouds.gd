extends Node
## Volumetric clouds (Build 61, the clouds setting). The sky shader
## (sky.gdshader) ray-marches a layer of cloud a few kilometres up through 3D
## noise, at a quarter of the screen's resolution, so the clouds have depth,
## light and shade, and you can fly up through them and over them. This
## node drives it from the weather, every frame:
##
## - cover: the weather's cloud cover becomes the clouds' coverage, its wind
##   their drift, and storms build them tall and dark;
## - shadows: the ground and parts darken under a cloud (the cloud_* shader
##   globals, clouds.gdshaderinc), along the sun;
## - inside a cloud: the haze closes right in (daylight.gd reads `inside`).
##
##   "volumetric_low"  fewer steps through the cloud (High)
##   "volumetric"      more (Ultra)
## Flat clouds are the sky's own drifting 2D clouds, as before.
##
## The sky only shows where nothing else is drawn, so a second pass
## (clouds_over.gdshader, a quad over the whole screen) marches the same
## clouds between the camera and the land: from above the layer you see the
## clouds lying over the ground, and a cloud in front of a far mountain
## hides it. That pass skips every pixel whose ray never reaches the layer,
## so on the ground under a clear patch it costs next to nothing.

const Weather = preload("res://scripts/weather.gd")
const OVER_SHADER = preload("res://shaders/clouds_over.gdshader")
const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")

## Heights are metres above the lake (881 m above sea level).
const FLOOR := 1300.0            # the cloud base, about 2.2 km above sea level
const CEILING := 3600.0          # the tops of fair-weather cumulus
const STORM_CEILING := 9000.0    # a thunderstorm's tower
const STEPS_LOW := 24.0
const STEPS_HIGH := 44.0
const EXTINCTION := 0.0022       # light lost per metre of full-density cloud
const SHADOW := 0.4              # how much a cloud's shadow darkens at noon

var level := "flat"
var daylight: Node = null        # daylight.gd
var sky_material: ShaderMaterial = null
var inside := 0.0                # 0 out of cloud, 1 deep in one (for the haze)
var _drift := Vector2.ZERO       # metres the wind has carried the clouds
var _coverage := 0.3
var _over: MeshInstance3D = null     # the clouds-over-the-land pass
var _over_material: ShaderMaterial = null


## Sets the quality, or "flat" to stop drawing them.
func set_level(new_level: String) -> void:
	level = new_level
	var on := level == "volumetric" or level == "volumetric_low"
	if sky_material != null:
		sky_material.set_shader_parameter("cloud_steps", (STEPS_HIGH if level == "volumetric" else STEPS_LOW) if on else 0.0)
		sky_material.set_shader_parameter("flat_clouds", 0.0 if on else 1.0)
	if on and _over == null:
		_make_over()
	if _over != null:
		_over.visible = on
		_over_material.set_shader_parameter("steps", int(STEPS_HIGH if level == "volumetric" else STEPS_LOW))
	if not on:
		RenderingServer.global_shader_parameter_set("cloud_shadow", 0.0)
		inside = 0.0
	set_process(on)
	if on:
		_process(0.0)


func _process(delta: float) -> void:
	if sky_material == null:
		return
	var weather: Node = Weather.instance
	var cover := 0.1
	var dark := 0.0
	var storm := 0.0
	if weather != null:
		cover = float(weather.cloud)
		dark = float(weather.darkness)
		storm = 1.0 if ["storm", "hurricane"].has(str(weather.kind)) else 0.0
		var blowing: Vector3 = Weather.wind_at(Origin.to_world(Vector3(0.0, MapInfo.LAKE_Y + FLOOR, 0.0)))
		_drift += Vector2(blowing.x, blowing.z) * delta
	# Clear skies still have a few small clouds; overcast is a full deck.
	_coverage = lerpf(0.2, 0.74, pow(clampf(cover, 0.0, 1.0), 1.3))
	var ceiling := lerpf(CEILING, STORM_CEILING, maxf(storm, dark * 0.6))
	var sun := Vector3.UP
	var night := 0.0
	var sun_light := Color(1.0, 0.97, 0.92)
	if daylight != null:
		sun = daylight.call("_sun_direction")
		night = float(daylight.call("night_amount"))
		var light := daylight.get_node_or_null("Sun") as DirectionalLight3D
		if light != null and light.visible:
			sun_light = light.light_color * light.light_energy
		else:
			sun_light = Color(0.05, 0.06, 0.09)
	sun_light = sun_light * (1.0 - dark * 0.6)
	sky_material.set_shader_parameter("cloud_floor", FLOOR)
	sky_material.set_shader_parameter("cloud_ceiling", ceiling)
	sky_material.set_shader_parameter("cloud_coverage", _coverage)
	sky_material.set_shader_parameter("cloud_extinction", EXTINCTION * lerpf(1.0, 1.8, dark))
	sky_material.set_shader_parameter("cloud_drift", _drift)
	sky_material.set_shader_parameter("origin_xz", Vector2(Origin.offset.x, Origin.offset.z))
	sky_material.set_shader_parameter("lake_y", MapInfo.LAKE_Y)
	sky_material.set_shader_parameter("sun_light", Vector3(sun_light.r, sun_light.g, sun_light.b))
	if _over_material != null:
		_over_material.set_shader_parameter("extinction", EXTINCTION * lerpf(1.0, 1.8, dark))
		_over_material.set_shader_parameter("sun_light", Vector3(sun_light.r, sun_light.g, sun_light.b))
		var top := _vec3(sky_material.get_shader_parameter("top_color"), Vector3(0.22, 0.47, 0.88))
		var horizon := _vec3(sky_material.get_shader_parameter("horizon_color"), Vector3(0.68, 0.82, 0.95))
		var overcast := float(sky_material.get_shader_parameter("overcast")) if sky_material.get_shader_parameter("overcast") != null else 0.0
		_over_material.set_shader_parameter("ambient", horizon.lerp(top, 0.5) * (1.0 - overcast * 0.5))
		_over_material.set_shader_parameter("haze", horizon)
	# The shadows on the ground and parts.
	RenderingServer.global_shader_parameter_set("cloud_shadow", SHADOW * (1.0 - night) * smoothstep(0.02, 0.2, sun.y))
	RenderingServer.global_shader_parameter_set("cloud_layer", Vector4(FLOOR, ceiling, _coverage, MapInfo.LAKE_Y))
	RenderingServer.global_shader_parameter_set("cloud_motion", Vector4(_drift.x, _drift.y, Origin.offset.x, Origin.offset.z))
	RenderingServer.global_shader_parameter_set("cloud_sun", sun)
	# Inside a cloud: how dense it is where the camera is.
	var camera := get_viewport().get_camera_3d()
	inside = 0.0
	if camera != null:
		var eye := Origin.to_map(camera.global_position)
		eye.y -= MapInfo.LAKE_Y
		inside = density_at(eye, _drift, FLOOR, ceiling, _coverage, 3)


static func _vec3(value: Variant, fallback: Vector3) -> Vector3:
	if value is Vector3:
		return value
	if value is Color:
		return Vector3(value.r, value.g, value.b)
	return fallback


## The quad that draws the clouds over the land: its shader puts it over the
## whole screen wherever the camera is, so it is never culled.
func _make_over() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	_over_material = ShaderMaterial.new()
	_over_material.shader = OVER_SHADER
	_over_material.render_priority = 100        # after the land and the lake
	_over = MeshInstance3D.new()
	_over.name = "CloudsOverLand"
	_over.mesh = quad
	_over.material_override = _over_material
	_over.custom_aabb = AABB(Vector3(-1.0e6, -1.0e6, -1.0e6), Vector3(2.0e6, 2.0e6, 2.0e6))
	_over.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_over.add_to_group("gi_dynamic")
	add_child(_over)
	_over.gi_mode = GeometryInstance3D.GI_MODE_DISABLED


# --- The same density as clouds.gdshaderinc ----------------------------------

const MASK := 0xFFFFFFFF


static func _ihash(x: int, y: int, z: int) -> float:
	var h := ((x * 73856093) & MASK) ^ ((y * 19349663) & MASK) ^ ((z * 83492791) & MASK)
	h ^= h >> 13
	h = (h * 1540483477) & MASK
	h ^= h >> 15
	return float(h & 16777215) / 16777216.0


static func _vnoise(p: Vector3) -> float:
	var fl := p.floor()
	var x := int(fl.x)
	var y := int(fl.y)
	var z := int(fl.z)
	var f := p - fl
	var u := f * f * (Vector3(3.0, 3.0, 3.0) - 2.0 * f)
	var a := lerpf(lerpf(_ihash(x, y, z), _ihash(x + 1, y, z), u.x), lerpf(_ihash(x, y + 1, z), _ihash(x + 1, y + 1, z), u.x), u.y)
	var b := lerpf(lerpf(_ihash(x, y, z + 1), _ihash(x + 1, y, z + 1), u.x), lerpf(_ihash(x, y + 1, z + 1), _ihash(x + 1, y + 1, z + 1), u.x), u.y)
	return lerpf(a, b, u.z)


## How dense the cloud is at `p` (map x and z, y above the lake), 0 to 1.
static func density_at(p: Vector3, drift: Vector2, floor_y: float, ceiling_y: float, coverage: float, octaves: int) -> float:
	var h := (p.y - floor_y) / maxf(ceiling_y - floor_y, 1.0)
	if h < 0.0 or h > 1.0:
		return 0.0
	var shape := smoothstep(0.0, 0.12, h) * smoothstep(1.0, 0.55, h)
	var q := Vector3(p.x - drift.x, p.y, p.z - drift.y) / 2600.0
	var n := _vnoise(q) * 0.6
	n += _vnoise(q * 2.7 + Vector3(3.1, 0.0, 7.4)) * 0.28 if octaves > 1 else 0.14
	n += _vnoise(q * 7.9 + Vector3(1.3, 5.2, 2.9)) * 0.12 if octaves > 2 else 0.06
	return clampf((n - (1.0 - coverage)) * 5.0, 0.0, 1.0) * shape
