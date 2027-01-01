extends Node3D
## The towns round the lake: real roads and buildings from OpenStreetMap,
## laid on the ground by tools/bake_map.py (see tools/towns.py).
##
## Roads are ribbons draped just above the ground: asphalt grey, highways
## with a yellow centre line, gravel tracks brown. Buildings are their real
## outlines raised to their height, solid inside the wall and scenery beyond
## it. Bridges are solid decks on piers. Each 1 km square is built when the
## camera comes within BUILD_DISTANCE and freed when it is far away, a square
## per frame; the bridges are always there.
##
## Buildings can be destroyed. Each has health for the space it encloses:
## HP_PER_M3 by what it is built of (wood for houses and sheds, brick for
## schools, churches and apartments, concrete for shops, warehouses and
## industry). Bullets, shells and blasts take it away (combat.gd asks here),
## and a building at zero falls to a heap of rubble you can drive over. All
## damage is undone when the build goes back to Build mode.
##
## Map data (c) OpenStreetMap contributors, ODbL.

const MapInfo = preload("res://scripts/map_info.gd")
const Origin = preload("res://scripts/origin.gd")
const Units = preload("res://scripts/units.gd")

const ROADS_FILE := "res://map_data/roads.bin"
const RUNS_FILE := "res://map_data/road_runs.bin"
const BUILD_DISTANCE := 3200.0
const FREE_DISTANCE := 4800.0
const MINOR_ROAD_DISTANCE := 1800.0   # small roads are drawn only this far
const WIDTHS := [11.0, 9.0, 8.0, 7.0, 6.0, 6.0, 4.0, 3.5]
const ASPHALT := Color(0.23, 0.23, 0.25)
const GRAVEL := Color(0.55, 0.48, 0.37)
const LINE := Color(0.92, 0.78, 0.22)
const WALLS := [
	Color(0.86, 0.83, 0.76), Color(0.93, 0.92, 0.88), Color(0.70, 0.74, 0.78), Color(0.78, 0.68, 0.55),
	Color(0.62, 0.48, 0.38), Color(0.82, 0.80, 0.70), Color(0.66, 0.70, 0.64), Color(0.90, 0.86, 0.80),
]
const ROOFS := [
	Color(0.30, 0.30, 0.32), Color(0.42, 0.28, 0.22), Color(0.25, 0.32, 0.27), Color(0.36, 0.36, 0.40),
]
const BIG_KINDS := ["warehouse", "industrial", "commercial", "retail", "barn"]
const BRICK_KINDS := ["school", "church", "apartments", "hotel", "civic", "public", "university", "college"]
const CONCRETE_KINDS := ["warehouse", "industrial", "commercial", "retail", "hospital", "office", "supermarket"]
const HP_PER_M3 := {"wood": 2.0, "brick": 4.0, "concrete": 6.0}
const MAX_HP := 150000.0
const RUBBLE := Color(0.42, 0.39, 0.35)
const GLASS := Color(0.16, 0.2, 0.25)
const DOOR := Color(0.32, 0.22, 0.16)
const TRIM := Color(0.92, 0.92, 0.9)
const FLOOR_HEIGHT := 3.0          # metres a storey
const WINDOW_EVERY := 3.2          # metres between windows along a wall
const PITCHED_KINDS := ["yes", "house", "residential", "detached", "semidetached_house", "garage", "cabin", "farm", "shed", "hut", "bungalow"]
var _samples := PackedFloat32Array()
var _runs: Dictionary = {}        # Vector2i square -> Array of [first sample, count, code]
var _buildings: Dictionary = {}   # Vector2i square -> Array of building entries from world.json
var _squares: Array = []          # every square with something in it
## Montana (Build 97): the roads and buildings of the state beyond the far
## terrain, read from map_data/montana/ a 16 km region at a time as the
## camera (or the traffic) comes near, and kept once read.
const MONTANA_FILE := "res://map_data/montana_places.json"
const MONTANA_DIR := "res://map_data/montana/"
const REGION_REACH := 6000.0      # metres round the camera whose regions are read
var montana: Dictionary = {}      # montana_places.json
var _region_size := 16
var _regions: Dictionary = {}     # Vector2i region -> true if it has a file
var _loaded: Dictionary = {}      # Vector2i region -> true once read
var _raw: Dictionary = {}         # Vector2i square -> [PackedByteArray, offset, count]: buildings not yet unpacked
var _kinds: Array = ["yes"]
var _sample_scale := 40.0
var _montana_squares: Dictionary = {}   # squares whose buildings came from map_data/montana/
var _pending_parts: Array = []    # [square, next building]: dense squares still being built
var _parts: Dictionary = {}       # Montana square -> {first building: [nodes]}
var _dirty_parts: Dictionary = {} # Vector3i(square x, square z, first building): to build again
const BUILDINGS_PER_PASS := 80
var _built: Dictionary = {}       # Vector2i square -> Array of nodes
var _check := 0.0
var _road_look: StandardMaterial3D
var _house_look: StandardMaterial3D
var _hp: Dictionary = {}          # Vector3i(square x, square z, index) -> HP left, once hit
var _fallen: Dictionary = {}      # Vector3i -> true for buildings brought down
var _dirty: Dictionary = {}       # squares to build again, with their rubble


func setup(world: Dictionary) -> void:
	if FileAccess.file_exists(ROADS_FILE):
		_samples = FileAccess.get_file_as_bytes(ROADS_FILE).to_float32_array()
	if FileAccess.file_exists(RUNS_FILE):
		var table := FileAccess.get_file_as_bytes(RUNS_FILE).to_int32_array()
		for index in range(0, table.size() - 4, 5):
			var square := Vector2i(table[index], table[index + 1])
			if not _runs.has(square):
				_runs[square] = []
			var list: Array = _runs[square]
			list.append([table[index + 2], table[index + 3], table[index + 4]])
	_add_far_roads(world.get("far_roads", []))
	var towns: Dictionary = world.get("towns", {})
	for item in towns.get("buildings", []):
		var entry: Array = item
		var square := Vector2i(int(entry[0]), int(entry[1]))
		if not _buildings.has(square):
			_buildings[square] = []
		var list: Array = _buildings[square]
		list.append(entry)
	var seen: Dictionary = {}
	for key in _runs:
		seen[key] = true
	for key in _buildings:
		seen[key] = true
	_squares = seen.keys()
	_read_montana_index()

	_road_look = StandardMaterial3D.new()
	_road_look.vertex_color_use_as_albedo = true
	_road_look.roughness = 0.95
	_road_look.cull_mode = BaseMaterial3D.CULL_DISABLED
	_house_look = StandardMaterial3D.new()
	_house_look.vertex_color_use_as_albedo = true
	_house_look.roughness = 0.9
	_house_look.cull_mode = BaseMaterial3D.CULL_DISABLED
	_build_bridges(towns.get("bridges", []))


