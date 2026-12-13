extends SceneTree
## How fast each weapon rack reloads, measured in the game: the build is put
## in the air at 1500 m and 200 m/s, a button is pressed, and every reload
## gate's "loaded" output is watched: the time from the rack letting go to
## the next weapon on it is its reload.
##     godot --headless --path . -s tools/reload_test.gd -- <plane.json> ["B / Circle"] ["X / Square"]
## Each button named is pressed for 0.2 s at 1 s, and again at 5 s.

const SaveManager = preload("res://scripts/save_manager.gd")
const Gamepad = preload("res://scripts/gamepad.gd")

var main: Node
var spawner: Node
var grid: Node
var controller: Node
var frame := 0
var file := ""
var buttons: Array = []
var clock := 0.0
var flying := false
var last: Dictionary = {}       # uid -> loaded (0 or 1)
var let_go: Dictionary = {}     # uid -> time the rack let go
var reloads: Array = []         # seconds, one for each reload seen
var fired := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	file = args[0]
	buttons = args.slice(1)
	if buttons.is_empty():
		buttons = ["B / Circle"]
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _process(delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
		controller = main.get_node("BuildController")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		DirAccess.copy_absolute(file, SaveManager.path_for("_reload_test"))
		print("RELOAD: loaded ", SaveManager.load_build(grid, "_reload_test"))
		DirAccess.remove_absolute(SaveManager.path_for("_reload_test"))
		controller.toggle_spawn()
		print("RELOAD: seated ", controller.sit_in(spawner))
	if frame == 12:
		var body: RigidBody3D = spawner.heaviest_body()
		var forward: Vector3 = body.global_transform.basis.z
		for item in spawner.all_bodies():
			var rb := item as RigidBody3D
			rb.global_position += Vector3(0, 1500.0, 0)
			rb.linear_velocity = forward * 200.0
		spawner.teleported.emit()
		flying = true
	if not flying:
		return false
	clock += delta
	var held := {}
	for at in [1.0, 5.0]:
		if clock >= at and clock < at + 0.2:
			for button in buttons:
				held[button] = 1.0
	Gamepad.fake = held
	for key in spawner._reload_gates:
		var uid: int = key
		var now := int(float(spawner.outputs_of(uid).get("loaded", 0.0)))
		var was := int(last.get(uid, now))
		if was == 1 and now == 0:
			let_go[uid] = clock
			fired += 1
		elif was == 0 and now == 1 and let_go.has(uid):
			reloads.append(clock - float(let_go[uid]))
			let_go.erase(uid)
		last[uid] = now
	if clock >= 9.0:
		reloads.sort()
		var total := 0.0
		for r in reloads:
			total += float(r)
		print("RELOAD: %d racks, %d let go, %d reloaded" % [spawner._reload_gates.size(), fired, reloads.size()])
		if not reloads.is_empty():
			print("RELOAD: reload time min %.2f s, mean %.2f s, max %.2f s" % [reloads[0], total / reloads.size(), reloads[-1]])
		quit(0)
		return true
	return false
