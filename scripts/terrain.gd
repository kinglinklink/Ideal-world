extends Node3D
## The world map: Flathead Lake at true size, from the data baked by
## tools/bake_map.py, inside the wide country round it baked by
## tools/bake_far.py. See map_info.gd for where everything sits.
##
## Drawing: a few square grids of vertices follow the camera, each twice as
## coarse as the one inside it, and terrain.gdshader lifts every vertex to the
## height in the baked pictures. One draw per grid; the outermost reaches about
## 49 km from the camera.
##
## Collision: the ground is solid only in 128 m squares near the character
## and near every spawned body, built as they are needed and dropped a few
## seconds after nothing is near them. Each square also holds the trunks of
## its trees.
##
## Also here: the lake surface, and the wall round the edge of the world: the
## four straight sides of a rectangle square to north (MapInfo.EDGE), about
## 128 km across, at the edge of the far terrain. The
## trees are in forest.gd, the airports and buildings in landmarks.gd, the
## real towns (roads, houses, bridges) in towns.gd, and the eight-lane
## highway round the lake and the Wild Horse bridge in highways.gd.
##
## Re-centring (origin.gd): everything here is laid out in map positions under
## this node, and main.gd moves this node by the world offset. So children
## never move themselves; the shaders are told the offset to read the map.
## Functions taking `x, z` want map positions; those taking a Vector3 want a
## world position.

const MapInfo = preload("res://scripts/map_info.gd")
const Native = preload("res://scripts/native.gd")
const Origin = preload("res://scripts/origin.gd")
const Units = preload("res://scripts/units.gd")
const Grass = preload("res://scripts/grass.gd")
const Plants = preload("res://scripts/plants.gd")
const Forest = preload("res://scripts/forest.gd")
const Landmarks = preload("res://scripts/landmarks.gd")
const Towns = preload("res://scripts/towns.gd")
const Highways = preload("res://scripts/highways.gd")
const FarLand = preload("res://scripts/far_land.gd")
const MontanaBlocks = preload("res://scripts/montana_blocks.gd")
const Towers = preload("res://scripts/towers.gd")
const Weather = preload("res://scripts/weather.gd")
const Caves = preload("res://scripts/caves.gd")
const Volcano = preload("res://scripts/volcano.gd")
const MilitaryBase = preload("res://scripts/military_base.gd")
const TERRAIN_SHADER = preload("res://shaders/terrain.gdshader")
const WATER_SHADER = preload("res://shaders/water.gdshader")
const WATER_DETAIL_SHADER = preload("res://shaders/water_detail.gdshader")

const LEVELS := 12           # grids round the camera (12 since Build 97: out to about 196 km, for the state)
const LEVEL_QUADS := 96      # each grid is this many squares across
const FINEST := 2.0          # metres between vertices in the finest grid

const TILE_SAMPLES := 33     # heights across one collision square (4 m apart, the detail data's own spacing)
const PLAYER_REACH := 320.0  # metres round the character kept solid
const BODY_REACH := 200.0    # metres round each spawned body
const LOOKAHEAD := 1.5       # seconds of travel ahead of a moving body also kept solid
const KEEP_TIME := 4.0       # seconds a square lingers after nothing needs it
const REPLAN_TIME := 0.1     # seconds between working out which squares are needed
const TILES_PER_TICK := 1    # squares built per physics step while moving
const GROUND_FRICTION := 0.8

const WALL_HEIGHT := 24.0          # metres of wall you can see above the ground
const WALL_FOOTING := 4.0          # metres it reaches below the ground
const BARRIER_HEIGHT := 12000.0    # the unseen barrier above it reaches this high
const WALL_THICKNESS := 3.0
const WALL_PIECE := 32.0           # metres: the seen wall follows the ground in pieces this long
const WATER_KIND := 5              # the surface kind of the lake in the baked pictures
const NEAR_WATER := 1600.0         # metres across the fine grid of water that carries the waves
const NEAR_WATER_QUADS := 320
## The volcano: the tallest mountain inside the wall, on the west side above
## Lakeside. Its summit is hollowed into a crater when the map loads.
const VOLCANO := Vector2(-10688.0, -17664.0)
const CRATER_RADIUS := 280.0
const CRATER_DEPTH := 150.0
const MAX_HOLES := 8               # cave mouths the ground shader can open

var world: Dictionary = {}         # world.json
var forest: Node3D = null          # forest.gd
var grass: Node3D = null           # grass.gd (Build 63): grass and clutter near the camera
var plants: Node3D = null          # plants.gd (Build 64): the native grasses, wildflowers and shrubs
var landmarks: Node3D = null       # landmarks.gd
var towns: Node3D = null           # towns.gd
var highways: Node3D = null        # highways.gd
var far_land: Node3D = null        # far_land.gd: far lakes, rivers, town blocks
var towers: Node3D = null          # towers.gd
var caves: Node3D = null           # caves.gd
var extra_sources: Array = []      # other things that need solid ground under them: objects with body_motions()
var fleet: Node3D = null           # fleet.gd: vehicles spawned from saves

var _coarse := PackedByteArray()
var _detail := PackedByteArray()
var _far := PackedByteArray()
## The Montana layers (Build 97, tools/bake_montana.py), finest first: the
## city (4 m), the Helena area (16 m), the state (128 m). Each
## [PackedByteArray, origin Vector2, spacing, size Vector2i, scale, offset].
var _extra: Array = []
var _extra_textures: Array = []
## The same lookups in C++ (native.gd's TerrainKernel, Build 75), once the
## maps are read: height_at and is_lake use it when the kernel is on.
var _native: Object = null
var _far_texture: ImageTexture
var _coarse_texture: ImageTexture
var _detail_texture: ImageTexture
var _noise: NoiseTexture2D
var _levels: Array = []            # [MeshInstance3D, ShaderMaterial, vertex spacing]
var _water: MeshInstance3D
var _water_material: ShaderMaterial
var _near_water: MeshInstance3D
var _near_water_material: ShaderMaterial
var _look_timer := 0.0
var volcano_heat := 0.15           # 0 to 1: how hot the crater glows (disasters.gd raises it)
var volcano: Node3D = null         # volcano.gd: the great cone on the summit
var holes: Array = []              # cave mouths: [Vector2 start, Vector2 end, radius], map positions
var _tiles: Dictionary = {}        # Vector2i square -> [StaticBody3D, time it was last needed]
var _pending: Array = []           # squares needed but not built yet, nearest first
var _replan := 0.0
var _player: Node3D = null
var _spawner: Node3D = null
var _clock := 0.0


