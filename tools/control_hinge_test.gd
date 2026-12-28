extends SceneTree
## Control-surface hinges (Build 80): a servo, door hinge servo or sweep
## actuator with "Control surface (no joint)" on. Runs the F-35 with every
## servo-like part whose moving side, spawned as a servo, is wings and plain
## shapes only, turned into a hinge (18 of them), and checks:
##   - the hinges take the place of their joints: fewer bodies, each hinge
##     carries what its top did;
##   - flown with the stick moving, each hinge's angle follows its setpoint
##     as a servo's does, and its wings' faces are turned by exactly that
##     angle about the pin;
##   - the native ControlKernel gives exactly what the GDScript gives, every
##     tick (Native.cross_check), and the GDScript alone runs too;
##   - a hinge shot off leaves its wings as built.
##     godot --headless --fixed-fps 60 --path . -s tools/control_hinge_test.gd
## Prints CONTROL HINGE: ok / FAIL lines and exits 1 on any failure.

const SaveManager = preload("res://scripts/save_manager.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Native = preload("res://scripts/native.gd")
const PartLibrary = preload("res://scripts/part_library.gd")

const BUILD := "res://tools/fixtures/F-35 Lightning II (jointed).json"   # as built: its servos still servos
const SECONDS := 6.0

var main: Node
var spawner: Node
var grid: Node
var frame := 0
var phase := 0
var clock := 0.0
var failed := 0
var jointed_bodies := 0
var picked: Array = []
var angle_log: Array = []   # [tick, uid -> angle] from the native run
var ticks := 0
var mode := "cross"   # cross (native and GDScript compared), gdscript


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		mode = args[0]
	if mode == "gdscript":
		Native.enabled = false
	else:
		Native.cross_check = true
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("CONTROL HINGE: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failed += 1


func _process(delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
	if frame == 8:
		if mode == "gdscript":
			Native.enabled = false   # after the settings have loaded
		DirAccess.copy_absolute(ProjectSettings.globalize_path(BUILD), SaveManager.path_for("_control_hinge"))
		SaveManager.load_build(grid, "_control_hinge")
		DirAccess.remove_absolute(SaveManager.path_for("_control_hinge"))
		main.get_node("BuildController").toggle_spawn()
		jointed_bodies = spawner.all_bodies().size()
		picked = _pick_hinges()
		main.get_node("BuildController").toggle_spawn()
		var updates: Dictionary = {}
		for uid in picked:
			var record: Dictionary = grid.get_part(uid).duplicate(true)
			var props: Dictionary = record.get("props", {})
			props["control_surface"] = true
			record["props"] = props
			updates[uid] = record
		_check(grid.update_parts(updates) == "", "%d servo-like parts carry only wings and plain shapes: set to control surfaces" % picked.size())
		main.get_node("BuildController").toggle_spawn()
		main.get_node("BuildController").sit_in(spawner)
		main.get_node("Player").damage_enabled = false
		var hinges: Array = spawner.get("_controls")
		_check(hinges.size() == picked.size(), "every one spawned as a hinge (%d)" % hinges.size())
		_check(spawner.all_bodies().size() == jointed_bodies - picked.size(),
				"%d bodies as servos, %d as hinges" % [jointed_bodies, spawner.all_bodies().size()])
		var carrying := 0
		for item in hinges:
			if not (item["carried"] as Array).is_empty() and not (item["panels"] as Array).is_empty():
				carrying += 1
		_check(carrying == hinges.size(), "each hinge carries what its top did, wings among it (%d of %d)" % [carrying, hinges.size()])
		# Up in the air, at speed.
		var body: RigidBody3D = spawner.heaviest_body()
		var forward: Vector3 = body.global_transform.basis.x
		for item in spawner.all_bodies():
			var rb := item as RigidBody3D
			rb.global_position += Vector3(0, 900.0, 0)
			rb.linear_velocity = forward * 160.0
			rb.angular_velocity = Vector3.ZERO
		phase = 1
	if phase == 1:
		clock += delta
		_drive()
		_check_poses()
		if clock >= SECONDS * 0.5 and phase == 1 and not (spawner.get("_controls") as Array).is_empty():
			_shoot_one()
			phase = 2
	elif phase == 2:
		clock += delta
		_drive()
		_check_poses()
		if clock >= SECONDS:
			_finish()
			return true
	return false


## The servo-like parts whose moving side, as spawned now (servos), is one
## body holding only the servo's top, wings and plain shapes.
func _pick_hinges() -> Array:
	var out: Array = []
	var heavy: RigidBody3D = spawner.heaviest_body()
	for joint in spawner.get("_joints"):
		var uid: int = joint["uid"]
		var record: Dictionary = spawner.record_of(uid)
		if not ["servo", "door_hinge_servo", "sweep_actuator"].has(str(record["type"])):
			continue
		var b: RigidBody3D = spawner.piece_body(joint["b"])
		if b == null or b == heavy:
			continue
		var ok := true
		var wings := 0
		for other in spawner.get("_joints"):
			if other == joint:
				continue
			if spawner.piece_body(other["a"]) == b or spawner.piece_body(other["b"]) == b:
				ok = false   # something else hangs off it
		for piece in spawner.body_pieces(b):
			var type := str(spawner.record_of(int(piece) / 8)["type"])
			if PartLibrary.is_aero_panel(type):
				wings += 1
			elif int(piece) / 8 != uid and not ["Basic", "Structural", "Advanced"].has(PartLibrary.category(type)):
				ok = false
		if ok and wings > 0:
			out.append(uid)
	out.sort()
	return out


func _check_poses() -> void:
	ticks += 1
	if ticks % 30 != 0:
		return
	# Every carried wing's face is its built face turned by the hinge's angle.
	var worst := 0.0
	var angles: Dictionary = spawner.control_angles()
	for item in spawner.get("_controls"):
		var control: Dictionary = item
		if not spawner.get("_pieces").has(control["piece"]):
			continue
		var angle := deg_to_rad(float(angles[control["uid"]]))
		for held in control["panels"]:
			var built: Vector3 = held[2]
			var now: Vector3 = (held[0] as Array)[2]
			var off: float = (Basis(control["axis"] as Vector3, angle) * built - now).length()
			worst = maxf(worst, off)
	if worst > 0.0001:
		_check(false, "a wing's face is off its hinge's angle by %.5f" % worst)


func _shoot_one() -> void:
	var hinges: Array = spawner.get("_controls")
	var control: Dictionary = hinges[hinges.size() - 1]
	var held: Array = []
	for item in control["panels"]:
		held.append(item)
	spawner.destroy_part(int(control["uid"]))
	# Its wings are still there (they weld on through other parts), or gone
	# with it; either way none is left turned.
	await physics_frame
	await physics_frame
	var turned := 0
	for item in held:
		var panel: Array = (item as Array)[0]
		if spawner.get("_pieces").has((item as Array)[3]) and panel[2] != (item as Array)[2]:
			turned += 1
	_check(turned == 0, "a hinge shot off leaves its wings as built (%d of %d still turned)" % [turned, held.size()])


func _finish() -> void:
	var moved := 0
	for value in spawner.control_angles().values():
		if absf(float(value)) > 0.5:
			moved += 1
	_check(moved >= 6, "the stick moved the surfaces (%d hinges off neutral at the end)" % moved)
	if mode == "cross":
		_check(Native.cross_controls > 100 and Native.cross_differences == 0,
				"native and GDScript the same: %d hinge ticks compared, %d differences%s" % [Native.cross_controls,
				Native.cross_differences, "" if Native.cross_first == "" else " (" + Native.cross_first + ")"])
	else:
		_check(not Native.active(), "the GDScript alone flies them")
	print("CONTROL HINGE: %s" % ("PASS" if failed == 0 else "FAIL"))
	quit(1 if failed > 0 else 0)


func _drive() -> void:
	var t := clock
	Gamepad.fake = {
		"Left stick X (right +)": 0.6 * sin(t * 1.3),
		"Left stick Y (up +)": 0.5 * sin(t * 0.9 + 1.0),
		"Right stick X (right +)": 0.4 * sin(t * 0.5),
		"Right stick Y (up +)": 0.3 * cos(t * 0.7),
		"RT / R2 trigger": 0.6,
	}
