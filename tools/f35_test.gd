extends SceneTree
## Flight test for the F-35 Lightning II (tools/make_f35.py), and a benchmark
## that flies any jet through the same set of measured manoeuvres:
##     godot --headless --path . -s tools/f35_test.gd -- <jet.json> [ground|takeoff|air|hyper|vtol|bench|stop] [nofail]
## ground: on the pad. takeoff: from the start of Wild Horse Island's runway.
## air and hyper: from 400 m (or F35_HEIGHT) at 150 m/s with a test pilot
## holding height between the manoeuvres. vtol: on the runway, RB held to
## climb past 500 m, let go to hold, then D-pad down back to the ground.
## bench: each measurement starts from the same state (level, still air, the
## same height and speed, the jet's own pose reset), so two jets can be
## compared fairly; F35_ONLY=<name> runs one. stop: acceleration from a stop
## on the runway, full afterburner.
## Weapons, from 1500 m (or F35_HEIGHT) at 250 m/s, enemies put up by the
## test and nothing else coming: missile: one enemy jet 4.5 km ahead, one
## press of Circle. zones: one enemy 1.5 km behind and one 5 km ahead, two
## presses: the one behind goes first. spread: three ahead, four presses:
## the missiles share them out. fallback: no aircraft, vehicles ahead: the
## missile takes a vehicle. bomb: vehicles ahead, Square twice. bombfloor:
## at 400 m (under the bombs' floor), Square: nothing should drop.
## Works for the J-27 too: it reads the jet's names file only for its readouts.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const FailureLog = preload("res://scripts/failure_log.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")
const Units = preload("res://scripts/units.gd")

var main: Node
var spawner: Node
var grid: Node
var frame := 0
var file := ""
var mode := "ground"
var no_fail := false
var names: Dictionary = {}
var uids: Dictionary = {}
var main_body: RigidBody3D
var step := -1
var clock := 0.0
var seen_breaks := 0
var lost := 0
var cruise := 150.0

const Aero = preload("res://scripts/aero.gd")
const RT := "RT / R2 trigger"
const LT := "LT / L2 trigger"
const PY := "Left stick Y (up +)"
const PX := "Left stick X (right +)"

const GROUND := [
	[2.0, {}, "idle"],
	[1.0, {PY: 1.0}, "stick back"],
	[1.0, {PY: -1.0}, "stick forward"],
	[1.0, {PX: 1.0}, "stick right"],
	[1.0, {"D-pad right": 1.0}, "rudder right"],
	[1.0, {"D-pad down": 1.0}, "D-pad down on the ground: reverse thrust"],
	[0.2, {"D-pad up": 1.0}, "gear up asked on the ground"],
	[2.0, {}, "gear should stay down"],
	[0.2, {"D-pad up": 1.0}, "cancel"],
	[1.0, {RT: 0.5}, "half throttle"],
	[1.0, {}, "throttle off"],
	[0.3, {"Y / Triangle": 1.0}, "guns"],
	[1.0, {}, "done"],
]
const TAKEOFF := [
	[3.0, {}, "idle on the runway"],
	[8.0, {RT: 1.0}, "full throttle roll"],
	[5.0, {RT: 1.0, PY: 0.6}, "rotate"],
	[10.0, {RT: 1.0, PY: 0.15}, "climb out: the gear goes up by itself"],
	[1.0, {RT: 0.5}, "done"],
]
const AIR := [
	[3.0, {}, "level", true],
	[5.0, {}, "the gear went up by itself", true],
	[1.0, {PY: 1.0}, "pull", false],
	[3.0, {}, "let go", true],
	[1.0, {PY: -1.0}, "push", false],
	[3.0, {}, "let go", true],
	[1.0, {PX: 1.0}, "roll right", false],
	[3.0, {}, "let go", true],
	[1.0, {PX: -1.0}, "roll left", false],
	[3.0, {}, "let go", true],
	[1.5, {"D-pad right": 1.0}, "yaw right", false],
	[3.0, {}, "let go", true],
	[2.0, {"D-pad down": 1.0}, "air brake", true],
	[2.0, {}, "let go", true],
	[3.0, {PY: 1.0, PX: 0.4}, "hard turn", false],
	[4.0, {}, "let go", true],
	[1.0, {}, "done", true],
]
const HYPER := [
	[3.0, {}, "level", true],
	[3.0, {}, "the gear went up by itself", true],
	[0.2, {"LB / L1": 1.0}, "LB: hyper on", true],
	[1.0, {RT: 1.0, PY: 1.0}, "cobra: full stick back", false],
	[0.8, {RT: 1.0, PY: -1.0}, "and forward", false],
	[2.0, {RT: 1.0}, "hands off", false],
	[6.0, {}, "the test pilot levels it", true],
	[2.5, {RT: 1.0, PY: 1.0}, "flip: stick back and hold", false],
	[2.0, {RT: 1.0}, "hands off", false],
	[0.2, {"LB / L1": 1.0}, "LB: hyper off", true],
	[10.0, {}, "the test pilot levels it", true],
	[5.0, {RT: 1.0, LT: 1.0}, "full afterburner: hyper by itself", true],
	[3.0, {RT: 1.0, LT: 1.0, PY: 1.0}, "tight loop", false],
	[3.0, {RT: 1.0, LT: 1.0}, "let go", true],
	[2.0, {RT: 1.0, LT: 1.0, PX: 1.0}, "full roll", false],
	[3.0, {RT: 0.6}, "afterburner off: hyper off", true],
	[1.0, {}, "done", true],
]
const VTOL := [
	[3.0, {}, "idle on the runway"],
	[60.0, {"RB / R1": 1.0}, "RB held: vertical climb"],
	[15.0, {}, "let go: hold the height"],
	[6.0, {"RB / R1": 1.0, PY: 0.5}, "RB and stick back: hover pitch"],
	[6.0, {PX: 0.5}, "stick right: hover roll"],
	[6.0, {"D-pad right": 1.0}, "rudder: hover yaw"],
	[8.0, {}, "hold"],
	[0.5, {"D-pad up": 1.0}, "D-pad up: gear down"],
	[75.0, {"D-pad down": 1.0}, "D-pad down held: vertical descent"],
	[6.0, {}, "on the ground: let go"],
	[3.0, {"D-pad down": 1.0}, "D-pad down again: reverse thrust"],
	[1.0, {}, "done"],
]
const L3 := "Left stick click (L3)"
## taps: on the pad, three L3 taps then three one-second holds. After each it
## prints the two counters (taps: odd is decoupled flight on; holds: the wing
## mode, 0 Auto, 1 Forward, 2 Back). Each tap should add 1 and each hold step
## the wings on, at 120 or 240 physics steps a second (bug 1, Build 92).
const TAPS := [
	[2.0, {}, "settle"],
	[0.15, {L3: 1.0}, "tap 1"],
	[1.0, {}, "after tap 1"],
	[0.15, {L3: 1.0}, "tap 2"],
	[1.0, {}, "after tap 2"],
	[0.15, {L3: 1.0}, "tap 3"],
	[1.0, {}, "after tap 3"],
	[1.6, {L3: 1.0}, "hold 1"],
	[1.0, {}, "after hold 1"],
	[1.6, {L3: 1.0}, "hold 2"],
	[1.0, {}, "after hold 2"],
	[1.6, {L3: 1.0}, "hold 3"],
	[1.0, {}, "after hold 3"],
	[0.1, {}, "done"],
]
## flip: at 600 m/s, 1500 m up, decoupled flight on (L3), the nose pitched up
## to about 90 degrees so the jet flies broadside, held, then pitched back.
## Logs speed, pitch, angle of attack and g every 0.1 s. F35_NODC=1 leaves
## L3 out, to compare the same stick in normal flight.
const FLIP := [
	[1.0, {LT: 1.0}, "level at 600 m/s, afterburner", true],
	[0.15, {L3: 1.0, LT: 1.0}, "L3 tap: decoupled on", true],
	[0.6, {LT: 1.0}, "decoupled, hands off: the attitude should hold", false],
	[1.2, {RT: 0.0}, "stick back until the nose is about 88 degrees up the airflow", false],
	[1.5, {RT: 0.0}, "hands off: hold it broadside", false],
	[1.2, {RT: 0.0}, "stick forward until the nose is back on the airflow", false],
	[0.5, {RT: 0.0}, "hands off", false],
	[0.15, {L3: 1.0}, "L3 tap: decoupled off", false],
	[8.0, {}, "the test pilot levels it", true],
	[1.0, {}, "done", true],
]
## Morphing wings in flight: the automatic sweep against speed, the ease
## forward in a hard pull at middling speed, the L3-hold modes, and a full
## roll with the wings forward and back.
const SWEEP := [
	[4.0, {}, "level at 250 m/s: Auto", true],
	[6.0, {RT: 1.0, LT: 1.0}, "afterburner: the sweep follows the speed", true],
	[10.0, {"D-pad down": 1.0}, "air brake, throttle off: back down toward 300 m/s", true],
	[2.0, {PY: 1.0, RT: 0.7}, "hard pull at middling speed: the wings ease forward", false],
	[3.0, {RT: 0.7}, "let go", true],
	[1.3, {L3: 1.0, RT: 0.7}, "L3 held: Forward", true],
	[6.0, {RT: 0.7}, "held Forward", true],
	[1.5, {PX: 1.0, RT: 0.7}, "full roll, wings forward", false],
	[4.0, {RT: 0.7}, "let go", true],
	[1.3, {L3: 1.0, RT: 0.7}, "L3 held: Back", true],
	[6.0, {RT: 0.7}, "held Back", true],
	[1.5, {PX: 1.0, RT: 0.7}, "full roll, wings back", false],
	[4.0, {RT: 0.7}, "let go", true],
	[1.3, {L3: 1.0, RT: 0.7}, "L3 held: Auto again", true],
	[3.0, {RT: 0.7}, "done", true],
]
const CIRCLE := "B / Circle"
const SQUARE := "X / Square"
const CROSS := "A / Cross"
## Defence modes (run like the weapon modes, level at 1500 m):
## radar: jets near and far and a ground site; prints what the radar sees.
## flare: an R-73 fired from 1.5 km behind, Cross 1 s later. chaff: an R-77
## from 5 km ahead, Cross 1.5 s later. ecm: an R-77 from 9 km ahead, Cross
## at once (jamming; its chaff is let go too). stealth: a SAM site 7 km
## ahead; prints the distance its lock starts at. F35_NOCM=1 leaves Cross
## out, to compare; F35_NOSTEALTH=1 takes the stealth system out.
const DEFENCE := ["radar", "flare", "chaff", "ecm", "stealth"]
## F35_NOECM=1 takes the ECM pod out, so a chaff or flare run shows the
## dispensers on their own. radarcue: one enemy jet 3.5 km off the right
## wing, outside the seekers' cone and all-round zone but inside the radar's
## range; Circle fires a missile that only the radar can cue onto it.
const WEAPONS := {
	"radar": [
		[3.0, {}, "level", true, ""],
		[0.5, {}, "jets 3 km behind and beside, one 9 km ahead, a site 4 km ahead", true, "radar_scene"],
		[3.0, {}, "watch the radar", true, ""],
		[1.0, {}, "done", true, ""],
	],
	"flare": [
		[3.0, {}, "level", true, ""],
		[1.0, {}, "an R-73 fired from 1.5 km behind", true, "r73_behind"],
		[0.1, {CROSS: 1.0}, "Cross: countermeasures", true, ""],
		[15.0, {}, "watch it", true, ""],
		[1.0, {}, "done", true, ""],
	],
	"chaff": [
		[3.0, {}, "level", true, ""],
		[1.5, {}, "an R-77 fired from 5 km ahead", true, "r77_ahead"],
		[0.1, {CROSS: 1.0}, "Cross: countermeasures", true, ""],
		[15.0, {}, "watch it", true, ""],
		[1.0, {}, "done", true, ""],
	],
	"ecm": [
		[3.0, {}, "level", true, ""],
		[0.1, {}, "an R-77 fired from 9 km ahead", true, "r77_far"],
		[0.1, {CROSS: 1.0}, "Cross: countermeasures and jamming", true, ""],
		[20.0, {}, "watch it", true, ""],
		[1.0, {}, "done", true, ""],
	],
	"stealth": [
		[3.0, {}, "level", true, ""],
		[0.5, {}, "a SAM site 7 km ahead", true, "sam_ahead"],
		[26.0, {}, "fly at it", true, ""],
		[1.0, {}, "done", true, ""],
	],
	"missile": [
		[3.0, {}, "level", true, ""],
		[0.5, {}, "an enemy jet 4.5 km ahead", true, "jet_ahead"],
		[0.1, {CIRCLE: 1.0}, "Circle: one missile", true, ""],
		[25.0, {}, "watch it", true, ""],
		[1.0, {}, "done", true, ""],
	],
	"zones": [
		[3.0, {}, "level", true, ""],
		[0.5, {}, "an enemy 1.5 km behind and one 5 km ahead", true, "zones"],
		[0.1, {CIRCLE: 1.0}, "Circle: first missile", true, ""],
		[12.0, {}, "watch it", true, ""],
		[0.1, {CIRCLE: 1.0}, "Circle: second missile", true, ""],
		[25.0, {}, "watch it", true, ""],
		[1.0, {}, "done", true, ""],
	],
	"spread": [
		[3.0, {}, "level", true, ""],
		[0.5, {}, "three enemy jets ahead", true, "three_ahead"],
		[0.1, {CIRCLE: 1.0}, "Circle 1", true, ""],
		[0.4, {}, "", true, ""],
		[0.1, {CIRCLE: 1.0}, "Circle 2", true, ""],
		[0.4, {}, "", true, ""],
		[0.1, {CIRCLE: 1.0}, "Circle 3", true, ""],
		[0.4, {}, "", true, ""],
		[0.1, {CIRCLE: 1.0}, "Circle 4", true, ""],
		[30.0, {}, "watch them", true, ""],
		[1.0, {}, "done", true, ""],
	],
	"radarcue": [
		[3.0, {}, "level", true, ""],
		[0.5, {}, "an enemy jet 3.5 km off the right wing", true, "jet_beside"],
		[1.0, {}, "let the radar see it", true, ""],
		[0.1, {CIRCLE: 1.0}, "Circle: one missile", true, ""],
		[30.0, {}, "watch it", true, ""],
		[1.0, {}, "done", true, ""],
	],
	"fallback": [
		[3.0, {}, "level", true, ""],
		[0.5, {}, "vehicles ahead, no aircraft", true, "site_ahead"],
		[0.1, {CIRCLE: 1.0}, "Circle: one missile", true, ""],
		[30.0, {}, "watch it", true, ""],
		[1.0, {}, "done", true, ""],
	],
	"bomb": [
		[3.0, {}, "level", true, ""],
		[0.5, {}, "vehicles ahead", true, "site_ahead"],
		[0.1, {SQUARE: 1.0}, "Square: one bomb", true, ""],
		[25.0, {}, "watch it", true, ""],
		[0.1, {SQUARE: 1.0}, "Square: the other bomb", true, ""],
		[25.0, {}, "watch it", true, ""],
		[1.0, {}, "done", true, ""],
	],
	"bombfloor": [
		[3.0, {}, "level", true, ""],
		[0.1, {SQUARE: 1.0}, "Square under the bombs' floor", true, ""],
		[4.0, {}, "nothing should drop", true, ""],
		[0.1, {CIRCLE: 1.0}, "Circle: missiles still fire this low", true, ""],
		[3.0, {}, "watch", true, ""],
		[1.0, {}, "done", true, ""],
	],
}
const STOP := [
	[3.0, {}, "idle on the runway"],
	[20.0, {RT: 1.0, LT: 1.0}, "full afterburner from a stop, hands off"],
	[1.0, {}, "done"],
]

