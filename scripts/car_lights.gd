extends Node3D
## A traffic car's lamps (Build 58): headlights, tail lights that glow
## brighter as brake lights, and amber turn signals front and back that
## blink. Every traffic car has them, on the highways and in towns, the
## stand-ins far off as well as the real builds near you (town_traffic.gd
## puts them on and works them).
##
## The lamps are small glowing boxes on the car's lamp glass. At night the
## nearest few cars' headlights also light the road (`beams`): two spot
## lights, no shadows. Materials are shared by every car, so a lamp turning
## on or off only swaps which material it draws with.

const BLINK := 1.5            # Hz: turn signals
const BEAM_RANGE := 45.0      # m

static var _looks: Dictionary = {}   # key -> StandardMaterial3D
static var _box: BoxMesh = null

var braking := false
var signal_side := 0          # -1 left, +1 right, 2 both (hazards), 0 none
var headlights := false
var beams := false: set = _set_beams

var _head: Array = []
var _tail: Array = []
var _left: Array = []
var _right: Array = []
var _spots: Array = []
var _blink := 0.0
var _shown := {"braking": false, "signal": -9, "on": false, "head": false}


static func _look(key: String) -> StandardMaterial3D:
	if _looks.has(key):
		return _looks[key]
	var colours := {"head_off": [Color(0.85, 0.86, 0.88), Color.BLACK, 0.0],
			"head_on": [Color(1.0, 0.97, 0.88), Color(1.0, 0.95, 0.8), 3.0],
			"tail": [Color(0.45, 0.03, 0.03), Color(0.9, 0.05, 0.04), 0.9],
			"brake": [Color(1.0, 0.1, 0.08), Color(1.0, 0.08, 0.05), 4.0],
			"amber_off": [Color(0.55, 0.32, 0.05), Color.BLACK, 0.0],
			"amber_on": [Color(1.0, 0.6, 0.1), Color(1.0, 0.55, 0.05), 4.0]}
	var entry: Array = colours[key]
	var look := StandardMaterial3D.new()
	look.albedo_color = entry[0]
	look.roughness = 0.2
	if float(entry[2]) > 0.0:
		look.emission_enabled = true
		look.emission = entry[1]
		look.emission_energy_multiplier = entry[2]
	_looks[key] = look
	return look


## Builds the lamps for a car of a traffic_cars.gd model (`info`: its length, width,
## height and "nose", metres from its between-the-axles point to its front),
## placed in rail-car space: that point on the ground at the origin, the
## nose toward -Z. `place` turns rail-car space into the parent's space.
func setup(info: Dictionary, place := Transform3D.IDENTITY) -> void:
	name = "CarLights"
	transform = place
	_build(info)


func _build(info: Dictionary) -> void:
	if _box == null:
		_box = BoxMesh.new()
		_box.size = Vector3.ONE
	var length := float(info.get("length", 4.5))
	var width := float(info.get("width", 1.85))
	var height := float(info.get("height", 1.5))
	var nose := float(info.get("nose", length * 0.6))
	var lorry := length > 9.0
	var front := -nose - 0.03
	var back := -nose + length + 0.03
	var lamp_y := 1.05 if lorry else clampf(height * 0.45, 0.62, 0.95)
	var tail_y := 1.0 if lorry else clampf(height * 0.55, 0.75, 1.05)
	var out := width * 0.5 - 0.22
	for side in [-1.0, 1.0]:
		_head.append(_lamp(Vector3(side * out, lamp_y, front), Vector3(0.36, 0.14, 0.06), "head_off"))
		_tail.append(_lamp(Vector3(side * out, tail_y, back), Vector3(0.3, 0.16, 0.06), "tail"))
		var amber_front := _lamp(Vector3(side * (width * 0.5 - 0.06), lamp_y, front + 0.04), Vector3(0.1, 0.1, 0.08), "amber_off")
		var amber_back := _lamp(Vector3(side * (out - 0.24), tail_y, back), Vector3(0.12, 0.12, 0.06), "amber_off")
		if side < 0.0:
			_left.append_array([amber_front, amber_back])
		else:
			_right.append_array([amber_front, amber_back])
		var spot := SpotLight3D.new()
		spot.position = Vector3(side * out, lamp_y, front - 0.1)
		spot.rotation = Vector3(deg_to_rad(-6.0), 0.0, 0.0)
		spot.spot_range = BEAM_RANGE
		spot.spot_angle = 32.0
		spot.spot_attenuation = 0.8
		spot.light_energy = 2.5
		spot.light_color = Color(1.0, 0.95, 0.85)
		spot.shadow_enabled = false
		spot.visible = false
		spot.add_to_group("lamp_shadow")   # the nearest few cast shadows on High and Ultra (daylight.gd)
		add_child(spot)
		_spots.append(spot)


func _lamp(at: Vector3, size: Vector3, look: String) -> MeshInstance3D:
	var lamp := MeshInstance3D.new()
	lamp.mesh = _box
	lamp.scale = size
	lamp.position = at
	lamp.material_override = _look(look)
	lamp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lamp.visibility_range_end = 400.0
	add_child(lamp)
	return lamp


func _set_beams(on: bool) -> void:
	beams = on
	for spot in _spots:
		(spot as SpotLight3D).visible = on and headlights


## Shows the lamps as the flags say. Cheap when nothing changed.
func update(delta: float) -> void:
	_blink += delta
	var on := signal_side != 0 and fmod(_blink * BLINK, 1.0) < 0.5
	if bool(_shown["braking"]) != braking:
		_shown["braking"] = braking
		for lamp in _tail:
			(lamp as MeshInstance3D).material_override = _look("brake" if braking else "tail")
	if int(_shown["signal"]) != signal_side or bool(_shown["on"]) != on:
		_shown["signal"] = signal_side
		_shown["on"] = on
		var left_on := on and (signal_side == -1 or signal_side == 2)
		var right_on := on and (signal_side == 1 or signal_side == 2)
		for lamp in _left:
			(lamp as MeshInstance3D).material_override = _look("amber_on" if left_on else "amber_off")
		for lamp in _right:
			(lamp as MeshInstance3D).material_override = _look("amber_on" if right_on else "amber_off")
	if bool(_shown["head"]) != headlights:
		_shown["head"] = headlights
		for lamp in _head:
			(lamp as MeshInstance3D).material_override = _look("head_on" if headlights else "head_off")
		_set_beams(beams)


## True if a lamp is lit now, for tests: "brake", "left", "right", "head".
func lit(which: String) -> bool:
	var lamp: MeshInstance3D = null
	match which:
		"brake":
			lamp = _tail[0]
			return lamp.material_override == _look("brake")
		"head":
			lamp = _head[0]
			return lamp.material_override == _look("head_on")
		"left":
			lamp = _left[0]
		"right":
			lamp = _right[0]
	return lamp != null and lamp.material_override == _look("amber_on")