## Loads the map and builds everything, with solid ground already in place
## round `player`. Call before the first physics step.
func setup(player: Node3D, spawner: Node3D, noise: NoiseTexture2D) -> void:
	add_to_group("terrain")
	_player = player
	_spawner = spawner
	_noise = noise
	world = JSON.parse_string(FileAccess.get_file_as_string(MapInfo.WORLD_FILE))
	var far_data := FarLand.merge_into(world)
	_coarse_texture = _load_heights(MapInfo.COARSE_FILE, true)
	_detail_texture = _load_heights(MapInfo.DETAIL_FILE, false)
	_far_texture = _load_far()
	_load_extra()
	_native = Native.make("TerrainKernel")
	if _native != null:
		_native.set_data(_detail, _coarse, _far)
		if _native.has_method("set_extra"):
			var layers: Array = []
			for item in _extra:
				var layer: Array = item
				var origin: Vector2 = layer[1]
				var size: Vector2i = layer[3]
				layers.append([layer[0], origin.x, origin.y, layer[2], size.x, size.y, layer[4], layer[5]])
			_native.set_extra(layers)
	_build_levels()
	_build_water()
	_build_walls()

	forest = Forest.new()
	forest.terrain = self
	forest.name = "Forest"
	# Lit by SDFGI but not part of it (daylight.gd): as solid blobs in its
	# distance field the crowns shade themselves almost black, and a whole
	# forest takes long to build again after a world shift.
	forest.add_to_group("gi_dynamic")
	add_child(forest)
	forest.setup(world)

	grass = Grass.new()
	grass.name = "Grass"
	grass.add_to_group("gi_dynamic")
	add_child(grass)
	grass.setup(self)
	grass.set_reach(0.0)

	plants = Plants.new()
	plants.name = "Plants"
	add_child(plants)
	plants.setup(self)

	landmarks = Landmarks.new()
	landmarks.name = "Landmarks"
	add_child(landmarks)
	landmarks.setup(world)

	towns = Towns.new()
	towns.name = "Towns"
	add_child(towns)
	towns.setup(world)

	far_land = FarLand.new()
	far_land.name = "FarLand"
	add_child(far_land)
	far_land.setup(far_data)

	var blocks := MontanaBlocks.new()
	blocks.name = "MontanaBlocks"
	add_child(blocks)

	highways = Highways.new()
	highways.name = "Highways"
	add_child(highways)
	highways.setup(self)

	towers = Towers.new()
	towers.name = "Towers"
	add_child(towers)
	towers.setup(self, world)
	caves = Caves.new()
	caves.name = "Caves"
	add_child(caves)
	caves.setup(self)
	forest.clearings = towers.clearings()
	forest.clearings.append_array(caves.clearings())
	landmarks.map_points.append_array(towers.map_points)
	landmarks.map_points.append_array(caves.map_points)
	landmarks.map_points.append([VOLCANO, "Volcano"])
	forest.clearings.append([VOLCANO, 3200.0])
	landmarks.map_points.append([MilitaryBase.CENTRE, "Military base"])
	forest.clearings.append([MilitaryBase.CENTRE, 900.0])
	volcano = Volcano.new()
	volcano.name = "Volcano"
	add_child(volcano)
	volcano.setup(self, noise)

	# Solid ground round the start, before anything can fall.
	_build_all_needed()


func _load_heights(path: String, coarse: bool) -> ImageTexture:
	var image := Image.load_from_file(path)
	if image == null or image.is_empty():
		push_error("Could not read the map file %s. Run tools/bake_map.py." % path)
		image = Image.create_empty(2, 2, false, Image.FORMAT_RGB8)
	if image.get_format() != Image.FORMAT_RGB8:
		image.convert(Image.FORMAT_RGB8)
	if coarse:
		_hollow_crater(image)
		_level_base(image)
		_coarse = image.get_data()
	else:
		_detail = image.get_data()
	return ImageTexture.create_from_image(image)


## Hollows the volcano's summit into a bowl CRATER_DEPTH deep, in the coarse
## heights, so the crater is both drawn and solid.
func _hollow_crater(image: Image) -> void:
	var width := image.get_width()
	var height := image.get_height()
	var centre := (VOLCANO - MapInfo.COARSE_ORIGIN) / MapInfo.COARSE_SPACING
	var reach := int(ceil(CRATER_RADIUS / MapInfo.COARSE_SPACING)) + 1
	var peak := -INF
	for gz in range(int(centre.y) - reach, int(centre.y) + reach + 1):
		for gx in range(int(centre.x) - reach, int(centre.x) + reach + 1):
			if gx >= 0 and gz >= 0 and gx < width and gz < height:
				peak = maxf(peak, _pixel_height(image, gx, gz))
	if peak == -INF:
		return
	for gz in range(int(centre.y) - reach, int(centre.y) + reach + 1):
		for gx in range(int(centre.x) - reach, int(centre.x) + reach + 1):
			if gx < 0 or gz < 0 or gx >= width or gz >= height:
				continue
			var r := Vector2(gx, gz).distance_to(centre) * MapInfo.COARSE_SPACING / CRATER_RADIUS
			if r >= 1.0:
				continue
			var floor_height := peak - CRATER_DEPTH * (1.0 - r * r)
			var old := _pixel_height(image, gx, gz)
			if floor_height < old:
				var value := clampi(int(round((floor_height + MapInfo.COARSE_OFFSET) * MapInfo.COARSE_SCALE)), 0, 65535)
				var pixel := image.get_pixel(gx, gz)
				pixel.r = float(value >> 8) / 255.0
				pixel.g = float(value & 255) / 255.0
				image.set_pixel(gx, gz, pixel)


