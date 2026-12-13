extends SceneTree
## Checks the far land added in Build 46 (tools/bake_far_land.py):
##     godot --headless --path . -s tools/far_land_test.gd
## Starts the game, then:
##   - the five far lakes are there, each with water over a real bed, and
##     little ground level with the water (which would flicker);
##   - the rivers run downhill with the ground under their surface;
##   - Glacier Park International and the three bush strips lie level with
##     the ground, and show on the map's runway list;
##   - forest by elevation: wooded valley sides, bare ground above the tree
##     line, and trees actually built in a far square;
##   - Kalispell, Whitefish and Columbia Falls have streets and buildings,
##     and a far look;
##   - US 93 north runs from the lake loop to Whitefish;
##   - the character dropped in downtown Kalispell and beside Whitefish Lake
##     lands on solid ground.
## Prints FARLAND: lines, and FARLAND: FAIL for anything wrong.

const MapInfo = preload("res://scripts/map_info.gd")
const Origin = preload("res://scripts/origin.gd")

const DROPS := [
	["downtown Kalispell", -6836.5, -38470.8],
	["Glacier Park International", -2582.7, -50980.2],
]

var main: Node = null
var terrain: Node = null
var player: Node3D = null
var frame := 0
var failures := 0
var drop_index := -1
var drop_frame := 0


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
		_check_lakes()
		_check_rivers()
		_check_runways()
		_check_woods()
		_check_towns()
		_check_highway()
		drop_index = 0
		drop_frame = frame
		_drop()
	if drop_index >= 0 and frame - drop_frame == 240:
		_check_landed()
		drop_index += 1
		drop_frame = frame
		if drop_index >= DROPS.size():
			_check_far_trees()
			print("FARLAND: done, %d problem(s)" % failures)
			return true
		_drop()
	return false


func _fail(text: String) -> void:
	failures += 1
	print("FARLAND: FAIL ", text)


func _check_lakes() -> void:
	var far: Node = terrain.far_land
	var data: Dictionary = far.data
	var lakes: Array = data.get("lakes", [])
	if lakes.size() != 5:
		_fail("expected 5 far lakes, found %d" % lakes.size())
	var origin: Array = data["far_origin"]
	var spacing := float(data["far_spacing"])
	for item in lakes:
		var lake: Dictionary = item
		var level := float(lake["level"])
		var under := 0
		var cells := 0
		var deepest := 0.0
		var dry := 0
		for r in lake["runs"]:
			var run: Array = r
			var z := float(origin[1]) + float(run[0]) * spacing
			for c in range(int(run[1]), int(run[2]) + 1, 2):
				var x := float(origin[0]) + float(c) * spacing
				var ground: float = terrain.height_at(x, z)
				cells += 1
				if ground <= level - 0.3:
					under += 1
				elif ground < level + 0.3:
					dry += 1    # level with the water: it would flicker
				deepest = maxf(deepest, level - ground)
		var share := float(under) / maxf(cells, 1)
		print("FARLAND: %s at %.1f m above sea level, %.0f%% of its water over its bed (the rest is shore under its edge), %.1f%% level with it, deepest %.1f m"
				% [lake["name"], level + MapInfo.BASE_ELEVATION, share * 100.0, 100.0 * dry / maxf(cells, 1), deepest])
		if share < 0.8:
			_fail("%s: only %.0f%% of its water is over its bed" % [lake["name"], share * 100.0])
		if float(dry) / maxf(cells, 1) > 0.06:
			_fail("%s: ground level with the water in %d places" % [lake["name"], dry])
		if deepest < 1.0:
			_fail("%s: the water is never more than %.1f m deep" % [lake["name"], deepest])
	if far.get_child_count() < 5:
		_fail("far land drew only %d meshes" % far.get_child_count())


