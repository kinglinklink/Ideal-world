extends SceneTree
## Tests for the wanted system and the military base (wanted.gd,
## military_base.gd, and the units that answer to it):
##     godot --headless --path . -s tools/wanted_test.gd -- <scenario>
## Scenarios (the nine in the brief, and the blimp rule):
## peaceful: a ground site and a pair of jets near you, nothing done: they
##   watch, nobody fires, the level stays 0.
## ground: you on the ground attack a ground site: the level rises, the
##   tanks and carriers come after you and fire, the jets stay out of it
##   until the level reaches 3, and a ground convoy is sent.
## aircraft: you flying attack a jet: level 2 at once (a crime in the air),
##   the jets come after you; a ground site below stays out of it, until you
##   attack it from the air, when its SAM launcher joins in.
## naval: you on the lake attack a patrol boat: the warships come after
##   you and fire; the ground units on the shore stay out of it.
## civilian: you wreck cars in a town: the police come after you; the
##   military stays out of it until the level reaches 4.
## trespass: you on the ground step through the base's gate: level 3 at
##   once; out and in again does not raise it again; it stays after you leave.
## escalate: you inside the fence attack the base's buildings: level 4,
##   then 5; the garrison fires; jets scramble from the base's runway.
## airspace: you flying toward the base: level 2 entering the protected
##   airspace, 3 dropping over the fence below OVERFLIGHT_HEIGHT.
## escape: level 2, then you go far out of sight: the units search the
##   last-known spot, and the level drops a step at a time to 0.
## blimp: you flying shoot down a blimp: wanted level 2.
## Smarter police (Build 53, police_plus.gd):
## roads: level 2 in a town: police cars sent after you plan road routes
##   and drive along them (most of the way within a road's reach).
## roadblock: level 2 in a town: a roadblock of two held police cars and
##   barriers goes up ahead; it goes when the level clears.
## heli: level 3: the helicopter comes, circles over you, lights you at
##   night, can be shot down (more heat), and a new one leaves once the
##   level clears.
## sight: a building between a police car and you hides you, as does a
##   long run of thick forest; with cover off the same looks see you.
## Each prints WANTED: lines as it goes and a "WANTED: RESULT <scenario>
## PASS|FAIL" line with every check at the end.

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const EnemyFire = preload("res://scripts/enemy_fire.gd")
const EnemyJets = preload("res://scripts/enemy_jets.gd")
const GroundTargets = preload("res://scripts/ground_targets.gd")
const Blimps = preload("res://scripts/blimps.gd")
const Wanted = preload("res://scripts/wanted.gd")
const MilitaryBase = preload("res://scripts/military_base.gd")

var main: Node
var scenario := "peaceful"
var frame := 0
var clock := 0.0
var duration := 60.0
var player: Node3D
var fire: Node
var jets: Node
var sites: Node
var wanted: Node
var base: Node
var blimps: Node
var terrain: Node
var you := Vector3.ZERO           # the stand-in, map
var you_velocity := Vector3.ZERO
var flying := false
var checks: Array = []            # [name, passed, detail]
var marks: Dictionary = {}        # things seen along the way
var site_id := -1
var steps_done: Dictionary = {}
var report_timer := 0.0
var rounds_at := 0
var missiles_at := 0
var highest := 0
var police: Node                  # police_plus.gd
var on_road := 0                  # chase samples near a road point
var off_road := 0


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		scenario = arg
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _process(delta: float) -> bool:
	if main == null:
		return true
	frame += 1
	if frame == 1:
		player = main.get_node("Player")
		fire = main.get_node("EnemyFire")
		jets = main.get_node("EnemyJets")
		sites = main.get_node("GroundTargets")
		wanted = main.get_node("Wanted")
		base = main.get_node("MilitaryBase")
		blimps = main.get_node("Blimps")
		terrain = main.get_node("Terrain")
		police = main.get_node("PolicePlus")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		_set_up()
	if frame <= 8:
		return false
	_hold(delta)
	if frame <= 16:
		return false
	clock += delta
	highest = maxi(highest, int(wanted.level))
	_run()
	report_timer -= delta
	if report_timer <= 0.0:
		report_timer = 3.0
		_report()
	if clock >= duration:
		_finish()
		return true
	return false


## The stand-in where the test says, and the character on the ground under
## it (a little to one side, out of the line of fire), kept alive.
func _hold(delta: float) -> void:
	you += you_velocity * delta
	EnemyFire.test_target = {"position": you, "velocity": you_velocity, "airborne": flying, "radius": 6.0}
	var under := Vector2(you.x + 40.0, you.z + 40.0)
	var ground: float = terrain.height_at(under.x, under.y)
	player.global_position = Origin.to_world(Vector3(under.x, maxf(ground, MapInfo.LAKE_Y) + 1.0, under.y))
	player.velocity = Vector3.ZERO
	player.forget_motion()
	player.heal_full()


