extends CanvasLayer
## The targeting box: while you sit in a build with a seeker, a box round
## what it has locked with the target's name, distance and health, light
## brackets round anything else it could lock, and a diamond on each target
## the missiles already let go are chasing. logic.gd's seeker_view says what
## to draw.

const LOCK_COLOR := Color(1.0, 0.25, 0.2)
const SIGHT_COLOR := Color(0.55, 1.0, 0.55, 0.8)
const CHASE_COLOR := Color(1.0, 0.8, 0.2)
const TEXT_COLOR := Color(0.85, 1.0, 0.85)

var _canvas: Control
var _view: Dictionary = {}


func _ready() -> void:
	layer = 1
	_canvas = Control.new()
	_canvas.name = "Targets"
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.draw.connect(_draw_targets)
	add_child(_canvas)


func _process(_delta: float) -> void:
	var had := not _view.is_empty()
	_view = {}
	for node in get_tree().get_nodes_in_group("logic"):
		var view: Dictionary = node.seeker_view()
		if not view.is_empty():
			_view = view
			break
	if had or not _view.is_empty():
		_canvas.queue_redraw()   # nothing to draw, nothing to clear: no redraw


func _draw_targets() -> void:
	if _view.is_empty() or not visible:
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var font := ThemeDB.fallback_font
	var screen := _canvas.size
	var locked: Dictionary = _view["locked"]
	var locked_id: int = int(locked["id"]) if not locked.is_empty() else -1
	var status := "SEEKER  OFF"
	if bool(_view["on"]):
		status = "SEEKER  LOCK" if locked_id >= 0 else "SEEKER  searching"
	if float(_view["range"]) > 0.0:
		status += "   range %.1f km  cone %d°" % [float(_view["range"]) / 1000.0, int(round(rad_to_deg(float(_view["cone"]))))]
	# Low in the middle, above the health bar.
	var status_color := LOCK_COLOR if locked_id >= 0 else TEXT_COLOR
	var line_y := screen.y - 190.0
	_canvas.draw_string(font, Vector2(screen.x * 0.5 - 300.0, line_y), status, HORIZONTAL_ALIGNMENT_CENTER, 600.0, 18, status_color)
	if not (_view["chased"] as Array).is_empty():
		_canvas.draw_string(font, Vector2(screen.x * 0.5 - 300.0, line_y + 22.0), "%d missile%s homing" %
				[(_view["chased"] as Array).size(), "" if (_view["chased"] as Array).size() == 1 else "s"],
				HORIZONTAL_ALIGNMENT_CENTER, 600.0, 16, CHASE_COLOR)
	var from := camera.global_position
	for item in _view["in_sight"]:
		var target: Dictionary = item
		if int(target["id"]) == locked_id:
			continue
		var place := _on_screen(camera, target)
		if place.is_empty():
			continue
		_brackets(place[0], place[1], SIGHT_COLOR, 1.5)
		_health_bar(place[0] + Vector2(-place[1], place[1] + 6.0), place[1] * 2.0, target, 4.0)
	for item in _view["chased"]:
		var target: Dictionary = item
		var place := _on_screen(camera, target)
		if place.is_empty():
			continue
		var middle: Vector2 = place[0]
		var size: float = place[1] + 8.0
		var diamond := PackedVector2Array([middle + Vector2(0, -size), middle + Vector2(size, 0),
				middle + Vector2(0, size), middle + Vector2(-size, 0), middle + Vector2(0, -size)])
		_canvas.draw_polyline(diamond, CHASE_COLOR, 2.0)
	if locked_id >= 0:
		var place := _on_screen(camera, locked)
		if not place.is_empty():
			var middle: Vector2 = place[0]
			var half: float = maxf(float(place[1]), 18.0)
			_canvas.draw_rect(Rect2(middle - Vector2(half, half), Vector2(half, half) * 2.0), LOCK_COLOR, false, 2.5)
			_canvas.draw_line(middle + Vector2(-half - 10.0, 0), middle + Vector2(-half, 0), LOCK_COLOR, 2.0)
			_canvas.draw_line(middle + Vector2(half, 0), middle + Vector2(half + 10.0, 0), LOCK_COLOR, 2.0)
			var distance := (locked["position"] as Vector3).distance_to(from)
			var label := "%s   %s" % [str(locked["name"]), _distance_text(distance)]
			_canvas.draw_string(font, middle + Vector2(-half, -half - 8.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, LOCK_COLOR)
			var bar_width := maxf(half * 2.0, 110.0)
			_health_bar(middle + Vector2(-half, half + 8.0), bar_width, locked, 7.0)
			_canvas.draw_string(font, middle + Vector2(-half, half + 32.0), "%d / %d HP" %
					[int(ceil(float(locked["health"]))), int(locked["max_health"])], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, TEXT_COLOR)
		else:
			# Behind you or off the screen: an arrow at the edge toward it.
			var toward := camera.global_transform.basis.inverse() * ((locked["position"] as Vector3) - from)
			var direction := Vector2(toward.x, -toward.y).normalized()
			if direction.length_squared() > 0.0:
				var middle := screen * 0.5
				var edge := middle + direction * minf(screen.x, screen.y) * 0.4
				var side := Vector2(-direction.y, direction.x)
				_canvas.draw_colored_polygon(PackedVector2Array([edge + direction * 16.0, edge + side * 9.0,
						edge - side * 9.0]), LOCK_COLOR)


## [centre on the screen, half its size in pixels], or [] when it is behind
## the camera or off the screen.
func _on_screen(camera: Camera3D, target: Dictionary) -> Array:
	var where: Vector3 = target["position"]
	if camera.is_position_behind(where):
		return []
	var middle := camera.unproject_position(where)
	var screen := _canvas.size
	if middle.x < -50.0 or middle.y < -50.0 or middle.x > screen.x + 50.0 or middle.y > screen.y + 50.0:
		return []
	var distance := maxf(camera.global_position.distance_to(where), 1.0)
	var pixels_per_metre := screen.y / (2.0 * tan(deg_to_rad(camera.fov) * 0.5) * distance)
	return [middle, clampf(float(target["half_length"]) * pixels_per_metre, 10.0, screen.y * 0.3)]


func _brackets(middle: Vector2, half: float, color: Color, width: float) -> void:
	var arm := maxf(half * 0.35, 6.0)
	for corner in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		var point: Vector2 = middle + corner * half
		_canvas.draw_line(point, point - Vector2(corner.x * arm, 0.0), color, width)
		_canvas.draw_line(point, point - Vector2(0.0, corner.y * arm), color, width)


func _health_bar(top_left: Vector2, width: float, target: Dictionary, height: float) -> void:
	var share := clampf(float(target["health"]) / maxf(float(target["max_health"]), 1.0), 0.0, 1.0)
	_canvas.draw_rect(Rect2(top_left, Vector2(width, height)), Color(0, 0, 0, 0.55))
	var fill := Color(0.3, 0.95, 0.35).lerp(Color(1.0, 0.25, 0.15), 1.0 - share)
	_canvas.draw_rect(Rect2(top_left, Vector2(width * share, height)), fill)
	_canvas.draw_rect(Rect2(top_left, Vector2(width, height)), Color(1, 1, 1, 0.6), false, 1.0)


static func _distance_text(metres: float) -> String:
	if metres >= 1000.0:
		return "%.1f km" % (metres / 1000.0)
	return "%d m" % int(round(metres))
