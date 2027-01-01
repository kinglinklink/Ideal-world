extends Node3D
## The native plants of the Flathead under the trees and in the open (Build
## 64, overhaul package 4b): about 45 grasses, wildflowers, ferns and shrubs
## in six communities, each placed where it grows and changing with the
## seasons. Built by tools/make_plants.py from tools/plants/catalog.json
## (meshes in plants/meshes/, the table in plants/species.json) and drawn by
## shaders/plant.gdshader.
##
## The communities follow the same lie of the land forest.gd uses for the
## trees, so plants and trees agree: the valley bunchgrass prairie on open
## ground below about 1,650 m, the dry forest edge under trees on warm
## (south-facing) slopes, the moist cedar-hemlock forest on shaded ones,
## subalpine forest and meadow higher up, the lakeshore within 14 m of the
## lake, and wet meadow on low flat ground by it. Old burns (patches in the
## forest) fill with fireweed, and avalanche paths (steep, treeless strips
## high up) with Sitka alder.
##
## The ground round the camera is cut into TILE-metre squares, built nearest
## first and freed behind it, as grass.gd does. Each square is sampled every
## CELL metres; each cell mixes the communities there and, for each species,
## a slow noise of its own, so flowers grow in drifts and shrubs in clumps
## rather than evenly. A square holds one MultiMesh per species. Within
## FULL_RANGE the plants are full meshes (three shapes, picked per plant);
## further off, crossed cards. Small plants stop at SMALL_RANGE; shrubs go
## out to the setting's reach. Shrubs over a metre are solid to the
## character (a thin cylinder each) wherever they are drawn; builds and
## vehicles pass through them (Units.LAYER_PLANTS), so driving is as before.
##
## Settings > Display > Ground > Grass sets how much: off draws none, Short
## (Medium) the grasses and the bigger shrubs, Medium and Long (High and
## Ultra) everything, shrubs to 120 m and 150 m.

const MapInfo = preload("res://scripts/map_info.gd")
const Origin = preload("res://scripts/origin.gd")
const Weather = preload("res://scripts/weather.gd")
const PLANT_SHADER = preload("res://shaders/plant.gdshader")
const Units = preload("res://scripts/units.gd")
const Native = preload("res://scripts/native.gd")

const TILE := 32.0                 # metres a square
const CELL := 4.0                  # metres between samples of the communities
const FULL_RANGE := 25.0           # full meshes within this, cards beyond
const SMALL_RANGE := 40.0          # small plants stop here
const SMALL_RATE := 0.9            # small plants a square metre where the community is at its thickest
const SHRUB_RATE := 0.035          # shrubs a square metre likewise
const MAX_SHARE := 0.4             # no species more than this of a patch (but rough fescue on the prairie)
const BUILDS_PER_FRAME := 1
const IN_FLIGHT := 4               # squares worked out on worker threads at once (Build 99)
const SHORE_RISE := 14.0           # metres above the lake that count as the shore (forest.gd)
const PAD := 128.0
const REPICK := 2.0                # metres the eye moves before the squares are picked again (Build 69)

const COMMUNITIES := ["prairie", "dry_forest", "moist_forest", "subalpine", "shore", "wet_meadow", "burn", "avalanche"]
enum { PRAIRIE, DRY, MOIST, SUBALPINE, SHORE, WET, BURN, AVALANCHE }
## How each setting draws them: [small plants: 0 none, 1 grasses only, 2 all; shrub reach in m; share of small shrubs]
const LEVELS := {
	"off": [0, 0.0, 0.0], "short": [1, 80.0, 0.0], "medium": [2, 120.0, 1.0], "long": [2, 150.0, 1.0],
}

