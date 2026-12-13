extends Node
## Carrier operations (Build 50).
##
## The aircraft carrier (landmarks.gd) steams slowly round a big circle of
## open water. Its deck carries its speed to what stands on it (a moving
## static body: constant_linear_velocity and constant_angular_velocity).
##
## At the bow, a catapult: a build with a Launch bar part that sits on the
## catapult's start, slowly, is hooked on; its launch key (U) or Launch input
## throws it from rest to about 75 m/s in 2.5 s.
##
## Across the angled landing deck, four arresting wires: a build with a
## Tailhook that crosses one, heading for the bow, with the hook within its
## reach of the deck, is caught and stopped in about 100 m. One that crosses
## them all without catching one is a bolter.
##
## Deck lights for the night, and an IFLOLS "meatball" lens on the port side
## by the third wire for the glide slope (3.5°).
##
## The carrier's own geometry is three times a Nimitz (landmarks.gd,
## CARRIER_SCALE), so the numbers below are in the ship's own frame: bow
## toward -Z, starboard +X, the deck's top at DECK_Y above the waterline.
## With no machine near the ship, this costs one body move a tick.

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const FailureLog = preload("res://scripts/failure_log.gd")
const MEATBALL_SHADER = preload("res://shaders/meatball.gdshader")

const K := 3.0                          # the ship's scale (landmarks.gd CARRIER_SCALE)
const DECK_Y := 19.0 * K                # the flight deck's top, above the ship's origin (m)
const SPEED := 6.0                      # m/s, about 12 knots
const RADII := [3000.0, 2500.0, 2000.0, 1600.0, 1200.0, 900.0]
const BEAM_CLEAR := 180.0               # m of water each side of the circle the ship needs
const NEAR := 1500.0                    # m: machines closer than this to the ship are looked at

# The catapult, on the bow centreline.
const CAT_START := Vector3(4.0 * K, DECK_Y, -40.0 * K)
const CAT_DIR := Vector3(0.0, 0.0, -1.0)
const CAT_ACCEL := 31.5                 # m/s²: 75 m/s in about 2.5 s, against the wheels and the air
const CAT_END_SPEED := 75.0
const CAT_TIME := 2.6                   # s: the shuttle's stroke, at most
const CAT_CATCH := 8.0                  # m: how near the start the launch bar must sit
const CAT_SLOW := 4.0                   # m/s: and how slowly the build may move

# The angled deck: its centre, its direction toward the stern, its half width.
const ANGLE := 9.0                      # degrees off the centreline
const ANGLED_CENTRE := Vector3(-16.0 * K, DECK_Y, 40.0 * K)
const ANGLED_HALF := 115.0 * K
const ANGLED_WIDTH := 24.0 * K
const WIRES := [225.0, 205.0, 185.0, 165.0]   # m from the angled deck's centre toward the stern
const STOP_IN := 100.0                  # m: a trap stops the machine in this
const TRAP_MIN := 15.0                  # m/s: slower than this over a wire is not a landing
const GLIDE := 3.5                      # degrees: the meatball's glide slope

var ship: StaticBody3D = null
var centre := Vector2.ZERO              # map x, z of the circle's centre
var radius := 0.0                       # 0: moored, not moving
var angle := 0.0                        # where on the circle (radians)
var turn := 1.0                         # +1 counter-clockwise seen from below (x to z), -1 the other way
var stopped := false                    # tests: hold the ship still
var _velocity := Vector3.ZERO
var _spin := Vector3.ZERO
var _gear: Dictionary = {}              # spawner id -> {"spawner", "hooks": [uid], "bars": [uid], "count"}
var _traps: Dictionary = {}             # spawner id -> trap state
var _shots: Dictionary = {}             # spawner id -> catapult state
var _hooked: Dictionary = {}            # spawner id -> launch bar uid sitting on the catapult
var _along_was: Dictionary = {}         # "spawner/uid" -> the hook's place along the angled deck last tick
var _launch_was: Dictionary = {}        # spawner id -> launch pressed last tick
var log_lines: Array = []               # what happened, for tests
var _map_point: Array = []              # the carrier's [spot, "Carrier"] on the maps, kept up to date
var _map_clock := 0.0


func setup(terrain: Node) -> void:
	var landmarks: Node = terrain.landmarks
	if landmarks == null or landmarks.get("carrier_body") == null:
		return
	ship = landmarks.carrier_body
	for item in landmarks.map_points:
		if str((item as Array)[1]) == "Carrier":
			_map_point = item
	_add_deck_gear()
	_pick_circle(terrain)


