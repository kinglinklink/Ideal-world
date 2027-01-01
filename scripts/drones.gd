extends Node3D
## Stored drones: what a drone bay (a part, defence.gd) holds and lets go.
##
## A bay keeps up to MAX_STORED copies of one saved build in a stack under it,
## wings folded, and the jet carries them where you can see them through the
## open doors. Launched, they drop out one after another from the bottom of
## the stack, unfold, light their engines and form up on you. They fly
## themselves: no part of a drone is simulated, each is one body flown by a
## flight model, like the enemy jets (enemy_jets.gd), so six cost little.
##
## What they do, by the bay's inputs (each a press):
##   Launch / recall   all out; pressed again, all home
##   Attack            each hunts its own target within ATTACK_REACH of you
##   Form up           back beside you; they shoot down jets that are after
##                     you within GUARD_REACH
##   Strike            everything they have at the target nearest your aim,
##                     and at those beside it
##
## Whatever the order, they shoot down missiles that come for you.
##
## Each carries small missiles that come back after the bay's reload time. A
## drone back in the bay is mended and loaded. One that is shot down is
## built again in the bay after the bay's rebuild time.
##
## They see what you would call hostile: with the wanted system on, only
## ground units that are after you (Strike takes anything you aim at).
##
## Positions are in map coordinates (origin.gd), as the enemy jets' are.

const Origin = preload("res://scripts/origin.gd")
const Units = preload("res://scripts/units.gd")
const Sound = preload("res://scripts/sound.gd")
const Vfx = preload("res://scripts/vfx.gd")
const Wanted = preload("res://scripts/wanted.gd")
const Profiler = preload("res://scripts/profiler.gd")
const ThrustPlume = preload("res://scripts/thrust_plume.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")
const SaveManager = preload("res://scripts/save_manager.gd")
const GroundTargets = preload("res://scripts/ground_targets.gd")

const GRAVITY := 9.81
const MAX_STORED := 12
const DOOR_TIME := 0.55          # s the doors get before the first one drops
const GAP := 0.28                # s between drops
const DOOR_HOLD := 1.0           # s the doors stay open after the last
const DOORS_SHUT := 1.5          # s after the signal: the doors have swung to
const DROP_TIME := 0.55          # s falling beside the jet before it flies itself
const LOW := 8.0                 # m under the bay: less, and they slide out to the sides instead
const CLEAR := 0.45              # m they keep off whatever is under a parked jet
const UNFOLD := Vector2(0.12, 0.45)   # s after the drop: the wings start out, and are out
const DOCK_TIME := 1.1           # s from under the bay back into it
const SERVICE_TIME := 5.0        # s in the bay to mend and load one
const HEALTH := 260.0
const TOP_SPEED := 1900.0        # m/s
const SIDE_G := 45.0             # the hardest they turn
const PUSH_G := 26.0             # and speed up or slow down
const ATTACK_REACH := 10000.0    # m round you
const GUARD_REACH := 3000.0
const INTERCEPT_REACH := 3500.0  # m: missiles after you are shot at within this
const INTERCEPTORS := 2          # at each of those, from two drones
const FIRE_AIR := 4500.0         # m
const FIRE_GROUND := 3200.0
const FIRE_CONE := 60.0          # degrees off the nose
const SHOT_GAP := 0.35           # s between one drone's missiles
const STRIKE_CONE := 25.0        # degrees from where you look
const GROUP_GROUND := 350.0      # m from it: a strike takes those as well
const GROUP_AIR := 1200.0
const FLOOR := 35.0              # m over the ground, at least
# The little missiles.
const SHOT := {"length": 0.75, "width": 0.07, "boost": 70.0, "burn": 1.3, "turn_g": 85.0, "life": 9.0,
		"fuse": 5.0, "blast": 14.0, "drag": 0.00006}
const BLAST_HP_PER_METRE := 1000.0   # as combat.gd's

var terrain: Node = null
var player: Node3D = null
var combat: Node = null              # its structures take the drones' blasts
var fire: Node = null                # enemy_fire.gd
var jets: Node = null                # enemy_jets.gd
var ground: Node = null              # ground_targets.gd

signal news(text: String, subtitle: String)

var _bays: Array = []                # see add_bay
var _shots: Array = []               # missiles in the air: see _launch_shot
var _looks: Dictionary = {}          # build name -> {"parts", "size", "fold", "folded"}
var _targets: Array = []             # [{"id", "ground", "position" (world), "velocity", ...}], renewed often
var _look_timer := 0.0
var _clock := 0.0
var _shot_mesh: Dictionary = {}
var stats := {"launched": 0, "stored": 0, "lost": 0, "shots": 0, "hits": 0, "kills": 0, "intercepted": 0}


func _ready() -> void:
	add_to_group("drones")


# --- Bays ------------------------------------------------------------------------------

## Takes a spawned drone bay on. defence.gd keeps the outputs it returns.
func add_bay(uid: int, spawner: Node3D, props: Dictionary) -> Dictionary:
	var count := clampi(int(props.get("count", 6.0)), 1, MAX_STORED)
	var out := {"stored": float(count), "out": 0.0, "open": 0.0, "ready": 0.0, "mode": 0.0}
	var bay := {"uid": uid, "spawner": spawner, "out": out, "count": count, "build": str(props.get("build", "Stealth Drone")),
			"missiles": clampi(int(props.get("missiles", 4.0)), 0, 8), "reload": maxf(float(props.get("reload", 6.0)), 0.1),
			"rebuild": float(props.get("rebuild", 40.0)), "tap": maxf(float(props.get("tap", 0.0)), 0.0),
			"fold": maxf(float(props.get("fold", 0.0)), 0.0),
			"held": {}, "mode": "stored", "drones": [], "rack": null, "wait": 0.0, "open": 0.0, "strike": [],
			"forward": Vector3.FORWARD, "up": Vector3.UP, "velocity": Vector3.ZERO, "last_velocity": Vector3.ZERO,
			"push": Vector3.ZERO, "shut": 0.0, "doors": _opens_something(uid, spawner)}
	_bays.append(bay)
	var rack := Node3D.new()
	rack.name = "DroneRack"
	add_child(rack)
	bay["rack"] = rack
	for slot in count:
		(bay["drones"] as Array).append(_new_drone(bay, slot))
	_place_rack(bay, 0.0)
	return out


## Whether anything is linked to the bay's "Doors open".
func _opens_something(uid: int, spawner: Node3D) -> bool:
	var records: Dictionary = spawner.all_records()
	for key in records:
		for source in ((records[key] as Dictionary).get("links", {}) as Dictionary).values():
			if int((source as Dictionary).get("part", 0)) == uid and str((source as Dictionary).get("output", "")) == "open":
				return true
	return false


func remove_bays(spawner: Node3D) -> void:
	for index in range(_bays.size() - 1, -1, -1):
		var bay: Dictionary = _bays[index]
		if bay["spawner"] != spawner:
			continue
		for item in bay["drones"]:
			_free_drone(item)
		if is_instance_valid(bay["rack"]):
			(bay["rack"] as Node).queue_free()
		_bays.remove_at(index)


func bays() -> Array:
	return _bays


## Your drones in the air, for the map: [{"position" (world), "velocity"}].
func friends() -> Array:
	var list: Array = []
	for bay in _bays:
		for item in (bay as Dictionary)["drones"]:
			if str((item as Dictionary)["state"]) in ["drop", "out", "dock"]:
				list.append({"position": Origin.to_world((item as Dictionary)["at"]), "velocity": (item as Dictionary)["velocity"]})
	return list


## The bay you are flying, or the first there is, or {}.
func your_bay() -> Dictionary:
	return _bays[0] if not _bays.is_empty() else {}