func _set_up() -> void:
	EnemyJets.enabled = true
	EnemyFire.enabled = true
	Wanted.enabled = true
	Blimps.enabled = scenario == "blimp"
	sites.clear()
	sites.set("_waiting", 1.0e9)   # no sites of their own: the test puts them down
	jets.clear()
	jets.set("_waiting", 1.0e9)
	var weather: Node = main.get_node("Weather")
	weather.wind_override = 0.0
	weather.gust = 0.0
	wanted.clear()
	match scenario:
		"peaceful":
			duration = 35.0
			you = _ground_spot(Vector2(-3000.0, 2500.0))
			_put_site(900.0)
			jets.add_flight(you + Vector3(2500.0, 1200.0, 0.0), 0.0, 2, false, "MiG-29")
		"ground":
			duration = 60.0
			you = _ground_spot(Vector2(-3000.0, 2500.0))
			_put_site(900.0)
			jets.add_flight(you + Vector3(6000.0, 2000.0, 0.0), 0.0, 2, false, "MiG-29")
		"aircraft":
			duration = 55.0
			var spot := _ground_spot(Vector2(-3000.0, 2500.0))
			_put_site_at(Vector2(spot.x, spot.z))
			if _unit("launcher").is_empty():
				for offset in [Vector2(40, 0), Vector2(-40, 0), Vector2(0, 40), Vector2(0, -40), Vector2(80, 80)]:
					if sites._drivable(Vector2(spot.x, spot.z) + offset):
						sites.add_unit(site_id, "launcher", Vector2(spot.x, spot.z) + offset, 0.0)
						break
			you = spot + Vector3(0.0, 1000.0, 0.0)
			flying = true
			you_velocity = Vector3(0.0, 0.0, 0.0)
			jets.add_flight(you + Vector3(3500.0, 300.0, 0.0), -PI * 0.5, 2, false, "MiG-29")
		"naval":
			duration = 55.0
			you = _lake_spot()
			you.y = MapInfo.LAKE_Y + 0.5
			var shore := _shore_site(Vector2(you.x, you.z))
			print("WANTED: on the lake at %s, shore site %s" % [str(Vector2(you.x, you.z).round()), str(shore.round())])
		"civilian":
			duration = 70.0
			var town: Dictionary = (terrain.world.get("town_names", []) as Array)[0]
			var at: Array = town["at"]
			print("WANTED: in %s" % str(town.get("name", "a town")))
			you = _ground_spot(Vector2(float(at[0]), float(at[1])))
			_put_site(1100.0)
		"trespass":
			duration = 50.0
			you = _base_ground(Vector2(0.0, 700.0))
		"escalate":
			duration = 70.0
			you = _base_ground(Vector2(0.0, 300.0))
		"airspace":
			duration = 50.0
			var start := MilitaryBase.CENTRE + Vector2(0.0, 5000.0)
			you = Vector3(start.x, terrain.height_at(start.x, start.y) + 1200.0, start.y)
			flying = true
			you_velocity = Vector3(0.0, 0.0, -150.0)
		"escape":
			duration = 90.0
			you = _ground_spot(Vector2(-3000.0, 2500.0))
			_put_site(900.0)
		"roads", "roadblock", "heli", "sight":
			duration = {"roads": 80.0, "roadblock": 60.0, "heli": 106.0, "sight": 25.0}[scenario]
			var town: Dictionary = (terrain.world.get("town_names", []) as Array)[0]
			var at: Array = town["at"]
			print("WANTED: in %s" % str(town.get("name", "a town")))
			you = _ground_spot(Vector2(float(at[0]), float(at[1])))
			if scenario == "heli":
				main.get_node("Daylight").set_time(0.75)
		"blimp":
			duration = 30.0
			you = _ground_spot(Vector2(-3000.0, 2500.0)) + Vector3(0.0, 800.0, 0.0)
			flying = true
	_hold(0.0)
	rounds_at = int(fire.stats["rounds"])
	missiles_at = int(fire.stats["missiles"])
	print("WANTED: scenario %s at %s" % [scenario, str(you.round())])


# --- Places ------------------------------------------------------------------------------

## Dry, drivable ground near map point `near`, as a map point on the ground.
func _ground_spot(near: Vector2) -> Vector3:
	for attempt in 200:
		var angle := float(attempt) * 0.9
		var spot := near + Vector2(cos(angle), sin(angle)) * float(attempt) * 20.0
		if sites._drivable(spot):
			return Vector3(spot.x, terrain.height_at(spot.x, spot.y) + 1.0, spot.y)
	return Vector3(near.x, terrain.height_at(near.x, near.y) + 1.0, near.y)


## A point on the base's level ground, local x, z to its middle.
func _base_ground(local: Vector2) -> Vector3:
	var spot := MilitaryBase.CENTRE + local
	return Vector3(spot.x, terrain.height_at(spot.x, spot.y) + 1.0, spot.y)


## Open water, from the base northward (the lake lies north of it).
func _lake_spot() -> Vector3:
	for step in 200:
		var spot := MilitaryBase.CENTRE + Vector2(0.0, -800.0 - step * 50.0)
		if sites._sailable(spot) and sites._sailable(spot + Vector2(0.0, -600.0)):
			var out := spot + Vector2(0.0, -600.0)
			return Vector3(out.x, MapInfo.LAKE_Y, out.y)
	return Vector3(MilitaryBase.CENTRE.x, MapInfo.LAKE_Y, MilitaryBase.CENTRE.y - 3000.0)


## A ground site on the shore nearest `from`, if one is near.
func _shore_site(from: Vector2) -> Vector2:
	for attempt in 120:
		var angle := float(attempt) * 0.9
		var spot := from + Vector2(cos(angle), sin(angle)) * (600.0 + attempt * 25.0)
		if sites._drivable(spot) and sites._drivable(spot + Vector2(40, 0)) and sites._drivable(spot - Vector2(40, 0)):
			_put_site_at(spot)
			return spot
	return Vector2.INF


## A site `distance` from you with a clear view of you.
func _put_site(distance: float) -> void:
	var from := Vector2(you.x, you.z)
	for attempt in 256:
		var angle := float(attempt) * 0.7
		var spot := from + Vector2(cos(angle), sin(angle)) * distance * (1.0 + float(attempt / 32) * 0.1)
		var all_clear := true
		for offset in [Vector2.ZERO, Vector2(50, 0), Vector2(-50, 0), Vector2(0, 50), Vector2(0, -50)]:
			if not sites._drivable(spot + offset):
				all_clear = false
		if not all_clear:
			continue
		var eye := Origin.to_world(Vector3(spot.x, terrain.height_at(spot.x, spot.y) + 3.0, spot.y))
		if fire.clear_line(eye, Origin.to_world(you + Vector3.UP)):
			_put_site_at(spot)
			return
	_put_site_at(from + Vector2(distance, 0.0))


