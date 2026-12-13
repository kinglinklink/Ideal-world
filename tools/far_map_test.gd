extends SceneTree
## Checks the far terrain round the lake map (tools/bake_far.py):
##     godot --headless --path . -s tools/far_map_test.gd
## Starts the game, then:
##   - the ground is continuous where the lake map hands over to the far
##     terrain, all round its edge;
##   - real summits and towns out there come out at their real heights;
##   - the wall stands at MapInfo.EDGE, about 128 km across, and nowhere else;
##   - the character, dropped at points far out in the new country, lands on
##     solid ground there.
## Prints FAR: lines, and FAR: FAIL for anything wrong.

const MapInfo = preload("res://scripts/map_info.gd")
const Origin = preload("res://scripts/origin.gd")

const EARTH_RADIUS := 6371000.0
const REF_LON := -114.215
const REF_LAT := 47.845
const PAD_REF := Vector2(-477.0, -781.0)

## [name, longitude, latitude, real height above sea level in metres, how
## close it should be, and how it is read: "at" the point itself, "top" the
## highest ground within 300 m (a summit), "low" a lake's surface: the far
## lake's water where there is one, else the lowest ground within 2 km)].
const PLACES := [
	["McDonald Peak, Mission Mountains", -113.9192, 47.3833, 2994.0, 40.0, "top"],
	["Kalispell", -114.3129, 48.1958, 896.0, 25.0, "at"],
	["Whitefish Lake", -114.3700, 48.4200, 914.0, 15.0, "low"],
	["Hot Springs", -114.6720, 47.6090, 860.0, 25.0, "at"],
]

## Where the character is dropped: [name, map x, map z]. Far out in all four directions.
const DROPS := [
	["50 km west", -50000.0, -2000.0],
	["55 km east", 55000.0, -2000.0],
	["55 km north", 2000.0, -55000.0],
	["50 km south", 2000.0, 50000.0],
]

var main: Node = null
var terrain: Node = null
var player: Node3D = null
var frame := 0
var failures := 0
var start_ms := 0
var drop_index := -1
var drop_frame := 0


func _initialize() -> void:
	start_ms = Time.get_ticks_msec()
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	print("FAR: scene built in %d ms" % (Time.get_ticks_msec() - start_ms))


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 10:
		terrain = main.get_node("Terrain")
		player = main.get_node("Player")
		_check_seams()
		_check_places()
		_check_walls()
		drop_index = 0
		drop_frame = frame
		_drop()
	if drop_index >= 0 and frame - drop_frame == 240:
		_check_landed()
		drop_index += 1
		drop_frame = frame
		if drop_index >= DROPS.size():
			print("FAR: done, %d problem(s)" % failures)
			return true
		_drop()
	return false


func _fail(text: String) -> void:
	failures += 1
	print("FAR: FAIL ", text)


static func game_point(lon: float, lat: float) -> Vector2:
	var x := EARTH_RADIUS * cos(deg_to_rad(REF_LAT)) * deg_to_rad(lon - REF_LON)
	var z := -EARTH_RADIUS * deg_to_rad(lat - REF_LAT)
	return Vector2(x, z) - PAD_REF


## Steps across each edge of the lake map in 1 m strides: the ground should
## change no more than the slope does, so no step or cliff at the hand-over.
func _check_seams() -> void:
	var x0 := MapInfo.COARSE_ORIGIN.x
	var z0 := MapInfo.COARSE_ORIGIN.y
	var x1 := x0 + (MapInfo.COARSE_SIZE.x - 1) * MapInfo.COARSE_SPACING
	var z1 := z0 + (MapInfo.COARSE_SIZE.y - 1) * MapInfo.COARSE_SPACING
	var worst := 0.0
	var worst_at := Vector2.ZERO
	var worst_slope := 0.0
	for side in 4:
		for i in 400:
			var t := (i + 0.5) / 400.0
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
			# The jump across the hand-over, against the slope just inside it.
			var inside: Vector2 = edge_point - outward * 0.5
			var outside: Vector2 = edge_point + outward * 0.5
			var jump := absf(terrain.height_at(outside.x, outside.y) - terrain.height_at(inside.x, inside.y))
			var deeper: Vector2 = inside - outward
			var slope := absf(terrain.height_at(inside.x, inside.y) - terrain.height_at(deeper.x, deeper.y))
			if jump - slope > worst:
				worst = jump - slope
				worst_at = edge_point
				worst_slope = slope
	print("FAR: seam: the largest step across the lake map's edge, beyond the slope, is %.2f m (at %.0f, %.0f, slope %.2f m/m)" % [worst, worst_at.x, worst_at.y, worst_slope])
	if worst > 0.5:
		_fail("a step of %.2f m at the lake map's edge" % worst)


