extends CanvasLayer
## The flight HUD (Build 47): a fighter-style head-up display, drawn in
## green while you sit in a build that flies (one with thrusters, jets,
## propellers or wings). H shows or hides it, unless the build uses H.
##
## In the middle, fixed to the screen's centre as the aircraft's nose (the
## boresight cross):
##   - the pitch ladder, a line every 5° (labelled every 10°), turned with
##     the bank; solid above the horizon, dashed below;
##   - the flight path marker, a circle with wings where the aircraft is
##     actually going (offset from the nose by the angle of attack and the
##     sideslip);
##   - a small box on the HUD toward what the seeker has locked, and its
##     range.
## Round it: the heading tape across the top, the speed tape on the left
## (m/s, with Mach under it), the altitude tape on the right (metres above
## sea level, with the vertical speed under it), and the G, angle of attack,
## throttle, gear and flaps at the bottom left.
##
## Kept light so the world shows through (Build 60): faint thin lines and
## small type, a short pitch ladder (25° of it), tapes pushed out to the
## sides. Shift+H switches to Simple, which keeps only the nose cross, the
## flight path marker, the boxed heading, speed and altitude, the lock box
## and the ILS; the choice is kept between runs (user://flight_hud.cfg).
##
## ILS: within ILS_RANGE of the threshold of a runway the aircraft is heading
## down (within 35° of its heading, in front), a localizer bar (left and
## right of the centreline, full scale 2.5°) and a glideslope bar (above and
## below a 3° slope to the touchdown point 300 m in, full scale 0.7°) cross
## the flight path marker's box, with the runway's name and the distance to
## its threshold. Built from the map's runway list, so every runway has one.

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")

const GREEN := Color(0.35, 1.0, 0.45, 0.62)
const DIM := Color(0.35, 1.0, 0.45, 0.32)
const WARN := Color(1.0, 0.75, 0.2, 0.82)
const LINE := 1.25             # pixels: the HUD's lines
const THIN := 1.0
const TEXT := 13               # font sizes
const SMALL := 11
const LADDER_REACH := 125.0    # pixels above and below the nose the pitch ladder shows
const TAPE_OUT := 0.47         # the speed and altitude tapes sit this share of the screen's height out from the middle
const CONFIG := "user://flight_hud.cfg"
const ILS_RANGE := 15000.0
const GLIDE := 3.0             # degrees
const LOC_FULL := 2.5          # degrees either side for a full bar
const GS_FULL := 0.7
const TOUCHDOWN := 300.0       # metres in from the threshold
## The readings and the drawing are refreshed at most this many times a
## second (Build 69): gathering them walks every part of the build, which
## cost 3.1 ms a frame in the F-35.
const RATE := 30.0
const FLYING_TYPES := ["thruster", "nozzle", "propeller", "aero_panel", "aero_panel_skin", "aero_panel_triangle",
		"aero_panel_triangle_skin", "rotor"]

static var shown := true       # H toggles it; kept for the session
static var simple := false     # Shift+H; kept between runs
static var _simple_loaded := false

var controller: Node = null    # build_controller.gd
var player: Node = null

var _canvas: Control
var _active := false
var _owner_checked: Node = null
var _flies := false
var _kinds_of: Dictionary = {}      # the records _kinds_found was found in (Build 76)
var _kinds_size := -1
var _kinds_found: Array = [[], []]
var _wheel_rest: Dictionary = {}   # wheel uid -> its height in the seat's frame when first seen
var _wheel_moved: Dictionary = {}  # wheel uid -> true once it has been drawn up (it retracts)
var _read := {}                    # this frame's numbers, for _draw and the test
var _last_velocity := Vector3.ZERO
var _vertical_speed := 0.0
var _since := INF                  # seconds into the current refresh's slot
var _elapsed := 0.0                # seconds since the readings were last taken


func _ready() -> void:
	layer = 1
	if not _simple_loaded:
		_simple_loaded = true
		var config := ConfigFile.new()
		if config.load(CONFIG) == OK:
			simple = bool(config.get_value("hud", "simple", false))
	_canvas = Control.new()
	_canvas.name = "FlightHud"
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.draw.connect(_draw_hud)
	add_child(_canvas)


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.physical_keycode == KEY_H \
			and get_viewport().gui_get_focus_owner() == null and _active:
		if key.shift_pressed:
			set_simple(not simple)
		else:
			shown = not shown
		_canvas.queue_redraw()