func _put_site_at(spot: Vector2) -> void:
	site_id = sites.add_site(spot, 5)
	print("WANTED: site %d at %s, %.0f m from you" % [site_id, str(spot.round()), spot.distance_to(Vector2(you.x, you.z))])


## A drivable spot 2 to 5 km from you that no unit can see.
func _hidden_spot() -> Vector3:
	var from := Vector2(you.x, you.z)
	for attempt in 400:
		var angle := float(attempt) * 0.37
		var spot := from + Vector2(cos(angle), sin(angle)) * (2000.0 + float(attempt % 40) * 75.0)
		if not sites._drivable(spot):
			continue
		var at := Vector3(spot.x, terrain.height_at(spot.x, spot.y) + 1.0, spot.y)
		var hidden := true
		for unit in wanted.units():
			if fire.clear_line(unit["eye"], Origin.to_world(at)) and (unit["at"] as Vector3).distance_to(at) < 9000.0:
				hidden = false
				break
		if hidden:
			print("WANTED: hiding at %s, %.0f m off" % [str(spot.round()), spot.distance_to(from)])
			return at
	print("WANTED: no hiding place found: going far off")
	return _ground_spot(from + Vector2(16000.0, -9000.0))


# --- Doing things, as the player's own weapons do -------------------------------------

## Hurts a node's piece as combat.gd does, with the player's hand on it.
func _hit(node: Node, collider: Object, amount: float) -> void:
	Wanted.by_player += 1
	node.damage_piece(collider, 0, amount)
	Wanted.by_player -= 1


## The first live unit of `kind` at the test's site (or anywhere, -1).
func _unit(kind: String, any_site := false) -> Dictionary:
	for vehicle in sites.get("_vehicles"):
		if str(vehicle["kind"]) == kind and not bool(vehicle["dead"]) and (any_site or int(vehicle["site"]) == site_id):
			return vehicle
	return {}


func _units_of(cls: String) -> Array:
	var list: Array = []
	for unit in wanted.units():
		if str(unit["cls"]) == cls:
			list.append(unit)
	return list


func _any_hostile(cls: String) -> bool:
	for unit in _units_of(cls):
		if bool(unit["hostile"]):
			return true
	return false


func _count_hostile(cls: String) -> int:
	var count := 0
	for unit in _units_of(cls):
		if bool(unit["hostile"]):
			count += 1
	return count


func _states(cls: String) -> Dictionary:
	var counts: Dictionary = {}
	for unit in _units_of(cls):
		var state := str(unit["state"])
		counts[state] = int(counts.get(state, 0)) + 1
	return counts


func _logged(text: String) -> int:
	var count := 0
	for item in wanted.history:
		if str(item[1]).contains(text):
			count += 1
	return count


func _check(check_name: String, passed: bool, detail := "") -> void:
	checks.append([check_name, passed, detail])
	print("WANTED: %s %s %s" % ["ok  " if passed else "FAIL", check_name, detail])


## Once, at time `at` s.
func _at(at: float, key: String) -> bool:
	if clock >= at and not steps_done.has(key):
		steps_done[key] = true
		return true
	return false


# --- The scenarios --------------------------------------------------------------------

func _run() -> void:
	match scenario:
		"peaceful": _peaceful()
		"ground": _ground()
		"aircraft": _aircraft()
		"naval": _naval()
		"civilian": _civilian()
		"trespass": _trespass()
		"escalate": _escalate()
		"airspace": _airspace()
		"escape": _escape()
		"blimp": _blimp()
		"roads": _roads()
		"roadblock": _roadblock()
		"heli": _heli()
		"sight": _sight()


# --- Smarter police (Build 53) ------------------------------------------------------------

func _civil(level: int) -> void:
	wanted.raise_to(level, "civil", you, "test")


func _roads() -> void:
	if _at(2.0, "wanted"):
		_civil(2)
		var a := Vector2(you.x, you.z)
		var started := Time.get_ticks_usec()
		var route: PackedVector2Array = police.plan(a + Vector2(-900.0, 300.0), a)
		var ms := (Time.get_ticks_usec() - started) / 1000.0
		var length := 0.0
		for index in range(1, route.size()):
			length += route[index - 1].distance_to(route[index])
		print("WANTED: test route %d points, %.0f m, %.1f ms (graph %d nodes, %.1f ms)" % [route.size(), length, ms,
				int(police.stats["nodes"]), float(police.stats["graph_ms"])])
		_check("a road route across town", route.size() >= 3 and length >= a.distance_to(a + Vector2(-900.0, 300.0)) * 0.9,
				"%d points, %.0f m" % [route.size(), length])
		_check("planning is quick", ms < 250.0, "%.1f ms" % ms)
	if clock > 10.0 and frame % 30 == 0:
		for car in sites.police_cars():
			var path: PackedVector2Array = car.get("road_path", PackedVector2Array())
			var at: Vector3 = car["at"]
			var flat := Vector2(at.x, at.z)
			if path.is_empty() or flat.distance_to(Vector2(you.x, you.z)) < 200.0 or float(car["speed"]) < 2.0:
				continue
			var near := INF
			for point in path:
				near = minf(near, flat.distance_to(point))
			if near < 30.0:
				on_road += 1
			else:
				off_road += 1
	if clock > 4.0 and clock < 60.0 and _at(floorf(clock / 12.0) * 12.0, "keep%d" % int(clock / 12.0)):
		_civil(2)
	if _at(75.0, "end"):
		_check("police cars were sent", sites.police_cars().size() > 0, "%d cars" % sites.police_cars().size())
		_check("chasing cars planned road routes", int(police.stats["routed"]) > 0,
				"%d plans, %d routed" % [int(police.stats["plans"]), int(police.stats["routed"])])
		var share := float(on_road) / maxf(on_road + off_road, 1)
		_check("chasing cars kept to the roads", on_road + off_road > 5 and share >= 0.75,
				"%d of %d samples within 30 m of their route" % [on_road, on_road + off_road])