## The biggest circle that keeps the ship on open water, through the spot it
## was moored at and along its heading.
func _pick_circle(terrain: Node) -> void:
	var place := ship.transform
	var at := Vector2(place.origin.x, place.origin.z)
	var bow := -place.basis.z
	var forward := Vector2(bow.x, bow.z).normalized()
	for r in RADII:
		for way in [1.0, -1.0]:
			# Counter-clockwise (way 1): the centre is to the left of the bow.
			var to_centre: Vector2 = Vector2(forward.y, -forward.x) * -float(way)
			var c: Vector2 = at + to_centre * float(r)
			if _all_water(terrain, c, float(r)):
				centre = c
				radius = float(r)
				turn = way
				var out := at - c
				angle = atan2(out.y, out.x)
				print("CARRIER: steaming round a %.0f m circle" % radius)
				_place(0.0)
				return
	print("CARRIER: no open-water circle found; moored")


func _all_water(terrain: Node, c: Vector2, r: float) -> bool:
	var floor_y := MapInfo.LAKE_Y - 4.0
	for i in 72:
		var a := TAU * i / 72.0
		for d in [r - BEAM_CLEAR, r, r + BEAM_CLEAR]:
			var p: Vector2 = c + Vector2(cos(a), sin(a)) * float(d)
			if float(terrain.height_at(p.x, p.y)) > floor_y:
				return false
	return true


## Moves the ship `delta` seconds on round its circle.
func _place(delta: float) -> void:
	if radius <= 0.0:
		return
	if not stopped:
		angle += turn * SPEED / radius * delta
	var out := Vector2(cos(angle), sin(angle))
	var pos := centre + out * radius
	var forward := Vector2(-out.y, out.x) * turn
	var bow := Vector3(forward.x, 0.0, forward.y)
	var z := -bow
	var basis := Basis(Vector3.UP.cross(z).normalized(), Vector3.UP, z)
	ship.transform = Transform3D(basis, Vector3(pos.x, ship.transform.origin.y, pos.y))
	var speed := 0.0 if stopped else SPEED
	_velocity = bow * speed
	# The spin that swings the bow round the circle: spin x bow = d(bow)/dt.
	var swing := Vector3(-out.x, 0.0, -out.y) * (speed / radius)   # d(bow)/dt
	_spin = Vector3(0.0, bow.cross(swing).y, 0.0)
	ship.constant_linear_velocity = _velocity
	ship.constant_angular_velocity = _spin


## The deck's velocity at a world point.
func deck_velocity(world: Vector3) -> Vector3:
	if ship == null:
		return Vector3.ZERO
	return _velocity + _spin.cross(world - ship.global_position)


func _physics_process(delta: float) -> void:
	if ship == null or not is_instance_valid(ship):
		return
	var was := ship.global_transform
	_place(delta)
	_carry_parked(ship.global_transform * was.affine_inverse())
	_map_clock += delta
	if _map_clock > 1.0 and not _map_point.is_empty():
		_map_clock = 0.0
		_map_point[0] = Vector2(ship.transform.origin.x, ship.transform.origin.z)
	var here := ship.global_position
	for node in get_tree().get_nodes_in_group("combat"):
		var spawner: Node = node.spawner
		if spawner == null or not bool(spawner.spawned):
			continue
		var gear := _gear_of(spawner)
		if (gear["hooks"] as Array).is_empty() and (gear["bars"] as Array).is_empty():
			continue
		var body: RigidBody3D = spawner.heaviest_body()
		if body == null or body.global_position.distance_to(here) > NEAR + K * 180.0:
			continue
		_catapult(spawner, gear, delta)
		_wires(spawner, gear, delta)


## A machine left on the deck far from the player is parked (frozen, fleet.gd):
## it moves with the ship instead of hanging where the ship was.
func _carry_parked(move: Transform3D) -> void:
	if move.origin.length_squared() < 1e-10:
		return
	for node in get_tree().get_nodes_in_group("combat"):
		var spawner: Node = node.spawner
		if spawner == null or not bool(spawner.spawned) or not bool(spawner.parked):
			continue
		var body: RigidBody3D = spawner.heaviest_body()
		if body == null:
			continue
		var local := _to_ship(move * body.global_position)
		if absf(local.x) < 135.0 and absf(local.z) < 530.0 and local.y > DECK_Y - 2.0 and local.y < DECK_Y + 40.0:
			for item in spawner.all_bodies():
				var piece := item as RigidBody3D
				if is_instance_valid(piece):
					piece.global_transform = move * piece.global_transform