var terrain: Node = null
var level := "off"
var species: Array = []            # rows of plants/species.json
var _density: PackedFloat32Array   # per community
var _members_small: Array = []     # per community: [[species index, share], ...]
var _members_shrub: Array = []
var _full: Array = []              # per species: [Mesh] for each of its three shapes (Build 67)
var _far: Array = []
var _look: ShaderMaterial = null
var _tiles: Dictionary = {}        # Vector2i -> Dictionary {holder, small, near, meshes: {species: MultiMeshInstance3D}}
var _pad_box := Rect2()
var _year := 0
var _last_fraction := -1.0
var _shape_cache: Dictionary = {}
var _picked_tile := Vector2i(1 << 30, 1 << 30)  # the square the eye was in when the squares were last picked
var _picked_reach := -1.0
var _wanted: Dictionary = {}      # square -> small plants too, as last picked
var _missing: Array = []           # squares wanted but not built yet, nearest first
## Build 99: squares are worked out on worker threads (WorkerThreadPool),
## off the main thread; false works each out here, in the frame, as before.
static var threaded := true
var _jobs: Dictionary = {}         # square -> [task id, Array the plan lands in, small]


func setup(ground: Node) -> void:
	terrain = ground
	var table: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://plants/species.json"))
	species = table["species"]
	_density = PackedFloat32Array()
	for name in COMMUNITIES:
		_density.append(float(table["communities"][name]["density"]))
		_members_small.append([])
		_members_shrub.append([])
	for row in species:
		var index := int(row["index"])
		_full.append(_split_shapes(load("res://plants/meshes/%s.res" % row["id"])))
		_far.append(load("res://plants/meshes/%s_far.res" % row["id"]))
		var shrub := str(row["form"]) == "shrub" or str(row["kind"]) == "tall_shrub"
		for name in row["communities"]:
			var c := COMMUNITIES.find(str(name))
			if c >= 0:
				(_members_shrub[c] if shrub else _members_small[c]).append([index, float(row["communities"][name])])
	_look = ShaderMaterial.new()
	_look.shader = PLANT_SHADER
	_look.set_shader_parameter("atlas", load("res://textures/plants/atlas.png"))
	_look.set_shader_parameter("base_elevation", MapInfo.BASE_ELEVATION)
	_fill_arrays()
	var grid := ground.get_parent().get_node_or_null("BuildGrid") as Node3D
	if grid != null:
		var corner := Origin.to_map(grid.global_position)
		_pad_box = Rect2(corner.x - 2.0, corner.z - 2.0, PAD + 4.0, PAD + 4.0)
	set_process(false)


## The species table into the shader's arrays.
func _fill_arrays() -> void:
	var names := ["sp_flower", "sp_centre", "sp_berry", "sp_autumn", "sp_winter", "sp_time", "sp_habit"]
	var arrays: Dictionary = {}
	for name in names:
		var empty := PackedVector4Array()
		empty.resize(48)
		arrays[name] = empty
	var winter_codes := {"evergreen": 0.0, "bare": 1.0, "cured": 2.0, "dies_back": 3.0}
	for row in species:
		var i := int(row["index"])
		var flower := Color(str(row["flower"]))
		var centre := Color(str(row["centre"]))
		var berry := Color(str(row["berry"]))
		var autumn := Color(str(row["autumn"]))
		var winter := Color(str(row["winter_colour"]))
		arrays["sp_flower"][i] = Vector4(flower.r, flower.g, flower.b, 1.0)
		arrays["sp_centre"][i] = Vector4(centre.r, centre.g, centre.b, 1.0)
		arrays["sp_berry"][i] = Vector4(berry.r, berry.g, berry.b, 1.0)
		arrays["sp_autumn"][i] = Vector4(autumn.r, autumn.g, autumn.b, float(winter_codes.get(str(row["winter"]), 3.0)))
		arrays["sp_winter"][i] = Vector4(winter.r, winter.g, winter.b, 1.0 if str(row["winter_colour"]) != str(row["autumn"]) else 0.0)
		var bloom: Array = row["bloom"]
		var fruit: Array = row["fruit"]
		arrays["sp_time"][i] = Vector4(bloom[0], bloom[1], fruit[0], fruit[1])
		arrays["sp_habit"][i] = Vector4(1.0 if row["cures"] else 0.0, 1.0 if row["green_again"] else 0.0,
				1.0 if row["follows_snow"] else 0.0, 1.0 if row["mass_bloom"] else 0.0)
	for name in names:
		_look.set_shader_parameter(name, arrays[name])


