extends SceneTree
## Tests for the enemies that fight back (enemy_jets.gd, enemy_fire.gd and
## ground_targets.gd's weapons):
##     godot --headless --path . -s tools/enemy_test.gd -- <mode> [J-27.json]
## missiles: each missile against a stand-in flying straight, and breaking
##   at 8 g as it closes, from the tail, the beam and head on; flown by
##   enemy_fire.gd's own steering, without the world (quick).
## jetai: three Su-47s (ENEMY_KIND, ENEMY_N) after a stand-in flying circles
##   at 4 g: how close they get, how long they hold a gun solution, how many
##   rounds pass within 10 m, and that none fly into the ground.
## dogfight: you in the J-27 at 2.5 km, flying straight and level, and a
##   flight of three MiG-29s (ENEMY_N, ENEMY_KIND) coming at you head on:
##   locks, launches, hits and what it costs the J-27. dodge: the same, but
##   the test pilot breaks hard into each missile as it comes within 1.5 km.
## sam: you in the J-27 at 1 km flying past a site with a missile launcher
##   4 km off: the lock, the launch, the missile. samdodge: breaking into it.
## ground: you on foot 1.2 km from a site: the carriers and the tank shoot.
## aggro: you on foot, a pair of MiG-29s patrolling near: they leave you
##   alone, until the site near them is wiped out; then they make gun runs.
## ignore: a stand-in for a car of yours on the ground 2 km from the pad,
##   with a pair of jets about: they leave it alone; then it takes off (300 m
##   up) and they come for it.
## fight: dogfight, but the test pilot fights back: it lets the four homing
##   missiles go (RB) once the radar sees the flight, then goes after the
##   nearest jet with the guns, breaking into missiles as in dodge.
## guns: you in the J-27 at 2.5 km, a MiG-29 put 500 m ahead on the line of
##   its guns (not fighting back); B held: the guns bring it down.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const EnemyFire = preload("res://scripts/enemy_fire.gd")
const EnemyJets = preload("res://scripts/enemy_jets.gd")
const GroundTargets = preload("res://scripts/ground_targets.gd")
const Blimps = preload("res://scripts/blimps.gd")
const Wanted = preload("res://scripts/wanted.gd")

var main: Node
var mode := "missiles"
var file := "saves/J-27.json"
var frame := 0
var clock := 0.0
var spawner: Node
var grid: Node
var fire: Node
var jets: Node
var sites: Node
var player: Node3D
var body: RigidBody3D
var start_parts := 0
var lost_parts: Dictionary = {}
var report_timer := 0.0
var duration := 60.0
var cruise := 220.0
var height := 2500.0
var heading := Vector3.FORWARD
var stand_in := {}                # the stand-in's state: position (map), velocity
var circle_g := 4.0
var near_rounds := 0
var gun_time := 0.0
var closest := INF
var site_id := -1
var wiped := false
var hp_start := 100.0
var breaking := 0.0
var break_side := 1.0
var reversed := false
var summary: Dictionary = {}


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	for arg in args:
		if arg.ends_with(".json"):
			file = arg
		elif arg in ["missiles", "jetai", "dogfight", "dodge", "sam", "samdodge", "ground", "aggro", "ignore", "guns", "fight"]:
			mode = arg
	if mode == "missiles":
		_missile_matrix()
		quit()
		return
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


# --- The missile matrix ----------------------------------------------------------------