## The tailhooks and launch bars of a spawned machine, looked up once.
func _gear_of(spawner: Node) -> Dictionary:
	var id := spawner.get_instance_id()
	var records: Dictionary = spawner.all_records()
	if _gear.has(id) and int(_gear[id]["count"]) == records.size() and is_same(_gear[id]["records"], records):
		return _gear[id]
	var hooks: Array = []
	var bars: Array = []
	for key in records:
		var type := str((records[key] as Dictionary).get("type", ""))
		if type == "tailhook":
			hooks.append(int(key))
		elif type == "launch_bar":
			bars.append(int(key))
	_gear[id] = {"hooks": hooks, "bars": bars, "count": records.size(), "records": records}
	return _gear[id]


func _to_ship(world: Vector3) -> Vector3:
	return ship.global_transform.affine_inverse() * world


## Velocity of the machine relative to the deck under it, in the ship's frame.
func _relative(spawner: Node) -> Vector3:
	var body: RigidBody3D = spawner.heaviest_body()
	var rel := body.linear_velocity - deck_velocity(body.global_position)
	return ship.global_transform.basis.inverse() * rel


func _push(spawner: Node, world_accel: Vector3) -> void:
	for item in spawner.all_bodies():
		var body := item as RigidBody3D
		body.apply_central_force(world_accel * body.mass)


# --- Catapult ----------------------------------------------------------------

func _catapult(spawner: Node, gear: Dictionary, delta: float) -> void:
	var id := spawner.get_instance_id()
	if _shots.has(id):
		_stroke(spawner, delta)
		return
	var on := 0
	for uid in gear["bars"]:
		var place: Array = spawner.part_place(uid)
		if place.is_empty():
			continue
		var local := _to_ship(place[0])
		var off := Vector2(local.x - CAT_START.x, local.z - CAT_START.z).length()
		if off < CAT_CATCH and local.y - DECK_Y < CAT_CATCH and local.y - DECK_Y > -2.0 \
				and _relative(spawner).length() < CAT_SLOW:
			on = uid
	if on != 0 and not _hooked.has(id):
		_hooked[id] = on
		_note("Launch bar on the catapult: press %s to launch" % _launch_key(spawner, on))
	elif on == 0 and _hooked.has(id):
		spawner._outputs.erase(_hooked[id])
		_hooked.erase(id)
	if on == 0:
		return
	spawner._outputs[on] = {"hooked": 1.0}
	var pressed := _launch_pressed(spawner, on)
	if pressed and not bool(_launch_was.get(id, false)):
		launch(spawner)
	_launch_was[id] = pressed


func _launch_key(spawner: Node, uid: int) -> String:
	return str((spawner.record_of(uid).get("props", {}) as Dictionary).get("key", "U")).strip_edges().to_upper()


func _launch_pressed(spawner: Node, uid: int) -> bool:
	var record: Dictionary = spawner.record_of(uid)
	if spawner.input_value(record.get("links", {}), "launch", 0.0) != 0.0:
		return true
	# The key only for the machine the player sits in.
	if int(spawner.get("occupied_seat")) == 0:
		return false
	if get_viewport() != null and get_viewport().gui_get_focus_owner() != null:
		return false
	var code := OS.find_keycode_from_string(_launch_key(spawner, uid))
	return code != KEY_NONE and Input.is_key_pressed(code)


## Fires the catapult for a machine hooked on it. Returns false if it isn't.
func launch(spawner: Node) -> bool:
	var id := spawner.get_instance_id()
	if not _hooked.has(id) or _shots.has(id):
		return false
	_shots[id] = {"time": 0.0, "bar": _hooked[id]}
	spawner._outputs.erase(_hooked[id])
	_hooked.erase(id)
	_note("Catapult fired")
	return true


func _stroke(spawner: Node, delta: float) -> void:
	var id := spawner.get_instance_id()
	var shot: Dictionary = _shots[id]
	shot["time"] = float(shot["time"]) + delta
	var along := -_relative(spawner).z   # CAT_DIR is -Z
	if along >= CAT_END_SPEED or float(shot["time"]) >= CAT_TIME:
		_shots.erase(id)
		_note("Off the catapult at %.0f m/s after %.1f s" % [along, float(shot["time"])])
		return
	_push(spawner, ship.global_transform.basis * CAT_DIR * CAT_ACCEL)


# --- Arresting wires ------------------------------------------------------------

