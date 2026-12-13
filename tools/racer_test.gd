extends SceneTree
## Flight tests for the Dart air racer (tools/make_racer.py):
##     godot --headless --path . -s tools/racer_test.gd -- <racer.json> <mode> [nofail]
## Modes:
##   ground   on the pad: the sticks, the air brake (bottom panels stay shut),
##            decoupled on and off, reverse.
##   takeoff  from the start of Wild Horse Island's runway: full throttle, rotate, climb.
##   air      at RACER_HEIGHT (400 m) and RACER_SPEED (150 m/s): pulls, rolls, yaw, brake.
##   top      full afterburner for RACER_TIME (60) s holding RACER_HEIGHT above the
##            highest ground on the map's diagonal: the top speed there. RACER_LOW=1
##            instead runs from the pad along the heading with the lowest ground.
##            (The diagonal run's later phases reach the volcano's cone, which the
##            height map doesn't know about.)
##   slow     level at 100 m/s for 30 s: the angle of attack it takes.
##   brake    level at 500 m/s (RACER_SPEED), then the air brake held: the time to 100 m/s.
##   turn     at RACER_SPEED, full afterburner and full stick back: the flight path's
##            turn rate and the g.
##   rates    roll and pitch rates, then decoupled flight: the nose swung round while
##            the jet slides along its path, and back.
##   race     RACER_RACE (rookie, islands, circuit, gauntlet, demon): the game's own race,
##            started as from the organiser's window, flown by an autopilot from the
##            runway through every ring; the result as the game gives it.
##            The race lines builds up with their -Z down the runway, and the
##            Dart's nose is its +Z, so by default the test spins it round about
##            the runway start onto the centreline first (what a seat-facing
##            spawn would do). RACER_TAXI=1 taxis round instead (it ends up on
##            the grass: the runway is narrower than its turning circle);
##            RACER_NO_TURN=1 takes off backwards as the game starts it.
## Environment: RACER_HEIGHT, RACER_SPEED, RACER_TIME, RACER_RACE, RACER_CRUISE (the
## autopilot's top speed in a race), RACER_FINE=1 (a line every tenth of a second).

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")
const Units = preload("res://scripts/units.gd")
const FailureLog = preload("res://scripts/failure_log.gd")
var seen_breaks := 0

const PITCH := "Left stick Y (up +)"
const ROLL := "Left stick X (right +)"
const RT := "RT / R2 trigger"
const LT := "LT / L2 trigger"
const BRAKE := "B / Circle"
const DC := "Left stick click (L3)"

var main: Node
var spawner: Node
var grid: Node
var races: Node
var frame := 0
var file := ""
var mode := "ground"
var no_fail := false
var names: Dictionary = {}
var uids: Dictionary = {}
var main_body: RigidBody3D
var clock := 0.0
var step := -1
var lost: Array = []
var hold_alt := 400.0         # map height the pilot holds
var cruise := 150.0           # m/s the pilot holds with the throttle
var stats := {}
var last_vel := Vector3.ZERO
var started := false


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	file = args[0]
	if args.size() > 1:
		mode = args[1]
	no_fail = args.has("nofail")
	names = JSON.parse_string(FileAccess.get_file_as_string(file + ".names.json"))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _env(key: String, fallback: float) -> float:
	var v := OS.get_environment(key)
	return float(v) if v != "" else fallback


func _out(name: String, key: String) -> float:
	return float(spawner.outputs_of(int(uids.get(name, 0))).get(key, 0.0))


func _map_uids() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
	var parts: Array = data["parts"]
	var width := int(data.get("pad_width_blocks", BuildGrid.OLD_WIDTH))
	var shift := (BuildGrid.SIZE.x - width) / 2 * 200 if width < BuildGrid.SIZE.x else 0
	var by_place := {}
	for uid in spawner._records:
		var record: Dictionary = spawner._records[uid]
		by_place["%s %s" % [record["type"], str(record["pos"])]] = uid
	for name in names:
		var entry: Dictionary = parts[int(names[name])]
		var p: Array = entry["pos"]
		var pos := Vector3i(roundi(float(p[0]) * 200.0) + shift, roundi(float(p[1]) * 200.0), roundi(float(p[2]) * 200.0))
		uids[name] = by_place.get("%s %s" % [entry["type"], str(pos)], 0)
	var missing := []
	for name in uids:
		if int(uids[name]) == 0:
			missing.append(name)
	if not missing.is_empty():
		print("RACER: names not found ", missing)


# --- Where the jet is and how it's flying -----------------------------------
func _nose() -> Vector3:
	return main_body.global_transform.basis.z


func _alt() -> float:
	return Origin.to_map(main_body.global_position).y


# On the ground: the side (+ left) of the way to a point on the runway
# centreline a little ahead, so the roll stick (nose wheel) can hold the line.
func _centre_side(nose_flat: Vector3, lead: float) -> float:
	if rwy.is_empty():
		return 0.0
	var a2: Vector2 = rwy["along"]
	var along := Vector3(a2.x, 0.0, a2.y)
	var st: Vector3 = rwy["start"]
	var here := Origin.to_map(main_body.global_position)
	var rel := Vector3(here.x - st.x, 0.0, here.z - st.z)
	var s := rel.dot(along)
	var target := st + along * (maxf(s, 0.0) + lead)
	var want := Vector3(target.x - here.x, 0.0, target.z - here.z).normalized()
	return nose_flat.cross(want).y


# Where the jet sits on the runway: x = metres along from the start, y =
# metres off the centreline.
func _rwy_pos() -> Vector2:
	if rwy.is_empty():
		return Vector2.ZERO
	var a2: Vector2 = rwy["along"]
	var st: Vector3 = rwy["start"]
	var here := Origin.to_map(main_body.global_position)
	var rel := Vector2(here.x - st.x, here.z - st.z)
	return Vector2(rel.dot(a2), rel.dot(Vector2(-a2.y, a2.x)))


func _agl() -> float:
	var here := Origin.to_map(main_body.global_position)
	return here.y - float(main.get_node("Terrain").height_at(here.x, here.z))


func _pitch() -> float:
	return rad_to_deg(asin(clampf(_nose().y, -1, 1)))


func _roll() -> float:
	var b := main_body.global_transform.basis
	return rad_to_deg(atan2(b.x.y, b.y.y))


func _aoa() -> float:
	var v := main_body.linear_velocity
	if v.length() < 5.0:
		return 0.0
	var b := main_body.global_transform.basis
	return rad_to_deg(atan2(-v.dot(b.y), v.dot(b.z)))


