extends CanvasLayer
## Threat warnings, enemy jet marks and a gun sight.
##
## MISSILE in flashing red, with a red arrow round the middle of the screen
## toward each missile after you, and how far off it is and how long it has
## to reach you; LOCK in amber while a jet's or a SAM site's radar holds you,
## an amber arrow toward each. Each has its tone: a fast beep for a missile,
## a slower one for a lock.
##
## Enemy jets get a small red diamond with their name and distance, or a red
## mark at the edge of the screen toward one off it within EDGE_REACH.
## LOCK BROKEN in green for a moment when your flares, chaff or jamming
## take a missile off you (enemy_fire.gd lock_breaks).
## Sitting in a build with fixed machine guns, a gun sight shows where their
## rounds go, GUN_SIGHT_DISTANCE m out.

const Sound = preload("res://scripts/sound.gd")

const MISSILE_COLOR := Color(1.0, 0.18, 0.12)
const LOCK_COLOR := Color(1.0, 0.7, 0.15)
const JET_COLOR := Color(1.0, 0.3, 0.25, 0.9)
const SIGHT_COLOR := Color(0.55, 1.0, 0.6, 0.85)
const BREAK_COLOR := Color(0.45, 1.0, 0.55)
const RING := 120.0               # px: the arrows sit on a ring this far from the middle
const MARK_REACH := 15000.0       # m: jets marked within this
const EDGE_REACH := 8000.0        # m: and marked at the screen's edge within this
const GUN_SIGHT_DISTANCE := 800.0

var fire: Node = null             # enemy_fire.gd
var player: Node3D = null         # player.gd

var _canvas: Control
var _threats: Array = []
var _locks: Array = []
var _breaks: Array = []
var _jets: Array = []
var _sight: Array = []            # [world point the guns point at] or []
var _beep := 0.0
var _flash := 0.0
var _guns: Dictionary = {"spawner": null, "generation": -1, "uids": []}


func _ready() -> void:
	layer = 1
	_canvas = Control.new()
	_canvas.name = "Threats"
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.draw.connect(_draw_threats)
	add_child(_canvas)


func _process(delta: float) -> void:
	var had := not (_threats.is_empty() and _locks.is_empty() and _jets.is_empty() and _sight.is_empty()
			and _breaks.is_empty())
	_threats = fire.threats() if fire != null else []
	_locks = fire.locks() if fire != null else []
	_breaks = fire.lock_breaks() if fire != null else []
	_jets = []
	for node in get_tree().get_nodes_in_group("enemy_jets"):
		_jets.append_array(node.air_targets())
	_sight = _gun_sight()
	_flash += delta
	_beep -= delta
	if _beep <= 0.0 and visible:
		if not _threats.is_empty():
			Sound.play_ui("beep")
			_beep = 0.15
		elif not _locks.is_empty():
			Sound.play_ui("beep")
			_beep = 0.45
	var has := not (_threats.is_empty() and _locks.is_empty() and _jets.is_empty() and _sight.is_empty()
			and _breaks.is_empty())
	if had or has:
		_canvas.queue_redraw()


## Where the fixed machine guns of the build you sit in point, GUN_SIGHT_DISTANCE out.
func _gun_sight() -> Array:
	if player == null or not bool(player.get("seated")):
		return []
	var spawner: Node = null
	for node in get_tree().get_nodes_in_group("combat"):
		var candidate: Node = node.spawner
		if candidate != null and bool(candidate.spawned) and int(candidate.occupied_seat) != 0:
			spawner = candidate
			break
	if spawner == null:
		return []
	if _guns["spawner"] != spawner or int(_guns["generation"]) != int(spawner.generation):
		var uids: Array = []
		var records: Dictionary = spawner.all_records()
		for uid in records:
			if str((records[uid] as Dictionary)["type"]) == "machine_gun":
				uids.append(uid)
		_guns = {"spawner": spawner, "generation": int(spawner.generation), "uids": uids}
	var middle := Vector3.ZERO
	var way := Vector3.ZERO
	var count := 0
	for uid in _guns["uids"]:
		var frame: Array = spawner.part_frame(int(uid))
		if frame.is_empty():
			continue
		var place: Transform3D = frame[0]
		middle += place.origin
		way += -place.basis.z.normalized()
		count += 1
	if count == 0:
		return []
	middle /= float(count)
	return [middle + way.normalized() * GUN_SIGHT_DISTANCE]