## A missile against a stand-in, flown by enemy_fire.gd's own _steer with the
## stand-in moved alongside. Returns [result, time, closest m, missile speed, why lost].
func _fly_one(kind: String, missile_at: Vector3, missile_velocity: Vector3, target_at: Vector3, target_velocity: Vector3,
		break_at: float, g: float) -> Array:
	var node: Node = EnemyFire.new()
	var spec: Dictionary = EnemyFire.MISSILES[kind]
	missile_velocity = EnemyFire.lead_launch(kind, missile_at, missile_velocity,
			{"kind": "test", "position": target_at, "velocity": target_velocity})
	var missile := {"kind": kind, "at": missile_at, "velocity": missile_velocity, "accel": Vector3.ZERO, "age": 0.0,
			"lost": false, "done": false, "over": 0.0, "notched": 0.0, "why": "", "closest": INF, "closing": 0.0,
			"distance": INF, "decoy": {}, "seen_decoys": {}}
	var dt := 1.0 / 240.0
	var t_at := target_at
	var t_velocity := target_velocity
	var nearest := INF
	var breaking_now := false
	while float(missile["age"]) < float(spec["life"]):
		var gap: float = (t_at - (missile["at"] as Vector3)).length()
		nearest = minf(nearest, gap)
		if gap <= float(spec["fuse"]) and float(missile["age"]) >= EnemyFire.ARM_TIME:
			node.free()
			return ["HIT", float(missile["age"]), gap, (missile["velocity"] as Vector3).length(), ""]
		if gap < break_at or (break_at < 0.0 and gap < 2000.0):
			breaking_now = true
		if breaking_now:
			# A level turn across the line to the missile, held at g; a jink
			# turns the other way as it comes within -break_at.
			var forward := t_velocity.normalized()
			var line := (t_at - (missile["at"] as Vector3)).normalized()
			var side := forward.cross(Vector3.UP).normalized()
			if side.dot(line) < 0.0:
				side = -side
			if break_at < 0.0 and gap < -break_at:
				if not missile.has("reversed"):
					missile["reversed"] = side.dot(t_velocity.normalized().cross(Vector3.UP)) > 0.0
				side = -forward.cross(Vector3.UP).normalized() if bool(missile["reversed"]) else forward.cross(Vector3.UP).normalized()
			t_velocity += side * g * 9.81 * dt
			t_velocity = t_velocity.normalized() * target_velocity.length()
		t_at += t_velocity * dt
		var aim := {"kind": "test", "position": t_at, "velocity": t_velocity, "airborne": true, "radius": 0.0}
		node._steer(missile, aim, dt)
		missile["at"] = (missile["at"] as Vector3) + (missile["velocity"] as Vector3) * dt
		missile["age"] = float(missile["age"]) + dt
	node.free()
	return ["miss", float(missile["age"]), nearest, (missile["velocity"] as Vector3).length(), str(missile["why"])]


const BREAKS := [0.0, 400.0, 800.0, 1200.0, 2000.0, 1.0e9, -500.0]


func _missile_matrix() -> void:
	Origin.offset = Vector3.ZERO
	var cases := {
		"R-73": [1000.0, 2000.0, 3500.0],
		"R-77": [3000.0, 6000.0, 10000.0],
	}
	var hits := 0
	var runs := 0
	for kind in cases:
		for aspect in ["tail", "beam", "head"]:
			for distance in cases[kind]:
				var line := "MISSILE: %s %-4s %5.1f km |" % [kind, aspect, float(distance) / 1000.0]
				for break_at in BREAKS:
					var t_velocity: Vector3 = {"tail": Vector3(0, 0, -250), "beam": Vector3(250, 0, 0), "head": Vector3(0, 0, 250)}[aspect]
					var result := _fly_one(kind, Vector3(0, 3000, 0), Vector3(0, 0, -250), Vector3(0, 3000, -float(distance)),
							t_velocity, break_at, 8.0)
					runs += 1
					if result[0] == "HIT":
						hits += 1
					line += "  %s %s%s" % [_break_name(break_at),
							"HIT" if result[0] == "HIT" else "miss %dm" % int(result[2]),
							"" if str(result[4]) == "" else " (%s)" % result[4]]
				print(line)
	for distance in [3000.0, 5000.0, 8000.0]:
		var line := "MISSILE: SAM  beam %5.1f km |" % (distance / 1000.0)
		for break_at in BREAKS:
			var up := Vector3(distance, 1500.0, 0.0).normalized()
			var result := _fly_one("SAM", Vector3.ZERO, up * 45.0, Vector3(distance, 1500.0, 0.0), Vector3(0, 0, -250),
					break_at, 8.0)
			runs += 1
			if result[0] == "HIT":
				hits += 1
			line += "  %s %s%s" % [_break_name(break_at),
					"HIT" if result[0] == "HIT" else "miss %dm" % int(result[2]),
					"" if str(result[4]) == "" else " (%s)" % result[4]]
		print(line)
	# The notch: a SAM after a stand-in flying square across its path.
	var notch := _fly_one("SAM", Vector3.ZERO, Vector3(0.6, 0.8, 0.0) * 45.0, Vector3(5000.0, 1500.0, 0.0),
			Vector3(0, 0, -250), 0.0, 0.0)
	print("MISSILE: SAM fired at a stand-in flying square across it 5 km off: %s (%s)" % [notch[0], notch[4]])
	print("MISSILE: %d of %d hit" % [hits, runs])


