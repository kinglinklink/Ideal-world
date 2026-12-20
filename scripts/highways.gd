extends Node3D
## The highways (tools/highways.py): an eight-lane divided highway all the
## way round the lake, four lanes each way with a concrete barrier down the
## middle, and a four-lane road from beside the build pad over a tall
## cable-stayed bridge to it on the north shore.
##
## Each highway is drawn in stretches of CHUNK points (about 640 m). Near
## the camera a stretch is built in full: asphalt, lane markings, the
## barrier, overhead signs, and solid, a smooth surface of its own to drive
## on (the ground is graded just under it). Further off every stretch is a
## plain ribbon, so the roads show from the air. The bridges (decks,
## parapets, piers, towers, cables and lamps) are always there.
##
## The lanes, for traffic.gd and roads.gd: lane 0 is the inside (fast)
## lane, next to the barrier; points run one way round, and traffic going
## that way ("way" +1) keeps to the right of the middle line, traffic going
## the other way (-1) to the left.

const SurfaceDetail = preload("res://scripts/surface_detail.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Origin = preload("res://scripts/origin.gd")
const Units = preload("res://scripts/units.gd")
const MeshKit = preload("res://scripts/mesh_kit.gd")

const FILE := "res://map_data/highways.json"
const CHUNK := 64                    # points to a stretch
const BUILD_DISTANCE := 2600.0
const FREE_DISTANCE := 3400.0
const DETAIL_RANGE := 2300.0         # the full stretch is drawn this far, the plain ribbon beyond
const FAR_RANGE := 16000.0
const ASPHALT := Color(0.19, 0.19, 0.205)
const SHOULDER_COLOR := Color(0.27, 0.27, 0.28)
const WHITE := Color(0.93, 0.93, 0.9)
const YELLOW := Color(0.96, 0.78, 0.16)
const CONCRETE := Color(0.74, 0.74, 0.72)
const SIGN_GREEN := Color(0.05, 0.38, 0.2)
const STEEL := Color(0.55, 0.57, 0.6)
const DASH := 3.0                    # lane line dashes, metres, and the gap between their starts
const DASH_EVERY := 12.0
const PIER_EVERY := 5                # points between piers on a beam bridge
const DECK_DEPTH := 1.9
const FEATHER := 0.08                # metres the overlap into the next stretch drops away
## Beyond each edge (not on bridges) the surface slopes down this far over
## this width, under the graded ground, so a car drives on and off the road
## (from a side road, or the pad) without hitting its edge.
const RAMP_WIDTH := 2.5
const RAMP_DROP := 0.5
const VERGE := Color(0.33, 0.33, 0.3)
## The jersey barrier down the middle: (metres across, metres up).
const BARRIER := [Vector2(-0.32, 0.0), Vector2(-0.2, 0.3), Vector2(-0.12, 0.86), Vector2(0.12, 0.86),
		Vector2(0.2, 0.3), Vector2(0.32, 0.0)]

var terrain: Node = null             # terrain.gd, for the ground under piers
var lane := 3.7
var median := 1.6
var shoulder := 3.0
## One per highway: name, lanes (each way), closed, half (paved half width),
## step, points (PackedVector3Array, map), rights (unit, level, to the right
## of the points' direction), bridge / gap (PackedByteArray per point), edge
## (bit 1: no right edge line here, bit 2: no left), bridges, signs, junctions.
var roads: Array = []
var _chunks: Array = []              # [road, first segment, last segment, middle, radius, built nodes or null]
## One body holds the surface of every stretch that is built, each its own
## shape, so a wheel crossing from one stretch to the next is touching one
## body all the way, and the physics' smoothing over the joins between
## triangles works across the stretches too.
var _surface: StaticBody3D
## Where the bridges stand in the water: map (x, z) and radius of each pier
## column and tower leg, for boat courses to keep clear of.
var footings: Array = []
var _look: StandardMaterial3D
var _check := 0.0


func setup(the_terrain: Node) -> void:
	terrain = the_terrain
	_look = StandardMaterial3D.new()
	_look.vertex_color_use_as_albedo = true
	_look.roughness = 0.92
	_look.cull_mode = BaseMaterial3D.CULL_DISABLED
	SurfaceDetail.register(_look)   # grain at High textures (Build 56)
	_surface = StaticBody3D.new()
	_surface.name = "HighwaySurface"
	_surface.physics_material_override = Units.world_surface()
	_surface.collision_layer = Units.LAYER_WORLD
	_surface.collision_mask = 0
	add_child(_surface)
	if not FileAccess.file_exists(FILE):
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(FILE))
	if not data is Dictionary:
		return
	lane = float(data.get("lane", lane))
	median = float(data.get("median", median))
	shoulder = float(data.get("shoulder", shoulder))
	for item in data.get("highways", []):
		roads.append(_read(item))
	for index in roads.size():
		_make_chunks(index)
		_build_bridges(index)