## Settings > Display > Ground > Grass: "off", "short", "medium" or "long".
func set_level(grass: String) -> void:
	if not LEVELS.has(grass):
		grass = "off"
	if grass == level:
		return
	level = grass
	# The plain grass blades thin out where the bunchgrasses take over.
	var blades: Variant = terrain.get("grass") if terrain != null else null
	if blades != null:
		(blades as Node).call("set_sward", 0.5 if int(LEVELS[level][0]) == 2 else 1.0)
	_drop_jobs()
	for square in _tiles.keys():
		(_tiles[square]["holder"] as Node).queue_free()
	_tiles.clear()
	_picked_reach = -1.0
	_missing.clear()
	set_process(level != "off")


func _process(_delta: float) -> void:
	if terrain == null:
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	_update_season()
	var settings: Array = LEVELS[level]
	var reach: float = settings[1]
	var eye := Origin.to_map(camera.global_position)
	var height_above := eye.y - float(terrain.call("height_at", eye.x, eye.z))
	if height_above > reach * 1.5:
		reach = 0.0   # flying: too small to see
	var here := Vector2(eye.x, eye.z)
	var centre := Vector2i(floori(eye.x / TILE), floori(eye.z / TILE))
	# The squares are picked again only when the eye goes into another
	# square, or the reach changes (Build 76: flying, the eye moved more than
	# REPICK every frame); until then, only the ones still to build are built.
	if reach == _picked_reach and centre == _picked_tile:
		_build_missing(here)
		return
	_picked_tile = centre
	_picked_reach = reach
	var span := int(ceil(reach / TILE)) + 1
	var wanted: Dictionary = {}
	if reach > 0.0:
		for i in range(-span, span + 1):
			for j in range(-span, span + 1):
				var square := centre + Vector2i(i, j)
				var near := _nearest(square, here)
				if near <= reach:
					wanted[square] = near <= SMALL_RANGE + 4.0 and int(settings[0]) > 0
	for square in _tiles.keys():
		if not wanted.has(square) or bool(_tiles[square]["small"]) != bool(wanted[square]):
			(_tiles[square]["holder"] as Node).queue_free()
			_tiles.erase(square)
	# Full meshes close by, cards further off.
	for square in _tiles:
		var tile: Dictionary = _tiles[square]
		var near_now := _nearest(square, here) <= FULL_RANGE
		if near_now != bool(tile["near"]):
			tile["near"] = near_now
			for key in tile["meshes"]:
				var instance: MultiMeshInstance3D = tile["meshes"][key]
				instance.multimesh.mesh = _mesh_for(key, near_now)
	_wanted = wanted
	_missing = wanted.keys().filter(func(s: Vector2i) -> bool: return not _tiles.has(s))
	_missing.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return _nearest(a, here) < _nearest(b, here))
	_build_missing(here)


## Builds the next of the squares still to build, nearest first.
func _build_missing(here: Vector2) -> void:
	# The cross-check counts every height it compares, from one thread only.
	if threaded and not Native.cross_check:
		_build_missing_threaded(here)
		return
	var built := 0
	while built < BUILDS_PER_FRAME and not _missing.is_empty():
		var square: Vector2i = _missing.pop_front()
		if _tiles.has(square) or not _wanted.has(square):
			continue
		_tiles[square] = _build(square, bool(_wanted[square]), _nearest(square, here) <= FULL_RANGE)
		built += 1