func _line() -> String:
	var v := main_body.linear_velocity
	var g := _out("accel", "acceleration")
	return ("dist %.0f gear %d | " % [_out("dist", "distance"), int(_out("g_ng_leg_up", "result"))]) + "%5.1fs v %6.1f climb %6.1f alt %6.0f agl %5.0f | pitch %6.1f roll %6.1f aoa %6.1f | g %5.1f | w %s | thr %.2f burn %.2f rev %.2f brk %.2f dc %d hyper %d | brakes %s %s flap %s/%s | push %.0fk vec %.0fk %.0fk" % [
		clock, v.length(), v.y, _alt(), _agl(), _pitch(), _roll(), _aoa(), g,
		str((main_body.global_transform.basis.inverse() * main_body.angular_velocity * 57.3).snapped(Vector3.ONE)),
		_out("g_throttle", "result"), _out("g_burn", "result"), _out("g_rev", "result"),
		_out("g_brake_share", "result"), int(_out("g_dc", "result")), int(_out("g_hyper", "result")),
		"%.0f" % _out("brake_top_L", "angle"), "%.0f" % _out("brake_bottom_L", "angle"),
		"%.0f" % _out("flap3_L_top", "angle"), "%.0f" % _out("flap3_L_bottom", "angle"),
		(_out("thrust_L", "thrust") + _out("burner_L", "thrust")) / 1000.0,
		_out("vert_L", "thrust") / 1000.0, _out("yaw_L", "thrust") / 1000.0]


# --- The test pilot -----------------------------------------------------------
## Stick commands that hold a height and wings level, or (bank set) a bank.
func _hold(held: Dictionary, alt: float, bank := 0.0) -> void:
	var climb := main_body.linear_velocity.y
	var want := clampf((alt - _alt()) * 0.15, -25.0, 25.0)
	if not held.has(PITCH):
		held[PITCH] = clampf((want - climb) * 0.03 + float(stats.get("trim", 0.0)), -1.0, 1.0)
	if not held.has(ROLL):
		held[ROLL] = clampf((bank - _roll()) * 0.02, -1.0, 1.0)


## Throttle (and afterburner past full) to hold a speed.
func _speed(held: Dictionary, v: float) -> void:
	var gap := v - main_body.linear_velocity.length()
	held[RT] = clampf(gap * 0.05 + 0.4, 0.0, 1.0)
	if gap > 10.0:
		held[RT] = 1.0
		held[LT] = clampf((gap - 10.0) * 0.05, 0.0, 1.0)


## Bank-and-pull toward a point. Across: a turn that lines the path up
## with the point over the time it takes to get there. Up and down: a climb
## rate that brings the height to the point's by then, never toward the
## ground. The jet banks its lift onto the sum (never past 90 degrees) and
## pulls as hard as that takes.
func _steer(held: Dictionary, target: Vector3, max_g := 15.0) -> void:
	var here := main_body.global_position
	var v := main_body.linear_velocity
	var speed := maxf(v.length(), 1.0)
	var to := target - here
	var vh := Vector3(v.x, 0.0, v.z)
	var dh := Vector3(to.x, 0.0, to.z)
	var dist := dh.length()
	var t := clampf(dist / speed, 0.6, 8.0)
	var angle := vh.signed_angle_to(dh, Vector3.UP) if vh.length() > 1.0 and dist > 1.0 else 0.0
	# No more than about 40 deg/s of turn, nor max_g.
	var a_cap := minf(max_g * 9.81, speed * 0.7)
	var a_h := clampf(speed * angle / t * 2.0, -a_cap, a_cap)
	var left := Vector3.UP.cross(vh.normalized()) if vh.length() > 1.0 else Vector3.ZERO
	# Only as far as the ring: what stands past it is the next leg's business.
	var agl := _clearance(vh, clampf(to.length() / speed - 0.3, 0.3, 3.0), Vector3(to.x, 0.0, to.z))
	var vy_want := clampf(to.y / t, -(0.5 if agl > 300.0 else 0.25) * speed, 0.35 * speed)
	if agl + vy_want * 2.0 < 70.0:
		vy_want = maxf(vy_want, (70.0 - agl) * 0.5)
	# Diving fast: the height a ~8 g pull-out takes, on top of the 2 s.
	var sink := maxf(-v.y, 0.0)
	if agl - sink * 2.0 - sink * sink / (2.0 * 8.0 * 9.81) < 70.0:
		vy_want = maxf(vy_want, 0.0)
	# Far too steep up (a zoom over a ridge while turning back): bend it
	# down hard too, rolled past the vertical, not at 3 g.
	var a_down := (12.0 if v.y - vy_want > 100.0 and agl > 300.0 else 3.0) * 9.81
	var a_v := clampf((vy_want - v.y) * 1.5 + 9.81, -a_down, a_cap)
	var need := left * a_h + Vector3.UP * a_v
	var vdir := v / speed
	need -= vdir * need.dot(vdir)
	var b := main_body.global_transform.basis
	var up := b.y
	var right := -b.x
	var bank_err := rad_to_deg(atan2(need.dot(right), need.dot(up)))
	# Going down a little: push the nose over rather than roll on to the
	# back and pull, which at 100 m up is how the ground gets met.
	var roll_now := _roll()
	var push_err := wrapf(bank_err + 180.0, -180.0, 180.0)
	if need.y < 0.0 and need.length() < 5.0 * 9.81 \
			and absf(wrapf(roll_now + push_err, -180.0, 180.0)) < absf(wrapf(roll_now + bank_err, -180.0, 180.0)):
		bank_err = push_err
	# Little to bend: hold the wings level rather than chase a tiny pull's
	# direction round the clock.
	if need.length() < 2.5:
		bank_err = -_roll()
	held[ROLL] = clampf(bank_err * 0.015, -0.6, 0.6)
	# The stick asks for a pitch rate (the flight controller holds it): the
	# rate that bends the path by the pull along the jet's up, over the most
	# the stick can ask at this speed (in hyper mode, as the afterburner sets).
	var pull := need.dot(up)
	var want_rate := rad_to_deg(pull / speed)
	var hyper := _out("g_hyper", "result") > 0.5
	var g_top := 17.0 if hyper else 11.0
	var rate_top := minf(g_top * 9.81 * 57.2958 / speed, 200.0 if hyper else 60.0)
	held[PITCH] = clampf(want_rate / rate_top, -0.5, 1.0)
	# About to meet the ground: wings level and pull.
	if agl + minf(v.y, 0.0) * 3.0 - sink * sink / (2.0 * 10.0 * 9.81) < 40.0:
		held[ROLL] = clampf(-_roll() * 0.03, -1.0, 1.0)
		held[PITCH] = 1.0 if absf(_roll()) < 85.0 else 0.0
	stats["g_need"] = need.length() / 9.81