## Flattens the military base's ground (military_base.gd) to its
## GROUND_Y, blending back into the land round it, and marks its runway,
## aprons and road as asphalt and the rest as a levelled site, with no woods.
## The lake's own samples are left alone.
func _level_base(image: Image) -> void:
	var width := image.get_width()
	var height := image.get_height()
	var reach := MilitaryBase.HALF + Vector2.ONE * (MilitaryBase.LEVEL_MARGIN + MilitaryBase.LEVEL_BLEND + 16.0)
	var low := ((MilitaryBase.CENTRE - reach - MapInfo.COARSE_ORIGIN) / MapInfo.COARSE_SPACING).floor()
	var high := ((MilitaryBase.CENTRE + reach - MapInfo.COARSE_ORIGIN) / MapInfo.COARSE_SPACING).ceil()
	var road_end := int(ceil((MilitaryBase.ROAD_END - MapInfo.COARSE_ORIGIN.y) / MapInfo.COARSE_SPACING))
	for gz in range(maxi(int(low.y), 0), mini(maxi(int(high.y), road_end) + 1, height)):
		for gx in range(maxi(int(low.x), 0), mini(int(high.x) + 1, width)):
			var x := MapInfo.COARSE_ORIGIN.x + gx * MapInfo.COARSE_SPACING
			var z := MapInfo.COARSE_ORIGIN.y + gz * MapInfo.COARSE_SPACING
			var pixel := image.get_pixel(gx, gz)
			var blue := int(round(pixel.b * 255.0))
			if blue & 7 == WATER_KIND:
				continue
			var share := MilitaryBase.level_share(x, z)
			var kind := MilitaryBase.surface_kind(x, z)
			if share <= 0.0 and kind < 0:
				continue
			if share > 0.0:
				var old := _pixel_height(image, gx, gz)
				var level := lerpf(old, MilitaryBase.GROUND_Y, share)
				var value := clampi(int(round((level + MapInfo.COARSE_OFFSET) * MapInfo.COARSE_SCALE)), 0, 65535)
				pixel.r = float(value >> 8) / 255.0
				pixel.g = float(value & 255) / 255.0
			if kind >= 0:
				pixel.b = float(kind) / 255.0
			image.set_pixel(gx, gz, pixel)


## The far terrain round the lake map, out to the world's edge.
func _load_far() -> ImageTexture:
	var image := Image.load_from_file(MapInfo.FAR_FILE)
	if image == null or image.is_empty():
		push_error("Could not read the map file %s. Run tools/bake_far.py." % MapInfo.FAR_FILE)
		image = Image.create_empty(2, 2, false, Image.FORMAT_RGB8)
	if image.get_format() != Image.FORMAT_RGB8:
		image.convert(Image.FORMAT_RGB8)
	_far = image.get_data()
	return ImageTexture.create_from_image(image)


## The Montana layers (Build 97). A missing picture is left out, and the
## world ends at the far terrain as before.
func _load_extra() -> void:
	var specs := [
		[MapInfo.CITY_FILE, MapInfo.CITY_ORIGIN, MapInfo.CITY_SPACING, MapInfo.CITY_SIZE, MapInfo.CITY_SCALE, MapInfo.CITY_OFFSET],
		[MapInfo.HELENA_FILE, MapInfo.HELENA_ORIGIN, MapInfo.HELENA_SPACING, MapInfo.HELENA_SIZE, MapInfo.HELENA_SCALE, MapInfo.HELENA_OFFSET],
		[MapInfo.STATE_FILE, MapInfo.STATE_ORIGIN, MapInfo.STATE_SPACING, MapInfo.STATE_SIZE, MapInfo.STATE_SCALE, MapInfo.STATE_OFFSET],
	]
	for spec in specs:
		var item: Array = spec
		var image: Image = null
		if FileAccess.file_exists(str(item[0])):
			image = Image.load_from_file(str(item[0]))
		if image == null or image.is_empty():
			push_warning("Map layer %s is missing. Run tools/bake_montana.py." % item[0])
			_extra_textures.append(null)
			continue
		if image.get_format() != Image.FORMAT_RGB8:
			image.convert(Image.FORMAT_RGB8)
		var size: Vector2i = item[3]
		if image.get_width() != size.x or image.get_height() != size.y:
			push_error("Map layer %s is %d x %d, not %s" % [item[0], image.get_width(), image.get_height(), size])
			_extra_textures.append(null)
			continue
		_extra.append([image.get_data(), item[1], item[2], size, item[4], item[5]])
		_extra_textures.append(ImageTexture.create_from_image(image))


## The Montana layer holding a map position, as [layer, gx, gz], or [] inside
## the far terrain (or with no Montana layers). The last (the state) is
## clamped.
func _extra_cell(x: float, z: float) -> Array:
	if _extra.is_empty():
		return []
	var fx := (x - MapInfo.FAR_ORIGIN.x) / MapInfo.FAR_SPACING
	var fz := (z - MapInfo.FAR_ORIGIN.y) / MapInfo.FAR_SPACING
	if fx >= 0.0 and fz >= 0.0 and fx <= MapInfo.FAR_SIZE.x - 1.001 and fz <= MapInfo.FAR_SIZE.y - 1.001:
		return []
	for index in _extra.size():
		var layer: Array = _extra[index]
		var origin: Vector2 = layer[1]
		var spacing: float = layer[2]
		var size: Vector2i = layer[3]
		var gx := (x - origin.x) / spacing
		var gz := (z - origin.y) / spacing
		if index == _extra.size() - 1 or (gx >= 0.0 and gz >= 0.0 and gx <= size.x - 1.001 and gz <= size.y - 1.001):
			return [layer, clampf(gx, 0.0, size.x - 1.001), clampf(gz, 0.0, size.y - 1.001)]
	return []


static func _pixel_height(image: Image, gx: int, gz: int) -> float:
	var pixel := image.get_pixel(gx, gz)
	var value := int(round(pixel.r * 255.0)) * 256 + int(round(pixel.g * 255.0))
	return float(value) / MapInfo.COARSE_SCALE - MapInfo.COARSE_OFFSET


# --- Heights -----------------------------------------------------------------

## The ground height at a point, in metres above the build pad. Matches what
## is drawn and what is solid.
func height_at(x: float, z: float) -> float:
	if _native != null and Native.enabled:
		if not Native.cross_check:
			return _native.height_at(x, z)
		var mine := _height_gd(x, z)
		var native_says: float = _native.height_at(x, z)
		Native.cross_heights += 1
		if native_says != mine:
			Native.note_difference("height at (%s, %s): native %s, GDScript %s" % [x, z, native_says, mine])
		return mine
	return _height_gd(x, z)


