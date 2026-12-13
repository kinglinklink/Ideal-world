extends CanvasLayer
## The wanted level on the screen: five stars under the mini map, lit up to
## the level, and a line under them saying where things stand: seen, being
## searched for (with the time left to lose them), or inside the base.
## While nobody can see you the lit stars blink, as they search.

const MAP_SIZE := 190.0    # the mini map's size and margin (hud.gd)
const MARGIN := 16.0
const STAR := 13.0         # outer radius of one star, px
const GAP := 30.0          # px from one star's middle to the next

var wanted: Node = null    # wanted.gd

var _stars: Control
var _line: Label
var _blink := 0.0
var _flash := 0.0          # s of brighter stars after the level goes up
var _shown_level := -1


func _ready() -> void:
	layer = 5
	_stars = Control.new()
	_stars.name = "Stars"
	_stars.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stars.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_stars.size = Vector2(GAP * 5.0, STAR * 2.0 + 4.0)
	_stars.position = Vector2(-MARGIN - GAP * 5.0, MARGIN + MAP_SIZE + 8.0)
	_stars.draw.connect(_draw_stars)
	add_child(_stars)
	_line = Label.new()
	_line.name = "WantedLine"
	_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_line.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_line.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_line.size = Vector2(260.0, 22.0)
	_line.position = Vector2(-MARGIN - 260.0, MARGIN + MAP_SIZE + 8.0 + STAR * 2.0 + 6.0)
	_line.add_theme_font_size_override("font_size", 14)
	_line.add_theme_color_override("font_color", Color(1.0, 0.9, 0.75))
	_line.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0))
	_line.add_theme_constant_override("outline_size", 4)
	add_child(_line)


func _process(delta: float) -> void:
	if wanted == null or not is_instance_valid(wanted):
		_stars.visible = false
		_line.visible = false
		return
	var level := int(wanted.level)
	if level > _shown_level and _shown_level >= 0:
		_flash = 2.0
	_shown_level = level
	_flash = maxf(_flash - delta, 0.0)
	_blink += delta
	_stars.visible = level > 0 or bool(wanted.inside.has("fence"))
	_line.visible = _stars.visible
	_line.text = _status()
	_stars.queue_redraw()


## The line under the stars.
func _status() -> String:
	var level := int(wanted.level)
	if wanted.inside.has("fence"):
		return "Restricted military area"
	if level <= 0:
		return ""
	if wanted.contact():
		return "Seen"
	var left: float = wanted.escape_left()
	if bool(wanted.searching):
		return "Searching for you: %d s to lose them" % int(ceil(left))
	return "Out of sight: %d s to lose them" % int(ceil(left))


func _draw_stars() -> void:
	var level := int(wanted.level) if wanted != null else 0
	var hidden: bool = level > 0 and not bool(wanted.contact())
	var lit_on: bool = not hidden or fmod(_blink, 1.0) < 0.6
	for index in 5:
		var middle := Vector2(GAP * index + GAP * 0.5, STAR + 2.0)
		var points := _star_points(middle)
		var lit := index < level
		var fill := Color(0.0, 0.0, 0.0, 0.35)
		if lit and lit_on:
			fill = Color(1.0, 0.85, 0.25) if _flash <= 0.0 or fmod(_flash, 0.3) < 0.15 else Color(1.0, 1.0, 0.8)
		elif lit:
			fill = Color(0.55, 0.45, 0.15, 0.8)
		_stars.draw_colored_polygon(points, fill)
		var outline := points.duplicate()
		outline.append(points[0])
		_stars.draw_polyline(outline, Color(0.0, 0.0, 0.0, 0.85), 1.5, true)


func _star_points(middle: Vector2) -> PackedVector2Array:
	var points := PackedVector2Array()
	for step in 10:
		var radius := STAR if step % 2 == 0 else STAR * 0.45
		var angle := -PI * 0.5 + step * PI / 5.0
		points.append(middle + Vector2(cos(angle), sin(angle)) * radius)
	return points