func _read(item: Dictionary) -> Dictionary:
	var points := PackedVector3Array()
	for p in item["points"]:
		var a: Array = p
		points.append(Vector3(float(a[0]), float(a[1]), float(a[2])))
	var road := {"name": str(item["name"]), "lanes": int(item["lanes"]), "closed": bool(item["closed"]),
			"half": float(item["half"]), "step": float(item["step"]), "points": points,
			"bridges": item.get("bridges", []), "signs": item.get("signs", []), "junctions": item.get("junctions", [])}
	var n := points.size()
	var rights := PackedVector3Array()
	rights.resize(n)
	for i in n:
		var before := _index(road, i - 1)
		var after := _index(road, i + 1)
		var along := points[after] - points[before]
		along.y = 0.0
		rights[i] = along.normalized().cross(Vector3.UP).normalized()
	road["rights"] = rights
	var bridge := PackedByteArray()
	bridge.resize(n)
	for b in road["bridges"]:
		var span: Dictionary = b
		for i in range(int(span["first"]), int(span["last"]) + 1):
			bridge[_index(road, i)] = 1
	road["bridge"] = bridge
	var gap := PackedByteArray()
	gap.resize(n)
	for g in item.get("gaps", []):
		var pair: Array = g
		var i := int(pair[0])
		var last := int(pair[1])
		for count in n:
			gap[_index(road, i)] = 1
			if _index(road, i) == _index(road, last):
				break
			i += 1
	road["gap"] = gap
	var edge := PackedByteArray()
	edge.resize(n)
	for j in road["junctions"]:
		var junction: Dictionary = j
		var reach := int(ceil((float(junction["half"]) + 8.0) / float(road["step"])))
		var bit := 1 if int(junction["side"]) > 0 else 2
		for k in range(int(junction["at"]) - reach, int(junction["at"]) + reach + 1):
			edge[_index(road, k)] = edge[_index(road, k)] | bit
	road["edge"] = edge
	return road


static func _index(road: Dictionary, i: int) -> int:
	var n: int = (road["points"] as PackedVector3Array).size()
	if road["closed"]:
		return posmod(i, n)
	return clampi(i, 0, n - 1)


## Segments (point i to point i + 1): all the way round a loop, one fewer
## than the points on an open road.
static func segment_count(road: Dictionary) -> int:
	var n: int = (road["points"] as PackedVector3Array).size()
	return n if road["closed"] else n - 1


## The road's length, metres.
static func length_of(road: Dictionary) -> float:
	return float(segment_count(road)) * float(road["step"])


## Metres from the middle line to the middle of `lane_index` (0 = inside lane).
func lane_offset(lane_index: int) -> float:
	return median + (float(lane_index) + 0.5) * lane


## A point `distance` metres along a road (wrapped round a loop, clamped on
## an open road): [map position on the middle line, level unit direction
## along the points, unit right].
static func sample(road: Dictionary, distance: float) -> Array:
	var points: PackedVector3Array = road["points"]
	var rights: PackedVector3Array = road["rights"]
	var step: float = road["step"]
	var total := length_of(road)
	if road["closed"]:
		distance = fposmod(distance, total)
	else:
		distance = clampf(distance, 0.0, total - 0.001)
	var at := distance / step
	var i := int(at)
	var t := at - float(i)
	var a := points[_index(road, i)]
	var b := points[_index(road, i + 1)]
	var right := rights[_index(road, i)].lerp(rights[_index(road, i + 1)], t).normalized()
	return [a.lerp(b, t), Vector3(right.z, 0.0, -right.x), right]


## The nearest point of a road to a map position (x, z): [distance along, metres away].
static func nearest(road: Dictionary, spot: Vector2, stride: int = 1) -> Array:
	var points: PackedVector3Array = road["points"]
	var best := INF
	var best_index := 0
	for i in range(0, points.size(), stride):
		var d := Vector2(points[i].x, points[i].z).distance_squared_to(spot)
		if d < best:
			best = d
			best_index = i
	return [float(best_index) * float(road["step"]), sqrt(best)]


## True if a map point (x, z) is within `margin` metres of a bridge pier or
## tower standing in the water.
func near_footing(x: float, z: float, margin: float) -> bool:
	var spot := Vector2(x, z)
	for item in footings:
		var footing: Array = item
		if spot.distance_to(footing[0]) < float(footing[1]) + margin:
			return true
	return false


