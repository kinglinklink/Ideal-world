extends Node
## The wanted system: one place that decides who is after you, and why.
##
## The world is peaceful until you give it a reason. Everything that can
## fight (the ground sites' vehicles, the enemy jets, the navy on the lake,
## the police in the towns and the soldiers at the military base) asks here,
## every tick, how it should behave toward you (stance()), and its own script
## does the driving, flying and shooting.
##
## Crimes add heat (OFFENCES), and heat sets the wanted level, 0 to 5
## (LEVEL_HEAT). Each crime also opens a domain: ground (military vehicles
## and soldiers), ground_air (the same, attacked from the air), air (enemy
## aircraft), naval (warships), civil (cars, boats, buildings), police (the
## police themselves), restricted (the military base) or airspace (the
## base's protected airspace). RESPONSE says, for each domain, the lowest
## level at which each class of unit joins in, so a fight on the ground
## brings the ground forces first and the jets only at level 3, and a car
## crash in town brings the police and not the army. A unit only joins in
## if it is near enough (REACH, by level, times CLASS_REACH): at level 1
## only units close to the crime come; at level 5, everything.
##
## Seeing you is a separate thing from being after you. Each unit looks for
## you every LOOK_TIME with its own sensors (SENSORS: aircraft see farthest,
## radars next, eyes on the ground least, and hills block the view).
## Being seen never raises the level by itself. While anyone after you sees
## you, they all share where you are (within SHARE of it, by radio); once
## nobody does, they only know the last place you were seen, and search
## round it. Stay out of sight for ESCAPE_TIME (longer at higher levels)
## and the level drops by one, and so on down to 0.
##
## Restricted zones (military_base.gd adds them): crossing the base's
## perimeter fence (or flying over it below OVERFLIGHT_HEIGHT) sets the level
## to at least 3 straight away; entering its protected airspace sets it to at
## least AIRSPACE_LEVEL. Each zone raises the level once: coming back while
## you are still wanted only shows the warning, and it counts again after the
## level has dropped to 0. While you are inside the fence, the level does not
## go down.
##
## Units that are after you get reinforcements (dispatch): the managers
## (ground_targets.gd for tanks, police cars and warships, enemy_jets.gd for
## jets) bring more of their
## kind from the base or from out of sight, up to RESPONDERS at each level.

const Origin = preload("res://scripts/origin.gd")
const Sound = preload("res://scripts/sound.gd")
const Units = preload("res://scripts/units.gd")

static var enabled := true
## Above 0 while the player's own weapons or crashes do damage (combat.gd
## and traffic.gd set it round their calls), so storms, volcanoes and the
## enemy's own fire are not crimes.
static var by_player := 0

# --- Tuning: change these to rebalance -------------------------------------------------

