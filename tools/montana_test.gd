extends SceneTree
## Checks the Montana map (Build 97, tools/bake_montana.py and
## bake_montana_places.py):
##     godot --headless --path . -s tools/montana_test.gd
## Starts the game, then:
##   - the ground is continuous where each layer hands over to the next: the
##     far terrain round Flathead Lake to the state, the state to the Helena
##     area, the Helena area to the city;
##   - real summits, towns and lakes come out at their real heights;
##   - distances round Helena are true (the map bends there to be true to
##     scale), and the state is its real size;
##   - the C++ height lookup gives exactly what the GDScript one does,
##     everywhere in the state;
##   - the wall stands round the whole state;
##   - the roads and buildings of a region are read when asked for, with the
##     street names, and the lakes and town blocks are there;
##   - the character, dropped in towns all over the state, lands on solid
##     ground, with the buildings round it built.
## Prints MT: lines, and MT: FAIL for anything wrong.

const MapInfo = preload("res://scripts/map_info.gd")
const Origin = preload("res://scripts/origin.gd")
const Native = preload("res://scripts/native.gd")

## [name, map x, map z, real height above sea level in metres, how close, how it is read]
## ("at" the point, "top" the highest ground within 300 m, "low" the lowest
## within 600 m, "lake" a lake's water level). Map positions from
## montana_common.game_point of the places' public coordinates.
var PLACES := []
## [name, longitude, latitude, real height above sea level, how close, how read]
const REAL := [
	["Helena, Last Chance Gulch at 6th Avenue", -112.0380, 46.5858, 1245.0, 25.0, "at"],
	["Helena Regional Airport, runway", -111.9828, 46.6068, 1180.0, 15.0, "at"],
	["Mount Helena", -112.0655, 46.5879, 1666.0, 25.0, "top"],
	["East Helena", -111.9150, 46.5890, 1187.0, 25.0, "at"],
	["Great Falls", -111.3008, 47.5053, 1015.0, 30.0, "at"],
	["Billings", -108.5007, 45.7833, 950.0, 35.0, "at"],
	["Missoula", -113.9940, 46.8721, 978.0, 30.0, "at"],
	["Bozeman", -111.0429, 45.6770, 1461.0, 30.0, "at"],
	["Butte", -112.5348, 46.0038, 1690.0, 40.0, "at"],
	["Granite Peak (the state layer's 128 m squares round a sharp summit off)", -109.8074, 45.1633, 3904.0, 170.0, "top"],
	["Canyon Ferry Lake", -111.5685, 46.5101, 1158.0, 10.0, "lake"],
	["Hauser Lake", -111.8976, 46.7071, 1113.0, 8.0, "lake"],
	["Fort Peck Lake", -106.6000, 47.7000, 678.0, 12.0, "lake"],
]

var main: Node = null
var terrain: Node = null
var player: Node3D = null
var frame := 0
var failures := 0
var drop_index := -1
var drop_frame := 0
var DROPS := []
const DROP_PLACES := [
	["downtown Helena", -112.0380, 46.5858],
	["East Helena", -111.9150, 46.5890],
	["Montana City", -111.9360, 46.5370],
	["Billings", -108.5007, 45.7833],
	["Glasgow, far east", -106.6367, 48.1969],
	["Libby, far north-west", -115.5561, 48.3883],
	["West Yellowstone, far south", -111.1049, 44.6621],
]


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 10:
		terrain = main.get_node("Terrain")
		player = main.get_node("Player")
		for item in REAL:
			var place: Array = item
			PLACES.append([place[0], game_point(float(place[1]), float(place[2])), place[3], place[4], place[5]])
		for item in DROP_PLACES:
			var place: Array = item
			DROPS.append([place[0], game_point(float(place[1]), float(place[2]))])
		_check_layers()
		_check_seams()
		_check_places()
		_check_scale()
		_check_native()
		_check_walls()
		_check_places_data()
		drop_index = 0
		drop_frame = frame
		_drop()
	if drop_index >= 0 and frame - drop_frame == 300:
		_check_landed()
		drop_index += 1
		drop_frame = frame
		if drop_index >= DROPS.size():
			print("MT: done, %d problem(s)" % failures)
			return true
		_drop()
	return false