func _wires(spawner: Node, gear: Dictionary, delta: float) -> void:
	var id := spawner.get_instance_id()
	if _traps.has(id):
		_hold(spawner, delta)
		return
	var angled := Basis(Vector3.UP, deg_to_rad(ANGLE))
	var aft := angled * Vector3(0.0, 0.0, 1.0)
	var side := angled * Vector3(1.0, 0.0, 0.0)
	for uid in gear["hooks"]:
		var key := "%d/%d" % [id, uid]
		var place: Array = spawner.part_place(uid)
		if place.is_empty():
			_along_was.erase(key)
			continue
		var local := _to_ship(place[0]) - ANGLED_CENTRE
		var along := local.dot(aft)
		var across := local.dot(side)
		var height := local.y
		var was := float(_along_was.get(key, INF))
		_along_was[key] = along
		if is_inf(was) or along >= was:
			continue   # not moving toward the bow
		var record: Dictionary = spawner.record_of(uid)
		var reach := float((record.get("props", {}) as Dictionary).get("reach", 4.0))
		var down: bool = spawner.input_value(record.get("links", {}), "down", 1.0) != 0.0
		for i in WIRES.size():
			var wire := float(WIRES[i])
			if not (was > wire and along <= wire):
				continue
			if absf(across) > ANGLED_WIDTH * 0.5:
				continue
			var speed := -_relative(spawner).dot(aft)
			if speed < TRAP_MIN:
				continue   # rolling slowly over it on the deck
			if not down or height > reach or height < -1.0:
				log_lines.append("missed wire %d (hook %.1f m up, %.0f m/s, %s)" % [i + 1, height, speed, "down" if down else "up"])
				continue
			_traps[id] = {"wire": i + 1, "hook": uid, "from": along, "push": 0.0, "speed_was": speed, "aft": aft}
			spawner._outputs[uid] = {"caught": 1.0}
			log_lines.append("caught wire %d at %.0f m/s" % [i + 1, speed])
			_note("Trapped: the %s wire at %.0f m/s" % [["first", "second", "third", "fourth"][i], speed])
			return


## A caught machine: the wire pays out and stops it in STOP_IN metres.
func _hold(spawner: Node, delta: float) -> void:
	var id := spawner.get_instance_id()
	var trap: Dictionary = _traps[id]
	var aft: Vector3 = trap["aft"]
	var uid := int(trap["hook"])
	var rel := _relative(spawner)
	var speed := -rel.dot(aft)   # toward the bow
	var flat := Vector3(rel.x, 0.0, rel.z)
	var place: Array = spawner.part_place(uid)
	var travelled := 0.0
	if not place.is_empty():
		travelled = float(trap["from"]) - (_to_ship(place[0]) - ANGLED_CENTRE).dot(aft)
	if place.is_empty() or flat.length() < 1.5 or travelled > STOP_IN * 1.6:
		_traps.erase(id)
		spawner._outputs.erase(uid)
		trap["stopped_in"] = travelled
		log_lines.append("stopped in %.0f m" % travelled)
		_note("Stopped in %.0f m: the wire lets go" % travelled)
		return
	var left := maxf(STOP_IN * 0.88 - travelled, 4.0)   # aimed short: the pull takes a moment to build
	var want := speed * speed / (2.0 * left)
	# Make up for thrust and anything else the plane does: push harder if it
	# isn't slowing as fast as asked.
	var slowing := (float(trap["speed_was"]) - speed) / maxf(delta, 1e-4)
	trap["push"] = clampf(float(trap["push"]) + (want - slowing) * delta * 4.0, 0.0, 40.0)
	trap["speed_was"] = speed
	var pull := flat.normalized() * -(want + float(trap["push"]))
	_push(spawner, ship.global_transform.basis * pull)


## What a wire did with a machine: {} if nothing yet; for tests.
func trapped(spawner: Node) -> Dictionary:
	return _traps.get(spawner.get_instance_id(), {})


func on_catapult(spawner: Node) -> bool:
	return _hooked.has(spawner.get_instance_id())


func launching(spawner: Node) -> bool:
	return _shots.has(spawner.get_instance_id())


func _note(text: String) -> void:
	FailureLog.note(text)


# --- Deck gear: wires, catapult track, lights, the meatball ----------------------