func _height_gd(x: float, z: float) -> float:
	var gx := (x - MapInfo.DETAIL_ORIGIN.x) / MapInfo.DETAIL_SPACING
	var gz := (z - MapInfo.DETAIL_ORIGIN.y) / MapInfo.DETAIL_SPACING
	if gx >= 0.0 and gz >= 0.0 and gx <= MapInfo.DETAIL_SIZE.x - 1.001 and gz <= MapInfo.DETAIL_SIZE.y - 1.001:
		return _bilinear(_detail, MapInfo.DETAIL_SIZE.x, gx, gz, MapInfo.DETAIL_SCALE, MapInfo.DETAIL_OFFSET)
	gx = (x - MapInfo.COARSE_ORIGIN.x) / MapInfo.COARSE_SPACING
	gz = (z - MapInfo.COARSE_ORIGIN.y) / MapInfo.COARSE_SPACING
	if (gx >= 0.0 and gz >= 0.0 and gx <= MapInfo.COARSE_SIZE.x - 1.001 and gz <= MapInfo.COARSE_SIZE.y - 1.001) \
			or _far.is_empty():
		gx = clampf(gx, 0.0, MapInfo.COARSE_SIZE.x - 1.001)
		gz = clampf(gz, 0.0, MapInfo.COARSE_SIZE.y - 1.001)
		return _bilinear(_coarse, MapInfo.COARSE_SIZE.x, gx, gz, MapInfo.COARSE_SCALE, MapInfo.COARSE_OFFSET)
	# Beyond the far terrain: Montana (Build 97).
	var cell := _extra_cell(x, z)
	if not cell.is_empty():
		var layer: Array = cell[0]
		var size: Vector2i = layer[3]
		return _bilinear(layer[0], size.x, cell[1], cell[2], layer[4], layer[5])
	# Beyond the lake map: the far terrain, which meets it exactly at its edge.
	gx = clampf((x - MapInfo.FAR_ORIGIN.x) / MapInfo.FAR_SPACING, 0.0, MapInfo.FAR_SIZE.x - 1.001)
	gz = clampf((z - MapInfo.FAR_ORIGIN.y) / MapInfo.FAR_SPACING, 0.0, MapInfo.FAR_SIZE.y - 1.001)
	return _bilinear(_far, MapInfo.FAR_SIZE.x, gx, gz, MapInfo.FAR_SCALE, MapInfo.FAR_OFFSET)


## How wooded the far terrain is at a map position, 0 to 1 (Build 46):
## the wooded bits of the nearest far sample, on natural ground only.
func far_woods(x: float, z: float) -> float:
	var cell := _extra_cell(x, z)
	if not cell.is_empty():
		var layer: Array = cell[0]
		var size: Vector2i = layer[3]
		var data: PackedByteArray = layer[0]
		var index := (int(float(cell[2]) + 0.5) * size.x + int(float(cell[1]) + 0.5)) * 3 + 2
		if index < 0 or index >= data.size():
			return 0.0
		var blue := data[index]
		if blue & 7 != 0:
			return 0.0
		return float(blue >> 3) / 31.0
	if _far.is_empty():
		return 0.0
	var gx := clampi(int(round((x - MapInfo.FAR_ORIGIN.x) / MapInfo.FAR_SPACING)), 0, MapInfo.FAR_SIZE.x - 1)
	var gz := clampi(int(round((z - MapInfo.FAR_ORIGIN.y) / MapInfo.FAR_SPACING)), 0, MapInfo.FAR_SIZE.y - 1)
	var b := _far[(gz * MapInfo.FAR_SIZE.x + gx) * 3 + 2]
	if b & 7 != 0:
		return 0.0
	return float(b >> 3) / 31.0


## The surface at a map position, from the nearest sample of the height
## pictures (Build 64, for plants.gd): Vector2i(kind, wooded), kind 0 for
## natural ground (1 tarmac, 2 gravel, 3 a levelled site, 4 built up,
## WATER_KIND the lake) and wooded from 0 to 31, as the ground shader reads.
func surface_at(x: float, z: float) -> Vector2i:
	var data := _detail
	var width := MapInfo.DETAIL_SIZE.x
	var gx := (x - MapInfo.DETAIL_ORIGIN.x) / MapInfo.DETAIL_SPACING
	var gz := (z - MapInfo.DETAIL_ORIGIN.y) / MapInfo.DETAIL_SPACING
	if gx < 0.0 or gz < 0.0 or gx > MapInfo.DETAIL_SIZE.x - 1.001 or gz > MapInfo.DETAIL_SIZE.y - 1.001:
		data = _coarse
		width = MapInfo.COARSE_SIZE.x
		gx = (x - MapInfo.COARSE_ORIGIN.x) / MapInfo.COARSE_SPACING
		gz = (z - MapInfo.COARSE_ORIGIN.y) / MapInfo.COARSE_SPACING
		if gx < 0.0 or gz < 0.0 or gx > MapInfo.COARSE_SIZE.x - 1.001 or gz > MapInfo.COARSE_SIZE.y - 1.001:
			var cell := _extra_cell(x, z)
			if not cell.is_empty():
				var layer: Array = cell[0]
				data = layer[0]
				width = (layer[3] as Vector2i).x
				gx = cell[1]
				gz = cell[2]
				var at := (int(gz + 0.5) * width + int(gx + 0.5)) * 3 + 2
				if at < 0 or at >= data.size():
					return Vector2i.ZERO
				return Vector2i(data[at] & 7, data[at] >> 3)
			if _far.is_empty():
				return Vector2i.ZERO
			data = _far
			width = MapInfo.FAR_SIZE.x
			gx = clampf((x - MapInfo.FAR_ORIGIN.x) / MapInfo.FAR_SPACING, 0.0, MapInfo.FAR_SIZE.x - 1.001)
			gz = clampf((z - MapInfo.FAR_ORIGIN.y) / MapInfo.FAR_SPACING, 0.0, MapInfo.FAR_SIZE.y - 1.001)
	var index := (int(gz + 0.5) * width + int(gx + 0.5)) * 3 + 2
	if index < 0 or index >= data.size():
		return Vector2i.ZERO
	var b := data[index]
	return Vector2i(b & 7, b >> 3)


## The ground height under a world position.
func ground_at(world_position: Vector3) -> float:
	var map := Origin.to_map(world_position)
	return height_at(map.x, map.z)


## True if a map position is over the lake (not just low ground).
func is_lake(x: float, z: float) -> bool:
	if _native != null and Native.enabled:
		if not Native.cross_check:
			return _native.is_lake(x, z)
		var mine := _lake_gd(x, z)
		Native.cross_heights += 1
		if bool(_native.is_lake(x, z)) != mine:
			Native.note_difference("lake at (%s, %s): GDScript %s" % [x, z, mine])
		return mine
	return _lake_gd(x, z)


