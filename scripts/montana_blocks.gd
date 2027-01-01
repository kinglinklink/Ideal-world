extends Node3D
## The far look of Montana's towns (Build 97): every building of the state
## beyond the far terrain as a plain block of its size, turn and colour
## (houses thinned to every other one), so towns show from the air out to
## FAR_END. Close in, towns.gd builds the real buildings, square by square,
## and a block hides itself wherever its square is near enough for that
## (montana_block.gdshader), so the two don't overlap.
##
## One MultiMesh per 16 km region (tools/bake_montana_places.py's
## montana_blocks.bin), made when the camera comes within FAR_END of the
## region and freed past FREE_END.

const Origin = preload("res://scripts/origin.gd")
const FILE := "res://map_data/montana_blocks.bin"
const SHADER = preload("res://shaders/montana_block.gdshader")
const CELL := 1024.0
const REGION := 16
const FAR_END := 24000.0          # metres: blocks are drawn this far
const FREE_END := 30000.0
const BLOCK_SIZE := 21            # bytes a block
## towns.gd builds a square when its middle is this close (BUILD_DISTANCE
## plus half a square): nearer than this, the block hides.
const NEAR_HIDE := 3712.0

var _data := PackedByteArray()
var _regions: Array = []          # [Vector2i region, first block, count]
var _built: Dictionary = {}       # Vector2i region -> MultiMeshInstance3D
var _check := 0.0
var _look: ShaderMaterial
var _box: BoxMesh


func _ready() -> void:
	if not FileAccess.file_exists(FILE):
		return
	var packed := FileAccess.get_file_as_bytes(FILE)
	_data = packed.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	if _data.size() < 8 or _data.slice(0, 4).get_string_from_ascii() != "MTB1":
		_data = PackedByteArray()
		return
	var count := _data.decode_s32(4)
	var table := _data.slice(8, 8 + count * 16).to_int32_array()
	var start := 8 + count * 16
	for index in range(0, table.size(), 4):
		_regions.append([Vector2i(table[index], table[index + 1]), start + table[index + 2] * BLOCK_SIZE, table[index + 3]])
	_look = ShaderMaterial.new()
	_look.shader = SHADER
	_look.set_shader_parameter("hide_within", NEAR_HIDE)
	_look.set_shader_parameter("show_within", FAR_END)
	_box = BoxMesh.new()
	_box.size = Vector3.ONE
	_box.material = _look


func _process(delta: float) -> void:
	if _regions.is_empty():
		return
	_check -= delta
	if _check > 0.0:
		return
	_check = 0.5
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var eye := Origin.to_map(camera.global_position)
	var here := Vector2(eye.x, eye.z)
	var span := CELL * REGION
	var made := 0
	for item in _regions:
		var region: Array = item
		var key: Vector2i = region[0]
		var rect := Rect2(Vector2(key) * span, Vector2(span, span))
		var gap := _distance_to_rect(here, rect)
		if _built.has(key):
			if gap > FREE_END:
				(_built[key] as Node).queue_free()
				_built.erase(key)
		elif gap < FAR_END and made < 1:
			_built[key] = _make(key, int(region[1]), int(region[2]))
			made += 1


static func _distance_to_rect(point: Vector2, rect: Rect2) -> float:
	var dx := maxf(maxf(rect.position.x - point.x, 0.0), point.x - rect.end.x)
	var dz := maxf(maxf(rect.position.y - point.y, 0.0), point.y - rect.end.y)
	return Vector2(dx, dz).length()


func _make(key: Vector2i, first: int, count: int) -> MultiMeshInstance3D:
	var span := CELL * REGION
	var middle := (Vector2(key) + Vector2(0.5, 0.5)) * span
	var multi := MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.use_colors = true
	multi.use_custom_data = true
	multi.mesh = _box
	multi.instance_count = count
	var at := first
	for index in count:
		var cx := _data.decode_s16(at) * 0.5
		var cz := _data.decode_s16(at + 2) * 0.5
		var w := _data.decode_u16(at + 4) * 0.1
		var l := _data.decode_u16(at + 6) * 0.1
		var turn := _data.decode_s16(at + 8) * 0.0001
		var base := _data.decode_float(at + 10)
		var height := maxf(_data.decode_u16(at + 14) * 0.1, 1.0)
		var colour := Color8(_data.decode_u8(at + 16), _data.decode_u8(at + 17), _data.decode_u8(at + 18))
		var sx := _data.decode_u8(at + 19)
		var sz := _data.decode_u8(at + 20)
		at += BLOCK_SIZE
		# The box's x along the first edge (turned by `turn` from east, toward +z).
		var basis := Basis(Vector3.UP, -turn) * Basis.from_scale(Vector3(w, height, l))
		multi.set_instance_transform(index, Transform3D(basis, Vector3(cx, base + height * 0.5, cz)))
		multi.set_instance_color(index, colour)
		var square_middle := (Vector2(key * REGION + Vector2i(sx, sz)) + Vector2(0.5, 0.5)) * CELL - middle
		multi.set_instance_custom_data(index, Color(square_middle.x, square_middle.y, 0.0, 0.0))
	var instance := MultiMeshInstance3D.new()
	instance.name = "Blocks_%d_%d" % [key.x, key.y]
	instance.multimesh = multi
	instance.position = Vector3(middle.x, 0.0, middle.y)
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
	return instance