## Height over the highest thing (ground, bridge, tower, building) under
## the next few seconds of flight along the present heading, not counting the
## jet itself. Things built on the map stick up well above the ground height.
func _clearance(vh: Vector3, ahead: float, toward := Vector3.ZERO) -> float:
	var here := main_body.global_position
	var top := -INF
	var space := main_body.get_world_3d().direct_space_state
	var skip: Array[RID] = []
	for body in spawner.all_bodies():
		skip.append((body as RigidBody3D).get_rid())
	var dir := vh.normalized() if vh.length() > 1.0 else Vector3.ZERO
	var side := Vector3.UP.cross(dir)
	var steps := 16
	for k in steps + 1:
		var d := dir * vh.length() * ahead * float(k) / float(steps)
		for s in [-12.0, 0.0, 12.0]:
			var p: Vector3 = here + d + side * float(s)
			var m := Origin.to_map(p)
			top = maxf(top, float(main.get_node("Terrain").height_at(m.x, m.z)))
	var raise := _sweep_raise(vh, ahead)
	# Also along the way it is turning to (the circuit's wizard tower sat
	# where the turn to ring 5 led, off the present heading).
	if toward.length() > 1.0 and vh.length() > 1.0:
		var ang := vh.angle_to(toward)
		if ang < 1.0:
			raise = maxf(raise, _sweep_raise(toward.normalized() * vh.length(), ahead))
		# Mid-turn the path curves between the two: sweep the arc's chords
		# too (rookie's second bridge tower stood on the inside of the turn).
		var axis := vh.cross(toward).normalized()
		if axis.length() > 0.5:
			for f in [0.25, 0.5]:
				var mid := vh.rotated(axis, minf(ang, 1.6) * f)
				raise = maxf(raise, _sweep_raise(mid, ahead * (1.0 - f * 0.8)))
	if raise > 0.0:
		# Climb about raise + 10 m: the floor keeps 70 m.
		top = maxf(top, Origin.to_map(here).y + raise - 60.0)
	stats["clear"] = Origin.to_map(here).y - top
	return Origin.to_map(here).y - top


## How far a 12 m ball must be raised to sweep `ahead` seconds along the
## present heading without meeting anything (bridges, towers, buildings).
func _sweep_raise(vh: Vector3, ahead: float) -> float:
	if vh.length() < 1.0:
		return 0.0
	var skip: Array[RID] = []
	for body in spawner.all_bodies():
		if is_instance_valid(body):
			skip.append((body as RigidBody3D).get_rid())
	var ball := SphereShape3D.new()
	ball.radius = 12.0
	var sweep := PhysicsShapeQueryParameters3D.new()
	sweep.shape = ball
	sweep.exclude = skip
	sweep.motion = vh * ahead
	var space := main_body.get_world_3d().direct_space_state
	var raise := 0.0
	while raise <= 400.0:
		sweep.transform = Transform3D(Basis.IDENTITY, main_body.global_position + Vector3.UP * raise)
		var free: PackedFloat32Array = space.cast_motion(sweep)
		if free.size() < 1 or free[0] >= 1.0:
			return raise
		raise += 15.0
	return raise


# --- Setting up ---------------------------------------------------------------
func _place_flying(height: float, speed: float, heading := Vector3.ZERO) -> void:
	var pivot := main_body.global_position
	var forward := main_body.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized()
	var start := Origin.to_map(pivot)
	var dir := forward
	if heading != Vector3.ZERO:
		dir = heading
	if mode == "top" and OS.get_environment("RACER_LOW") != "":
		# Low: from the pad, along whichever heading has the lowest ground
		# for 60 km, as low as that ground allows.
		var here2 := Vector2(start.x, start.z)
		var best := INF
		for k in 36:
			var d := Vector2(sin(k * TAU / 36.0), cos(k * TAU / 36.0))
			var top2 := -INF
			for m in 120:
				var p2 := here2 + d * (2000.0 + float(m) * 500.0)
				top2 = maxf(top2, float(main.get_node("Terrain").height_at(p2.x, p2.y)))
			if top2 < best:
				best = top2
				dir = Vector3(d.x, 0.0, d.y)
		print("RACER: lowest run from the pad: ground up to %.0f m (map)" % best)
		hold_alt = maxf(best + 120.0, height)
	elif mode == "top":
		# From the south-west corner toward the north-east, the longest run.
		var low := Vector2(MapInfo.EDGE.x, MapInfo.EDGE.y) + Vector2(3000.0, 3000.0)
		var high := Vector2(MapInfo.EDGE.z, MapInfo.EDGE.w) - Vector2(3000.0, 3000.0)
		start = Vector3(low.x, 0.0, low.y)
		dir = Vector3(high.x - low.x, 0.0, high.y - low.y).normalized()
		var top := 0.0
		for k in 200:
			var p := low + Vector2(dir.x, dir.z) * float(k) * 1000.0
			top = maxf(top, float(main.get_node("Terrain").height_at(p.x, p.y)))
		print("RACER: highest ground on the run %.0f m (map)" % top)
		hold_alt = maxf(top + 200.0, height)
	else:
		hold_alt = start.y + height
	var target := Origin.to_world(Vector3(start.x, hold_alt, start.z))
	var turn := Basis(Vector3.UP, forward.signed_angle_to(dir, Vector3.UP))
	spawner.teleport(Transform3D(turn, target) * Transform3D(Basis.IDENTITY, -pivot))
	for body in spawner.all_bodies():
		(body as RigidBody3D).linear_velocity = dir * speed
		(body as RigidBody3D).angular_velocity = Vector3.ZERO
	print("RACER: placed at map height %.0f, %.0f m/s" % [hold_alt, speed])


func _to_runway() -> void:
	var terrain: Node = main.get_node("Terrain")
	var runway: Dictionary = terrain.world["runways"][0]
	var centre: Array = runway["centre"]
	var heading := deg_to_rad(float(runway["heading"]))
	var along := Vector2(sin(heading), -cos(heading))
	var start := Vector2(float(centre[0]), float(centre[1])) - along * (float(runway["length"]) * 0.5 - 60.0)
	var ground := float(terrain.height_at(start.x, start.y))
	var low := INF
	for body in spawner.all_bodies():
		low = minf(low, (body as RigidBody3D).global_position.y)
	var pivot: Vector3 = main_body.global_position
	var nose: Vector3 = main_body.global_transform.basis.z
	var turn := Basis(Vector3.UP, atan2(along.x, along.y) - atan2(nose.x, nose.z))
	var target := Origin.to_world(Vector3(start.x, 0.0, start.y))
	target.y = pivot.y + (ground - Origin.to_map(Vector3(0, low, 0)).y) + 0.6
	spawner.teleport(Transform3D(turn, target) * Transform3D(Basis.IDENTITY, -pivot))
	print("RACER: on the runway, %.0f m long" % float(runway["length"]))


