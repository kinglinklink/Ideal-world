extends CanvasLayer
## The targeting box: while you sit in a build with a seeker, a box round
## what it has locked with the target's name, distance and health, light
## brackets round anything else it could lock, and a diamond on each target
## the missiles already let go are chasing. A build with seekers for both
## air and ground targets gets both, the ground one in orange. logic.gd's
## seeker_views says what to draw.
##
## With a radar, countermeasures, an ECM pod, a stealth system or HUD
## indicators on board (defence.gd), a panel on the left: the lit
## indicators (modes, weapons left), the radar's contacts, flares and chaff
## left, the ECM's state and whether stealth is on.

const LOCK_COLOR := Color(1.0, 0.25, 0.2)
const SIGHT_COLOR := Color(0.55, 1.0, 0.55, 0.8)
const CHASE_COLOR := Color(1.0, 0.8, 0.2)
const TEXT_COLOR := Color(0.85, 1.0, 0.85)
const GROUND_LOCK := Color(1.0, 0.55, 0.1)
const GROUND_SIGHT := Color(1.0, 0.8, 0.45, 0.8)

var _canvas: Control
var _views: Array = []
var _panel: Dictionary = {}


func _ready() -> void:
	layer = 1
	_canvas = Control.new()
	_canvas.name = "Targets"
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.draw.connect(_draw_targets)
	add_child(_canvas)


func _process(_delta: float) -> void:
	var had := not (_views.is_empty() and _panel.is_empty())
	_views = []
	_panel = {}
	for node in get_tree().get_nodes_in_group("logic"):
		var views: Array = node.seeker_views()
		var panel: Dictionary = node.defence_view()
		if not views.is_empty() or not panel.is_empty():
			_views = views
			_panel = panel
			break
	if had or not (_views.is_empty() and _panel.is_empty()):
		_canvas.queue_redraw()   # nothing to draw, nothing to clear: no redraw


func _draw_targets() -> void:
	if not visible:
		return
	if not _panel.is_empty():
		_draw_panel()
	if _views.is_empty():
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	# Low in the middle, above the health bar; a second view's lines above.
	var line_y := _canvas.size.y - 190.0
	for view in _views:
		_draw_view(camera, view, line_y)
		line_y -= 38.0


## Draws one view, its status lines from `line_y` down.
func _draw_view(camera: Camera3D, view: Dictionary, line_y: float) -> void:
	var font := ThemeDB.fallback_font
	var screen := _canvas.size
	var ground := bool(view.get("ground", false))
	var lock_color := GROUND_LOCK if ground else LOCK_COLOR
	var sight_color := GROUND_SIGHT if ground else SIGHT_COLOR
	var locked: Dictionary = view["locked"]
	var locked_id: int = int(locked["id"]) if not locked.is_empty() else -1
	var title := "GROUND SEEKER" if ground else "SEEKER"
	var status := title + "  OFF"
	if bool(view["on"]):
		status = title + ("  LOCK" if locked_id >= 0 else "  searching")
	if float(view["range"]) > 0.0:
		status += "   range %.1f km  cone %d°" % [float(view["range"]) / 1000.0, int(round(rad_to_deg(float(view["cone"]))))]
	if float(view.get("all_round", 0.0)) > 0.0:
		status += "  all round %.1f km" % (float(view["all_round"]) / 1000.0)
	var status_color := lock_color if locked_id >= 0 else TEXT_COLOR
	# Quiet: small and half see-through, under the action.
	_canvas.draw_string(font, Vector2(screen.x * 0.5 - 300.0, line_y), status, HORIZONTAL_ALIGNMENT_CENTER, 600.0, 14,
			Color(status_color, 0.75))
	var chased_count := (view["chased"] as Array).size()
	if chased_count > 0:
		var what := ("bomb" if chased_count == 1 else "bombs") if ground else ("missile" if chased_count == 1 else "missiles")
		_canvas.draw_string(font, Vector2(screen.x * 0.5 - 300.0, line_y + 18.0), "%d %s homing" % [chased_count, what],
				HORIZONTAL_ALIGNMENT_CENTER, 600.0, 13, Color(CHASE_COLOR, 0.8))
	var from := camera.global_position
	for item in view["in_sight"]:
		var target: Dictionary = item
		if int(target["id"]) == locked_id:
			continue
		var place := _on_screen(camera, target)
		if place.is_empty():
			continue
		_brackets(place[0], place[1], sight_color, 1.5)
		_health_bar(place[0] + Vector2(-place[1], place[1] + 6.0), place[1] * 2.0, target, 4.0)
	for item in view["chased"]:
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
			_canvas.draw_rect(Rect2(middle - Vector2(half, half), Vector2(half, half) * 2.0), lock_color, false, 1.75)
			_canvas.draw_line(middle + Vector2(-half - 10.0, 0), middle + Vector2(-half, 0), lock_color, 2.0)
			_canvas.draw_line(middle + Vector2(half, 0), middle + Vector2(half + 10.0, 0), lock_color, 2.0)
			var distance := (locked["position"] as Vector3).distance_to(from)
			var label := "%s   %s" % [str(locked["name"]), _distance_text(distance)]
			_canvas.draw_string(font, middle + Vector2(-half, -half - 8.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, lock_color)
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
						edge - side * 9.0]), lock_color)


## The defence panel, low on the left above the minimap's row.
func _draw_panel() -> void:
	var font := ThemeDB.fallback_font
	var lines: Array = []   # [text, colour]
	for item in _panel["indicators"]:
		lines.append([str(item[0]), item[1]])
	if float(_panel["radar"]) > 0.0:
		lines.append(["RADAR  %d contacts  %s" % [int(_panel["contacts"]), _distance_text(float(_panel["radar"]))],
				LOCK_COLOR if int(_panel["contacts"]) > 0 else TEXT_COLOR])
	if bool(_panel["dispensers"]):
		var low := int(_panel["flares"]) < 8 or int(_panel["chaff"]) < 8
		lines.append(["FLR %d   CHF %d" % [int(_panel["flares"]), int(_panel["chaff"])], CHASE_COLOR if low else TEXT_COLOR])
	var ecm: Dictionary = _panel["ecm"]
	if not ecm.is_empty():
		if bool(ecm["jamming"]):
			lines.append(["ECM  JAMMING %.0f s" % ceilf(float(ecm["left"])), Color(0.45, 0.75, 1.0)])
		elif float(ecm["cool"]) > 0.0:
			lines.append(["ECM  cooling %.0f s" % ceilf(float(ecm["cool"])), Color(1, 1, 1, 0.6)])
		else:
			lines.append(["ECM  READY", TEXT_COLOR])
	if bool(_panel["stealth"]):
		if bool(_panel["stealth_on"]):
			lines.append(["STEALTH  ON  (seen at %d%%)" % int(round(float(_panel["stealth_share"]) * 100.0)), TEXT_COLOR])
		else:
			lines.append(["STEALTH  OFF", CHASE_COLOR])
	if lines.is_empty():
		return
	var top := _canvas.size.y - 230.0 - 22.0 * float(lines.size())
	var box := Rect2(Vector2(14.0, top - 20.0), Vector2(250.0, 22.0 * float(lines.size()) + 12.0))
	_canvas.draw_rect(box, Color(0, 0, 0, 0.35))
	for index in lines.size():
		var line: Array = lines[index]
		_canvas.draw_string(font, Vector2(22.0, top + 22.0 * float(index)), str(line[0]), HORIZONTAL_ALIGNMENT_LEFT,
				-1, 16, line[1])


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