## Simple (only the essentials) or full; saved for next time.
func set_simple(on: bool) -> void:
	simple = on
	var config := ConfigFile.new()
	config.load(CONFIG)
	config.set_value("hud", "simple", on)
	config.save(CONFIG)
	if _canvas != null:
		_canvas.queue_redraw()


## True while the HUD is up (seated in something that flies, and not hidden).
func is_showing() -> bool:
	return _active and shown and visible


## This frame's readings: speed, altitude, heading, pitch, roll, aoa, g,
## throttle, gear, ils ... (for tools/flight_hud_test.gd).
func reading() -> Dictionary:
	return _read


func _process(delta: float) -> void:
	var was := _active
	_active = false
	if controller == null or int(controller.seat_uid) == 0:
		if was:
			_canvas.queue_redraw()
		_owner_checked = null
		_since = INF
		return
	var vehicle: Node = controller.seat_owner()
	if vehicle == null:
		return
	if vehicle != _owner_checked:
		_owner_checked = vehicle
		_flies = _build_flies(vehicle)
		_since = INF
		_wheel_rest.clear()
		_wheel_moved.clear()
	if not _flies:
		if was:
			_canvas.queue_redraw()
		return
	# Between refreshes the readings and the picture stay as they are.
	_since += delta
	_elapsed += delta
	if was and _since < 1.0 / RATE:
		_active = true
		return
	var uid: int = controller.seat_uid
	var frame: Array = vehicle.seat_frame(uid)
	if frame.is_empty():
		return
	_active = true
	delta = minf(_elapsed, 1.0) if was else delta
	_elapsed = 0.0
	# The leftover carries into the next slot, so a frame rate a little over
	# 30 still refreshes 30 times a second, not 15.
	_since = 0.0 if not was or _since >= 2.0 / RATE else _since - 1.0 / RATE
	var seat: Transform3D = frame[0]
	var basis := seat.basis.orthonormalized()
	var velocity: Vector3 = vehicle.seat_velocity(uid)
	_read = measure(basis, velocity, seat.origin, delta)
	_read["throttle"] = _throttle(vehicle)
	_read["gear"] = _gear(vehicle, seat)
	_read["flaps"] = _flaps(vehicle)
	_read["g"] = float(player.get("g_force")) if player != null else 1.0
	_read["lock"] = _lock(basis, seat.origin)
	_read["gun_lock"] = _gun_lock(vehicle, basis, seat.origin)
	var terrain: Node = get_tree().get_first_node_in_group("terrain")
	var runways: Array = terrain.world.get("runways", []) if terrain != null else []
	# The ILS only with the gear down (or a build with none): flying about
	# near an airfield, the bars stay out of the way.
	_read["ils"] = {} if str(_read["gear"]) == "UP" else ils(Origin.to_map(seat.origin), runways, terrain, float(_read["heading"]))
	if shown:
		_canvas.queue_redraw()


## The attitude and air data from the seat's axes and velocity.
func measure(basis: Basis, velocity: Vector3, at: Vector3, delta: float) -> Dictionary:
	var forward := -basis.z
	var up := basis.y
	var right := basis.x
	var pitch := rad_to_deg(asin(clampf(forward.y, -1.0, 1.0)))
	# Bank: the wings' tilt about the nose.
	var roll := rad_to_deg(atan2(-right.y, up.y))   # + banked right
	var heading := fposmod(rad_to_deg(atan2(forward.x, -forward.z)), 360.0)
	var speed := velocity.length()
	var aoa := 0.0
	var slip := 0.0
	if speed > 3.0:
		var local := basis.inverse() * velocity
		aoa = rad_to_deg(atan2(-local.y, -local.z))
		slip = rad_to_deg(atan2(local.x, -local.z))
	_vertical_speed = lerpf(_vertical_speed, velocity.y, clampf(delta * 4.0, 0.0, 1.0))
	var map := Origin.to_map(at)
	var altitude := map.y + MapInfo.BASE_ELEVATION
	# The standard atmosphere's speed of sound at this height.
	var sound := 20.05 * sqrt(maxf(288.15 - 0.0065 * altitude, 216.65))
	return {"pitch": pitch, "roll": roll, "heading": heading, "speed": speed, "mach": speed / maxf(sound, 1.0),
			"aoa": aoa, "slip": slip, "altitude": altitude, "vertical_speed": _vertical_speed}