func _fail(text: String) -> void:
	failures += 1
	print("MT: FAIL ", text)


## tools/montana_common.py game_point, for places outside its bend round
## Helena and inside it: the lake's flat map, eased into Helena's own.
static func game_point(lon: float, lat: float) -> Vector2:
	const R := 6371000.0
	const REF_LON := -114.215
	const REF_LAT := 47.845
	const H_LON := -111.975
	const H_LAT := 46.600
	var bx := R * cos(deg_to_rad(REF_LAT)) * deg_to_rad(lon - REF_LON)
	var bz := -R * deg_to_rad(lat - REF_LAT)
	var hx := R * cos(deg_to_rad(REF_LAT)) * deg_to_rad(H_LON - REF_LON)
	var hz := -R * deg_to_rad(H_LAT - REF_LAT)
	var tx := hx + R * cos(deg_to_rad(lat)) * deg_to_rad(lon - H_LON)
	var r := Vector2(bx - hx, bz - hz).length()
	var t := clampf((47000.0 - r) / 27000.0, 0.0, 1.0)
	var w := t * t * (3.0 - 2.0 * t)
	return Vector2(bx + w * (tx - bx), bz) - Vector2(-477.0, -781.0)


func _check_layers() -> void:
	var names := ["city", "helena", "state"]
	print("MT: %d Montana layers read (%s)" % [terrain._extra.size(), ", ".join(names)])
	if terrain._extra.size() != 3:
		_fail("expected 3 Montana layers")


## Steps across each layer's edges in 1 m strides: the ground should change
## no more than the slope does there.
func _check_seams() -> void:
	var boxes := [
		["far terrain to state", MapInfo.FAR_ORIGIN, MapInfo.FAR_SPACING, MapInfo.FAR_SIZE],
		["Helena area to state", MapInfo.HELENA_ORIGIN, MapInfo.HELENA_SPACING, MapInfo.HELENA_SIZE],
		["city to Helena area", MapInfo.CITY_ORIGIN, MapInfo.CITY_SPACING, MapInfo.CITY_SIZE],
	]
	for item in boxes:
		var box: Array = item
		var origin: Vector2 = box[1]
		var spacing: float = box[2]
		var size: Vector2i = box[3]
		var x0 := origin.x
		var z0 := origin.y
		var x1 := x0 + (size.x - 1.001) * spacing
		var z1 := z0 + (size.y - 1.001) * spacing
		var worst := 0.0
		var worst_at := Vector2.ZERO
		for side in 4:
			for i in 600:
				var t := (i + 0.5) / 600.0
				var edge_point: Vector2
				var outward: Vector2
				match side:
					0:
						edge_point = Vector2(lerpf(x0, x1, t), z0)
						outward = Vector2(0, -1)
					1:
						edge_point = Vector2(lerpf(x0, x1, t), z1)
						outward = Vector2(0, 1)
					2:
						edge_point = Vector2(x0, lerpf(z0, z1, t))
						outward = Vector2(-1, 0)
					_:
						edge_point = Vector2(x1, lerpf(z0, z1, t))
						outward = Vector2(1, 0)
				var inside: Vector2 = edge_point - outward * 0.5
				var outside: Vector2 = edge_point + outward * 0.5
				var jump := absf(terrain.height_at(outside.x, outside.y) - terrain.height_at(inside.x, inside.y))
				var deeper: Vector2 = inside - outward
				var slope := absf(terrain.height_at(inside.x, inside.y) - terrain.height_at(deeper.x, deeper.y))
				if jump - slope > worst:
					worst = jump - slope
					worst_at = edge_point
		print("MT: seam %s: largest step beyond the slope %.2f m (at %.0f, %.0f)" % [box[0], worst, worst_at.x, worst_at.y])
		if worst > 0.5:
			_fail("a step of %.2f m where the %s" % [worst, box[0]])


func _check_places() -> void:
	for item in PLACES:
		var place: Array = item
		var at: Vector2 = place[1]
		var how := str(place[4])
		var height := _read(at, how) + MapInfo.BASE_ELEVATION
		var off := height - float(place[2])
		print("MT: %s at map (%.0f, %.0f): %.0f m above sea level, real %.0f m (%+.0f)" % [place[0], at.x, at.y, height, place[2], off])
		if absf(off) > float(place[3]):
			_fail("%s is %.0f m off its real height" % [place[0], off])