func _process(delta: float) -> void:
	_check -= delta
	for key in _dirty:
		var square: Vector2i = key
		if _built.has(square):
			_free_square(square)
			_build_square(square)
	_dirty.clear()
	for key in _dirty_parts:
		var spot: Vector3i = key
		var part_square := Vector2i(spot.x, spot.y)
		var parts: Dictionary = _parts.get(part_square, {})
		if not _built.has(part_square) or not parts.has(spot.z):
			continue
		for item in parts[spot.z]:
			var node: Node = item
			(_built[part_square] as Array).erase(node)
			node.queue_free()
		parts.erase(spot.z)
		var count := (_buildings[part_square] as Array).size()
		_build_buildings(part_square, spot.z, count if count <= BUILDINGS_PER_PASS else BUILDINGS_PER_PASS)
	_dirty_parts.clear()
	var camera := get_viewport().get_camera_3d()
	if camera == null or (_squares.is_empty() and _regions.is_empty()):
		return
	var eye := Origin.to_map(camera.global_position)
	var here := Vector2(eye.x, eye.z)
	_load_one_region_near(here)
	if not _pending_parts.is_empty():
		var part: Array = _pending_parts.pop_front()
		var part_square: Vector2i = part[0]
		if _built.has(part_square) and _buildings.has(part_square):
			var total := (_buildings[part_square] as Array).size()
			var next: int = part[1]
			_build_buildings(part_square, next, BUILDINGS_PER_PASS)
			if next + BUILDINGS_PER_PASS < total:
				_pending_parts.push_front([part_square, next + BUILDINGS_PER_PASS])
		return
	var nearest_missing := Vector2i.ZERO
	var nearest := INF
	# Only the squares that can be in reach (Build 97: the state has far too
	# many to look through every frame).
	var reach := BUILD_DISTANCE + MapInfo.CELL * 0.5
	var low := Vector2i(floori((here.x - reach) / MapInfo.CELL) - 1, floori((here.y - reach) / MapInfo.CELL) - 1)
	var high := Vector2i(floori((here.x + reach) / MapInfo.CELL) + 1, floori((here.y + reach) / MapInfo.CELL) + 1)
	for sx in range(low.x, high.x + 1):
		for sz in range(low.y, high.y + 1):
			var square := Vector2i(sx, sz)
			if _built.has(square) or not (_runs.has(square) or _buildings.has(square) or _raw.has(square)):
				continue
			var distance := ((Vector2(square) + Vector2(0.5, 0.5)) * MapInfo.CELL).distance_to(here)
			if distance < reach and distance < nearest:
				nearest = distance
				nearest_missing = square
	if nearest < INF:
		_build_square(nearest_missing)
	if _check <= 0.0:
		_check = 1.0
		var drop: Array = []
		for key in _built:
			var square: Vector2i = key
			if ((Vector2(square) + Vector2(0.5, 0.5)) * MapInfo.CELL).distance_to(here) > FREE_DISTANCE:
				drop.append(square)
		for key in drop:
			_free_square(key)


# --- Montana (Build 97) ------------------------------------------------------

func _read_montana_index() -> void:
	if not FileAccess.file_exists(MONTANA_FILE):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MONTANA_FILE))
	if not parsed is Dictionary:
		return
	montana = parsed
	_region_size = int(montana.get("region_size", 16))
	_sample_scale = float(montana.get("sample_scale", 40.0))
	_kinds = montana.get("kinds", ["yes"])
	for item in montana.get("regions", []):
		var region: Array = item
		_regions[Vector2i(int(region[0]), int(region[1]))] = true


## The region (16 x 16 squares) holding a square.
func _region_of(square: Vector2i) -> Vector2i:
	return Vector2i(floori(float(square.x) / _region_size), floori(float(square.y) / _region_size))


## Reads the nearest region within REGION_REACH of `here` not read yet (one a frame).
func _load_one_region_near(here: Vector2) -> void:
	if _regions.is_empty():
		return
	var span := MapInfo.CELL * _region_size
	var low := Vector2i(floori((here.x - REGION_REACH) / span), floori((here.y - REGION_REACH) / span))
	var high := Vector2i(floori((here.x + REGION_REACH) / span), floori((here.y + REGION_REACH) / span))
	var best := Vector2i.ZERO
	var best_distance := INF
	for rx in range(low.x, high.x + 1):
		for rz in range(low.y, high.y + 1):
			var region := Vector2i(rx, rz)
			if _loaded.has(region) or not _regions.has(region):
				continue
			var middle := (Vector2(region) + Vector2(0.5, 0.5)) * span
			var d := middle.distance_to(here)
			if d < best_distance:
				best_distance = d
				best = region
	if best_distance < INF:
		_load_region(best)


## Reads every region a circle reaches, at once (for the traffic's street maps).
func _load_regions_round(centre: Vector2, radius: float) -> void:
	if _regions.is_empty():
		return
	var span := MapInfo.CELL * _region_size
	for rx in range(floori((centre.x - radius) / span), floori((centre.x + radius) / span) + 1):
		for rz in range(floori((centre.y - radius) / span), floori((centre.y + radius) / span) + 1):
			var region := Vector2i(rx, rz)
			if _regions.has(region) and not _loaded.has(region):
				_load_region(region)