# The benchmark: each is reset to the same state first: [name, height, speed,
# settle seconds, run seconds, controls, hyper (LB pressed after settling)].
const BENCH := [
	["level_speed", 3000.0, 300.0, 3.0, 60.0, {RT: 1.0, LT: 1.0}, false],
	["accel_dry", 2000.0, 150.0, 3.0, 20.0, {RT: 1.0}, false],
	["accel_burn", 2000.0, 150.0, 3.0, 20.0, {RT: 1.0, LT: 1.0}, false],
	["climb", 3000.0, 250.0, 3.0, 10.0, {RT: 1.0, LT: 1.0}, false],
	["turn", 3000.0, 250.0, 3.0, 4.0, {RT: 1.0, PY: 1.0}, false],
	["turn_hyper", 3000.0, 250.0, 3.0, 4.0, {RT: 1.0, PY: 1.0}, true],
	["turn_fast", 3000.0, 600.0, 3.0, 4.0, {RT: 1.0, LT: 1.0, PY: 1.0}, false],
	["pitch", 3000.0, 250.0, 3.0, 1.0, {RT: 1.0, PY: 1.0}, false],
	["roll", 3000.0, 250.0, 3.0, 1.5, {RT: 1.0, PX: 1.0}, false],
	["yaw", 3000.0, 250.0, 3.0, 1.5, {RT: 1.0, "D-pad right": 1.0}, false],
	["high_aoa", 3000.0, 150.0, 3.0, 3.0, {RT: 1.0, PY: 1.0}, true],
	["recover", 3000.0, 150.0, 3.0, 1.2, {RT: 1.0, PY: 1.0}, true],
]
const CLIMB_PITCH := 80.0    # degrees: the climb holds the nose here
var _last_pitch := 0.0
var bench_i := -1
var bench_phase := ""         # settle, run, recover
var samples: Array = []       # [t, Vector3 v, alt, w_local, pitch, aoa, fwd]
var results: Dictionary = {}
var start_xz := Vector2.ZERO
var bench_dir := Vector3.FORWARD
var hyper_on := false
var run_length := INF          # m: the speed run ends this far from its start, short of the map's edge
var run_from := Vector2.ZERO


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	file = args[0]
	for arg in args:
		if arg in ["air", "hyper", "ground", "takeoff", "vtol", "bench", "stop", "flip", "ladder", "liftcheck", "sweep", "taps"] or WEAPONS.has(arg):
			mode = arg
	no_fail = args.has("nofail")
	if FileAccess.file_exists(file + ".names.json"):
		names = JSON.parse_string(FileAccess.get_file_as_string(file + ".names.json"))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _out(name: String, key: String) -> float:
	if not uids.has(name):
		return 0.0
	return float(spawner.outputs_of(int(uids[name])).get(key, 0.0))


func _angle(name: String) -> String:
	return "%.0f" % _out(name, "angle") if uids.has(name) else "-"


func _length(name: String) -> String:
	var uid := int(uids.get(name, 0))
	for item in spawner.sliders():
		if int(item["uid"]) == uid:
			return "%.1f" % ((float(item["start"]) + float(item["setpoint"])) / Units.CELL)
	return "-"


func _attitude() -> String:
	var b := main_body.global_transform.basis
	var nose := b.z
	var pitch := rad_to_deg(asin(clampf(nose.y, -1, 1)))
	var roll := rad_to_deg(atan2(b.x.y, b.y.y))
	var heading := rad_to_deg(atan2(nose.x, nose.z))
	var v := main_body.linear_velocity
	var alt := Origin.to_map(main_body.global_position).y
	return "pitch %6.1f roll %6.1f hdg %6.1f | v %6.1f fwd %6.1f climb %6.1f | alt %6.0f agl %5.1f" % [
		pitch, roll, heading, v.length(), v.dot(nose), v.y, alt, _out("dist", "distance")]


func _systems() -> String:
	var line := "noz %s stab %s/%s fin %s/%s flap %s/%s | gear nose %s main %s %s doors %s %s steer %s | nose leg %s doors %s/%s" % [
		_angle("nozzle"), _angle("stab_L"), _angle("stab_R"), _angle("fin_L"), _angle("fin_R"),
		_angle("flap2_L_top"), _angle("flap2_R_top"), _length("gear_0"), _length("main_L"), _length("main_R"),
		_angle("door_0"), _angle("door_1"), _angle("steer"), _angle("nose_hinge"), _angle("nose_door_0"),
		_angle("nose_door_1")]
	if uids.has("g_ng_lock"):
		line += " cmd %d open %d lock %d up %d" % [int(_out("g_ng_doors_cmd", "result")), int(_out("g_ng_doors_open", "is_true")),
				int(_out("g_ng_lock", "result")), int(_out("g_ng_leg_up", "is_true"))]
	line += " | thr %.0fk burn %.0fk vec %.0fk yaw %.0fk liftF %.0fk liftR %.0fk rollL %.0fk" % [
		_out("thrust", "thrust") / 1000.0, _out("burner", "thrust") / 1000.0, _out("vert", "thrust") / 1000.0,
		_out("yaw", "thrust") / 1000.0, _out("lift_f", "thrust") / 1000.0, _out("lift_r", "thrust") / 1000.0,
		_out("roll_L", "thrust") / 1000.0]
	line += " | hyper %d hb %.2f vtol %d hover %.2f vz %.1f hold %.0f g %.1f" % [int(_out("g_hyper", "result")),
		_out("g_hb", "output"), int(_out("g_vtol", "result")), _out("g_hover", "output"), _out("g_vz", "output"),
		_out("g_hold", "output"), _out("accel", "acceleration")]
	if uids.has("pivot_L"):
		line += " | sweep cmd %.1f L %s R %s mode %.1f" % [_out("g_sweep_cmd", "result"), _angle("pivot_L"),
				_angle("pivot_R"), _out("g_wing_mode", "result")]
	if uids.has("le_L2"):
		line += " | LE flap cmd %.0f L %s" % [_out("g_le_droop", "result"), _angle("le_L2")]
	return line