func _lake_gd(x: float, z: float) -> bool:
	var gx := (x - MapInfo.DETAIL_ORIGIN.x) / MapInfo.DETAIL_SPACING
	var gz := (z - MapInfo.DETAIL_ORIGIN.y) / MapInfo.DETAIL_SPACING
	var data := _detail
	var width := MapInfo.DETAIL_SIZE.x
	if gx < 0.0 or gz < 0.0 or gx > MapInfo.DETAIL_SIZE.x - 1.001 or gz > MapInfo.DETAIL_SIZE.y - 1.001:
		gx = (x - MapInfo.COARSE_ORIGIN.x) / MapInfo.COARSE_SPACING
		gz = (z - MapInfo.COARSE_ORIGIN.y) / MapInfo.COARSE_SPACING
		if gx < 0.0 or gz < 0.0 or gx > MapInfo.COARSE_SIZE.x - 1.001 or gz > MapInfo.COARSE_SIZE.y - 1.001:
			return false
		data = _coarse
		width = MapInfo.COARSE_SIZE.x
	var index := (int(gz + 0.5) * width + int(gx + 0.5)) * 3 + 2
	if index >= data.size():
		return false
	return data[index] % 8 == WATER_KIND


## True if a world position is over the lake.
func lake_at(world_position: Vector3) -> bool:
	var map := Origin.to_map(world_position)
	return is_lake(map.x, map.z)


static func _bilinear(data: PackedByteArray, width: int, gx: float, gz: float, value_scale: float, offset: float) -> float:
	var col := int(gx)
	var row := int(gz)
	var fx := gx - col
	var fz := gz - row
	var i := (row * width + col) * 3
	var j := i + width * 3
	var h00 := float(data[i] * 256 + data[i + 1])
	var h10 := float(data[i + 3] * 256 + data[i + 4])
	var h01 := float(data[j] * 256 + data[j + 1])
	var h11 := float(data[j + 3] * 256 + data[j + 4])
	var value := lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fz)
	return value / value_scale - offset


# --- Drawing -----------------------------------------------------------------

## Opens cave mouths in the ground: drawn as holes, and no ground to stand
## on there (caves.gd builds the rock round them). Each is a capsule: a line
## from `start` to `end` (map positions) and a radius.
func set_holes(mouths: Array) -> void:
	holes = mouths.slice(0, MAX_HOLES)
	var segments := PackedVector4Array()
	var radii := PackedFloat32Array()
	for index in MAX_HOLES:
		if index < holes.size():
			var mouth: Array = holes[index]
			var a: Vector2 = mouth[0]
			var b: Vector2 = mouth[1]
			segments.append(Vector4(a.x, a.y, b.x, b.y))
			radii.append(float(mouth[2]))
		else:
			segments.append(Vector4.ZERO)
			radii.append(0.0)
	for entry in _levels:
		var material: ShaderMaterial = (entry as Array)[1]
		material.set_shader_parameter("holes", segments)
		material.set_shader_parameter("hole_radius", radii)
		material.set_shader_parameter("hole_count", holes.size())
	# Squares of ground already built get rebuilt with their holes.
	for key in _tiles.keys():
		var entry: Array = _tiles[key]
		(entry[0] as Node).queue_free()
	_tiles.clear()
	_build_all_needed()


## True if a map position is inside a cave mouth, `margin` metres wider.
func in_hole(x: float, z: float, margin: float = 0.0) -> bool:
	var point := Vector2(x, z)
	for item in holes:
		var mouth: Array = item
		var a: Vector2 = mouth[0]
		var b: Vector2 = mouth[1]
		var along := b - a
		var t := 0.0
		if along.length_squared() > 0.0001:
			t = clampf((point - a).dot(along) / along.length_squared(), 0.0, 1.0)
		if point.distance_to(a + along * t) < float(mouth[2]) + margin:
			return true
	return false


func _shared_uniforms(material: ShaderMaterial) -> void:
	material.set_shader_parameter("coarse_map", _coarse_texture)
	material.set_shader_parameter("detail_map", _detail_texture)
	material.set_shader_parameter("noise_map", _noise)
	material.set_shader_parameter("coarse_origin", MapInfo.COARSE_ORIGIN)
	material.set_shader_parameter("coarse_spacing", MapInfo.COARSE_SPACING)
	material.set_shader_parameter("coarse_size", Vector2(MapInfo.COARSE_SIZE))
	material.set_shader_parameter("detail_origin", MapInfo.DETAIL_ORIGIN)
	material.set_shader_parameter("detail_spacing", MapInfo.DETAIL_SPACING)
	material.set_shader_parameter("detail_size", Vector2(MapInfo.DETAIL_SIZE))
	material.set_shader_parameter("far_map", _far_texture)
	material.set_shader_parameter("far_origin", MapInfo.FAR_ORIGIN)
	material.set_shader_parameter("far_spacing", MapInfo.FAR_SPACING)
	material.set_shader_parameter("far_size", Vector2(MapInfo.FAR_SIZE))
	material.set_shader_parameter("far_code", Vector2(MapInfo.FAR_SCALE, MapInfo.FAR_OFFSET))
	# Build 97: the Montana layers (a layer left out reads as empty).
	var names := ["city", "helena", "state"]
	var specs := [
		[MapInfo.CITY_ORIGIN, MapInfo.CITY_SPACING, MapInfo.CITY_SIZE, MapInfo.CITY_SCALE, MapInfo.CITY_OFFSET],
		[MapInfo.HELENA_ORIGIN, MapInfo.HELENA_SPACING, MapInfo.HELENA_SIZE, MapInfo.HELENA_SCALE, MapInfo.HELENA_OFFSET],
		[MapInfo.STATE_ORIGIN, MapInfo.STATE_SPACING, MapInfo.STATE_SIZE, MapInfo.STATE_SCALE, MapInfo.STATE_OFFSET],
	]
	for index in names.size():
		var spec: Array = specs[index]
		var texture: Variant = _extra_textures[index] if index < _extra_textures.size() else null
		var prefix: String = names[index]
		material.set_shader_parameter(prefix + "_map", texture)
		material.set_shader_parameter(prefix + "_origin", spec[0])
		material.set_shader_parameter(prefix + "_spacing", spec[1])
		material.set_shader_parameter(prefix + "_size", Vector2(spec[2]) if texture != null else Vector2.ZERO)
		material.set_shader_parameter(prefix + "_code", Vector2(spec[3], spec[4]))
	material.set_shader_parameter("map_offset", Vector2(Origin.offset.x, Origin.offset.z))