## Heat needed for each wanted level (index = level).
const LEVEL_HEAT := [0.0, 1.0, 5.0, 12.0, 24.0, 42.0]
## Crimes: [heat, domain, cooldown s]. A crime against the same thing is not
## counted again within its cooldown (so a burst of fire is one attack).
## Inside the base's fence crimes count INSIDE_BASE times over.
const OFFENCES := {
	"hit_car": [1.5, "civil", 6.0],             # ramming a civilian car
	"wreck_car": [3.5, "civil", 0.0],           # destroying one
	"damage_boat": [1.2, "civil", 5.0],
	"sink_boat": [4.0, "civil", 0.0],
	"damage_building": [1.0, "civil", 5.0],     # shooting or blasting a building
	"destroy_building": [3.5, "civil", 0.0],
	"attack_police": [3.0, "police", 4.0],
	"destroy_police": [6.0, "police", 0.0],
	"attack_ground": [2.0, "ground", 4.0],      # a military vehicle or soldier
	"destroy_ground": [4.5, "ground", 0.0],
	"attack_aircraft": [2.5, "air", 4.0],
	"destroy_aircraft": [6.0, "air", 0.0],
	"attack_ship": [2.5, "naval", 4.0],
	"sink_ship": [7.0, "naval", 0.0],
	"attack_base": [3.0, "restricted", 3.0],    # the base's buildings, fence, parked jets
	"destroy_base": [7.0, "restricted", 0.0],
	"attack_blimp": [1.5, "air", 5.0],          # shooting a civilian blimp
	"destroy_blimp": [5.0, "air", 0.0, 2],      # bringing one down: wanted level 2 at least
}
## A crime committed while flying (in anything airborne) puts the level at
## least to this, whatever the crime.
const AIR_CRIME_LEVEL := 2
const INSIDE_BASE := 1.5
## For each domain, the lowest level at which each class of unit joins in.
## Classes: ground (tanks, armoured carriers), guard (soldiers, watchtowers),
## aa (SAM launchers), air (jets), naval (warships), police.
const RESPONSE := {
	"ground": {"ground": 1, "guard": 1, "aa": 3, "air": 3, "naval": 4},
	"ground_air": {"ground": 1, "guard": 1, "aa": 1, "air": 2, "naval": 4},
	"air": {"air": 1, "naval": 3, "aa": 4, "ground": 4, "guard": 4},
	"naval": {"naval": 1, "air": 3, "aa": 4, "ground": 5, "guard": 5},
	"civil": {"police": 1, "naval": 3, "ground": 4, "guard": 4, "air": 5, "aa": 5},
	"police": {"police": 1, "naval": 3, "ground": 4, "guard": 4, "air": 5, "aa": 5},
	"restricted": {"guard": 1, "ground": 1, "aa": 1, "air": 3, "naval": 3, "police": 4},
	"airspace": {"aa": 1, "air": 1, "guard": 2, "ground": 3, "naval": 3},
}
## How far from the crime (or from where you were last seen) units join in,
## by level, m. CLASS_REACH stretches it for units that cover more ground.
const REACH := [0.0, 1500.0, 3500.0, 7000.0, 15000.0, 1.0e9]
const CLASS_REACH := {"ground": 1.0, "guard": 1.0, "aa": 1.5, "air": 3.0, "naval": 1.5, "police": 1.2}
## Sensors: m at which each class sees you flying (air), in a vehicle on the
## ground or water (surface), and on foot. Radars are cut by stealth and
## jamming; eyes are not. Hills block both.
const SENSORS := {
	"ground": {"air": 3000.0, "surface": 1500.0, "foot": 500.0, "radar": false},
	"guard": {"air": 2500.0, "surface": 900.0, "foot": 350.0, "radar": false},
	"tower": {"air": 4000.0, "surface": 1800.0, "foot": 700.0, "radar": false},
	"aa": {"air": 7000.0, "surface": 2500.0, "foot": 300.0, "radar": true},
	"air": {"air": 13000.0, "surface": 6000.0, "foot": 1200.0, "radar": true},
	"naval": {"air": 8000.0, "surface": 5000.0, "foot": 600.0, "radar": true},
	"patrol": {"air": 4000.0, "surface": 3000.0, "foot": 500.0, "radar": true},
	"police": {"air": 1500.0, "surface": 600.0, "foot": 300.0, "radar": false},
	"heli": {"air": 4000.0, "surface": 2500.0, "foot": 1500.0, "radar": false},
}
## Cover: buildings block a look (a ray against the world), and so does
## thick forest the line runs through low: COVER_DENSE trees or more in a
## 128 m square counts as thick, and COVER_LENGTH m of it under the crowns
## (COVER_CANOPY m over the ground) hides you. Under the very thickest
## (COVER_OVERHEAD trees a square) you are hidden from above too.
const COVER_DENSE := 24
const COVER_OVERHEAD := 45
const COVER_CANOPY := 14.0
const COVER_LENGTH := 48.0
const COVER_STEP := 16.0
const COVER_REACH := 480.0
const JAM_SHARE := 0.7          # radars see a jamming target out to this share
const LOOK_TIME := 0.5          # s between one unit's looks
const SEEN_FOR := 1.2           # s a look stays good for
## By radio, units after you within this of where you were seen know it, m.
const SHARE := {"ground": 9000.0, "guard": 3000.0, "aa": 12000.0, "air": 30000.0, "naval": 12000.0, "police": 5000.0}
## Seconds out of sight before the level drops by one, by level.
const ESCAPE_TIME := [0.0, 12.0, 20.0, 32.0, 45.0, 60.0]
## Searching: units spread out from your last-known spot, wider the longer
## you are gone: SEARCH_START m, growing SEARCH_GROW m a second, up to SEARCH_MAX.
const SEARCH_START := 80.0
const SEARCH_GROW := 15.0
const SEARCH_MAX := 1500.0
## A unit you attacked is after you whatever its reach, for this long.
const VICTIM_TIME := 90.0
## Restricted zones.
const BASE_LEVEL := 3
const AIRSPACE_LEVEL := 2
const OVERFLIGHT_HEIGHT := 600.0    # m over the ground: lower over the fenced area counts as inside it
## Reinforcements: most units of a class sent after you at each level (on
## top of those already near), and seconds between dispatches.
const RESPONDERS := {
	"police": [0, 2, 3, 5, 6, 8],
	"ground": [0, 0, 2, 4, 6, 8],
	"air": [0, 0, 1, 2, 3, 4],
	"naval": [0, 0, 1, 2, 3, 4],
}
const DISPATCH_GAP := [0.0, 30.0, 25.0, 20.0, 15.0, 10.0]
const DISPATCH_FIRST := 4.0     # s after the level rises before the first dispatch