func _draw_threats() -> void:
	if not visible:
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var font := ThemeDB.fallback_font
	var screen := _canvas.size
	var middle := screen * 0.5
	# Enemy jets.
	for item in _jets:
		var jet: Dictionary = item
		var where: Vector3 = jet["position"]
		var distance := camera.global_position.distance_to(where)
		if distance > MARK_REACH:
			continue
		var on := not camera.is_position_behind(where)
		var spot := camera.unproject_position(where) if on else Vector2.ZERO
		if on and Rect2(Vector2.ZERO, screen).has_point(spot):
			var size := 9.0
			_canvas.draw_polyline(PackedVector2Array([spot + Vector2(0, -size), spot + Vector2(size, 0), spot + Vector2(0, size),
					spot + Vector2(-size, 0), spot + Vector2(0, -size)]), JET_COLOR, 1.5)
			_canvas.draw_string(font, spot + Vector2(12.0, -4.0), "%s  %s" % [str(jet["name"]), _distance_text(distance)],
					HORIZONTAL_ALIGNMENT_LEFT, -1, 13, JET_COLOR)
			var share := clampf(float(jet["health"]) / maxf(float(jet["max_health"]), 1.0), 0.0, 1.0)
			if share < 1.0:
				_canvas.draw_rect(Rect2(spot + Vector2(12.0, 2.0), Vector2(40.0, 4.0)), Color(0, 0, 0, 0.5))
				_canvas.draw_rect(Rect2(spot + Vector2(12.0, 2.0), Vector2(40.0 * share, 4.0)), JET_COLOR)
		elif distance < EDGE_REACH:
			var way := _toward(camera, where)
			var edge := middle + way * (minf(screen.x, screen.y) * 0.46)
			_arrow(edge, way, JET_COLOR, 9.0)
	# The gun sight.
	if not _sight.is_empty():
		var point: Vector3 = _sight[0]
		if not camera.is_position_behind(point):
			var spot := camera.unproject_position(point)
			_canvas.draw_arc(spot, 14.0, 0.0, TAU, 24, SIGHT_COLOR, 1.5)
			_canvas.draw_circle(spot, 2.0, SIGHT_COLOR)
			for side in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1)]:
				_canvas.draw_line(spot + side * 18.0, spot + side * 26.0, SIGHT_COLOR, 1.5)
	# Locks and missiles: the arrows round the middle, the words above it.
	for item in _locks:
		var lock: Dictionary = item
		_arrow(middle + _toward(camera, lock["position"]) * RING, _toward(camera, lock["position"]), LOCK_COLOR, 12.0)
	for item in _threats:
		var threat: Dictionary = item
		var way := _toward(camera, threat["position"])
		_arrow(middle + way * (RING + 22.0), way, MISSILE_COLOR, 16.0)
	var line_y := maxf(screen.y * 0.2, 160.0)   # under the lines of notes at the top
	if not _threats.is_empty():
		var nearest: Dictionary = _threats[0]
		for item in _threats:
			if float((item as Dictionary)["distance"]) < float(nearest["distance"]):
				nearest = item
		if fmod(_flash, 0.4) < 0.25:
			_canvas.draw_string(font, Vector2(middle.x - 200.0, line_y), "MISSILE", HORIZONTAL_ALIGNMENT_CENTER, 400.0, 34,
					MISSILE_COLOR)
		var time := float(nearest["time"])
		var detail := "%s   %s" % [str(nearest["name"]), _distance_text(float(nearest["distance"]))]
		if time < 60.0:
			detail += "   %.1f s" % time
		if _threats.size() > 1:
			detail += "   (%d after you)" % _threats.size()
		_canvas.draw_string(font, Vector2(middle.x - 300.0, line_y + 24.0), detail, HORIZONTAL_ALIGNMENT_CENTER, 600.0, 16,
				MISSILE_COLOR)
		_canvas.draw_string(font, Vector2(middle.x - 300.0, line_y + 44.0),
				"Break hard across its path 2 to 3 s out; from behind, break, then reverse", HORIZONTAL_ALIGNMENT_CENTER, 600.0, 13, Color(1, 1, 1, 0.7))
		line_y += 70.0
	if not _locks.is_empty():
		var names: Array = []
		for item in _locks:
			var label := "SAM site" if str((item as Dictionary)["kind"]) == "sam" else str((item as Dictionary)["name"])
			if not names.has(label):
				names.append(label)
		_canvas.draw_string(font, Vector2(middle.x - 300.0, line_y), "LOCK  " + ", ".join(names), HORIZONTAL_ALIGNMENT_CENTER,
				600.0, 22, LOCK_COLOR)
		line_y += 30.0
	if not _breaks.is_empty():
		var whys: Array = []
		for item in _breaks:
			var why := str((item as Dictionary)["why"]).to_upper()
			if not whys.has(why):
				whys.append(why)
		_canvas.draw_string(font, Vector2(middle.x - 300.0, line_y), "LOCK BROKEN  " + ", ".join(whys),
				HORIZONTAL_ALIGNMENT_CENTER, 600.0, 22, BREAK_COLOR)


## Which way on the screen a world point is, from the middle: a unit vector.
func _toward(camera: Camera3D, where: Vector3) -> Vector2:
	var local := camera.global_transform.basis.inverse() * (where - camera.global_position)
	var way := Vector2(local.x, -local.y)
	if local.z > 0.0 and way.length_squared() < 0.01:
		way = Vector2(0.0, 1.0)   # straight behind: show it at the bottom
	return way.normalized() if way.length_squared() > 0.0 else Vector2(0.0, -1.0)


func _arrow(tip_base: Vector2, way: Vector2, color: Color, size: float) -> void:
	var side := Vector2(-way.y, way.x)
	_canvas.draw_colored_polygon(PackedVector2Array([tip_base + way * size, tip_base + side * size * 0.6,
			tip_base - side * size * 0.6]), color)


static func _distance_text(metres: float) -> String:
	if metres >= 1000.0:
		return "%.1f km" % (metres / 1000.0)
	return "%d m" % int(round(metres))