func _map_uids() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
	var parts: Array = data["parts"]
	# A build from before the wider pad loads moved across into its middle.
	var width := int(data.get("pad_width_blocks", BuildGrid.OLD_WIDTH))
	var shift := (BuildGrid.SIZE.x - width) / 2 * 200 if width < BuildGrid.SIZE.x else 0
	var by_place := {}
	for uid in grid.all_uids():
		var record: Dictionary = grid.get_part(uid)
		by_place["%s %s" % [record["type"], str(record["pos"])]] = uid
	for name in names:
		var entry: Dictionary = parts[int(names[name])]
		var p: Array = entry["pos"]
		var pos := Vector3i(roundi(float(p[0]) * 200.0) + shift, roundi(float(p[1]) * 200.0), roundi(float(p[2]) * 200.0))
		var uid := int(by_place.get("%s %s" % [entry["type"], str(pos)], 0))
		if uid != 0:
			uids[name] = uid
	print("F35: %d of %d named parts found" % [uids.size(), names.size()])
	# The two counters (taps, then wing steps): the PIDs that only add up
	# their setpoint up to a million.
	for index in parts.size():
		var entry: Dictionary = parts[index]
		var s: Dictionary = entry.get("settings", {})
		if str(entry.get("type", "")) != "pid_controller" or float(s.get("kp", 1.0)) != 0.0 \
				or float(s.get("kd", 1.0)) != 0.0 or float(s.get("ki", 0.0)) <= 0.0 or float(s.get("output_max", 0.0)) < 1.0e6:
			continue
		var p: Array = entry["pos"]
		var pos := Vector3i(roundi(float(p[0]) * 200.0) + shift, roundi(float(p[1]) * 200.0), roundi(float(p[2]) * 200.0))
		var uid := int(by_place.get("%s %s" % [entry["type"], str(pos)], 0))
		if uid != 0:
			_counters.append(uid)


var _counters: Array = []
func _taps_report(after: String) -> void:
	if not after.begins_with("after"):
		return
	if _counters.size() < 2:
		print("F35: TAPS no counters found")
		return
	var taps := float(spawner.outputs_of(int(_counters[0])).get("output", 0.0))
	var steps := float(spawner.outputs_of(int(_counters[1])).get("output", 0.0))
	var decoupled := fposmod(taps + 0.5, 2.0) >= 1.0
	var wing: String = ["Auto", "Forward", "Back"][int(fposmod(steps + 0.5, 3.0))]
	print("F35: TAPS %s at %d steps/s: tap count %.2f, decoupled %s, wing count %.2f, wings %s" % [after,
			Engine.physics_ticks_per_second, taps, "on" if decoupled else "off", steps, wing])


func _process(delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		if no_fail:
			load("res://scripts/stress.gd").failure = false
		var save_name := "_f35_test_%d" % OS.get_process_id()   # two runs at once mustn't load each other's build
		DirAccess.copy_absolute(file, SaveManager.path_for(save_name))
		var result: Dictionary = SaveManager.load_build(grid, save_name)
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("F35: loaded ", result)
		_map_uids()
		main.get_node("BuildController").toggle_spawn()
		main_body = spawner.heaviest_body()
		spawner.part_destroyed.connect(_on_destroyed)
		print("F35: %d bodies, main body %.0f kg, inertia %s" % [spawner.all_bodies().size(), main_body.mass,
				str(main_body.inertia.snapped(Vector3.ONE * 1000.0))])
		if mode != "ladder":
			print("F35: seated ", main.get_node("BuildController").sit_in(spawner))
		if OS.get_environment("F35_BODIES") != "":
			for item in spawner.all_bodies():
				var body := item as RigidBody3D
				var kinds := {}
				var where := Vector3.ZERO
				var n := 0
				for piece in spawner._body_pieces.get(body, []):
					var rec: Dictionary = spawner.record_of(spawner._uid_of(piece))
					kinds[rec.get("type", "?")] = int(kinds.get(rec.get("type", "?"), 0)) + 1
					where += Vector3(rec.get("pos", Vector3i.ZERO)) / 200.0
					n += 1
				print("F35:   body %.0f kg at %s %s" % [body.mass, str((where / maxf(n, 1)).snapped(Vector3.ONE * 0.1)), str(kinds)])
			# Where the main body's thrusters sit against its centre of mass (m, in its own frame).
			for piece in spawner._body_pieces.get(main_body, []):
				var rec: Dictionary = spawner.record_of(spawner._uid_of(piece))
				if rec.get("type", "") == "thruster":
					var rel: Vector3 = (spawner._pieces[piece]["centre"] as Vector3) - main_body.center_of_mass
					print("F35:   thruster %s at %s from the centre of mass" % [str(rec.get("settings", {}).get("thrust", "?")), str(rel.snapped(Vector3.ONE * 0.01))])
		main.get_node("Player").damage_enabled = false
	if frame >= 8:
		var weather: Node = main.get_node("Weather")
		weather.wind_override = 0.0
		weather.gust = 0.0
	if frame == 12 and mode in ["takeoff", "vtol", "stop"]:
		_to_runway()
	if OS.get_environment("F35_DIST") != "" and frame >= 2 and frame <= int(OS.get_environment("F35_DIST")) and frame % 12 == 0:
		print("F35: f%d dist %.2f main %s %s | up %s raise %s climbed %s goup %s tap %s" % [frame, _out("dist", "distance"), _length("main_L"), _length("main_R"),
				_out("g_gearup", "result"), _out("g_raise", "result"), _out("g_climbed", "result"), _out("g_goup", "result"), _out("g_tap", "result")])
	if frame == 12 and WEAPONS.has(mode):
		cruise = 250.0
		_quiet_enemies()
	if frame == 12 and mode == "flip":
		cruise = 600.0
	if frame == 12 and mode == "sweep":
		cruise = 250.0
	if frame == 12 and (mode in ["air", "hyper", "flip", "sweep"] or WEAPONS.has(mode)):
		_pad_y = Origin.to_map(main_body.global_position).y
		_reset_to(Origin.to_map(main_body.global_position) + Vector3(0, _cruise_height(), 0),
				_flat(main_body.global_transform.basis.z), cruise)
	# F35_GEAR=1: once a second, where each wheel's body sits in the main
	# body's frame (how far the gear really goes up in flight).
	if OS.get_environment("F35_GEAR") != "" and frame % 60 == 0 and main_body != null and is_instance_valid(main_body):
		var gear_line := "F35: gear f%d" % frame
		for item in spawner.all_bodies():
			var gear_body := item as RigidBody3D
			if gear_body == main_body:
				continue
			for piece in spawner._body_pieces.get(gear_body, []):
				if spawner.record_of(int(piece) / 8).get("type", "") == "wheel":
					var at: Vector3 = main_body.global_transform.affine_inverse() * gear_body.global_position
					gear_line += " | %d (%.2f %.2f %.2f)" % [int(piece) / 8, at.x, at.y, at.z]
					break
		print(gear_line)
	if OS.get_environment("F35_WHEEL") != "" and frame >= 9 and frame <= 500 and frame % 3 == 0:
		var line := "F35: f%d main vy %.2f |" % [frame, main_body.linear_velocity.y]
		for item in spawner.sliders():
			line += " slider %.2f/%.2f" % [float(item["setpoint"]), float(item["asked"])]
		for body in spawner.all_bodies():
			var kinds: Array = []
			for piece in spawner._body_pieces.get(body, []):
				kinds.append(spawner.record_of(spawner._uid_of(piece))["type"])
			if kinds.has("wheel"):
				var rb := body as RigidBody3D
				line += " [%s %.0fkg v %s w %.1f]" % [",".join(kinds), rb.mass, str((rb.linear_velocity - main_body.linear_velocity).snapped(Vector3.ONE * 0.01)), rb.angular_velocity.length()]
		print(line)
	if frame <= 12:
		return false
	if not is_instance_valid(main_body):
		print("F35: the main body is gone")
		return true
	_log_breaks()
	if OS.get_environment("F35_JOLT") != "":
		_jolts()
	if mode == "bench":
		return _bench(delta)
	if mode == "ladder":
		return _ladder_test(delta)
	if mode == "liftcheck":
		return _lift_check(delta)
	var script: Array = WEAPONS[mode] if WEAPONS.has(mode) else {"ground": GROUND, "takeoff": TAKEOFF, "air": AIR,
			"hyper": HYPER, "vtol": VTOL, "stop": STOP, "flip": FLIP, "sweep": SWEEP, "taps": TAPS}[mode]
	if step == -1 or clock >= float(script[step][0]):
		step += 1
		clock = 0.0
		if step >= script.size():
			if mode in DEFENCE:
				_defence_report()
			elif WEAPONS.has(mode):
				_weapons_report()
			if mode == "flip":
				_flip_report()
			_health_report()
			print("F35: %d parts lost" % lost)
			return true
		if mode == "taps" and step > 0:
			_taps_report(str(script[step - 1][2]))
		if str(script[step][2]) != "":
			print("F35: --- ", script[step][2])
		if WEAPONS.has(mode) and str(script[step][4]) != "":
			_set_up(str(script[step][4]))
	var held: Dictionary = (script[step][1] as Dictionary).duplicate()
	if WEAPONS.has(mode):
		if mode in DEFENCE and OS.get_environment("F35_NOCM") != "":
			held.erase(CROSS)
		_watch_weapons(delta)
		if mode in DEFENCE:
			_watch_defence(delta)
	if mode == "flip":
		if OS.get_environment("F35_NODC") != "":
			held.erase(L3)
		_watch_flip(held, delta)
	if mode == "sweep":
		_watch_sweep(delta)
	if mode in ["air", "hyper", "flip", "sweep"] or WEAPONS.has(mode):
		_pilot(held, bool(script[step].size() > 3 and script[step][3]), _cruise_height_map())
	Gamepad.fake = held
	if mode == "stop":
		_stop_watch()
	clock += delta
	# F35_KILL=name,name@t: destroy those named parts t seconds into the run
	# (F35_HURT=0.5 takes that share of their health instead), to check what
	# damage does.
	_kill_t += delta
	var kill := OS.get_environment("F35_KILL")
	if kill != "" and not _killed and _kill_t >= float(kill.get_slice("@", 1)):
		_killed = true
		var share := float(OS.get_environment("F35_HURT")) if OS.get_environment("F35_HURT") != "" else 1.0
		for name in kill.get_slice("@", 0).split(",", false):
			if not uids.has(name):
				print("F35: KILL no part named ", name)
				continue
			var uid := int(uids[name])
			if share >= 1.0:
				spawner.destroy_part(uid)
				print("F35: KILL %.1fs destroyed %s" % [_kill_t, name])
			else:
				spawner.damage_part(uid, spawner.health_of(uid) * share)
				print("F35: KILL %.1fs %s at %.0f%% health, outputs %s" % [_kill_t, name,
						100.0 * spawner.health_of(uid) / spawner.full_health_of(uid), str(spawner.outputs_of(uid))])
	# F35_PERF=1: the mean physics step time from 5 s on.
	_perf_t += delta
	if OS.get_environment("F35_PERF") != "" and _perf_t > 5.0:
		_perf_sum += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)
		_perf_n += 1
		if _perf_n % 600 == 0:
			print("F35: PERF mean physics step %.2f ms over %d ticks" % [1000.0 * _perf_sum / _perf_n, _perf_n])
	# F35_SNAP=t1,t2: save a picture of the screen at those seconds (run it
	# under xvfb with opengl3, not headless, for a real picture).
	for at in OS.get_environment("F35_SNAP").split(",", false):
		if clock >= float(at) and clock - delta < float(at):
			DirAccess.make_dir_recursive_absolute("/tmp/shots")
			root.get_viewport().get_texture().get_image().save_png("/tmp/shots/f35_%s_s%d_%s.png" % [mode, step, at])
			print("F35: picture saved at %ss" % at)
	if fmod(clock, 0.5) < delta:
		print("F35: %5.1fs %s" % [clock, _attitude()])
		print("F35:        %s" % _systems())
	return false