static func _break_name(break_at: float) -> String:
	if break_at == 0.0:
		return "straight"
	if break_at < 0.0:
		return "jink@%dm" % int(-break_at)
	return "at launch" if break_at > 1.0e8 else "break@%dm" % int(break_at)


# --- The world tests ------------------------------------------------------------------

func _process(delta: float) -> bool:
	if main == null:
		return true
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
		player = main.get_node("Player")
		fire = main.get_node("EnemyFire")
		jets = main.get_node("EnemyJets")
		sites = main.get_node("GroundTargets")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		_set_up()
	if frame <= 16:
		player.forget_motion()
		return false
	clock += delta
	_run(delta)
	report_timer -= delta
	if report_timer <= 0.0:
		report_timer = 2.0
		_report()
	if clock >= duration:
		_finish()
		return true
	return false


func _set_up() -> void:
	# These test the units' own weapons and the old rules (fire on sight,
	# jets roused by a wiped-out site): the wanted system off, unless
	# WANTED=1 (tools/wanted_test.gd tests it).
	Wanted.enabled = OS.get_environment("WANTED") == "1"
	EnemyJets.enabled = true
	EnemyFire.enabled = true
	Blimps.enabled = false
	sites.clear()
	sites.set("_waiting", 1.0e9)   # no sites of their own: the test puts them down
	jets.clear()
	jets.set("_waiting", 1.0e9)   # no flights of their own: the test puts them up
	var weather: Node = main.get_node("Weather")
	weather.wind_override = 0.0
	weather.gust = 0.0
	var kind := OS.get_environment("ENEMY_KIND")
	var count := int(OS.get_environment("ENEMY_N")) if OS.get_environment("ENEMY_N") != "" else 3
	var here := Origin.to_map(player.global_position)
	match mode:
		"jetai":
			duration = 70.0
			stand_in = {"position": here + Vector3(0, 2000, -2000), "velocity": Vector3(250, 0, 0)}
			EnemyFire.test_target = stand_in.duplicate()
			jets.add_flight(here + Vector3(0, 2500, -9000), PI, count, false, kind if kind != "" else "Su-47")
		"dogfight", "dodge", "fight":
			duration = float(OS.get_environment("ENEMY_TIME")) if OS.get_environment("ENEMY_TIME") != "" else 90.0
			_board(Vector3(0, height, 0), Vector3(0, 0, -1))
			var at := Origin.to_map(body.global_position)
			jets.add_flight(at + Vector3(0, 0, -7000), PI, count, false, kind if kind != "" else "MiG-29")
		"sam", "samdodge":
			duration = 50.0
			height = 1000.0
			var spot := _site_spot(Vector2(here.x, here.z), 4000.0)
			site_id = sites.add_site(spot, 4)
			print("ENEMY: site %d at %s, %d vehicles" % [site_id, str(spot.round()), sites.vehicle_count()])
			# Up over the pad, flying along a line that passes 3 km from it.
			var toward := (spot - Vector2(here.x, here.z))
			var way := toward.normalized().rotated(asin(3000.0 / maxf(toward.length(), 3001.0)))
			_board(Vector3(0.0, height + float(main.get_node("Terrain").height_at(here.x, here.z)), 0.0), Vector3(way.x, 0.0, way.y))
		"ground":
			duration = 40.0
			# A site with a spot 1.2 km off and no hill between them.
			var terrain: Node = main.get_node("Terrain")
			var spot := Vector2.ZERO
			var to := Vector2.ZERO
			var found := false
			for ring in 8:
				for attempt in 16:
					var angle := float(attempt) * TAU / 16.0 + float(ring) * 0.3
					var candidate := Vector2(here.x, here.z) + Vector2(cos(angle), sin(angle)) * (2500.0 + 500.0 * float(ring))
					if not sites._drivable(candidate) or not sites._clear_of_places(candidate):
						continue
					var middle := Vector3(candidate.x, float(terrain.height_at(candidate.x, candidate.y)) + 3.0, candidate.y)
					for side in 24:
						var turn := float(side) * TAU / 24.0
						var place := candidate + Vector2(cos(turn), sin(turn)) * 1200.0
						var place_3d := Vector3(place.x, float(terrain.height_at(place.x, place.y)) + 0.5, place.y)
						if sites._drivable(place) and fire.clear_line(Origin.to_world(middle + Vector3.DOWN), Origin.to_world(place_3d)):
							spot = candidate
							to = place
							found = true
							break
					if found:
						break
				if found:
					break
			site_id = sites.add_site(spot, 6)
			var ground_y: float = terrain.height_at(to.x, to.y)
			player.teleport(Origin.to_world(Vector3(to.x, ground_y + 1.0, to.y)), 0.0)
			print("ENEMY: you on foot 1.2 km from site %d (%d vehicles)%s" % [site_id, sites.vehicle_count(),
					"" if found else " (no clear line found)"])
		"aggro":
			duration = 80.0
			var spot := _site_spot(Vector2(here.x, here.z), 2500.0)
			site_id = sites.add_site(spot, 4)
			# You on foot 1.2 km from the pad toward the site: out of the safe zone.
			var terrain: Node = main.get_node("Terrain")
			var stand := Vector2(here.x, here.z) + (spot - Vector2(here.x, here.z)).normalized() * 1200.0
			for attempt in 24:
				if sites._drivable(stand):
					break
				stand = Vector2(here.x, here.z) + (spot - Vector2(here.x, here.z)).normalized().rotated(0.3 * attempt) * 1200.0
			player.teleport(Origin.to_world(Vector3(stand.x, float(terrain.height_at(stand.x, stand.y)) + 1.0, stand.y)), 0.0)
			jets.add_flight(Vector3(spot.x, 0.0, spot.y) + Vector3(0, 2500, -6000), PI * 0.5, 2, false, "MiG-29")
			print("ENEMY: you on foot 1.2 km from the pad, a site 2.5 km off, a pair of MiG-29s 6 km beyond it")
		"guns":
			duration = 12.0
			EnemyFire.enabled = false
			_board(Vector3(0, height, 0), Vector3(0, 0, -1))
		"ignore":
			duration = 40.0
			var terrain: Node = main.get_node("Terrain")
			var spot := _site_spot(Vector2(here.x, here.z), 2000.0)
			var ground_y: float = terrain.height_at(spot.x, spot.y)
			stand_in = {"position": Vector3(spot.x, ground_y + 1.5, spot.y), "velocity": Vector3(12, 0, 0), "airborne": false}
			EnemyFire.test_target = stand_in.duplicate()
			jets.add_flight(Vector3(spot.x, ground_y + 2000.0, spot.y - 4000.0), PI, 2, false, "MiG-29")
			print("ENEMY: a stand-in car 2 km from the pad, a pair of MiG-29s 4 km off")
	hp_start = float(player.hp)