func _new_drone(bay: Dictionary, slot: int) -> Dictionary:
	var look := _make_look(str(bay["build"]), int(bay["missiles"]), float(bay["fold"]))
	(bay["rack"] as Node3D).add_child(look)
	var shots: Array = []
	for index in int(bay["missiles"]):
		shots.append(0.0)
	return {"slot": slot, "state": "stored", "look": look, "body": null, "at": Vector3.ZERO, "velocity": Vector3.ZERO,
			"up": Vector3.UP, "health": HEALTH, "shots": shots, "next_shot": 0.0, "time": 0.0, "row": float(slot),
			"target": {}, "away": 0.0, "away_from": Vector3.UP, "from": Vector3.ZERO, "offset": Vector3.ZERO,
			"rate": Vector3.ZERO, "low": INF, "service": 0.0, "push": 0.0, "smoke": null}


func _free_drone(drone: Dictionary) -> void:
	for key in ["body", "look"]:
		if drone[key] != null and is_instance_valid(drone[key]):
			(drone[key] as Node).queue_free()
	drone["body"] = null
	drone["look"] = null


# --- Looks -----------------------------------------------------------------------------

## A drone's look, from its saved build: the middle, and each wing on a
## pivot at the fold line so it can fold over the back. Made once for each
## build, the meshes shared.
func _make_look(build: String, missiles: int, fold: float) -> Node3D:
	var key := "%s|%.3f" % [build, fold]
	if not _looks.has(key):
		_looks[key] = _read_build(build, fold)
	var entry: Dictionary = _looks[key]
	var look := Node3D.new()
	look.name = "Drone"
	look.set_meta("entry", entry)
	for name in ["Middle", "Left", "Right"]:
		var mesh: Mesh = (entry["parts"] as Dictionary).get(name, null)
		var pivot := Node3D.new()
		pivot.name = name
		pivot.position = (entry["pivots"] as Dictionary).get(name, Vector3.ZERO)
		look.add_child(pivot)
		if mesh != null:
			var shown := MeshInstance3D.new()
			shown.mesh = mesh
			shown.position = -pivot.position
			pivot.add_child(shown)
	var size: Vector3 = entry["size"]
	var rack := Node3D.new()
	rack.name = "Missiles"
	look.add_child(rack)
	for index in missiles:
		var shot := _shot_look(false)
		shot.name = "Shot%d" % index
		var side := 1.0 if index % 2 == 0 else -1.0
		var row := float(index / 2)
		shot.position = Vector3(side * (0.13 + 0.16 * row), float(entry["belly"]) - 0.045, size.z * 0.02 - 0.12 * row)
		rack.add_child(shot)
	var plume: Node3D = ThrustPlume.make(maxf(size.y * 0.75, 0.16))
	plume.name = "Plume"
	plume.position = Vector3(0.0, float(entry["tail_up"]), -size.z * 0.5)
	plume.rotation = Vector3(0.0, PI, 0.0)
	plume.visible = false
	look.add_child(plume)
	return look


func _read_build(build: String, fold: float) -> Dictionary:
	var grid: Node3D = BuildGrid.new()
	grid.visible = false
	add_child(grid)
	var loaded: Dictionary = SaveManager.load_build_file(grid, SaveManager.path_for(build)) if SaveManager.exists(build) else {"error": "none"}
	if str(loaded.get("error", "")) != "" or grid.all_uids().is_empty():
		push_warning("Drone bay: no saved build named \"%s\"" % build)
		grid.queue_free()
		return _plain_look()
	var box := AABB()
	var first := true
	for uid in grid.all_uids():
		var bounds: AABB = BuildGrid.bounds_of(grid.get_part(uid))
		box = bounds if first else box.merge(bounds)
		first = false
	var centre := box.get_center()
	var tools: Dictionary = {"Middle": {}, "Left": {}, "Right": {}}   # name -> material -> SurfaceTool
	for uid in grid.all_uids():
		if BuildGrid.is_hidden_control(grid.get_part(uid)):
			continue
		var node: Node3D = grid.get_node_for(uid)
		var middle: Vector3 = BuildGrid.bounds_of(grid.get_part(uid)).get_center() - centre
		var side := "Middle"
		if fold > 0.0 and absf(middle.x) > fold:
			side = "Left" if middle.x > 0.0 else "Right"
		for child in node.find_children("*", "MeshInstance3D", true, false):
			var shown := child as MeshInstance3D
			var place := Transform3D(Basis.IDENTITY, -centre) * node.transform * shown.transform
			for surface in shown.mesh.get_surface_count():
				var paint: Material = shown.get_active_material(surface)
				var pile: Dictionary = tools[side]
				if not pile.has(paint):
					pile[paint] = SurfaceTool.new()
				(pile[paint] as SurfaceTool).append_from(shown.mesh, surface, place)
	var parts: Dictionary = {}
	for side in tools:
		var mesh: ArrayMesh = null
		for paint in tools[side]:
			mesh = (tools[side][paint] as SurfaceTool).commit(mesh)
			mesh.surface_set_material(mesh.get_surface_count() - 1, paint)
		if mesh != null:
			parts[side] = mesh
	grid.queue_free()
	var hinge := Vector3(fold, box.size.y * 0.16, 0.0)
	return {"parts": parts, "size": box.size, "belly": -box.size.y * 0.5, "tail_up": 0.0,
			"pivots": {"Left": hinge, "Right": Vector3(-hinge.x, hinge.y, 0.0)},
			"folded": box.size.y + (0.02 if fold > 0.0 else 0.0)}


## No such save: a plain grey dart.
func _plain_look() -> Dictionary:
	var mesh := PrismMesh.new()
	mesh.size = Vector3(1.8, 2.0, 0.2)
	var tool := SurfaceTool.new()
	tool.append_from(mesh, 0, Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3.ZERO))
	var made := tool.commit()
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.2, 0.22, 0.26)
	made.surface_set_material(0, paint)
	return {"parts": {"Middle": made}, "size": Vector3(1.8, 0.2, 2.0), "belly": -0.1, "tail_up": 0.0, "pivots": {},
			"folded": 0.25}


## 1 folded flat over the back, 0 out.
func _fold(look: Node3D, amount: float) -> void:
	var turn := PI * 0.985 * amount
	(look.get_node("Left") as Node3D).rotation = Vector3(0.0, 0.0, turn)
	(look.get_node("Right") as Node3D).rotation = Vector3(0.0, 0.0, -turn * 0.97)