# --- State -----------------------------------------------------------------------------

var fire: Node = null            # enemy_fire.gd: target() and clear_line()
var terrain: Node = null
var managers: Array = []         # nodes with wanted_units() and maybe dispatch()
var base: Node = null            # military_base.gd, once it is there
var forest: Node = null          # forest.gd: trees_in_tile(), for cover
var cover := true                # buildings and thick forest block looks

signal level_changed(level: int, old_level: int, why: String)
signal notice(text: String, subtitle: String, color: Color)

var level := 0
var heat := 0.0
var domains: Dictionary = {}     # domain -> clock of the latest crime in it
var incidents: Array = []        # {"at" (map), "domain", "clock"}
var last_known := Vector3.ZERO   # map: where you were last seen (or caught at a crime)
var known := false
var last_seen := -1.0e9          # clock: when anyone after you last saw you
var escape := 0.0                # s out of sight, toward ESCAPE_TIME[level]
var searching := false
var inside: Dictionary = {}      # zone name -> true while you are in it
var log_events := false          # print what happens (tests)
var history: Array = []          # [clock, text] (tests)

var _clock := 0.0
var _zones: Array = []           # see add_zone
var _seen: Dictionary = {}       # unit key -> clock it last saw you
var _victims: Dictionary = {}    # unit key -> clock it was attacked
var _enlisted: Dictionary = {}   # unit key -> true: sent after you (reinforcements), whatever its reach
var _cooldowns: Dictionary = {}  # "offence:thing" -> clock it may count again
var _looks: Dictionary = {}      # unit key -> clock of its next look
var _units: Array = []           # this tick's units, from the managers
var _zones_raised: Dictionary = {}   # zone name -> true once it has raised the level (until level 0)
var _unit_timer := 0.0
var _dispatch_timer := 0.0
var _zone_timer := 0.0
var _mode := "none"
var _aim: Dictionary = {}


func setup() -> void:
	add_to_group("wanted")


# --- What units ask ----------------------------------------------------------------------

## How unit `key` (class `cls`, at map point `at`) should behave toward you:
## {"hostile": may it attack you, "see": does it see you now, "go": map point
## to head for (you, or where to search) or null, "state": patrol, observe,
## alerted, investigate, search, pursue or attack}.
func stance(key: String, cls: String, at: Vector3) -> Dictionary:
	var sees := float(_seen.get(key, -1.0e9)) > _clock - SEEN_FOR
	var result := {"hostile": false, "see": sees, "go": null, "state": "observe" if sees else "patrol"}
	if not enabled or level <= 0:
		if sees:
			result["go"] = _you_map()
		return result
	if not responds(key, cls, at):
		return result
	result["hostile"] = true
	if sees:
		result["state"] = "attack"
		result["go"] = _you_map()
		return result
	# Not in sight: where it was last seen, if the word has reached this unit.
	var share: float = SHARE.get(cls, 5000.0)
	if contact():
		# Someone sees you: by radio, units in reach know where you are now.
		var now := _you_map()
		if at.distance_to(now) < share:
			result["state"] = "pursue"
			result["go"] = now
			return result
	if known and at.distance_to(last_known) < share:
		var gone := _clock - last_seen
		var spread := minf(SEARCH_START + SEARCH_GROW * maxf(gone, 0.0), SEARCH_MAX)
		if gone < 3.0:
			result["state"] = "investigate"
			result["go"] = last_known
		else:
			result["state"] = "search"
			result["go"] = last_known + _search_offset(key, spread)
		return result
	result["state"] = "alerted"
	return result