var _pad_y := 0.0
func _cruise_height() -> float:
	var asked := OS.get_environment("F35_HEIGHT")
	if asked != "":
		return float(asked)
	if mode in ["flip", "sweep"]:
		return 1500.0
	if mode == "bombfloor":
		return 400.0
	return 1500.0 if WEAPONS.has(mode) else 400.0


func _cruise_height_map() -> float:
	return _pad_y + _cruise_height()


## A simple test pilot: holds the speed with the trigger, and, when asked,
## the height and the wings level.
func _pilot(held: Dictionary, hold: bool, height: float) -> void:
	var b := main_body.global_transform.basis
	if not held.has(RT):
		var fwd := main_body.linear_velocity.dot(b.z)
		held[RT] = clampf((cruise - fwd) * 0.08 + 0.45, 0.0, 1.0)
	if not hold:
		return
	var roll := rad_to_deg(atan2(b.x.y, b.y.y))
	var pitch := rad_to_deg(asin(clampf(b.z.y, -1, 1)))
	var map_at := Origin.to_map(main_body.global_position)
	var alt: float = map_at.y
	# F35_AGL: hold the height over the ground below, not over the pad, so a
	# low run (under a bomb floor) follows the hills instead of flying into one.
	var follow := OS.get_environment("F35_AGL") != ""
	if follow:
		# The highest ground below and up to 4 s ahead, so it climbs over a
		# hill before it gets there.
		var terrain_node: Node = main.get_node("Terrain")
		var ahead := main_body.linear_velocity
		ahead.y = 0.0
		var ground := -INF
		for i in 9:
			var at := map_at + ahead * (0.5 * i)
			ground = maxf(ground, float(terrain_node.height_at(at.x, at.z)))
		alt = map_at.y - ground + _pad_y
	# Flies the attitude: a climb angle from the height error, the nose a
	# few degrees above it, wings level first when far over.
	var v := maxf(main_body.linear_velocity.length(), 40.0)
	var want_climb := clampf((height - alt) * (0.3 if follow else 0.1), -40.0 if follow else -15.0, 40.0 if follow else 15.0)
	var gamma := rad_to_deg(asin(clampf(want_climb / v, -0.5, 0.5)))
	var path := rad_to_deg(asin(clampf(main_body.linear_velocity.y / v, -1.0, 1.0)))
	var want_pitch := clampf(gamma + (pitch - path), -25.0, 25.0)
	var rate := rad_to_deg((b.inverse() * main_body.angular_velocity).x)
	if not held.has(PY):
		var cmd := (want_pitch - pitch) * 0.03 - rate * 0.004
		if absf(roll) > 60.0:
			cmd = 0.0
		elif absf(roll) > 90.0:
			cmd = -cmd
		held[PY] = clampf(cmd, -0.5, 0.5)
	if not held.has(PX):
		held[PX] = clampf(-roll * 0.015, -0.6, 0.6)


func _flat(v: Vector3) -> Vector3:
	v.y = 0.0
	return v.normalized()


## Puts the jet level at a map point heading along dir, everything moving at
## speed along it, nothing turning.
func _reset_to(map_point: Vector3, dir: Vector3, speed: float) -> void:
	var b := main_body.global_transform.basis
	var now := Transform3D(b, main_body.global_position)
	var want_basis := Basis(Vector3.UP.cross(dir).normalized(), Vector3.UP, dir)
	var want := Transform3D(want_basis, Origin.to_world(map_point))
	spawner.teleport(want * now.affine_inverse())
	for body in spawner.all_bodies():
		(body as RigidBody3D).linear_velocity = dir * speed
		(body as RigidBody3D).angular_velocity = Vector3.ZERO


## The height of the first surface straight below a point that is not part
## of the jet, in world space; NAN when there is none within 2 km.
func _surface_below(point: Vector3) -> float:
	var skip: Array[RID] = []
	for body in spawner.all_bodies():
		skip.append((body as RigidBody3D).get_rid())
	var ray := PhysicsRayQueryParameters3D.create(point, point + Vector3.DOWN * 2000.0)
	ray.exclude = skip
	var hit := main_body.get_world_3d().direct_space_state.intersect_ray(ray)
	return float((hit["position"] as Vector3).y) if not hit.is_empty() else NAN


func _to_runway() -> void:
	var terrain: Node = main.get_node("Terrain")
	var runway: Dictionary = terrain.world["runways"][0]
	var centre: Array = runway["centre"]
	var heading := deg_to_rad(float(runway["heading"]))
	var along := Vector2(sin(heading), -cos(heading))
	var start := Vector2(float(centre[0]), float(centre[1])) - along * (float(runway["length"]) * 0.5 - 80.0)
	var ground := float(terrain.height_at(start.x, start.y))
	var low := INF
	for body in spawner.all_bodies():
		low = minf(low, (body as RigidBody3D).global_position.y)
	var pivot: Vector3 = main_body.global_position
	var nose: Vector3 = main_body.global_transform.basis.z
	var turn := Basis(Vector3.UP, atan2(along.x, along.y) - atan2(nose.x, nose.z))
	var target := Origin.to_world(Vector3(start.x, 0.0, start.y))
	target.y = pivot.y + (ground - Origin.to_map(Vector3(0, low, 0)).y) + 0.6
	# Keep the height the jet stands at over the ground where it was built,
	# measured to the surfaces themselves (the runway is a slab above the
	# terrain), a hand's width higher, so no wheel lands sunk into it.
	var here := _surface_below(pivot)
	var there := _surface_below(target + Vector3.UP * 500.0)
	if not is_nan(here) and not is_nan(there):
		target.y = there + (pivot.y - here) + 0.15
	for body in spawner.all_bodies():
		var rb := body as RigidBody3D
		var rel: Vector3 = rb.global_position - pivot
		rb.global_transform = Transform3D(turn * rb.global_transform.basis, target + turn * rel)
		rb.linear_velocity = Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO
	main.get_node("Player").global_position += target - pivot
	print("F35: on the runway at map (%.0f, %.0f), ground %.1f m, heading %.0f, length %.0f m, width %s" % [
			start.x, start.y, ground, rad_to_deg(heading), float(runway["length"]), str(runway.get("width", "?"))])


var _stop_marks := {}
var _stop_start := Vector3.ZERO
func _stop_watch() -> void:
	if step != 1:
		_stop_start = main_body.global_position
		return
	var v := main_body.linear_velocity.length()
	for mark in [50, 100, 200, 300]:
		if v >= mark and not _stop_marks.has(mark):
			_stop_marks[mark] = clock
			print("F35: STOP %d m/s at %.2f s, %.0f m rolled" % [mark, clock, (main_body.global_position - _stop_start).length()])
	if not _stop_marks.has("air") and _out("dist", "distance") > 6.0:
		_stop_marks["air"] = clock
		print("F35: STOP off the ground at %.2f s, %.1f m/s, %.0f m rolled" % [clock, v,
				(main_body.global_position - _stop_start).length()])


## The benchmark: settle level at the start state with the pilot holding it,
## then the measured run with the controls held.
func _bench(delta: float) -> bool:
	var only := OS.get_environment("F35_ONLY")
	if bench_i == -1 or (bench_phase == "run" and clock >= float(BENCH[bench_i][4])):
		if bench_i >= 0:
			_bench_result()
			if hyper_on:
				hyper_on = false
				bench_phase = "hyper_off"
				clock = 0.0
				Gamepad.fake = {"LB / L1": 1.0}
				return false
		bench_phase = "next"
	if bench_phase == "hyper_off":
		Gamepad.fake = {"LB / L1": 1.0} if clock < 0.2 else {}
		clock += delta
		if clock < 0.6:
			return false
		bench_phase = "next"
	if bench_phase == "next":
		bench_i += 1
		while bench_i < BENCH.size() and only != "" and not only.split(",").has(String(BENCH[bench_i][0])):
			bench_i += 1
		if bench_i >= BENCH.size():
			print("F35: BENCH RESULTS ", JSON.stringify(results))
			_health_report()
			print("F35: %d parts lost" % lost)
			return true
		var spec: Array = BENCH[bench_i]
		if _pad_y == 0.0:
			_pad_y = Origin.to_map(main_body.global_position).y
			start_xz = Vector2(Origin.to_map(main_body.global_position).x, Origin.to_map(main_body.global_position).z)
			bench_dir = _flat(main_body.global_transform.basis.z)
		var origin := start_xz
		if spec[0] == "level_speed":
			origin = _far_corner()
			run_from = origin
		_reset_to(Vector3(origin.x, float(spec[1]), origin.y), bench_dir, float(spec[2]))
		cruise = float(spec[2])
		bench_phase = "settle"
		clock = 0.0
		samples = []
		print("F35: === %s from %.0f m at %.0f m/s" % [spec[0], spec[1], spec[2]])
	var spec: Array = BENCH[bench_i]
	var held: Dictionary = {}
	if bench_phase == "settle":
		_pilot(held, true, float(spec[1]))
		if bool(spec[6]) and clock >= float(spec[3]) - 0.5 and not hyper_on:
			held["LB / L1"] = 1.0
			hyper_on = true
		if clock >= float(spec[3]):
			bench_phase = "run"
			clock = 0.0
	if bench_phase == "run":
		held = (spec[5] as Dictionary).duplicate()
		if spec[0] in ["level_speed", "accel_dry", "accel_burn"]:
			_pilot(held, true, float(spec[1]))
		if spec[0] == "level_speed":
			var here := Origin.to_map(main_body.global_position)
			if Vector2(here.x, here.z).distance_to(run_from) >= run_length:
				print("F35: speed run stopped %.0f km out, short of the map's edge" % (run_length / 1000.0))
				clock = float(spec[4])
		if spec[0] == "recover" and clock >= 0.6:
			held = {RT: 1.0, PY: -1.0}
		if spec[0] == "climb":
			# Pull up and hold the nose at CLIMB_PITCH: a zoom climb, not a loop.
			var pitch_now := rad_to_deg(asin(clampf(main_body.global_transform.basis.z.y, -1, 1)))
			var pitch_rate := (pitch_now - _last_pitch) / delta if clock > 0.0 else 0.0
			_last_pitch = pitch_now
			held[PY] = clampf((CLIMB_PITCH - pitch_now) / 15.0 - pitch_rate / 40.0, -1.0, 1.0)
		_sample()
	Gamepad.fake = held
	clock += delta
	if fmod(clock, float(OS.get_environment("F35_EVERY")) if OS.get_environment("F35_EVERY") != "" else 1.0) < delta:
		print("F35: %s %4.1fs %s | PY %.2f" % [bench_phase, clock, _attitude(), float(held.get(PY, 0.0))])
		if OS.get_environment("F35_SPIN") != "":
			var spin := "F35:   spin"
			for item in spawner.all_bodies():
				var body := item as RigidBody3D
				if body != main_body and body.mass > 1000.0 and body.mass < 3000.0:
					var at := body.global_transform * body.center_of_mass
					var carried := main_body.linear_velocity + main_body.angular_velocity.cross(at - main_body.global_transform * main_body.center_of_mass)
					var rel_v: Vector3 = main_body.global_transform.basis.inverse() * (body.linear_velocity - carried)
					var rel_w: Vector3 = main_body.global_transform.basis.inverse() * (body.angular_velocity - main_body.angular_velocity)
					spin += " %.0fkg w%s v%s" % [body.mass, str((rel_w * 57.3).round()), str(rel_v.snapped(Vector3.ONE * 0.1))]
			print(spin)
		if OS.get_environment("F35_SYS") != "":
			print("F35:   ", _systems(), " aoa %.1f" % _out("g_aoa", "result"))
	return false