func _roadblock() -> void:
	if _at(2.0, "wanted"):
		_civil(2)
	if clock > 4.0 and clock < 40.0 and _at(floorf(clock / 10.0) * 10.0, "keep%d" % int(clock / 10.0)):
		_civil(2)
	if _at(14.0, "placed"):
		var blocks: Array = police.roadblocks()
		_check("a roadblock went up", blocks.size() >= 1, "%d" % blocks.size())
		if not blocks.is_empty():
			var block: Dictionary = blocks[0]
			var distance := (block["at"] as Vector2).distance_to(Vector2(you.x, you.z))
			_check("ahead, 450 to 1300 m off", distance >= 440.0 and distance <= 1310.0, "%.0f m" % distance)
			var cars := 0
			for car in sites.police_cars():
				if int(car["site"]) == int(block["site"]):
					cars += 1
					marks["car_%s" % str(car["key"])] = car["at"]
			_check("two police cars in it", cars == 2, "%d" % cars)
			_check("barriers are solid", (block["node"] as Node).find_children("*", "CollisionShape3D", true, false).size() >= 2, "")
	if _at(30.0, "held"):
		var moved := 0.0
		for car in sites.police_cars():
			var key := "car_%s" % str(car["key"])
			if marks.has(key):
				moved = maxf(moved, (car["at"] as Vector3).distance_to(marks[key]))
		_check("roadblock cars hold their places", moved < 1.0, "moved %.2f m" % moved)
	if _at(42.0, "clear"):
		wanted.clear()
	if _at(48.0, "gone"):
		_check("roadblocks go when the level clears", police.roadblocks().is_empty(), "%d left" % police.roadblocks().size())


func _heli() -> void:
	if _at(0.0, "open spot"):
		you = _open_spot(Vector2(you.x, you.z))
		_hold(0.0)
	if clock < 66.0 and _at(2.0 + floorf(clock / 8.0) * 8.0, "keep%d" % int(clock / 8.0)):
		_civil(3)
	if _at(8.0, "sent"):
		_check("a helicopter comes at level 3", not police.heli.is_empty(), "")
	if _at(64.0, "over"):
		var h: Dictionary = police.heli
		if h.is_empty():
			_check("helicopter over you", false, "none")
		else:
			var at: Vector3 = h["at"]
			var flat := Vector2(at.x, at.z).distance_to(Vector2(you.x, you.z))
			var high := at.y - float(terrain.height_at(at.x, at.z))
			_check("helicopter circles over you", flat < 450.0 and high > 50.0 and high < 220.0, "%.0f m off, %.0f m up" % [flat, high])
			_check("spotlight on at night", bool(h["lit"]) and (h["light"] as Light3D).visible, "")
			var listed := false
			for unit in wanted.units():
				if str(unit["key"]) == str(h["key"]):
					listed = true
			_check("it is a wanted unit", listed, "")
			var eye: Vector3 = (h["body"] as Node3D).global_position + Vector3.DOWN * 0.5
			var aim: Vector3 = fire.target()["position"]
			print("WANTED: heli look %.0f m, terrain %s, building %s, forest %s" % [eye.distance_to(aim),
					str(fire.clear_line(eye, aim)), str(wanted.behind_building(eye, aim)), str(wanted.in_forest(eye, aim))])
			var length := eye.distance_to(aim)
			var hit: Dictionary = main.get_viewport().get_world_3d().direct_space_state.intersect_ray(
					PhysicsRayQueryParameters3D.create(eye, eye + (aim - eye) * ((length - 3.0) / length), 1))
			if not hit.is_empty():
				print("WANTED: heli ray hits %s at %.0f m of %.0f, %.1f m above ground" % [str((hit["collider"] as Node).name),
						eye.distance_to(hit["position"]), length, Origin.to_map(hit["position"]).y - terrain.height_at(Origin.to_map(hit["position"]).x, Origin.to_map(hit["position"]).z)])
			_check("it sees you", wanted.contact(), "")
	if _at(66.0, "shoot"):
		marks["heat"] = float(wanted.heat)
		if not police.heli.is_empty():
			_hit(police, police.heli["body"], 2000.0)
	if _at(67.0, "shot"):
		_check("shot down, it falls", not police.heli.is_empty() and bool(police.heli["falling"]), "")
		_check("shooting it is a crime", float(wanted.heat) > float(marks.get("heat", 0.0)) and _logged("destroy_police") > 0,
				"heat %.1f -> %.1f" % [float(marks.get("heat", 0.0)), float(wanted.heat)])
	if _at(96.0, "second"):
		_check("another comes while still wanted", int(police.stats["helis"]) >= 2 and not police.heli.is_empty() \
				and not bool(police.heli["falling"]), "%d helicopters" % int(police.stats["helis"]))
		wanted.clear()
	if _at(100.0, "leaving"):
		_check("it leaves when the level clears", police.heli.is_empty() or bool(police.heli["leaving"]), "")