## One little missile; in the air with a flame and a trail.
func _shot_look(flying: bool) -> Node3D:
	if _shot_mesh.is_empty():
		var white := StandardMaterial3D.new()
		white.albedo_color = Color(0.88, 0.9, 0.92)
		white.roughness = 0.45
		var dark := StandardMaterial3D.new()
		dark.albedo_color = Color(0.10, 0.11, 0.13)
		var glow := StandardMaterial3D.new()
		glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		glow.albedo_color = Color(0.6, 0.85, 1.0)
		glow.emission_enabled = true
		glow.emission = Color(0.35, 0.65, 1.0)
		glow.emission_energy_multiplier = 7.0
		var width: float = SHOT["width"]
		var length: float = SHOT["length"]
		var tube := CylinderMesh.new()
		tube.top_radius = width * 0.5
		tube.bottom_radius = width * 0.5
		tube.height = length
		tube.radial_segments = 8
		tube.rings = 1
		var nose := CylinderMesh.new()
		nose.top_radius = 0.0
		nose.bottom_radius = width * 0.5
		nose.height = width * 2.2
		nose.radial_segments = 8
		nose.rings = 1
		var fin := BoxMesh.new()
		fin.size = Vector3(width * 2.8, 0.008, width * 1.8)
		var flame := CylinderMesh.new()
		flame.top_radius = width * 0.5
		flame.bottom_radius = 0.0
		flame.height = width * 9.0
		flame.radial_segments = 8
		flame.rings = 1
		var mesh: ArrayMesh = null
		var along := Basis(Vector3.RIGHT, PI * 0.5)   # a cylinder's top to +Z, the nose
		var body := SurfaceTool.new()
		body.append_from(tube, 0, Transform3D(along, Vector3.ZERO))
		mesh = body.commit(mesh)
		mesh.surface_set_material(0, white)
		var rest := SurfaceTool.new()
		rest.append_from(nose, 0, Transform3D(along, Vector3(0.0, 0.0, length * 0.5 + width * 1.1)))
		for turn in [PI * 0.25, PI * 0.75]:
			rest.append_from(fin, 0, Transform3D(Basis(Vector3.BACK, turn), Vector3(0.0, 0.0, -length * 0.5 + width)))
		mesh = rest.commit(mesh)
		mesh.surface_set_material(1, dark)
		_shot_mesh = {"mesh": mesh, "flame": flame, "glow": glow}
	var look := Node3D.new()
	var shown := MeshInstance3D.new()
	shown.mesh = _shot_mesh["mesh"]
	look.add_child(shown)
	if flying:
		var burning := MeshInstance3D.new()
		burning.name = "Flame"
		burning.mesh = _shot_mesh["flame"]
		burning.material_override = _shot_mesh["glow"]
		burning.rotation = Vector3(PI * 0.5, 0.0, 0.0)
		burning.position = Vector3(0.0, 0.0, -float(SHOT["length"]) * 0.5 - float(SHOT["width"]) * 4.5)
		look.add_child(burning)
		var trail := Vfx.make_trail(0.35)
		trail.name = "Trail"
		trail.rotation = Vector3(0.0, PI, 0.0)
		trail.position = Vector3(0.0, 0.0, -float(SHOT["length"]) * 0.5)
		look.add_child(trail)
	return look


# --- Each tick -------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if _bays.is_empty() and _shots.is_empty():
		return
	var started := Profiler.start()
	_clock += delta
	_look_timer -= delta
	if _look_timer <= 0.0:
		_look_timer = 0.15
		_find_targets()
	for item in _bays:
		_run_bay(item, delta)
	_run_shots(delta)
	Profiler.add("drones", started)


func _run_bay(bay: Dictionary, delta: float) -> void:
	var spawner: Node3D = bay["spawner"]
	if not is_instance_valid(spawner):
		return
	var place: Array = spawner.part_frame(int(bay["uid"]))
	bay["alive"] = not place.is_empty()
	if bool(bay["alive"]):
		var frame: Transform3D = place[0]
		var body: RigidBody3D = place[1]
		bay["frame"] = frame
		var velocity := body.linear_velocity
		# Put somewhere else at once (To runway, a respawn): they go with it.
		var here := Origin.to_map(frame.origin)
		var jump := here - (bay.get("here", here) as Vector3)
		bay["here"] = here
		if jump.length() > 200.0 + velocity.length() * delta * 2.0:
			for item in bay["drones"]:
				if str((item as Dictionary)["state"]) == "out":
					(item as Dictionary)["at"] = ((item as Dictionary)["at"] as Vector3) + jump
					(item as Dictionary)["velocity"] = velocity
		bay["push"] = (bay["push"] as Vector3).lerp((velocity - (bay["last_velocity"] as Vector3)) / delta, minf(delta * 20.0, 1.0))
		bay["last_velocity"] = velocity
		bay["velocity"] = velocity
		bay["spin"] = body.angular_velocity
		bay["forward"] = frame.basis.z.normalized()
		# The way up the formation leans, a moment behind the jet's own.
		bay["up"] = (bay["up"] as Vector3).lerp(frame.basis.y.normalized(), minf(delta * 4.0, 1.0)).normalized()
		_run_inputs(bay, delta)
	_place_rack(bay, delta)
	_run_doors(bay, delta)
	var stored := 0
	var flying := 0
	var ready := 0
	for item in bay["drones"]:
		var drone: Dictionary = item
		_reload(bay, drone, delta)
		match str(drone["state"]):
			"stored":
				if float(drone["service"]) <= 0.0:
					stored += 1
			"drop":
				_fall_out(bay, drone, delta)
			"out":
				_fly(bay, drone, delta)
			"dock":
				_dock(bay, drone, delta)
			"lost":
				drone["service"] = float(drone["service"]) - delta
				if float(bay["rebuild"]) > 0.0 and float(drone["service"]) <= 0.0 and bool(bay["alive"]):
					var fresh := _new_drone(bay, int(drone["slot"]))
					fresh["row"] = float(bay["count"])
					fresh["hung"] = -1.0
					drone.merge(fresh, true)
		if str(drone["state"]) in ["drop", "out", "dock"]:
			flying += 1
			for wait in drone["shots"]:
				if float(wait) <= 0.0:
					ready += 1
	var out: Dictionary = bay["out"]
	out["stored"] = float(stored)
	out["out"] = float(flying)
	out["ready"] = float(ready)
	out["open"] = 1.0 if float(bay["open"]) > 0.0 else 0.0
	out["mode"] = {"stored": 0.0, "form": 1.0, "attack": 2.0, "strike": 3.0, "return": 4.0}.get(str(bay["mode"]), 0.0)
	if flying == 0 and str(bay["mode"]) != "stored" and not _launching(bay):
		bay["mode"] = "stored"


func _reload(bay: Dictionary, drone: Dictionary, delta: float) -> void:
	var shots: Array = drone["shots"]
	var quick := 4.0 if str(drone["state"]) == "stored" else 1.0
	if str(drone["state"]) == "stored" and float(drone["service"]) > 0.0:
		drone["service"] = float(drone["service"]) - delta
	for index in shots.size():
		if float(shots[index]) <= 0.0:
			continue
		shots[index] = float(shots[index]) - delta * quick
		if float(shots[index]) <= 0.0 and drone["look"] != null:
			((drone["look"] as Node3D).get_node("Missiles").get_child(index) as Node3D).visible = true


# --- The buttons -----------------------------------------------------------------------

func _run_inputs(bay: Dictionary, delta: float) -> void:
	var spawner: Node3D = bay["spawner"]
	var links: Dictionary = spawner.record_of(int(bay["uid"])).get("links", {})
	var held: Dictionary = bay["held"]
	for port in ["launch", "attack", "form", "strike"]:
		var on: bool = spawner.input_value(links, port, 0.0) != 0.0
		var was := float(held.get(port, -1.0))
		var tap: float = bay["tap"]
		if on:
			held[port] = maxf(was, 0.0) + delta
			if tap <= 0.0 and was < 0.0:
				command(bay, port)
		else:
			if tap > 0.0 and was >= 0.0 and was <= tap:
				command(bay, port)
			held[port] = -1.0


## One of the bay's commands: "launch" (or home again), "attack", "form",
## "strike".
func command(bay: Dictionary, what: String) -> void:
	var mode := str(bay["mode"])
	match what:
		"launch":
			if mode == "stored" or mode == "return":
				_launch(bay, "form")
			else:
				bay["mode"] = "return"
				news.emit("Drones coming home", "")
		"attack", "form":
			if mode == "stored":
				_launch(bay, what)
			else:
				bay["mode"] = what
				news.emit("Drones attack" if what == "attack" else "Drones form up", "")
		"strike":
			var found := _aimed_at(bay)
			if found.is_empty():
				news.emit("No target", "Look at one within %d degrees" % int(STRIKE_CONE))
				return
			if mode == "stored":
				_launch(bay, "strike")
			bay["mode"] = "strike"
			bay["strike"] = _group_of(found)
			var more := (bay["strike"] as Array).size() - 1
			news.emit("Drones strike", str(found.get("name", "")) + (" and %d beside it" % more if more > 0 else ""))
	for item in bay["drones"]:
		(item as Dictionary)["target"] = {}