## One region's file: its road runs join roads.bin's, with their names, and
## its buildings wait packed until their square is built.
func _load_region(region: Vector2i) -> void:
	_loaded[region] = true
	var path := "%s%d_%d.bin" % [MONTANA_DIR, region.x, region.y]
	if not FileAccess.file_exists(path):
		return
	var packed := FileAccess.get_file_as_bytes(path)
	var data := packed.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	if data.size() < 24 or data.slice(0, 4).get_string_from_ascii() != "MTR1":
		push_warning("Montana region %s could not be read" % path)
		return
	var samples := data.decode_s32(8)
	var run_count := data.decode_s32(12)
	var square_count := data.decode_s32(16)
	var name_bytes := data.decode_s32(20)
	var at := 24
	var base := _samples.size() / 3
	_samples.append_array(data.slice(at, at + samples * 12).to_float32_array())
	at += samples * 12
	var runs := data.slice(at, at + run_count * 24).to_int32_array()
	at += run_count * 24
	var table := data.slice(at, at + square_count * 16).to_int32_array()
	at += square_count * 16
	var names := data.slice(at, at + name_bytes).get_string_from_utf8().split("\n")
	at += name_bytes
	var blob := data.slice(at)
	for index in range(0, runs.size(), 6):
		var square := Vector2i(runs[index], runs[index + 1])
		var name_id := runs[index + 5]
		var name: String = names[name_id] if name_id < names.size() else ""
		_add_run(square, [base + runs[index + 2], runs[index + 3], runs[index + 4], name])
	for index in range(0, table.size(), 4):
		var square := Vector2i(table[index], table[index + 1])
		_raw[square] = [blob, table[index + 2], table[index + 3]]
		_montana_squares[square] = true


## Unpacks a square's buildings into entries like world.json's (with a wall
## colour as a ninth item when the bake gave one).
func _unpack_buildings(square: Vector2i) -> void:
	var raw: Array = _raw[square]
	_raw.erase(square)
	var blob: PackedByteArray = raw[0]
	var at: int = raw[1]
	var list: Array = _buildings.get(square, [])
	for n in int(raw[2]):
		var corners := blob.decode_u16(at)
		var shade := blob.decode_u8(at + 2)
		var inside := blob.decode_u8(at + 3)
		var kind_id := blob.decode_u8(at + 4)
		var r := blob.decode_u8(at + 5)
		var g := blob.decode_u8(at + 6)
		var b := blob.decode_u8(at + 7)
		var base := blob.decode_float(at + 8)
		var top := blob.decode_float(at + 12)
		at += 16
		var outline: Array = []
		for c in corners:
			outline.append([blob.decode_s16(at) / _sample_scale, blob.decode_s16(at + 2) / _sample_scale])
			at += 4
		var kind: String = _kinds[kind_id] if kind_id < _kinds.size() else "yes"
		var entry: Array = [square.x, square.y, outline, base, top, shade, inside, kind]
		if r + g + b > 0:
			entry.append(Color8(r, g, b))
		list.append(entry)
	_buildings[square] = list


## The name of the road nearest a map position, within `reach` m, or "".
## For the street name on screen (game_hud.gd).
func road_name_at(at: Vector2, reach: float = 20.0) -> String:
	var square := Vector2i(floori(at.x / MapInfo.CELL), floori(at.y / MapInfo.CELL))
	var best := ""
	var best_distance := reach
	for sx in range(square.x - 1, square.x + 2):
		for sz in range(square.y - 1, square.y + 2):
			var here := Vector2i(sx, sz)
			if not _runs.has(here):
				continue
			var middle := (Vector2(here) + Vector2(0.5, 0.5)) * MapInfo.CELL
			var local := at - middle
			for item in _runs[here]:
				var run: Array = item
				if run.size() < 4 or str(run[3]) == "":
					continue
				var first: int = run[0]
				var count: int = run[1]
				for index in count - 1:
					var i := (first + index) * 3
					var a := Vector2(_samples[i], _samples[i + 2])
					var b := Vector2(_samples[i + 3], _samples[i + 5])
					var d := Geometry2D.get_closest_point_to_segment(local, a, b).distance_to(local)
					if d < best_distance:
						best_distance = d
						best = str(run[3])
	return best


func _free_square(square: Vector2i) -> void:
	_parts.erase(square)
	for index in range(_pending_parts.size() - 1, -1, -1):
		if (_pending_parts[index] as Array)[0] == square:
			_pending_parts.remove_at(index)
	for item in _built[square]:
		var node: Node = item
		node.queue_free()
	_built.erase(square)


## Streets of the far towns (far_land.json, Build 46): polylines in map
## metres, cut into runs per square like roads.bin's.
## Road centre lines within `radius` m of map point `centre`, for the
## police (police_plus.gd routes along them): each a PackedVector2Array of
## map x and z, every run in the 1 km squares that reach the circle. Kinds
## above `max_kind` (the narrowest tracks and paths) are left out.
func road_lines_near(centre: Vector2, radius: float, max_kind: int = 5) -> Array:
	_load_regions_round(centre, radius)
	var out: Array = []
	var low := Vector2i(floori((centre.x - radius) / MapInfo.CELL), floori((centre.y - radius) / MapInfo.CELL))
	var high := Vector2i(floori((centre.x + radius) / MapInfo.CELL), floori((centre.y + radius) / MapInfo.CELL))
	for sx in range(low.x, high.x + 1):
		for sz in range(low.y, high.y + 1):
			var square := Vector2i(sx, sz)
			if not _runs.has(square):
				continue
			var mx := (sx + 0.5) * MapInfo.CELL
			var mz := (sz + 0.5) * MapInfo.CELL
			for item in _runs[square]:
				var run: Array = item
				if int(run[2]) % 8 > max_kind:
					continue
				var first: int = run[0]
				var count: int = run[1]
				if count < 2 or (first + count) * 3 > _samples.size():
					continue
				var line := PackedVector2Array()
				line.resize(count)
				for index in count:
					var at := (first + index) * 3
					line[index] = Vector2(_samples[at] + mx, _samples[at + 2] + mz)
				out.append(line)
	return out