func _read(at: Vector2, how: String) -> float:
	if how == "at":
		return terrain.height_at(at.x, at.y)
	if how == "lake":
		var level: float = terrain.far_land.lake_level(at.x, at.y)
		if is_nan(level):
			_fail("no lake at (%.0f, %.0f)" % [at.x, at.y])
			return terrain.height_at(at.x, at.y)
		return level
	var reach := 300.0 if how == "top" else 600.0
	var best: float = terrain.height_at(at.x, at.y)
	var step := 8.0
	var steps := int(reach / step)
	for i in range(-steps, steps + 1):
		for j in range(-steps, steps + 1):
			var h: float = terrain.height_at(at.x + i * step, at.y + j * step)
			best = maxf(best, h) if how == "top" else minf(best, h)
	return best


## Distances in the game against the real ones (great circles).
func _check_scale() -> void:
	var pairs := [
		["downtown Helena to East Helena", -112.0380, 46.5858, -111.9150, 46.5890, 0.002],
		["Helena, north-south across the valley", -112.0000, 46.5400, -112.0000, 46.6800, 0.002],
		["Helena to Great Falls", -112.0380, 46.5858, -111.3008, 47.5053, 0.03],
		["Missoula to Billings", -113.9940, 46.8721, -108.5007, 45.7833, 0.04],
	]
	for item in pairs:
		var pair: Array = item
		var a := game_point(float(pair[1]), float(pair[2]))
		var b := game_point(float(pair[3]), float(pair[4]))
		var real := _great_circle(float(pair[1]), float(pair[2]), float(pair[3]), float(pair[4]))
		var game := a.distance_to(b)
		var off := game / real - 1.0
		print("MT: %s: %.0f m in the game, %.0f m for real (%+.2f%%)" % [pair[0], game, real, off * 100.0])
		if absf(off) > float(pair[5]):
			_fail("%s is %.2f%% off" % [pair[0], off * 100.0])


static func _great_circle(lon1: float, lat1: float, lon2: float, lat2: float) -> float:
	var p1 := deg_to_rad(lat1)
	var p2 := deg_to_rad(lat2)
	var dl := deg_to_rad(lon2 - lon1)
	var h := sin((p2 - p1) * 0.5) ** 2 + cos(p1) * cos(p2) * sin(dl * 0.5) ** 2
	return 2.0 * 6371000.0 * asin(sqrt(h))


func _check_native() -> void:
	var kernel: Object = terrain._native
	if kernel == null:
		print("MT: native kernel not loaded, GDScript lookups only")
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 97
	var differences := 0
	var edge := MapInfo.EDGE
	for i in 40000:
		var x := rng.randf_range(edge.x, edge.z)
		var z := rng.randf_range(edge.y, edge.w)
		if i % 4 == 1:   # half of them round Helena
			x = rng.randf_range(MapInfo.HELENA_ORIGIN.x - 500.0, MapInfo.HELENA_ORIGIN.x + MapInfo.HELENA_SIZE.x * MapInfo.HELENA_SPACING + 500.0)
			z = rng.randf_range(MapInfo.HELENA_ORIGIN.y - 500.0, MapInfo.HELENA_ORIGIN.y + MapInfo.HELENA_SIZE.y * MapInfo.HELENA_SPACING + 500.0)
		elif i % 4 == 3:
			x = rng.randf_range(MapInfo.CITY_ORIGIN.x - 100.0, MapInfo.CITY_ORIGIN.x + MapInfo.CITY_SIZE.x * MapInfo.CITY_SPACING + 100.0)
			z = rng.randf_range(MapInfo.CITY_ORIGIN.y - 100.0, MapInfo.CITY_ORIGIN.y + MapInfo.CITY_SIZE.y * MapInfo.CITY_SPACING + 100.0)
		var mine: float = terrain._height_gd(x, z)
		var native_says: float = kernel.height_at(x, z)
		if mine != native_says:
			differences += 1
			if differences < 4:
				print("MT:   at (%s, %s): GDScript %s, C++ %s" % [x, z, mine, native_says])
	print("MT: C++ and GDScript heights: %d differences in 40000 points" % differences)
	if differences > 0:
		_fail("the C++ heights differ from the GDScript ones")