## Build 99: the same squares in the same order, but each one's plants are
## worked out on a worker thread (_plan_square, which only reads the map and
## the catalog) and only put in the world here (_place_square). Up to
## IN_FLIGHT squares are worked out at once, nearest first; the nearest
## finished one is placed each frame. Working a square out was 5 to 20 ms of
## the main thread, the stall in every frame that built one.
func _build_missing_threaded(here: Vector2) -> void:
	# Finished plans: place the nearest still wanted, drop the rest.
	var placed := 0
	for square in _missing:
		if placed >= BUILDS_PER_FRAME:
			break
		if not _jobs.has(square):
			continue
		var job: Array = _jobs[square]
		if not _job_done(job):
			continue
		_jobs.erase(square)
		var plan: Array = job[1]
		if _tiles.has(square) or not _wanted.has(square) or bool(_wanted[square]) != bool(job[2]) or plan.is_empty():
			continue
		_tiles[square] = _place_square(square, plan[0], _nearest(square, here) <= FULL_RANGE)
		placed += 1
	for square in _jobs.keys():
		var job: Array = _jobs[square]
		if (not _missing.has(square) or _tiles.has(square)) and _job_done(job):
			_jobs.erase(square)
	_missing = _missing.filter(func(s: Vector2i) -> bool: return not _tiles.has(s) and _wanted.has(s))
	# Start the nearest squares not yet being worked out.
	for square in _missing:
		if _jobs.size() >= IN_FLIGHT:
			break
		if _jobs.has(square):
			continue
		var small := bool(_wanted[square])
		var plan: Array = []
		var task := WorkerThreadPool.add_task(_plan_square.bind(square, small, (LEVELS[level] as Array).duplicate(), plan), false, "plants")
		_jobs[square] = [task, plan, small]


## Whether a square's job has finished; a finished task is waited for
## once (which frees it) and marked -1.
func _job_done(job: Array) -> bool:
	if int(job[0]) < 0:
		return true
	if not WorkerThreadPool.is_task_completed(int(job[0])):
		return false
	WorkerThreadPool.wait_for_task_completion(int(job[0]))
	job[0] = -1
	return true


## Waits for every square being worked out, keeping the plans (for tests:
## the next _process calls place them as the frames would).
func wait_for_jobs() -> void:
	for square in _jobs:
		var job: Array = _jobs[square]
		if int(job[0]) >= 0:
			WorkerThreadPool.wait_for_task_completion(int(job[0]))
			job[0] = -1


## Waits for every square still being worked out, and forgets them.
func _drop_jobs() -> void:
	wait_for_jobs()
	_jobs.clear()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_drop_jobs()


## The nearest a square comes to a point, in metres (map x, z).
func _nearest(square: Vector2i, here: Vector2) -> float:
	var low := Vector2(square) * TILE
	var closest := Vector2(clampf(here.x, low.x, low.x + TILE), clampf(here.y, low.y, low.y + TILE))
	return closest.distance_to(here)


## The season into the shader: the year, autumn, cold and the snow line.
func _update_season() -> void:
	var weather: Node = Weather.instance
	var offset := Origin.offset
	_look.set_shader_parameter("map_shift", offset)
	if weather == null:
		return
	var fraction := fposmod(float(weather.year_fraction), 1.0)
	if _last_fraction >= 0.0 and fraction < _last_fraction - 0.5:
		_year += 1
		_look.set_shader_parameter("plant_year", float(_year))
	_last_fraction = fraction
	RenderingServer.global_shader_parameter_set("plant_season", Vector4(fraction, float(weather.autumn), float(weather.cold),
			float(weather.snow_line) - MapInfo.BASE_ELEVATION))


# --- Where they grow -------------------------------------------------------------

