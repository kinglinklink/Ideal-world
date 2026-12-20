extends Node
## Build 66 (overhaul package 5): what the camera does to the picture. All
## of it is subtle by default; each part has its own switch in Settings >
## Display, set by the presets, and the camera shake its own slider.
##
## - Colour grading: a 3D lookup table on the Environment's colour
##   correction. In play, one gentle grade (a touch more contrast, shadows a
##   shade cooler and highlights a shade warmer); in photo mode, the looks
##   the F key steps through (warm, cool, film, black and white, sepia,
##   vivid), each on top of that grade.
## - Depth of field, with the camera's own blur: in photo mode it focuses on
##   what is under the middle of the viewfinder ([ and ] change how much it
##   blurs); in play only a light far blur when you are high up and looking
##   across, starting kilometres away, so the build you drive is never blurred.
## - Motion blur (motion_blur.gd): only on things that move on the screen by
##   themselves, at speed, capped; off in menus and while building, and
##   never on the HUD.
## - Heat haze: the picture shimmers behind jet and rocket exhausts (vfx.gd
##   puts it on them) and over the volcano's lava; High and Ultra.
## - Sun glare: a soft glow and a few faint lens ghosts when you look near
##   the sun, dimmed by cloud and gone when a hill is in the way.
## - Camera feel: shake from blasts near you (more the bigger and nearer),
##   the kick of a cannon on the build you are in, hard landings and the
##   Wolf's footfalls. Settings > Display > Camera shake scales it 0 to 100%.
##
## No film grain, chromatic aberration or heavy vignette.

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Weather = preload("res://scripts/weather.gd")
const MotionBlur = preload("res://scripts/motion_blur.gd")

## The looks photo mode steps through (photo_camera.gd's F key).
const LOOKS := ["neutral", "warm", "cool", "film", "mono", "sepia", "vivid"]
const LUT_SIZE := 17

## Camera shake: the most it turns at full strength (100%), in degrees, and
## how fast the shake dies away (share of full a second).
const SHAKE_PITCH := 2.4
const SHAKE_YAW := 1.8
const SHAKE_ROLL := 1.4
const SHAKE_DECAY := 1.6

## Depth of field in play: far blur only this high above the ground (m),
## looking no steeper than this down, starting this far off at the least.
const DOF_HEIGHT := 120.0
const DOF_LOOK_DOWN := 0.55
const DOF_NEAREST := 1500.0
const DOF_AMOUNT := 0.035
const PHOTO_BLUR := [0.0, 0.03, 0.06, 0.1, 0.16, 0.25]

static var _inst: Node = null
static var _luts: Dictionary = {}
static var shake_scale := 0.5      # Settings > Display > Camera shake / 100
static var trauma := 0.0           # 0 to 1: how hard the camera shakes now
static var stats := {"blasts": 0, "recoils": 0, "thumps": 0}

var grading := true
var haze := true
var glare := true
var dof := false
var motion_blur := false
var look := "neutral"              # the grade now: "neutral" in play, a photo look in photo mode
var photo_focus := false           # photo mode: depth of field on what is in the middle
var photo_blur := 2                # index into PHOTO_BLUR
var focus_distance := 0.0          # m, photo mode's focus, for the readout and the tests
var dof_far := 0.0                 # m where the far blur starts now, 0 when off

var _environment: Environment = null
var _attributes: CameraAttributesPractical = null
var _glare_layer: CanvasLayer = null
var _glare_rect: ColorRect = null
var _glare_strength := 0.0
var _occluded_clock := 0.0
var _occluded := false
var _dof_clock := 0.0
var _blur: MotionBlur = null
var _shake_time := 0.0


func _enter_tree() -> void:
	_inst = self


func _exit_tree() -> void:
	if _inst == self:
		_inst = null


static func instance() -> Node:
	return _inst if _inst != null and is_instance_valid(_inst) else null


func _ready() -> void:
	_glare_layer = CanvasLayer.new()
	_glare_layer.name = "SunGlare"
	_glare_layer.layer = -1        # over the world, under every window and the HUD
	add_child(_glare_layer)
	_glare_rect = ColorRect.new()
	_glare_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_glare_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var material := ShaderMaterial.new()
	material.shader = load("res://shaders/sun_glare.gdshader")
	_glare_rect.material = material
	_glare_rect.visible = false
	_glare_layer.add_child(_glare_rect)


