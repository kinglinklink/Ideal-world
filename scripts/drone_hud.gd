extends CanvasLayer
## Your drones on the screen, while you sit in a build with a drone bay.
##
## A row of small jets at the bottom right, one for each drone: hollow in the bay
## (dim while it is mended and loaded), blue beside you, orange on a target,
## a grey cross while a lost one is rebuilt. Under each, a dot for every
## missile, filled when it is ready. Over the row, their orders and what the
## D-pad does. In the sky, a small blue mark over each drone away from you,
## and orange brackets round what each is after.

const BLUE := Color(0.45, 0.8, 1.0)
const ORANGE := Color(1.0, 0.62, 0.2)
const GREY := Color(0.62, 0.68, 0.75, 0.75)
const SHADE := Color(0.03, 0.05, 0.08, 0.55)
const STEP := 44.0               # px between the little jets
const MARK_NEAR := 60.0          # m: no mark over a drone closer than this
const ORDERS := {"stored": "IN THE BAY", "form": "FORM UP", "attack": "ATTACK", "strike": "STRIKE", "return": "COMING HOME"}

var drones: Node = null          # drones.gd
var player: Node3D = null        # player.gd

var _canvas: Control
var _shown := false


func _ready() -> void:
	layer = 4
	_canvas = Control.new()
	_canvas.name = "Drones"
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.draw.connect(_draw_drones)
	add_child(_canvas)


func _process(_delta: float) -> void:
	var bay := _bay()
	if bay.is_empty() and not _shown:
		return
	_shown = not bay.is_empty()
	_canvas.queue_redraw()


func _bay() -> Dictionary:
	if drones == null or player == null or not bool(player.get("seated")):
		return {}
	return drones.your_bay()


func _draw_drones() -> void:
	var bay := _bay()
	if bay.is_empty():
		return
	var font := ThemeDB.fallback_font
	var extent := _canvas.size
	var list: Array = bay["drones"]
	var width := STEP * float(list.size())
	# At the right, over the speed and the time.
	var corner := Vector2(extent.x - width - 28.0, extent.y - 190.0)
	_canvas.draw_rect(Rect2(corner - Vector2(12.0, 24.0), Vector2(width + 24.0, 74.0)), SHADE)
	var mode := str(bay["mode"])
	var colour := ORANGE if mode in ["attack", "strike"] else (GREY if mode == "stored" else BLUE)
	_canvas.draw_string(font, corner + Vector2(0.0, -8.0), "DRONES  " + str(ORDERS.get(mode, "")), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, colour)
	for index in list.size():
		_draw_one(list[index], corner + Vector2(STEP * (float(index) + 0.5), 14.0))
	# What each tap of the D-pad does (a bay that only takes taps is on it).
	if float(bay["tap"]) > 0.0:
		var out := mode != "stored" and mode != "return"
		var help := "▲ %s   ◀ Form up   ▶ Attack   ▼ Strike" % ("Home" if out else "Launch")
		_canvas.draw_string(font, corner + Vector2(0.0, 44.0), help, HORIZONTAL_ALIGNMENT_CENTER, width, 10, Color(0.8, 0.87, 0.95, 0.75))
	var eye := get_viewport().get_camera_3d()
	if eye == null:
		return
	var marked: Dictionary = {}
	for item in list:
		var drone: Dictionary = item
		if str(drone["state"]) != "out" or drone["body"] == null or not is_instance_valid(drone["body"]):
			continue
		var at: Vector3 = (drone["body"] as Node3D).global_position
		var far := at.distance_to(eye.global_position)
		if far > MARK_NEAR and not eye.is_position_behind(at):
			var spot := eye.unproject_position(at) - Vector2(0.0, 11.0)
			if Rect2(Vector2.ZERO, extent).grow(20.0).has_point(spot):
				_mark(font, spot, far)
		if mode not in ["attack", "strike"]:
			continue
		for aim in (bay["strike"] if mode == "strike" else [drone["target"]]):
			if (aim as Dictionary).is_empty() or marked.has(int(aim["id"])):
				continue
			marked[int(aim["id"])] = true
			var now: Dictionary = drones._now(aim)
			if not now.is_empty() and not eye.is_position_behind(now["position"]) and eye.is_position_in_frustum(now["position"]):
				_bracket(eye.unproject_position(now["position"]))


## A small arrowhead over a drone, and how far it is.
func _mark(font: Font, spot: Vector2, far: float) -> void:
	_canvas.draw_colored_polygon(PackedVector2Array([spot, spot + Vector2(-4.5, -7.0), spot + Vector2(4.5, -7.0)]), Color(BLUE, 0.9))
	if far > 400.0:
		_canvas.draw_string(font, spot + Vector2(7.0, -2.0), "%.1f km" % (far / 1000.0), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, Color(BLUE, 0.8))


func _draw_one(drone: Dictionary, at: Vector2) -> void:
	var state := str(drone["state"])
	var shape := PackedVector2Array([at + Vector2(0.0, -11.0), at + Vector2(4.0, 0.0), at + Vector2(14.0, 7.0), at + Vector2(4.0, 6.0),
			at + Vector2(0.0, 10.0), at + Vector2(-4.0, 6.0), at + Vector2(-14.0, 7.0), at + Vector2(-4.0, 0.0), at + Vector2(0.0, -11.0)])
	if state == "lost":
		_canvas.draw_line(at + Vector2(-6.0, -6.0), at + Vector2(6.0, 6.0), GREY, 2.0)
		_canvas.draw_line(at + Vector2(6.0, -6.0), at + Vector2(-6.0, 6.0), GREY, 2.0)
		return
	if state == "stored":
		_canvas.draw_polyline(shape, Color(GREY, 0.35) if float(drone["service"]) > 0.0 else Color(0.85, 0.9, 0.95, 0.9), 1.4, true)
	else:
		_canvas.draw_colored_polygon(shape.slice(0, 8), BLUE if (drone["target"] as Dictionary).is_empty() else ORANGE)
	var shots: Array = drone["shots"]
	for index in shots.size():
		var dot := at + Vector2((float(index) - float(shots.size() - 1) * 0.5) * 6.5, 17.0)
		if float(shots[index]) <= 0.0:
			_canvas.draw_circle(dot, 2.1, Color(0.95, 0.97, 1.0, 0.95))
		else:
			_canvas.draw_arc(dot, 2.1, 0.0, TAU, 10, Color(0.8, 0.85, 0.9, 0.5), 1.0)


func _bracket(at: Vector2) -> void:
	for side in [-1.0, 1.0]:
		var x := at.x + float(side) * 15.0
		_canvas.draw_polyline(PackedVector2Array([Vector2(x - float(side) * 5.0, at.y - 13.0), Vector2(x, at.y - 13.0),
				Vector2(x, at.y + 13.0), Vector2(x - float(side) * 5.0, at.y + 13.0)]), ORANGE, 1.6)