func _on_destroyed(uid: int, type: String, _at: Vector3, _props: Dictionary) -> void:
	lost.append(type)
	if lost.size() == 1:
		var space := main_body.get_world_3d().direct_space_state
		var probe := PhysicsShapeQueryParameters3D.new()
		var ball := SphereShape3D.new()
		ball.radius = 25.0
		probe.shape = ball
		probe.transform = Transform3D(Basis.IDENTITY, _at)
		probe.collide_with_areas = true
		for hit in space.intersect_shape(probe, 64):
			var thing: Object = hit["collider"]
			if thing is Node and not spawner.is_ancestor_of(thing):
				print("RACER:   near the break: %s (%s) at %s" % [(thing as Node).get_path(), thing.get_class(), str((thing as Node3D).global_position) if thing is Node3D else "?"])
		print("RACER:   break at map %s" % str(Origin.to_map(_at)))
	if lost.size() <= 10:
		print("RACER:   lost a %s (uid %d) at %.1fs %s" % [type, uid, clock, str(_props).left(200)])


func _report_bodies() -> void:
	var bodies: Array = spawner.all_bodies()
	print("RACER: %d bodies" % bodies.size())
	for body in bodies:
		if body == main_body:
			continue
		var kinds := {}
		for piece in spawner._body_pieces.get(body, []):
			var type: String = spawner.record_of(spawner._uid_of(piece))["type"]
			kinds[type] = int(kinds.get(type, 0)) + 1
		print("RACER:   %7.1f kg %s" % [(body as RigidBody3D).mass, str(kinds)])


func _process(delta: float) -> bool:
	frame += 1
	var log_node = FailureLog.instance
	if log_node != null:
		var entries: Array = log_node._entries
		while seen_breaks < entries.size():
			print("RACER: [failure log %.1fs] %s" % [clock, entries[seen_breaks]["text"]])
			seen_breaks += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
		races = main.get_node("Races")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		if no_fail:
			load("res://scripts/stress.gd").failure = false
		var weather: Node = main.get_node("Weather")
		weather.wind_override = 0.0
		weather.gust = 0.0
		if mode == "race":
			return _start_race()
		var save_name := "_racer_test"
		DirAccess.copy_absolute(file, SaveManager.path_for(save_name))
		print("RACER: loaded ", SaveManager.load_build(grid, save_name))
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		var lift: Array = grid.center_of_lift()
		print("RACER: centre of lift ", lift)
		main.get_node("BuildController").toggle_spawn()
		_after_spawn()
		print("RACER: seated ", main.get_node("BuildController").sit_in(spawner))
	if frame <= 12:
		if frame == 12 and mode != "race":
			_setup_mode()
		return false
	if mode == "race":
		return _race_tick(delta)
	if not is_instance_valid(main_body):
		print("RACER: the main body is gone")
		return true
	return _run(delta)


func _after_spawn() -> void:
	main_body = spawner.heaviest_body()
	_map_uids()
	spawner.part_destroyed.connect(_on_destroyed)
	main.get_node("Player").damage_enabled = false
	var origin: Vector3 = spawner.body_origin_in_grid(main_body) / 0.25
	print("RACER: main body %.0f kg, centre of mass (cells, grid) %s, inertia %s, %d bodies" % [main_body.mass,
			str(origin.snapped(Vector3.ONE * 0.01)), str(main_body.inertia.snapped(Vector3.ONE * 100.0)),
			spawner.all_bodies().size()])


func _setup_mode() -> void:
	match mode:
		"takeoff":
			_to_runway()
		"air", "rates", "turn":
			_place_flying(_env("RACER_HEIGHT", 400.0), _env("RACER_SPEED", 150.0))
		"slow":
			_place_flying(_env("RACER_HEIGHT", 400.0), 110.0)
		"brake":
			_place_flying(_env("RACER_HEIGHT", 400.0), _env("RACER_SPEED", 500.0) + 15.0)
		"top":
			_place_flying(_env("RACER_HEIGHT", 300.0), _env("RACER_SPEED", 300.0))
	cruise = main_body.linear_velocity.length()
	last_vel = main_body.linear_velocity


# Each phase: [seconds, controls held, label, what the pilot does]
func _script() -> Array:
	match mode:
		"ground":
			return [[1.5, {}, "idle", ""], [1.0, {PITCH: 1.0}, "stick back", ""], [1.0, {ROLL: 1.0}, "stick right", ""],
				[1.5, {BRAKE: 1.0}, "air brake on the ground (bottom panels shut)", ""],
				[0.3, {DC: 1.0}, "L3: decoupled on", ""], [1.0, {}, "-", ""], [0.3, {DC: 1.0}, "L3: decoupled off", ""],
				[1.0, {"RB / R1": 1.0}, "reverse", ""], [1.0, {RT: 0.5}, "half throttle", ""],
				[1.5, {RT: 0.5, BRAKE: 1.0}, "brake: throttle to idle", ""], [1.0, {}, "done", ""]]
		"takeoff":
			return [[2.0, {}, "idle", ""], [8.0, {RT: 1.0}, "full throttle roll", "rotate"],
				[10.0, {RT: 1.0}, "climb out", "climb"], [1.0, {RT: 0.5}, "done", "level"]]
		"air":
			return [[3.0, {}, "level", "level"], [1.0, {PITCH: 1.0}, "pull", "speed"], [3.0, {}, "let go", "level"],
				[1.0, {PITCH: -1.0}, "push", "speed"], [3.0, {}, "let go", "level"],
				[1.0, {ROLL: 1.0}, "roll right", "speed"], [3.0, {}, "let go", "level"],
				[1.5, {"D-pad right": 1.0}, "yaw right", "speed"], [3.0, {}, "let go", "level"],
				[2.0, {BRAKE: 1.0}, "air brake", "hold"], [3.0, {}, "let go", "level"], [1.0, {}, "done", "level"]]
		"top":
			return [[_env("RACER_TIME", 60.0), {RT: 1.0, LT: 1.0}, "full afterburner", "hold"],
				[3.0, {RT: 1.0, LT: 1.0, ROLL: 1.0}, "full roll at speed", "pitch"],
				[2.0, {RT: 1.0, LT: 1.0}, "let go", "hold"],
				[2.0, {RT: 1.0, LT: 1.0, PITCH: 0.5}, "pull at speed", ""],
				[4.0, {RT: 1.0, LT: 1.0}, "let go", "hold"],
				[8.0, {BRAKE: 1.0}, "air brake at top speed", "hold"], [1.0, {}, "done", "level"]]
		"slow":
			return [[8.0, {}, "slowing to 100 m/s, level", "slow"], [30.0, {}, "level at 100 m/s", "slow"],
				[1.0, {}, "done", "slow"]]
		"brake":
			return [[3.0, {}, "level at speed", "level"], [10.0, {BRAKE: 1.0}, "air brake held", "hold"],
				[1.0, {}, "done", "level"]]
		"turn":
			return [[2.0, {RT: 1.0, LT: 1.0}, "full afterburner", "level"],
				[float(_env("RACER_TIME", 8.0)), {PITCH: 1.0, "LB / L1": _env("RACER_HYPER", 0.0)}, "full stick back: loop, speed held", "turnspeed"],
				[4.0, {RT: 1.0}, "let go", "level"], [1.0, {}, "done", "level"]]
		"rates":
			return [[2.0, {}, "level", "level"], [2.0, {ROLL: 1.0}, "full roll right", "speed"],
				[4.0, {}, "let go", "level"], [0.3, {DC: 1.0}, "L3: decoupled on", "level"],
				[1.0, {}, "decoupled, hands off", "speed"],
				[1.2, {PITCH: 1.0}, "decoupled: nose up and over", "speed"],
				[1.5, {}, "hands off: nose holds, sliding", "speed"],
				[1.2, {PITCH: -1.0}, "back", "speed"], [1.0, {}, "hands off", "speed"],
				[1.0, {"D-pad right": 1.0}, "decoupled: yaw round", "speed"], [1.5, {}, "hands off", "speed"],
				[1.0, {"D-pad left": 1.0}, "back", "speed"],
				[0.3, {DC: 1.0}, "L3: decoupled off", "level"], [5.0, {}, "normal, let go", "level"],
				[1.0, {}, "done", "level"]]
	return []