## A drivable spot about `distance` m from map point `from` (x, z), clear of the towns.
func _site_spot(from: Vector2, distance: float) -> Vector2:
	for attempt in 256:
		var angle := float(attempt) * 0.7
		var spot := from + Vector2(cos(angle), sin(angle)) * distance * (1.0 + float(attempt / 32) * 0.15)
		var all_clear := true
		for offset in [Vector2.ZERO, Vector2(60, 0), Vector2(-60, 0), Vector2(0, 60), Vector2(0, -60)]:
			if not sites._drivable(spot + offset):
				all_clear = false
		if all_clear and sites._clear_of_places(spot):
			return spot
	return from + Vector2(distance, 0.0)


## Loads the J-27, sits you in it and puts it at map point `at` (y: the
## height over the ground there when `over_ground`), flying along `way` at
## the cruise speed; or on the pad, still, with `parked`.
func _board(at: Vector3, way: Vector3, over_ground := false, parked := false) -> void:
	DirAccess.copy_absolute(ProjectSettings.globalize_path("res://" + file) if not file.begins_with("/") else file,
			SaveManager.path_for("_enemy_test"))
	SaveManager.load_build(grid, "_enemy_test")
	DirAccess.remove_absolute(SaveManager.path_for("_enemy_test"))
	main.get_node("BuildController").toggle_spawn()
	body = spawner.heaviest_body()
	print("ENEMY: seated ", main.get_node("BuildController").sit_in(spawner))
	start_parts = spawner.live_parts().size()
	spawner.part_destroyed.connect(func(uid: int, type: String, _at: Vector3, _props: Dictionary) -> void:
		lost_parts[type] = int(lost_parts.get(type, 0)) + 1)
	if parked:
		return
	var here := Origin.to_map(body.global_position)
	var target := Vector3(at.x, 0.0, at.z) if over_ground or at.x != 0.0 or at.z != 0.0 else Vector3(here.x, 0.0, here.z)
	var ground_y: float = main.get_node("Terrain").height_at(target.x, target.z)
	var lift_to := Vector3(target.x, (ground_y + height) if over_ground else at.y, target.z)
	var shift := Origin.to_world(lift_to) - body.global_position
	var nose: Vector3 = body.global_transform.basis.z
	var turn := Basis(Vector3.UP, atan2(nose.x, nose.z) - atan2(way.x, way.z)).inverse()
	for item in spawner.all_bodies():
		var rb := item as RigidBody3D
		var offset := rb.global_position - body.global_position
		rb.global_transform = Transform3D(turn * rb.global_transform.basis, body.global_position + shift + turn * offset)
		rb.linear_velocity = way.normalized() * cruise
		rb.angular_velocity = Vector3.ZERO
	heading = way.normalized()