func _launch(bay: Dictionary, mode: String) -> void:
	bay["mode"] = mode
	var any := false
	for item in bay["drones"]:
		var drone: Dictionary = item
		if str(drone["state"]) == "stored" and float(drone["service"]) <= 0.0:
			drone["go"] = true
			any = true
	if any and float(bay["open"]) <= 0.0:
		bay["wait"] = DOOR_TIME
	news.emit("Drones away" if any else "No drones ready", "")


func _launching(bay: Dictionary) -> bool:
	for item in bay["drones"]:
		if bool((item as Dictionary).get("go", false)):
			return true
	return false


## The doors, and the next one out.
func _run_doors(bay: Dictionary, delta: float) -> void:
	bay["open"] = maxf(float(bay["open"]) - delta, 0.0)
	bay["wait"] = maxf(float(bay["wait"]) - delta, 0.0)
	for item in bay["drones"]:
		if str((item as Dictionary)["state"]) == "dock" or bool((item as Dictionary).get("near", false)):
			bay["open"] = DOOR_HOLD
	if not _launching(bay):
		return
	bay["open"] = DOOR_HOLD
	if float(bay["wait"]) > 0.0 or not bool(bay["alive"]):
		return
	var next: Dictionary = {}
	for item in bay["drones"]:
		var drone: Dictionary = item
		if bool(drone.get("go", false)) and (next.is_empty() or float(drone["row"]) < float(next["row"])):
			next = drone
	bay["wait"] = GAP
	_let_go(bay, next)


# --- In the bay ------------------------------------------------------------------------

## Where a stored drone hangs, in the bay part's own frame: the lowest row
## is the next out.
func _slot_at(bay: Dictionary, row: float) -> Vector3:
	var entry: Dictionary = _looks["%s|%.3f" % [bay["build"], bay["fold"]]]
	var step: float = float(entry["folded"]) + 0.015
	var size: Vector3 = Units.to_metres(bay["spawner"].record_of(int(bay["uid"])).get("size", Vector3.ZERO)) if bool(bay.get("alive", true)) else Vector3.ZERO
	# The stack hangs from the bay's underside, packed to the bottom row.
	return Vector3(0.0, -size.y * 0.5 - step * (float(bay["count"]) - 0.5 - row), 0.0)


func _place_rack(bay: Dictionary, delta: float) -> void:
	var rack: Node3D = bay["rack"]
	var place: Array = bay["spawner"].part_frame(int(bay["uid"]))
	if place.is_empty():
		rack.visible = false
		return
	var frame: Transform3D = place[0]
	bay["frame"] = frame
	# Behind closed doors there is nothing to see, so nothing to draw.
	bay["shut"] = 0.0 if float(bay["open"]) > 0.0 else float(bay["shut"]) + delta
	rack.visible = not bool(bay["doors"]) or float(bay["shut"]) < DOORS_SHUT
	if not rack.visible and not bool(bay.get("settling", true)):
		return
	rack.global_transform = Transform3D(frame.basis.orthonormalized(), frame.origin)
	bay["settling"] = false
	# Those left settle down the stack.
	var stored: Array = []
	for item in bay["drones"]:
		if str((item as Dictionary)["state"]) == "stored":
			stored.append(item)
	stored.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["row"]) < float(b["row"]))
	for index in stored.size():
		var drone: Dictionary = stored[index]
		drone["row"] = move_toward(float(drone["row"]), float(index), delta * 7.0) if delta > 0.0 else float(index)
		if float(drone["row"]) != float(index):
			bay["settling"] = true
		if float(drone.get("hung", -1.0)) == float(drone["row"]):
			continue
		drone["hung"] = drone["row"]
		var look: Node3D = drone["look"]
		look.position = _slot_at(bay, float(drone["row"]))
		look.rotation = Vector3.ZERO
		_fold(look, 1.0)


func _let_go(bay: Dictionary, drone: Dictionary) -> void:
	drone["go"] = false
	drone["hung"] = -1.0
	drone["state"] = "drop"
	drone["time"] = 0.0
	drone["offset"] = _slot_at(bay, float(drone["row"]))
	var side := 1.0 if int(drone["slot"]) % 2 == 0 else -1.0
	drone["low"] = _room_under(bay)
	drone["rate"] = Vector3(side * 1.5, -11.0, -3.0) if float(drone["low"]) > LOW else Vector3(side * 17.0, -11.0, 0.0)
	drone["target"] = {}
	drone["near"] = false
	stats["launched"] = int(stats["launched"]) + 1
	var look: Node3D = drone["look"]
	var body := AnimatableBody3D.new()
	body.name = "Drone%d" % int(drone["slot"])
	body.collision_layer = 0      # see _place
	body.collision_mask = 0
	body.sync_to_physics = false
	body.set_meta("structure", self)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = (look.get_meta("entry") as Dictionary)["size"]
	shape.shape = box
	body.add_child(shape)
	add_child(body)
	look.get_parent().remove_child(look)
	body.add_child(look)
	look.transform = Transform3D.IDENTITY
	drone["body"] = body
	_spare_owner(bay, body)
	Sound.play_at("piston_pop", (bay["frame"] as Transform3D) * (drone["offset"] as Vector3), 2.0, 200.0, 1.3)


## How far under the bay the ground (or a deck) is, along the jet's own down:
## INF with nothing within 12 m.
func _room_under(bay: Dictionary) -> float:
	var frame: Transform3D = bay["frame"]
	var down := -frame.basis.y.normalized()
	var ray := PhysicsRayQueryParameters3D.create(frame.origin, frame.origin + down * 12.0)
	var skip: Array[RID] = []
	for other in bay["spawner"].all_bodies():
		if is_instance_valid(other):
			skip.append((other as CollisionObject3D).get_rid())
	for item in bay["drones"]:
		if (item as Dictionary)["body"] != null:
			skip.append(((item as Dictionary)["body"] as CollisionObject3D).get_rid())
	ray.exclude = skip
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	return frame.origin.distance_to(hit["position"]) if not hit.is_empty() else INF


## A drone never knocks into the jet it came from.
func _spare_owner(bay: Dictionary, body: AnimatableBody3D) -> void:
	for other in bay["spawner"].all_bodies():
		if is_instance_valid(other):
			body.add_collision_exception_with(other)


## Out of the bay: down and back from the jet, in the jet's own frame, so
## that it clears it however the jet is flying; the wings come out.
func _fall_out(bay: Dictionary, drone: Dictionary, delta: float) -> void:
	drone["time"] = float(drone["time"]) + delta
	var time: float = drone["time"]
	var rate: Vector3 = drone["rate"]
	var low: float = drone["low"]
	if low <= LOW:
		# Parked: down to the ground, then out from under the jet to the side.
		var down := (drone["offset"] as Vector3).y > CLEAR - low
		rate = Vector3(0.0 if down else rate.x, rate.y if down else 0.0, 0.0)
	drone["offset"] = (drone["offset"] as Vector3) + rate * delta
	if low <= LOW:
		(drone["offset"] as Vector3).y = maxf((drone["offset"] as Vector3).y, CLEAR - low)
	var frame: Transform3D = bay["frame"]
	var world := frame * (drone["offset"] as Vector3)
	var look: Node3D = drone["look"]
	var wait := 0.3 if low <= LOW else 0.0     # parked, the wings wait for the wheels to go by
	_fold(look, 1.0 - smoothstep(UNFOLD.x + wait, UNFOLD.y + wait, time))
	drone["at"] = Origin.to_map(world)
	drone["velocity"] = (bay["velocity"] as Vector3) + frame.basis * rate + (Vector3.UP * 12.0 if low <= LOW else Vector3.ZERO)
	drone["up"] = frame.basis.y.normalized()
	(drone["body"] as Node3D).global_transform = Transform3D(frame.basis.orthonormalized(), world)
	if time >= DROP_TIME + wait:
		drone["state"] = "out"
		drone["time"] = 0.0
		(look.get_node("Plume") as Node3D).visible = true
		Sound.play_at("fire_whoosh", world, 4.0, 500.0, 1.5)


