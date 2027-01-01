extends Control
## A small top-down map that stays centred on the player, drawn over a
## picture of the lake baked by tools/bake_map.py. North is up.
##
## It zooms out as you go faster: about 600 m across standing still, out to
## 12 km across in a fast plane.

const MapInfo = preload("res://scripts/map_info.gd")
const Origin = preload("res://scripts/origin.gd")

const NEAR_RANGE := 300.0    # metres from the centre to the edge, standing still
const FAR_RANGE := 6000.0
const RANGE_PER_SPEED := 25.0   # extra metres of range per m/s
const BACKGROUND := Color(0.06, 0.08, 0.11, 0.85)
const BORDER := Color(1.0, 1.0, 1.0, 0.5)
const PLAYER := Color(1.0, 0.85, 0.2)
const PLACE := Color(1.0, 0.82, 0.30)

var player: Node3D = null   # player.gd
var features: Array = []    # each is [Rect2 footprint in world X and Z, colour, label]

var _picture: Texture2D = null
var _picture_area := Rect2()   # the world X and Z the picture covers
var _far_picture: Texture2D = null   # the wide country round the lake, out to the world's edge
var _far_area := MapInfo.FAR_MINIMAP_AREA
var _state_picture: Texture2D = null    # Build 97: the whole state (tools/bake_montana_places.py)
var _state_area := Rect2()
var _helena_picture: Texture2D = null   # Helena and East Helena, street by street
var _helena_area := Rect2()
var _montana_towns: Array = []  # [Vector2, name, size in km2, part of a town]
var _islands: Array = []       # [Vector2, name]
var _places: Array = []        # [Vector2, name]
var _towns: Array = []         # [Vector2, name]
var _range := NEAR_RANGE
var fleet: Node = null          # fleet.gd: its vehicles are marked
var ground_targets: Node = null # ground_targets.gd: its sites are marked
var drones: Node = null        # drones.gd: yours
var enemy_jets: Node = null    # enemy_jets.gd: each jet is marked
var waypoint := Vector2.ZERO    # map x and z, set on the full map (world_map.gd)
var has_waypoint := false
const WAYPOINT := Color(1.0, 0.3, 0.35)
const RADAR_DOT := Color(1.0, 0.12, 0.1)


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(190, 190)


## The lake picture and the places to label, from world.json and landmarks.gd.
func set_world(world: Dictionary, named_places: Array) -> void:
	var image := Image.load_from_file(MapInfo.MINIMAP_FILE)
	if image != null and not image.is_empty():
		_picture = ImageTexture.create_from_image(image)
	var far_image := Image.load_from_file(MapInfo.FAR_MINIMAP_FILE)
	if far_image != null and not far_image.is_empty():
		_far_picture = ImageTexture.create_from_image(far_image)
	var area: Dictionary = world.get("minimap", {})
	_picture_area = Rect2(float(area.get("x0", 0.0)), float(area.get("z0", 0.0)),
			float(area.get("width", 1.0)), float(area.get("depth", 1.0)))
	_islands.clear()
	for item in world.get("islands", []):
		var island: Dictionary = item
		var at: Array = island["at"]
		_islands.append([Vector2(float(at[0]), float(at[1])), str(island["name"])])
	_towns.clear()
	for item in world.get("town_names", []):
		var town: Dictionary = item
		var spot: Array = town["at"]
		_towns.append([Vector2(float(spot[0]), float(spot[1])), str(town["name"])])
	_places = named_places
	_read_montana()


## The state's pictures and its towns' names (Build 97).
func _read_montana() -> void:
	var path := "res://map_data/montana_places.json"
	if not FileAccess.file_exists(path):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		return
	var places: Dictionary = parsed
	var maps: Dictionary = places.get("minimaps", {})
	for item in [["state", "res://map_data/minimap_state.png"], ["helena", "res://map_data/minimap_helena.png"]]:
		var pair: Array = item
		var area: Array = maps.get(pair[0], [])
		var image := Image.load_from_file(str(pair[1])) if FileAccess.file_exists(str(pair[1])) else null
		if area.size() < 4 or image == null or image.is_empty():
			continue
		var rect := Rect2(float(area[0]), float(area[1]), float(area[2]), float(area[3]))
		if pair[0] == "state":
			_state_picture = ImageTexture.create_from_image(image)
			_state_area = rect
		else:
			_helena_picture = ImageTexture.create_from_image(image)
			_helena_area = rect
	_montana_towns.clear()
	for item in places.get("towns", []):
		var town: Dictionary = item
		var spot: Array = town["at"]
		_montana_towns.append([Vector2(float(spot[0]), float(spot[1])), str(town["name"]), float(town.get("size", 0.0)),
				bool(town.get("part", false))])