## For roads.gd: each highway's carriageways as lines down the middle of
## each, in the direction their traffic goes, cut in pieces that join end to
## end (a loop goes on round). [line, metres from it to the road's edge on
## its right, the road's half width].
func route_lines() -> Array:
	var out: Array = []
	for road in roads:
		var r: Dictionary = road
		var points: PackedVector3Array = r["points"]
		var rights: PackedVector3Array = r["rights"]
		var lanes: int = r["lanes"]
		var across := median + lanes * lane * 0.5
		var edge: float = float(r["half"]) - across
		var count := segment_count(r)
		var pieces := maxi(1, int(ceil(float(count) / 1500.0)))
		for way in [1, -1]:
			var whole := PackedVector3Array()
			for k in count + 1:
				var i := k if way == 1 else count - k
				whole.append(points[_index(r, i)] + rights[_index(r, i)] * across * float(way))
			var size := int(ceil(float(whole.size() - 1) / pieces))
			for piece in pieces:
				var line := whole.slice(piece * size, mini((piece + 1) * size + 1, whole.size()))
				if line.size() >= 2:
					out.append([line, edge, float(r["half"])])
	return out


# --- Building ---------------------------------------------------------------------

func _make_chunks(index: int) -> void:
	var road: Dictionary = roads[index]
	var count := segment_count(road)
	var points: PackedVector3Array = road["points"]
	for first in range(0, count, CHUNK):
		var last := mini(first + CHUNK, count) - 1
		var middle := Vector3.ZERO
		for i in range(first, last + 2):
			middle += points[_index(road, i)]
		middle /= float(last - first + 2)
		var radius := 0.0
		for i in range(first, last + 2):
			radius = maxf(radius, points[_index(road, i)].distance_to(middle))
		_chunks.append([index, first, last, middle, radius, null])
		var ribbon := _plain_ribbon(road, first, last, middle)
		if ribbon != null:
			add_child(ribbon)


func _process(delta: float) -> void:
	if _chunks.is_empty():
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var eye := Origin.to_map(camera.global_position)
	var nearest_missing := -1
	var nearest := INF
	_check -= delta
	var tidy := _check <= 0.0
	if tidy:
		_check = 1.0
	for index in _chunks.size():
		var chunk: Array = _chunks[index]
		var distance := maxf(eye.distance_to(chunk[3]) - float(chunk[4]), 0.0)
		if chunk[5] == null:
			if distance < BUILD_DISTANCE and distance < nearest:
				nearest = distance
				nearest_missing = index
		elif tidy and distance > FREE_DISTANCE:
			for node in chunk[5]:
				(node as Node).queue_free()
			chunk[5] = null
	if nearest_missing >= 0:
		_chunks[nearest_missing][5] = _build_chunk(nearest_missing)


## Builds every stretch within `reach` of a map point now (tests, and the
## start, so there is road under whatever spawns on it).
func build_near(spot: Vector3, reach: float = BUILD_DISTANCE) -> void:
	for index in _chunks.size():
		var chunk: Array = _chunks[index]
		if chunk[5] == null and spot.distance_to(chunk[3]) - float(chunk[4]) < reach:
			chunk[5] = _build_chunk(index)


func _plain_ribbon(road: Dictionary, first: int, last: int, middle: Vector3) -> MeshInstance3D:
	var surface := MeshKit.new_surface()
	surface.set_color(ASPHALT)
	var half: float = road["half"]
	for i in range(first, last + 1):
		_strip(surface, road, i, middle, -half, half, -0.06)
	surface.generate_normals()
	var mesh := surface.commit()
	mesh.surface_set_material(0, _look)
	var shown := MeshInstance3D.new()
	shown.mesh = mesh
	shown.position = middle
	shown.visibility_range_begin = DETAIL_RANGE
	shown.visibility_range_end = FAR_RANGE
	shown.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return shown


## A band of road between two offsets across it (metres right of the middle
## line) along segment i, `lift` above the surface, facing up.
func _strip(surface: SurfaceTool, road: Dictionary, i: int, middle: Vector3, from: float, to: float, lift: float) -> void:
	var points: PackedVector3Array = road["points"]
	var rights: PackedVector3Array = road["rights"]
	var a := points[_index(road, i)] - middle + Vector3(0.0, lift, 0.0)
	var b := points[_index(road, i + 1)] - middle + Vector3(0.0, lift, 0.0)
	var ra := rights[_index(road, i)]
	var rb := rights[_index(road, i + 1)]
	_quad(surface, a + ra * from, a + ra * to, b + rb * to, b + rb * from, Vector3.UP)


## Part of segment i between `s0` and `s1` metres along it, between two
## offsets across: for dashes.
func _piece(surface: SurfaceTool, road: Dictionary, i: int, middle: Vector3, s0: float, s1: float,
		from: float, to: float, lift: float) -> void:
	var points: PackedVector3Array = road["points"]
	var rights: PackedVector3Array = road["rights"]
	var step: float = road["step"]
	var a := points[_index(road, i)]
	var b := points[_index(road, i + 1)]
	var ra := rights[_index(road, i)]
	var rb := rights[_index(road, i + 1)]
	var p0 := a.lerp(b, s0 / step) - middle + Vector3(0.0, lift, 0.0)
	var p1 := a.lerp(b, s1 / step) - middle + Vector3(0.0, lift, 0.0)
	var r0 := ra.lerp(rb, s0 / step)
	var r1 := ra.lerp(rb, s1 / step)
	_quad(surface, p0 + r0 * from, p0 + r0 * to, p1 + r1 * to, p1 + r1 * from, Vector3.UP)