# --- Flying ----------------------------------------------------------------------------

func _fly(bay: Dictionary, drone: Dictionary, delta: float) -> void:
	drone["time"] = float(drone["time"]) + delta
	drone["away"] = maxf(float(drone["away"]) - delta, 0.0)
	var mode := str(bay["mode"])
	_guard(bay, drone, mode == "form" or mode == "return")
	if not bool(bay["alive"]) and mode != "attack":
		bay["mode"] = "attack"     # their jet is gone: they fight on
	var plan: Array = []
	match mode:
		"attack", "strike":
			plan = _fight(bay, drone)
		"return":
			plan = _go_home(bay, drone)
	if plan.is_empty():
		plan = _form_up(bay, drone)
	if str(drone["state"]) != "out":
		return
	_move(drone, plan[0], plan[1], delta)
	_place(drone, delta)
	# Close to the jet nothing feels it there: the jet's own height finder
	# looks down past it, and would take it for the ground.
	if drone["body"] != null:
		var beside := Origin.to_map((bay["frame"] as Transform3D).origin).distance_to(drone["at"]) < 10.0
		(drone["body"] as CollisionObject3D).collision_layer = 0 if beside else Units.LAYER_BODIES


## In formation: a V each side of the jet and a little below it, leaning
## with it; with the jet slow or parked, a ring round it. Returns [the
## speed wanted, how hard to go after it, 1/s].
func _form_up(bay: Dictionary, drone: Dictionary) -> Array:
	var slot: int = drone["slot"]
	var rank := float(slot / 2 + 1)
	var side := 1.0 if slot % 2 == 0 else -1.0
	var home: Transform3D = bay["frame"]
	var leader := Origin.to_map(home.origin)
	var velocity: Vector3 = bay["velocity"]
	var speed := velocity.length()
	var at: Vector3 = drone["at"]
	var want: Vector3
	var carried := velocity
	if speed < 55.0:
		var turn := _clock * 0.75 + TAU * float(slot) / float(bay["count"])
		want = leader + Vector3(cos(turn) * 75.0, 28.0 + 5.0 * rank, sin(turn) * 75.0)
		carried = velocity + Vector3(-sin(turn), 0.0, cos(turn)) * 75.0 * 0.75
	else:
		var ahead := velocity / speed
		var up: Vector3 = bay["up"]
		var left := up.cross(ahead)
		left = left.normalized() if left.length() > 0.1 else home.basis.x.normalized()
		want = leader + left * side * (6.5 + 5.5 * rank) - ahead * (1.0 + 5.0 * rank) - up * (1.5 + 0.8 * rank)
	want.y = maxf(want.y, _ground(want) + (6.0 if speed > 55.0 else 15.0))
	var gap := want - at
	if gap.length() < 120.0 and speed >= 55.0:
		# Beside it: held there, with the jet's own push put straight on.
		drone["push"] = float((bay["push"] as Vector3).dot(carried.normalized()))
		return [carried + gap * 3.0 + (bay["push"] as Vector3) / 9.0, 9.0]
	return [carried + gap.normalized() * _rush(gap.length()), 3.0]


## How fast they close on a place `gap` metres off: as fast as they can still
## stop from.
func _rush(gap: float) -> float:
	return minf(minf(gap * 0.7, sqrt(240.0 * gap)), 650.0)


## Home: under the bay, then up into it.
func _go_home(bay: Dictionary, drone: Dictionary) -> Array:
	if not bool(bay["alive"]):
		return []
	var frame: Transform3D = bay["frame"]
	var turn := 0
	for item in bay["drones"]:
		if item != drone and str((item as Dictionary)["state"]) in ["out", "dock"] and int((item as Dictionary)["slot"]) < int(drone["slot"]):
			turn += 1
	if turn > 0 and (bay["velocity"] as Vector3).length() < 55.0:
		return []      # a parked or hovering jet: the rest go on round it till it is their turn
	# One after another: the rest wait further back and lower.
	var spot := frame * Vector3(0.0, -4.0 - 2.5 * turn, -5.0 * turn)
	var want := Origin.to_map(spot)
	if want.y < _ground(want) + 1.5:
		want.y = _ground(want) + 1.5
	var gap := want - (drone["at"] as Vector3)
	drone["near"] = turn == 0 and gap.length() < 60.0
	if turn == 0 and gap.length() < 9.0:
		drone["state"] = "dock"
		drone["time"] = 0.0
		(drone["body"] as CollisionObject3D).collision_layer = 0
		drone["offset"] = frame.affine_inverse() * Origin.to_world(drone["at"])
		drone["from"] = drone["offset"]
		drone["low"] = _room_under(bay)
		drone["turn"] = frame.basis.orthonormalized().inverse() * (drone["body"] as Node3D).global_transform.basis.orthonormalized()
		((drone["look"] as Node3D).get_node("Plume") as Node3D).visible = false
		return []
	var velocity: Vector3 = bay["velocity"]
	if gap.length() < 120.0:
		return [velocity + gap * 3.0 + (bay["push"] as Vector3) / 9.0, 9.0]
	return [velocity + gap.normalized() * _rush(gap.length()), 3.0]


func _dock(bay: Dictionary, drone: Dictionary, delta: float) -> void:
	if not bool(bay["alive"]):
		drone["state"] = "out"
		((drone["look"] as Node3D).get_node("Plume") as Node3D).visible = true
		return
	drone["time"] = float(drone["time"]) + delta
	var share := clampf(float(drone["time"]) / DOCK_TIME, 0.0, 1.0)
	var stored := 0
	for item in bay["drones"]:
		if str((item as Dictionary)["state"]) == "stored":
			stored += 1
	var end := _slot_at(bay, float(stored))
	# Under its place first, the wings folding, then straight up into it.
	var under := Vector3(end.x, maxf(minf((drone["from"] as Vector3).y, end.y - 1.5), CLEAR - float(drone["low"])), end.z)
	var first := smoothstep(0.0, 0.6, share)
	var offset := (drone["from"] as Vector3).lerp(under, first).lerp(end, smoothstep(0.5, 1.0, share))
	var frame: Transform3D = bay["frame"]
	_fold(drone["look"], smoothstep(0.15, 0.6, share))
	var turned := Quaternion(drone["turn"] as Basis).slerp(Quaternion.IDENTITY, first)
	(drone["body"] as Node3D).global_transform = Transform3D(frame.basis.orthonormalized() * Basis(turned), frame * offset)
	drone["at"] = Origin.to_map(frame * offset)
	drone["velocity"] = bay["velocity"]
	if share >= 1.0:
		var look: Node3D = drone["look"]
		look.get_parent().remove_child(look)
		(bay["rack"] as Node3D).add_child(look)
		(drone["body"] as Node).queue_free()
		drone["body"] = null
		drone["state"] = "stored"
		drone["hung"] = -1.0
		drone["near"] = false
		drone["row"] = float(stored)
		drone["health"] = HEALTH
		drone["service"] = SERVICE_TIME
		if drone["smoke"] != null and is_instance_valid(drone["smoke"]):
			(drone["smoke"] as Node).queue_free()
		drone["smoke"] = null
		stats["stored"] = int(stats["stored"]) + 1