static func _build_flies(vehicle: Node) -> bool:
	var records: Dictionary = vehicle.all_records()
	for key in records:
		var type := str((records[key] as Dictionary)["type"])
		if FLYING_TYPES.has(type) or type.begins_with("aero_panel"):
			return true
	return false


## The throttle: the highest Throttle input (0 to 1) among the thrusters
## that are switched on (so lift fans or spare engines that are off don't
## pull it down), or the combustors' fuel rate for jets; -1 with neither.
func _throttle(vehicle: Node) -> float:
	var records: Dictionary = vehicle.all_records()
	var best := -1.0
	for key in _kinds(records)[0]:
		var record: Dictionary = records[key]
		var type := str(record["type"])
		if vehicle.is_dead(int(key)):
			continue
		var links: Dictionary = record.get("links", {})
		var value := 0.0
		if type == "thruster":
			if vehicle.input_value(links, "on", 1.0) != 0.0:
				value = clampf(vehicle.input_value(links, "throttle", 1.0), 0.0, 1.0)
		else:
			value = clampf(vehicle.input_value(links, "fuel_rate", 1.0), 0.0, 1.0)
		best = maxf(best, value)
	return best


## The gear: "DOWN" while the wheels sit where they were when you sat down
## (builds spawn on their gear), "UP" once they've been drawn up more than
## 0.4 m toward the seat, "" with no wheels. Once some wheels have been drawn
## up, only those count: a fixed tail wheel doesn't keep it at TRANSIT.
func _gear(vehicle: Node, seat: Transform3D) -> String:
	var records: Dictionary = vehicle.all_records()
	var up_count := 0
	var count := 0
	var into := seat.affine_inverse()
	for key in _kinds(records)[1]:
		if vehicle.is_dead(int(key)):
			continue
		var frame: Array = vehicle.part_frame(int(key))
		if frame.is_empty():
			continue
		if str((records[key] as Dictionary)["type"]) == "wheel_block":
			# A wheel block says itself whether its wheel is up (Build 81).
			if float(((records[key] as Dictionary).get("props", {}) as Dictionary).get("retract_up", 0.0)) <= 0.0:
				continue
			var lifted := float((vehicle.outputs_of(int(key)) as Dictionary).get("retract_angle", 0.0))
			var props: Dictionary = (records[key] as Dictionary).get("props", {})
			var down := float(props.get("retract_from", 0.0))
			var full := float(props.get("retract_to", 0.0)) - down
			var share := (lifted - down) / full if full != 0.0 else float((vehicle.outputs_of(int(key)) as Dictionary).get("retracted", 0.0))
			count += 1
			if share >= 0.999:
				up_count += 1
			elif share > 0.001:
				return "TRANSIT"   # on its way
			continue
		var height := (into * (frame[0] as Transform3D).origin).y
		if not _wheel_rest.has(key):
			_wheel_rest[key] = height
		var up := height - float(_wheel_rest[key]) > 0.4
		if up:
			_wheel_moved[key] = true
		if not _wheel_moved.is_empty() and not _wheel_moved.has(key):
			continue
		count += 1
		if up:
			up_count += 1
	if count == 0:
		return ""
	if up_count == 0:
		return "DOWN"
	return "UP" if up_count == count else "TRANSIT"


## The build's thrusters and combustors, and its wheels: [[keys], [keys]],
## in the records' order. Found once (Build 76: looking through every part 30
## times a second was most of the HUD's cost) and again whenever the records
## change: they are only ever added to, or replaced whole.
func _kinds(records: Dictionary) -> Array:
	if not is_same(records, _kinds_of) or records.size() != _kinds_size:
		var engines: Array = []
		var wheels: Array = []
		for key in records:
			var type := str((records[key] as Dictionary)["type"])
			if type == "thruster" or type == "combustor":
				engines.append(key)
			elif type == "wheel" or type == "wheel_block":
				wheels.append(key)
		_kinds_found = [engines, wheels]
		_kinds_of = records
		_kinds_size = records.size()
	return _kinds_found