func _run(delta: float) -> void:
	match mode:
		"jetai":
			_run_stand_in(delta)
		"dogfight", "dodge", "sam", "samdodge":
			_pilot(delta)
		"fight":
			_fighter(delta)
		"aggro":
			if not wiped and clock > 20.0:
				wiped = true
				var engaged := _engaged()
				print("ENEMY: at 20 s the jets are %s" % ("ENGAGED (wrong: you are on foot)" if engaged else "leaving you alone (right)"))
				for vehicle in sites.get("_vehicles"):
					sites._hurt(vehicle, 1.0e6)
				print("ENEMY: the site is wiped out")
		"ignore":
			var at: Vector3 = stand_in["position"]
			at += (stand_in["velocity"] as Vector3) * delta
			stand_in["position"] = at
			if clock > 20.0 and not bool(stand_in["airborne"]):
				print("ENEMY: at 20 s the jets are %s" % ("ENGAGED (wrong: it is on the ground)" if _engaged() else "leaving it alone (right)"))
				stand_in["airborne"] = true
				stand_in["velocity"] = Vector3(150, 0, 0)
				stand_in["position"] = at + Vector3(0, 300, 0)
				print("ENEMY: it takes off, 300 m up")
			if clock > 30.0 and not summary.has("checked"):
				summary["checked"] = true
				print("ENEMY: 10 s after taking off the jets are %s" % ("coming for it (right)" if _engaged() else "STILL LEAVING IT ALONE (wrong)"))
			EnemyFire.test_target = stand_in.duplicate()
		"guns":
			_pilot(delta)
			if frame == 20:
				# The MiG on the guns' line, 500 m out, a little slower than you.
				var middle := Vector3.ZERO
				var way := Vector3.ZERO
				for uid in spawner.all_records():
					if str(spawner.record_of(uid).get("type", "")) == "machine_gun":
						var place: Transform3D = spawner.part_frame(uid)[0]
						middle += place.origin * 0.5
						way += -place.basis.z * 0.5
				var at := Origin.to_map(middle + way.normalized() * 500.0)
				var flat := Vector3(body.linear_velocity.x, 0.0, body.linear_velocity.z)
				var flight: int = jets.add_flight(at, atan2(flat.x, -flat.z), 1, false, "MiG-29")
				for jet in jets.jets():
					jet["at"] = at
					jet["velocity"] = body.linear_velocity * 0.92
					jets._flight_of(jet)["goal"] = at + flat.normalized() * 40000.0
				print("ENEMY: a MiG-29 put on the guns' line 500 m ahead (flight %d)" % flight)
			if frame > 20:
				var held: Dictionary = Gamepad.fake
				held["B / Circle"] = 1.0
				Gamepad.fake = held
				if frame % 120 == 0:
					print("ENEMY: ", _gun_debug())
				for jet in jets.jets():
					if not summary.has("dead_at") and bool(jet["dead"]):
						summary["dead_at"] = clock
						print("ENEMY: the MiG-29 is shot down at %.1f s" % clock)
	_count_rounds()


