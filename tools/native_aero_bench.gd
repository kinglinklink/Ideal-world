extends SceneTree
## Prototype check: spawner.gd's wing forces (_run_aero) worked out by
## GDScript and by the native AeroKernel, which reads every body from the
## physics server itself and puts the forces back on there. The plane is
## lifted 1 km (out of ground effect) and set moving at 150 m/s, turning.
##     godot --headless --path . -s tools/native_aero_bench.gd -- "saves/F-35 Lightning II.json"

const SaveManager = preload("res://scripts/save_manager.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Aero = preload("res://scripts/aero.gd")
const Weather = preload("res://scripts/weather.gd")
const MapInfo = preload("res://scripts/map_info.gd")

var main: Node
var file := "res://saves/F-35 Lightning II.json"
var frame := 0
var spawner: Node
var grid: Node


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.ends_with(".json"):
			file = arg
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
	if frame == 5:
		main.get_node("Menus").start_game()
		Traffic.enabled = false
	if frame == 8:
		var save_name := "_native_bench"
		DirAccess.copy_absolute(ProjectSettings.globalize_path(file), SaveManager.path_for(save_name))
		var result: Dictionary = SaveManager.load_build(grid, save_name)
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("NATIVE: loaded ", result)
		main.get_node("BuildController").toggle_spawn()
	if frame == 60:
		spawner.teleport(Transform3D(Basis(), Vector3(0, 1000, 0)))
	if frame == 62:
		var nose: Vector3 = -spawner.grid_basis().z
		for item in spawner.all_bodies():
			var body := item as RigidBody3D
			body.linear_velocity = nose * 150.0 + Vector3(0, 6, 0)
			body.angular_velocity = Vector3(0.10, 0.25, -0.05)
	return done


var done := false
var phys := 0


## Run inside a physics tick, where the nodes hold what the physics server
## holds (in _process they are a tick behind it).
func _physics_process(_delta: float) -> bool:
	if frame >= 63 and not done:
		phys += 1
		if phys == 2:
			_bench()
			done = true
	return false


## The panel loop of spawner._run_aero, copied, giving each body's push and
## twist instead of putting them on.
func _reference(delta: float, order: Array) -> PackedVector3Array:
	var bodies: Dictionary = {}
	var lift_slope := 4.0
	var stall_low := deg_to_rad(Aero.STALL_ANGLE - Aero.STALL_BLEND)
	var stall_high := deg_to_rad(Aero.STALL_ANGLE + Aero.STALL_BLEND)
	var skin_max := Aero.SKIN_CL_MAX
	var skin_hold := deg_to_rad(Aero.SKIN_HOLD_TO)
	var skin_fade := (PI / 2.0) / (PI / 2.0 - skin_hold)
	for body in order:
		var frame_: Transform3D = body.global_transform
		var active: bool = not (body.freeze or body.sleeping)
		bodies[body] = [frame_.basis, frame_.basis * body.center_of_mass, body.linear_velocity, body.angular_velocity,
				Weather.wind_at(frame_.origin), Aero.air_density(frame_.origin.y), Vector3.ZERO, Vector3.ZERO, active,
				body.mass, frame_.origin]
	for panel in spawner._panels:
		var entry: Variant = spawner._pieces.get(panel[0])
		if entry == null or entry["body"] == null:
			continue
		var body: RigidBody3D = entry["body"]
		var state: Array = bodies[body]
		if not state[8]:
			continue
		var basis: Basis = state[0]
		var arm: Vector3 = basis * (panel[1] as Vector3)
		var from_mass_centre: Vector3 = arm - (state[1] as Vector3)
		var moving: Vector3 = (state[2] as Vector3) + (state[3] as Vector3).cross(from_mass_centre) - (state[4] as Vector3)
		var speed: float = moving.length()
		if speed < 0.05:
			continue
		var normal: Vector3 = basis * (panel[2] as Vector3)
		var heading: Vector3 = moving / speed
		var facing: float = heading.dot(normal)
		var sine: float = minf(absf(facing), 1.0)
		var angle: float = asin(sine)
		var stalled: float
		if panel[5]:
			stalled = 0.0 if angle <= skin_hold else 1.0
		else:
			stalled = smoothstep(stall_low, stall_high, angle)
		var lift_gain := 1.0
		var drag_cut := 1.0
		var pressure: float = 0.5 * float(state[5]) * speed * speed * float(panel[3])
		var force := Vector3.ZERO
		if not panel[4]:
			force = -heading * (pressure * (0.01 + 2.0 * sine * sine * lerpf(drag_cut, 1.0, stalled)))
		var across: Vector3 = normal - heading * facing
		if across.length_squared() > 0.00000001:
			var lift_way: Vector3 = across.normalized() * -signf(facing)
			var gain: float = lift_gain if lift_way.y > 0.0 else 1.0
			var coefficient: float
			if panel[5]:
				coefficient = minf(lift_slope * angle, skin_max) * gain if angle <= skin_hold \
						else skin_max * sin((PI / 2.0 - angle) * skin_fade)
			else:
				coefficient = lerpf(lift_slope * angle * gain, sin(2.0 * angle), stalled)
			force += lift_way * (pressure * coefficient)
		force = force.limit_length(0.5 * float(state[9]) * speed / delta)
		state[6] = (state[6] as Vector3) + force
		state[7] = (state[7] as Vector3) + from_mass_centre.cross(force)
	var out := PackedVector3Array()
	for body in order:
		out.append(bodies[body][6])
		out.append(bodies[body][7])
	return out


func _bench() -> void:
	if not ClassDB.class_exists("AeroKernel"):
		print("NATIVE: the extension isn't loaded")
		return
	var delta := 1.0 / 240.0
	var order: Array = []
	var index: Dictionary = {}
	var panel_body := PackedInt32Array()
	var arms := PackedVector3Array()
	var normals := PackedVector3Array()
	var areas := PackedFloat64Array()
	var flags := PackedInt32Array()
	for panel in spawner._panels:
		var entry: Variant = spawner._pieces.get(panel[0])
		if entry == null or entry["body"] == null:
			continue
		var body: RigidBody3D = entry["body"]
		if not index.has(body):
			index[body] = order.size()
			order.append(body)
		panel_body.append(index[body])
		arms.append(panel[1])
		normals.append(panel[2])
		areas.append(panel[3])
		flags.append((1 if panel[4] else 0) | (2 if panel[5] else 0))
	var rids: Array[RID] = []
	var centres := PackedVector3Array()
	var masses := PackedFloat64Array()
	for body in order:
		rids.append((body as RigidBody3D).get_rid())
		centres.append((body as RigidBody3D).center_of_mass)
		masses.append((body as RigidBody3D).mass)
	var skin_hold := deg_to_rad(Aero.SKIN_HOLD_TO)
	var constants := PackedFloat64Array([4.0, deg_to_rad(Aero.STALL_ANGLE - Aero.STALL_BLEND), deg_to_rad(Aero.STALL_ANGLE + Aero.STALL_BLEND),
			Aero.SKIN_CL_MAX, skin_hold, (PI / 2.0) / (PI / 2.0 - skin_hold), Aero.SEA_LEVEL_AIR, MapInfo.BASE_ELEVATION,
			Aero.AIR_SCALE_HEIGHT])
	var kernel: Object = ClassDB.instantiate("AeroKernel")
	kernel.setup(rids, centres, masses, panel_body, arms, normals, areas, flags, constants)
	var winds := PackedVector3Array()
	for body in order:
		winds.append(Weather.wind_at((body as RigidBody3D).global_position))
	kernel.set_winds(winds)
	print("NATIVE: wind at the plane %s" % str(winds[0]))
	print("NATIVE: %d wing panels on %d bodies; %d bodies in all; centre of mass mode %d" % [panel_body.size(), order.size(),
			spawner.all_bodies().size(), (order[0] as RigidBody3D).center_of_mass_mode])

	# 1. The same forces?
	var want := _reference(delta, order)
	var got: PackedVector3Array = kernel.compute(delta)
	var exact := 0
	var worst := 0.0
	for i in want.size():
		if want[i] == got[i]:
			exact += 1
		else:
			var size := maxf(want[i].length(), 1e-9)
			worst = maxf(worst, (want[i] - got[i]).length() / size)
	print("NATIVE: push and twist on %d bodies: %d of %d vectors identical to the bit, worst relative difference %s" % [order.size(),
			exact, want.size(), String.num_scientific(worst)])
	print("NATIVE: e.g. body 0 push GDScript %s native %s" % [str(want[0]), str(got[0])])

	# 2. Time a whole tick of wing forces: GDScript's own _run_aero against
	# the native read, work out and put on.
	var runs := 2000
	var started := Time.get_ticks_usec()
	for t in runs:
		spawner._run_aero(delta)
	var gd_ms := float(Time.get_ticks_usec() - started) / 1000.0 / runs
	var native_ms: float = kernel.run_ticks(runs, delta) / runs
	print("NATIVE: one tick of wing forces: GDScript %.4f ms, native %.4f ms (%.0f times faster)" % [gd_ms, native_ms, gd_ms / maxf(native_ms, 1e-9)])