## Why each police car near you does or does not see you (a print).
func _why_unseen() -> void:
	var aim: Vector3 = fire.target()["position"]
	var space: PhysicsDirectSpaceState3D = main.get_viewport().get_world_3d().direct_space_state
	for unit in wanted.units():
		if str(unit["cls"]) != "police":
			continue
		var eye: Vector3 = unit["eye"]
		var length := eye.distance_to(aim)
		var hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, eye + (aim - eye) * ((length - 3.0) / length), 1))
		print("WANTED: police %s %.0f m: terrain %s, hit %s, forest %s" % [str(unit["key"]), length,
				str(fire.clear_line(eye, aim)), str((hit["collider"] as Node).name) if not hit.is_empty() else "-",
				str(wanted.in_forest(eye, aim))])


## Open ground near `near` (once the town round it has loaded): no
## building between it and a helicopter's height on any side.
func _open_spot(near: Vector2) -> Vector3:
	for attempt in 300:
		var angle := float(attempt) * 0.83
		var spot := near + Vector2(cos(angle), sin(angle)) * float(attempt) * 6.0
		if not sites._drivable(spot):
			continue
		var at := Vector3(spot.x, terrain.height_at(spot.x, spot.y) + 1.0, spot.y)
		var clear := true
		for side in 8:
			var way := Vector2.RIGHT.rotated(side * TAU / 8.0) * 320.0
			var eye := Origin.to_world(Vector3(spot.x + way.x, at.y + 110.0, spot.y + way.y))
			if wanted.behind_building(eye, Origin.to_world(at)) or not fire.clear_line(eye, Origin.to_world(at)):
				clear = false
				break
		if clear:
			print("WANTED: open ground at %s" % str(spot.round()))
			return at
	return you


func _sight() -> void:
	if not _at(15.0, "look"):
		return
	# A building: a ray across town that hits one, eye and you 1.5 m up.
	var space: PhysicsDirectSpaceState3D = main.get_viewport().get_world_3d().direct_space_state
	var found := false
	var base := Vector2(you.x, you.z)
	for attempt in 400:
		var angle := float(attempt) * 0.61
		var middle := base + Vector2(cos(angle), sin(angle)) * (30.0 + float(attempt) * 1.5)
		var across := Vector2.RIGHT.rotated(float(attempt) * 1.3)
		var a := middle - across * 45.0
		var b := middle + across * 45.0
		var eye := Origin.to_world(Vector3(a.x, terrain.height_at(a.x, a.y) + 1.5, a.y))
		var spot := Vector3(b.x, terrain.height_at(b.x, b.y) + 1.5, b.y)
		var hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, Origin.to_world(spot), 1))
		if hit.is_empty() or not str((hit["collider"] as Node).name).begins_with("Buildings"):
			continue
		if not fire.clear_line(eye, Origin.to_world(spot)):
			continue
		found = true
		you = spot
		_hold(0.0)
		wanted.set("_aim", fire._find_target())
		var unit := {"key": "look", "cls": "police", "sensor": "police", "at": Origin.to_map(eye), "eye": eye}
		var hidden: bool = not wanted._sees(unit)
		wanted.cover = false
		var seen: bool = wanted._sees(unit)
		wanted.cover = true
		_check("a building hides you", hidden, "eye %s you %s" % [str(Origin.to_map(eye).round()), str(spot.round())])
		_check("seen there with cover off", seen, "")
		break
	if not found:
		_check("found a building to hide behind", false, "")
	# Thick forest: a dense square with dense ones round it.
	var forest: Node = terrain.forest
	var tiles: Dictionary = forest.get("_tiles")
	var best := Vector2i.ZERO
	var best_count := -1
	for key in tiles:
		var tile: Vector2i = key
		var total := 0
		for dx in [-1, 0, 1]:
			for dz in [-1, 0, 1]:
				total += int((tiles.get(tile + Vector2i(dx, dz), Vector2i.ZERO) as Vector2i).y)
		var lowest := 999
		for dx in [-1, 0, 1]:
			lowest = mini(lowest, int((tiles.get(tile + Vector2i(dx, 0), Vector2i.ZERO) as Vector2i).y))
		if lowest >= Wanted.COVER_DENSE and total > best_count:
			best_count = total
			best = tile
	if best_count < 0:
		_check("found thick forest", false, "")
		return
	var centre := (Vector2(best) + Vector2(0.5, 0.5)) * MapInfo.TILE
	var from := centre + Vector2(MapInfo.TILE * 1.4, 0.0)
	var spot := Vector3(centre.x - MapInfo.TILE * 0.3, terrain.height_at(centre.x - MapInfo.TILE * 0.3, centre.y) + 1.5, centre.y)
	var eye := Origin.to_world(Vector3(from.x, terrain.height_at(from.x, from.y) + 2.0, from.y))
	you = spot
	_hold(0.0)
	wanted.set("_aim", fire._find_target())
	var unit := {"key": "look2", "cls": "police", "sensor": "police", "at": Origin.to_map(eye), "eye": eye}
	var terrain_clear: bool = fire.clear_line(eye, Origin.to_world(spot))
	var hidden: bool = not wanted._sees(unit)
	_check("thick forest hides you", hidden, "%d trees round, terrain clear %s" % [best_count, str(terrain_clear)])
	wanted.cover = false
	var bare: bool = wanted._sees(unit)
	wanted.cover = true
	_check("seen through it with cover off", bare or not terrain_clear, "")
	var thin := Vector3.ZERO
	var plain := false
	for attempt in 300:
		var p := base + Vector2(cos(attempt * 0.7), sin(attempt * 0.7)) * (200.0 + attempt * 6.0)
		var q := p + Vector2(250.0, 0.0)
		var none := true
		for step in 12:
			var r := p.lerp(q, step / 11.0)
			if int(forest.trees_in_tile(r.x, r.y)) >= Wanted.COVER_DENSE:
				none = false
		if not none:
			continue
		var e := Origin.to_world(Vector3(q.x, terrain.height_at(q.x, q.y) + 2.0, q.y))
		var y := Vector3(p.x, terrain.height_at(p.x, p.y) + 1.5, p.y)
		if not fire.clear_line(e, Origin.to_world(y)) or wanted.behind_building(e, Origin.to_world(y)):
			continue
		you = y
		_hold(0.0)
		wanted.set("_aim", fire._find_target())
		plain = wanted._sees({"key": "look3", "cls": "police", "sensor": "police", "at": Origin.to_map(e), "eye": e})
		print("WANTED: open look %.0f m, mode %s, building %s, forest %s, aim %s" % [e.distance_to(Origin.to_world(y)),
				str(wanted.mode()), str(wanted.behind_building(e, Origin.to_world(y))), str(wanted.in_forest(e, Origin.to_world(y))),
				str(wanted.get("_aim").get("position"))])
		thin = y
		break
	_check("open ground does not hide you", plain, str(thin.round()))


