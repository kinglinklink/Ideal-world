extends RefCounted
## A build's sensors and defences: the omnidirectional radar, countermeasure
## dispensers (flares or chaff), ECM pods, stealth systems and HUD
## indicators. logic.gd hands it these parts as the build spawns and runs it
## every tick after its gates, so what the gates work out this tick is what
## these parts act on.
##
## Radar: looks every way within its range for air targets (enemy jets,
## blimps) and every vehicle at the ground target sites, a few times a
## second. Its contacts are red dots on the minimap while you sit in the
## build, and the build's seekers can lock a radar contact anywhere within
## their range when nothing is in their own sight (logic.gd, radar_cue).
## Dispenser: a press of Fire lets go a salvo of flares or chaff from its
## face (-Y), out of a limited load. ECM pod: a press of Jam jams enemy
## radars for its burst, then it must cool down. Stealth system: while on,
## enemy radars see the build only out to a share of their range.
## enemy_fire.gd reads all three.

const Origin = preload("res://scripts/origin.gd")
const Vfx = preload("res://scripts/vfx.gd")

const TYPES := ["radar", "countermeasures", "ecm_pod", "stealth_system", "drone_bay", "hud_indicator"]
const RADAR_LOOK := 0.2      # s between radar sweeps
const EJECT_SPEED := 30.0    # m/s a decoy leaves the dispenser
const SMOKE_SIZE := 14.0     # m: a smoke shell's puffs, to start with (they grow)

var logic: Node = null       # logic.gd
var spawner: Node3D = null

var _radars: Array = []      # {"uid", "range", "out", "contacts", "timer"}
var _dispensers: Array = []  # {"uid", "kind", "salvo", "gap", "out", "was_on", "queued", "wait"}
var _ecms: Array = []        # {"uid", "burst", "cooldown", "out", "was_on", "left", "cool"}
var _stealth: Array = []     # {"uid", "share", "out"}
var _indicators: Array = []  # {"uid", "label", "color", "show_value"}
var _clock := 0.0
var _drones: Node = null     # drones.gd, once a drone bay is in the build


func _init(the_logic: Node, the_spawner: Node3D) -> void:
	logic = the_logic
	spawner = the_spawner


static func handles(type: String) -> bool:
	return TYPES.has(type)


## Takes a part on; logic.gd keeps the outputs dictionary it returns, to
## zero it if the part is destroyed.
func add(uid: int, type: String, props: Dictionary) -> Dictionary:
	var out := {}
	match type:
		"radar":
			out = {"contacts": 0.0, "air": 0.0, "ground": 0.0, "nearest": 0.0}
			_radars.append({"uid": uid, "range": float(props.get("range", 6000.0)), "out": out, "contacts": [],
					"timer": 0.0})
		"countermeasures":
			out = {"left": float(props.get("load", 60.0)), "firing": 0.0}
			var kind_name := str(props.get("kind", "Flares"))
			_dispensers.append({"uid": uid, "kind": "chaff" if kind_name == "Chaff" else ("smoke" if kind_name == "Smoke" else "flare"),
					"salvo": maxi(int(props.get("salvo", 4.0)), 1), "gap": maxf(float(props.get("gap", 0.12)), 0.0),
					"out": out, "was_on": false, "queued": 0, "wait": 0.0})
		"ecm_pod":
			out = {"jamming": 0.0, "ready": 1.0}
			_ecms.append({"uid": uid, "burst": maxf(float(props.get("burst", 8.0)), 0.1),
					"cooldown": maxf(float(props.get("cooldown", 20.0)), 0.0), "out": out, "was_on": false,
					"left": 0.0, "cool": 0.0})
		"stealth_system":
			out = {"active": 0.0}
			_stealth.append({"uid": uid, "share": clampf(float(props.get("share", 0.35)), 0.05, 1.0), "out": out})
		"drone_bay":
			# The bay and its drones are flown by drones.gd.
			_drones = spawner.get_tree().get_first_node_in_group("drones")
			out = {"stored": 0.0, "out": 0.0, "ready": 0.0, "open": 0.0, "mode": 0.0}
			if _drones != null:
				out = _drones.add_bay(uid, spawner, props)
		"hud_indicator":
			var tint: Variant = props.get("color", Color(0.55, 1.0, 0.6))
			if tint is String:
				tint = Color.html(tint) if Color.html_is_valid(tint) else Color(0.55, 1.0, 0.6)
			_indicators.append({"uid": uid, "label": str(props.get("label", "MODE")),
					"color": tint, "show_value": bool(props.get("show_value", false))})
	spawner.set_outputs(uid, out)
	return out


func clear() -> void:
	if _drones != null and is_instance_valid(_drones):
		_drones.remove_bays(spawner)
	_drones = null
	_radars.clear()
	_dispensers.clear()
	_ecms.clear()
	_stealth.clear()
	_indicators.clear()