## The stand-in flies a level circle at circle_g.
func _run_stand_in(delta: float) -> void:
	var at: Vector3 = stand_in["position"]
	var velocity: Vector3 = stand_in["velocity"]
	var side := velocity.normalized().cross(Vector3.UP)
	velocity += side * circle_g * 9.81 * delta
	velocity = velocity.normalized() * 250.0
	at += velocity * delta
	stand_in = {"position": at, "velocity": velocity}
	EnemyFire.test_target = stand_in.duplicate()
	for jet in jets.jets():
		if bool(jet["dead"]):
			continue
		var to: Vector3 = at - (jet["at"] as Vector3)
		closest = minf(closest, to.length())
		var forward: Vector3 = (jet["velocity"] as Vector3).normalized()
		if to.length() < 1500.0 and rad_to_deg(forward.angle_to(to)) < 3.0:
			gun_time += delta


## Rounds that pass within 10 m of the target (the stand-in, or you).
func _count_rounds() -> void:
	var aim: Dictionary = fire.target()
	if str(aim.get("kind", "none")) == "none":
		return
	var where: Vector3 = Origin.to_map(aim["position"])
	for item in fire.get("_rounds"):
		var shot: Dictionary = item
		if not shot.has("near") and (shot["at"] as Vector3).distance_to(where) < 10.0:
			shot["near"] = true
			near_rounds += 1


## The test pilot: holds the height and the speed and levels the wings; in
## the dodge modes it breaks hard into each missile within 1.5 km.
func _pilot(delta: float) -> void:
	if body == null or not is_instance_valid(body):
		return
	var held := {}
	var b := body.global_transform.basis
	var nose := b.z
	var up := b.y
	var right := -b.x
	var speed := body.linear_velocity.dot(nose)
	held["RT / R2 trigger"] = clampf((cruise - speed) * 0.08 + 0.45, 0.0, 1.0)
	var roll := rad_to_deg(atan2(-right.y, up.y))
	var alt := Origin.to_map(body.global_position).y
	var ground := float(main.get_node("Terrain").height_at(Origin.to_map(body.global_position).x, Origin.to_map(body.global_position).z))
	var want_alt := height + (maxf(ground, 0.0) if mode in ["sam", "samdodge"] else 0.0)
	var climb := body.linear_velocity.y
	var want_climb := clampf((want_alt - alt) * 0.1, -10.0, 10.0)
	var stick_y := clampf((want_climb - climb) * 0.04, -0.6, 0.6)
	var stick_x := clampf(-roll * 0.02, -0.6, 0.6)
	if mode in ["dodge", "samdodge", "fight"]:
		var threats: Array = fire.threats()
		var nearest := {}
		for item in threats:
			if nearest.is_empty() or float(item["time"]) < float(nearest["time"]):
				nearest = item
		# Break into it about 2.5 s out; from behind, reverse the break as it
		# comes within 1 s.
		if not nearest.is_empty() and float(nearest["time"]) < 2.5:
			var to: Vector3 = (nearest["position"] as Vector3) - body.global_position
			if breaking <= 0.0:
				break_side = 1.0 if to.dot(right) > 0.0 else -1.0
				reversed = false
				print("ENEMY:   break %s into the %s at %d m, %.1f s out" % ["right" if break_side > 0.0 else "left", nearest["name"],
						int(nearest["distance"]), float(nearest["time"])])
			elif not reversed and float(nearest["time"]) < 1.0 and to.dot(nose) < 0.0:
				reversed = true
				break_side = -break_side
				print("ENEMY:   and reverse, %d m out" % int(nearest["distance"]))
			breaking = 1.5
		if breaking > 0.0:
			breaking -= delta
			# Bank 80 degrees toward the missile's side and pull.
			stick_x = clampf((80.0 * break_side - roll) * 0.05, -1.0, 1.0)
			stick_y = 1.0 if absf(roll - 80.0 * break_side) < 40.0 else 0.3
			held["RT / R2 trigger"] = 1.0
	held["Left stick Y (up +)"] = stick_y
	held["Left stick X (right +)"] = stick_x
	Gamepad.fake = held