## Build 63: the close-up ground set (tools/make_textures.py --ground),
## drawn with Medium textures and up within 150 m (terrain.gdshader).
func _lay_ground_set(material: ShaderMaterial) -> void:
	var pictures: Array = []
	for name in ["shade", "height"]:
		var path := "res://textures/ground/%s.png" % name
		var found: Texture2D = null
		if ResourceLoader.exists(path):
			found = load(path) as Texture2D
		elif FileAccess.file_exists(path):
			var image := Image.load_from_file(ProjectSettings.globalize_path(path))
			image.generate_mipmaps()
			found = ImageTexture.create_from_image(image)
		pictures.append(found)
	if pictures[0] == null or pictures[1] == null:
		return
	material.set_shader_parameter("ground_shade", pictures[0])
	material.set_shader_parameter("ground_height", pictures[1])
	material.set_shader_parameter("use_ground_set", 1.0)


func _build_levels() -> void:
	for level in LEVELS:
		var spacing: float = FINEST * pow(2.0, level)
		var plane := PlaneMesh.new()
		plane.size = Vector2(LEVEL_QUADS, LEVEL_QUADS)
		plane.subdivide_width = LEVEL_QUADS - 1
		plane.subdivide_depth = LEVEL_QUADS - 1
		# The shader moves every vertex, so the usual bounds would be wrong.
		plane.custom_aabb = AABB(Vector3(-LEVEL_QUADS, -1000.0, -LEVEL_QUADS), Vector3(LEVEL_QUADS * 2.0, 6000.0, LEVEL_QUADS * 2.0))
		var material := ShaderMaterial.new()
		material.shader = TERRAIN_SHADER
		_shared_uniforms(material)
		material.set_shader_parameter("coarse_code", Vector2(MapInfo.COARSE_SCALE, MapInfo.COARSE_OFFSET))
		material.set_shader_parameter("detail_code", Vector2(MapInfo.DETAIL_SCALE, MapInfo.DETAIL_OFFSET))
		material.set_shader_parameter("lake_y", MapInfo.LAKE_Y)
		material.set_shader_parameter("base_elevation", MapInfo.BASE_ELEVATION)
		_lay_ground_set(material)
		material.set_shader_parameter("vertex_step", spacing)
		material.set_shader_parameter("inner_box", Vector4.ZERO)
		material.set_shader_parameter("volcano", Vector4(VOLCANO.x, VOLCANO.y, Volcano.CRATER_RADIUS, volcano_heat))
		plane.material = material
		var ring := MeshInstance3D.new()
		ring.name = "Ground%d" % level
		ring.mesh = plane
		ring.scale = Vector3(spacing, 1.0, spacing)
		if level > 3:
			ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(ring)
		_levels.append([ring, material, spacing])
	_place_levels(Vector3.ZERO)


## Centres every grid on the camera, each snapped to its own vertex spacing
## so the ground does not shimmer as the camera moves.
func _place_levels(eye: Vector3) -> void:
	var inner_centre := Vector2.ZERO
	var inner_half := 0.0
	for level in _levels.size():
		var entry: Array = _levels[level]
		var ring: MeshInstance3D = entry[0]
		var material: ShaderMaterial = entry[1]
		var spacing: float = entry[2]
		var snap := spacing * 2.0
		var centre := Vector2(floorf(eye.x / snap) * snap, floorf(eye.z / snap) * snap)
		ring.position = Vector3(centre.x, 0.0, centre.y)
		if level == 0:
			material.set_shader_parameter("inner_box", Vector4.ZERO)
		else:
			# Leave a hole for the finer grid, less one of its squares, so the
			# two overlap a little and no crack shows between them.
			var finer: float = spacing * 0.5
			material.set_shader_parameter("inner_box",
					Vector4(inner_centre.x, inner_centre.y, inner_half - finer, 1.0))
		inner_centre = centre
		inner_half = LEVEL_QUADS * 0.5 * spacing


func _build_water() -> void:
	var sheet := PlaneMesh.new()
	sheet.size = Vector2(80000.0, 80000.0)
	var material := ShaderMaterial.new()
	material.shader = WATER_SHADER
	_water_uniforms(material)
	sheet.material = material
	_water_material = material
	# The fine grid near the camera, which carries the waves.
	var grid := PlaneMesh.new()
	grid.size = Vector2(NEAR_WATER, NEAR_WATER)
	grid.subdivide_width = NEAR_WATER_QUADS - 1
	grid.subdivide_depth = NEAR_WATER_QUADS - 1
	grid.custom_aabb = AABB(Vector3(-NEAR_WATER, -60.0, -NEAR_WATER), Vector3(NEAR_WATER * 2.0, 2200.0, NEAR_WATER * 2.0))
	var near_material := ShaderMaterial.new()
	near_material.shader = WATER_SHADER
	_water_uniforms(near_material)
	near_material.set_shader_parameter("near_grid", true)
	grid.material = near_material
	_near_water_material = near_material
	_near_water = MeshInstance3D.new()
	_near_water.name = "LakeWaves"
	_near_water.mesh = grid
	_near_water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_near_water.position = Vector3(0.0, MapInfo.LAKE_Y, 0.0)
	_near_water.add_to_group("gi_dynamic")   # its waves move: lit by SDFGI, not part of it
	add_child(_near_water)
	_water = MeshInstance3D.new()
	_water.name = "Lake"
	_water.mesh = sheet
	_water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var middle := MapInfo.COARSE_ORIGIN + Vector2(MapInfo.COARSE_SIZE) * MapInfo.COARSE_SPACING * 0.5
	_water.position = Vector3(middle.x, MapInfo.LAKE_Y, middle.y)
	_water.add_to_group("gi_dynamic")
	add_child(_water)


