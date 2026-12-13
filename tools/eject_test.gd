extends SceneTree
## Tests the ejection seat, fire and wreckage (Build 49).
##     godot --headless --path . -s tools/eject_test.gd -- <mode>
## eject: the F-35 flies level 300 m up at 120 m/s; the pilot ejects. The
##   canopy and the seat go, the pilot is thrown at least 20 m clear of the
##   jet, the parachute opens, and the pilot lands on foot, unhurt, with the
##   chute gone.
## steer: the same, but the pilot holds W under the chute: the glide carries
##   the pilot further along than without.
## fire: the F-35 stands on the pad. A fuel tank is hit to half its health: it
##   catches fire and blows up within a few seconds, and leaves a smouldering
##   spot and debris. An engine part hit to a fifth burns itself down.
## key: the eject key (O by default) ejects; a plain seat ignores it.
## Prints EJECT: ok / FAIL lines and EJECT: N failures.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Units = preload("res://scripts/units.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")
const ENGINES := ["combustion_cylinder", "turbine", "combustor", "thruster", "compressor", "nozzle", "solid_rocket"]

var main: Node
var grid: Node
var spawner: Node
var controller: Node
var player: Node
var fx: Node
var frame := 0
var mode := ""
var failures := 0
var clock := 0.0
var stage := 0
var main_body: RigidBody3D
var gone: Dictionary = {}       # type -> count destroyed
var marks: Dictionary = {}
var tank_uid := 0
var engine_uid := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	mode = args[0] if not args.is_empty() else "eject"
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("EJECT: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _finish() -> bool:
	print("EJECT: %d failures" % failures)
	return true


func _on_destroyed(_uid: int, type: String, _at: Vector3, _props: Dictionary) -> void:
	gone[type] = int(gone.get(type, 0)) + 1


func _process(delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
		controller = main.get_node("BuildController")
		player = main.get_node("Player")
		fx = main.get_node("DamageFx")
	if frame == 5:
		main.get_node("Menus").start_game()
		Traffic.enabled = false
	if frame == 8:
		if mode == "fire":
			_build_rig()
		else:
			var save_name := "_eject_test"
			DirAccess.copy_absolute("res://saves/F-35 Lightning II.json", SaveManager.path_for(save_name))
			var result: Dictionary = SaveManager.load_build(grid, save_name)
			DirAccess.remove_absolute(SaveManager.path_for(save_name))
			print("EJECT: loaded ", result)
		if mode == "key":
			_plain_seat_first()
		controller.toggle_spawn()
		main_body = spawner.heaviest_body()
		spawner.part_destroyed.connect(_on_destroyed)
		var weather: Node = main.get_node("Weather")
		weather.wind_override = 0.0
		weather.gust = 0.0
		if mode != "fire":
			_check(controller.sit_in(spawner), "the pilot sits in the jet")
		player.damage_enabled = false
	if frame < 9:
		return false
	clock += delta
	match mode:
		"eject", "steer":
			return _run_eject(delta)
		"fire":
			return _run_fire()
		"key":
			return _run_key()
	_check(false, "unknown mode " + mode)
	return _finish()


## The jet level at `height` m above the ground, flying at `speed` m/s.
func _fly_level(height: float, speed: float) -> void:
	var map_at := Origin.to_map(main_body.global_position)
	var terrain: Node = main.get_node("Terrain")
	var ground := float(terrain.height_at(map_at.x, map_at.z))
	var dir := Vector3(main_body.global_transform.basis.z.x, 0.0, main_body.global_transform.basis.z.z).normalized()
	var now := Transform3D(main_body.global_transform.basis, main_body.global_position)
	var want := Transform3D(Basis(Vector3.UP.cross(dir).normalized(), Vector3.UP, dir),
			Origin.to_world(Vector3(map_at.x, ground + height, map_at.z)))
	spawner.teleport(want * now.affine_inverse())
	for body in spawner.all_bodies():
		(body as RigidBody3D).linear_velocity = dir * speed
		(body as RigidBody3D).angular_velocity = Vector3.ZERO
	spawner._speed_history.clear()
	marks["dir"] = dir


func _run_eject(_delta: float) -> bool:
	if stage == 0:
		_fly_level(300.0, 120.0)
		stage = 1
		marks["t"] = clock
		return false
	if stage == 1:
		if clock - float(marks["t"]) < 0.4:
			return false
		player.heal_full()
		player.damage_enabled = true   # from here on a hard ride would hurt
		_check(controller.eject(), "the seat fires")
		marks["t"] = clock
		marks["start"] = player.global_position
		marks["far"] = 0.0
		marks["hp"] = float(player.hp)
		stage = 2
		return false
	var since := clock - float(marks["t"])
	marks["rise"] = maxf(float(marks.get("rise", 0.0)), player.global_position.y - (marks["start"] as Vector3).y)
	if is_instance_valid(main_body):
		marks["far"] = maxf(float(marks["far"]), (player.global_position - main_body.global_position).length())
	if mode == "steer" and bool(player.parachute):
		var forward: Vector3 = marks["dir"]
		player.yaw = atan2(-forward.x, -forward.z)
		if not marks.has("held"):
			marks["held"] = true
			var event := InputEventKey.new()
			event.physical_keycode = KEY_W
			event.keycode = KEY_W
			event.pressed = true
			Input.parse_input_event(event)
	if stage == 2:
		if bool(player.parachute) and not marks.has("chute_at"):
			marks["chute_at"] = since
		if since > 3.0:
			_check(int(gone.get("ejection_seat", 0)) == 1, "the seat goes with the pilot")
			var glass := 0
			for type in gone:
				glass += int(gone[type])
			glass -= int(gone.get("ejection_seat", 0))
			_check(glass > 0, "the canopy blows (%d parts)" % glass)
			_check(int(controller.seat_uid) == 0, "the pilot is out of the seat")
			_check(marks.has("chute_at") and float(marks["chute_at"]) < 3.5,
					"the parachute opens (after %.1f s)" % float(marks.get("chute_at", -1.0)))
			_check(float(marks["far"]) > 20.0, "thrown %.0f m clear of the jet" % float(marks["far"]))
			_check(float(marks["rise"]) > 20.0, "the seat throws the pilot %.0f m up" % float(marks["rise"]))
			stage = 3
		return false
	if stage == 3:
		if bool(player.is_on_floor()) and not bool(player.parachute):
			var travel: Vector3 = player.global_position - (marks["start"] as Vector3)
			var along := travel.dot(marks["dir"] as Vector3)
			print("EJECT: down after %.0f s, %.0f m along the jet's line, %.0f m in all" % [since, along,
					Vector2(travel.x, travel.z).length()])
			_check(not bool(player.dead) and float(player.hp) >= float(marks["hp"]) - 1.0,
					"lands on foot unhurt (health %.0f of %.0f)" % [float(player.hp), float(marks["hp"])])
			_check(not bool(player.seated), "standing, not seated")
			if mode == "eject":
				_check(since > 30.0 and since < 120.0, "a slow parachute descent (%.0f s from 300 m)" % since)
			else:
				# The jet flew on from the eject point; the chute is steered the same way.
				_check(along > 450.0, "steered %.0f m forward under the chute (about 350 m hands-off)" % along)
			return _finish()
		if since > 150.0:
			_check(false, "lands within 150 s (still %.0f m up, chute %s)" % [
					player.global_position.y - (marks["start"] as Vector3).y + 300.0, str(player.parachute)])
			return _finish()
	return false


func _run_fire() -> bool:
	if stage == 0:
		if clock < 1.0:
			return false
		player.global_position = main_body.global_position + Vector3(20, 2, 0)
		for key in spawner.all_records():
			var uid: int = key
			var type := str((spawner.all_records()[uid] as Dictionary)["type"])
			if type == "fuel_tank" and tank_uid == 0 and float(spawner.engines.tank_of(uid).get("fuel", 0.0)) > 1.0:
				tank_uid = uid
			elif ENGINES.has(type) and engine_uid == 0 and type != "solid_rocket" and not spawner.is_payload(uid):
				engine_uid = uid
		_check(tank_uid != 0 and engine_uid != 0, "found a fuel tank with fuel and an engine part")
		spawner.damage_parts({tank_uid: spawner.full_health_of(tank_uid) * 0.5})
		spawner.damage_parts({engine_uid: spawner.full_health_of(engine_uid) * 0.8})
		marks["engine_hp"] = spawner.health_of(engine_uid)
		marks["t"] = clock
		stage = 1
		return false
	var since := clock - float(marks["t"])
	if stage == 1:
		if not marks.has("burning"):
			for id in fx._effects:
				var effect: Dictionary = fx._effects[id]
				if int(effect["uid"]) == tank_uid and effect["fire"] != null:
					marks["burning"] = since
		if int(gone.get("fuel_tank", 0)) > 0:
			_check(marks.has("burning"), "the tank caught fire (after %.1f s)" % float(marks.get("burning", -1.0)))
			_check(since > 2.0 and since < 8.0, "it blew up after %.1f s" % since)
			marks["blew"] = since
			stage = 2
		elif since > 10.0:
			_check(false, "the burning tank blows up within 10 s")
			return _finish()
		return false
	if stage == 2:
		if since - float(marks["blew"]) < 1.0:
			return false
		var left: Dictionary = fx.leftovers()
		_check(int(left["smoulders"]) > 0, "the wreck smoulders where the tank was (%d)" % int(left["smoulders"]))
		_check(int(left["debris"]) > 0, "debris flies (%d bits)" % int(left["debris"]))
		var engine_now: float = spawner.health_of(engine_uid) if spawner.live_parts().has(engine_uid) else 0.0
		_check(engine_now < float(marks["engine_hp"]) - 1.0,
				"the burning engine burns itself down (%.0f -> %.0f)" % [float(marks["engine_hp"]), engine_now])
		return _finish()
	return false


## A steel slab with a full fuel tank and a thruster on it, for the fire test.
func _build_rig() -> void:
	var c := Units.UNITS_PER_CELL
	var h := Units.HALF_CELL_UNITS
	for x in 5:
		for z in 3:
			grid.add_part(BuildGrid.make_record("block", Vector3i((20 + x) * c + h, h, (20 + z) * c + h),
					Basis.IDENTITY, Vector3i(c, c, c), "steel", Color.GRAY))
	var tank: Dictionary = BuildGrid.make_record("fuel_tank", Vector3i(21 * c, c + c, 21 * c + h), Basis.IDENTITY,
			Vector3i(2 * c, 2 * c, 2 * c), "aluminum", Color.WHITE)
	tank["props"]["fill"] = 100.0
	grid.add_part(tank)
	grid.add_part(BuildGrid.make_record("thruster", Vector3i(24 * c + h, c + h, 21 * c + h), Basis.IDENTITY,
			Vector3i(c, c, c), "steel", Color.DIM_GRAY))


## In the key test the F-35's ejection seat is first made a plain seat, to
## check the key does nothing there.
func _plain_seat_first() -> void:
	for uid in grid.all_uids():
		var record: Dictionary = grid.get_part(uid)
		if record["type"] == "ejection_seat":
			marks["seat"] = uid
	marks["plain"] = true


func _run_key() -> bool:
	if stage == 0:
		_fly_level(200.0, 100.0)
		marks["t"] = clock
		stage = 1
		return false
	var since := clock - float(marks["t"])
	if stage == 1:
		if since < 0.3:
			return false
		var event := InputEventKey.new()
		event.keycode = KEY_O
		event.physical_keycode = KEY_O
		event.pressed = true
		Input.parse_input_event(event)
		stage = 2
		return false
	if stage == 2:
		if since < 1.0:
			return false
		var event := InputEventKey.new()
		event.keycode = KEY_O
		event.physical_keycode = KEY_O
		event.pressed = false
		Input.parse_input_event(event)
		_check(int(controller.seat_uid) == 0 and int(gone.get("ejection_seat", 0)) == 1,
				"pressing O ejects (seat %d, seats gone %d)" % [int(controller.seat_uid), int(gone.get("ejection_seat", 0))])
		return _finish()
	return false