func _peaceful() -> void:
	if _units_of("ground").size() > 0 and _states("ground").has("observe"):
		marks["observed"] = true
	if _at(34.0, "end"):
		_check("level stayed 0", highest == 0, "highest %d" % highest)
		_check("nobody fired", int(fire.stats["rounds"]) == rounds_at and int(fire.stats["missiles"]) == missiles_at,
				"%d rounds, %d missiles" % [int(fire.stats["rounds"]) - rounds_at, int(fire.stats["missiles"]) - missiles_at])
		_check("ground units saw you and only watched", marks.has("observed"), str(_states("ground")))
		_check("no unit hostile", not _any_hostile("ground") and not _any_hostile("air") and not _any_hostile("aa"), "")


func _ground() -> void:
	if _at(3.0, "attack"):
		var tank := _unit("carrier")
		_hit(sites, tank["body"], 300.0)
	if _at(4.0, "after attack"):
		_check("level rose to 1 or more", int(wanted.level) >= 1, "level %d" % int(wanted.level))
		_check("domain is ground", wanted.domains.has("ground"), str(wanted.domains.keys()))
	if _at(14.0, "fired"):
		_check("site's units are after you", _count_hostile("ground") >= 3, str(_states("ground")))
		_check("they fired", int(fire.stats["rounds"]) > rounds_at, "%d rounds" % (int(fire.stats["rounds"]) - rounds_at))
		_check("jets stay out at level %d" % int(wanted.level), not _any_hostile("air"), str(_states("air")))
	if _at(16.0, "destroy"):
		for kind in ["tank", "carrier", "truck"]:
			var vehicle := _unit(kind)
			if not vehicle.is_empty():
				_hit(sites, vehicle["body"], 1.0e6)
	if _at(17.0, "level 3"):
		_check("destroying three takes it to 3", int(wanted.level) >= 3, "level %d heat %.1f" % [int(wanted.level), float(wanted.heat)])
	if _at(40.0, "jets"):
		_check("jets join at level 3", _any_hostile("air"), str(_states("air")))
		_check("a ground convoy was sent", _logged("ground convoy") > 0, "%d convoys" % _logged("ground convoy"))
	if _at(59.0, "end"):
		_check("level held while seen", int(wanted.level) >= 3, "level %d" % int(wanted.level))


func _aircraft() -> void:
	if _at(5.0, "calm"):
		_check("jets watch, not hostile, before anything", not _any_hostile("air") and int(wanted.level) == 0, str(_states("air")))
	if _at(6.0, "attack jet"):
		var list: Array = jets.get("_jets")
		if not list.is_empty():
			_hit(jets, list[0]["body"], 50.0)
	if _at(7.0, "after"):
		_check("a crime in the air is level 2 at once", int(wanted.level) >= 2, "level %d" % int(wanted.level))
		_check("domain is air", wanted.domains.has("air"), str(wanted.domains.keys()))
	if _at(20.0, "jets after you"):
		_check("jets after you", _count_hostile("air") >= 2, str(_states("air")))
		_check("ground units below stay out", not _any_hostile("ground"), str(_states("ground")))
		_check("SAMs stay out", not _any_hostile("aa"), str(_states("aa")))
	if _at(22.0, "attack ground from the air"):
		var carrier := _unit("carrier")
		if not carrier.is_empty():
			_hit(sites, carrier["body"], 200.0)
		missiles_at = int(fire.stats["missiles"])
	if _at(23.0, "aa"):
		_check("attacking the ground from the air: ground_air", wanted.domains.has("ground_air"), str(wanted.domains.keys()))
	if _at(50.0, "sam"):
		_check("the SAM launcher joins", _any_hostile("aa"), str(_states("aa")))
		_check("a SAM was fired, or jets fired", int(fire.stats["missiles"]) > missiles_at or int(fire.stats["rounds"]) > rounds_at,
				"%d missiles, %d rounds" % [int(fire.stats["missiles"]) - missiles_at, int(fire.stats["rounds"]) - rounds_at])