func _far_corner() -> Vector2:
	var terrain: Node = main.get_node("Terrain")
	var walls: Array = terrain.world["walls"][0]
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	for corner in walls:
		low = Vector2(minf(low.x, float(corner[0])), minf(low.y, float(corner[1])))
		high = Vector2(maxf(high.x, float(corner[0])), maxf(high.y, float(corner[1])))
	var start := low + Vector2(1500.0, 1500.0)
	var aim := (high - Vector2(1500.0, 1500.0)) - start
	bench_dir = Vector3(aim.x, 0.0, aim.y).normalized()
	run_length = aim.length() - 3000.0
	print("F35: speed run from the south-west corner, %.0f km to run" % (aim.length() / 1000.0))
	return start


func _sample() -> void:
	var b := main_body.global_transform.basis
	var v := main_body.linear_velocity
	var vl := b.inverse() * v
	var wl := b.inverse() * main_body.angular_velocity
	var aoa := rad_to_deg(atan2(-vl.y, vl.z)) if vl.length() > 1.0 else 0.0
	samples.append([clock, v, Origin.to_map(main_body.global_position).y, wl,
			rad_to_deg(asin(clampf(b.z.y, -1, 1))), aoa, v.dot(b.z)])


## Turns the samples of the run into figures.
func _bench_result() -> void:
	var name: String = BENCH[bench_i][0]
	var r := {}
	if samples.is_empty():
		results[name] = {"error": "no samples"}
		return
	var first: Array = samples[0]
	var last: Array = samples[-1]
	match name:
		"level_speed":
			var top := 0.0
			for s in samples:
				top = maxf(top, float(s[6]))
			r["top_speed"] = top
			r["final_speed"] = float(last[6])
			r["alt_change"] = float(last[2]) - float(first[2])
			for mark in [600.0, 1000.0, 1500.0, 1900.0]:
				for s in samples:
					if float(s[6]) >= mark:
						r["t_to_%d" % int(mark)] = float(s[0])
						break
		"accel_dry", "accel_burn":
			r["speed_after_5s"] = _at(5.0)[6]
			r["speed_after_10s"] = _at(10.0)[6]
			r["speed_after_20s"] = float(last[6])
			r["accel_first_2s"] = (float(_at(2.0)[6]) - float(first[6])) / 2.0
			for mark in [300.0, 600.0, 1000.0]:
				for s in samples:
					if float(s[6]) >= mark:
						r["t_to_%d" % int(mark)] = float(s[0])
						break
		"climb":
			var best_vy := 0.0
			var best_ay := 0.0
			for i in range(1, samples.size()):
				var vy := (samples[i][1] as Vector3).y
				best_vy = maxf(best_vy, vy)
				var dt := float(samples[i][0]) - float(samples[i - 1][0])
				if dt > 0.0 and i >= 12:
					var vy0 := (samples[i - 12][1] as Vector3).y
					best_ay = maxf(best_ay, (vy - vy0) / (float(samples[i][0]) - float(samples[i - 12][0])))
			r["max_climb_rate"] = best_vy
			r["max_vertical_accel"] = best_ay
			r["height_gained_10s"] = float(_at(10.0)[2]) - float(first[2])
			r["t_to_vertical"] = -1.0
			for s in samples:
				if float(s[4]) >= CLIMB_PITCH - 5.0:
					r["t_to_vertical"] = float(s[0])
					break
		"turn", "turn_hyper", "turn_fast":
			# How fast the flight path turns, over a sliding half second.
			var best := 0.0
			var speed_at := 0.0
			for i in range(samples.size()):
				var j := i
				while j < samples.size() and float(samples[j][0]) - float(samples[i][0]) < 0.5:
					j += 1
				if j >= samples.size():
					break
				var a := (samples[i][1] as Vector3)
				var c := (samples[j][1] as Vector3)
				var rate := rad_to_deg(a.angle_to(c)) / (float(samples[j][0]) - float(samples[i][0]))
				if rate > best:
					best = rate
					speed_at = (a.length() + c.length()) * 0.5
			r["peak_turn_rate"] = best
			r["speed_then"] = speed_at
			r["radius_then"] = speed_at / deg_to_rad(best) if best > 0.0 else -1.0
			var total := rad_to_deg((first[1] as Vector3).angle_to(last[1] as Vector3))
			r["turned_in_4s"] = total
			r["speed_lost"] = (first[1] as Vector3).length() - (last[1] as Vector3).length()
			r["peak_g"] = _peak_g()
		"pitch", "roll", "yaw":
			var axis: int = {"pitch": 0, "roll": 2, "yaw": 1}[name]
			var peak := 0.0
			for s in samples:
				peak = maxf(peak, absf(rad_to_deg(float((s[3] as Vector3)[axis]))))
			r["peak_rate"] = peak
			for s in samples:
				if absf(rad_to_deg(float((s[3] as Vector3)[axis]))) >= peak * 0.63:
					r["t_to_63pct"] = float(s[0])
					break
			r["angle_after_1s"] = absf(_integrate(axis, 1.0))
		"high_aoa":
			var top := 0.0
			for s in samples:
				top = maxf(top, float(s[5]))
			r["max_aoa"] = top
			r["max_pitch"] = 0.0
			for s in samples:
				r["max_pitch"] = maxf(float(r["max_pitch"]), float(s[4]))
			r["speed_end"] = (last[1] as Vector3).length()
		"recover":
			var top := 0.0
			for s in samples:
				top = maxf(top, float(s[5]))
			r["max_aoa"] = top
			r["aoa_end"] = float(last[5])
	results[name] = r
	print("F35: RESULT %s %s" % [name, JSON.stringify(r)])


func _at(t: float) -> Array:
	for s in samples:
		if float(s[0]) >= t:
			return s
	return samples[-1]


func _integrate(axis: int, t_end: float) -> float:
	var total := 0.0
	for i in range(1, samples.size()):
		if float(samples[i][0]) > t_end:
			break
		total += rad_to_deg(float((samples[i][3] as Vector3)[axis])) * (float(samples[i][0]) - float(samples[i - 1][0]))
	return total


func _peak_g() -> float:
	var best := 0.0
	for i in range(6, samples.size()):
		var dt := float(samples[i][0]) - float(samples[i - 6][0])
		if dt <= 0.0:
			continue
		var a := ((samples[i][1] as Vector3) - (samples[i - 6][1] as Vector3)) / dt + Vector3(0, 9.81, 0)
		best = maxf(best, a.length() / 9.81)
	return best


## The parts worn the most by hard knocks: health left as a share of new.
func _health_report() -> void:
	var worn: Array = []
	for uid in grid.all_uids():
		var full: float = spawner.full_health_of(uid)
		if full <= 0.0 or is_inf(full) or spawner.is_dropped_payload(uid):
			continue
		var share: float = spawner.health_of(uid) / full
		if share < 0.999:
			worn.append([share, uid])
	worn.sort()
	var by_mat := {}
	for item in worn:
		var mat := str(grid.get_part(int(item[1])).get("material", "?"))
		if not by_mat.has(mat):
			by_mat[mat] = [0, 1.0]
		by_mat[mat][0] += 1
		by_mat[mat][1] = minf(float(by_mat[mat][1]), float(item[0]))
	print("F35: %d parts worn; by material [count, least left]: %s" % [worn.size(), str(by_mat)])
	for item in worn.slice(0, 8):
		var record: Dictionary = grid.get_part(int(item[1]))
		print("F35:   worn %s at %s: %.0f%% left" % [record.get("type", "?"),
				str(Vector3(record.get("pos", Vector3i.ZERO)) / 200.0), float(item[0]) * 100.0])


func _on_destroyed(uid: int, type: String, at_pos: Vector3, props: Dictionary) -> void:
	if spawner.is_payload(uid):
		if type == "explosive_block":
			_blast(uid, at_pos, props)
		return
	lost += 1
	var record: Dictionary = grid.get_part(uid)
	print("F35:   LOST part %d (%s) built at %s m from the nose tip line, %s" % [uid, type,
			str(Vector3(record.get("pos", Vector3i.ZERO)) / 200.0), str(record.get("size", ""))])


func _log_breaks() -> void:
	var log_node = FailureLog.instance
	if log_node == null:
		return
	var entries: Array = log_node._entries
	while seen_breaks < entries.size():
		print("F35:   BREAK ", entries[seen_breaks]["text"])
		seen_breaks += 1


var _jolt_history: Dictionary = {}
func _jolts() -> void:
	for item in spawner.all_bodies():
		var body := item as RigidBody3D
		var history: Array = _jolt_history.get(body, [])
		history.append(body.linear_velocity)
		if history.size() > 13:
			history.pop_front()
		_jolt_history[body] = history
		if history.size() < 13:
			continue
		var g: float = ((history[12] as Vector3) - (history[0] as Vector3)).length() / (12.0 / 240.0) / 9.81
		if g > 18.0:
			var kinds := {}
			for piece in spawner._body_pieces.get(body, []):
				var t: String = spawner.record_of(spawner._uid_of(piece)).get("type", "?")
				kinds[t] = int(kinds.get(t, 0)) + 1
			print("F35:   jolt %.0f g, %.0f kg body %s" % [g, body.mass, str(kinds)])