## Flaps, from a HUD indicator whose text starts FLAP: its value if it shows
## one, else on or off. "" when the build has none.
func _flaps(vehicle: Node) -> String:
	var brain: Node = null
	for node in get_tree().get_nodes_in_group("logic"):
		if node.get("spawner") == vehicle:
			brain = node
	if brain == null:
		return ""
	var panel: Dictionary = brain.defence_view()
	for item in panel.get("indicators", []):
		var text := str((item as Array)[0])
		if text.begins_with("FLAP"):
			return text.trim_prefix("FLAPS").trim_prefix("FLAP").strip_edges()
	return ""


## The seeker's lock: [direction in the seat's frame, distance, name], or [].
func _lock(basis: Basis, at: Vector3) -> Array:
	for node in get_tree().get_nodes_in_group("logic"):
		var views: Array = node.seeker_views()
		for item in views:
			var view: Dictionary = item
			var locked: Dictionary = view["locked"]
			if locked.is_empty():
				continue
			var to: Vector3 = (locked["position"] as Vector3) - at
			return [basis.inverse() * to.normalized(), to.length(), str(locked.get("name", ""))]
	return []


## What the build's locking guns hold: [direction in the seat's frame, range]
## or [].
func _gun_lock(vehicle: Node, basis: Basis, at: Vector3) -> Array:
	if not vehicle.has_meta("combat"):
		return []
	var lock: Dictionary = (vehicle.get_meta("combat") as Node).gun_lock()
	if lock.is_empty():
		return []
	var to: Vector3 = (lock["position"] as Vector3) - at
	return [basis.inverse() * to.normalized(), to.length()]


## The ILS reading for a map position: {} with no runway in reach, else
## {"name", "distance" (m to the threshold), "localizer" and "glideslope"
## (-1 to 1, + meaning the runway's centreline is to the right / the slope
## is above you), "heading" (the runway's)}.
static func ils(map: Vector3, runways: Array, terrain: Node = null, aircraft_heading: float = NAN) -> Dictionary:
	var best := {}
	var best_distance := ILS_RANGE
	for item in runways:
		var runway: Dictionary = item
		var centre: Array = runway["centre"]
		var middle := Vector2(float(centre[0]), float(centre[1]))
		var half := float(runway["length"]) * 0.5
		for reverse in [false, true]:
			var heading := fposmod(float(runway["heading"]) + (180.0 if reverse else 0.0), 360.0)
			var along := Vector2(sin(deg_to_rad(heading)), -cos(deg_to_rad(heading)))
			var threshold := middle - along * half
			var from_threshold := Vector2(map.x, map.z) - threshold
			var before := -from_threshold.dot(along)     # metres short of the threshold
			if before < -half or before > ILS_RANGE:
				continue
			var distance := from_threshold.length()
			if distance > best_distance:
				continue
			# In the approach cone: within 35° of the centreline, out front.
			var off_line := from_threshold.dot(Vector2(along.y, -along.x))   # + left of the centreline, landing
			var bearing := rad_to_deg(atan2(absf(off_line), maxf(before, 1.0)))
			if before > 200.0 and bearing > 35.0:
				continue
			if not is_nan(aircraft_heading) and absf(angle_difference(deg_to_rad(aircraft_heading), deg_to_rad(heading))) > deg_to_rad(60.0):
				continue
			var height_at_threshold := _runway_height(runway, threshold, terrain)
			# The localizer sits 300 m past the far end; the glideslope at the touchdown point.
			var to_localizer := before + half * 2.0 + 300.0
			var loc_angle := rad_to_deg(atan2(off_line, to_localizer))
			var to_touchdown := maxf(before + TOUCHDOWN, 1.0)
			var gs_angle := rad_to_deg(atan2(map.y - height_at_threshold, to_touchdown))
			best_distance = distance
			best = {"name": "%s %02d" % [str(runway.get("name", "Runway")), int(round(heading / 10.0)) % 36 if int(round(heading / 10.0)) % 36 != 0 else 36],
					"distance": maxf(before, 0.0), "heading": heading,
					"localizer": clampf(loc_angle / LOC_FULL, -1.0, 1.0),
					"glideslope": clampf((GLIDE - gs_angle) / GS_FULL, -1.0, 1.0),
					"height": map.y - height_at_threshold}
	return best