func _run(delta: float) -> bool:
	var script := _script()
	if step == -1 or clock >= float(script[step][0]):
		_phase_end()
		step += 1
		clock = 0.0
		if step >= script.size():
			_report_bodies()
			print("RACER: parts lost %d %s" % [lost.size(), str(lost.slice(0, 20))])
			return true
		print("RACER: --- ", script[step][2])
		stats["phase_start_v"] = main_body.linear_velocity
		stats["phase_start_nose"] = _nose()
		stats["phase_start_alt"] = _alt()
		stats["peak_g"] = 0.0
		stats["peak_turn"] = 0.0
		stats["peak_w"] = Vector3.ZERO
	var held: Dictionary = (script[step][1] as Dictionary).duplicate()
	var pilot: String = script[step][3]
	var flying := mode != "ground"
	if mode == "takeoff":
		if pilot == "rotate":
			var v := main_body.linear_velocity.length()
			held[PITCH] = 0.8 if v > 75.0 else 0.0
		elif pilot == "climb":
			held[PITCH] = clampf((15.0 - _pitch()) * 0.05, -1.0, 1.0)
			held[ROLL] = clampf(-_roll() * 0.02, -1.0, 1.0)
		elif pilot == "level":
			_hold(held, _alt())
		flying = false
	if flying:
		match pilot:
			"level":
				_speed(held, cruise)
				_hold(held, hold_alt)
			"hold":
				_hold(held, hold_alt)
			"speed":
				if not held.has(RT):
					_speed(held, cruise)
			"wings":
				if not held.has(ROLL):
					held[ROLL] = clampf(-_roll() * 0.02, -1.0, 1.0) if absf(_pitch()) < 60.0 else 0.0
			"pitch":
				var b := {}
				_hold(b, hold_alt)
			"turnspeed":
				_speed(held, cruise)
				if main_body.linear_velocity.length() > cruise + 8.0:
					held[BRAKE] = 1.0
				held[ROLL] = clampf(-_roll() * 0.02, -1.0, 1.0) if absf(_pitch()) < 60.0 and absf(_roll()) < 90.0 else 0.0
			"slow":
				_speed(held, 100.0)
				_hold(held, hold_alt)
	Gamepad.fake = held
	clock += delta
	_watch(delta)
	var every := 0.1 if OS.get_environment("RACER_FINE") != "" else 0.5
	if fmod(clock, every) < delta:
		print("RACER: ", _line())
	return false


## Each tick: the g, the flight path's turn rate, and per-mode marks.
func _watch(delta: float) -> void:
	var v := main_body.linear_velocity
	var g := _out("accel", "acceleration")
	stats["peak_g"] = maxf(float(stats.get("peak_g", 0.0)), g)
	if last_vel.length() > 5.0 and v.length() > 5.0:
		var rate := rad_to_deg(last_vel.angle_to(v)) / delta
		# Smoothed over about a fifth of a second.
		var smooth := lerpf(float(stats.get("turn_s", rate)), rate, 0.02)
		stats["turn_s"] = smooth
		stats["peak_turn"] = maxf(float(stats.get("peak_turn", 0.0)), smooth)
	var w := (main_body.global_transform.basis.inverse() * main_body.angular_velocity) * 57.2958
	var pw: Vector3 = stats.get("peak_w", Vector3.ZERO)
	stats["peak_w"] = Vector3(maxf(pw.x, absf(w.x)), maxf(pw.y, absf(w.y)), maxf(pw.z, absf(w.z)))
	last_vel = v
	var speed := v.length()
	stats["top"] = maxf(float(stats.get("top", 0.0)), speed)
	if mode == "top" and speed >= 1000.0 and not stats.has("t1000"):
		stats["t1000"] = [clock, _alt(), _agl()]
		print("RACER: *** 1000 m/s at %.1f s, map height %.0f m (%.0f m above the ground)" % [clock, _alt(), _agl()])
	if mode == "brake" and step == 1:
		if not stats.has("b_start"):
			stats["b_start"] = speed
		if speed <= 100.0 and not stats.has("b100"):
			stats["b100"] = clock
			print("RACER: *** 100 m/s after %.2f s braking from %.0f m/s; height change %.0f m, peak %.1f g" % [
					clock, float(stats["b_start"]), _alt() - float(stats["phase_start_alt"]), float(stats["peak_g"])])