## Settings > Display: switches each part on or off.
func set_options(values: Dictionary) -> void:
	grading = bool(values.get("grading", true))
	haze = bool(values.get("heat_haze", true))
	glare = bool(values.get("sun_glare", true))
	dof = bool(values.get("dof", false))
	motion_blur = bool(values.get("motion_blur", false))
	shake_scale = clampf(float(values.get("camera_shake", 50)) / 100.0, 0.0, 1.0)
	_apply_grade()
	_set_blur()
	if not haze:
		for node in get_tree().get_nodes_in_group("heat_haze"):
			(node as Node3D).visible = false


## Hands over the WorldEnvironment's environment and camera attributes
## (daylight.gd makes them).
func attach(environment: Environment, attributes: CameraAttributesPractical) -> void:
	_environment = environment
	_attributes = attributes
	_apply_grade()


# --- Heat haze ---------------------------------------------------------------------

## Whether heat haze is on (Settings > Display > Heat haze).
static func haze_on() -> bool:
	var node := instance()
	return node != null and bool(node.get("haze"))


## A shimmering tube for heat haze: `parent`'s local +Y runs along it. Hidden
## until shown; in the "heat_haze" group, so turning the setting off hides
## every one.
static func make_haze(strength := 0.006) -> MeshInstance3D:
	var tube := CylinderMesh.new()
	tube.top_radius = 0.5
	tube.bottom_radius = 0.5
	tube.height = 1.0
	tube.radial_segments = 12
	tube.rings = 1
	tube.cap_top = false
	tube.cap_bottom = false
	var look := ShaderMaterial.new()
	look.shader = load("res://shaders/heat_haze.gdshader")
	look.set_shader_parameter("strength", strength)
	tube.material = look
	var haze := MeshInstance3D.new()
	haze.name = "Haze"
	haze.mesh = tube
	haze.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	haze.add_to_group("heat_haze")
	haze.visible = false
	return haze


# --- Colour grading ----------------------------------------------------------------

## Photo mode's look: one of LOOKS, or "neutral" for the game's own grade.
func set_look(name: String) -> void:
	look = name if LOOKS.has(name) else "neutral"
	_apply_grade()


func _apply_grade() -> void:
	if _environment == null:
		return
	var on := grading or look != "neutral"
	var name := look if look != "neutral" or grading else "neutral"
	_environment.adjustment_color_correction = lut(name) if on else null
	# daylight.gd turns the adjustments on for AgX; the grade needs them on
	# too, and leaves brightness, contrast and saturation as AgX set them.
	_environment.adjustment_enabled = on or _environment.tonemap_mode == Environment.TONE_MAPPER_AGX


## The lookup table for a look, made once. Each is the gentle game grade
## with the look on top.
static func lut(name: String) -> ImageTexture3D:
	if _luts.has(name):
		return _luts[name]
	var layers: Array[Image] = []
	for b in LUT_SIZE:
		var image := Image.create(LUT_SIZE, LUT_SIZE, false, Image.FORMAT_RGB8)
		for g in LUT_SIZE:
			for r in LUT_SIZE:
				var c := Color(float(r) / (LUT_SIZE - 1), float(g) / (LUT_SIZE - 1), float(b) / (LUT_SIZE - 1))
				image.set_pixel(r, g, grade(c, name))
		layers.append(image)
	var texture := ImageTexture3D.new()
	texture.create(Image.FORMAT_RGB8, LUT_SIZE, LUT_SIZE, LUT_SIZE, false, layers)
	_luts[name] = texture
	return texture


## One colour through a look (values 0 to 1, after tonemapping).
static func grade(c: Color, name: String) -> Color:
	var v := Vector3(c.r, c.g, c.b)
	var grey := v.dot(Vector3(0.2126, 0.7152, 0.0722))
	# The game's grade: a light S-curve, cooler shadows, warmer highlights.
	v = v.lerp(_s_curve(v), 0.35)
	var shade := 1.0 - smoothstep(0.0, 0.45, grey)
	var light := smoothstep(0.55, 1.0, grey)
	v += Vector3(-0.004, 0.0, 0.012) * shade + Vector3(0.012, 0.004, -0.01) * light
	grey = v.dot(Vector3(0.2126, 0.7152, 0.0722))
	match name:
		"warm":
			v = v * Vector3(1.06, 1.0, 0.88) + Vector3(0.015, 0.006, 0.0)
		"cool":
			v = v * Vector3(0.9, 0.99, 1.08) + Vector3(0.0, 0.004, 0.012)
		"film":
			# Lifted blacks, softened whites, a little less colour, teal
			# shadows and amber light.
			v = Vector3(grey, grey, grey).lerp(v, 0.85)
			v = v * 0.9 + Vector3(0.045, 0.045, 0.05)
			v += Vector3(-0.01, 0.006, 0.02) * shade + Vector3(0.025, 0.01, -0.02) * light
		"mono":
			v = Vector3(grey, grey, grey)
			v = (v - Vector3(0.5, 0.5, 0.5)) * 1.1 + Vector3(0.5, 0.5, 0.5)
		"sepia":
			v = Vector3(grey, grey, grey) * Vector3(1.07, 0.95, 0.75) + Vector3(0.05, 0.02, 0.0)
		"vivid":
			v = Vector3(grey, grey, grey).lerp(v, 1.35)
			v = (v - Vector3(0.5, 0.5, 0.5)) * 1.05 + Vector3(0.5, 0.5, 0.5)
	return Color(clampf(v.x, 0.0, 1.0), clampf(v.y, 0.0, 1.0), clampf(v.z, 0.0, 1.0))