static func _quad(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, outward: Vector3) -> void:
	MeshKit.add_triangle(surface, a, b, c, outward)
	MeshKit.add_triangle(surface, a, c, d, outward)


func _build_chunk(index: int) -> Array:
	var chunk: Array = _chunks[index]
	var road: Dictionary = roads[chunk[0]]
	var first: int = chunk[1]
	var last: int = chunk[2]
	var middle: Vector3 = chunk[3]
	var points: PackedVector3Array = road["points"]
	var rights: PackedVector3Array = road["rights"]
	var gap: PackedByteArray = road["gap"]
	var edge: PackedByteArray = road["edge"]
	var step: float = road["step"]
	var half: float = road["half"]
	var lanes: int = road["lanes"]
	var inner := median
	var outer := median + lanes * lane
	var surface := MeshKit.new_surface()
	var faces := PackedVector3Array()
	for i in range(first, last + 1):
		var ia := _index(road, i)
		var ib := _index(road, i + 1)
		# The surface: shoulders either side, the lanes and the strip down the middle.
		surface.set_color(SHOULDER_COLOR)
		_strip(surface, road, i, middle, -half, -outer, 0.0)
		_strip(surface, road, i, middle, outer, half, 0.0)
		surface.set_color(ASPHALT)
		_strip(surface, road, i, middle, -outer, outer, 0.0)
		var a := points[ia] - middle
		var b := points[ib] - middle
		var ra := rights[ia]
		var rb := rights[ib]
		_surface_faces(faces, road, i, middle)
		if not (road["bridge"] as PackedByteArray)[ia] or not (road["bridge"] as PackedByteArray)[ib]:
			_ramps(surface, faces, road, i, middle)
		# Lines: yellow beside the barrier, white along the outside edge, dashed white between lanes.
		surface.set_color(YELLOW)
		_strip(surface, road, i, middle, -inner - 0.3, -inner - 0.15, 0.02)
		_strip(surface, road, i, middle, inner + 0.15, inner + 0.3, 0.02)
		surface.set_color(WHITE)
		if not (edge[ia] & 2) or not (edge[ib] & 2):
			_strip(surface, road, i, middle, -outer + 0.05, -outer + 0.25, 0.02)
		if not (edge[ia] & 1) or not (edge[ib] & 1):
			_strip(surface, road, i, middle, outer - 0.25, outer - 0.05, 0.02)
		var s0 := float(i) * step
		var dash := floorf(s0 / DASH_EVERY) * DASH_EVERY
		while dash < s0 + step:
			var d0 := maxf(dash, s0) - s0
			var d1 := minf(dash + DASH, s0 + step) - s0
			if d1 > d0:
				for k in range(1, lanes):
					var across := inner + float(k) * lane
					_piece(surface, road, i, middle, d0, d1, across - 0.08, across + 0.08, 0.02)
					_piece(surface, road, i, middle, d0, d1, -across - 0.08, -across + 0.08, 0.02)
			dash += DASH_EVERY
		# The barrier, unless there is a gap here.
		if not gap[ia] and not gap[ib]:
			surface.set_color(CONCRETE)
			_barrier(surface, faces, a, b, ra, rb)
			if gap[_index(road, i - 1)] or (not road["closed"] and i == 0):
				_barrier_end(surface, faces, a, ra, (a - b).normalized())
			if gap[_index(road, i + 2)] or (not road["closed"] and i + 1 == points.size() - 1):
				_barrier_end(surface, faces, b, rb, (b - a).normalized())
	# The surface goes one segment on into the stretches either side, sloping
	# a few centimetres under the road to its far end, so a wheel crossing
	# from one stretch to the next is on both and never meets an edge.
	if road["closed"] or first > 0:
		_surface_faces(faces, road, first - 1, middle, FEATHER, 0.0)
	if road["closed"] or last + 1 < segment_count(road):
		_surface_faces(faces, road, last + 1, middle, 0.0, FEATHER)
	var nodes: Array = []
	var labels: Array = []
	for item in road["signs"]:
		var sign_entry: Dictionary = item
		var at := int(sign_entry["at"])
		if at >= first and at <= last + (1 if last + 1 >= segment_count(road) else 0):
			labels.append(_sign(surface, faces, road, at, int(sign_entry["way"]), str(sign_entry["text"]), middle))
	surface.generate_normals()
	var mesh := surface.commit()
	mesh.surface_set_material(0, _look)
	var shown := MeshInstance3D.new()
	shown.mesh = mesh
	shown.position = middle
	shown.visibility_range_end = DETAIL_RANGE
	shown.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(shown)
	nodes.append(shown)
	for label in labels:
		shown.add_child(label)
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	var collider := CollisionShape3D.new()
	collider.name = "Highway_%d_%d" % [int(chunk[0]), first]
	collider.shape = shape
	collider.position = middle
	_surface.add_child(collider)
	nodes.append(collider)
	return nodes