func _add_deck_gear() -> void:
	var angled := Basis(Vector3.UP, deg_to_rad(ANGLE))
	var aft := angled * Vector3(0.0, 0.0, 1.0)
	var side := angled * Vector3(1.0, 0.0, 0.0)
	# The wires and the catapult's slot, painted dark on the deck.
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.08, 0.08, 0.09)
	for wire in WIRES:
		var cable := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3(ANGLED_WIDTH, 0.25, 0.35)
		mesh.material = dark
		cable.mesh = mesh
		cable.transform = Transform3D(angled, ANGLED_CENTRE + aft * float(wire) + Vector3(0.0, 0.2, 0.0))
		cable.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ship.add_child(cable)
	var slot := MeshInstance3D.new()
	var slot_mesh := BoxMesh.new()
	slot_mesh.size = Vector3(0.8, 0.06, 110.0)
	slot_mesh.material = dark
	slot.mesh = slot_mesh
	slot.position = CAT_START + CAT_DIR * 55.0 + Vector3(0.0, 0.05, 0.0)
	ship.add_child(slot)
	# Lights: the angled deck's edges and centre line, the drop line down the
	# stern, and the catapult track. Shown at night (night_lights).
	var spots: Array = []
	var t := -ANGLED_HALF
	while t <= ANGLED_HALF:
		for s in [-1.0, 1.0]:
			spots.append([ANGLED_CENTRE + aft * t + side * (float(s) * ANGLED_WIDTH * 0.5) + Vector3(0.0, 0.3, 0.0), Color(1.0, 0.95, 0.8)])
		spots.append([ANGLED_CENTRE + aft * t + Vector3(0.0, 0.25, 0.0), Color(1.0, 1.0, 0.9)])
		t += 15.0
	for d in 8:
		spots.append([ANGLED_CENTRE + aft * (ANGLED_HALF + 4.0) + Vector3(0.0, -2.0 - d * 3.0, 0.0), Color(1.0, 0.15, 0.1)])
	for d in 12:
		spots.append([CAT_START + CAT_DIR * (d * 10.0) + Vector3(1.2, 0.25, 0.0), Color(0.3, 0.5, 1.0)])
		spots.append([CAT_START + CAT_DIR * (d * 10.0) + Vector3(-1.2, 0.25, 0.0), Color(0.3, 0.5, 1.0)])
	var bulb := BoxMesh.new()
	bulb.size = Vector3(2.0, 0.6, 2.0)   # the ship is three times life size
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.vertex_color_use_as_albedo = true
	bulb.material = look
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = true
	batch.mesh = bulb
	batch.instance_count = spots.size()
	for i in spots.size():
		batch.set_instance_transform(i, Transform3D(Basis.IDENTITY, spots[i][0]))
		batch.set_instance_color(i, spots[i][1])
	var lights := MultiMeshInstance3D.new()
	lights.name = "DeckLights"
	lights.multimesh = batch
	lights.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lights.visible = false
	lights.add_to_group("night_lights")
	ship.add_child(lights)
	_add_meatball(angled, aft, side)


## The IFLOLS on the port side, level with the third wire: a column of five
## cells (the ball shows in the middle one on the glide slope, the bottom one
## red when too low) between two rows of green datum lights. Lit day and night.
func _add_meatball(angled: Basis, aft: Vector3, side: Vector3) -> void:
	var at := ANGLED_CENTRE + aft * float(WIRES[2]) - side * (ANGLED_WIDTH * 0.5 + 30.0) + Vector3(0.0, 8.0, 0.0)
	var cell := BoxMesh.new()
	cell.size = Vector3(6.0, 2.4, 0.6)   # life size times about 2.5, as the ship is three times life size
	var look := ShaderMaterial.new()
	look.shader = MEATBALL_SHADER
	cell.material = look
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_custom_data = true
	batch.mesh = cell
	batch.instance_count = 5 + 8
	var band := 0.375
	var facing := Basis(Vector3.UP, deg_to_rad(ANGLE))   # faces aft, along the angled deck
	for i in 5:
		# i 0 is the top cell: lit when high.
		var centre_angle := GLIDE + (2 - i) * band * 2.0
		var edge := 1.0 if i == 0 or i == 4 else 0.0
		var red := 1.0 if i == 4 else 0.0
		batch.set_instance_transform(i, Transform3D(facing, at + Vector3(0.0, (2 - i) * 2.6, 0.0)))
		batch.set_instance_custom_data(i, Color(centre_angle, band, red, edge))
	for j in 8:
		var s := -1.0 if j < 4 else 1.0
		var out := 7.0 + (j % 4) * 6.4
		batch.set_instance_transform(5 + j, Transform3D(facing, at + side * (s * out)))
		batch.set_instance_custom_data(5 + j, Color(0.0, 0.0, 0.0, 0.0))
	var lens := MultiMeshInstance3D.new()
	lens.name = "Meatball"
	lens.multimesh = batch
	lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lens.visibility_range_end = 20000.0
	ship.add_child(lens)