## How much of each community grows at a spot, in COMMUNITIES order (they
## add to 1, or all 0 where nothing grows). `y` is the ground height (game
## metres), `slope` its rise per metre east and south, `kind` the surface
## kind (terrain.surface_at; 0 is natural ground) and `woods` how wooded it
## is, 0 to 1 (woods_at). Static, so the picture plan can find each community.
static func communities_at(x: float, z: float, y: float, slope: Vector2, kind: int, woods: float) -> PackedFloat32Array:
	var shares := PackedFloat32Array()
	shares.resize(COMMUNITIES.size())
	if kind != 0 or y < MapInfo.LAKE_Y + 0.3:
		return shares
	var above_sea := y + MapInfo.BASE_ELEVATION
	var above_lake := y - MapInfo.LAKE_Y
	var steep := slope.length()
	var south := 0.0
	if steep > 0.02:
		south = clampf(-slope.y / steep, -1.0, 1.0) * clampf(steep / 0.25, 0.0, 1.0)
	var west := 0.0
	if steep > 0.02:
		west = clampf(slope.x / steep, -1.0, 1.0) * clampf(steep / 0.25, 0.0, 1.0)
	var forest := woods
	var high := smoothstep(1600.0, 1850.0, above_sea + 80.0 * (_noise(x / 400.0, z / 400.0, 3) - 0.5))
	var shore := 1.0 - smoothstep(SHORE_RISE * 0.5, SHORE_RISE, above_lake)
	var wet := (1.0 - smoothstep(0.8, 3.5, above_lake)) * (1.0 - smoothstep(0.03, 0.09, steep))
	# Wet hollows on flat valley bottoms away from the lake too.
	if above_sea < 1000.0 and steep < 0.03:
		wet = maxf(wet, smoothstep(0.72, 0.8, _noise(x / 160.0, z / 160.0, 11)))
	var avalanche := smoothstep(0.55, 0.8, steep) * (1.0 - forest) * smoothstep(1300.0, 1500.0, above_sea)
	var burn := forest * smoothstep(0.8, 0.86, _noise(x / 260.0, z / 260.0, 17)) * (1.0 - high)
	var dry_side := smoothstep(-0.25, 0.3, south + 0.4 * west)
	var rest := maxf(0.0, 1.0 - wet - avalanche - burn)
	shares[WET] = wet
	shares[AVALANCHE] = avalanche
	shares[BURN] = burn
	shares[SHORE] = rest * shore
	rest *= 1.0 - shore
	shares[SUBALPINE] = rest * high
	rest *= 1.0 - high
	shares[PRAIRIE] = rest * (1.0 - forest)
	shares[DRY] = rest * forest * dry_side
	shares[MOIST] = rest * forest * (1.0 - dry_side)
	var total := 0.0
	for v in shares:
		total += v
	if total > 0.0:
		for i in shares.size():
			shares[i] /= total
	return shares


## How wooded a spot is, 0 open to 1 forest: the most of the ground's own
## woods value (terrain.surface_at), the trees forest.gd has in its 128 m
## square, and the far land's woods. `terrain` is terrain.gd.
static func woods_at(terrain: Node, x: float, z: float) -> float:
	var surface: Vector2i = terrain.call("surface_at", x, z)
	var woods := smoothstep(2.0, 12.0, float(surface.y))
	var forest: Node = terrain.get("forest")
	if forest != null:
		woods = maxf(woods, smoothstep(25.0, 140.0, float(forest.call("trees_in_tile", x, z))))
	woods = maxf(woods, smoothstep(0.1, 0.4, float(terrain.call("far_woods", x, z))))
	return woods


## A smooth noise from 0 to 1 (value noise on a unit grid).
static func _noise(x: float, z: float, seed: int) -> float:
	var ix := floori(x)
	var iz := floori(z)
	var fx := x - ix
	var fz := z - iz
	fx = fx * fx * (3.0 - 2.0 * fx)
	fz = fz * fz * (3.0 - 2.0 * fz)
	var a := _hash3(ix, iz, seed)
	var b := _hash3(ix + 1, iz, seed)
	var c := _hash3(ix, iz + 1, seed)
	var d := _hash3(ix + 1, iz + 1, seed)
	return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fz)


static func _hash3(x: int, z: int, seed: int) -> float:
	var n := (x * 374761393 + z * 668265263 + seed * 2147483647) & 0x7fffffff
	n = ((n ^ (n >> 13)) * 1274126177) & 0x7fffffff
	return float(n % 100003) / 100002.0


# --- Building a square ------------------------------------------------------------

func _build(square: Vector2i, small: bool, near: bool) -> Dictionary:
	var plan: Array = []
	_plan_square(square, small, LEVELS[level], plan)
	return _place_square(square, plan[0], near)