## The driving surface of segment i, edge to edge, for collision, its start
## lowered `drop_a` and its end `drop_b`.
func _surface_faces(faces: PackedVector3Array, road: Dictionary, i: int, middle: Vector3, drop_a: float = 0.0,
		drop_b: float = 0.0) -> void:
	var points: PackedVector3Array = road["points"]
	var rights: PackedVector3Array = road["rights"]
	var half: float = road["half"]
	var a := points[_index(road, i)] - middle - Vector3(0.0, drop_a, 0.0)
	var b := points[_index(road, i + 1)] - middle - Vector3(0.0, drop_b, 0.0)
	var ra := rights[_index(road, i)]
	var rb := rights[_index(road, i + 1)]
	faces.append_array([a - ra * half, a + ra * half, b + rb * half, a - ra * half, b + rb * half, b - rb * half])


## The slopes down from both edges of segment i, drawn and solid.
func _ramps(surface: SurfaceTool, faces: PackedVector3Array, road: Dictionary, i: int, middle: Vector3) -> void:
	var points: PackedVector3Array = road["points"]
	var rights: PackedVector3Array = road["rights"]
	var half: float = road["half"]
	var a := points[_index(road, i)] - middle
	var b := points[_index(road, i + 1)] - middle
	var ra := rights[_index(road, i)]
	var rb := rights[_index(road, i + 1)]
	var down := Vector3(0.0, -RAMP_DROP, 0.0)
	surface.set_color(VERGE)
	for sign in [-1.0, 1.0]:
		var s := float(sign)
		var a0 := a + ra * half * s
		var b0 := b + rb * half * s
		var a1 := a + ra * (half + RAMP_WIDTH) * s + down
		var b1 := b + rb * (half + RAMP_WIDTH) * s + down
		_quad(surface, a0, a1, b1, b0, (Vector3.UP + ra * s * 0.2).normalized())
		faces.append_array([a0, a1, b1, a0, b1, b0])


## The jersey barrier along one segment, centred on the middle line.
func _barrier(surface: SurfaceTool, faces: PackedVector3Array, a: Vector3, b: Vector3, ra: Vector3, rb: Vector3) -> void:
	for k in BARRIER.size() - 1:
		var p: Vector2 = BARRIER[k]
		var q: Vector2 = BARRIER[k + 1]
		var a0 := a + ra * p.x + Vector3(0.0, p.y, 0.0)
		var a1 := a + ra * q.x + Vector3(0.0, q.y, 0.0)
		var b0 := b + rb * p.x + Vector3(0.0, p.y, 0.0)
		var b1 := b + rb * q.x + Vector3(0.0, q.y, 0.0)
		var mid := (p + q) * 0.5
		var outward := (ra * mid.x + Vector3(0.0, mid.y - 0.4, 0.0)).normalized()
		_quad(surface, a0, a1, b1, b0, outward)
		faces.append_array([a0, a1, b1, a0, b1, b0])


func _barrier_end(surface: SurfaceTool, faces: PackedVector3Array, at: Vector3, right: Vector3, outward: Vector3) -> void:
	var ring: Array = []
	for corner in BARRIER:
		var c: Vector2 = corner
		ring.append(at + right * c.x + Vector3(0.0, c.y, 0.0))
	for k in range(1, ring.size() - 1):
		MeshKit.add_triangle(surface, ring[0], ring[k], ring[k + 1], outward)
		faces.append_array([ring[0], ring[k], ring[k + 1]])