func _naval() -> void:
	if _at(6.0, "patrol"):
		_check("warships patrol the lake", _units_of("naval").size() >= 2, "%d ships" % _units_of("naval").size())
		_check("you are on the water", str(wanted.mode()) == "naval", str(wanted.mode()))
	if _at(7.0, "close in"):
		# Within gun range of the nearest patrol boat, as you would be.
		var boat := _unit("patrol_boat", true)
		if not boat.is_empty():
			var at: Vector3 = boat["at"]
			for step in 36:
				var angle := float(step) * TAU / 36.0
				var spot := Vector2(at.x, at.z) + Vector2(cos(angle), sin(angle)) * 1200.0
				if sites._sailable(spot):
					you = Vector3(spot.x, MapInfo.LAKE_Y + 0.5, spot.y)
					break
	if _at(8.0, "attack"):
		var boat := _unit("patrol_boat", true)
		if not boat.is_empty():
			_hit(sites, boat["body"], 300.0)
			marks["boat"] = boat["key"]
	if _at(9.0, "after"):
		_check("level rose", int(wanted.level) >= 1, "level %d" % int(wanted.level))
		_check("domain is naval", wanted.domains.has("naval"), str(wanted.domains.keys()))
	if _at(45.0, "naval"):
		_check("warships after you", _any_hostile("naval"), str(_states("naval")))
		_check("they fired", int(fire.stats["rounds"]) > rounds_at, "%d rounds" % (int(fire.stats["rounds"]) - rounds_at))
		_check("no ground forces", not _any_hostile("ground") and not _any_hostile("guard"), str(_states("ground")))
		var closest := INF
		for unit in _units_of("naval"):
			closest = minf(closest, Vector2(unit["at"].x, unit["at"].z).distance_to(Vector2(you.x, you.z)))
		print("WANTED: nearest warship %.0f m" % closest)


func _civilian() -> void:
	# This one is about who responds, not about hiding: since Build 53 the
	# town's buildings hide you from police cars in the streets round you
	# (the sight scenario tests that), so cover is off here.
	if _at(0.0, "no cover"):
		wanted.cover = false
	if _at(4.0, "wreck"):
		Wanted.by_player += 1
		wanted.report("wreck_car", "car_a", Origin.to_world(you))
		wanted.report("hit_car", "car_b", Origin.to_world(you))
		Wanted.by_player -= 1
	if _at(5.0, "after"):
		_check("level 1 or 2 for a wrecked car", int(wanted.level) in [1, 2], "level %d" % int(wanted.level))
		_check("domain is civil", wanted.domains.has("civil"), str(wanted.domains.keys()))
	if _at(30.0, "police"):
		_check("police after you", _any_hostile("police"), str(_states("police")))
		_check("military stays out", not _any_hostile("ground"), str(_states("ground")))
	if _at(32.0, "rampage"):
		Wanted.by_player += 1
		for index in 6:
			wanted.report("wreck_car", "car_%d" % index, Origin.to_world(you))
		Wanted.by_player -= 1
	if _at(33.0, "level 4"):
		_check("a rampage takes it to 4", int(wanted.level) >= 4, "level %d" % int(wanted.level))
	if _at(60.0, "army"):
		_check("the military joins at level 4", _any_hostile("ground"), str(_states("ground")))
		_check("police were sent", _logged("police cars") > 0 or _units_of("police").size() > 0,
				"%d dispatches, %d cars" % [_logged("police cars"), _units_of("police").size()])


func _trespass() -> void:
	if _at(6.0, "outside"):
		_check("level 0 outside the fence", int(wanted.level) == 0, "level %d" % int(wanted.level))
		_check("the garrison is out", int(base.garrison()) >= 15, "%d" % int(base.garrison()))
	if _at(7.0, "in"):
		you = _base_ground(Vector2(0.0, 380.0))
	if _at(7.6, "level 3"):
		_check("through the gate: level 3 at once", int(wanted.level) == 3, "level %d" % int(wanted.level))
		_check("domain is restricted", wanted.domains.has("restricted"), str(wanted.domains.keys()))
		marks["heat"] = float(wanted.heat)
	if _at(14.0, "out"):
		you = _base_ground(Vector2(0.0, 700.0))
	if _at(18.0, "in again"):
		you = _base_ground(Vector2(0.0, 380.0))
	if _at(19.0, "no retrigger"):
		_check("in again does not raise it", int(wanted.level) == 3 and _logged("crime restricted") == 1,
				"level %d, %d raises" % [int(wanted.level), _logged("crime restricted")])
	if _at(20.0, "leave"):
		you = _base_ground(Vector2(0.0, 900.0))
	if _at(30.0, "guards"):
		_check("guards are after you", _any_hostile("guard"), str(_states("guard")))
	if _at(40.0, "persists"):
		_check("level stays after leaving", int(wanted.level) >= 2, "level %d" % int(wanted.level))
		_check("the base's soldiers fired", int(fire.stats["rounds"]) > rounds_at, "%d rounds" % (int(fire.stats["rounds"]) - rounds_at))


func _escalate() -> void:
	if _at(4.0, "garrison"):
		_check("the garrison is out", int(base.garrison()) >= 15, "%d" % int(base.garrison()))
		_check("inside the fence: level 3", int(wanted.level) == 3, "level %d" % int(wanted.level))
	if _at(8.0, "hangar"):
		_hit(base, base.piece_body("Hangar 1"), 3000.0)
		_hit(base, base.piece_body("Barracks A"), 5000.0)
	if _at(9.0, "level 4"):
		_check("attacking the base: level 4", int(wanted.level) >= 4, "level %d heat %.1f" % [int(wanted.level), float(wanted.heat)])
	if _at(12.0, "more"):
		for building in ["Hangar 2", "Headquarters", "Control tower"]:
			_hit(base, base.piece_body(building), 20000.0)
	if _at(13.0, "level 5"):
		_check("destroying it: level 5", int(wanted.level) == 5, "level %d heat %.1f" % [int(wanted.level), float(wanted.heat)])
		_check("buildings came down", bool(base.pieces()["Headquarters"][1]), "")
	if _at(40.0, "response"):
		_check("the garrison is after you", _count_hostile("guard") >= 8, str(_states("guard")))
		_check("the garrison fired", int(fire.stats["rounds"]) > rounds_at, "%d rounds" % (int(fire.stats["rounds"]) - rounds_at))
		_check("jets scrambled from the base", _logged("jets") > 0 or _units_of("air").size() > 0,
				"%d jets" % _units_of("air").size())
		_check("the base's tanks are after you", _any_hostile("ground"), str(_states("ground")))
	if _at(69.0, "held"):
		_check("level does not drop inside the fence", int(wanted.level) == 5, "level %d" % int(wanted.level))