func is_empty() -> bool:
	return _radars.is_empty() and _dispensers.is_empty() and _ecms.is_empty() and _stealth.is_empty() \
			and _indicators.is_empty() and _drones == null


func _alive(uid: int) -> bool:
	return not spawner.record_of(uid).is_empty()


func _input(uid: int, port: String, unlinked: float) -> float:
	return spawner.input_value(spawner.record_of(uid).get("links", {}), port, unlinked)


func run(delta: float) -> void:
	_clock += delta
	_run_radars(delta)
	_run_dispensers(delta)
	_run_ecms(delta)
	for item in _stealth:
		var system: Dictionary = item
		var on := _alive(int(system["uid"])) and _input(int(system["uid"]), "on", 1.0) != 0.0
		(system["out"] as Dictionary)["active"] = 1.0 if on else 0.0


# --- Radar --------------------------------------------------------------------------------

func _run_radars(delta: float) -> void:
	for item in _radars:
		var radar: Dictionary = item
		var uid: int = radar["uid"]
		var out: Dictionary = radar["out"]
		radar["timer"] = float(radar["timer"]) - delta
		if float(radar["timer"]) > 0.0:
			continue
		radar["timer"] = RADAR_LOOK
		var contacts: Array = []
		var frame: Array = spawner.part_frame(uid) if _alive(uid) else []
		if frame.is_empty() or _input(uid, "on", 1.0) == 0.0:
			radar["contacts"] = contacts
			for key in out:
				out[key] = 0.0
			continue
		var from: Vector3 = (frame[0] as Transform3D).origin
		var reach: float = radar["range"]
		var nearest := INF
		var air := 0
		for ground in [false, true]:
			for target_item in logic._targets(ground):
				var target: Dictionary = target_item
				var distance := from.distance_to(target["position"] as Vector3)
				if distance > reach:
					continue
				contacts.append({"id": int(target["id"]), "ground": ground, "position": target["position"],
						"name": target.get("name", ""), "distance": distance})
				nearest = minf(nearest, distance)
				if not ground:
					air += 1
		radar["contacts"] = contacts
		out["contacts"] = float(contacts.size())
		out["air"] = float(air)
		out["ground"] = float(contacts.size() - air)
		out["nearest"] = nearest if nearest < INF else 0.0


## Every contact of every working radar on the build: {"id", "ground",
## "position" (world, at the last sweep), "name", "distance"}.
func contacts() -> Array:
	var list: Array = []
	var seen := {}
	for item in _radars:
		for contact in (item as Dictionary)["contacts"]:
			var key := "%s%d" % ["g" if bool(contact["ground"]) else "a", int(contact["id"])]
			if not seen.has(key):
				seen[key] = true
				list.append(contact)
	return list


## The farthest a working radar on the build sees, 0 with none.
func radar_range() -> float:
	var best := 0.0
	for item in _radars:
		var radar: Dictionary = item
		if _alive(int(radar["uid"])) and _input(int(radar["uid"]), "on", 1.0) != 0.0:
			best = maxf(best, float(radar["range"]))
	return best


## The ids of the radar's contacts of one kind (air or ground) within
## `reach` of `from`, nearest first: what a seeker with nothing in its own
## sight may be cued onto.
func radar_cue(ground: bool, from: Vector3, reach: float) -> Array:
	var list: Array = []
	for contact in contacts():
		if bool(contact["ground"]) != ground:
			continue
		var distance := from.distance_to(contact["position"] as Vector3)
		if distance <= reach:
			list.append([distance, int(contact["id"])])
	list.sort()
	var ids: Array = []
	for item in list:
		ids.append(item[1])
	return ids


# --- Countermeasures ----------------------------------------------------------------------

func _run_dispensers(delta: float) -> void:
	var fire: Node = logic.get_tree().get_first_node_in_group("enemy_fire") if logic.is_inside_tree() else null
	for item in _dispensers:
		var dispenser: Dictionary = item
		var uid: int = dispenser["uid"]
		var out: Dictionary = dispenser["out"]
		if not _alive(uid):
			continue
		var on := _input(uid, "fire", 0.0) != 0.0
		if on and not bool(dispenser["was_on"]) and int(dispenser["queued"]) == 0 and float(out["left"]) >= 1.0:
			dispenser["queued"] = int(dispenser["salvo"])
			dispenser["wait"] = 0.0
		dispenser["was_on"] = on
		out["firing"] = 0.0
		if int(dispenser["queued"]) <= 0:
			continue
		dispenser["wait"] = float(dispenser["wait"]) - delta
		if float(dispenser["wait"]) > 0.0:
			continue
		if float(out["left"]) < 1.0:
			dispenser["queued"] = 0
			continue
		dispenser["queued"] = int(dispenser["queued"]) - 1
		dispenser["wait"] = float(dispenser["gap"])
		out["left"] = float(out["left"]) - 1.0
		out["firing"] = 1.0
		var frame: Array = spawner.part_frame(uid)
		if frame.is_empty() or fire == null:
			continue
		var place: Transform3D = frame[0]
		var body: RigidBody3D = frame[1]
		var out_dir := -place.basis.y.normalized()
		var side := place.basis.x.normalized() * randf_range(-0.35, 0.35)
		var velocity: Vector3 = logic._velocity_at(body, place.origin) + (out_dir + side).normalized() * EJECT_SPEED
		if str(dispenser["kind"]) == "smoke":
			# A smoke shell: a flare and a chaff cloud in one, in a thick
			# cloud of smoke that hides the build.
			fire.drop_decoy("flare", place.origin + out_dir * 1.5, velocity)
			fire.drop_decoy("chaff", place.origin + out_dir * 1.5, velocity * 0.5)
			Vfx.smoke_screen(spawner, place.origin + out_dir * 6.0, SMOKE_SIZE)
		else:
			fire.drop_decoy(str(dispenser["kind"]), place.origin + out_dir * 1.5, velocity)