## An overhead sign over the carriageway going `way`, at point `at`, facing
## the traffic coming to it. Returns its lettering, to go with the mesh.
func _sign(surface: SurfaceTool, faces: PackedVector3Array, road: Dictionary, at: int, way: int, text: String,
		middle: Vector3) -> Label3D:
	var points: PackedVector3Array = road["points"]
	var rights: PackedVector3Array = road["rights"]
	var base := points[_index(road, at)] - middle
	var right := rights[_index(road, at)] * float(way)
	var forward := Vector3(right.z, 0.0, -right.x)
	var half: float = road["half"]
	var inner := 0.9
	var outer := half + 0.8
	var height := 6.4
	surface.set_color(STEEL)
	for across in [inner, outer]:
		var foot: Vector3 = base + right * float(across)
		var post := Transform3D(Basis.IDENTITY, foot + Vector3(0.0, (height + 1.0) * 0.5, 0.0))
		MeshKit.add_box_placed(surface, post, Vector3(0.45, height + 1.0, 0.45))
		_box_faces(faces, post, Vector3(0.45, height + 1.0, 0.45))
	var turn := Basis(right, Vector3.UP, -forward)
	var beam_middle := base + right * (inner + outer) * 0.5 + Vector3(0.0, height + 0.6, 0.0)
	MeshKit.add_box_placed(surface, Transform3D(turn, beam_middle), Vector3(outer - inner + 0.6, 0.5, 0.5))
	var lines := text.split("\n")
	var widest := 0
	for line in lines:
		widest = maxi(widest, line.length())
	var board_width := clampf(float(widest) * 0.95 + 2.0, 7.0, (outer - inner) - 1.0)
	var board_height := 1.4 + 1.2 * float(lines.size())
	var lanes_middle := median + float(int(road["lanes"])) * lane * 0.5
	var board_at := base + right * lanes_middle + Vector3(0.0, height + 0.6, 0.0) - forward * 0.4
	surface.set_color(SIGN_GREEN)
	MeshKit.add_box_placed(surface, Transform3D(turn, board_at), Vector3(board_width, board_height, 0.2))
	surface.set_color(WHITE)
	MeshKit.add_box_placed(surface, Transform3D(turn, board_at - forward * 0.02), Vector3(board_width - 0.3, board_height - 0.3, 0.2))
	surface.set_color(SIGN_GREEN)
	MeshKit.add_box_placed(surface, Transform3D(turn, board_at - forward * 0.04), Vector3(board_width - 0.5, board_height - 0.5, 0.2))
	var label := Label3D.new()
	label.text = text
	label.font_size = 110
	label.pixel_size = 0.0105
	label.outline_size = 0
	label.modulate = WHITE
	label.double_sided = false
	label.shaded = false
	label.transform = Transform3D(turn, board_at - forward * 0.16)
	label.visibility_range_end = 900.0
	return label


static func _box_faces(faces: PackedVector3Array, place: Transform3D, size: Vector3) -> void:
	var h := size * 0.5
	var c: Array = []
	for corner in [Vector3(-1, -1, -1), Vector3(1, -1, -1), Vector3(1, 1, -1), Vector3(-1, 1, -1),
			Vector3(-1, -1, 1), Vector3(1, -1, 1), Vector3(1, 1, 1), Vector3(-1, 1, 1)]:
		c.append(place * ((corner as Vector3) * h))
	for face in [[0, 1, 2, 3], [5, 4, 7, 6], [4, 0, 3, 7], [1, 5, 6, 2], [3, 2, 6, 7], [4, 5, 1, 0]]:
		var f: Array = face
		faces.append_array([c[f[0]], c[f[1]], c[f[2]], c[f[0]], c[f[2]], c[f[3]]])


# --- Bridges --------------------------------------------------------------------------

func _build_bridges(index: int) -> void:
	var road: Dictionary = roads[index]
	if (road["bridges"] as Array).is_empty():
		return
	var points: PackedVector3Array = road["points"]
	for item in road["bridges"]:
		var span: Dictionary = item
		var first := int(span["first"])
		var last := int(span["last"])
		var middle := points[_index(road, (first + last) / 2)]
		var body := StaticBody3D.new()
		body.name = str(span.get("name", "bridge")).capitalize().replace(" ", "")
		body.physics_material_override = Units.world_surface()
		body.collision_layer = Units.LAYER_WORLD
		body.collision_mask = 0
		body.position = middle
		body.add_to_group("bridge")   # a reflection probe hangs under it (daylight.gd)
		add_child(body)
		var surface := MeshKit.new_surface()
		var cable := str(span.get("style", "beam")) == "cable"
		var towers: Array = span.get("towers", [])
		var paint := CONCRETE
		if cable and str(span.get("name", "")).begins_with("Polson"):
			paint = Color(0.82, 0.3, 0.17)
		elif cable:
			paint = Color(0.9, 0.9, 0.88)
		_deck(surface, body, road, first, last, middle)
		_piers(surface, body, road, first, last, middle, towers if cable else [])
		if cable and towers.size() == 2:
			_towers(surface, body, road, towers, float(span.get("tower_height", 80.0)), middle, paint)
			_lamps(surface, road, first, last, middle, body)
		surface.generate_normals()
		var mesh := surface.commit()
		mesh.surface_set_material(0, _look)
		var shown := MeshInstance3D.new()
		shown.mesh = mesh
		body.add_child(shown)