func _check_rivers() -> void:
	for item in terrain.far_land.data.get("rivers", []):
		var river: Dictionary = item
		var points: Array = river["points"]
		var dry := 0
		var climbs := 0
		var last := INF
		for p in points:
			var at: Array = p
			var ground: float = terrain.height_at(float(at[0]), float(at[2]))
			if ground > float(at[1]) + 0.05:
				dry += 1
			if float(at[1]) > last + 0.01:
				climbs += 1
			last = float(at[1])
		var first: Array = points[0]
		var end: Array = points[points.size() - 1]
		print("FARLAND: %s, %d points, falls %.0f m; ground above the water at %d, climbs %d"
				% [river["name"], points.size(), float(first[1]) - float(end[1]), dry, climbs])
		if dry > points.size() / 50:
			_fail("%s: the ground rises above the water at %d points" % [river["name"], dry])
		if climbs > 0:
			_fail("%s: the water runs uphill %d times" % [river["name"], climbs])


func _check_runways() -> void:
	var names: Array = []
	for item in terrain.world.get("runways", []):
		var runway: Dictionary = item
		if not runway.get("far", false):
			continue
		names.append(runway["name"])
		var centre: Array = runway["centre"]
		var heading := deg_to_rad(float(runway["heading"]))
		var along := Vector2(sin(heading), -cos(heading))
		var half := float(runway["length"]) * 0.5
		var worst := 0.0
		var steepest := 0.0
		var previous := NAN
		for k in 21:
			var at := Vector2(float(centre[0]), float(centre[1])) + along * (-half + float(k) / 20.0 * half * 2.0)
			var y: float = terrain.height_at(at.x, at.y)
			if not is_nan(previous):
				steepest = maxf(steepest, absf(y - previous) / (half / 10.0))
			previous = y
			if runway.has("height_mid"):
				var expect := float(runway["height_mid"]) + float(runway["slope"]) * (-half + float(k) / 20.0 * half * 2.0)
				worst = maxf(worst, absf(y - expect))
		print("FARLAND: %s, %s, steepest %.1f%%, off its line by %.2f m" % [runway["name"], runway["surface"], steepest * 100.0, worst])
		if steepest > 0.03:
			_fail("%s is %.1f%% steep" % [runway["name"], steepest * 100.0])
		if worst > 0.6:
			_fail("%s lies %.2f m off its baked line" % [runway["name"], worst])
	for wanted in ["Glacier Park International", "Spotted Bear", "Meadow Creek", "Condon"]:
		if not names.has(wanted):
			_fail("no runway %s" % wanted)


func _check_woods() -> void:
	# Bands of real elevation: average woods on natural ground in each.
	var bands := {"valley 900-1100": [0.0, 0], "slopes 1300-1900": [0.0, 0], "peaks above 2400": [0.0, 0]}
	var rng := RandomNumberGenerator.new()
	rng.seed = 46
	for i in 40000:
		var x := rng.randf_range(MapInfo.EDGE.x + 2000.0, MapInfo.EDGE.z - 2000.0)
		var z := rng.randf_range(MapInfo.EDGE.y + 2000.0, MapInfo.EDGE.w - 2000.0)
		if x > MapInfo.COARSE_ORIGIN.x and z > MapInfo.COARSE_ORIGIN.y \
				and x < MapInfo.COARSE_ORIGIN.x + MapInfo.COARSE_SIZE.x * MapInfo.COARSE_SPACING \
				and z < MapInfo.COARSE_ORIGIN.y + MapInfo.COARSE_SIZE.y * MapInfo.COARSE_SPACING:
			continue
		var real: float = terrain.height_at(x, z) + MapInfo.BASE_ELEVATION
		var woods: float = terrain.far_woods(x, z)
		var band := ""
		if real > 900.0 and real < 1100.0:
			band = "valley 900-1100"
		elif real > 1300.0 and real < 1900.0:
			band = "slopes 1300-1900"
		elif real > 2400.0:
			band = "peaks above 2400"
		if band != "":
			bands[band][0] += woods
			bands[band][1] += 1
	for band in bands:
		var sum: Array = bands[band]
		var mean := float(sum[0]) / maxf(float(sum[1]), 1.0)
		print("FARLAND: woods on %s m: %.2f (%d samples)" % [band, mean, sum[1]])
		bands[band] = mean
	if float(bands["slopes 1300-1900"]) < 0.35:
		_fail("mountain slopes are hardly wooded")
	if float(bands["peaks above 2400"]) > 0.05:
		_fail("trees above the tree line")
	if float(bands["valley 900-1100"]) > float(bands["slopes 1300-1900"]):
		_fail("the valley floor is more wooded than the slopes")