## The wall round the world: the four sides of the rectangle MapInfo.EDGE,
## at the edge of the far terrain. (world.json's "walls" is the old, smaller
## rectangle round the lake: the blimps, enemy jets and ground targets still
## keep to it.) A stone wall you can see follows the ground in short pieces, all in one
## straight line per side, so there are no corners to snag on. Each side's
## solid part is a single straight slab from below the lowest ground along it
## up to the barrier height, so nothing can fly out either.
func _build_walls() -> void:
	var edge := MapInfo.EDGE
	var piece_length := WALL_PIECE * (4.0 if edge.z - edge.x > 200000.0 else 1.0)
	var lines: Array = [[[edge.x, edge.y], [edge.z, edge.y], [edge.z, edge.w], [edge.x, edge.w]]]
	var body := StaticBody3D.new()
	body.physics_material_override = Units.world_surface()
	body.name = "Wall"
	body.collision_layer = Units.LAYER_WORLD
	body.collision_mask = 0
	add_child(body)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for line in lines:
		var points: Array = line
		for index in points.size():
			var a_point: Array = points[index]
			var b_point: Array = points[(index + 1) % points.size()]
			var a := Vector2(float(a_point[0]), float(a_point[1]))
			var b := Vector2(float(b_point[0]), float(b_point[1]))
			var length := a.distance_to(b)
			if length < 0.5:
				continue
			var pieces := maxi(1, int(ceil(length / piece_length)))
			var lowest := INF
			var previous := a
			var previous_ground := height_at(a.x, a.y)
			for piece in range(1, pieces + 1):
				var next := a.lerp(b, float(piece) / pieces)
				var next_ground := height_at(next.x, next.y)
				var middle := (previous + next) * 0.5
				var middle_ground := height_at(middle.x, middle.y)
				var low := minf(minf(previous_ground, next_ground), middle_ground) - WALL_FOOTING
				var high := maxf(maxf(previous_ground, next_ground), middle_ground) + WALL_HEIGHT
				lowest = minf(lowest, low)
				var corners := [Vector3(previous.x, low, previous.y), Vector3(next.x, low, next.y),
						Vector3(next.x, high, next.y), Vector3(previous.x, high, previous.y)]
				# One face; the stone is drawn from both sides.
				for face in [[0, 1, 2], [0, 2, 3]]:
					var tri: Array = face
					for corner in tri:
						var at: Vector3 = corners[corner]
						surface.add_vertex(at)
				previous = next
				previous_ground = next_ground
			var slab := BoxShape3D.new()
			slab.size = Vector3(length + WALL_THICKNESS, BARRIER_HEIGHT, WALL_THICKNESS)
			var collider := CollisionShape3D.new()
			collider.shape = slab
			var along := (b - a) / length
			var turn := Basis(Vector3(along.x, 0.0, along.y), Vector3.UP, Vector3(-along.y, 0.0, along.x))
			var centre := (a + b) * 0.5
			collider.transform = Transform3D(turn, Vector3(centre.x, lowest + BARRIER_HEIGHT * 0.5, centre.y))
			body.add_child(collider)
	surface.generate_normals()
	var mesh := surface.commit()
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.55, 0.53, 0.50)
	stone.roughness = 1.0
	stone.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, stone)
	var wall := MeshInstance3D.new()
	wall.name = "WallStone"
	wall.mesh = mesh
	body.add_child(wall)


func _water_uniforms(material: ShaderMaterial) -> void:
	_shared_uniforms(material)
	material.set_shader_parameter("coarse_code", Vector2(MapInfo.COARSE_SCALE, MapInfo.COARSE_OFFSET))
	material.set_shader_parameter("detail_code", Vector2(MapInfo.DETAIL_SCALE, MapInfo.DETAIL_OFFSET))
	material.set_shader_parameter("lake_y", MapInfo.LAKE_Y)
	material.set_shader_parameter("tsunami_width", Weather.TSUNAMI_WIDTH)


# --- Every frame -------------------------------------------------------------

func _process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera != null and not _levels.is_empty():
		var eye := Origin.to_map(camera.global_position)
		_place_levels(eye)
		_place_near_water(eye)
	_run_water_look()
	_look_timer -= delta
	if _look_timer <= 0.0:
		_look_timer = 0.25
		_run_ground_look()


## The fine water grid follows the camera, in steps of two of its squares so
## the waves do not swim.
func _place_near_water(eye: Vector3) -> void:
	if _near_water == null:
		return
	var step := NEAR_WATER / NEAR_WATER_QUADS * 2.0
	var centre := Vector2(floorf(eye.x / step) * step, floorf(eye.z / step) * step)
	_near_water.position = Vector3(centre.x, MapInfo.LAKE_Y, centre.y)
	var box := Vector4(centre.x, centre.y, NEAR_WATER * 0.5, 1.0)
	_near_water_material.set_shader_parameter("near_box", box)
	_water_material.set_shader_parameter("near_box", box)


## The waves, a tsunami and stormy water, from weather.gd.
func _run_water_look() -> void:
	var weather: Node = Weather.instance
	if weather == null:
		return
	var wave: Dictionary = weather.tsunami
	var surge := Vector4.ZERO
	if not wave.is_empty():
		var centre: Vector2 = wave["centre"]
		surge = Vector4(centre.x, centre.y, float(wave["radius"]), float(wave["amp"]))
	for material in [_water_material, _near_water_material]:
		var look := material as ShaderMaterial
		if look == null:
			continue
		look.set_shader_parameter("wave_height", weather.wave_height)
		look.set_shader_parameter("wind_angle", weather.wind_angle)
		look.set_shader_parameter("wave_phase", weather.wave_phase)
		look.set_shader_parameter("tsunami", surge)
		look.set_shader_parameter("storm", clampf(float(weather.darkness) * 1.3, 0.0, 1.0))
		look.set_shader_parameter("rain", clampf(float(weather.precipitation), 0.0, 1.0) if str(weather.kind) != "snow" else 0.0)


## The seasons on the ground, wet ground in the rain, and the volcano's glow.
func _run_ground_look() -> void:
	var weather: Node = Weather.instance
	for entry in _levels:
		var material: ShaderMaterial = (entry as Array)[1]
		material.set_shader_parameter("volcano", Vector4(VOLCANO.x, VOLCANO.y, Volcano.CRATER_RADIUS, volcano_heat))
		if weather != null:
			material.set_shader_parameter("snow_line", weather.snow_line)
			material.set_shader_parameter("autumn", weather.autumn)
			material.set_shader_parameter("spring_green", weather.spring)
			material.set_shader_parameter("cold", weather.cold)
			material.set_shader_parameter("wet", clampf(float(weather.precipitation), 0.0, 1.0) * (1.0 if weather.cold < 0.6 else 0.3))
	if forest != null and weather != null:
		forest.set_season(weather.autumn, weather.snow_line - MapInfo.BASE_ELEVATION, weather.cold)


## Build 63: with effects on Medium and up the lake shows what is under it,
## coloured by depth and bent by the ripples, with light playing on the bed
## and rain rings (water_detail.gdshader); on Low it is drawn as before.
func set_water_detail(on: bool) -> void:
	for look in [_water_material, _near_water_material]:
		if look != null:
			look.shader = WATER_DETAIL_SHADER if on else WATER_SHADER


## Called by main.gd after the world has shifted (this node has already moved).
func origin_shifted() -> void:
	var offset := Vector2(Origin.offset.x, Origin.offset.z)
	for entry in _levels:
		var level: Array = entry
		var material: ShaderMaterial = level[1]
		material.set_shader_parameter("map_offset", offset)
	if _water_material != null:
		_water_material.set_shader_parameter("map_offset", offset)
	if _near_water_material != null:
		_near_water_material.set_shader_parameter("map_offset", offset)
	if towers != null:
		towers.origin_shifted()
	var camera := get_viewport().get_camera_3d()
	if camera != null:
		_place_levels(Origin.to_map(camera.global_position))