## The flight model: the speed it wants, as hard as `stiff` asks, held to
## what the drone can turn and push.
func _move(drone: Dictionary, want: Vector3, stiff: float, delta: float) -> void:
	var at: Vector3 = drone["at"]
	var velocity: Vector3 = drone["velocity"]
	if want.length() > TOP_SPEED:
		want = want.normalized() * TOP_SPEED
	# Keep off the ground.
	var ahead := at + velocity * 1.2
	var height := minf(at.y - _ground(at), ahead.y - _ground(ahead))
	if height < FLOOR and velocity.length() > 60.0 and stiff < 8.0:
		want.y = maxf(want.y, 0.0) + (FLOOR - height) * 2.5
	var speed := maxf(velocity.length(), 0.1)
	var forward := velocity / speed
	var push := (want - velocity) * stiff
	var along := push.dot(forward)
	var across := push - forward * along
	var most := SIDE_G * GRAVITY * (1.8 if stiff >= 8.0 else 1.0)
	if across.length() > most:
		across = across.normalized() * most
	along = clampf(along, -PUSH_G * GRAVITY, PUSH_G * GRAVITY * (1.5 if stiff >= 8.0 else 1.0))
	drone["push"] = along
	velocity += (across + forward * along) * delta
	drone["velocity"] = velocity
	drone["at"] = at + velocity * delta
	# It banks into its turns.
	var lift := across + Vector3.UP * GRAVITY
	var nose := velocity.normalized() if velocity.length() > 8.0 else ((drone["body"] as Node3D).global_transform.basis.z)
	lift -= nose * lift.dot(nose)
	if lift.length() > 0.5:
		drone["up"] = (drone["up"] as Vector3).lerp(lift.normalized(), minf(delta * 7.0, 1.0)).normalized()
	# They never fly into the ground: pressed against it, they slide over it.
	var floor_at := _ground(drone["at"]) + 0.8
	if (drone["at"] as Vector3).y < floor_at:
		(drone["at"] as Vector3).y = floor_at
		(drone["velocity"] as Vector3).y = maxf((drone["velocity"] as Vector3).y, 0.0)


func _place(drone: Dictionary, delta: float) -> void:
	var body: Node3D = drone["body"]
	if body == null or not is_instance_valid(body):
		return
	var velocity: Vector3 = drone["velocity"]
	var nose := velocity.normalized() if velocity.length() > 8.0 else body.global_transform.basis.z.normalized()
	var up: Vector3 = drone["up"]
	var left := up.cross(nose)
	if left.length() < 0.05:
		left = Vector3.RIGHT
	left = left.normalized()
	up = nose.cross(left).normalized()
	body.global_transform = Transform3D(Basis(left, up, nose), Origin.to_world(drone["at"]))
	var plume := (drone["look"] as Node3D).get_node("Plume")
	var burn := clampf(float(drone["push"]) / (PUSH_G * GRAVITY), 0.0, 1.0)
	plume.call("show_thrust", clampf(0.35 + velocity.length() / 900.0, 0.0, 1.0), burn, delta)


func _ground(at: Vector3) -> float:
	return float(terrain.height_at(at.x, at.z)) if terrain != null else 0.0


# --- Targets ---------------------------------------------------------------------------

func _find_targets() -> void:
	_targets.clear()
	if jets != null:
		# Those that have gone for you: in formation the drones start nothing.
		var hunting: Dictionary = {}
		for jet in jets.jets():
			var flight: Dictionary = jets._flight_of(jet)
			hunting[int(jet["id"])] = not flight.is_empty() and (bool(flight["engaged"]) or jets._aggro(flight))
		for item in jets.air_targets():
			var found: Dictionary = item
			found["ground"] = false
			found["hunting"] = bool(hunting.get(int(found["id"]), false)) or not Wanted.enabled
			_targets.append(found)
	if ground != null:
		var wild := not Wanted.enabled
		var after_you: Dictionary = {}
		for vehicle in ground.get("_vehicles"):
			var kind := str(vehicle["kind"])
			after_you[int(vehicle["id"])] = bool((vehicle.get("stance", {}) as Dictionary).get("hostile", false)) \
					or (wild and not GroundTargets.LAWFUL.has(kind))
		for item in ground.ground_targets():
			var found: Dictionary = item
			found["ground"] = true
			found["calm"] = not bool(after_you.get(int(found["id"]), false))
			_targets.append(found)


func _now(target: Dictionary) -> Dictionary:
	if target.is_empty():
		return {}
	for item in _targets:
		if int((item as Dictionary)["id"]) == int(target["id"]) and bool((item as Dictionary)["ground"]) == bool(target["ground"]):
			var seen: Dictionary = item
			# Renewed a few times a second: carried on between.
			var fresh: Dictionary = ground.ground_target(int(seen["id"])) if bool(seen["ground"]) else jets.air_target(int(seen["id"]))
			if fresh.is_empty():
				return {}
			fresh["ground"] = seen["ground"]
			fresh["calm"] = seen.get("calm", false)
			return fresh
	return {}


## The one nearest to where you look.
func _aimed_at(bay: Dictionary) -> Dictionary:
	var eye := get_viewport().get_camera_3d()
	var from := (bay["frame"] as Transform3D).origin
	var way: Vector3 = bay["forward"]
	if eye != null:
		from = eye.global_position
		way = -eye.global_transform.basis.z
	var best := {}
	var least := STRIKE_CONE
	for item in _targets:
		var to: Vector3 = ((item as Dictionary)["position"] as Vector3) - from
		if to.length() > ATTACK_REACH:
			continue
		var off := rad_to_deg(way.angle_to(to))
		if off < least:
			least = off
			best = item
	return best


## A strike's targets: the one aimed at, and those with it (a convoy, a
## flight), so that none of it is wasted on a wreck.
func _group_of(target: Dictionary) -> Array:
	var reach := GROUP_GROUND if bool(target["ground"]) else GROUP_AIR
	var list: Array = [target.duplicate()]
	for item in _targets:
		var other: Dictionary = item
		if bool(other["ground"]) == bool(target["ground"]) and int(other["id"]) != int(target["id"]) \
				and (other["position"] as Vector3).distance_to(target["position"]) < reach:
			list.append(other.duplicate())
	return list


## Which of them a drone goes for next: the one with the fewest missiles on
## their way to it, the one aimed at first.
func _next_of(group: Array) -> Dictionary:
	var best := {}
	var least := 1000000
	for item in group:
		var now := _now(item)
		if now.is_empty():
			continue
		var coming := _coming(now)
		if coming < least:
			least = coming
			best = now
	return best


func _coming(target: Dictionary) -> int:
	var count := 0
	for item in _shots:
		var aim: Dictionary = (item as Dictionary)["target"]
		if not aim.is_empty() and not aim.has("missile") and int(aim["id"]) == int(target["id"]) and bool(aim["ground"]) == bool(target["ground"]):
			count += 1
	return count


## Its own target: the nearest that the others are not already on.
func _pick(bay: Dictionary, drone: Dictionary) -> Dictionary:
	var home := (bay["frame"] as Transform3D).origin if bay.has("frame") else Vector3.ZERO
	var here := Origin.to_world(drone["at"])
	var best := {}
	var least := INF
	for item in _targets:
		var target: Dictionary = item
		if bool(target.get("calm", false)):
			continue
		var where: Vector3 = target["position"]
		if where.distance_to(home) > ATTACK_REACH:
			continue
		var score := where.distance_to(here)
		for other in bay["drones"]:
			var aim: Dictionary = (other as Dictionary)["target"]
			if other != drone and not aim.is_empty() and int(aim["id"]) == int(target["id"]):
				score += 2500.0
		score += 4000.0 * _coming(target)
		if score < least:
			least = score
			best = target
	return best


# --- Fighting --------------------------------------------------------------------------

