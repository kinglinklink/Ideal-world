extends RefCounted
## Grain in paved surfaces (runways, aprons and highways) at High texture
## quality (Settings > Display > Textures): a grey noise picture laid over
## the tarmac from above, one copy every 3 m, so it reads as a real surface
## up close instead of flat paint. At Low and Medium the surfaces are plain,
## as before Build 56. Materials are registered by the scripts that make
## them (landmarks.gd, highways.gd) and change at once when the setting does.

const REPEAT := 3.0       # metres one copy of the picture covers
const MEAN := 0.9         # the picture's average, made up for in the colour

static var high := true   # set by Settings.apply
static var _materials: Array = []   # [WeakRef to the material, its own colour]
static var _grain: NoiseTexture2D = null


## Adds a surface material: from now on it shows grain whenever textures are High.
static func register(material: StandardMaterial3D) -> void:
	_materials.append([weakref(material), material.albedo_color])
	_fit(material, material.albedo_color)


## Puts the grain on or off every registered surface.
static func set_high(on: bool) -> void:
	high = on
	var kept: Array = []
	for entry in _materials:
		var material: StandardMaterial3D = (entry[0] as WeakRef).get_ref()
		if material != null:
			_fit(material, entry[1])
			kept.append(entry)
	_materials = kept


static func _fit(material: StandardMaterial3D, color: Color) -> void:
	if high:
		material.albedo_texture = _grain_texture()
		material.uv1_triplanar = true
		material.uv1_world_triplanar = true
		material.uv1_scale = Vector3.ONE / REPEAT
		material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		material.albedo_color = Color(color.r / MEAN, color.g / MEAN, color.b / MEAN, color.a)
	else:
		material.albedo_texture = null
		material.uv1_triplanar = false
		material.albedo_color = color


static func _grain_texture() -> NoiseTexture2D:
	if _grain == null:
		var noise := FastNoiseLite.new()
		noise.noise_type = FastNoiseLite.TYPE_VALUE
		noise.seed = 31
		noise.frequency = 0.09
		noise.fractal_octaves = 3
		var ramp := Gradient.new()
		ramp.set_color(0, Color(0.8, 0.8, 0.8))
		ramp.set_color(1, Color(1.0, 1.0, 1.0))
		_grain = NoiseTexture2D.new()
		_grain.width = 256
		_grain.height = 256
		_grain.seamless = true
		_grain.generate_mipmaps = true
		_grain.color_ramp = ramp
		_grain.noise = noise
	return _grain