## Works out a square's plants (Build 99: split from _build so it can run on
## a worker thread). Reads only the map (terrain.gd, forest.gd), the catalog
## and `settings`, and touches no node: appends to `out` one Dictionary,
## {base_y, keys: [species * 3 + shape, ...] in the order first found,
## fields: key -> PackedFloat32Array of the MultiMesh buffer (12 floats of
## transform, 4 of custom data a plant), shrubs: key -> PackedFloat32Array of
## x, y, z, height a solid shrub (doubles, as _build had them)}. The numbers are the ones _build put in
## each MultiMesh and collider before, worked out the same way.
func _plan_square(square: Vector2i, small: bool, settings: Array, out: Array) -> void:
	var corner := Vector2(square) * TILE
	var base_y := float(terrain.call("height_at", corner.x + TILE * 0.5, corner.y + TILE * 0.5))
	var per_species: Dictionary = {}   # species * 3 + shape -> Array of [x, y, z, turn, scale, shape, random]
	var cells := int(TILE / CELL)
	# The lie of the land at the cell corners.
	var corners := cells + 1
	var heights := PackedFloat32Array()
	heights.resize(corners * corners)
	for row in corners:
		for column in corners:
			heights[row * corners + column] = terrain.call("height_at", corner.x + column * CELL, corner.y + row * CELL)
	var seed := square.x * 92821 + square.y * 68917
	var counter := 0
	for row in cells:
		for column in cells:
			var x0 := corner.x + column * CELL
			var z0 := corner.y + row * CELL
			var middle := Vector2(x0 + CELL * 0.5, z0 + CELL * 0.5)
			if _pad_box.has_point(middle):
				continue
			var h00 := heights[row * corners + column]
			var slope := Vector2(heights[row * corners + column + 1] - h00, heights[(row + 1) * corners + column] - h00) / CELL
			var y := (h00 + heights[(row + 1) * corners + column + 1]) * 0.5
			var surface: Vector2i = terrain.call("surface_at", middle.x, middle.y)
			var shares := communities_at(middle.x, middle.y, y, slope, surface.x, woods_at(terrain, middle.x, middle.y))
			for pass_small in ([true, false] if small else [false]):
				if not pass_small and float(settings[1]) <= 0.0:
					continue
				var mix := _mix(shares, middle, pass_small, int(settings[0]), float(settings[2]))
				if mix.is_empty():
					continue
				var rate: float = mix["rate"] * (SMALL_RATE if pass_small else SHRUB_RATE) * CELL * CELL
				if pass_small and slope.length() > 0.9:
					rate *= 0.3
				var count := int(rate)
				counter += 1
				if _rand(seed, counter, 1) < rate - count:
					count += 1
				var picks: Array = mix["picks"]
				var total: float = mix["total"]
				for k in count:
					counter += 1
					var pick := _rand(seed, counter, 2) * total
					var chosen := int(picks[0][0])
					for item in picks:
						pick -= float(item[1])
						if pick <= 0.0:
							chosen = int(item[0])
							break
					var x := x0 + _rand(seed, counter, 3) * CELL
					var z := z0 + _rand(seed, counter, 4) * CELL
					# Not on a road or a site at the cell's edge, nor in the lake.
					if (terrain.call("surface_at", x, z) as Vector2i).x != 0:
						continue
					var ground := float(terrain.call("height_at", x, z))
					if ground < MapInfo.LAKE_Y + 0.3:
						continue
					var r := _rand(seed, counter, 5)
					var shape := 0 if r < 0.25 else (1 if r < 0.7 else 2)
					var key := chosen * 3 + shape
					if not per_species.has(key):
						per_species[key] = []
					per_species[key].append([x - corner.x, ground - base_y, z - corner.y, _rand(seed, counter, 6) * TAU,
							0.85 + 0.3 * _rand(seed, counter, 7), shape, _rand(seed, counter, 8)])
	var fields: Dictionary = {}
	var shrubs: Dictionary = {}
	for key in per_species:
		var index: int = key / 3
		var row: Dictionary = species[index]
		var list: Array = per_species[key]
		var heights_of: Array = row["height"]
		var small_plant: bool = row["small"] or row["grass"]
		var shrub_reach: float = settings[1]
		var solid := bool(row["solid"])
		var buffer := PackedFloat32Array()
		buffer.resize(list.size() * 16)
		var colliders := PackedFloat64Array()
		for i in list.size():
			var p: Array = list[i]
			var size: float = p[4]
			var basis := Basis(Vector3.UP, p[3]).scaled(Vector3.ONE * size)
			var origin := Vector3(p[0], p[1], p[2])
			var shape_height: float = [lerpf(heights_of[0], heights_of[1], 0.15), heights_of[1], (heights_of[0] + heights_of[1]) * 0.5][int(p[5])]
			var tall := shape_height * size
			var custom := Color(float(p[5]), p[6], SMALL_RANGE if small_plant else shrub_reach, tall)
			# MultiMesh's own layout: the basis by rows, each with its origin
			# component, then the custom data.
			var b := i * 16
			buffer[b] = basis.x.x
			buffer[b + 1] = basis.y.x
			buffer[b + 2] = basis.z.x
			buffer[b + 3] = origin.x
			buffer[b + 4] = basis.x.y
			buffer[b + 5] = basis.y.y
			buffer[b + 6] = basis.z.y
			buffer[b + 7] = origin.y
			buffer[b + 8] = basis.x.z
			buffer[b + 9] = basis.y.z
			buffer[b + 10] = basis.z.z
			buffer[b + 11] = origin.z
			buffer[b + 12] = custom.r
			buffer[b + 13] = custom.g
			buffer[b + 14] = custom.b
			buffer[b + 15] = custom.a
			if solid and tall > 1.0:
				colliders.append(p[0])
				colliders.append(p[1] + tall * 0.5)
				colliders.append(p[2])
				colliders.append(tall)
		fields[key] = buffer
		shrubs[key] = colliders
	out.append({"base_y": base_y, "small": small, "keys": per_species.keys(), "fields": fields, "shrubs": shrubs})


