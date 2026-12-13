extends Node
## Service pads (Build 51).
##
## A blue pad at every airport's apron, outside the military base's gate and
## beside a few highway gas stations. Bring your build to a stop on one,
## while nobody is after you, and after a countdown it is serviced where it
## stands: every destroyed part is put back, every fuel tank filled, every
## reload gate and ammo generator full again. Free. Unlike Build on the
## pad it doesn't put the world back (target sites stay as they are).
##
## How: the build is taken down and put up again from the hangar, at exactly
## the place and facing it stood in, at rest, and you are put back in your
## seat. So its logic starts fresh too (a latch, a counter, the gear), as
## after a spawn. Your own build only: a fleet vehicle (Fleet) is not
## serviced.
##
## With nobody near a pad, this costs a distance check four times a second.

const Origin = preload("res://scripts/origin.gd")
const FailureLog = preload("res://scripts/failure_log.gd")

const RADIUS := 32.0              # m: big enough for the 59 m F-35 to stand on
const COUNTDOWN := 8.0            # s standing still on the pad before the service
const STILL := 1.0                # m/s: slower than this counts as stopped
const HIGHWAY_PADS := 4           # at most this many highway gas stations get one
const CHECK_EVERY := 0.25

var terrain: Node = null          # terrain.gd
var races: Node = null            # races.gd: the airports
var fuel: Node = null             # fuel.gd: the gas stations
var base: Node = null             # military_base.gd
var wanted: Node = null           # wanted.gd
var controller: Node = null       # build_controller.gd
var spawner: Node = null          # spawner.gd: your own build
var game_hud: Node = null         # game_hud.gd

var pads: Array = []              # {"name", "at": map Vector3, "label": Label3D}
var serviced := 0                 # how many services so far (for tests)
var last_report: Dictionary = {}  # what the last service did (for tests)
var _check := 0.0
var _pad := -1                    # the pad your build stands on, or -1
var _left := 0.0                  # s of countdown left
var _done_here := false           # serviced on this visit: leave the pad first
var _told_wanted := false
var _look: StandardMaterial3D = null
var _fill_after := 0              # physics ticks until the tanks are topped up after a rebuild
var _held: Array = []             # combat nodes whose world reset is held off for this service


func setup() -> void:
	add_to_group("map_markers")
	add_to_group("service_pads")
	_look = StandardMaterial3D.new()
	_look.albedo_color = Color(0.25, 0.55, 1.0, 0.35)
	_look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_look.cull_mode = BaseMaterial3D.CULL_DISABLED
	if races != null:
		for airport_name in races._airports:
			var airport: Dictionary = races._airports[airport_name]
			var apron: Vector3 = airport["apron"]
			var along: Vector2 = airport["along"]
			_add("%s service" % airport_name, Vector2(apron.x, apron.z) + along * 60.0)
	if base != null:
		# Outside the south gate, by the road: inside the fence you are
		# always wanted, so a pad on the apron could never be used.
		_add("Military base gate service", base.CENTRE + base.SOUTH_GATE + Vector2(75.0, 75.0))
	if fuel != null:
		var picked: Array = []
		var spots: Array = []
		for station in fuel.stations:
			if (station as Dictionary).has("service"):
				spots.append(station)
		# Spread out: each next one the farthest from those already picked.
		while picked.size() < HIGHWAY_PADS and not spots.is_empty():
			var best := 0
			var best_gap := -1.0
			for index in spots.size():
				var at: Vector2 = spots[index]["service"]
				var gap := INF
				for item in picked:
					gap = minf(gap, at.distance_to((item as Dictionary)["service"]))
				if gap > best_gap:
					best_gap = gap
					best = index
			picked.append(spots[best])
			spots.remove_at(best)
		for item in picked:
			_add(str(item["name"]).trim_suffix(" fuel") + " service", item["service"])


func _add(title: String, spot: Vector2) -> void:
	var ground: float = terrain.height_at(spot.x, spot.y)
	var centre := Vector3(spot.x, ground, spot.y)
	var node := Node3D.new()
	node.name = "ServicePad"
	terrain.add_child(node)
	node.position = centre
	var disc := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = RADIUS
	mesh.bottom_radius = RADIUS
	mesh.height = 0.1
	mesh.radial_segments = 48
	mesh.rings = 1
	disc.mesh = mesh
	disc.material_override = _look
	disc.position = Vector3(0.0, 0.14, 0.0)
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(disc)
	var label := Label3D.new()
	label.text = "SERVICE\nStop here: repairs, fuel, ammo"
	label.font_size = 64
	label.pixel_size = 0.02
	label.outline_size = 12
	label.modulate = Color(0.55, 0.8, 1.0)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = Vector3(0.0, 9.0, 0.0)
	label.visibility_range_end = 600.0
	node.add_child(label)
	pads.append({"name": title, "at": centre, "label": label})


## For the full map (missions.gd collects these).
func map_markers() -> Array:
	var list: Array = []
	for pad in pads:
		var at: Vector3 = pad["at"]
		list.append({"at": Vector2(at.x, at.z), "kind": "service", "name": pad["name"],
				"info": "Stop on the blue pad while nobody is after you: destroyed parts are rebuilt, the tanks filled and the guns and racks reloaded. Free.",
				"done": false})
	return list


## For the mini map.
func pad_spots() -> Array:
	var list: Array = []
	for pad in pads:
		var at: Vector3 = pad["at"]
		list.append(Vector2(at.x, at.z))
	return list


