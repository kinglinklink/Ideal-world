extends Node3D
## Grass and ground clutter near the camera (Build 63, overhaul package 4;
## Settings > Display > Ground > Grass: off, 40 m, 80 m or 150 m).
##
## The ground near the camera is cut into TILE-metre squares. Each square in
## reach gets a MultiMeshInstance3D at its corner; they all share one field
## of blades laid out once, so building a square costs a node and nothing
## else. Squares are made as the camera comes near and freed behind it, a
## few a frame, the way forest.gd handles trees. Everything else happens in
## grass.gdshader: each blade finds the ground's height and surface kind from
## the same height pictures the ground is drawn from, folds away where
## nothing grows, sways in the wind and takes the season's colour.
##
## Clutter (rocks, flowers, ferns and fallen logs) is sparser, in fields of
## its own in the same squares (clutter.gdshader).

const MapInfo = preload("res://scripts/map_info.gd")
const Origin = preload("res://scripts/origin.gd")
const Weather = preload("res://scripts/weather.gd")
const GRASS_SHADER = preload("res://shaders/grass.gdshader")
const CLUTTER_SHADER = preload("res://shaders/clutter.gdshader")

const TILE := 16.0                 # metres a square
const BLADES := 3600               # per square at full density (about 14 a square metre)
const FAR_BLADES := 1100           # per square past 40 m: wider apart, since they're further off
const BUILDS_PER_FRAME := 6
const BOUNDS := 60.0               # metres above and below a square's middle that its blades may reach
const PAD := 128.0                 # the build pad's side, metres (512 blocks of 0.25 m)
const CLUTTER := {                 # per square, before what the ground allows
	"rock": 3, "flower": 40, "fern": 6, "log": 0.25,
}

var terrain: Node = null           # terrain.gd, for its height pictures
var reach := 0.0                   # metres; 0 draws none
var _near_field: MultiMesh = null
var _far_field: MultiMesh = null
var _clutter_fields: Dictionary = {}   # kind -> MultiMesh
var _grass_look: ShaderMaterial = null
var _clutter_look: ShaderMaterial = null
var _tiles: Dictionary = {}        # Vector2i square (map) -> Node3D holding its instances
var _snow := 0.0


func setup(ground: Node) -> void:
	terrain = ground
	_grass_look = ShaderMaterial.new()
	_grass_look.shader = GRASS_SHADER
	_clutter_look = ShaderMaterial.new()
	_clutter_look.shader = CLUTTER_SHADER
	for look in [_grass_look, _clutter_look]:
		terrain.call("_shared_uniforms", look)
		look.set_shader_parameter("coarse_code", Vector2(MapInfo.COARSE_SCALE, MapInfo.COARSE_OFFSET))
		look.set_shader_parameter("detail_code", Vector2(MapInfo.DETAIL_SCALE, MapInfo.DETAIL_OFFSET))
		look.set_shader_parameter("lake_y", MapInfo.LAKE_Y)
		look.set_shader_parameter("base_elevation", MapInfo.BASE_ELEVATION)
	# Nothing grows on the build pad (128 m square, its corner at the
	# BuildGrid node), nor a metre round it.
	var grid := ground.get_parent().get_node_or_null("BuildGrid") as Node3D
	if grid != null:
		var corner := Origin.to_map(grid.global_position)
		for look in [_grass_look, _clutter_look]:
			look.set_shader_parameter("bare_box", Vector4(corner.x - 1.0, corner.z - 1.0, corner.x + PAD + 1.0, corner.z + PAD + 1.0))
	_near_field = _field(_blade(), BLADES, 1)
	_far_field = _field(_blade(1.8), FAR_BLADES, 2)
	_clutter_fields = {
		"rock": _field(_rock(), int(CLUTTER["rock"]), 3),
		"flower": _field(_flower(), int(CLUTTER["flower"]), 4),
		"fern": _field(_fern(), int(CLUTTER["fern"]), 5),
		"log": _field(_log(), 1, 6),
	}


## Build 64: how thick the plain sward is, 0 to 1. Where the native
## plants grow (plants.gd, High and Ultra) the bunchgrasses take its place.
func set_sward(share: float) -> void:
	_grass_look.set_shader_parameter("sward", share)