## Whether a unit of class `cls` at `at` (map) is after you at this level.
func responds(key: String, cls: String, at: Vector3) -> bool:
	if level <= 0:
		return false
	if float(_victims.get(key, -1.0e9)) > _clock - VICTIM_TIME or _enlisted.has(key):
		return true
	var reach: float = REACH[level] * float(CLASS_REACH.get(cls, 1.0))
	for domain in domains:
		var table: Dictionary = RESPONSE.get(domain, {})
		if level < int(table.get(cls, 99)):
			continue
		if known and _flat(at).distance_to(_flat(last_known)) < reach:
			return true
		for item in incidents:
			if str(item["domain"]) == domain and _flat(at).distance_to(_flat(item["at"])) < reach:
				return true
	return false


## True while anyone after you can see you.
func contact() -> bool:
	return last_seen > _clock - SEEN_FOR


## Whether `cls` units are wanted at this level at all (for dispatches).
func class_active(cls: String) -> bool:
	for domain in domains:
		if level >= int((RESPONSE.get(domain, {}) as Dictionary).get(cls, 99)):
			return true
	return false


## How many more units of `cls` to send now (reinforcements), 0 if none.
func wanted_responders(cls: String) -> int:
	if level <= 0 or not class_active(cls) or not RESPONDERS.has(cls):
		return 0
	return int(RESPONDERS[cls][level])


## Where reinforcements should head: where you are if anyone sees you, else
## your last-known spot.
func focus() -> Vector3:
	return _you_map() if contact() else last_known


# --- Crimes ----------------------------------------------------------------------------

## You did something: `offence` (OFFENCES) to `thing` (a unique name, for
## the cooldown and for who was attacked) at `where` (world). `victim` is the
## unit key of the thing attacked, if it is a unit. `base` marks the base's
## own things.
func report(offence: String, thing: String, where: Vector3, victim := "", at_base := false) -> void:
	if not enabled or not OFFENCES.has(offence):
		return
	var spec: Array = OFFENCES[offence]
	var cool_key := "%s:%s" % [offence, thing]
	if float(_cooldowns.get(cool_key, -1.0e9)) > _clock:
		if victim != "":
			_victims[victim] = _clock
		return
	_cooldowns[cool_key] = _clock + float(spec[2])
	var domain := str(spec[1])
	_update_mode()
	if domain == "ground" and _mode == "air":
		domain = "ground_air"
	if at_base and domain in ["ground", "ground_air", "air", "naval"]:
		domains["restricted"] = _clock
	var amount := float(spec[0]) * (INSIDE_BASE if (at_base or inside.has("fence")) else 1.0)
	var map_at := Origin.to_map(where)
	domains[domain] = _clock
	incidents.append({"at": map_at, "domain": domain, "clock": _clock})
	if incidents.size() > 24:
		incidents.pop_front()
	if victim != "":
		_victims[victim] = _clock
		# What you attacked saw where it came from.
		_seen[victim] = _clock
		last_seen = _clock
	# A crime gives away where you are.
	_reveal()
	# Some crimes, and any crime in the air, put the level at least to a floor.
	var floor_level := int(spec[3]) if spec.size() > 3 else 0
	if _mode == "air":
		floor_level = maxi(floor_level, AIR_CRIME_LEVEL)
	if heat + amount < float(LEVEL_HEAT[floor_level]):
		amount = float(LEVEL_HEAT[floor_level]) - heat + 0.01
	_add_heat(amount, offence)


## Puts the level at least to `to`, opening `domain` at `where` (map).
func raise_to(to: int, domain: String, where: Vector3, why: String) -> void:
	if not enabled:
		return
	domains[domain] = _clock
	incidents.append({"at": where, "domain": domain, "clock": _clock})
	_reveal()
	if heat < float(LEVEL_HEAT[to]):
		_add_heat(float(LEVEL_HEAT[to]) - heat + 0.01, why)
	else:
		_add_heat(0.0, why)