func _phase_end() -> void:
	if step < 0:
		return
	var v0: Vector3 = stats.get("phase_start_v", Vector3.ZERO)
	var v := main_body.linear_velocity
	var path_turn := rad_to_deg(v0.angle_to(v)) if v0.length() > 1.0 and v.length() > 1.0 else 0.0
	var nose_turn := rad_to_deg((stats.get("phase_start_nose", _nose()) as Vector3).angle_to(_nose()))
	print("RACER: ... phase over: path turned %.0f deg (%.1f deg/s), nose turned %.0f deg, peak smoothed path rate %.1f deg/s, peak g %.1f, peak body rates (pitch, yaw, roll) %s deg/s, speed %.0f, nose to path %.0f deg, top so far %.0f" % [
			path_turn, path_turn / maxf(clock, 0.01), nose_turn, float(stats.get("peak_turn", 0.0)),
			float(stats.get("peak_g", 0.0)), str((stats.get("peak_w", Vector3.ZERO) as Vector3).snapped(Vector3.ONE)),
			v.length(), rad_to_deg(_nose().angle_to(v)) if v.length() > 1.0 else 0.0, float(stats.get("top", 0.0))])


# --- A race -------------------------------------------------------------------
var race_ready := false


func _start_race() -> bool:
	var race_id := OS.get_environment("RACER_RACE")
	if race_id == "":
		race_id = "rookie"
	var race_row: Array = []
	for row in races.AIR_RACES:
		if str(row[0]) == race_id:
			race_row = row
	var host: Dictionary = {}
	for item in races._hosts:
		for row in item["air"]:
			if str((row as Array)[0]) == race_id:
				host = item
	if host.is_empty():
		print("RACER: no host for ", race_id)
		return true
	DirAccess.copy_absolute(file, SaveManager.path_for("_racer_race"))
	races._open_window(host)
	for index in races._vehicle_pick.item_count:
		if races._vehicle_pick.get_item_text(index) == "_racer_race":
			races._vehicle_pick.select(index)
	races._start_race(race_row, host, true)
	rwy = races._airports.get(str(host["airport"]), {})
	if races._race.is_empty():
		print("RACER: the race didn't start")
		return true
	spawner = races._race["vehicle"]
	_after_spawn()
	cruise = _env("RACER_CRUISE", 900.0)
	print("RACER: race %s on, %d rings, ring radius %.0f m, rivals %s" % [race_id, (races._race["rings"] as Array).size(),
			float(races._race["radius"]), str((races._race["racers"] as Array).map(func(r): return [r["name"], int(r["top"])]))])
	race_ready = true
	if OS.get_environment("RACER_PROBE") != "":
		var rings0: Array = races._race["rings"]
		for k in rings0.size():
			var rk: Vector3 = rings0[k]
			print("RACER: ring %d at %s, ground %.0f" % [k, str(rk), float(main.get_node("Terrain").height_at(rk.x, rk.z))])
		var space := main_body.get_world_3d().direct_space_state
		var fwd := main_body.global_transform.basis.z
		fwd.y = 0.0
		fwd = fwd.normalized()
		var line := "RACER: probe ground ahead (m: height, ray top):"
		for k in range(0, 801, 25):
			var q := main_body.global_position + fwd * float(k)
			var mq := Origin.to_map(q)
			var ray0 := PhysicsRayQueryParameters3D.create(q + Vector3(0, 200, 0), q - Vector3(0, 200, 0))
			var skip0: Array[RID] = []
			for body in spawner.all_bodies():
				skip0.append((body as RigidBody3D).get_rid())
			ray0.exclude = skip0
			var h0 := space.intersect_ray(ray0)
			line += " %d:%.1f/%s" % [k, float(main.get_node("Terrain").height_at(mq.x, mq.z)), ("%.1f" % Origin.to_map(h0["position"]).y) if not h0.is_empty() else "-"]
		print(line)
		print("RACER: probe airport ", str(races._airports.get(str(host["airport"]), {})))
		print("RACER: probe nose (+Z) ", str(main_body.global_transform.basis.z), " vehicle forward (-Z) ", str(-main_body.global_transform.basis.z))
		var c: Vector3 = rings0[0]
		for dx in range(-300, 301, 10):
			for dz in range(-300, 301, 10):
				var p := Origin.to_world(Vector3(c.x + dx, 600.0, c.z + dz))
				var ray := PhysicsRayQueryParameters3D.create(p, p - Vector3(0, 900, 0))
				var hit := space.intersect_ray(ray)
				if not hit.is_empty():
					var m := Origin.to_map(hit["position"])
					if m.y > 60.0:
						print("RACER: probe %s top %.0f %s" % [str(Vector2(m.x, m.z)), m.y, str(hit["collider"])])
	return false


var race_seen := {}
var turn_dir := Vector3.ZERO
var turned := false
var lined_clock := 0.0
var pass_takeoff := false
var rwy: Dictionary = {}