func _check_places() -> void:
	for item in PLACES:
		var place: Array = item
		var at := game_point(float(place[1]), float(place[2]))
		var inside_edge: bool = at.x > MapInfo.EDGE.x and at.x < MapInfo.EDGE.z and at.y > MapInfo.EDGE.y and at.y < MapInfo.EDGE.w
		var height: float = _read(at, str(place[5])) + MapInfo.BASE_ELEVATION
		var off := height - float(place[3])
		print("FAR: %s at map (%.0f, %.0f): %.0f m above sea level, real %.0f m (%+.0f)%s" % [
			place[0], at.x, at.y, height, place[3], off, "" if inside_edge else ", OUTSIDE THE WALL"])
		if not inside_edge:
			_fail("%s is outside the wall" % place[0])
		elif absf(off) > float(place[4]):
			_fail("%s is %.0f m off its real height" % [place[0], off])


func _read(at: Vector2, how: String) -> float:
	if how == "at":
		return terrain.height_at(at.x, at.y)
	if how == "low" and terrain.far_land != null:
		# Since Build 46 the far lakes have beds: read the water itself.
		var surface: float = terrain.far_land.lake_level(at.x, at.y)
		if not is_nan(surface):
			return surface
	var reach := 300.0 if how == "top" else 2000.0
	var best: float = terrain.height_at(at.x, at.y)
	var step := 16.0
	var steps := int(reach / step)
	for i in range(-steps, steps + 1):
		for j in range(-steps, steps + 1):
			var h: float = terrain.height_at(at.x + i * step, at.y + j * step)
			best = maxf(best, h) if how == "top" else minf(best, h)
	return best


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
			var shape := child as CollisionShape3D
			var centre := Origin.to_map(shape.global_position)
			low = Vector2(minf(low.x, centre.x), minf(low.y, centre.z))
			high = Vector2(maxf(high.x, centre.x), maxf(high.y, centre.z))
			count += 1
	print("FAR: wall: %d sides, from x %.0f to %.0f and z %.0f to %.0f (%.1f x %.1f km)" % [
		count, low.x, high.x, low.y, high.y, (high.x - low.x) / 1000.0, (high.y - low.y) / 1000.0])
	if count != 4 or absf(low.x - MapInfo.EDGE.x) > 2.0 or absf(high.x - MapInfo.EDGE.z) > 2.0 \
			or absf(low.y - MapInfo.EDGE.y) > 2.0 or absf(high.y - MapInfo.EDGE.w) > 2.0:
		_fail("the wall is not at the world's edge")


func _drop() -> void:
	var drop: Array = DROPS[drop_index]
	var x := float(drop[1])
	var z := float(drop[2])
	var ground: float = terrain.height_at(x, z)
	# Bring the world's origin out there first, as walking there would.
	var before_ms := Time.get_ticks_msec()
	player.teleport(Origin.to_world(Vector3(x, ground + 3.0, z)), 0.0)
	print("FAR: dropping the character at %s (map %.0f, %.0f), ground %.0f m above the pad" % [drop[0], x, z, ground])
	print("FAR:   (teleport %d ms)" % (Time.get_ticks_msec() - before_ms))


func _check_landed() -> void:
	var drop: Array = DROPS[drop_index]
	var at := Origin.to_map(player.global_position)
	var ground: float = terrain.height_at(at.x, at.z)
	var standing := (player as CharacterBody3D).is_on_floor()
	print("FAR:   after 1 s: feet %.2f m above the ground, on the floor %s, world offset (%.0f, %.0f)" % [
		at.y - ground, str(standing), Origin.offset.x, Origin.offset.z])
	if at.y - ground < -1.0:
		_fail("the character fell through the ground at %s" % drop[0])
	elif not standing or at.y - ground > 1.5:
		_fail("the character is not standing on the ground at %s" % drop[0])