func _fight(bay: Dictionary, drone: Dictionary) -> Array:
	var strike := str(bay["mode"]) == "strike"
	var target := _next_of(bay["strike"]) if strike else _now(drone["target"])
	if target.is_empty():
		if strike:
			bay["mode"] = "form"
			news.emit("Target down" if (bay["strike"] as Array).size() < 2 else "Targets down", "Drones form up")
			return []
		target = _pick(bay, drone)
		drone["target"] = target
		if target.is_empty():
			return []
	elif not strike and _coming(target) > 0 and float(drone["away"]) <= 0.0:
		# Someone's missile is on its way there: look for other work.
		var other := _pick(bay, drone)
		if not other.is_empty() and _coming(other) == 0:
			target = other
			drone["target"] = other
	if strike:
		drone["target"] = target
	var at: Vector3 = drone["at"]
	var velocity: Vector3 = drone["velocity"]
	var forward := velocity.normalized()
	var where := Origin.to_map(target["position"])
	var theirs: Vector3 = target["velocity"]
	var to := where - at
	var distance := maxf(to.length(), 1.0)
	var line := to / distance
	var on_ground := bool(target["ground"])
	var index := _ready_shot(drone)
	var reach := FIRE_GROUND if on_ground else FIRE_AIR
	var enough := 99 if strike else 1
	if index >= 0 and distance < reach and rad_to_deg(forward.angle_to(line)) < FIRE_CONE and _coming(target) < enough \
			and _clock >= float(drone["next_shot"]) and _clear(at, where, on_ground):
		_launch_shot(bay, drone, index, target)
	# Too close, or nothing left to fire: off to one side and round again.
	var close := 500.0 if on_ground else 320.0
	if float(drone["away"]) <= 0.0 and (distance < close or (index < 0 and distance < 1500.0)):
		drone["away"] = 1.6
		var side := forward.cross(Vector3.UP)
		side = side.normalized() if side.length() > 0.1 else Vector3.RIGHT
		drone["away_from"] = (side * (1.0 if int(drone["slot"]) % 2 == 0 else -1.0) + Vector3.UP * (0.5 if on_ground else 0.15) + forward * 0.3).normalized()
	if float(drone["away"]) > 0.0:
		return [(drone["away_from"] as Vector3) * 330.0, 2.5]
	var goal := where + theirs * minf(distance / 700.0, 4.0)
	if on_ground:
		goal += Vector3.UP * clampf(distance * 0.16, 90.0, 450.0)
	else:
		# Spread out, to come at it from different sides.
		var wide := line.cross(Vector3.UP).normalized() * (1.0 if int(drone["slot"]) % 2 == 0 else -1.0)
		goal += wide * minf(distance * 0.18, 500.0) * (0.5 + 0.5 * float(int(drone["slot"]) / 2))
	var pace := 760.0 if distance > 4500.0 else maxf(theirs.length() + 140.0, 360.0)
	return [(goal - at).normalized() * pace, 2.6]


## Whatever their orders, the drones near enough shoot down missiles that are
## after you; in formation, jets hunting you that come close too.
func _guard(bay: Dictionary, drone: Dictionary, near_jets: bool) -> void:
	var index := _ready_shot(drone)
	if index < 0 or _clock < float(drone["next_shot"]):
		return
	var at: Vector3 = drone["at"]
	if fire != null:
		for item in fire.missiles():
			var missile: Dictionary = item
			if bool(missile["done"]) or bool(missile["lost"]):
				continue
			var gap := (missile["at"] as Vector3).distance_to(at)
			if gap > INTERCEPT_REACH or not _wants_shot(missile, int(drone["slot"])):
				continue
			_launch_shot(bay, drone, index, {"missile": missile, "id": -1, "ground": false, "name": "missile"}, 45.0)
			return
	if not near_jets:
		return
	for item in _targets:
		var target: Dictionary = item
		if bool(target["ground"]) or not bool(target["hunting"]) or _coming(target) > 0:
			continue
		if Origin.to_map(target["position"]).distance_to(at) < GUARD_REACH:
			_launch_shot(bay, drone, index, target)
			return


## Whether this drone should shoot at a missile: fewer than INTERCEPTORS are
## on their way to it, and none of them its own.
func _wants_shot(missile: Dictionary, slot: int) -> bool:
	var coming := 0
	for item in _shots:
		var aim: Dictionary = (item as Dictionary)["target"]
		if aim.has("missile") and is_same(aim["missile"], missile):
			if int((item as Dictionary)["slot"]) == slot:
				return false
			coming += 1
	return coming < INTERCEPTORS


func _ready_shot(drone: Dictionary) -> int:
	var shots: Array = drone["shots"]
	for index in shots.size():
		if float(shots[index]) <= 0.0:
			return index
	return -1


func _clear(from: Vector3, to: Vector3, on_ground: bool) -> bool:
	if not on_ground or terrain == null:
		return true
	for share in [0.2, 0.4, 0.6, 0.8]:
		var point := from.lerp(to, share)
		if point.y < _ground(point):
			return false
	return true


# --- Their missiles --------------------------------------------------------------------

func _launch_shot(bay: Dictionary, drone: Dictionary, index: int, target: Dictionary, kick := 0.0) -> void:
	(drone["shots"] as Array)[index] = bay["reload"]
	drone["next_shot"] = _clock + SHOT_GAP
	stats["shots"] = int(stats["shots"]) + 1
	var look: Node3D = drone["look"]
	var hung: Node3D = look.get_node("Missiles").get_child(index)
	var from := hung.global_transform
	hung.visible = false
	var node := _shot_look(true)
	add_child(node)
	node.global_transform = Transform3D(from.basis.orthonormalized(), from.origin)
	var down := -(drone["up"] as Vector3) * 6.0
	if kick > 0.0 and target.has("missile"):
		# Thrown off toward it: it may be behind.
		down += (((target["missile"] as Dictionary)["at"] as Vector3) - (drone["at"] as Vector3)).normalized() * kick
	var aim := target if target.has("missile") else target.duplicate()
	if not aim.has("missile"):
		aim["map"] = Origin.to_map(target["position"])
	_shots.append({"node": node, "at": Origin.to_map(from.origin), "velocity": (drone["velocity"] as Vector3) + down,
			"time": 0.0, "fuel": SHOT["burn"], "slot": drone["slot"], "strike": str(bay["mode"]) == "strike", "target": aim})
	Sound.play_at("fire_whoosh", from.origin, 8.0, 900.0, 1.9)


func _run_shots(delta: float) -> void:
	for index in range(_shots.size() - 1, -1, -1):
		var shot: Dictionary = _shots[index]
		if not _run_shot(shot, delta):
			var node: Node3D = shot["node"]
			if is_instance_valid(node):
				Vfx.release_trail(node.get_node_or_null("Trail"))
				node.queue_free()
			_shots.remove_at(index)


