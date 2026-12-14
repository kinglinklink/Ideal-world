extends Node3D
## The far land beyond the lake map (Build 46, tools/bake_far_land.py): the
## lakes and rivers of the Flathead Valley at their real heights, and a far
## look of the new towns.
##
## The towns' streets and buildings, the airports and US 93 are drawn by
## towns.gd, landmarks.gd and highways.gd from what merge_into() adds to the
## map's data; the trees by forest.gd from the far terrain's woods. This
## script draws the water: each lake is one flat mesh at its level, built
## from runs of the far terrain's samples and reaching a little under the
## shore; each river a ribbon falling down its valley, in stretches of about
## 2 km that are only drawn within RIVER_RANGE.
##
## Level of detail: each new town also gets a plain block model of its bigger
## buildings, drawn only from TOWN_FAR_BEGIN to TOWN_FAR_END, where the full
## town (BUILD_DISTANCE in towns.gd) isn't, so a town reads from the air
## without costing anything close to.

const MapInfo = preload("res://scripts/map_info.gd")
const FILE := "res://map_data/far_land.json"
const WATER_SHADER = preload("res://shaders/far_water.gdshader")

const LAKE_RANGE := 60000.0
const RIVER_RANGE := 14000.0
const RIVER_STRETCH := 100          # points (20 m apart) to a river mesh
const TOWN_FAR_BEGIN := 3000.0
const TOWN_FAR_END := 22000.0

var data: Dictionary = {}
var lakes: Array = []      # [name, level (game y), centre Vector2, box Rect2]
## Build 60: where each far lake's water lies, for floating on it: per lake
## {"level", "box", "z0" (the first row's middle), "spacing", "rows":
## {row: PackedFloat32Array of x0, x1 pairs}}.
var _water: Array = []
var highest_level := -INF   # the highest far lake's surface (game y)
var _water_look: ShaderMaterial


## Reads far_land.json and adds its runways, buildings, streets and town
## names to the map's data, before the towns, landmarks and mini map read it.
static func merge_into(world: Dictionary) -> Dictionary:
	if not FileAccess.file_exists(FILE):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(FILE))
	if not parsed is Dictionary:
		return {}
	var far: Dictionary = parsed
	var runways: Array = world.get("runways", [])
	runways.append_array(far.get("runways", []))
	world["runways"] = runways
	var towns: Dictionary = world.get("towns", {})
	var buildings: Array = towns.get("buildings", [])
	buildings.append_array(far.get("buildings", []))
	towns["buildings"] = buildings
	world["towns"] = towns
	var names: Array = world.get("town_names", [])
	names.append_array(far.get("town_names", []))
	world["town_names"] = names
	world["far_roads"] = far.get("roads", [])
	return far


func setup(far: Dictionary) -> void:
	data = far
	_water_look = ShaderMaterial.new()
	_water_look.shader = WATER_SHADER
	var origin: Array = data.get("far_origin", [MapInfo.FAR_ORIGIN.x, MapInfo.FAR_ORIGIN.y])
	var spacing := float(data.get("far_spacing", MapInfo.FAR_SPACING))
	for item in data.get("lakes", []):
		_lake(item, Vector2(float(origin[0]), float(origin[1])), spacing)
	for item in data.get("rivers", []):
		_river(item)
	_town_blocks(data.get("buildings", []), data.get("town_names", []))


## The water level at a map position, or NAN where none of the far lakes is.
## Exact to the lake's own outline (its runs of samples), so the shore and
## the land in a lake's box are dry.
func lake_level(x: float, z: float) -> float:
	var at := Vector2(x, z)
	for item in _water:
		var lake: Dictionary = item
		if not (lake["box"] as Rect2).has_point(at):
			continue
		var row := int(floor((z - float(lake["z0"])) / float(lake["spacing"]) + 0.5))
		var spans: Variant = (lake["rows"] as Dictionary).get(row)
		if spans == null:
			continue
		var pairs: PackedFloat32Array = spans
		for k in range(0, pairs.size(), 2):
			if x >= pairs[k] and x <= pairs[k + 1]:
				return float(lake["level"])
	return NAN