static func _s_curve(v: Vector3) -> Vector3:
	return Vector3(_s(v.x), _s(v.y), _s(v.z))


static func _s(x: float) -> float:
	return x * x * (3.0 - 2.0 * x)


# --- Camera feel -------------------------------------------------------------------

## A blast `radius` m across at `at` (world): the nearer and bigger, the harder.
static func blast(at: Vector3, radius: float) -> void:
	var camera := _camera()
	if camera == null:
		return
	var distance := camera.global_position.distance_to(at)
	var felt := clampf(radius * 6.0 / maxf(distance, 2.0), 0.0, 1.0)
	if felt < 0.02:
		return
	stats["blasts"] += 1
	_add(felt * 0.8)


## The kick of a gun `bore` m wide going off at `at`, felt when you are on
## or right by the build it is on.
static func recoil(at: Vector3, bore: float) -> void:
	var camera := _camera()
	if camera == null or camera.global_position.distance_to(at) > 30.0:
		return
	stats["recoils"] += 1
	_add(clampf(bore * 3.0, 0.04, 0.35))


## Something heavy landing at `at` (a hard landing, a Wolf's foot): `strength` 0 to 1.
static func thump(at: Vector3, strength: float) -> void:
	var camera := _camera()
	if camera == null:
		return
	var distance := camera.global_position.distance_to(at)
	var felt := strength * clampf(1.0 - distance / 25.0, 0.0, 1.0)
	if felt < 0.02:
		return
	stats["thumps"] += 1
	_add(felt * 0.5)


static func _add(amount: float) -> void:
	trauma = clampf(trauma + amount, 0.0, 1.0)


static func _camera() -> Camera3D:
	var node := instance()
	if node == null or not node.is_inside_tree():
		return null
	return node.get_viewport().get_camera_3d()


## How far to turn the camera this frame: [pitch, yaw, roll] in radians, for
## player.gd to put on after it has placed the camera. Quakes (disasters.gd)
## are scaled by the same setting.
static func shake_now(delta: float) -> Vector3:
	if trauma <= 0.0:
		return Vector3.ZERO
	var node := instance()
	var time := 0.0
	if node != null:
		node.set("_shake_time", float(node.get("_shake_time")) + delta)
		time = float(node.get("_shake_time"))
	var power := trauma * trauma * shake_scale
	trauma = maxf(trauma - SHAKE_DECAY * delta, 0.0)
	return Vector3(deg_to_rad(SHAKE_PITCH) * _wobble(time, 1.0), deg_to_rad(SHAKE_YAW) * _wobble(time, 2.3),
			deg_to_rad(SHAKE_ROLL) * _wobble(time, 3.7)) * power


static func _wobble(time: float, seed: float) -> float:
	return sin(time * 31.0 + seed * 7.0) * 0.6 + sin(time * 47.0 + seed * 13.0) * 0.4


# --- Every frame -------------------------------------------------------------------

func _process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	_set_blur()
	_dof_clock -= delta
	if _dof_clock <= 0.0:
		_dof_clock = 0.2
		_run_dof(camera)
	_run_glare(camera, delta)


## Motion blur goes on the camera's compositor (made here), off in menus,
## while building and when the setting is off.
func _set_blur() -> void:
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	var wanted := motion_blur and camera != null and not get_tree().paused and not _building()
	if camera == null:
		return
	if _blur == null and wanted:
		_blur = MotionBlur.new()
	if _blur == null:
		return
	var compositor := camera.compositor
	if wanted and (compositor == null or not compositor.compositor_effects.has(_blur)):
		if compositor == null:
			compositor = Compositor.new()
			camera.compositor = compositor
		var effects := compositor.compositor_effects
		effects.append(_blur)
		compositor.compositor_effects = effects
	_blur.enabled = wanted


func _building() -> bool:
	var builder: Node = get_parent().get_node_or_null("BuildController")
	return builder != null and not bool(builder.get("spawned"))


