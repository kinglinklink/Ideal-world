extends SceneTree
## Headless test of ground effect (Build 66).
##
##     godot --headless --path . -s tools/ground_effect_test.gd -- tunnel [chord cells]
##     godot --headless --path . -s tools/ground_effect_test.gd -- fly "$PWD/saves/Skimmer.json" lake|runway [height m] [speed m/s] [pitch deg]
##
## tunnel: builds an 8 m wing (chord 2 m unless given in cells) on a block,
## holds it on the test stand's balance at 5 degrees of incidence in a
## 40 m/s airflow, and reads its lift and drag at heights from 0.25 m to
## 16 m over the middle of the lake and over the build pad. Prints a table:
## height over span, lift, drag, lift over drag, and the share of the
## free-air lift and drag (the reading at 40 m up).
##
## fly: loads a build, sits in it and puts it level at a height over the
## middle of the lake or the start of the nearest runway, nose up a few
## degrees (4 unless given), moving at a speed,
## with K (thrust) held and nothing else pressed (or, with hold=<metres>,
## W and S worked to hold the wing at that height). Prints its wing's height
## over the surface, speed and pitch every half second for 30 s (or to the
## end of the runway or the open water), and the
## average height, speed and the distance covered.

const Units = preload("res://scripts/units.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")
const Origin = preload("res://scripts/origin.gd")
const Weather = preload("res://scripts/weather.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const SaveManager = preload("res://scripts/save_manager.gd")

const SPAN_CELLS := 32           # 8 m
const AIRSPEED := 40.0
const INCIDENCE := 5.0           # degrees
const HEIGHTS := [0.25, 0.5, 1.0, 2.0, 4.0, 8.0, 16.0, 40.0]
const SETTLE := 6                # ticks at each height before reading
const READ := 10                 # ticks read

var main: Node = null
var frame := 0
var mode := "tunnel"
var chord_cells := 8
var body: RigidBody3D = null
var wing_local := Vector3.ZERO   # the wing's middle, in the body's frame
var places: Array = []           # [name, map x, map z, surface height]
var place_index := 0
var height_index := 0
var ticks := 0
var rows: Array = []
var done := false
var file := ""
var where := "lake"
var start_height := 1.0
var start_speed := 35.0
var start_pitch := 4.0
var hold := -1.0                 # a height to hold the wing at with W and S, or none
var pressed: Array = []
var trim := 0.0                  # the pilot's learnt pitch for level flight, degrees
var clock := 0.0
var wing_body: RigidBody3D = null
var heights: Array = []
var speeds: Array = []
var start_point := Vector3.ZERO
var along := Vector3.FORWARD
var run_length := INF            # metres of runway (or open water) ahead of the start
const FLY_TIME := 30.0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	mode = args[0] if args.size() > 0 else "tunnel"
	if mode == "tunnel" and args.size() > 1:
		chord_cells = int(args[1])
	if mode == "fly":
		file = args[1]
		where = args[2] if args.size() > 2 else "lake"
		if args.size() > 3:
			start_height = float(args[3])
		if args.size() > 4:
			start_speed = float(args[4])
		if args.size() > 5:
			start_pitch = float(args[5])
		for item in args:
			if str(item).begins_with("hold="):
				hold = float(str(item).substr(5))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _put(grid: Node, type: String, cell: Vector3i, size: Vector3i, material := "cobalt_titanium") -> int:
	var c := Units.UNITS_PER_CELL
	var units := size * c
	var pos := cell * c + units / 2
	return grid.add_part(BuildGrid.make_record(type, pos, Basis.IDENTITY, units, material, Color(0.8, 0.8, 0.8)))


## The middle of the lake: the lake square farthest from any shore, found
## on a coarse search round the pad.
func _find_lake(terrain: Node) -> Vector2:
	var best := Vector2.ZERO
	var best_clear := -1.0
	for gx in range(-80, 81):
		for gz in range(-80, 81):
			var x := 128.0 * gx
			var z := 128.0 * gz
			if not terrain.is_lake(x, z):
				continue
			var clear := 0.0
			for ring in [16.0, 32.0, 64.0, 128.0, 256.0]:
				var all_lake := true
				for turn in 8:
					var a := TAU * turn / 8.0
					if not terrain.is_lake(x + cos(a) * ring, z + sin(a) * ring):
						all_lake = false
						break
				if not all_lake:
					break
				clear = ring
			if clear > best_clear:
				best_clear = clear
				best = Vector2(x, z)
			if best_clear >= 256.0:
				return best
	return best


## The longest straight run of open lake: [start (map x, z), direction,
## length]. Water at least 64 m to either side all the way along.
func _find_lake_run(terrain: Node) -> Array:
	var best: Array = [Vector2.ZERO, Vector3.FORWARD, 0.0]
	for gx in range(-40, 41):
		for gz in range(-40, 41):
			var x := 256.0 * gx
			var z := 256.0 * gz
			if not terrain.is_lake(x, z):
				continue
			for way in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
				var side := Vector2(-(way as Vector2).y, (way as Vector2).x)
				var length := 0.0
				var dir2: Vector2 = way
				while length < 4000.0:
					var at: Vector2 = Vector2(x, z) + dir2 * (length + 32.0)
					if not (terrain.is_lake(at.x, at.y) and terrain.is_lake(at.x + side.x * 64.0, at.y + side.y * 64.0)
							and terrain.is_lake(at.x - side.x * 64.0, at.y - side.y * 64.0)):
						break
					length += 32.0
				if length > float(best[2]):
					best = [Vector2(x, z), Vector3(dir2.x, 0.0, dir2.y), length]
	return best


func _place(spawner: Node, at_map: Vector3) -> void:
	var tilt := Basis(Vector3.RIGHT, deg_to_rad(INCIDENCE))   # nose (-Z) up
	var frame_t := Transform3D(tilt, Vector3.ZERO)
	var world_wing := Origin.to_world(at_map)
	frame_t.origin = world_wing - tilt * wing_local
	body.global_transform = frame_t
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	Weather.tunnel_centre = at_map
	Weather.tunnel_radius = 200.0
	Weather.tunnel_air = Vector3(0.0, 0.0, AIRSPEED)   # blowing nose to tail


func _process(delta: float) -> bool:
	if mode == "fly":
		return _fly(delta)
	frame += 1
	var spawner: Node = main.get_node("Spawner")
	var grid: Node = main.get_node("BuildGrid")
	var terrain: Node = main.get_node("Terrain")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 10:
		# A block in the middle with the wing on top of it: one body.
		var half := SPAN_CELLS / 2
		_put(grid, "block", Vector3i(60, 0, 60), Vector3i(2, 2, chord_cells))
		for x in SPAN_CELLS / 4:
			_put(grid, "aero_panel", Vector3i(60 + 1 - half + 4 * x, 2, 60), Vector3i(4, 1, chord_cells))
		main.get_node("BuildController").toggle_spawn()
	if frame == 14:
		body = spawner.heaviest_body()
		print("GROUND: bodies ", spawner.all_bodies().size(), " mass %.0f kg, panels %d" % [body.mass, spawner._panels.size()])
		var sum := Vector3.ZERO
		var area := 0.0
		for panel in spawner._panels:
			sum += (panel[1] as Vector3) * float(panel[3])
			area += float(panel[3])
		wing_local = sum / area
		print("GROUND: wing %.1f m x %.2f m, area %.1f m^2, aspect %.1f" % [SPAN_CELLS * Units.CELL, chord_cells * Units.CELL,
				area, pow(SPAN_CELLS * Units.CELL, 2) / area])
		body.freeze = true
		spawner.held_body = body
		main.get_node("Player").damage_enabled = false
		var lake := _find_lake(terrain)
		var level: float = Weather.water_height(Origin.to_world(Vector3(lake.x, 0, lake.y)))
		places.append(["lake", lake.x, lake.y, level])
		var pad := Origin.to_map(body.global_position)
		places.append(["pad", pad.x, pad.z, terrain.height_at(pad.x, pad.z)])
		for place in places:
			print("GROUND: %s at map %.0f, %.0f, surface %.2f m" % place)
		_start_height(spawner)
	if frame > 14 and not done:
		ticks += 1
		if ticks == SETTLE:
			spawner.read_balance()
		elif ticks == SETTLE + READ:
			var reading: Array = spawner.read_balance()
			var force: Vector3 = reading[0]
			var place: Array = places[place_index]
			rows.append([place[0], HEIGHTS[height_index], force.y, force.z])
			height_index += 1
			if height_index >= HEIGHTS.size():
				height_index = 0
				place_index += 1
			if place_index >= places.size():
				_report()
				done = true
				return true
			_start_height(spawner)
	return frame > 20000


func _start_height(spawner: Node) -> void:
	var place: Array = places[place_index]
	_place(spawner, Vector3(place[1], float(place[3]) + float(HEIGHTS[height_index]), place[2]))
	ticks = 0


func _report() -> void:
	var span := SPAN_CELLS * Units.CELL
	for place_name in ["lake", "pad"]:
		var free: Array = []
		for row in rows:
			if row[0] == place_name and row[1] == HEIGHTS[HEIGHTS.size() - 1]:
				free = row
		print("GROUND: --- over the %s, %.0f m/s, %.0f deg" % [place_name, AIRSPEED, INCIDENCE])
		print("GROUND:  height   h/b    lift N   drag N    L/D   lift x  drag x")
		for row in rows:
			if row[0] != place_name:
				continue
			print("GROUND: %6.2f m %5.2f %9.0f %8.0f %6.2f %7.2f %7.2f" % [row[1], float(row[1]) / span, row[2], row[3],
					float(row[2]) / maxf(float(row[3]), 0.001), float(row[2]) / float(free[2]), float(row[3]) / float(free[3])])


# --- fly ---------------------------------------------------------------------------

func _keys(names: Array) -> void:
	for key in ["K", "W", "S", "A", "D"]:
		var event := InputEventKey.new()
		event.keycode = OS.find_keycode_from_string(key)
		event.physical_keycode = event.keycode
		event.pressed = names.has(key)
		Input.parse_input_event(event)


## The middle of the craft's level panels on the body that has most of
## them (worked out as built, then followed with that body).
func _wing_point(spawner: Node) -> Vector3:
	return wing_body.global_transform * wing_local


func _find_wing_local(spawner: Node) -> void:
	var sum := Vector3.ZERO
	var area := 0.0
	for panel in spawner._panels:
		if spawner._piece_body(panel[0]) != wing_body:
			continue
		if absf((panel[2] as Vector3).y) < 0.7:
			continue
		sum += (panel[1] as Vector3) * float(panel[3])
		area += float(panel[3])
	wing_local = sum / maxf(area, 0.001)


## The surface under a world position: ground, or water over the lake.
## (Spawner.surface_height does the same from Build 66; this works on older
## builds too, for before and after runs.)
func _surface(terrain: Node, at: Vector3) -> float:
	var ground: float = terrain.ground_at(at)
	if terrain.lake_at(at):
		return maxf(ground, Weather.water_height(at))
	return ground


func _fly(delta: float) -> bool:
	frame += 1
	var spawner: Node = main.get_node("Spawner")
	var grid: Node = main.get_node("BuildGrid")
	var terrain: Node = main.get_node("Terrain")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		var name := "_ground_effect_test"
		DirAccess.copy_absolute(file, SaveManager.path_for(name))
		print("GROUND: loaded ", SaveManager.load_build(grid, name))
		DirAccess.remove_absolute(SaveManager.path_for(name))
		main.get_node("BuildController").toggle_spawn()
		# The body with the most level panel area carries the wing.
		var best := 0.0
		var areas := {}
		for panel in spawner._panels:
			var body: RigidBody3D = spawner._piece_body(panel[0])
			if absf((body.global_transform.basis * (panel[2] as Vector3)).y) > 0.7:
				areas[body] = float(areas.get(body, 0.0)) + float(panel[3])
		for body in areas:
			if float(areas[body]) > best:
				best = areas[body]
				wing_body = body
		_find_wing_local(spawner)
		var total := 0.0
		var centre := Vector3.ZERO
		for body in spawner.all_bodies():
			var b := body as RigidBody3D
			total += b.mass
			centre += (b.global_transform * b.center_of_mass) * b.mass
		centre /= total
		print("GROUND: %d bodies, %.0f kg, %d panels; centre of mass %s from the wing's middle" % [spawner.all_bodies().size(), total,
				spawner._panels.size(), str((centre - _wing_point(spawner)).snapped(Vector3.ONE * 0.01))])
		print("GROUND: seated ", main.get_node("BuildController").sit_in(spawner))
		main.get_node("Player").damage_enabled = false
	if frame == 12:
		var target := Vector2.ZERO
		var surface := 0.0
		if where == "lake":
			var run: Array = _find_lake_run(terrain)
			target = run[0]
			along = run[1]
			surface = Weather.water_height(Origin.to_world(Vector3(target.x, 0.0, target.y)))
			run_length = run[2]
			print("GROUND: open water ahead for %.0f m" % run[2])
		else:
			var home := Origin.to_map(wing_body.global_position)
			var best := INF
			for item in terrain.world.get("runways", []):
				var runway: Dictionary = item
				if str(runway.get("surface", "")) != "asphalt":
					continue
				var middle := Vector2(float(runway["centre"][0]), float(runway["centre"][1]))
				var heading := deg_to_rad(float(runway["heading"]))
				var way := Vector3(sin(heading), 0.0, -cos(heading))
				var begin := middle - Vector2(way.x, way.z) * (float(runway["length"]) * 0.5 - 30.0)
				if begin.distance_to(Vector2(home.x, home.z)) < best:
					best = begin.distance_to(Vector2(home.x, home.z))
					target = begin
					along = way
					run_length = float(runway["length"]) - 60.0
					print("GROUND: runway %.0f m long, heading %.0f" % [float(runway["length"]), float(runway["heading"])])
			surface = terrain.height_at(target.x, target.y)
		# Turn the build (nose -Z) to face along, level, and put its wing
		# start_height over the surface.
		var turn := Basis.looking_at(along, Vector3.UP) * Basis(Vector3.RIGHT, deg_to_rad(start_pitch))
		var wing_now := _wing_point(spawner)
		var pivot := Transform3D(Basis.IDENTITY, wing_now)
		var place := Transform3D(turn, Origin.to_world(Vector3(target.x, surface + start_height, target.y)))
		var move := place * pivot.affine_inverse()
		for body in spawner.all_bodies():
			var b := body as RigidBody3D
			b.global_transform = move * b.global_transform
			b.linear_velocity = along * start_speed
			b.angular_velocity = Vector3.ZERO
		main.get_node("Player").global_transform = move * main.get_node("Player").global_transform
		start_point = Origin.to_map(_wing_point(spawner))
		print("GROUND: start over the %s at map %s, surface %.2f m, wing %.1f m up, %.0f m/s" % [where,
				str(start_point.snapped(Vector3.ONE)), surface, start_height, start_speed])
		_keys(["K"])
	if frame > 12:
		clock += delta
		if not is_instance_valid(wing_body):
			print("GROUND: the wing broke off")
			return true
		var wing := _wing_point(spawner)
		var over: float = wing.y - _surface(terrain, wing)
		var nose := -wing_body.global_transform.basis.z
		var v := wing_body.linear_velocity
		if clock > 3.0:
			heights.append(over)
			speeds.append(v.dot(along))
		if hold >= 0.0:
			# A pilot: W or S to hold the wing at that height. It asks for a
			# pitch from how far off the height is and how fast it climbs,
			# and works the keys against the pitch it has and how fast that
			# changes.
			var pitch_rate: float = rad_to_deg(wing_body.angular_velocity.dot(wing_body.global_transform.basis.x))
			var pitch: float = rad_to_deg(asin(clampf(nose.y, -1, 1)))
			trim = clampf(trim + (hold - over) * 0.5 * delta, -6.0, 6.0)
			var aim: float = clampf(start_pitch + trim + (hold - over) * 1.5 - v.y * 1.5, -4.0, 10.0)
			var want: float = (aim - pitch) - pitch_rate * 0.4
			var keys := ["K"]
			if want > 0.5:
				keys.append("W")
			elif want < -0.5:
				keys.append("S")
			if keys != pressed:
				pressed = keys
				_keys(keys)
		if fmod(clock, 0.5) < delta:
			print("GROUND: %4.1fs  wing %5.2f m up  speed %5.1f  climb %5.1f  pitch %5.1f  roll %5.1f" % [clock, over, v.length(), v.y,
					rad_to_deg(asin(clampf(nose.y, -1, 1))), rad_to_deg(asin(clampf(wing_body.global_transform.basis.x.y, -1, 1)))])
		var covered: float = (Origin.to_map(wing) - start_point).dot(along)
		if clock >= FLY_TIME or over < -1.0 or covered > run_length:
			var sum_h := 0.0
			var sum_v := 0.0
			for item in heights:
				sum_h += item
			for item in speeds:
				sum_v += item
			var gone: float = covered
			var pitch_now := rad_to_deg(asin(clampf(nose.y, -1, 1)))
			print("GROUND: RESULT over the %s: %.1f s, after the first 3 s average wing height %.2f m, average speed %.1f m/s; %.0f m covered, pitch at the end %.1f%s" % [
					where, clock, sum_h / maxf(heights.size(), 1), sum_v / maxf(speeds.size(), 1), gone, pitch_now, " (touched down)" if over < -1.0 else ""])
			for entry in main.get_node("FailureLog")._entries:
				print("GROUND: failure log: ", entry["text"])
			return true
	return frame > 40000