## The longest straight stretch of open water on a far lake, west to east,
## for landing on: [start Vector2, end Vector2] in map x, z, kept 60 m in
## from the shore at each end and set on a row with water rows either side.
## Empty if there is no such lake.
func water_lane(lake_name_wanted: String) -> Array:
	for index in lakes.size():
		var lake: Array = lakes[index]
		if str(lake[0]) != lake_name_wanted:
			continue
		var water: Dictionary = _water[index]
		var rows: Dictionary = water["rows"]
		var best := []
		var best_length := 0.0
		for key in rows:
			var row: int = key
			if not rows.has(row - 2) or not rows.has(row + 2):
				continue   # a lane needs room either side
			var pairs: PackedFloat32Array = rows[row]
			for k in range(0, pairs.size(), 2):
				var a := pairs[k] + 60.0
				var b := pairs[k + 1] - 60.0
				var z := float(water["z0"]) + float(row) * float(water["spacing"])
				# Only as far as the rows beside it are wet too.
				while a < b and (is_nan(lake_level(a, z - 64.0)) or is_nan(lake_level(a, z + 64.0))):
					a += 32.0
				while b > a and (is_nan(lake_level(b, z - 64.0)) or is_nan(lake_level(b, z + 64.0))):
					b -= 32.0
				if b - a > best_length:
					best_length = b - a
					best = [Vector2(a, z), Vector2(b, z)]
		return best
	return []


## The name of the far lake at a map position, or "".
func lake_name(x: float, z: float) -> String:
	var level := lake_level(x, z)
	if is_nan(level):
		return ""
	for item in lakes:
		var lake: Array = item
		if (lake[3] as Rect2).has_point(Vector2(x, z)) and is_equal_approx(float(lake[1]), level):
			return str(lake[0])
	return ""


func _lake(item: Dictionary, origin: Vector2, spacing: float) -> void:
	var level := float(item["level"])
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_normal(Vector3.UP)
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	var rows := {}
	for r in item["runs"]:
		var run: Array = r
		var z0 := origin.y + (float(run[0]) - 0.5) * spacing
		var z1 := z0 + spacing
		var x0 := origin.x + (float(run[1]) - 0.5) * spacing
		var x1 := origin.x + (float(run[2]) + 0.5) * spacing
		var spans: PackedFloat32Array = rows.get(int(run[0]), PackedFloat32Array())
		spans.append(x0)
		spans.append(x1)
		rows[int(run[0])] = spans
		var a := Vector3(x0, level, z0)
		var b := Vector3(x1, level, z0)
		var c := Vector3(x1, level, z1)
		var d := Vector3(x0, level, z1)
		for corner in [a, b, c, a, c, d]:
			surface.set_uv(Vector2((corner as Vector3).x, (corner as Vector3).z) / 40.0)
			surface.add_vertex(corner)
		low = Vector2(minf(low.x, x0), minf(low.y, z0))
		high = Vector2(maxf(high.x, x1), maxf(high.y, z1))
	var mesh := surface.commit()
	if mesh == null or mesh.get_surface_count() == 0:
		return
	mesh.surface_set_material(0, _water_look)
	var instance := MeshInstance3D.new()
	instance.name = str(item["name"]).replace(" ", "")
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.visibility_range_end = LAKE_RANGE
	add_child(instance)
	lakes.append([str(item["name"]), level, (low + high) * 0.5, Rect2(low, high - low)])
	_water.append({"level": level, "box": Rect2(low, high - low), "z0": origin.y, "spacing": spacing, "rows": rows})
	highest_level = maxf(highest_level, level)


func _river(item: Dictionary) -> void:
	var points: Array = item["points"]
	var half := float(item["width"]) * 0.5
	var n := points.size()
	var first := 0
	while first < n - 1:
		var last := mini(first + RIVER_STRETCH, n - 1)
		var surface := SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		surface.set_normal(Vector3.UP)
		var middle := _point(points[(first + last) / 2])
		var lefts: Array = []
		var rights: Array = []
		var travelled: Array = []
		var along_total := 0.0
		for i in range(first, last + 1):
			var here := _point(points[i])
			var before := _point(points[maxi(i - 1, 0)])
			var after := _point(points[mini(i + 1, n - 1)])
			var along := Vector2(after.x - before.x, after.z - before.z).normalized()
			var side := Vector3(-along.y, 0.0, along.x) * half
			lefts.append(here - side - middle)
			rights.append(here + side - middle)
			if i > first:
				along_total += here.distance_to(_point(points[i - 1]))
			travelled.append(along_total)
		for k in lefts.size() - 1:
			var a: Vector3 = lefts[k]
			var b: Vector3 = rights[k]
			var c: Vector3 = rights[k + 1]
			var d: Vector3 = lefts[k + 1]
			var v0: float = travelled[k] / 40.0
			var v1: float = travelled[k + 1] / 40.0
			for pair in [[a, Vector2(0.0, v0)], [b, Vector2(1.0, v0)], [c, Vector2(1.0, v1)],
					[a, Vector2(0.0, v0)], [c, Vector2(1.0, v1)], [d, Vector2(0.0, v1)]]:
				surface.set_uv((pair[1] as Vector2) * Vector2(half / 20.0, 1.0))
				surface.add_vertex(pair[0])
		var mesh := surface.commit()
		mesh.surface_set_material(0, _water_look)
		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		instance.position = middle
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		instance.visibility_range_end = RIVER_RANGE
		add_child(instance)
		first = last