func _check_walls() -> void:
	var wall: Node = terrain.get_node_or_null("Wall")
	if wall == null:
		_fail("no wall")
		return
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	var count := 0
	for child in wall.get_children():
		if child is CollisionShape3D:
			var centre := Origin.to_map((child as CollisionShape3D).global_position)
			low = Vector2(minf(low.x, centre.x), minf(low.y, centre.z))
			high = Vector2(maxf(high.x, centre.x), maxf(high.y, centre.z))
			count += 1
	print("MT: wall: %d sides, %.1f x %.1f km" % [count, (high.x - low.x) / 1000.0, (high.y - low.y) / 1000.0])
	var west := game_point(-116.0500, 47.0)
	var east := game_point(-104.0396, 47.0)
	var north := game_point(-110.0, 49.0011)
	var south := game_point(-110.0, 44.3582)
	if count != 4 or low.x > west.x or high.x < east.x or low.y > north.y or high.y < south.y:
		_fail("the wall doesn't go round the whole state")


func _check_places_data() -> void:
	var towns: Node = terrain.towns
	var downtown := game_point(-112.0380, 46.5858)
	var runs: Array = towns.street_runs_near(downtown, 800.0)
	print("MT: %d paved street runs within 800 m of downtown Helena" % runs.size())
	if runs.size() < 50:
		_fail("too few streets in downtown Helena")
	var names: Dictionary = {}
	for dx in range(-800, 801, 40):
		for dz in range(-800, 801, 40):
			var n: String = towns.road_name_at(downtown + Vector2(dx, dz), 20.0)
			if n != "":
				names[n] = true
	print("MT: %d street names within 800 m of downtown, for example %s" % [names.size(), ", ".join(names.keys().slice(0, 6))])
	if names.size() < 20:
		_fail("too few street names downtown")
	var lakes: int = terrain.far_land.lakes.size()
	print("MT: %d lakes drawn (the far ones and Montana's)" % lakes)
	if lakes < 300:
		_fail("too few lakes")
	var airports := 0
	for item in terrain.world.get("runways", []):
		if str((item as Dictionary).get("name", "")).begins_with("Helena airport"):
			airports += 1
	print("MT: Helena airport runways: %d" % airports)
	if airports < 1:
		_fail("no Helena airport")


func _drop() -> void:
	var drop: Array = DROPS[drop_index]
	var at: Vector2 = drop[1]
	var ground: float = terrain.height_at(at.x, at.y)
	player.teleport(Origin.to_world(Vector3(at.x, ground + 3.0, at.y)), 0.0)
	print("MT: dropping the character at %s (map %.0f, %.0f), ground %.0f m above sea level" % [drop[0], at.x, at.y, ground + MapInfo.BASE_ELEVATION])


func _check_landed() -> void:
	var drop: Array = DROPS[drop_index]
	var at := Origin.to_map(player.global_position)
	var ground: float = terrain.height_at(at.x, at.z)
	var above := at.y - ground
	var buildings := 0
	var squares := 0
	for key in terrain.towns._built:
		var square: Vector2i = key
		var middle := (Vector2(square) + Vector2(0.5, 0.5)) * MapInfo.CELL
		if middle.distance_to(Vector2(at.x, at.z)) < 2000.0:
			squares += 1
			buildings += (terrain.towns._buildings.get(square, []) as Array).size()
	var street: String = terrain.towns.road_name_at(Vector2(at.x, at.z), 60.0)
	print("MT:   %s: standing %.2f m above the ground; %d squares built within 2 km, %d buildings; nearest street %s" % [
		drop[0], above, squares, buildings, street if street != "" else "(none within 60 m)"])
	# Standing on the ground, or on a roof or porch it was dropped onto.
	var on_floor: bool = player.is_on_floor() if player.has_method("is_on_floor") else true
	if above < -0.5 or above > 2.5 and not (on_floor and above < 15.0):
		_fail("the character at %s is %.2f m off the ground" % [drop[0], above])
	if drop[0] in ["downtown Helena", "East Helena", "Billings"] and buildings < 300:
		_fail("too few buildings built round %s" % drop[0])