# What the full map draws too.
func picture() -> Texture2D:
	return _picture


func picture_area() -> Rect2:
	return _picture_area


func far_picture() -> Texture2D:
	return _far_picture


func far_area() -> Rect2:
	return _far_area


func state_picture() -> Texture2D:
	return _state_picture


func state_area() -> Rect2:
	return _state_area


func helena_picture() -> Texture2D:
	return _helena_picture


func helena_area() -> Rect2:
	return _helena_area


## Montana's towns beyond the lake country: [Vector2, name, size km2, part of a town].
func montana_towns() -> Array:
	return _montana_towns


## Draws the part of `picture` (covering `area`, map X and Z) that falls in
## `seen`, onto `target` scaled to fill `screen`. Nothing is drawn outside the
## picture's own area, so its edges are not stretched.
static func draw_picture_part(target: CanvasItem, picture: Texture2D, area: Rect2, seen: Rect2, screen: Rect2) -> void:
	if picture == null or not seen.intersects(area):
		return
	var part := seen.intersection(area)
	var texels := Vector2(picture.get_width(), picture.get_height()) / area.size
	var source := Rect2((part.position - area.position) * texels, part.size * texels)
	var per_metre := screen.size / seen.size
	var dest := Rect2(screen.position + (part.position - seen.position) * per_metre, part.size * per_metre)
	target.draw_texture_rect_region(picture, dest, source)


func islands() -> Array:
	return _islands


func towns() -> Array:
	return _towns


func places() -> Array:
	return _places


## The fleet's vehicles: [Vector2 map x and z, name].
func vehicle_spots() -> Array:
	var spots: Array = []
	if fleet == null:
		return spots
	for item in fleet.positions():
		var pair: Array = item
		var at := Origin.to_map(pair[0])
		spots.append([Vector2(at.x, at.z), str(pair[1])])
	return spots


## Ground target sites with something left standing: map x and z.
func target_sites() -> Array:
	if ground_targets == null:
		return []
	return ground_targets.site_spots()


## A ground target site's mark: a small red cross in a ring.
func draw_target_site(canvas: CanvasItem, spot: Vector2, scale := 1.0) -> void:
	var red := Color(1.0, 0.3, 0.25)
	canvas.draw_arc(spot, 5.0 * scale, 0.0, TAU, 16, red, 1.5 * scale)
	canvas.draw_line(spot + Vector2(-3.5, -3.5) * scale, spot + Vector2(3.5, 3.5) * scale, red, 1.5 * scale)
	canvas.draw_line(spot + Vector2(-3.5, 3.5) * scale, spot + Vector2(3.5, -3.5) * scale, red, 1.5 * scale)


## Metres and compass bearing (0 north, 90 east) from the player to the
## waypoint, or an empty array if there is none.
func waypoint_reading() -> Array:
	if not has_waypoint or player == null:
		return []
	var at := Origin.to_map(player.global_position)
	var offset := waypoint - Vector2(at.x, at.z)
	return [offset.length(), fposmod(rad_to_deg(atan2(offset.x, -offset.y)), 360.0)]


func _process(delta: float) -> void:
	if player != null:
		var moving: Vector3 = player.ride_velocity if player.seated else player.velocity
		var wanted := clampf(NEAR_RANGE + moving.length() * RANGE_PER_SPEED, NEAR_RANGE, FAR_RANGE)
		_range = lerpf(_range, wanted, clampf(delta * 1.5, 0.0, 1.0))
	queue_redraw()


## Where a world position lands on the map, in pixels: east is right and
## north (-Z) is up.
func _to_map(world_x: float, world_z: float, centre: Vector3, pixels_per_metre: float) -> Vector2:
	var half := size * 0.5
	return Vector2(half.x + (world_x - centre.x) * pixels_per_metre,
			half.y + (world_z - centre.z) * pixels_per_metre)