# --- Weapons -------------------------------------------------------------------

var _jets_node: Node
var _sites_node: Node
var _boxes: Dictionary = {}         # uid of a looking-only seeker -> what its lock box is round
var _released := {}          # seeker uid -> {"t", "kind", "logged"}
var _wclock := 0.0
var _blasts: Array = []      # [radius, from the jet, nearest target, dud]
var _seen_targets := {}      # seeker uid -> [target ids it chased]
var _killed_start := 0
var _vehicles_start := 0


func _quiet_enemies() -> void:
	_jets_node = main.get_node("EnemyJets")
	_sites_node = main.get_node("GroundTargets")
	# Scripted runs start with the enemies off (settings.gd), and with them
	# off any put up are cleared away; on, but with nothing new coming and
	# nothing firing back.
	load("res://scripts/enemy_fire.gd").enabled = false
	load("res://scripts/enemy_jets.gd").enabled = true
	load("res://scripts/ground_targets.gd").enabled = true
	_jets_node._waiting = 1.0e9
	_sites_node._waiting = 1.0e9
	_jets_node.clear()
	_sites_node.clear()
	if OS.get_environment("F35_BLIMPS") == "":
		var blimps: Node = main.get_node("Blimps")
		blimps.clear()
		blimps._waiting = 1.0e9


func _heading_of(dir: Vector3) -> float:
	return atan2(dir.x, -dir.z)


## Puts up what a weapons test shoots at, relative to the jet now.
func _set_up(what: String) -> void:
	_fire_node = main.get_node("EnemyFire")
	var here := Origin.to_map(main_body.global_position)
	var fwd := _flat(main_body.global_transform.basis.z)
	var right := fwd.cross(Vector3.UP)
	var h := _heading_of(fwd)
	match what:
		"jet_ahead":
			_jets_node.add_flight(here + fwd * 4500.0 + Vector3(0, 100, 0), h + PI, 1, false, "MiG-29")
		"jet_beside":
			_jets_node.add_flight(here + right * 3500.0 + Vector3(0, 100, 0), h, 1, false, "MiG-29")
		"zones":
			_jets_node.add_flight(here - fwd * 1500.0 + right * 100.0, h, 1, false, "MiG-29")
			_jets_node.add_flight(here + fwd * 5000.0 + Vector3(0, 150, 0), h + PI, 1, false, "Su-47")
		"three_ahead":
			_jets_node.add_flight(here + fwd * 3500.0 - right * 500.0 + Vector3(0, 100, 0), h + PI, 1, false, "MiG-29")
			_jets_node.add_flight(here + fwd * 4500.0 + Vector3(0, -150, 0), h + PI, 1, false, "Su-47")
			_jets_node.add_flight(here + fwd * 5500.0 + right * 600.0 + Vector3(0, 200, 0), h + PI, 1, false, "MiG-29")
		"radar_scene":
			_jets_node.add_flight(here - fwd * 3000.0 + Vector3(0, 100, 0), h, 1, false, "MiG-29")
			_jets_node.add_flight(here + right * 3000.0 + Vector3(0, -200, 0), h, 1, false, "Su-47")
			_jets_node.add_flight(here + fwd * 9000.0 + Vector3(0, 100, 0), h + PI, 1, false, "MiG-29")
			_put_site(here, fwd, right, [4000.0, 3500.0, 4500.0])
		"r73_behind", "r77_ahead", "r77_far":
			load("res://scripts/enemy_fire.gd").enabled = true
			var kind := "R-73" if what == "r73_behind" else "R-77"
			var offset := -fwd * 1500.0 if what == "r73_behind" else fwd * (5000.0 if what == "r77_ahead" else 9000.0)
			var from := Origin.to_world(here + offset + Vector3(0, 50, 0))
			var toward := (main_body.global_position - from).normalized()
			if OS.get_environment("F35_NOECM") != "":
				main.get_node("Logic").defence._ecms.clear()
				print("F35: ECM pod taken out for this run")
			_fire_node.launch(kind, from, toward * 300.0, "a test " + kind)
			print("F35: %s launched %.0f m from the jet" % [kind, from.distance_to(main_body.global_position)])
		"sam_ahead":
			load("res://scripts/enemy_fire.gd").enabled = true
			_put_site(here, fwd, right, [7000.0, 7500.0, 6500.0])
			# F35_NOSTEALTH=1 takes the stealth system out, to compare.
			if OS.get_environment("F35_NOSTEALTH") != "":
				main.get_node("Logic").defence._stealth.clear()
				print("F35: stealth system taken out for this run")
		"site_ahead":
			var added := -1
			for ahead in [4000.0, 3500.0, 4500.0, 3000.0, 5000.0]:
				for across in [0.0, 300.0, -300.0, 600.0, -600.0]:
					var spot := here + fwd * float(ahead) + right * float(across)
					added = _sites_node.add_site(Vector2(spot.x, spot.z), 5)
					if added >= 0:
						break
				if added >= 0:
					break
			print("F35: site %d put up" % added)
			_vehicles_start = _sites_node.ground_targets().size()
	_killed_start = int(_jets_node.stats["shot_down"])
	for t in _jets_node.air_targets():
		var rel: Vector3 = main_body.global_transform.affine_inverse() * (t["position"] as Vector3)
		print("F35: air target %d %s at %s m (jet frame: x left, y up, z ahead)" % [int(t["id"]), t["name"],
				str(rel.snapped(Vector3.ONE))])
	for t in _sites_node.ground_targets():
		var rel: Vector3 = main_body.global_transform.affine_inverse() * (t["position"] as Vector3)
		print("F35: ground target %d %s at %s m" % [int(t["id"]), t["name"], str(rel.snapped(Vector3.ONE))])


func _put_site(here: Vector3, fwd: Vector3, right: Vector3, aheads: Array) -> void:
	var added := -1
	for ahead in aheads:
		for across in [0.0, 300.0, -300.0, 600.0, -600.0]:
			var spot: Vector3 = here + fwd * float(ahead) + right * float(across)
			added = _sites_node.add_site(Vector2(spot.x, spot.z), 5)
			if added >= 0:
				break
		if added >= 0:
			break
	print("F35: site %d put up" % added)


var _fire_node: Node = null
var _lock_seen := false
var _def_clock := 0.0


func _watch_defence(delta: float) -> void:
	if _fire_node == null:
		_fire_node = main.get_node("EnemyFire")
	_def_clock += delta
	var brain: Node = main.get_node("Logic")
	if fmod(_def_clock, 0.5) < delta:
		var panel: Dictionary = brain.defence_view()
		var line := "F35: %.1fs defence %s | stealth share %.2f lock rate %.2f | decoys %d | breaks %s" % [_def_clock,
				str(panel), _fire_node.radar_share(), _fire_node.radar_lock_rate(), _fire_node.decoys().size(),
				str(_fire_node.lock_breaks())]
		print(line)
		for missile in _fire_node.missiles():
			print("F35:    %s %s age %.1f dist %.0f lost %s why %s on decoy %s" % [missile["kind"],
					"done" if bool(missile["done"]) else "flying", float(missile["age"]), float(missile["distance"]),
					str(missile["lost"]), str(missile["why"]), str(not (missile["decoy"] as Dictionary).is_empty())])
		if mode == "radar":
			for contact in brain.radar_contacts():
				print("F35:    contact %s %s %.0f m" % ["ground" if bool(contact["ground"]) else "air", str(contact["name"]),
						float(contact["distance"])])
	if mode == "stealth" and not _lock_seen and not _fire_node.locks().is_empty():
		_lock_seen = true
		var lock: Dictionary = _fire_node.locks()[0]
		print("F35: %.1fs LOCK by %s at %.0f m" % [_def_clock, str(lock["name"]),
				(lock["position"] as Vector3).distance_to(main_body.global_position)])


func _defence_report() -> void:
	print("F35: === enemy missiles %s | lost %s | missile hits %d | locks seen %s" % [str(_fire_node.stats["missiles"]),
			str(_fire_node.stats["lost"]), int(_fire_node.stats["missile_hits"]), str(_lock_seen)])


func _target_pos(seeker: Dictionary) -> Variant:
	var id := int(seeker["target"])
	if id < 0:
		return null
	var t: Dictionary = _sites_node.ground_target(id) if bool(seeker["ground"]) else _jets_node.air_target(id)
	return null if t.is_empty() else t["position"]