## Paved streets within `radius` m of map point `centre`, for the town
## traffic (town_traffic.gd): each [PackedVector3Array of map points with
## their heights, kind 0 (trunk) to `max_kind`].
func street_runs_near(centre: Vector2, radius: float, max_kind: int = 5) -> Array:
	_load_regions_round(centre, radius)
	var out: Array = []
	var low := Vector2i(floori((centre.x - radius) / MapInfo.CELL), floori((centre.y - radius) / MapInfo.CELL))
	var high := Vector2i(floori((centre.x + radius) / MapInfo.CELL), floori((centre.y + radius) / MapInfo.CELL))
	for sx in range(low.x, high.x + 1):
		for sz in range(low.y, high.y + 1):
			var square := Vector2i(sx, sz)
			if not _runs.has(square):
				continue
			var mx := (sx + 0.5) * MapInfo.CELL
			var mz := (sz + 0.5) * MapInfo.CELL
			for item in _runs[square]:
				var run: Array = item
				var code := int(run[2])
				if code >= 8 or code > max_kind:
					continue
				var first: int = run[0]
				var count: int = run[1]
				if count < 2 or (first + count) * 3 > _samples.size():
					continue
				var line := PackedVector3Array()
				line.resize(count)
				for index in count:
					var at := (first + index) * 3
					line[index] = Vector3(_samples[at] + mx, _samples[at + 1], _samples[at + 2] + mz)
				out.append([line, code])
	return out


func _add_far_roads(roads: Array) -> void:
	if roads.is_empty():
		return
	var extra := PackedFloat32Array()
	var base := _samples.size() / 3
	for item in roads:
		var road: Array = item
		var code := int(road[0])
		var points: Array = road[1]
		var square := Vector2i(2147483647, 0)
		var first := 0
		var count := 0
		for index in points.size():
			var p: Array = points[index]
			var here := Vector2i(floori(float(p[0]) / MapInfo.CELL), floori(float(p[2]) / MapInfo.CELL))
			if here != square:
				if count >= 2:
					_add_run(square, [first, count, code])
				square = here
				first = base + extra.size() / 3
				count = 0
				if index > 0:
					_add_sample(extra, points[index - 1], square)
					count += 1
			_add_sample(extra, p, square)
			count += 1
		if count >= 2:
			_add_run(square, [first, count, code])
	_samples.append_array(extra)


func _add_run(square: Vector2i, run: Array) -> void:
	if not _runs.has(square):
		_runs[square] = []
	(_runs[square] as Array).append(run)


static func _add_sample(into: PackedFloat32Array, point: Variant, square: Vector2i) -> void:
	var p: Array = point
	into.append(float(p[0]) - (square.x + 0.5) * MapInfo.CELL)
	into.append(float(p[1]))
	into.append(float(p[2]) - (square.y + 0.5) * MapInfo.CELL)


func _build_square(square: Vector2i) -> void:
	if _raw.has(square):
		_unpack_buildings(square)
	var nodes: Array = []
	var middle := Vector3((square.x + 0.5) * MapInfo.CELL, 0.0, (square.y + 0.5) * MapInfo.CELL)
	if _runs.has(square):
		var major := SurfaceTool.new()
		var minor := SurfaceTool.new()
		major.begin(Mesh.PRIMITIVE_TRIANGLES)
		minor.begin(Mesh.PRIMITIVE_TRIANGLES)
		var any_major := false
		var any_minor := false
		for item in _runs[square]:
			var run: Array = item
			var code: int = run[2]
			var kind := code % 8
			if kind <= 3:
				any_major = _road_ribbon(major, run, kind, code >= 8) or any_major
			else:
				any_minor = _road_ribbon(minor, run, kind, code >= 8) or any_minor
		if any_major:
			nodes.append(_add_mesh(major, middle, MapInfo.CELL * 0.5 + BUILD_DISTANCE, _road_look))
		if any_minor:
			nodes.append(_add_mesh(minor, middle, MINOR_ROAD_DISTANCE, _road_look))
	_built[square] = nodes
	if _buildings.has(square):
		var count := (_buildings[square] as Array).size()
		if _montana_squares.has(square) and count > BUILDINGS_PER_PASS:
			# Build 97: a dense Montana square (up to 1,600 buildings in a
			# city block of squares) is built a part a frame, not all at once.
			_build_buildings(square, 0, BUILDINGS_PER_PASS)
			_pending_parts.append([square, BUILDINGS_PER_PASS])
		else:
			_build_buildings(square, 0, count)


## Buildings `start` to `start + count` of a square: their walls and roofs in
## one mesh, solid in one body, with an occluder.
func _build_buildings(square: Vector2i, start: int, count: int) -> void:
	var nodes: Array = _built[square]
	var before := nodes.size()
	var middle := Vector3((square.x + 0.5) * MapInfo.CELL, 0.0, (square.y + 0.5) * MapInfo.CELL)
	if true:
		var walls := SurfaceTool.new()
		walls.begin(Mesh.PRIMITIVE_TRIANGLES)
		var body := StaticBody3D.new()
		body.physics_material_override = Units.world_surface()
		body.name = "Buildings_%d_%d" % [square.x, square.y] if start == 0 else "Buildings_%d_%d_%d" % [square.x, square.y, start]
		body.collision_layer = Units.LAYER_WORLD
		body.collision_mask = 0
		body.position = middle
		body.set_meta("structure", self)
		var drawn := 0
		var list: Array = _buildings[square]
		var end := mini(start + count, list.size())
		for index in range(start, end):
			var entry: Array = list[index]
			var key := Vector3i(square.x, square.y, index)
			if _fallen.has(key):
				drawn += _rubble(walls, entry)
			else:
				drawn += _building(walls, body, entry, key)
		if drawn > 0:
			nodes.append(_add_mesh(walls, middle, BUILD_DISTANCE + MapInfo.CELL * 0.5, _house_look))
			var occluder := _occluder(list, square, start, end)
			if occluder != null:
				occluder.position = middle
				add_child(occluder)
				nodes.append(occluder)
		if body.get_child_count() > 0:
			add_child(body)
			nodes.append(body)
		else:
			body.free()
	if _montana_squares.has(square):
		if not _parts.has(square):
			_parts[square] = {}
		(_parts[square] as Dictionary)[start] = nodes.slice(before)


## Build 67 (overhaul package 7): an occluder for a square's standing
## buildings, so what is behind them isn't drawn (occlusion culling). Each
## building over 5 m tall gives its walls, set 20 cm inside, and its roof;
## small sheds and fallen ones give nothing. Null when none qualifies.
const OCCLUDER_MIN_HEIGHT := 5.0
const OCCLUDER_INSET := 0.2