static func _point(value: Variant) -> Vector3:
	var a: Array = value
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


## The far look of each new town: its bigger buildings as plain blocks.
func _town_blocks(buildings: Array, names: Array) -> void:
	if names.is_empty():
		return
	var look := StandardMaterial3D.new()
	look.vertex_color_use_as_albedo = true
	look.roughness = 0.9
	var groups: Dictionary = {}
	for item in buildings:
		var entry: Array = item
		var outline: Array = entry[2]
		if outline.size() < 3:
			continue
		var middle := Vector2((int(entry[0]) + 0.5) * MapInfo.CELL, (int(entry[1]) + 0.5) * MapInfo.CELL)
		var low := Vector2(INF, INF)
		var high := Vector2(-INF, -INF)
		for c in outline:
			var corner: Array = c
			low = Vector2(minf(low.x, float(corner[0])), minf(low.y, float(corner[1])))
			high = Vector2(maxf(high.x, float(corner[0])), maxf(high.y, float(corner[1])))
		var area := (high.x - low.x) * (high.y - low.y)
		# Houses thinned to one in three; the bigger buildings all kept.
		if area < 160.0 and (int(entry[0]) * 31 + outline.size() + int(float(entry[3]) * 10.0)) % 3 != 0:
			continue
		var at := middle + (low + high) * 0.5
		var nearest := 0
		var best := INF
		for index in names.size():
			var spot: Array = (names[index] as Dictionary)["at"]
			var gap := at.distance_squared_to(Vector2(float(spot[0]), float(spot[1])))
			if gap < best:
				best = gap
				nearest = index
		if not groups.has(nearest):
			var tool := SurfaceTool.new()
			tool.begin(Mesh.PRIMITIVE_TRIANGLES)
			groups[nearest] = tool
		var surface: SurfaceTool = groups[nearest]
		var base := float(entry[3])
		var top := float(entry[4])
		var shade := 0.6 + 0.08 * float(int(entry[5]) % 5)
		surface.set_color(Color(shade, shade * 0.97, shade * 0.92))
		var spot_at: Array = (names[nearest] as Dictionary)["at"]
		var town_middle := Vector2(float(spot_at[0]), float(spot_at[1]))
		var o := middle - town_middle
		var p := [Vector3(low.x + o.x, base, low.y + o.y), Vector3(high.x + o.x, base, low.y + o.y),
				Vector3(high.x + o.x, base, high.y + o.y), Vector3(low.x + o.x, base, high.y + o.y)]
		var q := [p[0] + Vector3(0, top - base, 0), p[1] + Vector3(0, top - base, 0),
				p[2] + Vector3(0, top - base, 0), p[3] + Vector3(0, top - base, 0)]
		for k in 4:
			var j := (k + 1) % 4
			for corner in [p[k], p[j], q[j], p[k], q[j], q[k]]:
				surface.add_vertex(corner)
		for corner in [q[0], q[1], q[2], q[0], q[2], q[3]]:
			surface.add_vertex(corner)
	for key in groups:
		var surface: SurfaceTool = groups[key]
		surface.generate_normals()
		var mesh := surface.commit()
		mesh.surface_set_material(0, look)
		var instance := MeshInstance3D.new()
		instance.name = "TownFar_%s" % str((names[key] as Dictionary)["name"]).replace(" ", "")
		instance.mesh = mesh
		var spot_at: Array = (names[key] as Dictionary)["at"]
		instance.position = Vector3(float(spot_at[0]), 0.0, float(spot_at[1]))
		instance.visibility_range_begin = TOWN_FAR_BEGIN
		instance.visibility_range_end = TOWN_FAR_END
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(instance)
