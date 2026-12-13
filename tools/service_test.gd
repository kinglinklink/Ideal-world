extends SceneTree
## Tests the service pads (Build 51).
##     godot --headless --path . -s tools/service_test.gd
## A small test build (a deck of blocks, a seat, a fuel tank at 20 %, an
## ammo generator) is spawned and taken pad to pad, with you in the seat:
## pads: there is a pad at every airport, one at the military base and at
##   least one at a highway gas station, and each is on the full map.
## repair: on an airport pad, three blocks shot off and the tank low. After
##   the countdown every part is back, the build stands where it stood, you
##   are still in the seat, the tank and the ammo generator are full and the
##   world was not put back. Standing on afterwards, no second service.
## wanted: on the base's pad at wanted level 2 nothing happens; once the
##   police lose you, the service comes.
## moving: rolling slowly across a highway pad never starts a service.
## Prints SERVICE: ok / FAIL lines and SERVICE: N failures.

const BuildGrid = preload("res://scripts/build_grid.gd")
const Units = preload("res://scripts/units.gd")
const Origin = preload("res://scripts/origin.gd")
const Traffic = preload("res://scripts/traffic.gd")

var main: Node
var grid: Node
var spawner: Node
var controller: Node
var service: Node
var wanted: Node
var frame := 0
var clock := 0.0
var stage := ""
var failures := 0
var lift := 0.0               # how high the heaviest body rides over the ground
var parts_whole := 0
var seat := 0
var before_place := Vector3.ZERO
var count_at_stage := 0
var pad_airport := -1
var pad_base := -1
var pad_highway := -1
var release_at := -1.0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("SERVICE: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _process(delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
		controller = main.get_node("BuildController")
		service = main.get_node_or_null("ServicePads")
		wanted = main.get_node("Wanted")
	if frame == 5:
		main.get_node("Menus").start_game()
		Traffic.enabled = false
		main.get_node("Player").damage_enabled = false
		_build()
		controller.toggle_spawn()
		controller.sit_in(spawner)
	if frame == 60:
		var body: RigidBody3D = spawner.heaviest_body()
		lift = body.global_position.y - _surface(body.global_position + Vector3.UP * 20.0)
		parts_whole = spawner.live_parts().size()
		for key in spawner.all_records():
			if str(spawner.all_records()[key]["type"]) == "seat":
				seat = key
		_check_pads()
		stage = "to_airport"
		clock = 0.0
	if frame < 61:
		return false
	if service == null or frame > 60 * 240:
		_check(false, "the service pads are there and the test ends in time")
		return _done()
	clock += delta
	if release_at >= 0.0:
		release_at -= delta
		if release_at < 0.0:
			spawner.set_parked(false)
	return _run()


## Nine blocks, a seat, a fuel tank at 20 % and an ammo generator.
func _build() -> void:
	var c := Units.UNITS_PER_CELL
	var h := Units.HALF_CELL_UNITS
	for uid in grid.all_uids():
		grid.remove_part(uid)
	for x in 3:
		for z in 3:
			grid.add_part(BuildGrid.make_record("block", Vector3i((20 + x) * c + h, h, (20 + z) * c + h),
					Basis.IDENTITY, Vector3i(c, c, c), "steel", Color.GRAY))
	grid.add_part(BuildGrid.make_record("seat", Vector3i(21 * c + h, c + h, 21 * c + h), Basis.IDENTITY,
			Vector3i(c, c, c), "steel", Color.WHITE))
	var tank := BuildGrid.make_record("fuel_tank", Vector3i(20 * c + h, c + h, 20 * c + h), Basis.IDENTITY,
			Vector3i(c, c, c), "aluminum", Color.WHITE)
	tank["props"]["fill"] = 20.0
	grid.add_part(tank)
	grid.add_part(BuildGrid.make_record("ammo_generator", Vector3i(22 * c + c, c + c, 22 * c + h), Basis.IDENTITY,
			Vector3i(2 * c, 2 * c, c), "steel", Color.WHITE))


func _check_pads() -> void:
	var races: Node = main.get_node("Races")
	var names: Array = service.pads.map(func(p): return str(p["name"]))
	print("SERVICE: pads ", names)
	var airports: int = races._airports.size()
	var highway := 0
	for index in service.pads.size():
		var title: String = names[index]
		if title.begins_with("Military base"):
			pad_base = index
		elif index < airports:
			if pad_airport < 0:
				pad_airport = index
		else:
			highway += 1
			if pad_highway < 0:
				pad_highway = index
	_check(airports >= 1 and pad_airport == 0, "a pad at each of the %d airports" % airports)
	_check(pad_base >= 0, "a pad at the military base")
	_check(highway >= 1 and highway <= 4, "%d highway gas station pads (1 to 4)" % highway)
	var marked := 0
	for node in main.get_tree().get_nodes_in_group("map_markers"):
		for marker in node.map_markers():
			if str(marker["kind"]) == "service":
				marked += 1
	_check(marked == service.pads.size(), "every pad is on the full map (%d)" % marked)
	_check(service.pad_spots().size() == service.pads.size(), "every pad is on the mini map")


## Moves the build onto a pad, level, at rest.
func _go_to(pad: int) -> void:
	var at: Vector3 = Origin.to_world(service.pads[pad]["at"])
	var body: RigidBody3D = spawner.heaviest_body()
	var target := at + Vector3.UP * (lift + 0.5)
	spawner.set_parked(true)   # held still while the ground there loads
	spawner.teleport(Transform3D(Basis.IDENTITY, target - body.global_position))
	spawner._speed_history.clear()
	release_at = 2.0


## The height of the first surface below a world point.
func _surface(point: Vector3) -> float:
	var space: PhysicsDirectSpaceState3D = (main as Node3D).get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(point, point + Vector3.DOWN * 2000.0)
	for body in spawner.all_bodies():
		ray.exclude.append((body as RigidBody3D).get_rid())
	var hit := space.intersect_ray(ray)
	return float((hit["position"] as Vector3).y) if not hit.is_empty() else point.y - 500.0


func _tank() -> Dictionary:
	for uid in spawner.engines._tanks:
		return spawner.engines._tanks[uid]
	return {}


func _generator() -> Dictionary:
	for node in main.get_tree().get_nodes_in_group("combat"):
		if node.spawner == spawner:
			for uid in node._generators:
				return node._generators[uid]
	return {}


func _seat_place() -> Vector3:
	var place: Array = spawner.part_place(seat)
	return place[0] if not place.is_empty() else Vector3.INF


func _run() -> bool:
	match stage:
		"to_airport":
			_go_to(pad_airport)
			stage = "settle_airport"
			clock = 0.0
		"settle_airport":
			if clock > 5.0:
				var tank := _tank()
				_check(not tank.is_empty() and float(tank["fuel"]) < float(tank["capacity"]) * 0.3,
						"the tank starts at 20 %% (%s)" % str(tank.get("fuel", "none")))
				_check(service.serviced == 0, "no service before the countdown")
				var shot := 0
				for key in spawner.all_records():
					if shot < 3 and str(spawner.all_records()[key]["type"]) == "block" and spawner.live_parts().has(key):
						var place: Array = spawner.part_place(key)
						if not place.is_empty() and (place[0] as Vector3).distance_to(_seat_place()) > 0.3:
							spawner.destroy_part(key)
							shot += 1
				print("SERVICE: shot off %d blocks: %d of %d parts left" % [shot, spawner.live_parts().size(), parts_whole])
				stage = "await_airport"
				clock = 0.0
		"await_airport":
			if clock > 1.0 and before_place == Vector3.ZERO:
				before_place = _seat_place()
			if frame % 240 == 0:
				var body: RigidBody3D = spawner.heaviest_body()
				print("SERVICE: debug pad %d standing %d speed %.2f wanted %d left %.1f spawned %s pos %s pad %s" % [pad_airport,
						service._pad, body.linear_velocity.length(), int(wanted.level), service._left, str(controller.spawned),
						str(Origin.to_map(body.global_position)), str(service.pads[pad_airport]["at"])])
			if service.serviced > 0:
				stage = "after_airport"
				clock = 0.0
			elif clock > 20.0:
				_check(false, "a service on the airport pad within 20 s")
				return _done()
		"after_airport":
			if clock > 0.5:
				print("SERVICE: report ", service.last_report)
				_check(int(service.last_report.get("rebuilt", 0)) == 3, "it says 3 parts were rebuilt")
				_check(spawner.live_parts().size() == parts_whole and spawner._dead.is_empty(),
						"every part is back (%d of %d)" % [spawner.live_parts().size(), parts_whole])
				var moved := _seat_place().distance_to(before_place)
				_check(moved < 1.0, "the build stands where it stood (seat moved %.2f m)" % moved)
				_check(int(controller.seat_uid) == seat and controller.seat_owner() == spawner, "you are still in the seat")
				var tank := _tank()
				_check(not tank.is_empty() and is_equal_approx(float(tank["fuel"]), float(tank["capacity"])),
						"the tank is full (%s of %s L)" % [str(tank.get("fuel")), str(tank.get("capacity"))])
				var generator := _generator()
				_check(not generator.is_empty() and float(generator["stored"]) >= float(generator["storage"]) - 0.01,
						"the ammo generator is full (%s of %s)" % [str(generator.get("stored")), str(generator.get("storage"))])
				var world_kept := true
				for node in main.get_tree().get_nodes_in_group("combat"):
					if node.spawner == spawner and not bool(node.resets_world):
						world_kept = false
				_check(world_kept, "the world reset is back on after the service")
				_check(service.serviced == 1, "one service")
				stage = "linger"
				clock = 0.0
		"linger":
			if clock > 12.0:
				_check(service.serviced == 1, "staying on the pad gives no second service")
				_go_to(pad_base)
				count_at_stage = service.serviced
				stage = "wanted"
				clock = 0.0
		"wanted":
			if clock < 0.1:
				return false
			if int(wanted.level) < 2:
				wanted.raise_to(2, "ground", spawner.heaviest_body().global_position, "service test")
			if clock > 14.0:
				_check(service.serviced == count_at_stage, "no service on the base's pad while wanted (level %d)" % int(wanted.level))
				wanted.clear()
				stage = "unwanted"
				clock = 0.0
		"unwanted":
			if frame % 240 == 0:
				var body2: RigidBody3D = spawner.heaviest_body()
				print("SERVICE: debug standing %d speed %.2f wanted %d left %.1f done %s parked %s" % [service._pad,
						body2.linear_velocity.length(), int(wanted.level), service._left, str(service._done_here), str(spawner.parked)])
			if service.serviced > count_at_stage:
				_check(clock < 12.0, "the service comes once the police lose you (%.1f s)" % clock)
				_go_to(pad_highway if pad_highway >= 0 else pad_airport)
				count_at_stage = service.serviced
				stage = "moving"
				clock = 0.0
			elif clock > 14.0:
				_check(false, "the service comes once the police lose you")
				return _done()
		"moving":
			if clock > 1.0:
				var body: RigidBody3D = spawner.heaviest_body()
				for item in spawner.all_bodies():
					(item as RigidBody3D).linear_velocity = Vector3(1.6, (item as RigidBody3D).linear_velocity.y, 0.0)
				if clock > 13.0:
					var here := Origin.to_map(body.global_position)
					var pad_at: Vector3 = service.pads[pad_highway if pad_highway >= 0 else pad_airport]["at"]
					var on_pad: bool = Vector2(here.x - pad_at.x, here.z - pad_at.z).length() < service.RADIUS
					_check(on_pad, "still on the pad after rolling 12 s")
					_check(service.serviced == count_at_stage, "rolling across the pad never starts a service")
					return _done()
	return false


func _done() -> bool:
	print("SERVICE: %d failures" % failures)
	return true