static func _runway_height(runway: Dictionary, at: Vector2, terrain: Node) -> float:
	if runway.has("height_mid"):
		var centre: Array = runway["centre"]
		var heading := deg_to_rad(float(runway["heading"]))
		var along := Vector2(sin(heading), -cos(heading))
		return float(runway["height_mid"]) + float(runway.get("slope", 0.0)) * (at - Vector2(float(centre[0]), float(centre[1]))).dot(along)
	if terrain != null:
		return float(terrain.height_at(at.x, at.y))
	return 0.0


# --- Drawing -----------------------------------------------------------------

func _draw_hud() -> void:
	if not (_active and shown) or _read.is_empty():
		return
	var screen := _canvas.size
	var middle := screen * 0.5
	var camera := get_viewport().get_camera_3d()
	var fov := camera.fov if camera != null else 70.0
	var per_degree := screen.y / fov
	var font := ThemeDB.fallback_font
	if not simple:
		_draw_ladder(middle, per_degree, font)
	# Boresight: the nose.
	_canvas.draw_line(middle + Vector2(-11, 0), middle + Vector2(-4, 0), GREEN, LINE)
	_canvas.draw_line(middle + Vector2(4, 0), middle + Vector2(11, 0), GREEN, LINE)
	_canvas.draw_line(middle + Vector2(0, -4), middle + Vector2(0, -9), GREEN, LINE)
	# Flight path marker.
	var fpm := middle + Vector2(float(_read["slip"]), float(_read["aoa"])) * per_degree
	if float(_read["speed"]) > 3.0:
		fpm = fpm.clamp(middle - screen * 0.35, middle + screen * 0.35)
		_canvas.draw_arc(fpm, 6.0, 0.0, TAU, 20, GREEN, LINE)
		_canvas.draw_line(fpm + Vector2(-17, 0), fpm + Vector2(-6, 0), GREEN, LINE)
		_canvas.draw_line(fpm + Vector2(6, 0), fpm + Vector2(17, 0), GREEN, LINE)
		_canvas.draw_line(fpm + Vector2(0, -6), fpm + Vector2(0, -12), GREEN, LINE)
	var out := screen.y * TAPE_OUT
	_draw_heading(Vector2(middle.x, 56.0), font)
	_draw_tape(Vector2(middle.x - out, middle.y), float(_read["speed"]), 10.0, 3.0, "%d", font, true)
	_draw_tape(Vector2(middle.x + out, middle.y), float(_read["altitude"]), 100.0, 0.3, "%d", font, false)
	if not simple:
		_canvas.draw_string(font, Vector2(middle.x - out, middle.y + 118.0), "M %.2f" % float(_read["mach"]),
				HORIZONTAL_ALIGNMENT_LEFT, -1, SMALL, DIM)
		_canvas.draw_string(font, Vector2(middle.x + out - 56.0, middle.y + 118.0),
				"VS %+d" % int(round(float(_read["vertical_speed"]))), HORIZONTAL_ALIGNMENT_LEFT, -1, SMALL, DIM)
		_draw_status(Vector2(middle.x - out, middle.y + 140.0), font)
	_draw_lock(middle, per_degree, font)
	_draw_gun_lock(middle, per_degree, font)
	_draw_ils(fpm, middle, font)