## Sets how far the grass reaches, in metres (0 for none).
func set_reach(metres: float) -> void:
	reach = metres
	for look in [_grass_look, _clutter_look]:
		if look != null:
			look.set_shader_parameter("reach", maxf(metres, 1.0))
	if reach <= 0.0:
		for square in _tiles.keys():
			(_tiles[square] as Node).queue_free()
		_tiles.clear()
	set_process(reach > 0.0)


func _process(_delta: float) -> void:
	if terrain == null or reach <= 0.0:
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var weather: Node = Weather.instance
	if weather != null:
		var cold := float(weather.cold)
		var snowing: bool = str(weather.kind) == "snow"
		_snow = clampf(_snow + (0.002 if snowing else -0.001) * float(weather.precipitation if snowing else 1.0), 0.0, 1.0)
		RenderingServer.global_shader_parameter_set("grass_season",
				Vector4(float(weather.autumn), float(weather.spring), cold, maxf(_snow, smoothstep(0.75, 1.0, cold))))
		for look in [_grass_look, _clutter_look]:
			look.set_shader_parameter("snow_line", float(weather.snow_line))
	var offset := Vector2(Origin.offset.x, Origin.offset.z)
	for look in [_grass_look, _clutter_look]:
		look.set_shader_parameter("map_offset", offset)
	var eye := Origin.to_map(camera.global_position)
	# Above a few hundred metres the blades are too small to see: none.
	var height_above := eye.y - float(terrain.call("height_at", eye.x, eye.z)) if terrain.has_method("height_at") else 0.0
	var reach_now := reach if height_above < reach * 2.0 else 0.0
	var centre := Vector2i(floori(eye.x / TILE), floori(eye.z / TILE))
	var span := int(ceil(reach_now / TILE))
	var wanted: Dictionary = {}
	for i in range(-span, span + 1 if reach_now > 0.0 else -span):
		for j in range(-span, span + 1):
			var square := centre + Vector2i(i, j)
			var middle := (Vector2(square) + Vector2(0.5, 0.5)) * TILE
			if middle.distance_to(Vector2(eye.x, eye.z)) <= reach_now + TILE * 0.71:
				wanted[square] = middle.distance_to(Vector2(eye.x, eye.z)) < 40.0 + TILE
	for square in _tiles.keys():
		if not wanted.has(square):
			(_tiles[square] as Node).queue_free()
			_tiles.erase(square)
	# The nearest squares first, so the grass fills in from where you stand.
	var missing: Array = wanted.keys().filter(func(s: Vector2i) -> bool: return not _tiles.has(s))
	var here := Vector2(eye.x, eye.z)
	missing.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return ((Vector2(a) + Vector2(0.5, 0.5)) * TILE).distance_squared_to(here) < ((Vector2(b) + Vector2(0.5, 0.5)) * TILE).distance_squared_to(here))
	var built := 0
	for square in missing:
		_tiles[square] = _build(square, bool(wanted[square]))
		built += 1
		if built >= BUILDS_PER_FRAME:
			break


## Squares are placed in map metres under this node, which origin.gd moves
## with the rest of the world; so after a shift they stay where they were.
func _build(square: Vector2i, near: bool) -> Node3D:
	var holder := Node3D.new()
	holder.name = "Grass %d %d" % [square.x, square.y]
	add_child(holder)
	# At the ground's height in the square's middle, so its bounds can be
	# tight (the shader still finds each blade's own ground).
	var middle := (Vector2(square) + Vector2(0.5, 0.5)) * TILE
	var y := float(terrain.call("height_at", middle.x, middle.y)) if terrain.has_method("height_at") else 0.0
	holder.global_position = Origin.to_world(Vector3(square.x * TILE, y, square.y * TILE))
	var blades := MultiMeshInstance3D.new()
	blades.multimesh = _near_field if near else _far_field
	blades.material_override = _grass_look
	_quiet(blades)
	holder.add_child(blades)
	for kind in _clutter_fields:
		if kind == "log" and posmod(square.x * 7 + square.y * 13, 4) != 0:
			continue   # a fallen log in one square in four
		var bits := MultiMeshInstance3D.new()
		bits.multimesh = _clutter_fields[kind]
		bits.material_override = _clutter_look
		_quiet(bits)
		holder.add_child(bits)
	return holder


## Casts no shadow, takes no part in bounce light, never culled for being
## flat (the shader lifts every blade to its own ground, within BOUNDS of
## the square's middle).
func _quiet(instance: GeometryInstance3D) -> void:
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	instance.custom_aabb = AABB(Vector3(0.0, -BOUNDS, 0.0), Vector3(TILE, BOUNDS * 2.0, TILE))