## The fighting test pilot: missiles once the radar has the flight, then the
## nearest jet with the guns: roll its lift toward the aim point, pull, fire
## with the nose on it; break into missiles that come within 3 s.
var salvo := false
var rb_frames := 0
func _fighter(delta: float) -> void:
	if body == null or not is_instance_valid(body):
		return
	_pilot(delta)   # height, speed and wings level; the breaks
	var held: Dictionary = Gamepad.fake
	held["RT / R2 trigger"] = 1.0
	if breaking > 0.0:
		Gamepad.fake = held
		return
	var nearest := {}
	var gap := INF
	for jet in jets.jets():
		if bool(jet["dead"]):
			continue
		var d := Origin.to_world(jet["at"]).distance_to(body.global_position)
		if d < gap:
			gap = d
			nearest = jet
	# Low: level out and climb first.
	var at_map := Origin.to_map(body.global_position)
	var low: float = at_map.y - float(main.get_node("Terrain").height_at(at_map.x, at_map.z))
	if nearest.is_empty() or low < 800.0:
		if low < 800.0:
			var roll := rad_to_deg(atan2(body.global_transform.basis.x.y, body.global_transform.basis.y.y))
			held["Left stick X (right +)"] = clampf(-roll * 0.03, -1.0, 1.0)
			held["Left stick Y (up +)"] = 0.8 if absf(roll) < 45.0 else 0.0
		Gamepad.fake = held
		return
	var their_at := Origin.to_world(nearest["at"])
	var flight_time := gap / 900.0
	var aim := their_at + (nearest["velocity"] as Vector3) * flight_time
	var local := body.global_transform.basis.inverse() * (aim - body.global_position)
	# The J-27: +Z the nose, +Y up, +X the pilot's left.
	var off := rad_to_deg(Vector3(0, 0, 1).angle_to(local))
	if not salvo and gap < 5500.0 and off < 25.0:
		rb_frames += 1
		held["RB / R1"] = 1.0
		if rb_frames > 12:
			salvo = true
			print("ENEMY:   RB: the four missiles go, %.1f km from the nearest jet" % (gap / 1000.0))
	var roll_to := atan2(-local.x, local.y)   # + : roll right to put it overhead
	var pull := atan2(Vector2(local.x, local.y).length(), local.z)
	held["Left stick X (right +)"] = clampf(rad_to_deg(roll_to) * 0.03, -1.0, 1.0) if pull > deg_to_rad(1.5) else 0.0
	held["Left stick Y (up +)"] = clampf(rad_to_deg(pull) * 0.08 * maxf(cos(roll_to), 0.0), -0.2, 1.0)
	if gap < 1500.0 and off < 2.0:
		held["B / Circle"] = 1.0
	Gamepad.fake = held


func _engaged() -> bool:
	for flight in jets.get("_flights"):
		if bool(flight["engaged"]):
			return true
	return false


var hurts: Array = []


func _on_hurt(amount: float) -> void:
	hurts.append("%.0f s: %.0f HP (%s)" % [clock, amount, str(player.last_hurt_cause)])


