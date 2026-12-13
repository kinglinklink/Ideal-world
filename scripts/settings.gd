extends RefCounted
## The player's settings, kept in user://settings.cfg between runs.
##
##   frame_mode     "vsync"     frames wait for the screen (the default)
##                  "cap"       at most `frame_cap` frames a second
##                  "unlimited" as many frames as the computer can draw
##   frame_cap      1 to 240
##   tree_distance  how far away trees are drawn, in metres
##   show_fps       show frames per second beside the speed
##   sky            "cycle" (day and night), "day" or "night"
##   render_scale   the share of full resolution the 3D view is drawn at, 50 to 100 (%)
##   msaa           edge smoothing: "off", "2x" or "4x"
##   shadows        whether the sun casts shadows
##   shadow_distance  how far out shadows reach, in metres
##   ssao           ambient occlusion (with shadows on)
##   glow           the glow round bright lights
##   real_cars      highway cars near you that may be real builds at once, 0 to 8
##   birds          the most birds about at once
##   quality        the last quality preset picked ("low" ... "ultra"), or "custom"
##   volume_*       master, effects, machines, ambience and interface volumes, 0 to 100
##   crash_damage   whether hard knocks damage spawned parts
##   structural_failure  whether overloaded parts break (stress.gd)
##   player_damage  whether the character can be hurt
##
## The physics always runs 240 steps a second, whatever the frame rate.