## A field: `count` copies of `mesh` scattered over one square, each moved
## only (the shader turns them and finds their ground). `kind` goes in the
## instance colour's alpha for clutter.
func _field(mesh: Mesh, count: int, kind: int) -> MultiMesh:
	var field := MultiMesh.new()
	field.transform_format = MultiMesh.TRANSFORM_3D
	field.use_colors = true
	field.mesh = mesh
	field.instance_count = maxi(count, 1)
	var random := RandomNumberGenerator.new()
	random.seed = 1000 + kind
	for i in field.instance_count:
		var x := random.randf() * TILE
		var z := random.randf() * TILE
		field.set_instance_transform(i, Transform3D(Basis(), Vector3(x, 0.0, z)))
		field.set_instance_color(i, Color(random.randf(), random.randf(), random.randf(), kind / 8.0))
	return field


## One blade: five points, a tapered strip with a bend, UV.y 0 at the root.
func _blade(width_scale := 1.0) -> ArrayMesh:
	var w := 0.035 * width_scale
	var points := PackedVector3Array([
		Vector3(-w, 0.0, 0.0), Vector3(w, 0.0, 0.0),
		Vector3(-w * 0.7, 0.5, 0.02), Vector3(w * 0.7, 0.5, 0.02),
		Vector3(0.0, 1.0, 0.08)])
	var uvs := PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(0, 0.5), Vector2(1, 0.5), Vector2(0.5, 1.0)])
	var normals := PackedVector3Array()
	for p in points:
		normals.append(Vector3(0, 0, 1))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 1, 3, 2, 2, 3, 4])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## A stone: a lumpy, flattened sphere about 30 cm across.
func _rock() -> Mesh:
	var stone := SphereMesh.new()
	stone.radius = 0.18
	stone.height = 0.22
	stone.radial_segments = 7
	stone.rings = 4
	return stone


## A flower: a stalk with a small cross of petals on top (the shader colours it).
func _flower() -> Mesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := 0.35
	for side in [Vector3(0.012, 0, 0), Vector3(0, 0, 0.012)]:
		_quad(tool, Vector3.ZERO - side, Vector3.ZERO + side, Vector3(0, h, 0) + side, Vector3(0, h, 0) - side, 0.0)
	for side in [Vector3(0.05, 0, 0), Vector3(0, 0, 0.05)]:
		var across: Vector3 = Vector3(side.z, 0, side.x)
		_quad(tool, Vector3(0, h, 0) - side - across * 0.4, Vector3(0, h, 0) + side - across * 0.4,
				Vector3(0, h + 0.02, 0) + side + across * 0.4, Vector3(0, h + 0.02, 0) - side + across * 0.4, 1.0)
	tool.generate_normals()
	return tool.commit()


## A fern: six fronds arching out from the middle.
func _fern() -> Mesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 6:
		var a := i * TAU / 6.0
		var out := Vector3(cos(a), 0.0, sin(a))
		var side := Vector3(-out.z, 0.0, out.x) * 0.08
		_quad(tool, -side * 0.3, side * 0.3, out * 0.45 + Vector3(0, 0.35, 0) + side, out * 0.45 + Vector3(0, 0.35, 0) - side, 0.5)
		_quad(tool, out * 0.45 + Vector3(0, 0.35, 0) - side, out * 0.45 + Vector3(0, 0.35, 0) + side,
				out * 0.75 + Vector3(0, 0.2, 0) + side * 0.3, out * 0.75 + Vector3(0, 0.2, 0) - side * 0.3, 1.0)
	tool.generate_normals()
	return tool.commit()


## A fallen log, about 4 m long, lying along x.
func _log() -> Mesh:
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.18
	trunk.bottom_radius = 0.22
	trunk.height = 4.0
	trunk.radial_segments = 8
	trunk.rings = 1
	return trunk


## Two triangles; UV.y is 0 along a-b and `top` along c-d (1 at both for a
## flower's petals, which the shader colours whole).
func _quad(tool: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, top: float) -> void:
	var low := 1.0 if top >= 1.0 else 0.0
	for p in [[a, low], [b, low], [c, top], [a, low], [c, top], [d, top]]:
		tool.set_uv(Vector2(0.5, p[1]))
		tool.add_vertex(p[0])