## Puts a worked-out square (_plan_square) in the world: its holder, one
## MultiMesh a species and shape, and the solid shrubs, in the order _build
## made them before Build 99.
func _place_square(square: Vector2i, plan: Dictionary, near: bool) -> Dictionary:
	var holder := Node3D.new()
	holder.name = "Plants %d %d" % [square.x, square.y]
	add_child(holder)
	var corner := Vector2(square) * TILE
	var base_y: float = plan["base_y"]
	holder.global_position = Origin.to_world(Vector3(corner.x, base_y, corner.y))
	var small: bool = plan.get("small", false)
	var meshes: Dictionary = {}
	var body: StaticBody3D = null
	for key in plan["keys"]:
		var index: int = key / 3
		var row: Dictionary = species[index]
		var buffer: PackedFloat32Array = plan["fields"][key]
		var field := MultiMesh.new()
		field.transform_format = MultiMesh.TRANSFORM_3D
		field.use_custom_data = true
		field.mesh = _mesh_for(key, near)
		field.instance_count = buffer.size() / 16
		field.buffer = buffer
		var colliders: PackedFloat64Array = plan["shrubs"][key]
		for c in range(0, colliders.size(), 4):
			if body == null:
				body = StaticBody3D.new()
				body.name = "Shrubs"
				body.collision_layer = Units.LAYER_PLANTS
				body.collision_mask = Units.LAYER_PLAYER
				holder.add_child(body)
			var collider := CollisionShape3D.new()
			collider.shape = _shape(colliders[c + 3])
			collider.position = Vector3(colliders[c], colliders[c + 1], colliders[c + 2])
			body.add_child(collider)
		var instance := MultiMeshInstance3D.new()
		instance.multimesh = field
		instance.material_override = _look
		instance.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if bool(row["solid"]) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		instance.custom_aabb = AABB(Vector3(-2.0, -40.0, -2.0), Vector3(TILE + 4.0, 85.0, TILE + 4.0))
		holder.add_child(instance)
		meshes[key] = instance
	return {"holder": holder, "small": small, "near": near, "meshes": meshes}


## The mesh for a square's plants of one species and shape (key = species * 3
## + shape): that shape alone close by, the crossed cards further off.
func _mesh_for(key: int, near: bool) -> Mesh:
	return (_full[key / 3] as Array)[key % 3] if near else _far[key / 3]