## One tick of one; false when it is done.
func _run_shot(shot: Dictionary, delta: float) -> bool:
	shot["time"] = float(shot["time"]) + delta
	var time: float = shot["time"]
	var at: Vector3 = shot["at"]
	var velocity: Vector3 = shot["velocity"]
	var speed := maxf(velocity.length(), 1.0)
	var forward := velocity / speed
	var aim: Dictionary = shot["target"]
	var where := Vector3.INF
	var theirs := Vector3.ZERO
	var reach := 0.0
	if aim.has("missile"):
		var missile: Dictionary = aim["missile"]
		if not bool(missile["done"]):
			where = missile["at"]
			theirs = missile["velocity"]
			reach = 11.0
	elif not aim.is_empty():
		var now := _now(aim)
		if now.is_empty():
			shot["target"] = _another(shot, aim)
		else:
			where = Origin.to_map(now["position"])
			theirs = now["velocity"]
			reach = float(now["radius"])
	var push := Vector3.DOWN * GRAVITY
	# The motor waits until it has come round: slow, it turns in tens of metres.
	var burning: bool = float(shot["fuel"]) > 0.0 and (where == Vector3.INF or forward.angle_to(where - at) < 0.3)
	if burning:
		shot["fuel"] = float(shot["fuel"]) - delta
		push += forward * float(SHOT["boost"]) * GRAVITY
	push -= forward * float(SHOT["drag"]) * speed * speed * 9.0
	if where != Vector3.INF and time > 0.15:
		var to := where - at
		var passing := theirs - velocity
		var closing := -passing.dot(to.normalized())
		var most := float(SHOT["turn_g"]) * GRAVITY
		var turn: Vector3
		if closing > passing.length() * 0.5 and forward.angle_to(to) < 0.5:
			# On its way in: proportional navigation, which turns it as fast as
			# the line to the target swings, times four.
			shot["closing"] = true
			var swing := to.cross(passing) / maxf(to.length_squared(), 1.0)
			turn = passing.cross(swing) * 4.0
			turn -= forward * turn.dot(forward)
		else:
			# Round toward where the two meet at this speed.
			var meet := to.length() / maxf(speed - theirs.dot(to.normalized()), 120.0)
			var lead := (to + theirs * minf(meet, 2.0)).normalized()
			var across := lead - forward * lead.dot(forward)
			if forward.dot(lead) < 0.0 and across.length() < 0.2:
				across = forward.cross(Vector3.UP)
			turn = across.normalized() * minf(forward.angle_to(lead) * 9.0 * speed, most)
		push += turn.limit_length(most) + Vector3.UP * GRAVITY
	velocity += push * delta
	var next := at + velocity * delta
	shot["at"] = next
	shot["velocity"] = velocity
	var node: Node3D = shot["node"]
	if is_instance_valid(node) and velocity.length() > 1.0:
		var nose := velocity.normalized()
		var side := Vector3.UP.cross(nose)
		side = side.normalized() if side.length() > 0.05 else Vector3.RIGHT
		node.global_transform = Transform3D(Basis(side, nose.cross(side), nose), Origin.to_world(next))
		(node.get_node("Flame") as Node3D).visible = burning
		(node.get_node("Trail") as GPUParticles3D).emitting = burning
	# The fuse: as near as it comes between this tick and the last.
	if where != Vector3.INF:
		var path := (next - at) - theirs * delta
		var share := clampf((where - at).dot(path) / maxf(path.length_squared(), 0.0001), 0.0, 1.0)
		if (at + path * share).distance_to(where) < reach + float(SHOT["fuse"]):
			_burst(shot, where if aim.has("missile") else at.lerp(next, share))
			return false
		if aim.has("missile") and bool(shot.get("closing", false)) and (theirs - velocity).dot(where - next) > 0.0:
			_burst(shot, next)     # an interceptor that has gone by: another can be sent
			return false
	if next.y < _ground(next) or time > float(SHOT["life"]):
		_burst(shot, next)
		return false
	return true


## Its target is down: another close to where it is heading, or beside the
## one that is gone.
func _another(shot: Dictionary, was: Dictionary) -> Dictionary:
	var at := Origin.to_world(shot["at"])
	var forward := (shot["velocity"] as Vector3).normalized()
	var best := {}
	var least := 2500.0
	for item in _targets:
		var target: Dictionary = item
		var beside := bool(target["ground"]) == bool(was["ground"]) \
				and Origin.to_map(target["position"]).distance_to(was["map"]) < (GROUP_GROUND if bool(was["ground"]) else GROUP_AIR)
		if bool(target.get("calm", false)) and not (beside and bool(shot["strike"])):
			continue
		var to: Vector3 = (target["position"] as Vector3) - at
		var score := to.length() + 800.0 * _coming(target)
		if score < least and rad_to_deg(forward.angle_to(to)) < 70.0:
			least = score
			best = target.duplicate()
			best["map"] = Origin.to_map(target["position"])
	return best


func _burst(shot: Dictionary, where: Vector3) -> void:
	var world := Origin.to_world(where)
	var aim: Dictionary = shot["target"]
	if aim.has("missile"):
		var missile: Dictionary = aim["missile"]
		if not bool(missile["done"]) and (missile["at"] as Vector3).distance_to(where) < 30.0:
			fire.shoot_down(missile)
			stats["intercepted"] = int(stats["intercepted"]) + 1
		return
	var radius: float = SHOT["blast"]
	var was := not aim.is_empty() and not _now(aim).is_empty()
	Vfx.explosion(self, world, radius)
	Sound.play_at("explosion", world, 2.0, 1800.0, 1.1)
	if combat != null:
		Wanted.by_player += 1
		for structure in combat.structures:
			if structure != self:
				structure.blast(world, radius, BLAST_HP_PER_METRE * radius)
		Wanted.by_player -= 1
	if was:
		stats["hits"] = int(stats["hits"]) + 1
		if (ground.ground_target(int(aim["id"])) if bool(aim["ground"]) else jets.air_target(int(aim["id"]))).is_empty():
			stats["kills"] = int(stats["kills"]) + 1


# --- Being shot at ---------------------------------------------------------------------

## For an enemy jet: a drone close enough, and on it, to fight instead of
## you, as enemy_fire.gd's target() gives you; or {}.
func aim_for(at: Vector3, id: int) -> Dictionary:
	var best := {}
	var least := 1400.0
	for bay in _bays:
		for item in (bay as Dictionary)["drones"]:
			var drone: Dictionary = item
			if str(drone["state"]) != "out":
				continue
			var aim: Dictionary = drone["target"]
			if aim.is_empty() or int(aim["id"]) != id:
				continue
			var gap := (drone["at"] as Vector3).distance_to(at)
			if gap < least:
				least = gap
				best = {"kind": "drone", "position": Origin.to_world(drone["at"]), "velocity": drone["velocity"],
						"airborne": true, "radius": 1.5, "drone": true}
	return best


func _drone_of(collider: Object) -> Dictionary:
	for bay in _bays:
		for item in (bay as Dictionary)["drones"]:
			if (item as Dictionary)["body"] == collider and collider != null:
				return item
	return {}


## combat.gd: your own guns. They do your drones no harm.
func damage_piece(_collider: Object, _shape: int, _amount: float) -> Array:
	return []


## combat.gd, the world put back as it was: nothing of theirs is left flying.
func reset_damage() -> void:
	for item in _shots:
		if is_instance_valid((item as Dictionary)["node"]):
			((item as Dictionary)["node"] as Node).queue_free()
	_shots.clear()


func blast(centre: Vector3, radius: float, peak: float) -> Array:
	if Wanted.by_player > 0:
		return []
	for bay in _bays:
		for item in (bay as Dictionary)["drones"]:
			var drone: Dictionary = item
			if str(drone["state"]) != "out":
				continue
			var gap := Origin.to_world(drone["at"]).distance_to(centre)
			if gap < radius:
				_hurt(drone, peak * (1.0 - gap / radius))
	return []


## enemy_fire.gd: an enemy's round.
func enemy_round(collider: Object, amount: float) -> void:
	var drone := _drone_of(collider)
	if not drone.is_empty():
		_hurt(drone, amount)


func _hurt(drone: Dictionary, amount: float) -> void:
	if str(drone["state"]) != "out":
		return
	drone["health"] = float(drone["health"]) - amount
	if float(drone["health"]) <= 0.0:
		_shoot_down(drone)
	elif float(drone["health"]) < HEALTH * 0.5 and drone["smoke"] == null:
		var smoke := Vfx.make_smoke(0.7)
		(drone["body"] as Node3D).add_child(smoke)
		drone["smoke"] = smoke


func _shoot_down(drone: Dictionary) -> void:
	var world := Origin.to_world(drone["at"])
	Vfx.fireball(self, world, 4.0, 4.0, 1500.0)
	_free_drone(drone)
	drone["state"] = "lost"
	drone["smoke"] = null
	drone["target"] = {}
	drone["near"] = false
	stats["lost"] = int(stats["lost"]) + 1
	for bay in _bays:
		if ((bay as Dictionary)["drones"] as Array).has(drone):
			drone["service"] = bay["rebuild"]
	news.emit("Drone lost", "")