func _occluder(list: Array, square: Vector2i, start: int = 0, end: int = -1) -> OccluderInstance3D:
	var points := PackedVector3Array()
	var indices := PackedInt32Array()
	if end < 0:
		end = list.size()
	for index in range(start, end):
		var entry: Array = list[index]
		if _fallen.has(Vector3i(square.x, square.y, index)):
			continue
		var base := float(entry[3])
		var top := float(entry[4])
		if top - base < OCCLUDER_MIN_HEIGHT or (entry[2] as Array).size() < 3:
			continue
		var outline := PackedVector2Array()
		for item in entry[2]:
			var corner: Array = item
			outline.append(Vector2(float(corner[0]), float(corner[1])))
		var inner := Geometry2D.offset_polygon(outline, -OCCLUDER_INSET)
		if inner.is_empty():
			continue
		var ring: PackedVector2Array = inner[0]
		var first := points.size()
		for corner in ring:
			points.append(Vector3(corner.x, base, corner.y))
			points.append(Vector3(corner.x, top - OCCLUDER_INSET, corner.y))
		var n := ring.size()
		for i in n:
			var a := first + i * 2
			var b := first + ((i + 1) % n) * 2
			indices.append_array(PackedInt32Array([a, b, a + 1, b, b + 1, a + 1]))
		# The roof over the inset outline's top (triangulated, so an L-shaped
		# building's roof hides nothing outside it).
		var roof := Geometry2D.triangulate_polygon(ring)
		for corner in roof:
			indices.append(first + corner * 2 + 1)
	if indices.is_empty():
		return null
	var shape := ArrayOccluder3D.new()
	shape.set_arrays(points, indices)
	var occluder := OccluderInstance3D.new()
	occluder.name = "Occluder"
	occluder.occluder = shape
	return occluder


func _add_mesh(surface: SurfaceTool, middle: Vector3, distance: float, look: Material) -> MeshInstance3D:
	surface.generate_normals()
	var mesh := surface.commit()
	mesh.surface_set_material(0, look)
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.position = middle
	instance.visibility_range_end = distance
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
	return instance


## One stretch of road as a flat ribbon through its samples. Bigger roads sit
## a few millimetres higher, so they show on top where roads cross.
func _road_ribbon(surface: SurfaceTool, run: Array, kind: int, unpaved: bool) -> bool:
	var first: int = run[0]
	var count: int = run[1]
	if count < 2 or (first + count) * 3 > _samples.size():
		return false
	var half: float = WIDTHS[kind] * 0.5
	var lift := (7 - kind) * 0.012
	var color := GRAVEL if unpaved else ASPHALT
	var points: Array = []
	for index in count:
		var at := (first + index) * 3
		points.append(Vector3(_samples[at], _samples[at + 1] + lift, _samples[at + 2]))
	var lefts: Array = []
	var rights: Array = []
	for index in count:
		var before: Vector3 = points[maxi(index - 1, 0)]
		var after: Vector3 = points[mini(index + 1, count - 1)]
		var along := Vector2(after.x - before.x, after.z - before.z)
		if along.length() < 0.001:
			along = Vector2(1.0, 0.0)
		along = along.normalized()
		var side := Vector3(-along.y, 0.0, along.x) * half
		var middle: Vector3 = points[index]
		lefts.append(middle - side)
		rights.append(middle + side)
	surface.set_color(color)
	for index in count - 1:
		_quad(surface, lefts[index], rights[index], rights[index + 1], lefts[index + 1])
	# A dashed yellow centre line on paved highways.
	if kind <= 1 and not unpaved:
		surface.set_color(LINE)
		for index in range(0, count - 1, 2):
			var a: Vector3 = points[index] + Vector3(0.0, 0.03, 0.0)
			var b: Vector3 = points[index + 1] + Vector3(0.0, 0.03, 0.0)
			var flat := Vector2(b.x - a.x, b.z - a.z)
			if flat.length() < 0.01:
				continue
			flat = flat.normalized() * 0.12
			var side := Vector3(-flat.y, 0.0, flat.x)
			_quad(surface, a - side, a + side, b + side, b - side)
		surface.set_color(color)
	return true