func _draw_ladder(middle: Vector2, per_degree: float, font: Font) -> void:
	var pitch := float(_read["pitch"])
	var roll := deg_to_rad(float(_read["roll"]))
	var turn := Transform2D(-roll, middle)
	var lowest := int(floor((pitch - 25.0) / 5.0)) * 5
	for step in range(lowest, lowest + 55, 5):
		if step < -90 or step > 90:
			continue
		var y := (pitch - step) * per_degree
		if absf(y) > LADDER_REACH:
			continue
		var half := 60.0 if step != 0 else 150.0
		var gap := 34.0
		var left_end := turn * Vector2(-half, y)
		var left_gap := turn * Vector2(-gap, y)
		var right_gap := turn * Vector2(gap, y)
		var right_end := turn * Vector2(half, y)
		# Fainter toward the ends of the ladder.
		var tint := GREEN if absf(y) < LADDER_REACH * 0.5 else DIM
		if step >= 0:
			_canvas.draw_line(left_end, left_gap, tint, THIN)
			_canvas.draw_line(right_gap, right_end, tint, THIN)
		else:
			_canvas.draw_dashed_line(left_end, left_gap, tint, THIN, 6.0)
			_canvas.draw_dashed_line(right_gap, right_end, tint, THIN, 6.0)
		if step != 0:
			var tick := 6.0 if step > 0 else -6.0
			_canvas.draw_line(left_end, turn * Vector2(-half, y + tick), tint, THIN)
			_canvas.draw_line(right_end, turn * Vector2(half, y + tick), tint, THIN)
			if step % 10 == 0:
				_canvas.draw_string(font, turn * Vector2(half + 5.0, y + 4.0), str(absi(step)), HORIZONTAL_ALIGNMENT_LEFT, -1, SMALL, tint)
				_canvas.draw_string(font, turn * Vector2(-half - 20.0, y + 4.0), str(absi(step)), HORIZONTAL_ALIGNMENT_LEFT, -1, SMALL, tint)


func _draw_heading(at: Vector2, font: Font) -> void:
	var heading := float(_read["heading"])
	var per := 5.0   # pixels a degree
	_canvas.draw_rect(Rect2(at + Vector2(-20, -26), Vector2(40, 18)), GREEN, false, THIN)
	_canvas.draw_string(font, at + Vector2(-20, -12), "%03d" % (int(round(heading)) % 360), HORIZONTAL_ALIGNMENT_CENTER, 40, TEXT, GREEN)
	if simple:
		return
	var first := int(floor((heading - 30.0) / 5.0)) * 5
	for mark in range(first, first + 65, 5):
		var x := (float(mark) - heading) * per
		if absf(x) > 120.0:
			continue
		var tall := 7.0 if mark % 10 == 0 else 3.5
		_canvas.draw_line(at + Vector2(x, 0), at + Vector2(x, tall), DIM, THIN)
		if mark % 10 == 0 and absf(x) > 22.0:
			_canvas.draw_string(font, at + Vector2(x - 15, 19), "%02d" % (posmod(mark, 360) / 10), HORIZONTAL_ALIGNMENT_CENTER, 30, SMALL, DIM)


## A vertical tape: the value boxed at `at`, ticks every `step` above and
## below (`per_unit` pixels a unit), labels on every other tick.
func _draw_tape(at: Vector2, value: float, step: float, per_unit: float, format: String, font: Font, left: bool) -> void:
	var side := -1.0 if left else 1.0
	var reach := 100.0
	if not simple:
		_canvas.draw_line(Vector2(at.x, at.y - reach), Vector2(at.x, at.y + reach), DIM, THIN)
		var mark := floorf((value - reach / per_unit) / step) * step
		while mark <= value + reach / per_unit:
			var y := at.y + (value - mark) * per_unit
			if absf(y - at.y) > 12.0 and absf(y - at.y) < reach:
				_canvas.draw_line(Vector2(at.x, y), Vector2(at.x - side * 7.0, y), DIM, THIN)
				if posmod(int(round(mark / step)), 2) == 0:
					var text_x := at.x - side * 10.0 - (44.0 if not left else 0.0)
					_canvas.draw_string(font, Vector2(text_x, y + 4.0), format % int(round(mark)),
							HORIZONTAL_ALIGNMENT_LEFT if left else HORIZONTAL_ALIGNMENT_RIGHT, 44, SMALL, DIM)
			mark += step
	var box := Rect2(Vector2(at.x + (0.0 if left else -56.0), at.y - 10.0), Vector2(56, 20))
	_canvas.draw_rect(box, GREEN, false, THIN)
	_canvas.draw_string(font, box.position + Vector2(0, 15), format % int(round(value)), HORIZONTAL_ALIGNMENT_CENTER, box.size.x, TEXT, GREEN)


