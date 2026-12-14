extends Node3D
## A police car's siren (Build 58): a red and a blue lamp on its roof that
## flash in turn, and a wail. town_traffic.gd puts one on a police car while
## it is chasing someone and takes it off when it stops; town cars pull over
## for it.

const Sound = preload("res://scripts/sound.gd")

const RATE := 2.4             # flashes a second, each colour

static var _red: StandardMaterial3D = null
static var _blue: StandardMaterial3D = null
static var _dark: StandardMaterial3D = null

var _lamps: Array = []
var _lights: Array = []
var _clock := 0.0
var _shown := -1


func _ready() -> void:
	if _red == null:
		_red = _glow(Color(1.0, 0.08, 0.06))
		_blue = _glow(Color(0.1, 0.3, 1.0))
		_dark = StandardMaterial3D.new()
		_dark.albedo_color = Color(0.15, 0.15, 0.17)
	var box := BoxMesh.new()
	box.size = Vector3(0.52, 0.14, 0.27)
	for side in [-1.0, 1.0]:
		var lamp := MeshInstance3D.new()
		lamp.mesh = box
		lamp.position = Vector3(side * 0.3, 1.47, 0.2)
		lamp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(lamp)
		_lamps.append(lamp)
		var light := OmniLight3D.new()
		light.light_color = Color(1.0, 0.15, 0.1) if side < 0.0 else Color(0.2, 0.35, 1.0)
		light.omni_range = 14.0
		light.light_energy = 2.5
		light.shadow_enabled = false
		light.position = lamp.position + Vector3(0.0, 0.25, 0.0)
		add_child(light)
		_lights.append(light)
	var wail := Sound.make_loop("siren_loop", "Machines")
	if wail != null:
		wail.unit_size = 14.0
		wail.max_distance = 600.0
		wail.volume_db = -4.0
		add_child(wail)
		wail.play()


static func _glow(colour: Color) -> StandardMaterial3D:
	var look := StandardMaterial3D.new()
	look.albedo_color = colour
	look.emission_enabled = true
	look.emission = colour
	look.emission_energy_multiplier = 5.0
	return look


func _process(delta: float) -> void:
	_clock += delta
	var which := int(_clock * RATE * 2.0) % 2
	if which == _shown:
		return
	_shown = which
	(_lamps[0] as MeshInstance3D).material_override = _red if which == 0 else _dark
	(_lamps[1] as MeshInstance3D).material_override = _blue if which == 1 else _dark
	(_lights[0] as OmniLight3D).visible = which == 0
	(_lights[1] as OmniLight3D).visible = which == 1