func _quad(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	for corner in [a, b, c, a, c, d]:
		surface.add_vertex(corner)


## One building: its outline raised from `base` to `top`, with a flat roof.
## Inside the wall it is solid. Returns 1 if it drew anything, else 0.
func _building(surface: SurfaceTool, body: StaticBody3D, entry: Array, key: Vector3i) -> int:
	var outline := PackedVector2Array()
	for item in entry[2]:
		var corner: Array = item
		outline.append(Vector2(float(corner[0]), float(corner[1])))
	if outline.size() < 3:
		return 0
	var base := float(entry[3])
	var top := float(entry[4])
	var shade := int(entry[5])
	var kind := str(entry[7]) if entry.size() > 7 else "yes"
	var wall_color: Color = WALLS[shade % WALLS.size()]
	if BIG_KINDS.has(kind):
		wall_color = Color(0.62, 0.64, 0.66)
	elif kind == "school" or kind == "church":
		wall_color = Color(0.62, 0.32, 0.26)
	if entry.size() > 8 and entry[8] is Color:
		wall_color = entry[8]   # Build 97: brick downtowns, red barns, metal sheds
	var roof_color: Color = ROOFS[shade % ROOFS.size()]
	surface.set_color(wall_color)
	for index in outline.size():
		var a := outline[index]
		var b := outline[(index + 1) % outline.size()]
		_quad(surface, Vector3(a.x, base, a.y), Vector3(b.x, base, b.y), Vector3(b.x, top, b.y), Vector3(a.x, top, a.y))
	_windows(surface, outline, base, top, kind, shade)
	surface.set_color(roof_color)
	if outline.size() == 4 and PITCHED_KINDS.has(kind) and top - base < 12.0 and _pitched_roof(surface, outline, top):
		pass
	else:
		_flat_roof(surface, outline, top, roof_color)
	if int(entry[6]) == 0:
		return 1
	for piece in Geometry2D.decompose_polygon_in_convex(outline):
		var part: PackedVector2Array = piece
		if part.size() < 3:
			continue
		var points := PackedVector3Array()
		for corner in part:
			points.append(Vector3(corner.x, base, corner.y))
			points.append(Vector3(corner.x, top, corner.y))
		var shape := ConvexPolygonShape3D.new()
		shape.points = points
		var collider := CollisionShape3D.new()
		collider.shape = shape
		collider.set_meta("piece", key)
		body.add_child(collider)
	return 1


## Windows in rows, one row a storey, across every wall long enough, and a
## door in the middle of the longest wall. They stand 3 cm proud of the wall.
func _windows(surface: SurfaceTool, outline: PackedVector2Array, base: float, top: float, kind: String, shade: int) -> void:
	var turn := 1.0 if _signed_area(outline) > 0.0 else -1.0
	var storeys := clampi(int((top - base) / FLOOR_HEIGHT), 1, 40)
	var big := BIG_KINDS.has(kind)
	var longest := -1
	var longest_length := 0.0
	for index in outline.size():
		var length := outline[index].distance_to(outline[(index + 1) % outline.size()])
		if length > longest_length:
			longest_length = length
			longest = index
	for index in outline.size():
		var a := outline[index]
		var b := outline[(index + 1) % outline.size()]
		var along := b - a
		var length := along.length()
		if length < 2.5:
			continue
		var direction := along / length
		var out2 := Vector2(direction.y, -direction.x) * turn * 0.03
		var out := Vector3(out2.x, 0.0, out2.y)
		var count := int(length / WINDOW_EVERY)
		var wide := 1.1 if not big else 2.2
		var tall := 1.3 if not big else 1.0
		for storey in storeys:
			var sill := base + storey * FLOOR_HEIGHT + (0.9 if not big else 1.6)
			if sill + tall > top - 0.3:
				break
			for slot in count:
				var middle := a + direction * ((slot + 0.5) * length / count)
				if index == longest and storey == 0 and slot == floori(count / 2.0):
					continue   # the door goes here
				if big and (slot + shade) % 3 == 2:
					continue   # warehouses have fewer windows
				var left := middle - direction * wide * 0.5
				var right := middle + direction * wide * 0.5
				surface.set_color(GLASS)
				_quad(surface, Vector3(left.x, sill, left.y) + out, Vector3(right.x, sill, right.y) + out,
						Vector3(right.x, sill + tall, right.y) + out, Vector3(left.x, sill + tall, left.y) + out)
	if longest >= 0 and longest_length >= 2.5:
		var a := outline[longest]
		var b := outline[(longest + 1) % outline.size()]
		var direction := (b - a).normalized()
		var out2 := Vector2(direction.y, -direction.x) * turn * 0.04
		var out := Vector3(out2.x, 0.0, out2.y)
		var count := maxi(int(longest_length / WINDOW_EVERY), 1)
		var middle := a + direction * ((floori(count / 2.0) + 0.5) * longest_length / count)
		var wide := 1.0 if not big else 4.0
		var tall := minf(2.1 if not big else 3.6, top - base - 0.2)
		var left := middle - direction * wide * 0.5
		var right := middle + direction * wide * 0.5
		surface.set_color(DOOR if not big else Color(0.45, 0.47, 0.5))
		_quad(surface, Vector3(left.x, base, left.y) + out, Vector3(right.x, base, right.y) + out,
				Vector3(right.x, base + tall, right.y) + out, Vector3(left.x, base + tall, left.y) + out)


static func _signed_area(outline: PackedVector2Array) -> float:
	var total := 0.0
	for index in outline.size():
		var a := outline[index]
		var b := outline[(index + 1) % outline.size()]
		total += a.x * b.y - b.x * a.y
	return total * 0.5


## A gabled roof over a four-cornered house: the ridge along its longer
## side, rising a third of its width, overhanging 30 cm, with gable ends.
## Returns false if the outline is too far from a rectangle.
func _pitched_roof(surface: SurfaceTool, outline: PackedVector2Array, top: float) -> bool:
	var a := outline[0]
	var b := outline[1]
	var c := outline[2]
	var d := outline[3]
	if absf((b - a).dot(c - b)) > 0.2 * (b - a).length() * (c - b).length():
		return false
	# Long sides a-b and d-c, or b-c and a-d.
	if (b - a).length() < (c - b).length():
		var keep := a
		a = b
		b = c
		c = d
		d = keep
	var width := (d - a).length()
	var rise := width / 3.0
	var across := (d - a).normalized() * 0.3
	var along := (b - a).normalized() * 0.3
	var a2 := a - across - along
	var b2 := b - across + along
	var c2 := c + across + along
	var d2 := d + across - along
	var ridge_a := (a + d) * 0.5 - along
	var ridge_b := (b + c) * 0.5 + along
	var eave := top - 0.15
	_quad(surface, Vector3(a2.x, eave, a2.y), Vector3(b2.x, eave, b2.y), Vector3(ridge_b.x, top + rise, ridge_b.y), Vector3(ridge_a.x, top + rise, ridge_a.y))
	_quad(surface, Vector3(c2.x, eave, c2.y), Vector3(d2.x, eave, d2.y), Vector3(ridge_a.x, top + rise, ridge_a.y), Vector3(ridge_b.x, top + rise, ridge_b.y))
	# Undersides, so the roof isn't see-through from below.
	_quad(surface, Vector3(ridge_a.x, top + rise - 0.1, ridge_a.y), Vector3(ridge_b.x, top + rise - 0.1, ridge_b.y), Vector3(b2.x, eave - 0.1, b2.y), Vector3(a2.x, eave - 0.1, a2.y))
	_quad(surface, Vector3(ridge_b.x, top + rise - 0.1, ridge_b.y), Vector3(ridge_a.x, top + rise - 0.1, ridge_a.y), Vector3(d2.x, eave - 0.1, d2.y), Vector3(c2.x, eave - 0.1, c2.y))
	# The gable ends, in the wall colour's trim.
	surface.set_color(TRIM)
	var mid_a := (a + d) * 0.5
	var mid_b := (b + c) * 0.5
	for triangle in [[a, d, mid_a], [c, b, mid_b]]:
		var p: Vector2 = triangle[0]
		var q: Vector2 = triangle[1]
		var r: Vector2 = triangle[2]
		for corner in [Vector3(p.x, top, p.y), Vector3(q.x, top, q.y), Vector3(r.x, top + rise, r.y)]:
			surface.add_vertex(corner)
		for corner in [Vector3(q.x, top, q.y), Vector3(p.x, top, p.y), Vector3(r.x, top + rise, r.y)]:
			surface.add_vertex(corner)
	return true


## A flat roof with a low parapet round its edge.
func _flat_roof(surface: SurfaceTool, outline: PackedVector2Array, top: float, roof_color: Color) -> void:
	surface.set_color(roof_color)
	var triangles := Geometry2D.triangulate_polygon(outline)
	if triangles.is_empty():
		# An outline that crosses itself: fan out from the first corner.
		for index in range(1, outline.size() - 1):
			triangles.append_array(PackedInt32Array([0, index, index + 1]))
	for index in triangles:
		var corner := outline[index]
		surface.add_vertex(Vector3(corner.x, top, corner.y))
	surface.set_color(roof_color.lightened(0.15))
	for index in outline.size():
		var a := outline[index]
		var b := outline[(index + 1) % outline.size()]
		_quad(surface, Vector3(a.x, top, a.y), Vector3(b.x, top, b.y), Vector3(b.x, top + 0.5, b.y), Vector3(a.x, top + 0.5, a.y))
		_quad(surface, Vector3(b.x, top, b.y), Vector3(a.x, top, a.y), Vector3(a.x, top + 0.5, a.y), Vector3(b.x, top + 0.5, b.y))


## What is left of a building brought down: a low heap on its outline.
func _rubble(surface: SurfaceTool, entry: Array) -> int:
	var outline := PackedVector2Array()
	for item in entry[2]:
		var corner: Array = item
		outline.append(Vector2(float(corner[0]), float(corner[1])))
	if outline.size() < 3:
		return 0
	var base := float(entry[3]) + 0.6
	var top := base + clampf((float(entry[4]) - base) * 0.15, 0.4, 2.5)
	var middle := Vector2.ZERO
	for corner in outline:
		middle += corner
	middle /= outline.size()
	surface.set_color(RUBBLE)
	# Sloping sides up to a smaller top, so it reads as a heap.
	for index in outline.size():
		var a := outline[index]
		var b := outline[(index + 1) % outline.size()]
		var a_top := middle.lerp(a, 0.6)
		var b_top := middle.lerp(b, 0.6)
		_quad(surface, Vector3(a.x, base - 0.6, a.y), Vector3(b.x, base - 0.6, b.y),
				Vector3(b_top.x, top, b_top.y), Vector3(a_top.x, top, a_top.y))
		for corner in [middle, b_top, a_top]:
			var spot: Vector2 = corner
			surface.add_vertex(Vector3(spot.x, top, spot.y))
	return 1


# --- Damage ------------------------------------------------------------------

## How much health a building starts with: the space it encloses, by what it
## is built of.
func max_health(entry: Array) -> float:
	var outline: Array = entry[2]
	var area := 0.0
	for index in outline.size():
		var a: Array = outline[index]
		var b: Array = outline[(index + 1) % outline.size()]
		area += float(a[0]) * float(b[1]) - float(b[0]) * float(a[1])
	var volume := absf(area) * 0.5 * maxf(float(entry[4]) - float(entry[3]) - 0.6, 1.0)
	return minf(volume * float(HP_PER_M3[material_of(entry)]), MAX_HP)


func material_of(entry: Array) -> String:
	var kind := str(entry[7]) if entry.size() > 7 else "yes"
	if BRICK_KINDS.has(kind):
		return "brick"
	if CONCRETE_KINDS.has(kind):
		return "concrete"
	return "wood"


## The building a ray hit, or null if it was not one of these.
func _piece(collider: Object, shape: int) -> Variant:
	var body := collider as StaticBody3D
	if body == null or shape < 0 or not body.has_meta("structure") or body.get_meta("structure") != self:
		return null
	var owner_id := body.shape_find_owner(shape)
	var node := body.shape_owner_get_owner(owner_id) as Node
	if node == null or not node.has_meta("piece"):
		return null
	return node.get_meta("piece")


func _entry(key: Vector3i) -> Array:
	var list: Array = _buildings.get(Vector2i(key.x, key.y), [])
	return list[key.z] if key.z < list.size() else []


func _health(key: Vector3i) -> float:
	if _fallen.has(key):
		return 0.0
	if _hp.has(key):
		return _hp[key]
	var entry := _entry(key)
	return max_health(entry) if not entry.is_empty() else 0.0


## Health left in what a ray hit, or -1 if it is not a building of the towns.
func piece_health(collider: Object, shape: int) -> float:
	var key: Variant = _piece(collider, shape)
	if key == null:
		return -1.0
	return _health(key)


## A name for what a ray hit, so a shell does not hit the same thing twice.
func piece_id(collider: Object, shape: int) -> String:
	var key: Variant = _piece(collider, shape)
	return "" if key == null else "town %s" % str(key)


## Takes health from the building a ray hit. Returns where it stood (in the
## world) if that brought it down, else an empty array.
func damage_piece(collider: Object, shape: int, amount: float) -> Array:
	var key: Variant = _piece(collider, shape)
	if key == null:
		return []
	return _damage(key, amount)


func _damage(key: Vector3i, amount: float) -> Array:
	if _fallen.has(key) or amount <= 0.0:
		return []
	var left := _health(key) - amount
	if left > 0.0:
		_hp[key] = left
		return []
	_fallen[key] = true
	_hp.erase(key)
	var square := Vector2i(key.x, key.y)
	if _montana_squares.has(square):
		# Build 97: only the part of the square it was built in.
		var count := (_buildings.get(square, []) as Array).size()
		var first := 0 if count <= BUILDINGS_PER_PASS else key.z - key.z % BUILDINGS_PER_PASS
		_dirty_parts[Vector3i(square.x, square.y, first)] = true
	else:
		_dirty[square] = true
	# Take its walls out of the way at once.
	for item in _built.get(square, []):
		var node: Node = item
		if node is StaticBody3D:
			for child in node.get_children():
				if child.has_meta("piece") and child.get_meta("piece") == key:
					(child as CollisionShape3D).disabled = true
	var entry := _entry(key)
	var middle := _middle(square, entry)
	return [to_global(Vector3(middle.x, (float(entry[3]) + float(entry[4])) * 0.5, middle.y))]


## The middle of a building in map metres (x, z).
func _middle(square: Vector2i, entry: Array) -> Vector2:
	var sum := Vector2.ZERO
	var outline: Array = entry[2]
	for item in outline:
		var corner: Array = item
		sum += Vector2(float(corner[0]), float(corner[1]))
	sum /= maxf(outline.size(), 1.0)
	return sum + (Vector2(square) + Vector2(0.5, 0.5)) * MapInfo.CELL


## A blast at `centre` (in the world): every building within `radius` takes
## `peak` x (1 - distance / radius), the distance measured to its nearest
## side, roughly. Returns where each one it brought down stood.
func blast(centre: Vector3, radius: float, peak: float) -> Array:
	var fell: Array = []
	var at := to_local(centre)
	var low := Vector2i(floori((at.x - radius - 200.0) / MapInfo.CELL), floori((at.z - radius - 200.0) / MapInfo.CELL))
	var high := Vector2i(floori((at.x + radius + 200.0) / MapInfo.CELL), floori((at.z + radius + 200.0) / MapInfo.CELL))
	for sx in range(low.x, high.x + 1):
		for sz in range(low.y, high.y + 1):
			var square := Vector2i(sx, sz)
			var list: Array = _buildings.get(square, [])
			var square_middle := (Vector2(square) + Vector2(0.5, 0.5)) * MapInfo.CELL
			for index in list.size():
				var entry: Array = list[index]
				var key := Vector3i(sx, sz, index)
				if _fallen.has(key):
					continue
				var middle := _middle(square, entry)
				var flat := Vector2(at.x, at.z).distance_to(middle)
				if flat > radius + 200.0:
					continue
				var reach := 0.0
				for item in entry[2]:
					var corner: Array = item
					reach = maxf(reach, (Vector2(float(corner[0]), float(corner[1])) + square_middle).distance_to(middle))
				var below := maxf(float(entry[3]) - at.y, 0.0) + maxf(at.y - float(entry[4]), 0.0)
				var distance := Vector2(maxf(flat - reach, 0.0), below).length()
				if distance >= radius:
					continue
				fell.append_array(_damage(key, peak * (1.0 - distance / radius)))
	return fell


## Puts every building back up, for a new spawn.
func reset_damage() -> void:
	for key in _fallen:
		var spot: Vector3i = key
		_dirty[Vector2i(spot.x, spot.y)] = true
	_fallen.clear()
	_hp.clear()


## Every paved highway as lines of map points (motorways, trunk and primary
## roads), for traffic and car races to drive along. Runs are joined where
## one ends on the first point of the next.
func highway_lines() -> Array:
	var lines: Array = []
	for key in _runs:
		var square: Vector2i = key
		var middle := (Vector2(square) + Vector2(0.5, 0.5)) * MapInfo.CELL
		for item in _runs[square]:
			var run: Array = item
			var code: int = run[2]
			if code % 8 > 2 or code >= 8:
				continue
			var line := PackedVector3Array()
			for index in int(run[1]):
				var at := (int(run[0]) + index) * 3
				if at + 2 >= _samples.size():
					break
				line.append(Vector3(_samples[at] + middle.x, _samples[at + 1], _samples[at + 2] + middle.y))
			if line.size() >= 2:
				lines.append(line)
	return lines


## Bridges: a solid concrete deck along each span, on piers down into the water.
func _build_bridges(spans: Array) -> void:
	if spans.is_empty():
		return
	var body := StaticBody3D.new()
	body.physics_material_override = Units.world_surface()
	body.name = "Bridges"
	body.collision_layer = Units.LAYER_WORLD
	body.collision_mask = 0
	add_child(body)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_color(Color(0.66, 0.66, 0.64))
	for item in spans:
		var span: Array = item
		var a := Vector3(float(span[0]), float(span[1]), float(span[2]))
		var b := Vector3(float(span[3]), float(span[4]), float(span[5]))
		var width := float(span[6]) + 2.0
		var length := a.distance_to(b)
		if length < 0.1:
			continue
		var along := (b - a) / length
		var side := Vector3(-along.z, 0.0, along.x).normalized()
		var up := side.cross(along).normalized()
		var turn := Basis(side, up, -along)
		var place := Transform3D(turn, (a + b) * 0.5 - up * 0.45)
		var size := Vector3(width, 0.8, length + 0.5)
		var shape := BoxShape3D.new()
		shape.size = size
		var collider := CollisionShape3D.new()
		collider.shape = shape
		collider.transform = place
		body.add_child(collider)
		_box(surface, place, size)
		# A pier under the start of each span.
		var pier := Transform3D(Basis.IDENTITY, Vector3(a.x, (a.y + MapInfo.LAKE_Y) * 0.5 - 6.0, a.z))
		_box(surface, pier, Vector3(1.6, a.y - MapInfo.LAKE_Y + 12.0, 1.6))
	surface.generate_normals()
	var mesh := surface.commit()
	mesh.surface_set_material(0, _house_look)
	var drawn := MeshInstance3D.new()
	drawn.mesh = mesh
	body.add_child(drawn)


func _solid_box(body: StaticBody3D, surface: SurfaceTool, place: Transform3D, size: Vector3) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var collider := CollisionShape3D.new()
	collider.shape = shape
	collider.transform = place
	body.add_child(collider)
	_box(surface, place, size)


func _box(surface: SurfaceTool, place: Transform3D, size: Vector3) -> void:
	var h := size * 0.5
	var c := []
	for corner in [Vector3(-1, -1, -1), Vector3(1, -1, -1), Vector3(1, 1, -1), Vector3(-1, 1, -1),
			Vector3(-1, -1, 1), Vector3(1, -1, 1), Vector3(1, 1, 1), Vector3(-1, 1, 1)]:
		c.append(place * (corner * h))
	for face in [[0, 1, 2, 3], [5, 4, 7, 6], [4, 0, 3, 7], [1, 5, 6, 2], [3, 2, 6, 7], [4, 5, 1, 0]]:
		_quad(surface, c[face[0]], c[face[1]], c[face[2]], c[face[3]])