func _add_heat(amount: float, why: String) -> void:
	heat += amount
	escape = 0.0
	var new_level := level
	for index in range(LEVEL_HEAT.size() - 1, -1, -1):
		if heat >= float(LEVEL_HEAT[index]):
			new_level = maxi(level, index)
			break
	_log("crime %s +%.1f heat %.1f level %d" % [why, amount, heat, new_level])
	if new_level != level:
		_set_level(new_level, why)


func _set_level(new_level: int, why: String) -> void:
	var old := level
	level = clampi(new_level, 0, 5)
	if level > old:
		_dispatch_timer = DISPATCH_FIRST
	if level == 0:
		_calm_down()
	_log("LEVEL %d -> %d (%s)" % [old, level, why])
	level_changed.emit(level, old, why)
	if level > old:
		notice.emit("WANTED LEVEL %d" % level, _describe(why), Color(1.0, 0.35, 0.25))
	elif level > 0:
		notice.emit("Wanted level %d" % level, "Stay out of sight to lose them", Color(1.0, 0.8, 0.35))
	else:
		notice.emit("You lost them", "Wanted level cleared", Color(0.5, 1.0, 0.55))


static func _describe(why: String) -> String:
	match why:
		"hit_car": return "You hit a car"
		"wreck_car": return "You wrecked a car"
		"damage_boat", "sink_boat": return "You attacked a boat"
		"damage_building", "destroy_building": return "Property damage"
		"attack_police", "destroy_police": return "You attacked the police"
		"attack_ground", "destroy_ground": return "You attacked the military"
		"attack_aircraft", "destroy_aircraft": return "You attacked an aircraft"
		"attack_ship", "sink_ship": return "You attacked a warship"
		"attack_base", "destroy_base": return "You attacked the military base"
		"attack_blimp": return "You attacked a blimp"
		"destroy_blimp": return "You shot down a blimp"
		"restricted": return "Restricted military area"
		"airspace": return "Protected military airspace"
	return why


## Back to peace: every domain and memory cleared.
func _calm_down() -> void:
	heat = 0.0
	domains.clear()
	incidents.clear()
	_victims.clear()
	_enlisted.clear()
	_zones_raised.clear()
	known = false
	searching = false
	escape = 0.0


## You died or came back: everyone forgets.
func clear() -> void:
	var was := level
	level = 0
	_calm_down()
	_seen.clear()
	inside.clear()
	if was > 0:
		level_changed.emit(0, was, "clear")


# --- Restricted zones ------------------------------------------------------------------

## A zone: `kind` "fence" (polygon: map x, z points; inside it, below
## OVERFLIGHT_HEIGHT over the ground) or "airspace" (a circle of `radius` m
## round `centre` (map x, z), up to `ceiling` m above the pad's level).
func add_zone(zone_name: String, kind: String, polygon: PackedVector2Array, centre: Vector2, radius: float, ceiling: float) -> void:
	_zones.append({"name": zone_name, "kind": kind, "polygon": polygon, "centre": centre, "radius": radius, "ceiling": ceiling})


## Whether map point `at` is inside zone `zone_name`.
func in_zone(zone_name: String, at: Vector3) -> bool:
	for zone in _zones:
		if str(zone["name"]) == zone_name:
			return _in(zone, at)
	return false


func _in(zone: Dictionary, at: Vector3) -> bool:
	var flat := Vector2(at.x, at.z)
	if str(zone["kind"]) == "fence":
		if not Geometry2D.is_point_in_polygon(flat, zone["polygon"]):
			return false
		var ground: float = terrain.height_at(at.x, at.z) if terrain != null else 0.0
		return at.y - ground < OVERFLIGHT_HEIGHT
	# Protected airspace is for aircraft: driving past on the highway is not flying into it.
	return _mode == "air" and flat.distance_to(zone["centre"]) < float(zone["radius"]) and at.y < float(zone["ceiling"])