const Sound = preload("res://scripts/sound.gd")
const Spawner = preload("res://scripts/spawner.gd")
const Stress = preload("res://scripts/stress.gd")
const Player = preload("res://scripts/player.gd")
const Disasters = preload("res://scripts/disasters.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Blimps = preload("res://scripts/blimps.gd")
const GroundTargets = preload("res://scripts/ground_targets.gd")
const EnemyJets = preload("res://scripts/enemy_jets.gd")
const EnemyFire = preload("res://scripts/enemy_fire.gd")
const Birds = preload("res://scripts/birds.gd")
const Quality = preload("res://scripts/quality.gd")

const PATH := "user://settings.cfg"
const SKIES := ["cycle", "day", "night"]
const SECTION := "settings"
const DEFAULTS := {
	"frame_mode": "vsync",
	"frame_cap": 60,
	"tree_distance": 2600.0,
	"show_fps": true,
	"sky": "cycle",
	"render_scale": 100,
	"msaa": "2x",
	"shadows": true,
	"shadow_distance": 250.0,
	"ssao": true,
	"glow": true,
	"real_cars": 8,
	"birds": 170,
	"quality": "high",
	"volume_master": 80,
	"volume_effects": 80,
	"volume_machines": 80,
	"volume_ambience": 70,
	"volume_interface": 60,
	"crash_damage": true,
	"structural_failure": true,
	"player_damage": true,
	"random_disasters": true,
	"traffic": true,
	"high_traffic": false,
	"blimps": true,
	"ground_targets": true,
	"enemy_jets": true,
	"enemy_fire": true,
	"event_distance": 15,
}
const EVENT_DISTANCES := [5, 15, 30, 50]
const MSAA := ["off", "2x", "4x"]
## Quality presets (Settings > Display). Low is for a laptop on integrated
## graphics (aim: 40 fps or better), High is the old defaults, Ultra is for a
## strong graphics card. None of them touches the physics or handling.
const PRESETS := {
	"low": {"render_scale": 70, "msaa": "off", "shadows": false, "shadow_distance": 150.0, "ssao": false,
			"glow": false, "tree_distance": 1200.0, "event_distance": 5, "real_cars": 2, "birds": 60},
	"medium": {"render_scale": 85, "msaa": "2x", "shadows": true, "shadow_distance": 150.0, "ssao": false,
			"glow": true, "tree_distance": 2000.0, "event_distance": 15, "real_cars": 4, "birds": 110},
	"high": {"render_scale": 100, "msaa": "2x", "shadows": true, "shadow_distance": 250.0, "ssao": true,
			"glow": true, "tree_distance": 2600.0, "event_distance": 15, "real_cars": 8, "birds": 170},
	"ultra": {"render_scale": 100, "msaa": "4x", "shadows": true, "shadow_distance": 500.0, "ssao": true,
			"glow": true, "tree_distance": 4000.0, "event_distance": 30, "real_cars": 8, "birds": 170},
}


## Sets the display settings of a quality preset into `values`.
static func use_preset(values: Dictionary, name: String) -> void:
	if not PRESETS.has(name):
		return
	var preset: Dictionary = PRESETS[name]
	for key in preset:
		values[key] = preset[key]
	values["quality"] = name


## The preset `values` match, or "custom" once any of its settings has been changed by hand.
static func preset_of(values: Dictionary) -> String:
	for name in PRESETS:
		var preset: Dictionary = PRESETS[name]
		var same := true
		for key in preset:
			if str(values.get(key)) != str(preset[key]):
				same = false
				break
		if same:
			return name
	return "custom"


static func load_settings() -> Dictionary:
	var values: Dictionary = DEFAULTS.duplicate()
	var file := ConfigFile.new()
	if file.load(PATH) == OK:
		for key in DEFAULTS:
			values[key] = file.get_value(SECTION, key, DEFAULTS[key])
	values["frame_cap"] = clampi(int(values["frame_cap"]), 1, 240)
	values["tree_distance"] = clampf(float(values["tree_distance"]), 500.0, 5000.0)
	if not ["vsync", "cap", "unlimited"].has(str(values["frame_mode"])):
		values["frame_mode"] = "vsync"
	if not SKIES.has(str(values["sky"])):
		values["sky"] = "cycle"
	if not MSAA.has(str(values["msaa"])):
		values["msaa"] = "2x"
	values["render_scale"] = clampi(int(values["render_scale"]), 50, 100)
	values["shadow_distance"] = clampf(float(values["shadow_distance"]), 50.0, 1000.0)
	values["real_cars"] = clampi(int(values["real_cars"]), 0, 8)
	values["birds"] = clampi(int(values["birds"]), 0, Birds.MAX_BIRDS)
	if not PRESETS.has(str(values["quality"])):
		values["quality"] = "custom"
	if not EVENT_DISTANCES.has(int(values["event_distance"])):
		values["event_distance"] = 15
	for key in ["volume_master", "volume_effects", "volume_machines", "volume_ambience", "volume_interface"]:
		values[key] = clampi(int(values[key]), 0, 100)
	return values


static func save_settings(values: Dictionary) -> void:
	var file := ConfigFile.new()
	for key in DEFAULTS:
		file.set_value(SECTION, key, values.get(key, DEFAULTS[key]))
	file.save(PATH)


## Puts the settings into effect. `forest` is forest.gd, or null.
static func apply(values: Dictionary, forest: Node) -> void:
	match str(values["frame_mode"]):
		"vsync":
			# Adaptive: in step with the screen while the game keeps up, and
			# straight out when a frame runs late, rather than waiting for the
			# next refresh (which would drop 50 fps to 30). Plain VSync where
			# the driver can't.
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ADAPTIVE)
			Engine.max_fps = 0
		"cap":
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
			Engine.max_fps = int(values["frame_cap"])
		_:
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
			Engine.max_fps = 0
	if forest != null:
		forest.set_draw_distance(float(values["tree_distance"]))
	var root := (Engine.get_main_loop() as SceneTree).root
	root.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	root.scaling_3d_scale = float(values["render_scale"]) / 100.0
	root.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][MSAA.find(str(values["msaa"]))]
	Sound.apply_volumes(values)
	Spawner.crash_damage = bool(values["crash_damage"])
	Stress.failure = bool(values["structural_failure"])
	Player.damage_enabled = bool(values["player_damage"])
	Disasters.random_events = bool(values["random_disasters"])
	Traffic.enabled = bool(values["traffic"])
	Quality.real_cars = int(values["real_cars"])
	Birds.max_birds = int(values["birds"])
	Traffic.busy = bool(values["high_traffic"])
	Blimps.enabled = bool(values["blimps"])
	GroundTargets.enabled = bool(values["ground_targets"])
	EnemyJets.enabled = bool(values["enemy_jets"])
	EnemyFire.enabled = bool(values["enemy_fire"])
	# Scripted runs (the tests and screenshot plans in tools/) start with the
	# enemies off, so nothing shoots at the builds they fly; a test that wants
	# them turns them on.
	if Engine.get_main_loop() != null and Engine.get_main_loop().get_script() != null:
		EnemyJets.enabled = false
		EnemyFire.enabled = false
	Disasters.event_distance = float(int(values["event_distance"])) * 1000.0