## The deck under the road surface, with parapets along both edges: a solid
## slab, so the bridge is there to stand on even when the road over it is
## not built.
func _deck(surface: SurfaceTool, body: StaticBody3D, road: Dictionary, first: int, last: int, middle: Vector3) -> void:
	var points: PackedVector3Array = road["points"]
	var half: float = road["half"]
	for i in range(first, last):
		var a := points[_index(road, i)] - middle
		var b := points[_index(road, i + 1)] - middle
		var forward := (b - a).normalized()
		var right := forward.cross(Vector3.UP).normalized()
		var up := right.cross(forward).normalized()
		var turn := Basis(right, up, -forward)
		var length := a.distance_to(b) + 0.4
		var centre := (a + b) * 0.5
		surface.set_color(CONCRETE.darkened(0.05))
		var slab := Transform3D(turn, centre - up * (DECK_DEPTH * 0.5 + 0.3))
		_solid(surface, body, slab, Vector3(half * 2.0 + 0.6, DECK_DEPTH, length))
		surface.set_color(CONCRETE)
		for side in [-1.0, 1.0]:
			var wall := Transform3D(turn, centre + right * float(side) * (half + 0.12) + up * 0.42)
			_solid(surface, body, wall, Vector3(0.36, 1.25, length))


func _piers(surface: SurfaceTool, body: StaticBody3D, road: Dictionary, first: int, last: int, middle: Vector3,
		towers: Array) -> void:
	var points: PackedVector3Array = road["points"]
	var rights: PackedVector3Array = road["rights"]
	var half: float = road["half"]
	var main_low := -1
	var main_high := -1
	if towers.size() == 2:
		main_low = int(towers[0])
		main_high = int(towers[1])
	surface.set_color(CONCRETE.darkened(0.1))
	var i := first + 2
	while i <= last - 2:
		if i > main_low - 2 and i < main_high + 2:
			i += 1
			continue
		var top := points[_index(road, i)]
		var right := rights[_index(road, i)]
		var deck_bottom := top.y - DECK_DEPTH - 0.3
		var lowest := deck_bottom
		for side in [-0.55, 0.55]:
			var foot := top + right * half * float(side)
			var ground: float = terrain.height_at(foot.x, foot.z) if terrain != null else MapInfo.LAKE_Y - 10.0
			ground -= 2.0
			lowest = minf(lowest, ground)
			var column_height := deck_bottom - ground
			footings.append([Vector2(foot.x, foot.z), 1.7])
			if column_height > 0.5:
				var column := Transform3D(Basis.IDENTITY, Vector3(foot.x, ground + column_height * 0.5, foot.z) - middle)
				_solid(surface, body, column, Vector3(2.4, column_height, 2.4))
		# A cap beam across under the deck.
		var turn := Basis(right, Vector3.UP, right.cross(Vector3.UP))
		_solid(surface, body, Transform3D(turn, Vector3(top.x, deck_bottom - 0.7, top.z) - middle),
				Vector3(half * 1.6, 1.4, 2.6))
		i += PIER_EVERY