func _report() -> void:
	if not player.hurt_taken.is_connected(_on_hurt):
		player.hurt_taken.connect(_on_hurt)
	var aim: Dictionary = fire.target()
	var line := "ENEMY: t %4.0f s | you %s%s hp %3.0f" % [clock, str(aim.get("kind", "none")),
			" (flying)" if bool(aim.get("airborne", false)) else "", float(player.hp)]
	if body != null and is_instance_valid(body):
		line += " alt %4.0f v %3.0f parts lost %d" % [Origin.to_map(body.global_position).y, body.linear_velocity.length(),
				start_parts - spawner.live_parts().size()]
	var where: Vector3 = Origin.to_map(aim["position"]) if aim.has("position") else Origin.to_map(player.global_position)
	for jet in jets.jets():
		var to: float = (jet["at"] as Vector3).distance_to(where)
		var jet_at: Vector3 = jet["at"]
		line += " | %s%s %.1f km agl %.0f v %.0f %s" % [jet["kind"], " DEAD" if bool(jet["dead"]) else "", to / 1000.0,
				jet_at.y - float(main.get_node("Terrain").height_at(jet_at.x, jet_at.z)), (jet["velocity"] as Vector3).length(), "fight" if bool(jets._flight_of(jet).get("engaged", false)) else "patrol"]
	var locks: Array = fire.locks()
	if not locks.is_empty():
		line += " | LOCKED by %d" % locks.size()
	for threat in fire.threats():
		line += " | MISSILE %s %.0f m" % [threat["name"], float(threat["distance"])]
	line += " | rounds %d hits %d near %d" % [int(fire.stats["rounds"]), int(fire.stats["round_hits"]), near_rounds]
	for vehicle in sites.get("_vehicles"):
		if str(vehicle["kind"]) in ["launcher", "tank", "carrier"] and aim.has("position") and not bool(vehicle["dead"]):
			var top: Vector3 = (vehicle["body"] as Node3D).global_position + Vector3.UP * 3.0
			line += " | %s %.1f km %s lock %.1f" % [vehicle["kind"], top.distance_to(aim["position"]) / 1000.0,
					"seen" if bool(vehicle["seen"]) else "hidden", float(vehicle["lock"])]
	print(line)


func _finish() -> void:
	print("ENEMY: ---- %s, %.0f s" % [mode, clock])
	print("ENEMY: jets ", jets.stats)
	print("ENEMY: fire ", fire.stats)
	print("ENEMY: rounds passing within 10 m of the target: %d" % near_rounds)
	var summed: Dictionary = {}
	for line in hurts:
		var cause: String = str(line).get_slice("(", 1).trim_suffix(")")
		summed[cause] = float(summed.get(cause, 0.0)) + float(str(line).get_slice(": ", 1).get_slice(" HP", 0))
	print("ENEMY: hurt by ", summed)
	if mode == "guns":
		for jet in jets.jets():
			print("ENEMY: the MiG-29's health %.0f of 500%s" % [float(jet["health"]), ", shot down" if bool(jet["dead"]) else ""])
		EnemyFire.enabled = true
	if mode == "jetai":
		print("ENEMY: closest a jet came %.0f m; time with a gun solution %.1f s" % [closest, gun_time])
	if body != null:
		print("ENEMY: J-27 parts lost %d of %d: %s" % [start_parts - spawner.live_parts().size(), start_parts, str(lost_parts)])
	print("ENEMY: your health %.0f (from %.0f)%s" % [float(player.hp), hp_start,
			(", dead: " + str(player.last_hurt_cause)) if bool(player.dead) else ""])
	EnemyFire.test_target = {}


func _gun_debug() -> String:
	var combat: Node = main.get_node("Combat") if main.has_node("Combat") else null
	var line := "guns:"
	for uid in spawner.all_records():
		var record: Dictionary = spawner.record_of(uid)
		if str(record.get("type", "")) == "machine_gun":
			var links: Dictionary = record.get("links", {})
			line += " %d fire=%s health %.0f/%.0f" % [uid, str(spawner.input_value(links, "fire", 0.0)), spawner.health_of(uid), spawner.full_health_of(uid)]
	if combat != null:
		line += " tracers %d" % (combat.get("_tracers") as Array).size()
	return line