func _watch_weapons(delta: float) -> void:
	_wclock += delta
	var logic: Node = main.get_node("Logic")
	if fmod(_wclock, 0.25) < delta and OS.get_environment("F35_ENEMY") != "":
		var player_at := Origin.to_map(main.get_node("Player").global_position)
		var line := "F35: %.2fs player %.0f m from the jet %s |" % [_wclock, player_at.distance_to(Origin.to_map(main_body.global_position)), str(_jets_node.stats)]
		for jet in _jets_node._jets:
			var rel: Vector3 = main_body.global_transform.affine_inverse() * Origin.to_world(jet["at"])
			line += " jet %d %s rel %s hp %.0f ground %.0f%s" % [int(jet["id"]), jet["kind"], str(rel.snapped(Vector3.ONE)), float(jet["health"]), (jet["at"] as Vector3).y - _jets_node._ground(Vector2(jet["at"].x, jet["at"].z)), " DEAD" if bool(jet["dead"]) else ""]
		print(line)
	if fmod(_wclock, 0.25) < delta and (_out("g_doors", "result") > 0.0 or _angle("door_0") not in ["0", "-0"]):
		print("F35: %.2fs doors %s %s" % [_wclock, _angle("door_0"), _angle("door_1")])
	for item in logic._seekers:
		var seeker: Dictionary = item
		var uid := int(seeker["uid"])
		# A seeker on the jet that only looks (a targeting pod or a lock-box
		# radar): what its box on the screen is round, when that changes.
		if not bool(seeker["dropped"]) and not spawner.record_of(uid).is_empty() \
				and int(seeker.get("steer", 0)) == 2:
			var box := "%s%d" % ["g" if bool(seeker["ground"]) else "a", int(seeker["target"])] \
					if float(seeker["out"].get("locked", 0.0)) > 0.0 else "-"
			if _boxes.get(uid, "") != box:
				_boxes[uid] = box
				print("F35: %.2fs LOCK BOX (%s seeker) %s%s" % [_wclock,
						str(spawner.record_of(uid).get("props", {}).get("looks_for", "")),
						"on %s target %d, %.0f m" % ["ground" if bool(seeker["ground"]) else "air",
						int(seeker["target"]), float(seeker["out"].get("distance", 0.0))] if box != "-" else "off", ""])
		if not bool(seeker["dropped"]) or spawner.record_of(uid).is_empty():
			continue
		if not _released.has(uid):
			_released[uid] = {"t": _wclock, "n": _released.size()}
			print("F35: %.2fs RELEASE #%d (%s seeker)" % [_wclock, _released.size(), "ground" if bool(seeker["ground"]) else "air"])
		var info: Dictionary = _released[uid]
		var since := _wclock - float(info["t"])
		var every := 0.1 if since < 3.0 else 1.0
		var tid := int(seeker["target"])
		if tid >= 0:
			var chased: Array = _seen_targets.get(uid, [])
			var key := "%s%d" % ["g" if bool(seeker["ground"]) else "a", tid]
			if not chased.has(key):
				chased.append(key)
				_seen_targets[uid] = chased
				print("F35: %.2fs  #%d locks %s target %d" % [_wclock, int(info["n"]) + 1, "ground" if bool(seeker["ground"]) else "air", tid])
		if fmod(since, every) >= delta:
			continue
		var fb: Array = spawner.part_frame(uid)
		if fb.is_empty():
			continue
		var at: Vector3 = (fb[0] as Transform3D).origin
		var body := fb[1] as RigidBody3D
		var rel: Vector3 = main_body.global_transform.affine_inverse() * at
		var v := body.linear_velocity
		var aim := "-"
		var gap := "-"
		var tp: Variant = _target_pos(seeker)
		if tp != null:
			aim = "%.0f°" % rad_to_deg(v.angle_to((tp as Vector3) - at))
			gap = "%.0f m" % (tp as Vector3).distance_to(at)
		var burn := 0.0
		var det := ""
		for piece in spawner._body_pieces.get(body, []):
			var rec: Dictionary = spawner.record_of(spawner._uid_of(piece))
			if rec.get("type", "") == "solid_rocket":
				burn = maxf(burn, float(spawner.outputs_of(spawner._uid_of(piece)).get("thrust", 0.0)))
			if rec.get("type", "") == "impact_detector" and det == "":
				var o: Dictionary = spawner.outputs_of(spawner._uid_of(piece))
				det = " det %.0fg%s" % [float(o.get("acceleration", 0.0)), "!" if float(o.get("triggered", 0.0)) > 0.0 else ""]
		if not info.has("described"):
			info["described"] = true
			var areas := []
			for pair in spawner._drag.get(body, {}).get("axes", []):
				areas.append(snappedf(float(pair[0]), 0.01))
			print("F35:   #%d flies as %d parts, %.0f kg, outline m2 %s" % [int(info["n"]) + 1,
					spawner._body_pieces.get(body, []).size(), body.mass, str(areas)])
		var nose: Vector3 = -(fb[0] as Transform3D).basis.z.normalized()
		det += " nose-v %.0f° near %d w %.1f" % [rad_to_deg(nose.angle_to(v)), int(float(seeker["out"].get("near", 0.0))),
				body.angular_velocity.length()]
		print("F35: %.2fs  #%d +%.1fs rel %s v %.0f locked %d target %d to target %s off-aim %s motor %.0f kN%s" % [_wclock,
				int(info["n"]) + 1, since, str(rel.snapped(Vector3.ONE)), v.length(),
				int(float(seeker["out"].get("locked", 0.0))), tid, gap, aim, burn / 1000.0, det])


func _blast(uid: int, at: Vector3, props: Dictionary) -> void:
	var from_jet := at.distance_to(main_body.global_position) if is_instance_valid(main_body) else -1.0
	var nearest := INF
	for t in _jets_node.air_targets() + _sites_node.ground_targets():
		nearest = minf(nearest, (t["position"] as Vector3).distance_to(at))
	var dud: bool = spawner.is_dropped_payload(uid) and spawner.is_payload_safe(uid)
	_blasts.append([float(props.get("blast_radius", 0.0)), from_jet, nearest, dud])
	print("F35: %.2fs BLAST %.0f m%s, %.0f m from the jet, nearest live target %.0f m, height %.0f m" % [_wclock,
			float(props.get("blast_radius", 0.0)), " (dud)" if dud else "", from_jet, nearest, Origin.to_map(at).y - _pad_y])


func _weapons_report() -> void:
	var dead_vehicles := 0
	for v in _sites_node._vehicles:
		if bool(v["dead"]):
			dead_vehicles += 1
	print("F35: === released %d | blasts %d | enemy jets shot down %d, still flying %d | vehicles knocked out %d of %d" % [
			_released.size(), _blasts.size(), int(_jets_node.stats["shot_down"]) - _killed_start, _jets_node.jet_count(),
			dead_vehicles, _sites_node._vehicles.size()])
	for uid in _seen_targets:
		print("F35:   seeker %d chased %s" % [uid, str(_seen_targets[uid])])
	var nearest := INF
	for b in _blasts:
		if not bool(b[3]):
			nearest = minf(nearest, float(b[1]))
	print("F35:   nearest live blast to the jet %.0f m" % nearest)


# The flip's record: from the stick-back step to the end of the hands-off step after it.
var _flip_v0 := -1.0
var _flip_t := 0.0
var _flip_peak_g := 0.0
var _flip_peak_aoa := 0.0
var _flip_vmin := INF
var _flip_last_v := Vector3.ZERO
var _flip_lost0 := 0
var _flip_log := 0.0
var _flip_end_v := 0.0


func _watch_flip(held: Dictionary, delta: float) -> void:
	var v: Vector3 = main_body.linear_velocity
	var bb := main_body.global_transform.basis
	# Angle of attack in the pitch plane, nose above the airflow positive.
	var aoa_s := rad_to_deg(atan2(-v.dot(bb.y), v.dot(bb.z)))
	if step == 3:
		held[PY] = clampf((88.0 - aoa_s) * 0.05, 0.0, 1.0)
	elif step == 5:
		held[PY] = clampf(-aoa_s * 0.05, -1.0, 1.0)
	var accel := (v - _flip_last_v) / delta if _flip_last_v != Vector3.ZERO else Vector3.ZERO
	_flip_last_v = v
	if step < 3 or step > 6:
		return
	if _flip_v0 < 0.0:
		_flip_v0 = v.length()
		_flip_lost0 = lost
	_flip_t += delta
	var nose := main_body.global_transform.basis.z
	var aoa := rad_to_deg(nose.angle_to(v)) if v.length() > 1.0 else 0.0
	var g := accel.length() / 9.81
	_flip_peak_g = maxf(_flip_peak_g, g)
	_flip_peak_aoa = maxf(_flip_peak_aoa, aoa)
	_flip_vmin = minf(_flip_vmin, v.length())
	_flip_end_v = v.length()
	_flip_log += delta
	if _flip_log >= 0.1 - 0.0001:
		_flip_log = 0.0
		print("F35: flip t %.2f | v %.1f pitch %.1f aoa %.1f (%.1f) g %.1f | dc %d vert %.0fk lost %d" % [_flip_t, v.length(),
				rad_to_deg(asin(clampf(nose.y, -1, 1))), aoa, aoa_s, g, int(_out("g_decoupled", "is_true")),
				_out("vert", "thrust") / 1000.0, lost - _flip_lost0], " | LE %s sweep %s" % [_angle("le_L2"), _angle("pivot_L")])


func _flip_report() -> void:
	print("F35: FLIP %s: speed %.0f -> lowest %.0f m/s (end %.0f) over %.1f s, peak AoA %.0f, peak %.1f g, %d parts lost during it" % [
			"normal flight" if OS.get_environment("F35_NODC") != "" else "decoupled", _flip_v0, _flip_vmin,
			_flip_end_v, _flip_t, _flip_peak_aoa, _flip_peak_g, lost - _flip_lost0])


# ladder: on foot by the boarding ladder (the jet parked on the runway, the
# engines off), push the stick into it, climb, carry on along the walkway
# toward the seat, then ask for the seat the way pressing E does.
var _lad_out := Vector3.ZERO
var _lad_reached := false
var _lad_top := 0.0
var _lad_best := -INF
var _lad_climbed := false
var _lad_clock := 0.0
var _lad_step := -1


