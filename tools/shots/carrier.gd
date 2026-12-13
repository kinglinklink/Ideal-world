extends RefCounted
## The F-35 on the carrier's catapult by day, and the carrier on the approach
## at night: the deck lights and the meatball (Build 50).

const SaveManager = preload("res://scripts/save_manager.gd")

var gap := 0.0   # the launch bar's height above the wheels' bottoms
var eye: Camera3D = null
var marks_aft := Vector3.BACK


## A camera of the shot's own at `from` (the ship's frame) looking at `to`.
func _look(main: Node, from: Vector3, to: Vector3) -> void:
	var ops: Node = main.get_node("CarrierOps")
	var ship: Transform3D = ops.ship.global_transform
	if eye == null:
		eye = Camera3D.new()
		eye.far = 30000.0
		main.add_child(eye)
	eye.global_position = ship * from
	eye.look_at(ship * to, Vector3.UP)
	eye.current = true


func _place(main: Node, local: Vector3, forward: Vector3, height: float, speed: float) -> void:
	var spawner: Node = main.get_node("Spawner")
	var ops: Node = main.get_node("CarrierOps")
	var ship: Transform3D = ops.ship.global_transform
	var body: RigidBody3D = spawner.heaviest_body()
	var fwd := ship.basis * forward
	fwd = Vector3(fwd.x, 0.0, fwd.z).normalized()
	var want := Basis(Vector3.UP.cross(fwd).normalized(), Vector3.UP, fwd)
	var turn := want * body.global_transform.basis.orthonormalized().inverse()
	var bar := _bar(spawner)
	var at: Vector3 = spawner.part_place(bar)[0]
	var target := ship * Vector3(local.x, ops.DECK_Y, local.z) + Vector3.UP * (gap + height + 0.08)
	spawner.teleport(Transform3D(turn, target - turn * at))
	for item in spawner.all_bodies():
		var piece := item as RigidBody3D
		piece.linear_velocity = ops.deck_velocity(piece.global_position) + fwd * speed
	spawner._speed_history.clear()


func _bar(spawner: Node) -> int:
	var records: Dictionary = spawner.all_records()
	for key in records:
		if str((records[key] as Dictionary).get("type", "")) == "launch_bar":
			return int(key)
	return 0


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var spawner: Node = main.get_node("Spawner")
	var player: Node = main.get_node("Player")
	var ops: Node = main.get_node("CarrierOps")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
	if frame == 8:
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/F-35 Lightning II.json"), SaveManager.path_for("_carrier_shot"))
		SaveManager.load_build(main.get_node("BuildGrid"), "_carrier_shot")
		DirAccess.remove_absolute(SaveManager.path_for("_carrier_shot"))
		player.damage_enabled = false
	if frame == 12:
		main.get_node("BuildController").toggle_spawn()
	if frame == 16:
		var bar := _bar(spawner)
		gap = (spawner.part_place(bar)[0] as Vector3).y - spawner.heaviest_body().global_position.y
		# The bar's height above the pad's surface, from the wheels (they rest on it).
		var lowest := INF
		var records: Dictionary = spawner.all_records()
		for key in records:
			if str((records[key] as Dictionary).get("type", "")) == "wheel":
				var size: Vector3i = (records[key] as Dictionary).get("size", Vector3i.ZERO)
				lowest = minf(lowest, (spawner.part_place(int(key))[0] as Vector3).y - size.y * 0.000625)
		gap = (spawner.part_place(bar)[0] as Vector3).y - lowest
		print("SHOT: seated ", main.get_node("BuildController").sit_in(spawner))
		_place(main, ops.CAT_START, ops.CAT_DIR, 0.0, 0.0)
	if frame >= 16 and frame < 100:
		_look(main, ops.CAT_START + Vector3(70.0, 45.0, -60.0), ops.CAT_START + Vector3(0.0, 4.0, -20.0))
	if frame == 100:
		print("SHOT: on the catapult ", ops.on_catapult(spawner))
		tree.snap("carrier_catapult")
		main.get_node("Daylight").set_mode("night")
		var angled := Basis(Vector3.UP, deg_to_rad(ops.ANGLE))
		var aft: Vector3 = angled * Vector3(0, 0, 1)
		marks_aft = aft
		main.get_node("BuildController")._leave_seat()
	if frame >= 100:
		# On the glide slope 400 m out, looking up the angled deck.
		var out := 400.0
		var lens: Vector3 = ops.ANGLED_CENTRE + marks_aft * float(ops.WIRES[2])
		_look(main, lens + marks_aft * out + Vector3(0.0, 8.0 + out * tan(deg_to_rad(ops.GLIDE)), 0.0), lens + Vector3(0.0, 8.0, 0.0))
	if frame == 150:
		tree.snap("carrier_night")
		return true
	return false