func _check_towns() -> void:
	var towns: Node = terrain.towns
	for spot in [["Kalispell", -6836.5, -38470.8], ["Whitefish", -8702.1, -62044.1]]:
		var buildings := 0
		var streets := 0
		var middle := Vector2i(floori(float(spot[1]) / MapInfo.CELL), floori(float(spot[2]) / MapInfo.CELL))
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				var square := middle + Vector2i(dx, dz)
				buildings += (towns._buildings.get(square, []) as Array).size()
				streets += (towns._runs.get(square, []) as Array).size()
		print("FARLAND: %s: %d buildings and %d street runs in the 3 km round its middle" % [spot[0], buildings, streets])
		if buildings < 100 or streets < 10:
			_fail("%s is too empty" % spot[0])
	var far_looks := 0
	for child in terrain.far_land.get_children():
		if str(child.name).begins_with("TownFar_"):
			far_looks += 1
	if far_looks < 3:
		_fail("only %d towns have a far look" % far_looks)
	var named: Array = []
	for item in terrain.world.get("town_names", []):
		named.append((item as Dictionary)["name"])
	for wanted in ["Kalispell", "Whitefish", "Columbia Falls", "Bigfork", "Lakeside"]:
		if not named.has(wanted):
			_fail("no town called %s on the map" % wanted)


func _check_highway() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://map_data/highways.json"))
	var found := false
	for item in data["highways"]:
		var road: Dictionary = item
		if road["name"] == "US 93 north":
			found = true
			var points: Array = road["points"]
			var end: Array = points[points.size() - 1]
			var start: Array = points[0]
			var length := 0.0
			for i in range(1, points.size()):
				var a: Array = points[i - 1]
				var b: Array = points[i]
				length += Vector2(float(a[0]), float(a[2])).distance_to(Vector2(float(b[0]), float(b[2])))
			print("FARLAND: US 93 north, %.1f km" % (length / 1000.0))
			var whitefish := Vector2(-8702.1, -62044.1)
			if Vector2(float(start[0]), float(start[2])).distance_to(whitefish) > 3000.0 \
					and Vector2(float(end[0]), float(end[2])).distance_to(whitefish) > 3000.0:
				_fail("US 93 north doesn't reach Whitefish")
	if not found:
		_fail("no US 93 north")
	var joined := false
	for j in (data["highways"][0] as Dictionary).get("junctions", []):
		if int((j as Dictionary).get("road", -1)) == 2:
			joined = true
	if not joined:
		_fail("US 93 north doesn't join the lake loop")


func _check_far_trees() -> void:
	var forest: Node = terrain.forest
	var far_built := 0
	for square in forest._built:
		if forest._far_square(square):
			far_built += 1
	print("FARLAND: %d far forest squares built round the character" % far_built)
	if far_built < 4:
		_fail("hardly any trees built in the far land")


func _drop() -> void:
	var item: Array = DROPS[drop_index]
	var x: float = item[1]
	var z: float = item[2]
	var ground: float = terrain.height_at(x, z)
	player.teleport(Origin.to_world(Vector3(x, ground + 3.0, z)), 0.0)


func _check_landed() -> void:
	var item: Array = DROPS[drop_index]
	var map: Vector3 = Origin.to_map(player.global_position)
	var ground: float = terrain.height_at(map.x, map.z)
	var above := map.y - ground
	print("FARLAND: dropped at %s, standing %.2f m above the ground, on floor %s" % [item[0], above, str(player.is_on_floor())])
	if above < -1.0 or above > 3.0 or not player.is_on_floor():
		_fail("fell through or stuck in the air at %s (%.1f m)" % [item[0], above])