func _run_dof(camera: Camera3D) -> void:
	if _attributes == null:
		return
	if photo_focus:
		focus_distance = _distance_ahead(camera)
		var blur: float = PHOTO_BLUR[photo_blur]
		_attributes.dof_blur_far_enabled = blur > 0.0
		_attributes.dof_blur_near_enabled = blur > 0.0 and focus_distance < 300.0
		_attributes.dof_blur_far_distance = focus_distance * 1.15 + 0.5
		_attributes.dof_blur_far_transition = maxf(focus_distance * 0.8, 1.0)
		_attributes.dof_blur_near_distance = focus_distance * 0.7
		_attributes.dof_blur_near_transition = maxf(focus_distance * 0.4, 0.2)
		_attributes.dof_blur_amount = blur
		dof_far = _attributes.dof_blur_far_distance if blur > 0.0 else 0.0
		return
	_attributes.dof_blur_near_enabled = false
	var far := 0.0
	if dof:
		var ground: Node = get_tree().get_first_node_in_group("terrain")
		if ground != null:
			var height := camera.global_position.y - float(ground.call("ground_at", camera.global_position))
			var forward := -camera.global_basis.z.normalized()
			if height > DOF_HEIGHT and forward.y > -DOF_LOOK_DOWN:
				far = maxf(height * 10.0, DOF_NEAREST)
	_attributes.dof_blur_far_enabled = far > 0.0
	if far > 0.0:
		_attributes.dof_blur_far_distance = far
		_attributes.dof_blur_far_transition = far
		_attributes.dof_blur_amount = DOF_AMOUNT
	dof_far = far


## How far the middle of the view is: the first thing there, or the ground.
func _distance_ahead(camera: Camera3D) -> float:
	var from := camera.global_position
	var forward := -camera.global_basis.z.normalized()
	var query := PhysicsRayQueryParameters3D.create(from, from + forward * 5000.0)
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		return from.distance_to(hit["position"])
	var ground: Node = get_tree().get_first_node_in_group("terrain")
	if ground != null:
		var step := 10.0
		var along := step
		while along < 20000.0:
			var point := from + forward * along
			if point.y < float(ground.call("ground_at", point)):
				return along
			along += step
			step *= 1.15
	return 20000.0


# --- Sun glare ---------------------------------------------------------------------

func _run_glare(camera: Camera3D, delta: float) -> void:
	var daylight: Node = get_parent().get_node_or_null("Daylight")
	var wanted := 0.0
	var sun_uv := Vector2(-1.0, -1.0)
	if glare and daylight != null and daylight.has_method("_sun_direction"):
		var toward: Vector3 = daylight.call("_sun_direction")
		var forward := -camera.global_basis.z.normalized()
		var facing := toward.dot(forward)
		if toward.y > -0.02 and facing > 0.5:
			var far_point := camera.global_position + toward * 10000.0
			if not camera.is_position_behind(far_point):
				var size := get_viewport().get_visible_rect().size
				sun_uv = camera.unproject_position(far_point) / size
				_occluded_clock -= delta
				if _occluded_clock <= 0.0:
					_occluded_clock = 0.25
					_occluded = _hill_in_the_way(camera.global_position, toward)
				var cloud := 0.0
				if Weather.instance != null:
					cloud = clampf(float(Weather.instance.get("cloud")), 0.0, 1.0)
				var low_sun := smoothstep(-0.02, 0.08, toward.y)
				wanted = smoothstep(0.5, 0.97, facing) * (1.0 - cloud * 0.9) * low_sun * (0.0 if _occluded else 1.0)
	_glare_strength = move_toward(_glare_strength, wanted, delta * 3.0)
	_glare_rect.visible = _glare_strength > 0.005
	if _glare_rect.visible:
		var material := _glare_rect.material as ShaderMaterial
		material.set_shader_parameter("sun_uv", sun_uv)
		material.set_shader_parameter("strength", _glare_strength)
		var size := get_viewport().get_visible_rect().size
		material.set_shader_parameter("aspect", size.x / maxf(size.y, 1.0))


## True when the ground rises over the line from the camera toward the sun
## within 20 km (the map's heights, stepped along it).
func _hill_in_the_way(from: Vector3, toward: Vector3) -> bool:
	var ground: Node = get_tree().get_first_node_in_group("terrain")
	if ground == null:
		return false
	var step := 25.0
	var along := step
	while along < 20000.0:
		var point := from + toward * along
		if point.y < float(ground.call("ground_at", point)):
			return true
		if point.y - from.y > 3000.0:
			return false
		along += step
		step *= 1.12
	return false