func _check_zones() -> void:
	var aim := _target()
	if str(aim.get("kind", "none")) == "none":
		return
	var at := Origin.to_map(aim["position"])
	for zone in _zones:
		var key := str(zone["name"])
		var now_in := _in(zone, at)
		var was_in := inside.has(key)
		if now_in and not was_in:
			inside[key] = true
			_log("entered zone %s" % key)
			# Each zone raises the level once until you are clear again
			# (level 0): going out and back in does not raise it again.
			var raised := _zones_raised.has(key)
			_zones_raised[key] = true
			if str(zone["kind"]) == "fence":
				notice.emit("RESTRICTED MILITARY AREA", "Intruders will be stopped", Color(1.0, 0.25, 0.2))
				if not raised:
					raise_to(BASE_LEVEL, "restricted", at, "restricted")
			else:
				notice.emit("PROTECTED AIRSPACE", "Military airspace: turn back", Color(1.0, 0.55, 0.2))
				if not raised:
					raise_to(AIRSPACE_LEVEL, "airspace", at, "airspace")
		elif not now_in and was_in:
			inside.erase(key)
			_log("left zone %s" % key)


# --- Every tick ------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_clock += delta
	if not enabled:
		return
	_update_mode()
	_zone_timer -= delta
	if _zone_timer <= 0.0:
		_zone_timer = 0.1
		_check_zones()
	_unit_timer -= delta
	if _unit_timer <= 0.0:
		_unit_timer = 0.1
		_gather()
		_look_round()
	if level <= 0:
		searching = false
		return
	# Escaping: out of everyone's sight, the clock runs; inside the fence it
	# does not.
	if contact():
		escape = 0.0
		searching = false
		last_known = _you_map()
		known = true
	elif not inside.has("fence"):
		searching = true
		escape += delta
		if escape >= float(ESCAPE_TIME[level]):
			escape = 0.0
			var down := level - 1
			heat = float(LEVEL_HEAT[down])
			_set_level(down, "escaped")
	_dispatch_timer -= delta
	if _dispatch_timer <= 0.0:
		_dispatch_timer = float(DISPATCH_GAP[level])
		_dispatch()


## The units the managers have this tick: {"key", "cls", "sensor", "at"
## (map), "eye" (world)}.
func _gather() -> void:
	_units.clear()
	for manager in managers:
		if manager != null and is_instance_valid(manager) and manager.has_method("wanted_units"):
			_units.append_array(manager.wanted_units())


## Each unit whose turn it is looks for you.
func _look_round() -> void:
	_aim = _target()
	if str(_aim.get("kind", "none")) == "none":
		return
	for unit in _units:
		var key := str(unit["key"])
		var next := float(_looks.get(key, -1.0))
		if next > _clock:
			continue
		_looks[key] = _clock + LOOK_TIME * randf_range(0.85, 1.15)
		if _sees(unit):
			_seen[key] = _clock
			if level > 0 and responds(key, str(unit["cls"]), unit["at"]):
				last_seen = _clock


## Whether a unit sees you: in its sensor's range for what you are in (cut
## by stealth and jamming for radars), with no hill between.
func _sees(unit: Dictionary) -> bool:
	var sensor: Dictionary = SENSORS.get(str(unit.get("sensor", unit["cls"])), SENSORS["ground"])
	var mode := "air" if _mode == "air" else ("foot" if _mode == "foot" else "surface")
	var reach: float = sensor[mode]
	if bool(sensor["radar"]):
		reach *= clampf(float(_aim.get("stealth", 1.0)), 0.0, 1.0)
		if bool(_aim.get("jamming", false)):
			reach *= JAM_SHARE
	var eye: Vector3 = unit["eye"]
	var you: Vector3 = _aim["position"]
	if eye.distance_to(you) > reach:
		return false
	if fire != null and not fire.clear_line(eye, you):
		return false
	return not (cover and covered(eye, you))


## True if a building or thick forest stands between `eye` and `you` (world).
func covered(eye: Vector3, you: Vector3) -> bool:
	return behind_building(eye, you) or in_forest(eye, you)


## A ray from the eye to 3 m short of you against the world (buildings,
## bridges, walls): it hits, you are hidden.
func behind_building(eye: Vector3, you: Vector3) -> bool:
	if not is_inside_tree():
		return false
	var length := eye.distance_to(you)
	if length < 4.0:
		return false
	var space := get_viewport().get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(eye, eye + (you - eye) * ((length - 3.0) / length), Units.LAYER_WORLD)
	return not space.intersect_ray(query).is_empty()