## Two towers, A-shaped, legs straddling the deck and meeting over its
## middle, with fans of stay cables to both edges of the deck.
func _towers(surface: SurfaceTool, body: StaticBody3D, road: Dictionary, towers: Array, tall: float, middle: Vector3,
		paint: Color) -> void:
	var points: PackedVector3Array = road["points"]
	var rights: PackedVector3Array = road["rights"]
	var half: float = road["half"]
	var step: float = road["step"]
	var main_half := float(int(towers[1]) - int(towers[0])) * 0.5
	var fan := clampi(int(main_half * step / 22.0), 4, 14)
	var spacing := main_half / float(fan) * 0.92
	for t in towers:
		var at := int(t)
		var base := points[_index(road, at)]
		var right := rights[_index(road, at)]
		var forward := Vector3(right.z, 0.0, -right.x)
		var deck := base.y
		var top := deck + tall
		var bottom: float = terrain.height_at(base.x, base.z) - 3.0 if terrain != null else MapInfo.LAKE_Y - 15.0
		var leg_out := half + 3.5
		var leg_top := 3.0
		surface.set_color(paint)
		for side in [-1.0, 1.0]:
			var s := float(side)
			# Below the deck: straight down into the water.
			var foot := base + right * s * leg_out
			footings.append([Vector2(foot.x, foot.z), 3.2])
			var lower := Transform3D(Basis.IDENTITY, Vector3(foot.x, (bottom + deck - 2.0) * 0.5, foot.z) - middle)
			_solid(surface, body, lower, Vector3(4.0, deck - 2.0 - bottom, 5.0))
			# Above it: leaning in to meet over the middle.
			var from := base + right * s * leg_out + Vector3(0.0, -2.0, 0.0)
			var to := Vector3(base.x, top - 20.0, base.z) + right * s * leg_top
			var leg := to - from
			var up := leg.normalized()
			var side_axis := forward.cross(up).normalized()
			var leg_turn := Basis(side_axis, up, side_axis.cross(up))
			_solid(surface, body, Transform3D(leg_turn, (from + to) * 0.5 - middle), Vector3(3.6, leg.length() + 2.0, 4.6))
		# The head, where the cables are anchored, and the struts.
		var head := Transform3D(Basis(right, Vector3.UP, right.cross(Vector3.UP)), Vector3(base.x, top - 10.5, base.z) - middle)
		_solid(surface, body, head, Vector3(leg_top * 2.0 + 4.0, 23.0, 5.0))
		var strut_turn := Basis(right, Vector3.UP, right.cross(Vector3.UP))
		_solid(surface, body, Transform3D(strut_turn, Vector3(base.x, deck - DECK_DEPTH - 1.5, base.z) - middle),
				Vector3(leg_out * 2.0 + 4.0, 2.5, 4.0))
		var strut_height := deck + tall * 0.45
		var strut_out := lerpf(leg_out, leg_top, (strut_height - deck + 2.0) / (tall - 18.0))
		_solid(surface, body, Transform3D(strut_turn, Vector3(base.x, strut_height, base.z) - middle),
				Vector3(strut_out * 2.0 + 3.0, 2.5, 3.6))
		# A red light on top for aircraft.
		surface.set_color(Color(0.9, 0.1, 0.08))
		MeshKit.add_box(surface, Vector3(base.x, top + 1.5, base.z) - middle, Vector3(1.2, 1.2, 1.2))
		var beacon := OmniLight3D.new()
		beacon.light_color = Color(1.0, 0.15, 0.1)
		beacon.light_energy = 3.0
		beacon.omni_range = 30.0
		beacon.position = Vector3(base.x, top + 2.5, base.z) - middle
		beacon.distance_fade_enabled = true
		beacon.distance_fade_begin = 6000.0
		beacon.distance_fade_length = 1000.0
		beacon.visible = false
		beacon.add_to_group("night_lights")
		body.add_child(beacon)
		# Stay cables, in two planes from the head to both edges of the deck.
		surface.set_color(Color(0.93, 0.93, 0.9))
		for k in range(1, fan + 1):
			var anchor_y := top - 3.0 - float(fan - k) * (18.0 / float(fan))
			for direction in [-1.0, 1.0]:
				var reach := float(direction) * float(k) * spacing * step
				var deck_point_sample: Array = sample(road, float(at) * step + reach)
				var on_deck: Vector3 = deck_point_sample[0]
				var deck_right: Vector3 = deck_point_sample[2]
				for side in [-1.0, 1.0]:
					var low := on_deck + deck_right * float(side) * (half + 0.35) + Vector3(0.0, 0.9, 0.0)
					var high := Vector3(base.x, anchor_y, base.z) + right * float(side) * (leg_top + 0.6)
					var line := high - low
					var line_turn := Basis.looking_at(line.normalized(), Vector3.UP if absf(line.normalized().y) < 0.99 else Vector3.FORWARD)
					MeshKit.add_box_placed(surface, Transform3D(line_turn, (low + high) * 0.5 - middle), Vector3(0.24, 0.24, line.length()))


## Street lamps along both parapets, lit at night.
func _lamps(surface: SurfaceTool, road: Dictionary, first: int, last: int, middle: Vector3, body: Node3D) -> void:
	var points: PackedVector3Array = road["points"]
	var rights: PackedVector3Array = road["rights"]
	var half: float = road["half"]
	var lights := Node3D.new()
	lights.add_to_group("night_lights")
	lights.visible = false
	body.add_child(lights)
	var count := 0
	surface.set_color(STEEL)
	for i in range(first + 2, last - 1, 5):
		var base := points[_index(road, i)] - middle
		var right := rights[_index(road, i)]
		for side in [-1.0, 1.0]:
			var foot: Vector3 = base + right * float(side) * (half + 0.12) + Vector3(0.0, 1.1, 0.0)
			MeshKit.add_box(surface, foot + Vector3(0.0, 4.5, 0.0), Vector3(0.25, 9.0, 0.25))
			var arm_turn := Basis(right, Vector3.UP, right.cross(Vector3.UP))
			MeshKit.add_box_placed(surface, Transform3D(arm_turn, foot + right * float(side) * -1.2 + Vector3(0.0, 9.0, 0.0)),
					Vector3(2.4, 0.2, 0.25))
			count += 1
			if count % 4 == 1:
				var lamp := OmniLight3D.new()
				lamp.light_color = Color(1.0, 0.85, 0.6)
				lamp.light_energy = 1.6
				lamp.omni_range = 26.0
				lamp.position = foot + right * float(side) * -2.0 + Vector3(0.0, 8.8, 0.0)
				lamp.distance_fade_enabled = true
				lamp.distance_fade_begin = 1500.0
				lamp.distance_fade_length = 400.0
				lamp.add_to_group("lamp_shadow")   # the nearest few cast shadows on High and Ultra (daylight.gd)
				lights.add_child(lamp)


func _solid(surface: SurfaceTool, body: StaticBody3D, place: Transform3D, size: Vector3) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var collider := CollisionShape3D.new()
	collider.shape = shape
	collider.transform = place
	body.add_child(collider)
	MeshKit.add_box_placed(surface, place, size)