func _physics_process(_delta: float) -> void:
	if _fill_after > 0:
		_fill_after -= 1
		if _fill_after == 0:
			_fill_tanks()
			_fill_ammo()
			for node in _held:
				if is_instance_valid(node):
					node.resets_world = true
			_held.clear()


func _process(delta: float) -> void:
	if _pad >= 0:
		_left -= delta
	_check -= delta
	if _check > 0.0:
		return
	_check = CHECK_EVERY
	var pad := _standing_on()
	if pad != _pad:
		if _pad >= 0:
			_label(_pad, "")
		_pad = pad
		_left = COUNTDOWN
		_done_here = false
		_told_wanted = false
	if _pad < 0 or _done_here:
		return
	var body: RigidBody3D = spawner.heaviest_body()
	if body.linear_velocity.length() > STILL:
		_left = COUNTDOWN
		_label(_pad, "Stop on the pad")
		return
	if wanted != null and int(wanted.level) > 0:
		_left = COUNTDOWN
		_label(_pad, "No service while you are wanted")
		if not _told_wanted:
			_told_wanted = true
			_say("No service while you are wanted", "Lose the police first")
		return
	if _left > 0.0:
		_label(_pad, "Service in %d s" % ceili(_left))
		return
	service()
	_done_here = true
	_label(_pad, "Serviced")


## The pad your own spawned build stands on, or -1.
func _standing_on() -> int:
	if controller == null or not bool(controller.spawned) or spawner == null:
		return -1
	var body: RigidBody3D = spawner.heaviest_body()
	if body == null:
		return -1
	var here := Origin.to_map(body.global_position)
	for index in pads.size():
		var at: Vector3 = pads[index]["at"]
		if Vector2(here.x - at.x, here.z - at.z).length() < RADIUS and absf(here.y - at.y) < 25.0:
			return index
	return -1


func _label(index: int, text: String) -> void:
	if index < 0 or index >= pads.size():
		return
	var label: Label3D = pads[index]["label"]
	label.text = "SERVICE\n" + (text if text != "" else "Stop here: repairs, fuel, ammo")


func _say(text: String, subtitle: String) -> void:
	if game_hud != null:
		game_hud.announce(text, subtitle, 3.0, Color(0.55, 0.8, 1.0))
	FailureLog.note(text + (": " + subtitle if subtitle != "" else ""))


## Services your build where it stands. Returns what it did.
func service() -> Dictionary:
	if controller == null or not bool(controller.spawned):
		return {}
	var broken: int = spawner._dead.size()
	# A part that survived, to put the new build exactly where the old stood.
	var anchor := 0
	var seated: bool = int(controller.seat_uid) != 0 and controller.seat_owner() == spawner
	if seated:
		anchor = int(controller.seat_uid)
	if anchor == 0:
		var body: RigidBody3D = spawner.heaviest_body()
		for piece in spawner.body_pieces(body):
			anchor = int(piece) / int(spawner.PIECES)
			break
	var frame: Array = spawner.part_frame(anchor) if anchor != 0 else []
	if frame.is_empty():
		return {}
	var was: Transform3D = frame[0]
	# A fresh spawn normally puts the world back (target sites, the base):
	# not for a service, which only fixes your own build.
	for node in get_tree().get_nodes_in_group("combat"):
		if node.spawner == spawner and bool(node.resets_world):
			node.resets_world = false
			_held.append(node)
	controller.toggle_spawn()   # back to the hangar's copy...
	controller.toggle_spawn()   # ...and up again
	if not bool(controller.spawned):
		return {}
	var fresh: Array = spawner.part_frame(anchor)
	if fresh.is_empty():
		return {}
	spawner.teleport(was * (fresh[0] as Transform3D).affine_inverse())
	spawner._speed_history.clear()
	if seated:
		_sit(anchor)
	_fill_after = 3   # engines.gd finds the tanks on its next tick
	serviced += 1
	last_report = {"rebuilt": broken}
	var what := "%d part%s rebuilt" % [broken, "" if broken == 1 else "s"] if broken > 0 else "Nothing to rebuild"
	_say("Serviced", what + ", tanks full, reloaded")
	return last_report


## Every ammo generator full (a fresh spawn starts them empty). Reload
## gates come back loaded with the rebuild itself.
func _fill_ammo() -> void:
	var filled := 0
	for node in get_tree().get_nodes_in_group("combat"):
		if node.spawner != spawner:
			continue
		for uid in node._generators:
			var generator: Dictionary = node._generators[uid]
			generator["stored"] = float(generator["storage"])
			filled += 1
	last_report["ammo"] = filled


## Back into the same seat you were in.
func _sit(uid: int) -> void:
	var frame: Array = spawner.seat_frame(uid)
	if frame.is_empty():
		controller.sit_in(spawner)
		return
	controller._seat_owner = spawner
	var place: Array = controller._seat_place(frame)
	controller.seat_uid = uid
	controller.near_seat_uid = 0
	controller.player.sit(place[0], place[1])


## Every fuel tank full, whatever it was set to start at.
func _fill_tanks() -> void:
	var engines: Node = spawner.engines
	if engines == null:
		return
	var filled := 0
	for uid in engines._tanks:
		var tank: Dictionary = engines._tanks[uid]
		tank["fuel"] = float(tank["capacity"])
		filled += 1
	last_report["tanks"] = filled