func _race_tick(delta: float) -> bool:
	if not races._race.is_empty():
		var along: PackedFloat32Array = races._race["along"]
		race_seen = {"clock": float(races._race["clock"]), "total": along[along.size() - 1],
				"racers": (races._race["racers"] as Array).map(func(r): return [r["name"], float(r["at"]), float(r["finish"]), float(r["speed"])]),
				"next": int(races._race["next"]), "rings": (races._race["rings"] as Array).size()}
	if OS.get_environment("RACER_CONTACTS") != "" and not races._race.is_empty() and float(races._race["clock"]) > 0.0:
		var own := {}
		for body in spawner.all_bodies():
			if is_instance_valid(body):
				own[(body as Object).get_instance_id()] = true
		for body in spawner.all_bodies():
			if not is_instance_valid(body):
				continue
			var st := PhysicsServer3D.body_get_direct_state((body as RigidBody3D).get_rid())
			if st == null:
				continue
			for i in st.get_contact_count():
				if not own.has(st.get_contact_collider_id(i)):
					var kinds := {}
					for piece in spawner._body_pieces.get(body, []):
						kinds[spawner.record_of(spawner._uid_of(piece))["type"]] = true
					print("RACER:   contact %.2fs body %s with %s at map %s" % [float(races._race["clock"]), str(kinds.keys().slice(0, 4)),
							str(st.get_contact_collider_object(i)), str(Origin.to_map(st.get_contact_collider_position(i)))])
	if races._race.is_empty():
		print("RACER: race over at %.1f s" % clock)
		if not race_seen.is_empty():
			var mine: float = race_seen["clock"]
			var total: float = race_seen["total"]
			var ahead := 0
			print("RACER: RESULT %s: through %d of %d rings, race clock %.1f s, course %.0f m" % [OS.get_environment("RACER_RACE"), race_seen["next"], race_seen["rings"], mine, total])
			for item in race_seen["racers"]:
				var r: Array = item
				var est: float = r[2] if float(r[2]) > 0.0 else mine + (total - float(r[1])) / maxf(float(r[3]), 1.0)
				if float(r[2]) > 0.0 and float(r[2]) < mine:
					ahead += 1
				print("RACER: RESULT   rival %s %s %.1f s" % [r[0], "finished" if float(r[2]) > 0.0 else "would finish about", est])
			print("RACER: RESULT place %d" % (ahead + 1))
		_report_bodies()
		print("RACER: parts lost %d %s" % [lost.size(), str(lost.slice(0, 20))])
		return true
	if not is_instance_valid(main_body):
		print("RACER: the main body is gone")
		return true
	var race_clock: float = races._race["clock"]
	var held := {}
	var rings: Array = races._race["rings"]
	var next: int = races._race["next"]
	if race_clock > 0.0:
		clock += delta
		var speed := main_body.linear_velocity.length()
		if turn_dir == Vector3.ZERO:
			# The race lines every build up with its -Z down the runway; this
			# jet's nose is its +Z, so it starts facing back off the runway's
			# near end. Like a pilot would, turn round on the runway first.
			var n0 := main_body.global_transform.basis.z
			turn_dir = Vector3(-n0.x, 0.0, -n0.z).normalized()
			if OS.get_environment("RACER_NO_TURN") != "":
				turn_dir = Vector3(n0.x, 0.0, n0.z).normalized()
			elif OS.get_environment("RACER_TAXI") == "":
				# Default: spin the whole jet 180 deg about the runway start,
				# as a spawn that faced the seat's way would have placed it.
				var pivot := Origin.to_world(rwy["start"] as Vector3)
				var flip := Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO)
				var move := Transform3D(Basis.IDENTITY, pivot) * flip * Transform3D(Basis.IDENTITY, -pivot)
				for b in spawner.all_bodies():
					var rb := b as RigidBody3D
					rb.global_transform = move * rb.global_transform
					rb.linear_velocity = Vector3.ZERO
					rb.angular_velocity = Vector3.ZERO
				# ...and onto the centreline (it spawns 12 m to one side).
				var a2: Vector2 = rwy["along"]
				var shift := -Vector3(-a2.y, 0.0, a2.x) * _rwy_pos().y + Vector3.UP * 0.2
				for b in spawner.all_bodies():
					(b as RigidBody3D).global_position += shift
				turned = true
				lined_clock = race_clock
				var rp0 := _rwy_pos()
				print("RACER: turned the jet round on the runway (test stand-in for a seat-facing spawn): %.0f m along, %.1f m off the line" % [rp0.x, rp0.y])
		var nose_flat := main_body.global_transform.basis.z
		nose_flat.y = 0.0
		nose_flat = nose_flat.normalized()
		var rp := _rwy_pos()
		if not turned and nose_flat.dot(turn_dir) > 0.995 and absf(rp.y) < 5.0:
			turned = true
			print("RACER: lined up down the runway at %.1f s (%.0f m along, %.1f m off the line)" % [race_clock, rp.x, rp.y])
		if not turned and next == 0:
			var side := nose_flat.cross(turn_dir).y
			# Once round, taxi back onto the centreline before the roll.
			if nose_flat.dot(turn_dir) > 0.7:
				side = _centre_side(nose_flat, 25.0)
			var want_v := 14.0
			held[RT] = clampf((want_v - speed) * 0.08, 0.0, 0.3)
			if speed > want_v + 4.0:
				held[BRAKE] = 1.0
			# Steer the nose wheel the short way round (left if already square),
			# with the rudder pedals' yaw thrusters helping.
			if nose_flat.dot(turn_dir) > 0.7:
				held[ROLL] = clampf(-side * 4.0, -1.0, 1.0)
				if absf(side) > 0.1:
					held["D-pad left" if side > 0.0 else "D-pad right"] = 1.0
			else:
				held[ROLL] = -1.0 if side >= -0.05 else 1.0
				held["D-pad left" if side >= -0.05 else "D-pad right"] = 1.0
			lined_clock = race_clock
			if int(race_clock * 2.0) != int((race_clock - delta) * 2.0):
				print("RACER:   taxi %.1fs along %.1f off %.1f nose.dir %.3f side %.2f roll %.2f" % [race_clock, rp.x, rp.y, nose_flat.dot(turn_dir), side, float(held[ROLL])])
		elif next == 0 and (_agl() < 8.0 and speed < 90.0 or _agl() < 60.0 and race_clock - lined_clock < 12.0):
			pass_takeoff = true
		if pass_takeoff:
			pass_takeoff = false
			# The takeoff roll.
			held[RT] = 1.0
			# Dry thrust on the roll (about 3 g is plenty), afterburner once
			# off: with it the roll lasts 2.5 s and the wheels see 180 m/s.
			held[LT] = 1.0 if _agl() > 5.0 else 0.0
			# Rising ground or a bank ahead (the race starts every jet facing
			# away down the runway: see the notes): climb more steeply.
			var vt := main_body.linear_velocity
			vt.y = 0.0
			var bank_ahead := _sweep_raise(vt, 2.0) if speed > 60.0 else 0.0
			var climb_to := 12.0 + minf(bank_ahead, 30.0) * 0.5
			# The stick asks a pitch rate; with the afterburner lit (hyper
			# mode) slow, full stick is 200 deg/s, so ask only the rate the
			# attitude error needs.
			var want_rate := clampf((climb_to - _pitch()) * 2.0, -15.0, 30.0)
			var hyper_t := _out("g_hyper", "result") > 0.5
			var top_t := minf((17.0 if hyper_t else 11.0) * 9.81 * 57.2958 / maxf(speed, 1.0), 200.0 if hyper_t else 60.0)
			if hyper_t and speed < 180.0:
				top_t = maxf(top_t, 200.0 * clampf((180.0 - speed) / 40.0, 0.0, 1.0))
			held[PITCH] = clampf(want_rate / top_t, -0.3, 0.8) if speed > 60.0 else 0.0
			stats["past"] = bank_ahead
			held[ROLL] = clampf(-_roll() * 0.02, -1.0, 1.0)
			if _agl() < 3.0:
				# Hold the runway centreline with the nose wheel.
				var cs := _centre_side(nose_flat, 40.0 + speed * 1.5)
				var lim := 0.6 if speed < 40.0 else 0.15
				held[ROLL] = clampf(-cs * 4.0, -lim, lim) + clampf(-_roll() * 0.02, -0.3, 0.3)
				if speed < 50.0 and absf(cs) > 0.05:
					held["D-pad left" if cs > 0.0 else "D-pad right"] = 1.0
		elif (turned or next > 0) and next < rings.size():
			stats.erase("tower")
			var ring := Origin.to_world(rings[next] as Vector3)
			# Aim a little past the ring toward the next one, so the turn
			# after it starts early, and never low.
			var aim := ring
			# Something standing just past the ring at its height (Wild
			# Horse Island's bridge tower stands right behind ring 1): go
			# through the ring's top half instead of its middle.
			var vnow := main_body.linear_velocity
			var vflat := Vector3(vnow.x, 0.0, vnow.z)
			var past := _sweep_raise(vflat, clampf(ring.distance_to(main_body.global_position) / maxf(vflat.length(), 1.0) + 1.2, 0.3, 3.0))
			if past > 0.0:
				aim += Vector3.UP * minf(past + 12.0, float(races._race["radius"]) * 0.75)
			stats["past"] = past
			_steer(held, aim)
			# Speed: as fast as the turn to the ring after next allows.
			var limit := cruise
			if next + 1 < rings.size():
				var a := Origin.to_map(main_body.global_position)
				var r1: Vector3 = rings[next]
				var r2: Vector3 = rings[next + 1]
				var turn := (r1 - a).angle_to(r2 - r1)
				var leg := r1.distance_to(r2)
				# Turning `turn` radians within about half the next leg at 12 g.
				if turn > 0.05:
					limit = minf(limit, sqrt(12.0 * 9.81 * leg * 0.6 / turn))
			# The last ring sits low by the runway, past the ridges: come down
			# to it at about 350 m/s rather than overfly it at 900 and circle.
			if next + 1 == rings.size():
				var d_last := (rings[next] as Vector3).distance_to(Origin.to_map(main_body.global_position))
				limit = minf(limit, sqrt(350.0 * 350.0 + 2.0 * 60.0 * d_last))
			# Reach: the circle that leaves along the present path and goes
			# through the ring has radius d / (2 sin angle). Slow enough that
			# a 12 g turn fits inside it, or the jet circles the ring forever.
			var to_ring: Vector3 = (rings[next] as Vector3) - Origin.to_map(main_body.global_position)
			var off := main_body.linear_velocity.angle_to(to_ring)
			var reach := cruise
			if off > 0.15:
				reach = sqrt(12.0 * 9.81 * to_ring.length() / (2.0 * sin(minf(off, PI * 0.5))))
				reach = maxf(reach, 110.0)
			# Something standing close past the ring, straight on from the
			# way in (the bridge tower 95 m past rookie ring 1): the turn to
			# the next ring has to be done before it, so come in slower.
			if next + 1 < rings.size():
				# The way in: from here to the ring (the velocity swings about
				# in the turns on the way, the line to the ring much less).
				var vin := ring - main_body.global_position
				vin.y = 0.0
				if vin.length() < 150.0:
					vin = main_body.linear_velocity
					vin.y = 0.0
				if vin.length() > 1.0:
					var ball := SphereShape3D.new()
					ball.radius = 12.0
					var sweep := PhysicsShapeQueryParameters3D.new()
					sweep.shape = ball
					var skip: Array[RID] = []
					for body in spawner.all_bodies():
						if is_instance_valid(body):
							skip.append((body as RigidBody3D).get_rid())
					sweep.exclude = skip
					sweep.transform = Transform3D(Basis.IDENTITY, ring)
					sweep.motion = vin.normalized() * 500.0
					var free: PackedFloat32Array = main_body.get_world_3d().direct_space_state.cast_motion(sweep)
					if free.size() > 0 and free[0] < 1.0:
						var d_hit := 500.0 * free[0]
						var out: Vector3 = (rings[next + 1] as Vector3) - (rings[next] as Vector3)
						out.y = 0.0
						var bend := vin.angle_to(out) + 0.3
						var tight := sqrt(12.0 * 9.81 * maxf(d_hit - 20.0, 20.0) / bend)
						limit = minf(limit, maxf(tight, 110.0))
						stats["tower"] = d_hit
			stats["limit"] = minf(limit, reach)
			if speed > reach + 20.0:
				held[BRAKE] = 1.0
			elif speed > limit + (15.0 if stats.has("tower") else 40.0) and (rings[next] as Vector3).distance_to(Origin.to_map(main_body.global_position)) < speed * 4.0:
				held[BRAKE] = 1.0
			else:
				held[RT] = 1.0
				held[LT] = clampf((minf(limit, reach) - speed) * 0.05, 0.0, 1.0)
	# The stick inputs have a 0.1 dead zone and a 1.6 curve: undo them, so
	# the autopilot's small corrections aren't lost in the dead zone.
	for axis in [PITCH, ROLL]:
		if held.has(axis) and absf(float(held[axis])) > 0.001:
			var x: float = held[axis]
			held[axis] = signf(x) * (0.1 + 0.9 * pow(minf(absf(x), 1.0), 1.0 / 1.6))
	stats["stick"] = "%.2f/%.2f" % [float(held.get(PITCH, 0.0)), float(held.get(ROLL, 0.0))]
	Gamepad.fake = held
	_watch(delta)
	if fmod(clock, 0.2 if OS.get_environment("RACER_FINE") != "" else 1.0) < delta and race_clock > 0.0:
		var dist := (rings[next] as Vector3).distance_to(Origin.to_map(main_body.global_position)) if next < rings.size() else 0.0
		print("RACER: race %5.1fs ring %d/%d %5.0f m away | %s | limit %.0f g_need %.1f clear %.0f past %.0f stick %s" % [race_clock, next + 1,
				rings.size(), dist, _line(), float(stats.get("limit", 0.0)), float(stats.get("g_need", 0.0)), float(stats.get("clear", 0.0)), float(stats.get("past", 0.0)), str(stats.get("stick", ""))])
		if OS.get_environment("RACER_FINE") != "":
			var q := main_body.global_position
			var ray1 := PhysicsRayQueryParameters3D.create(q + Vector3(0, 50, 0), q - Vector3(0, 300, 0))
			var skip1: Array[RID] = []
			for body in spawner.all_bodies():
				if is_instance_valid(body):
					skip1.append((body as RigidBody3D).get_rid())
			ray1.exclude = skip1
			var h1 := main_body.get_world_3d().direct_space_state.intersect_ray(ray1)
			var mq := Origin.to_map(q)
			print("RACER:   under: map height %.1f, collider top %s %s" % [float(main.get_node("Terrain").height_at(mq.x, mq.z)),
					("%.1f" % Origin.to_map(h1["position"]).y) if not h1.is_empty() else "none", str(h1.get("collider", ""))])
		var line := "RACER:   rivals"
		for racer in races._race["racers"]:
			line += " %s %.0f m%s" % [racer["name"], float(racer["at"]),
					(" finished %.1f s" % float(racer["finish"])) if float(racer["finish"]) > 0.0 else ""]
		print(line)
	if race_clock > 600.0:
		print("RACER: giving up at 600 s")
		races._end_race("test over", false)
	return false