## Splits a species' mesh (its three shapes in one, told apart by UV2.y) into
## one mesh a shape. Before Build 67 every plant drew all three and the shader
## hid two, so a close plant cost three times the points it showed; the
## shader's own test still passes, so they look the same.
static func _split_shapes(mesh: Mesh) -> Array:
	var arrays := mesh.surface_get_arrays(0)
	var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var out: Array = []
	for shape in 3:
		var keep := PackedInt32Array()
		for i in uv2.size():
			if absf(uv2[i].y - shape) < 0.5 or uv2[i].y < -0.5:
				keep.append(i)
		if keep.size() == uv2.size():
			out.append(mesh)   # one shape only, or none told apart: as it was
			continue
		var part := []
		part.resize(Mesh.ARRAY_MAX)
		for slot in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_COLOR]:
			var source = arrays[slot]
			if source == null:
				continue
			var picked = source.duplicate()
			picked.resize(keep.size())
			for k in keep.size():
				picked[k] = source[keep[k]]
			part[slot] = picked
		var split := ArrayMesh.new()
		split.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, part)
		out.append(split)
	return out


## The species a cell picks from: each community's members weighted by
## their share and by a slow noise of their own (drifts and clumps), with no
## species above MAX_SHARE of the patch but rough fescue on the prairie.
## Returns {picks: [[species, weight]], total, rate} or {} for nothing.
func _mix(shares: PackedFloat32Array, at: Vector2, small: bool, small_level: int, small_shrubs: float) -> Dictionary:
	var weights: Dictionary = {}
	var rate := 0.0
	var all_weight := 0.0    # the members' shares, and of those the ones drawn at this setting
	var kept_weight := 0.0
	for c in shares.size():
		var share := shares[c]
		if share <= 0.001:
			continue
		rate += share * _density[c]
		for item in (_members_small[c] if small else _members_shrub[c]):
			var index: int = item[0]
			var row: Dictionary = species[index]
			all_weight += share * float(item[1])
			if small and small_level == 1 and not bool(row["grass"]):
				continue
			kept_weight += share * float(item[1])
			if not small and not bool(row["solid"]) and _rand(index, int(at.x * 7.0 + at.y * 13.0), 9) > small_shrubs:
				continue
			var drift := _noise(at.x / (9.0 if small else 14.0), at.y / (9.0 if small else 14.0), index * 31 + 5)
			drift = smoothstep(0.25, 0.85, drift)
			var w: float = share * float(item[1]) * (0.08 + drift * drift * 1.9)
			weights[index] = float(weights.get(index, 0.0)) + w
	if weights.is_empty():
		return {}
	# Grasses only (Short): just the grasses' own share of the plants, not the
	# whole count turned into grass.
	if small and small_level == 1 and all_weight > 0.0:
		rate *= kept_weight / all_weight
	var total := 0.0
	for index in weights:
		total += weights[index]
	# The cap: no one species over MAX_SHARE, but rough fescue on the prairie.
	var picks: Array = []
	var capped := 0.0
	for index in weights:
		var w: float = weights[index]
		var cap := total * MAX_SHARE
		if bool(species[index]["over_cap"]) and shares[PRAIRIE] > 0.5:
			cap = total
		w = minf(w, cap)
		capped += w
		picks.append([index, w])
	return {"picks": picks, "total": capped, "rate": rate}


func _shape(height: float) -> CylinderShape3D:
	var key := ceilf(height * 4.0) / 4.0
	if not _shape_cache.has(key):
		var cylinder := CylinderShape3D.new()
		cylinder.radius = 0.15 + 0.05 * key
		cylinder.height = key
		_shape_cache[key] = cylinder
	return _shape_cache[key]


static func _rand(a: int, b: int, c: int) -> float:
	return _hash3(a, b, c * 7919 + 13)


## How many plants of each species are drawn now (for tests).
func count() -> Dictionary:
	var counts: Dictionary = {}
	for square in _tiles:
		for key in _tiles[square]["meshes"]:
			var field: MultiMesh = (_tiles[square]["meshes"][key] as MultiMeshInstance3D).multimesh
			var id: String = species[int(key) / 3]["id"]
			counts[id] = int(counts.get(id, 0)) + field.instance_count
	return counts


## How many squares are built (for tests).
func squares() -> int:
	return _tiles.size()