func _physics_process(delta: float) -> void:
	_clock += delta
	_replan -= delta
	if _replan <= 0.0:
		_replan = REPLAN_TIME
		_plan_tiles()
	var built := 0
	while built < TILES_PER_TICK and not _pending.is_empty():
		var square: Vector2i = _pending.pop_front()
		if not _tiles.has(square):
			_tiles[square] = [_make_tile(square), _clock]
			built += 1


# --- Collision ---------------------------------------------------------------

## Makes the ground solid at once wherever the character and the spawned
## bodies are now: after the build is moved far in one go.
func make_solid_now() -> void:
	_build_all_needed()


## Builds every solid square needed right now, at once. Used at the start.
func _build_all_needed() -> void:
	_plan_tiles()
	for key in _pending:
		var square: Vector2i = key
		if not _tiles.has(square):
			_tiles[square] = [_make_tile(square), _clock]
	_pending.clear()


## Works out which solid squares are needed now: marks the ones already
## built, queues the rest nearest first, and drops the ones that have not
## been needed for a while.
func _plan_tiles() -> void:
	var wanted: Dictionary = {}
	if _player != null:
		_want_round(wanted, Origin.to_map(_player.global_position), PLAYER_REACH)
	if _spawner != null and bool(_spawner.spawned):
		for item in _spawner.body_motions():
			var motion: Array = item
			var at: Vector3 = Origin.to_map(motion[0])
			var moving: Vector3 = motion[1]
			_want_round(wanted, at, BODY_REACH)
			if moving.length() > 1.0:
				_want_round(wanted, at + moving * LOOKAHEAD, BODY_REACH)
	if fleet != null:
		for item in fleet.body_motions():
			var motion: Array = item
			var at: Vector3 = Origin.to_map(motion[0])
			var moving: Vector3 = motion[1]
			_want_round(wanted, at, BODY_REACH)
			_want_round(wanted, at + moving * LOOKAHEAD, BODY_REACH)
	for source in extra_sources:
		if not is_instance_valid(source):
			continue
		for item in source.body_motions():
			var motion: Array = item
			var at: Vector3 = Origin.to_map(motion[0])
			_want_round(wanted, at, BODY_REACH)
	if towers != null:
		for item in towers.debris_motions():
			var motion: Array = item
			var at: Vector3 = Origin.to_map(motion[0])
			var moving: Vector3 = motion[1]
			_want_round(wanted, at, BODY_REACH)
			_want_round(wanted, at + moving * LOOKAHEAD, BODY_REACH)
	_pending.clear()
	for key in wanted:
		var square: Vector2i = key
		if _tiles.has(square):
			var entry: Array = _tiles[square]
			entry[1] = _clock
		else:
			_pending.append(square)
	# The nearest squares first, so the ground under the character comes first.
	if _player != null and _pending.size() > 1:
		var spot := Origin.to_map(_player.global_position)
		var here := Vector2(spot.x, spot.z) / MapInfo.TILE - Vector2(0.5, 0.5)
		_pending.sort_custom(func(p: Vector2i, q: Vector2i) -> bool:
			return (Vector2(p) - here).length_squared() < (Vector2(q) - here).length_squared())
	var stale: Array = []
	for key in _tiles:
		var entry: Array = _tiles[key]
		if _clock - float(entry[1]) > KEEP_TIME:
			stale.append(key)
	for key in stale:
		var entry: Array = _tiles[key]
		var tile: Node = entry[0]
		tile.queue_free()
		_tiles.erase(key)


func _want_round(wanted: Dictionary, at: Vector3, reach: float) -> void:
	var tile := MapInfo.TILE
	var low := Vector2i(floori((at.x - reach) / tile), floori((at.z - reach) / tile))
	var high := Vector2i(floori((at.x + reach) / tile), floori((at.z + reach) / tile))
	for i in range(low.x, high.x + 1):
		for k in range(low.y, high.y + 1):
			wanted[Vector2i(i, k)] = true


func _tile_near_hole(x0: float, z0: float, tile: float) -> bool:
	var middle := Vector2(x0 + tile * 0.5, z0 + tile * 0.5)
	for item in holes:
		var mouth: Array = item
		var a: Vector2 = mouth[0]
		var b: Vector2 = mouth[1]
		var reach: float = tile * 0.75 + float(mouth[2]) + a.distance_to(b)
		if middle.distance_to((a + b) * 0.5) < reach:
			return true
	return false


## One solid 128 m square of ground, with its tree trunks.
func _make_tile(square: Vector2i) -> StaticBody3D:
	var tile := MapInfo.TILE
	var step := tile / float(TILE_SAMPLES - 1)
	var x0 := square.x * tile
	var z0 := square.y * tile
	var heights := PackedFloat32Array()
	heights.resize(TILE_SAMPLES * TILE_SAMPLES)
	var holed := not holes.is_empty() and _tile_near_hole(x0, z0, tile)
	for row in TILE_SAMPLES:
		for col in TILE_SAMPLES:
			# The shape is scaled up by `step`, so its heights are scaled down.
			# Inside a cave mouth there is no ground: NaN leaves a hole.
			if holed and in_hole(x0 + col * step, z0 + row * step):
				heights[row * TILE_SAMPLES + col] = NAN
			else:
				heights[row * TILE_SAMPLES + col] = height_at(x0 + col * step, z0 + row * step) / step
	var shape := HeightMapShape3D.new()
	shape.map_width = TILE_SAMPLES
	shape.map_depth = TILE_SAMPLES
	shape.map_data = heights
	var collider := CollisionShape3D.new()
	collider.shape = shape
	collider.transform = Transform3D(Basis.from_scale(Vector3(step, step, step)),
			Vector3(x0 + tile * 0.5, 0.0, z0 + tile * 0.5))
	var body := StaticBody3D.new()
	body.physics_material_override = Units.world_surface()
	body.name = "Ground_%d_%d" % [square.x, square.y]
	body.collision_layer = Units.LAYER_WORLD
	body.collision_mask = 0
	var surface := PhysicsMaterial.new()
	surface.friction = GROUND_FRICTION
	body.physics_material_override = surface
	body.add_child(collider)
	if forest != null:
		forest.add_trunks(body, square)
	add_child(body)
	return body
