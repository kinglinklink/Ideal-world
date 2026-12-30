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
##   upscaler       how a smaller 3D view is stretched to the screen: "bilinear",
##                  "fsr1" (AMD FidelityFX 1, sharper) or "fsr2" (FidelityFX 2,
##                  sharpest, does its own edge smoothing, costs more)
##   msaa           edge smoothing: "off", "fxaa" (cheap, a little soft), "smaa"
##                  (about as cheap, sharper; since Build 60), "2x", "4x" or "8x"
##                  (multisample), or "taa" (temporal)
##   shadows        whether the sun casts shadows
##   shadow_distance  how far out shadows reach, in metres
##   ssao           ambient occlusion (the soft shading in corners)
##   glow           the glow round bright lights
##   ultra_extras   the sharpest sun shadows, the best ambient occlusion and the
##                  finest volumetric haze (daylight.gd, set_extras). Until Build 60
##                  it also turned on SSIL and SSR, which are now `gi` and
##                  `reflections`; an older settings file with it on loads with
##                  gi "ssil" and reflections "ssr"
##   gi             bounce light: "off", "ssil" (screen-space, the old Ultra extras),
##                  "sdfgi_half" or "sdfgi" (Godot's SDFGI, Build 61: light bounced
##                  through the ground, towns and roads round you; the light dims
##                  for a moment each time the world shifts, so no preset picks
##                  it). Since Build 60
##   reflections    "off", "probes" (reflection probes in the hangar, town centres
##                  and under bridges), "ssr_half" or "ssr" (and screen-space
##                  reflections at half or full resolution, with a sharper sky)
##   clouds         "flat" (the sky's drifting 2D clouds), "volumetric_low" or
##                  "volumetric" (clouds with depth you can fly through, Build 61)
##   grass          grass and ground clutter near you: "off", "short" (to 40 m),
##                  "medium" (to 80 m) or "long" (to 150 m) (Build 63, grass.gd)
##   wear           worn edges, grime and rain streaks on parts: "off", "light" or
##                  "heavy" (Build 62; shaders/part.gdshader). Off keeps builds
##                  showroom-clean, and rain and snow off them
##   effects        "low", "medium" or "high": particle counts, how many hit marks
##                  stay and how long trails last ("high" is today's effects)
##   dof            depth of field: a light far blur when high up (photo mode
##                  always focuses on what is in the middle)
##   motion_blur    blur on things moving fast on the screen (never the HUD)
##   grading        the game's gentle colour grade (Build 66)
##   heat_haze      shimmer behind exhausts and over lava (Build 66)
##   sun_glare      glow and lens ghosts looking near the sun (Build 66)
##   camera_shake   0 to 100: how hard blasts, recoil and landings shake the
##                  camera (Build 66; not part of the presets)
##   tonemap        how bright light is fitted to the screen: "filmic" (as before)
##                  or "agx" (keeps bright colours from washing out)
##   auto_exposure  the eye adjusts: caves and night open up, the sun dazzles for a
##                  moment as you step out (Build 61)
##   lamp_shadows   the nearest four headlights, street lamps and lit parts cast
##                  shadows (Build 61)
##   settings_version  which build's settings the file holds: missing (before
##                  Build 60) or SETTINGS_VERSION. Lets a later build move a
##                  player's old values on, as Build 60 does for ultra_extras
##   atmosphere     "low" (the haze alone), "medium" (and the sky's scattering)
##                  or "high" (and volumetric haze with sun shafts); daylight.gd
##   texture_quality  "low", "medium" (the ground as before Build 56) or "high"
##                  (close-up ground detail, bumps, rock layers; sharper at an angle)
##   view_distance  how far buildings, towns, roads, lakes and signs are drawn,
##                  50 to 150 (% of their usual distance); see view_distance.gd
##   auto_quality   hold `target_fps` by lowering graphics while slow (auto_quality.gd)
##   target_fps     20 to 240
##   real_cars      highway cars near you that may be real builds at once, 0 to 8
##   birds          the most birds about at once
##   quality        the last quality preset picked ("low" ... "ultra"), or "custom"
##   volume_*       master, effects, machines, ambience and interface volumes, 0 to 100
##   crash_damage   whether hard knocks damage spawned parts
##   structural_failure  whether overloaded parts break (stress.gd)
##   player_damage  whether the character can be hurt
##
## The physics runs 120 steps a second (240 with "physics_240", Build 90), whatever the frame rate.