func _draw() -> void:
	var extent := size
	draw_rect(Rect2(Vector2.ZERO, extent), BACKGROUND)
	if player == null:
		return
	var centre := Origin.to_map(player.global_position)   # everything on the map is in map positions
	var pixels_per_metre := extent.x * 0.5 / _range
	var font := get_theme_default_font()

	# The far country, then the lake picture over it, under everything.
	var seen := Rect2(centre.x - _range, centre.z - _range, _range * 2.0, _range * 2.0)
	draw_picture_part(self, _state_picture, _state_area, seen, Rect2(Vector2.ZERO, extent))
	draw_picture_part(self, _far_picture, _far_area, seen, Rect2(Vector2.ZERO, extent))
	draw_picture_part(self, _helena_picture, _helena_area, seen, Rect2(Vector2.ZERO, extent))
	draw_picture_part(self, _picture, _picture_area, seen, Rect2(Vector2.ZERO, extent))

	for feature in features:
		var area: Rect2 = feature[0]
		var tint: Color = feature[1]
		var corner := _to_map(area.position.x, area.position.y, centre, pixels_per_metre)
		var outline := Rect2(corner, area.size * pixels_per_metre)
		if outline.size.x < 2.0:
			outline = Rect2(outline.get_center() - Vector2(1.0, 1.0), Vector2(2.0, 2.0))
		draw_rect(outline, tint)

	# Island names, and the airports and buildings.
	for item in _islands:
		var island: Array = item
		var at: Vector2 = island[0]
		var spot := _to_map(at.x, at.y, centre, pixels_per_metre)
		if Rect2(Vector2.ZERO, extent).grow(40.0).has_point(spot):
			draw_string(font, spot + Vector2(-20.0, 4.0), str(island[1]), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10,
					Color(1.0, 1.0, 1.0, 0.7))
	for item in _towns:
		var town: Array = item
		var at: Vector2 = town[0]
		var spot := _to_map(at.x, at.y, centre, pixels_per_metre)
		if Rect2(Vector2.ZERO, extent).grow(60.0).has_point(spot):
			draw_string(font, spot + Vector2(-24.0, 4.0), str(town[1]).to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11,
					Color(0.85, 0.95, 1.0, 0.85))
	for item in _montana_towns:
		var town: Array = item
		var at: Vector2 = town[0]
		var spot := _to_map(at.x, at.y, centre, pixels_per_metre)
		if Rect2(Vector2.ZERO, extent).grow(60.0).has_point(spot):
			var label := str(town[1]) if bool(town[3]) else str(town[1]).to_upper()
			draw_string(font, spot + Vector2(-24.0, 4.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10 if bool(town[3]) else 11,
					Color(0.85, 0.95, 1.0, 0.7 if bool(town[3]) else 0.85))
	for item in _places:
		var place: Array = item
		var at: Vector2 = place[0]
		var spot := _to_map(at.x, at.y, centre, pixels_per_metre)
		if Rect2(Vector2.ZERO, extent).has_point(spot):
			draw_circle(spot, 3.0, PLACE)
			draw_string(font, spot + Vector2(5.0, 4.0), str(place[1]), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10,
					Color(1.0, 0.92, 0.6, 0.9))

	# Ground target sites: red crosses in rings.
	for item in target_sites():
		var site_at: Vector2 = item
		var site_spot := _to_map(site_at.x, site_at.y, centre, pixels_per_metre)
		if Rect2(Vector2.ZERO, extent).has_point(site_spot):
			draw_target_site(self, site_spot)

	# Service pads (service_pads.gd): blue rings with an S.
	var service: Node = get_tree().get_first_node_in_group("service_pads")
	if service != null:
		for item in service.pad_spots():
			var pad_at: Vector2 = item
			var pad_spot := _to_map(pad_at.x, pad_at.y, centre, pixels_per_metre)
			if Rect2(Vector2.ZERO, extent).has_point(pad_spot):
				draw_circle(pad_spot, 6.0, Color(0.05, 0.06, 0.1, 0.85))
				draw_arc(pad_spot, 5.5, 0.0, TAU, 20, Color(0.35, 0.6, 1.0), 1.5)
				draw_string(font, pad_spot + Vector2(-3.5, 4.0), "S", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10,
						Color(0.55, 0.8, 1.0))

	# Enemy jets: red arrowheads the way they fly.
	if enemy_jets != null:
		for item in enemy_jets.air_targets():
			var jet: Dictionary = item
			var jet_at := Origin.to_map(jet["position"])
			var jet_spot := _to_map(jet_at.x, jet_at.z, centre, pixels_per_metre)
			if not Rect2(Vector2.ZERO, extent).has_point(jet_spot):
				continue
			var way := Vector2((jet["velocity"] as Vector3).x, (jet["velocity"] as Vector3).z).normalized()
			if way.length_squared() < 0.5:
				way = Vector2(0.0, -1.0)
			var beside := Vector2(-way.y, way.x)
			draw_colored_polygon(PackedVector2Array([jet_spot + way * 7.0, jet_spot - way * 4.0 + beside * 4.5,
					jet_spot - way * 4.0 - beside * 4.5]), Color(1.0, 0.25, 0.2))

	# Your drones: small blue arrowheads.
	if drones != null:
		for item in drones.friends():
			var friend: Dictionary = item
			var friend_at := Origin.to_map(friend["position"])
			var friend_spot := _to_map(friend_at.x, friend_at.z, centre, pixels_per_metre)
			if not Rect2(Vector2.ZERO, extent).has_point(friend_spot):
				continue
			var heading := Vector2((friend["velocity"] as Vector3).x, (friend["velocity"] as Vector3).z).normalized()
			if heading.length_squared() < 0.5:
				heading = Vector2(0.0, -1.0)
			var across := Vector2(-heading.y, heading.x)
			draw_colored_polygon(PackedVector2Array([friend_spot + heading * 5.0, friend_spot - heading * 3.0 + across * 3.2,
					friend_spot - heading * 3.0 - across * 3.2]), Color(0.35, 0.75, 1.0))

	# Your radar (defence.gd), while you sit in a build with one: a ring at
	# its range and a red dot on every contact, air and ground.
	for brain in get_tree().get_nodes_in_group("logic"):
		var panel: Dictionary = brain.defence_view()
		if panel.is_empty() or float(panel["radar"]) <= 0.0:
			continue
		var ring := float(panel["radar"]) * pixels_per_metre
		draw_arc(extent * 0.5, ring, 0.0, TAU, 64, Color(1.0, 0.3, 0.25, 0.35), 1.5)
		for item in brain.radar_contacts():
			var contact: Dictionary = item
			var contact_at := Origin.to_map(contact["position"])
			var contact_spot := _to_map(contact_at.x, contact_at.z, centre, pixels_per_metre)
			if Rect2(Vector2.ZERO, extent).has_point(contact_spot):
				draw_circle(contact_spot, 3.5 if bool(contact["ground"]) else 2.5, RADAR_DOT)
		break

	# Fleet vehicles: small green squares.
	for item in vehicle_spots():
		var spot_info: Array = item
		var at_map: Vector2 = spot_info[0]
		var mark_spot := _to_map(at_map.x, at_map.y, centre, pixels_per_metre)
		if Rect2(Vector2.ZERO, extent).has_point(mark_spot):
			draw_rect(Rect2(mark_spot - Vector2(3, 3), Vector2(6, 6)), Color(0.45, 1.0, 0.55))

	# The waypoint: a red mark, held at the edge when it is off the map.
	if has_waypoint:
		var mark := _to_map(waypoint.x, waypoint.y, centre, pixels_per_metre)
		var middle_point := extent * 0.5
		var inside := Rect2(Vector2(8.0, 8.0), extent - Vector2(16.0, 16.0))
		if not inside.has_point(mark):
			var away := mark - middle_point
			var reach := minf(absf((extent.x * 0.5 - 8.0) / maxf(absf(away.x), 0.001)),
					absf((extent.y * 0.5 - 8.0) / maxf(absf(away.y), 0.001)))
			mark = middle_point + away * reach
		draw_line(middle_point, mark, Color(WAYPOINT, 0.5), 1.5)
		draw_circle(mark, 4.5, WAYPOINT)

	# The player: a pointer showing which way the character faces.
	var heading: float = player.get_heading()
	var facing := Vector2(-sin(heading), -cos(heading))
	var sideways := Vector2(-facing.y, facing.x)
	var middle := extent * 0.5
	draw_colored_polygon(PackedVector2Array([
		middle + facing * 10.0,
		middle - facing * 5.0 + sideways * 5.5,
		middle - facing * 5.0 - sideways * 5.5,
	]), PLAYER)
	draw_circle(middle, 2.5, Color(0.1, 0.1, 0.12))

	var across := _range * 2.0
	var scale_text := "%d m across" % int(across) if across < 2000.0 else "%.1f km across" % (across / 1000.0)
	draw_string(font, Vector2(5.0, extent.y - 6.0), scale_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11,
			Color(1.0, 1.0, 1.0, 0.7))
	draw_string(font, Vector2(extent.x * 0.5 - 4.0, 13.0), "N", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12,
			Color(1.0, 1.0, 1.0, 0.8))
	draw_rect(Rect2(Vector2.ZERO, extent), BORDER, false, 2.0)