## Walks the line out from you toward the eye: metres of it low through
## thick forest, enough of them and you are hidden.
func in_forest(eye: Vector3, you: Vector3) -> bool:
	if forest == null or terrain == null:
		return false
	var from := Origin.to_map(you)
	var to := Origin.to_map(eye)
	var flat := Vector2(to.x - from.x, to.z - from.z)
	var across := flat.length()
	var here := int(forest.trees_in_tile(from.x, from.z))
	if here >= COVER_OVERHEAD and to.y > from.y + 30.0 and _mode != "air":
		return true
	if across < 1.0:
		return false
	var dense := 0.0
	var walked := COVER_STEP * 0.5
	while walked < minf(across, COVER_REACH):
		var share := walked / across
		var x := from.x + flat.x * share
		var z := from.z + flat.y * share
		var y := lerpf(from.y, to.y, share)
		if y - float(terrain.height_at(x, z)) < COVER_CANOPY and int(forest.trees_in_tile(x, z)) >= COVER_DENSE:
			dense += COVER_STEP
			if dense >= COVER_LENGTH:
				return true
		elif y - float(terrain.height_at(x, z)) > COVER_CANOPY * 3.0:
			break
		walked += COVER_STEP
	return false


## Asks the managers for reinforcements of each class the level calls for.
func _dispatch() -> void:
	var toward := focus()
	for manager in managers:
		if manager == null or not is_instance_valid(manager) or not manager.has_method("dispatch"):
			continue
		manager.dispatch(self, toward)


# --- Helpers -----------------------------------------------------------------------------

func _target() -> Dictionary:
	return fire.target() if fire != null else {}


## You, as enemy_fire.gd's target() gives it (the managers ask).
func you() -> Dictionary:
	return _target()


## What you are in: air, naval, ground, foot or none.
func _update_mode() -> void:
	var aim := _target()
	var kind := str(aim.get("kind", "none"))
	if kind == "none":
		_mode = "none"
		return
	if bool(aim.get("airborne", false)):
		_mode = "air"
		return
	if kind == "foot":
		_mode = "foot"
		return
	var at := Origin.to_map(aim["position"])
	if terrain != null and terrain.is_lake(at.x, at.z) and float(terrain.height_at(at.x, at.z)) < at.y - 1.0:
		_mode = "naval"
		return
	_mode = "ground"


func mode() -> String:
	return _mode


func _you_map() -> Vector3:
	var aim := _target()
	if str(aim.get("kind", "none")) == "none":
		return last_known
	return Origin.to_map(aim["position"])


## A crime: everyone after you knows where you are.
func _reveal() -> void:
	var aim := _target()
	if str(aim.get("kind", "none")) == "none":
		return
	last_known = Origin.to_map(aim["position"])
	known = true


## Where unit `key` searches: a spot of its own round your last-known spot,
## changing every 20 s.
func _search_offset(key: String, spread: float) -> Vector3:
	var seed := absi(hash(key) + int(_clock / 20.0) * 7919)
	var angle := float(seed % 3600) / 3600.0 * TAU
	var distance := spread * (0.35 + 0.65 * float((seed / 3600) % 100) / 100.0)
	return Vector3(cos(angle) * distance, 0.0, sin(angle) * distance)


static func _flat(at: Vector3) -> Vector2:
	return Vector2(at.x, at.z)


## Seconds left out of sight before the level drops, or 0.
func escape_left() -> float:
	if level <= 0 or not searching:
		return 0.0
	return maxf(float(ESCAPE_TIME[level]) - escape, 0.0)


## Every unit and its state, for tests and the debug overlay.
func units() -> Array:
	var list: Array = []
	for unit in _units:
		var item: Dictionary = unit.duplicate()
		var st := stance(str(unit["key"]), str(unit["cls"]), unit["at"])
		item["state"] = st["state"]
		item["hostile"] = st["hostile"]
		item["see"] = st["see"]
		list.append(item)
	return list


## Unit `key` was sent after you (a reinforcement): it is after you
## wherever it is, until the level is back to 0.
func enlist(key: String) -> void:
	_enlisted[key] = true


## A line in the log (the managers' dispatches).
func note(text: String) -> void:
	_log(text)


func clock() -> float:
	return _clock


func _log(text: String) -> void:
	history.append([_clock, text])
	if history.size() > 200:
		history.pop_front()
	if log_events:
		print("WANTED t%.1f: %s" % [_clock, text])