func _ladder_test(delta: float) -> bool:
	var player: Node = main.get_node("Player")
	var controller: Node = main.get_node("BuildController")
	if _lad_step == -1:
		if frame < int(OS.get_environment("F35_WAIT") if OS.get_environment("F35_WAIT") != "" else "60"):
			return false
		var ladder: Array = spawner.part_frame(int(uids.get("ladder", 0)))
		var seat: Array = spawner.seat_frame(int(uids.get("seat", 0)))
		var at: Vector3 = (ladder[0] as Transform3D).origin
		# The ladder's collision shape, where it really is.
		var lbody := ladder[1] as RigidBody3D
		var shape_idx := 0
		for owner_id in lbody.get_shape_owners():
			for k in lbody.shape_owner_get_shape_count(owner_id):
				if spawner.part_of_shape(lbody, shape_idx) == int(uids["ladder"]):
					var shape_at: Vector3 = lbody.global_transform * lbody.shape_owner_get_transform(owner_id).origin
					print("F35: ladder frame at %s, its shape at %s" % [str(at), str(shape_at)])
					at = shape_at
				shape_idx += 1
		var seat_at: Vector3 = (seat[0] as Transform3D).origin
		var inv := main_body.global_transform.affine_inverse()
		var side := (inv * at).x - (inv * seat_at).x
		_lad_out = (ladder[0] as Transform3D).basis.z.normalized()   # its face looks along +Z
		if _lad_out.dot(main_body.global_transform.basis.x * signf(side)) < 0.0:
			_lad_out = -_lad_out
		_lad_out.y = 0.0
		_lad_out = _lad_out.normalized()
		var ground := _surface_below(at + _lad_out * 1.2 + Vector3.UP * 2.0)
		var feet := Vector3(at.x, ground + 0.1, at.z) + _lad_out * 1.0
		_lad_top = at.y + (ladder[1] as Vector3).y * 0.5 if ladder.size() > 1 and ladder[1] is Vector3 else at.y
		print("F35: ladder %s, seat at height %.2f m over the ground, ladder middle %.2f m; stowed %s" % [
				str(uids.has("ladder")), seat_at.y - ground, at.y - ground,
				str(spawner.input_value(spawner.record_of(int(uids["ladder"])).get("links", {}), "stowed", 0.0))])
		player.teleport(feet, atan2(_lad_out.x, _lad_out.z))
		if OS.get_environment("F35_ONTOP") != "":
			# For pictures only: start on the walkway beside the seat, facing it.
			var top := seat_at + _lad_out * 1.85
			top.y = seat_at.y + 0.35
			player.teleport(top, atan2(_lad_out.x, _lad_out.z))
			_lad_climbed = true
		print("F35: --- on foot by the ladder, feet %.2f m up" % (feet.y - ground))
		_lad_step = 0
		_lad_clock = 0.0
		return false
	_lad_clock += delta
	var shot_t := _lad_clock + 100.0 * _lad_step
	for at in OS.get_environment("F35_SNAP").split(",", false):
		if shot_t >= float(at) and shot_t - delta < float(at):
			DirAccess.make_dir_recursive_absolute("/tmp/shots")
			root.get_viewport().get_texture().get_image().save_png("/tmp/shots/f35_ladder_%s.png" % at)
			print("F35: picture saved at %s" % at)
	var y: float = player.global_position.y
	_lad_best = maxf(_lad_best, y)
	if player._ladder != Vector3.ZERO:
		_lad_climbed = true
	var seat2: Array = spawner.seat_frame(int(uids.get("seat", 0)))
	var chest: Vector3 = player.global_position + Vector3(0, 0.9, 0)
	var reach: float = chest.distance_to((seat2[0] as Transform3D).origin)
	if _lad_step == 0:
		Gamepad.fake = {} if _lad_clock < 1.0 else {"Left stick Y (up +)": 1.0}
		# Off the top of the ladder onto the walkway: turn to face along it
		# toward the seat, as a player would, and stop once in reach.
		if _lad_climbed and player._ladder == Vector3.ZERO and player.is_on_floor() \
				and y - (main_body.global_position.y) > 1.5:
			var to_seat: Vector3 = (seat2[0] as Transform3D).origin - player.global_position
			to_seat.y = 0.0
			player.yaw = atan2(-to_seat.x, -to_seat.z)
			if reach < 2.4:
				Gamepad.fake = {}
				if not _lad_reached:
					_lad_reached = true
					print("F35: --- on the walkway, %.2f m from the seat after %.2f s: asking for the seat" % [reach, _lad_clock])
					_lad_clock = 1e9
		if fmod(_lad_clock, float(OS.get_environment("F35_LOGDT") if OS.get_environment("F35_LOGDT") != "" else "0.5")) < delta:
			var hits := ""
			for index in player.get_slide_collision_count():
				var hit: KinematicCollision3D = player.get_slide_collision(index)
				var who: Object = hit.get_collider()
				var kind := "?"
				if who is RigidBody3D:
					var uid: int = spawner.part_of_shape(who, hit.get_collider_shape_index())
					kind = str(spawner.record_of(uid).get("type", "?")) + "@" + str(spawner.record_of(uid).get("pos", "?"))
				hits += " %s n%s at %s" % [kind, str(hit.get_normal().snapped(Vector3.ONE * 0.01)), str(hit.get_position().snapped(Vector3.ONE * 0.01))]
			hits += " player %s" % str(player.global_position.snapped(Vector3.ONE * 0.01))
			hits += " LADDER %s jet v %s" % [str(((spawner.part_frame(int(uids["ladder"]))[0]) as Transform3D).origin.snapped(Vector3.ONE * 0.01)), str(main_body.linear_velocity.snapped(Vector3.ONE * 0.01))]
			print("F35:  %.2fs feet %.2f m on the ladder %s, %.2f m from the seat, yaw %.0f out %s |%s" % [_lad_clock, y - main_body.global_position.y,
					str(player._ladder != Vector3.ZERO), reach, rad_to_deg(player.yaw), str(_lad_out.snapped(Vector3.ONE * 0.01)), hits])
		if _lad_clock >= float(OS.get_environment("F35_CLIMB") if OS.get_environment("F35_CLIMB") != "" else "15"):
			Gamepad.fake = {}
			print("F35: --- climbed: %s; now %.2f m from the seat (reach 2.5)" % [str(_lad_climbed), reach])
			controller._seat_request = true
			_lad_step = 1
			_lad_clock = 0.0
		return false
	if _lad_step == 1 and _lad_clock >= 0.3:
		print("F35: --- asked for the seat: seated %s" % str(player.seated))
		_lad_step = 2
		_lad_clock = 0.0
		return false
	if _lad_step == 2:
		# A touch of throttle: the ladder and the walkway should fold away.
		Gamepad.fake = {RT: 0.2}
		if _lad_clock >= 1.0:
			Gamepad.fake = {}
			for name in ["ladder", "walkway"]:
				print("F35: --- throttle on: %s stowed %s" % [name,
						str(spawner.input_value(spawner.record_of(int(uids[name])).get("links", {}), "stowed", 0.0))])
			return true
	return false


# --- liftcheck: the wing's lift and where it acts, at each sweep -----------
# Parked on the pad, the air forces the game's own panel formula would give
# with the jet in still air at 300 m/s, 4 degrees nose up (sea level), summed
# over every aero panel: lift, drag, and the lift centre from the mass centre
# along the nose. The wings are stepped Forward and Back with L3 held.
var _lc_clock := 0.0
var _lc_cam: Camera3D = null
var _perf_sum := 0.0
var _kill_t := 0.0
var _killed := false
var _perf_n := 0
var _perf_t := 0.0
var _lc_done := {}
func _lift_check(delta: float) -> bool:
	_lc_clock += delta
	var t := _lc_clock
	var held := (t > 1.5 and t < 2.8) or (t > 3.2 and t < 4.5) or (t > 12.0 and t < 13.3)
	Gamepad.fake = {L3: 1.0} if held else {}
	# F35_SNAP=t1,t2 with F35_CAM=top or quarter: pictures of the wings from
	# a camera set over the jet (under xvfb with opengl3).
	if OS.get_environment("F35_CAM") != "":
		if _lc_cam == null:
			_lc_cam = Camera3D.new()
			root.add_child(_lc_cam)
			_lc_cam.fov = 40.0
		var f := main_body.global_transform
		var nose := f.basis.z.normalized()
		var side := f.basis.x.normalized()
		var c := f.origin - nose * 1.5
		if OS.get_environment("F35_CAM") == "top":
			_lc_cam.global_position = c + Vector3.UP * 85.0
			_lc_cam.look_at(c, nose)
		else:
			_lc_cam.global_position = c + nose * 30.0 + side * 26.0 + Vector3.UP * 22.0
			_lc_cam.look_at(c, Vector3.UP)
		_lc_cam.make_current()
	for at in OS.get_environment("F35_SNAP").split(",", false):
		if t >= float(at) and t - delta < float(at):
			DirAccess.make_dir_recursive_absolute("/tmp/shots")
			root.get_viewport().get_texture().get_image().save_png("/tmp/shots/f35_wing_%s_%s.png" % [OS.get_environment("F35_CAM"), at])
			print("F35: picture saved at %s: sweep L %s mode %.1f" % [at, _angle("pivot_L"), _out("g_wing_mode", "result")])
	for at in [1.0, 11.5, 19.0]:
		if t >= at and not _lc_done.has(at):
			_lc_done[at] = true
			print("F35: lift check at %.1fs: sweep L %s R %s mode %.1f | %s" % [t, _angle("pivot_L"), _angle("pivot_R"),
					_out("g_wing_mode", "result"), _lift_sum(300.0, 4.0)])
	return t >= 19.5


func _lift_sum(speed: float, aoa_deg: float) -> String:
	var frame := main_body.global_transform
	var nose := frame.basis.z.normalized()
	var up := frame.basis.y.normalized()
	var a := deg_to_rad(aoa_deg)
	var heading := (nose * cos(a) - up * sin(a)).normalized()   # where the jet moves
	var lift_dir := heading.cross(nose.cross(up)).normalized()
	if lift_dir.dot(up) < 0.0:
		lift_dir = -lift_dir
	var mass := 0.0
	var centre := Vector3.ZERO
	for item in spawner.all_bodies():
		var rb := item as RigidBody3D
		mass += rb.mass
		centre += rb.mass * (rb.global_transform * rb.center_of_mass)
	centre /= mass
	var density := 1.225
	var lift := 0.0
	var drag := 0.0
	var moment := 0.0
	var skin_hold := deg_to_rad(Aero.SKIN_HOLD_TO)
	var skin_fade := (PI / 2.0) / (PI / 2.0 - skin_hold)
	for panel in spawner._panels:
		var entry: Variant = spawner._pieces.get(panel[0])
		if entry == null:
			continue
		var body: RigidBody3D = entry["body"]
		var basis := body.global_transform.basis
		var at: Vector3 = body.global_transform.origin + basis * (panel[1] as Vector3)
		var normal: Vector3 = basis * (panel[2] as Vector3)
		var facing: float = heading.dot(normal)
		var sine: float = minf(absf(facing), 1.0)
		var pressure: float = 0.5 * density * speed * speed * float(panel[3])
		var force := Vector3.ZERO
		if not panel[4]:
			force = -heading * (pressure * (0.01 + 2.0 * sine * sine))
		var across: Vector3 = normal - heading * facing
		if across.length_squared() > 0.00000001:
			var angle: float = asin(sine)
			var coefficient: float
			if panel[5]:
				coefficient = minf(4.0 * angle, Aero.SKIN_CL_MAX) if angle <= skin_hold \
						else Aero.SKIN_CL_MAX * sin((PI / 2.0 - angle) * skin_fade)
			else:
				coefficient = lerpf(4.0 * angle, sin(2.0 * angle), smoothstep(deg_to_rad(Aero.STALL_ANGLE - Aero.STALL_BLEND),
						deg_to_rad(Aero.STALL_ANGLE + Aero.STALL_BLEND), angle))
			force += across.normalized() * (-signf(facing) * pressure * coefficient)
		var l := force.dot(lift_dir)
		lift += l
		drag += -force.dot(heading)
		moment += l * (at - centre).dot(nose)
	return "lift %.2f MN drag %.0f kN lift centre %.2f m %s the mass centre" % [lift / 1e6, drag / 1000.0,
			absf(moment / lift), "behind" if moment < 0.0 else "ahead of"]


var _sw_log := 0.0
var _sw_peak := {}
func _watch_sweep(delta: float) -> void:
	var v := main_body.linear_velocity.length()
	var nose := main_body.global_transform.basis.z.normalized()
	var roll_rate := rad_to_deg(absf(main_body.angular_velocity.dot(nose)))
	var key := str(SWEEP[step][2])
	if key.begins_with("full roll"):
		_sw_peak[key] = maxf(float(_sw_peak.get(key, 0.0)), roll_rate)
		_sw_peak[key + " speed"] = v
	_sw_log += delta
	if _sw_log >= 0.5 - 0.0001:
		_sw_log = 0.0
		print("F35: sweep | v %.0f | cmd %.1f L %s R %s mode %.1f | roll rate %.0f deg/s g %.1f | lost %d" % [v,
				_out("g_sweep_cmd", "result"), _angle("pivot_L"), _angle("pivot_R"), _out("g_wing_mode", "result"),
				roll_rate, _out("accel", "acceleration"), lost])
	if step == SWEEP.size() - 1 and clock < delta:
		for k in _sw_peak:
			print("F35: SWEEP %s: %.0f" % [k, float(_sw_peak[k])])