const Sound = preload("res://scripts/sound.gd")
const Spawner = preload("res://scripts/spawner.gd")
const Stress = preload("res://scripts/stress.gd")
const Player = preload("res://scripts/player.gd")
const Disasters = preload("res://scripts/disasters.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Native = preload("res://scripts/native.gd")
const Logic = preload("res://scripts/logic.gd")
const Blimps = preload("res://scripts/blimps.gd")
const GroundTargets = preload("res://scripts/ground_targets.gd")
const EnemyJets = preload("res://scripts/enemy_jets.gd")
const EnemyFire = preload("res://scripts/enemy_fire.gd")
const Birds = preload("res://scripts/birds.gd")
const Quality = preload("res://scripts/quality.gd")
const AutoQuality = preload("res://scripts/auto_quality.gd")
const ViewDistance = preload("res://scripts/view_distance.gd")
const SurfaceDetail = preload("res://scripts/surface_detail.gd")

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
	"upscaler": "bilinear",
	"msaa": "2x",
	"shadows": true,
	"shadow_distance": 250.0,
	"ssao": true,
	"glow": true,
	"ultra_extras": false,
	"gi": "off",
	"reflections": "ssr_half",
	"clouds": "volumetric_low",
	"grass": "medium",
	"wear": "light",
	"effects": "high",
	"dof": true,
	"motion_blur": false,
	"grading": true,
	"heat_haze": true,
	"sun_glare": true,
	"camera_shake": 50,
	"tonemap": "agx",
	"auto_exposure": true,
	"lamp_shadows": true,
	"settings_version": 3,
	"texture_quality": "high",
	"atmosphere": "medium",
	"view_distance": 100,
	"auto_quality": false,
	"target_fps": 60,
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
	"logic_thread": false,
	"native_kernel": true,
	"hold_frame_rate": false,
	"physics_240": false,
	"blimps": true,
	"ground_targets": true,
	"enemy_jets": true,
	"enemy_fire": true,
	"event_distance": 15,
}
const FREE_STEPS := 8   # physics steps a frame may catch up (project.godot's default)
const HELD_STEPS := 5   # with "Hold the frame rate under load"
const EVENT_DISTANCES := [5, 15, 30, 50]
const MSAA := ["off", "fxaa", "smaa", "2x", "4x", "8x", "taa"]
const UPSCALERS := ["bilinear", "fsr1", "fsr2"]
const TEXTURES := ["low", "medium", "high"]
const ATMOSPHERES := ["low", "medium", "high"]
const TARGETS := [30, 40, 50, 60, 75, 90, 120, 144, 165]
## Build 60's graphics settings, each cheapest first (auto_quality.gd lowers
## them along these lists).
const GI_MODES := ["off", "ssil", "sdfgi_half", "sdfgi"]
const REFLECTIONS := ["off", "probes", "ssr_half", "ssr"]
const CLOUDS := ["flat", "volumetric_low", "volumetric"]
const GRASS := ["off", "short", "medium", "long"]
const GRASS_REACH := {"off": 0.0, "short": 40.0, "medium": 80.0, "long": 150.0}   # metres
const WEAR := ["off", "light", "heavy"]
const EFFECTS := ["low", "medium", "high"]
const TONEMAPS := ["filmic", "agx"]
## The settings file's version (see settings_version at the top).
const SETTINGS_VERSION := 6
## Quality presets (Settings > Display). Low is for a laptop on integrated
## graphics (aim: 40 fps or better), High is the old defaults, Ultra is for a
## strong graphics card. None of them touches the physics or handling.
## Since Build 60 each also sets the new switches (gi to tonemap). Build 61
## raised them for the lighting package: Medium gets reflection probes, AgX
## and auto exposure; High half-size SSR, low volumetric clouds and lamp
## shadows; Ultra volumetric clouds too. Bounce light stays SSIL on Ultra
## and off below: SDFGI is there to pick, but each 1 km world shift
## (origin.gd) makes it build its light again, which dims the picture for a
## moment, so no preset uses it. Low is as it was. Build 62 (package 3) puts light wear on
## Medium and up; Build 63 grass: Medium to 40 m, High 80 m, Ultra 150 m.
## Build 65 effects follow the effects setting. Build 66 (package 5, the
## camera): Medium and up get the colour grade and sun glare; High and
## Ultra heat haze and the far blur high up; Ultra motion blur.
const PRESETS := {
	"low": {"render_scale": 70, "upscaler": "fsr1", "msaa": "fxaa", "shadows": false, "shadow_distance": 150.0,
			"ssao": false, "glow": false, "ultra_extras": false, "texture_quality": "low", "atmosphere": "low", "view_distance": 75, "tree_distance": 1200.0,
			"event_distance": 5, "real_cars": 2, "birds": 60,
			"gi": "off", "reflections": "off", "clouds": "flat", "grass": "off", "wear": "off", "effects": "low",
			"dof": false, "motion_blur": false, "tonemap": "filmic", "auto_exposure": false, "lamp_shadows": false,
			"grading": false, "heat_haze": false, "sun_glare": false},
	"medium": {"render_scale": 85, "upscaler": "fsr1", "msaa": "smaa", "shadows": true, "shadow_distance": 150.0,
			"ssao": false, "glow": true, "ultra_extras": false, "texture_quality": "medium", "atmosphere": "medium", "view_distance": 100, "tree_distance": 2000.0,
			"event_distance": 15, "real_cars": 4, "birds": 110,
			"gi": "off", "reflections": "probes", "clouds": "flat", "grass": "short", "wear": "light", "effects": "medium",
			"dof": false, "motion_blur": false, "tonemap": "agx", "auto_exposure": true, "lamp_shadows": false,
			"grading": true, "heat_haze": false, "sun_glare": true},
	"high": {"render_scale": 100, "upscaler": "bilinear", "msaa": "2x", "shadows": true, "shadow_distance": 250.0,
			"ssao": true, "glow": true, "ultra_extras": false, "texture_quality": "high", "atmosphere": "medium", "view_distance": 100, "tree_distance": 2600.0,
			"event_distance": 15, "real_cars": 8, "birds": 170,
			"gi": "off", "reflections": "ssr_half", "clouds": "volumetric_low", "grass": "medium", "wear": "light", "effects": "high",
			"dof": true, "motion_blur": false, "tonemap": "agx", "auto_exposure": true, "lamp_shadows": true,
			"grading": true, "heat_haze": true, "sun_glare": true},
	# Since Build 59 Ultra uses the room a 3070 Ti has left: volumetric haze,
	# shadows out to 800 m, trees to 5 km and the extras (daylight.gd,
	# set_extras). Low, Medium and High are as they were.
	"ultra": {"render_scale": 100, "upscaler": "bilinear", "msaa": "4x", "shadows": true, "shadow_distance": 800.0,
			"ssao": true, "glow": true, "ultra_extras": true, "texture_quality": "high", "atmosphere": "high", "view_distance": 150, "tree_distance": 5000.0,
			"event_distance": 30, "real_cars": 8, "birds": 170,
			"gi": "ssil", "reflections": "ssr", "clouds": "volumetric", "grass": "long", "wear": "light", "effects": "high",
			"dof": true, "motion_blur": true, "tonemap": "agx", "auto_exposure": true, "lamp_shadows": true,
			"grading": true, "heat_haze": true, "sun_glare": true},
}
## For each setting picked from a list: the list, and what a bad value becomes.
const CHOICES := {
	"gi": [GI_MODES, "off"], "reflections": [REFLECTIONS, "off"], "clouds": [CLOUDS, "flat"],
	"grass": [GRASS, "off"], "wear": [WEAR, "off"], "effects": [EFFECTS, "high"], "tonemap": [TONEMAPS, "filmic"],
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
		var saved: Array = []
		for key in DEFAULTS:
			if file.has_section_key(SECTION, key):
				saved.append(key)
		upgrade(values, file.get_value(SECTION, "settings_version", 1), saved)
	values["frame_cap"] = clampi(int(values["frame_cap"]), 1, 240)
	values["tree_distance"] = clampf(float(values["tree_distance"]), 500.0, 5000.0)
	if not ["vsync", "cap", "unlimited"].has(str(values["frame_mode"])):
		values["frame_mode"] = "vsync"
	if not SKIES.has(str(values["sky"])):
		values["sky"] = "cycle"
	if not MSAA.has(str(values["msaa"])):
		values["msaa"] = "2x"
	if not UPSCALERS.has(str(values["upscaler"])):
		values["upscaler"] = "bilinear"
	if not TEXTURES.has(str(values["texture_quality"])):
		values["texture_quality"] = "high"
	if not ATMOSPHERES.has(str(values["atmosphere"])):
		values["atmosphere"] = "medium"
	for key in CHOICES:
		var choice: Array = CHOICES[key]
		if not (choice[0] as Array).has(str(values[key])):
			values[key] = choice[1]
	for key in ["ultra_extras", "dof", "motion_blur", "auto_exposure", "lamp_shadows", "grading", "heat_haze", "sun_glare"]:
		values[key] = bool(values[key])
	values["settings_version"] = SETTINGS_VERSION
	values["view_distance"] = clampi(int(values["view_distance"]), 50, 150)
	values["camera_shake"] = clampi(int(values["camera_shake"]), 0, 100)
	values["target_fps"] = clampi(int(values["target_fps"]), 20, 240)
	values["auto_quality"] = bool(values["auto_quality"])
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


## What each setting raised by a later build was in the build before, and
## so what an older file holds if its player never touched it: version ->
## {setting: [the value it had on Low, Medium, High and Ultra]}.
const BEFORE := {
	3: {"gi": ["off", "off", "off", "ssil"], "reflections": ["off", "off", "off", "ssr"],
			"clouds": ["flat", "flat", "flat", "flat"], "tonemap": ["filmic", "filmic", "filmic", "filmic"],
			"auto_exposure": [false, false, false, false], "lamp_shadows": [false, false, false, false]},
	4: {"wear": ["off", "off", "off", "off"]},
	5: {"grass": ["off", "off", "off", "off"]},
	6: {"dof": [false, false, false, false], "motion_blur": [false, false, false, false],
			"grading": [false, false, false, false], "heat_haze": [false, false, false, false],
			"sun_glare": [false, false, false, false]},
}


## Moves a settings file written by an older build on to this one's settings.
## `version` is the file's settings_version (1 before Build 60) and `saved`
## the settings the file has. Before Build 60, "Ultra extras" also meant
## SSIL and SSR: a file with it on and no gi or reflections of its own gets
## them, so it looks as it did. When a build raises a preset (BEFORE), a
## player still on that preset gets the new values for the settings they
## left as the preset had them; a setting they changed by hand, or any
## setting of a player on Custom, keeps the look it had.
static func upgrade(values: Dictionary, version: Variant, saved: Array) -> void:
	var from := int(version)
	var preset := str(values.get("quality", "custom"))
	var column := PRESETS.keys().find(preset) if PRESETS.has(preset) else 2
	var named := PRESETS.has(preset) and preset_of_before(values, from, saved) == preset
	# Settings the file is too old to have: what they were in its build.
	for step in BEFORE:
		if from < int(step):
			for key in BEFORE[step]:
				if not saved.has(key):
					values[key] = (BEFORE[step][key] as Array)[column]
	if from < 2 and bool(values.get("ultra_extras", false)):
		if not saved.has("gi"):
			values["gi"] = "ssil"
		if not saved.has("reflections"):
			values["reflections"] = "ssr"
	# Still on a preset: what that preset is now, for what wasn't changed.
	if named:
		for step in BEFORE:
			if from < int(step):
				for key in BEFORE[step]:
					if str(values[key]) == str((BEFORE[step][key] as Array)[column]):
						values[key] = PRESETS[preset][key]


## Whether `values` still match the preset they were saved under, as that
## preset was in the file's version (before any BEFORE step after it).
## Settings the file doesn't have (`saved` lists those it has) don't count.
static func preset_of_before(values: Dictionary, from: int, saved: Array) -> String:
	var preset := str(values.get("quality", "custom"))
	if not PRESETS.has(preset):
		return "custom"
	var index := PRESETS.keys().find(preset)
	for key in PRESETS[preset]:
		var want: Variant = PRESETS[preset][key]
		for step in BEFORE:
			if from < int(step) and (BEFORE[step] as Dictionary).has(key):
				want = ((BEFORE[step] as Dictionary)[key] as Array)[index]
				break
		if key == "msaa" and preset == "medium" and from < 2 and str(values.get(key)) == "2x":
			continue   # Medium's edge smoothing until Build 60
		if saved.has(key) and str(values[key]) != str(want):
			return "custom"
	return preset


static func save_settings(values: Dictionary) -> void:
	var file := ConfigFile.new()
	for key in DEFAULTS:
		file.set_value(SECTION, key, values.get(key, DEFAULTS[key]))
	file.save(PATH)


## The settings last put into effect: the player's own, less whatever auto
## mode (auto_quality.gd) has lowered. Never saved.
static var in_effect: Dictionary = {}
## The ground shader's detail level last set (0 Low, 1 Medium, 2 High).
static var texture_level := 2


## Puts the settings into effect, every one of them mid-game, with no
## restart. `forest` is forest.gd, or null. With auto mode on, its caps go
## on top of `values` (which stay as the player chose them).
static func apply(chosen: Dictionary, forest: Node) -> void:
	AutoQuality.configure(bool(chosen.get("auto_quality", false)), int(chosen.get("target_fps", 60)))
	var values: Dictionary = AutoQuality.capped(chosen)
	in_effect = values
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
	root.scaling_3d_scale = float(values["render_scale"]) / 100.0
	var upscaler := str(values.get("upscaler", "bilinear"))
	if root.scaling_3d_scale >= 0.999 and upscaler != "fsr2":
		upscaler = "bilinear"   # nothing to stretch; FSR 2 still smooths edges at full size
	root.scaling_3d_mode = {"bilinear": Viewport.SCALING_3D_MODE_BILINEAR, "fsr1": Viewport.SCALING_3D_MODE_FSR,
			"fsr2": Viewport.SCALING_3D_MODE_FSR2}.get(upscaler, Viewport.SCALING_3D_MODE_BILINEAR)
	root.fsr_sharpness = 0.2
	var aa := str(values["msaa"])
	root.msaa_3d = {"2x": Viewport.MSAA_2X, "4x": Viewport.MSAA_4X, "8x": Viewport.MSAA_8X}.get(aa, Viewport.MSAA_DISABLED)
	root.screen_space_aa = {"fxaa": Viewport.SCREEN_SPACE_AA_FXAA, "smaa": Viewport.SCREEN_SPACE_AA_SMAA}.get(aa,
			Viewport.SCREEN_SPACE_AA_DISABLED)
	root.use_taa = aa == "taa" and upscaler != "fsr2"   # FSR 2 does its own
	# Texture quality: how sharp textures stay at a slant, and how much
	# detail the ground shader draws (terrain.gdshader, texture_detail).
	var detail := maxi(TEXTURES.find(str(values.get("texture_quality", "high"))), 0)
	root.anisotropic_filtering_level = [Viewport.ANISOTROPY_2X, Viewport.ANISOTROPY_4X,
			Viewport.ANISOTROPY_16X][detail]
	root.texture_mipmap_bias = [0.5, 0.0, -0.25][detail]
	RenderingServer.global_shader_parameter_set("texture_detail", float(detail))
	texture_level = detail
	SurfaceDetail.set_high(detail == 2)
	ViewDistance.share = float(values.get("view_distance", 100)) / 100.0
	Sound.apply_volumes(values)
	Spawner.crash_damage = bool(values["crash_damage"])
	Stress.failure = bool(values["structural_failure"])
	Player.damage_enabled = bool(values["player_damage"])
	Disasters.random_events = bool(values["random_disasters"])
	Traffic.enabled = bool(values["traffic"])
	Quality.real_cars = int(values["real_cars"])
	Birds.max_birds = int(values["birds"])
	Traffic.busy = bool(values["high_traffic"])
	Logic.own_thread = bool(values["logic_thread"])
	Native.enabled = bool(values.get("native_kernel", true))
	# Hold the frame rate under load (Build 69): a long frame makes the next
	# one run more physics steps, so past a point the frame rate falls away.
	# With this on, at most 5 steps a frame (not 8): the world runs a little
	# slower for a moment instead.
	Engine.max_physics_steps_per_frame = HELD_STEPS if bool(values.get("hold_frame_rate", false)) else FREE_STEPS
	# Physics runs 120 steps a second (Build 90; project.godot), or 240 as
	# before with this on, to compare: each second's physics and machines
	# cost about twice as much at 240. Jolt's own settings for 120 (project.
	# godot: push-apart share 0.1, 40 velocity and 10 position passes a step,
	# contacts looked for 0.5 cm ahead) stay either way: Jolt reads them only
	# when the game starts. 240 had 0.2, 20, 5 and 2 cm before.
	Engine.physics_ticks_per_second = 240 if bool(values.get("physics_240", false)) else 120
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