func _draw_status(at: Vector2, font: Font) -> void:
	var lines: Array = []
	var g := float(_read["g"])
	lines.append(["G %.1f" % g, WARN if g > 7.5 or g < -2.0 else GREEN])
	lines.append(["α %.1f°" % float(_read["aoa"]), WARN if absf(float(_read["aoa"])) > 20.0 else GREEN])
	var throttle := float(_read["throttle"])
	if throttle >= 0.0:
		lines.append(["THR %d%%" % int(round(throttle * 100.0)), GREEN])
	var gear := str(_read["gear"])
	if gear != "":
		lines.append(["GEAR " + gear, WARN if gear == "TRANSIT" else GREEN])
	var flaps := str(_read["flaps"])
	if flaps != "":
		lines.append(["FLAPS " + flaps, GREEN])
	for index in lines.size():
		var line: Array = lines[index]
		var tint: Color = DIM if line[1] == GREEN else line[1]
		_canvas.draw_string(font, at + Vector2(0, index * 15.0), str(line[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, SMALL, tint)


func _draw_lock(middle: Vector2, per_degree: float, font: Font) -> void:
	var lock: Array = _read["lock"]
	if lock.is_empty():
		return
	var direction: Vector3 = lock[0]
	if direction.z >= 0.0:
		_canvas.draw_string(font, middle + Vector2(-60, 100), "LOCK BEHIND", HORIZONTAL_ALIGNMENT_CENTER, 120, TEXT, WARN)
	else:
		var off := Vector2(rad_to_deg(atan2(direction.x, -direction.z)), rad_to_deg(atan2(-direction.y, -direction.z))) * per_degree
		var box := (middle + off).clamp(middle - Vector2(250, 220), middle + Vector2(250, 220))
		_canvas.draw_rect(Rect2(box - Vector2(10, 10), Vector2(20, 20)), GREEN, false, LINE)
	var distance := float(lock[1])
	var range_text := "RNG %.1f km" % (distance / 1000.0) if distance >= 1000.0 else "RNG %d m" % int(distance)
	_canvas.draw_string(font, middle + Vector2(_canvas.size.y * TAPE_OUT - 56.0, 140.0), range_text, HORIZONTAL_ALIGNMENT_LEFT, -1, SMALL, GREEN)


## A gun lock: a pipper (a ring with a dot) on the target and GUN with its
## range under it.
func _draw_gun_lock(middle: Vector2, per_degree: float, font: Font) -> void:
	var lock: Array = _read.get("gun_lock", [])
	if lock.is_empty():
		return
	var direction: Vector3 = lock[0]
	if direction.z >= 0.0:
		return
	var off := Vector2(rad_to_deg(atan2(direction.x, -direction.z)), rad_to_deg(atan2(-direction.y, -direction.z))) * per_degree
	var at := (middle + off).clamp(middle - Vector2(250, 220), middle + Vector2(250, 220))
	var r := 11.0
	_canvas.draw_arc(at, r, 0.0, TAU, 32, WARN, LINE)
	_canvas.draw_circle(at, 1.5, WARN)
	_canvas.draw_string(font, at + Vector2(-40, r + 13.0), "GUN %d m" % int(float(lock[1])),
			HORIZONTAL_ALIGNMENT_CENTER, 80, SMALL, WARN)


func _draw_ils(fpm: Vector2, middle: Vector2, font: Font) -> void:
	var ils_view: Dictionary = _read.get("ils", {})
	if ils_view.is_empty():
		return
	var scale := 60.0
	# Localizer: a vertical bar, right of the marker when the centreline is to the right.
	var x := middle.x + float(ils_view["localizer"]) * scale
	_canvas.draw_line(Vector2(x, middle.y - scale), Vector2(x, middle.y + scale), WARN, 1.75)
	# Glideslope: a horizontal bar, above when the slope is above.
	var y := middle.y - float(ils_view["glideslope"]) * scale
	_canvas.draw_line(Vector2(middle.x - scale, y), Vector2(middle.x + scale, y), WARN, 1.75)
	for k in [-2, -1, 1, 2]:
		_canvas.draw_circle(Vector2(middle.x + k * scale * 0.5, middle.y + scale + 10.0), 2.5, DIM)
		_canvas.draw_circle(Vector2(middle.x - scale - 10.0, middle.y + k * scale * 0.5), 2.5, DIM)
	var distance := float(ils_view["distance"])
	_canvas.draw_string(font, Vector2(middle.x - 150.0, middle.y + scale + 36.0),
			"ILS %s   %.1f km" % [str(ils_view["name"]), distance / 1000.0], HORIZONTAL_ALIGNMENT_CENTER, 300, TEXT, WARN)