func _airspace() -> void:
	var flat := Vector2(you.x, you.z).distance_to(MilitaryBase.CENTRE)
	if flat > 3000.0 + 300.0 and int(wanted.level) > 0:
		marks["early"] = true
	if flat < 2900.0 and not marks.has("in"):
		marks["in"] = clock
	if marks.has("in") and clock - float(marks["in"]) > 0.5 and not steps_done.has("in check"):
		steps_done["in check"] = true
		_check("no level before the airspace", not marks.has("early"), "")
		_check("entering protected airspace: level 2", int(wanted.level) == 2, "level %d" % int(wanted.level))
		_check("domain is airspace", wanted.domains.has("airspace"), str(wanted.domains.keys()))
	if flat < 700.0 and not marks.has("over"):
		marks["over"] = clock
		# Down low over the fence.
		you.y = terrain.height_at(you.x, you.z) + 300.0
		you_velocity = Vector3(0.0, 0.0, -60.0)
	if MilitaryBase.fence_polygon().size() > 0 and Geometry2D.is_point_in_polygon(Vector2(you.x, you.z), MilitaryBase.fence_polygon()) \
			and not marks.has("fence"):
		marks["fence"] = clock
	if marks.has("fence") and clock - float(marks["fence"]) > 0.5 and not steps_done.has("over check"):
		steps_done["over check"] = true
		_check("low over the fence: level 3", int(wanted.level) == 3, "level %d" % int(wanted.level))
	if _at(48.0, "defence"):
		_check("air defences after you", _any_hostile("aa"), str(_states("aa")))
		_check("jets after you", _any_hostile("air") or _logged("jets") > 0, str(_states("air")))


func _escape() -> void:
	if _at(3.0, "crime"):
		for kind in ["tank", "carrier"]:
			var vehicle := _unit(kind)
			if not vehicle.is_empty():
				_hit(sites, vehicle["body"], 1.0e6)
	if _at(4.0, "level"):
		_check("level 2 to start", int(wanted.level) == 2, "level %d" % int(wanted.level))
	if _at(10.0, "away"):
		# A few kilometres off, behind a hill from every unit (or else far).
		you = _hidden_spot()
		marks["away"] = clock
	if _at(16.0, "search"):
		var states := _states("ground")
		_check("the units search the last-known spot", states.has("search") or states.has("investigate"), str(states))
		_check("the stars blink: searching", bool(wanted.searching), "")
	if int(wanted.level) == 1 and not marks.has("one"):
		marks["one"] = clock
	if int(wanted.level) == 0 and marks.has("away") and not marks.has("zero"):
		marks["zero"] = clock
	if _at(89.0, "end"):
		_check("dropped to 1 first", marks.has("one"), "at %.0f s out of sight" % (float(marks.get("one", 0.0)) - float(marks.get("away", 0.0))))
		_check("then to 0", marks.has("zero"), "at %.0f s out of sight" % (float(marks.get("zero", 0.0)) - float(marks.get("away", 0.0))))
		_check("units went back to patrol", not _any_hostile("ground"), str(_states("ground")))


func _blimp() -> void:
	if _at(4.0, "spawn"):
		var list: Array = blimps.air_targets()
		if list.is_empty():
			blimps.call("_add_blimp", you + Vector3(800.0, 0.0, 0.0)) if blimps.has_method("_add_blimp") else null
		list = blimps.air_targets()
		_check("a blimp is up", not list.is_empty(), "%d" % list.size())
	if _at(6.0, "shoot"):
		for blimp in blimps.get("_blimps"):
			_hit(blimps, blimp["body"], 1.0e6)
			break
	if _at(7.0, "level"):
		_check("shooting down a blimp: level 2", int(wanted.level) >= 2, "level %d" % int(wanted.level))
		_check("domain is air", wanted.domains.has("air"), str(wanted.domains.keys()))


# --- Reporting ------------------------------------------------------------------------

func _report() -> void:
	print("WANTED: t=%4.0f level %d heat %5.1f %s seen %s searching %s escape %.0f | ground %s guard %s aa %s air %s naval %s police %s | rounds %d missiles %d" % [
			clock, int(wanted.level), float(wanted.heat), str(wanted.mode()), str(wanted.contact()), str(wanted.searching),
			float(wanted.escape_left()), str(_states("ground")), str(_states("guard")), str(_states("aa")), str(_states("air")),
			str(_states("naval")), str(_states("police")), int(fire.stats["rounds"]) - rounds_at,
			int(fire.stats["missiles"]) - missiles_at])


func _finish() -> void:
	var failed := 0
	for item in checks:
		if not bool(item[1]):
			failed += 1
	print("WANTED: log:")
	for item in wanted.history:
		print("WANTED:   %6.1f %s" % [float(item[0]), str(item[1])])
	print("WANTED: RESULT %s %s (%d checks, %d failed)" % [scenario, "PASS" if failed == 0 and not checks.is_empty() else "FAIL",
			checks.size(), failed])
	quit()