## Flares and chaff left on the build: [flares, chaff].
func decoys_left() -> Array:
	var flares := 0
	var chaff := 0
	for item in _dispensers:
		var dispenser: Dictionary = item
		if not _alive(int(dispenser["uid"])):
			continue
		if str(dispenser["kind"]) == "flare" or str(dispenser["kind"]) == "smoke":
			flares += int((dispenser["out"] as Dictionary)["left"])
		else:
			chaff += int((dispenser["out"] as Dictionary)["left"])
	return [flares, chaff]


func has_dispensers() -> bool:
	return not _dispensers.is_empty()


# --- ECM and stealth -----------------------------------------------------------------------

func _run_ecms(delta: float) -> void:
	for item in _ecms:
		var pod: Dictionary = item
		var uid: int = pod["uid"]
		var out: Dictionary = pod["out"]
		if not _alive(uid):
			out["jamming"] = 0.0
			out["ready"] = 0.0
			continue
		var on := _input(uid, "jam", 0.0) != 0.0
		if float(pod["left"]) > 0.0:
			pod["left"] = maxf(float(pod["left"]) - delta, 0.0)
			if float(pod["left"]) == 0.0:
				pod["cool"] = float(pod["cooldown"])
		elif float(pod["cool"]) > 0.0:
			pod["cool"] = maxf(float(pod["cool"]) - delta, 0.0)
		elif on and not bool(pod["was_on"]):
			pod["left"] = float(pod["burst"])
		pod["was_on"] = on
		out["jamming"] = 1.0 if float(pod["left"]) > 0.0 else 0.0
		out["ready"] = 1.0 if float(pod["left"]) == 0.0 and float(pod["cool"]) == 0.0 else 0.0


## Whether the build is jamming now.
func jamming() -> bool:
	for item in _ecms:
		if float((item as Dictionary)["left"]) > 0.0 and _alive(int(item["uid"])):
			return true
	return false


## The ECM state for the HUD: {} with no pod, else {"jamming", "left", "cool"}.
func ecm_state() -> Dictionary:
	var best := {}
	for item in _ecms:
		var pod: Dictionary = item
		if not _alive(int(pod["uid"])):
			continue
		var state := {"jamming": float(pod["left"]) > 0.0, "left": float(pod["left"]), "cool": float(pod["cool"])}
		if best.is_empty() or bool(state["jamming"]) or float(state["cool"]) < float(best["cool"]):
			best = state
	return best


## How far enemy radars see the build, as a share of their range.
func stealth_share() -> float:
	var share := 1.0
	for item in _stealth:
		var system: Dictionary = item
		if float((system["out"] as Dictionary)["active"]) != 0.0:
			share = minf(share, float(system["share"]))
	return share


func has_stealth() -> bool:
	for item in _stealth:
		if _alive(int((item as Dictionary)["uid"])):
			return true
	return false


# --- What the HUD shows --------------------------------------------------------------------

## The lit HUD indicators: [[text, colour]].
func indicators() -> Array:
	var list: Array = []
	for item in _indicators:
		var light: Dictionary = item
		var uid: int = light["uid"]
		if not _alive(uid) or _input(uid, "on", 1.0) == 0.0:
			continue
		var text: String = light["label"]
		if bool(light["show_value"]):
			text += " %d" % int(round(_input(uid, "value", 0.0)))
		list.append([text, light["color"]])
	return list


## Everything the defence panel draws, or {} with nothing to show.
func view() -> Dictionary:
	if is_empty():
		return {}
	var panel := {"indicators": indicators(), "radar": radar_range(), "contacts": contacts().size(),
			"ecm": ecm_state(), "stealth": has_stealth(), "stealth_on": stealth_share() < 1.0,
			"stealth_share": stealth_share(), "dispensers": has_dispensers()}
	var left := decoys_left()
	panel["flares"] = left[0]
	panel["chaff"] = left[1]
	return panel
