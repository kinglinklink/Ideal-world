extends Node
## Auto quality (Settings > Display): holds a frame rate you pick by
## lowering the graphics a step at a time while the game runs slow, and
## raising them again once there is room to spare. Since Build 60 the first
## steps give up the newest effects, cheapest to lose first (motion blur,
## depth of field, clouds, grass, bounce light, reflections), before the
## resolution.
##
## Your own settings are the ceiling: auto mode only ever lowers things
## from them, never above, and never saves what it does, so turning it off
## puts back exactly what you chose. Each step caps one setting (resolution
## first, because it costs the least to look at); a step that would change
## nothing with your settings is skipped. Physics, handling and traffic
## rules never change.
##
## It measures the frame rate over one-second windows. Two slow windows in
## a row lower it a step; five with room to spare raise it a step. When the
## frame rate is held by VSync or a frame limit it cannot run faster than
## the target, so it judges the room to spare by how long each frame's work
## took instead. A step that is raised and then has to come straight back
## down waits longer each time before it is tried again.

const Settings = preload("res://scripts/settings.gd")

## The steps, in order. Each caps settings at a value (lower is cheaper);
## "names" is what the settings window shows for that step.
const STEPS := [
	{"name": "no motion blur", "motion_blur": false},
	{"name": "no depth of field", "dof": false},
	{"name": "no heat haze", "heat_haze": false},
	{"name": "effects to medium", "effects": "medium"},
	{"name": "clouds to low", "clouds": "volumetric_low"},
	{"name": "no wear on parts", "wear": "off"},
	{"name": "grass to 40 m", "grass": "short"},
	{"name": "bounce light at half resolution", "gi": "sdfgi_half"},
	{"name": "reflections from probes only", "reflections": "probes"},
	{"name": "bounce light from the screen (SSIL)", "gi": "ssil"},
	{"name": "resolution 90%, no SSIL, plainer shadows", "render_scale": 90, "gi": "off", "ultra_extras": false},
	{"name": "no ambient occlusion", "ssao": false},
	{"name": "resolution 80%", "render_scale": 80},
	{"name": "no volumetric haze", "atmosphere": "medium"},
	{"name": "shadows to 150 m, no lamp shadows", "shadow_distance": 150.0, "lamp_shadows": false},
	{"name": "edge smoothing 2×", "msaa": "2x"},
	{"name": "resolution 70%", "render_scale": 70},
	{"name": "trees to 1.5 km", "tree_distance": 1500.0},
	{"name": "view distance 75%", "view_distance": 75},
	{"name": "no grass", "grass": "off"},
	{"name": "effects to low", "effects": "low"},
	{"name": "4 real cars, fewer birds", "real_cars": 4, "birds": 110},
	{"name": "edge smoothing FXAA", "msaa": "fxaa"},
	{"name": "resolution 60%", "render_scale": 60},
	{"name": "no shadows", "shadows": false},
	{"name": "low textures, no glow", "texture_quality": "low", "glow": false},
	{"name": "2 real cars, trees to 1 km", "real_cars": 2, "birds": 60, "tree_distance": 1000.0},
	{"name": "resolution 50%", "render_scale": 50},
]
## Cheapest first, for the settings that are picked from a list.
const AA_ORDER := ["off", "fxaa", "smaa", "2x", "taa", "4x", "8x"]
const TEXTURE_ORDER := ["low", "medium", "high"]
const ATMOSPHERE_ORDER := ["low", "medium", "high"]
const ORDERS := {
	"msaa": AA_ORDER, "texture_quality": TEXTURE_ORDER, "atmosphere": ATMOSPHERE_ORDER,
	"gi": Settings.GI_MODES, "reflections": Settings.REFLECTIONS, "clouds": Settings.CLOUDS, "grass": Settings.GRASS,
	"wear": Settings.WEAR, "effects": Settings.EFFECTS,
}

const WINDOW := 1.0          # seconds a measurement covers
const SLOW_WINDOWS := 2      # slow windows in a row before a step down
const SPARE_WINDOWS := 5     # windows with room to spare before a step up
const SLOW := 0.9            # under 90% of the target is slow
const SPARE_FPS := 1.2       # 20% over the target is room to spare
const SPARE_WORK := 0.7      # frame work under 70% of the target's frame time is room to spare
const HITCH := 0.25          # a window with a frame longer than this (loading, a jump) is not counted
const SETTLE := 2.0          # seconds after a change before measuring again
const BACKOFF_START := 30.0  # seconds before trying again a step that failed

static var enabled := false
static var target_fps := 60
static var level := 0        # how many steps are in effect
static var instance: Node = null

var panel: Node = null       # settings_panel.gd: reapply() puts the capped settings into effect
var _slow := 0
var _spare := 0
var _frames := 0
var _started := 0            # usec, start of this window
var _last := 0               # usec, last frame
var _longest := 0.0
var _work_ms := 0.0          # summed over the window
var _settle := 0.0
var _raised_at := -1000.0    # seconds, when it last stepped up
var _backoff := BACKOFF_START
var _blocked_until := 0.0
var _measuring := false


func _ready() -> void:
	instance = self
	process_mode = Node.PROCESS_MODE_ALWAYS
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)


func _exit_tree() -> void:
	if instance == self:
		instance = null


## The settings `values` with the first `steps` steps' caps put on them.
static func capped(values: Dictionary, steps: int = -1) -> Dictionary:
	if steps < 0:
		steps = level if enabled else 0
	var result: Dictionary = values.duplicate()
	for i in mini(steps, STEPS.size()):
		var step: Dictionary = STEPS[i]
		for key in step:
			if key == "name":
				continue
			result[key] = _lower(key, result.get(key), step[key])
	return result


static func _lower(key: String, have: Variant, cap: Variant) -> Variant:
	if have == null:
		return cap
	if ORDERS.has(key):
		var order: Array = ORDERS[key]
		return cap if order.find(str(cap)) < order.find(str(have)) else have
	if cap is bool:
		return bool(have) and bool(cap)
	if cap is int:
		return mini(int(have), int(cap))
	return minf(float(have), float(cap))


## What auto mode has lowered, for the settings window and the F3 overlay.
## Steps that changed nothing with your settings (an effect you already had
## off) are left out of the list and the count.
static func status_text() -> String:
	if not enabled:
		return "off"
	if level == 0:
		return "holding %d fps at your settings" % target_fps
	var values: Dictionary = Settings.DEFAULTS
	if instance != null and instance.panel != null:
		values = instance.panel.values
	var names := PackedStringArray()
	for i in level:
		if capped(values, i + 1) != capped(values, i):
			names.append(str(STEPS[i]["name"]))
	return "holding %d fps, lowered %d step%s: %s" % [target_fps, names.size(), "" if names.size() == 1 else "s", ", ".join(names)]


## The frame rate it aims for: the target, or less when VSync or a frame
## limit keeps the game from reaching it. Also whether frames are held back.
static func aim(values: Dictionary) -> Array:
	var aim_fps := float(target_fps)
	var held := false
	match str(values.get("frame_mode", "vsync")):
		"vsync":
			var refresh := DisplayServer.screen_get_refresh_rate()
			if refresh <= 1.0:
				refresh = 60.0
			if aim_fps >= refresh * 0.97:
				aim_fps = refresh
				held = true
		"cap":
			var cap := float(values.get("frame_cap", 60))
			if aim_fps >= cap * 0.97:
				aim_fps = cap
				held = true
	return [aim_fps, held]


## Turns auto mode on or off and sets its target (from Settings.apply).
static func configure(on: bool, fps: int) -> void:
	if on != enabled or fps != target_fps:
		level = 0 if not on else level
		if instance != null:
			instance.call("_restart")
	enabled = on
	target_fps = clampi(fps, 20, 240)


func _restart() -> void:
	_slow = 0
	_spare = 0
	_measuring = false
	_settle = SETTLE
	_backoff = BACKOFF_START
	_blocked_until = 0.0


func _process(delta: float) -> void:
	if not enabled or get_tree().paused:
		_measuring = false
		return
	var now := Time.get_ticks_usec()
	if _settle > 0.0:
		_settle -= delta
		_measuring = false
		return
	if not _measuring:
		_measuring = true
		_started = now
		_last = now
		_frames = 0
		_longest = 0.0
		_work_ms = 0.0
		return
	var frame := float(now - _last) / 1000000.0
	_last = now
	_frames += 1
	_longest = maxf(_longest, frame)
	_work_ms += _frame_work_ms()
	var span := float(now - _started) / 1000000.0
	if span < WINDOW:
		return
	_measuring = false
	if _longest > HITCH or _frames == 0:
		return
	judge(float(_frames) / span, _work_ms / float(_frames))


## How long this frame's work took in milliseconds: the game's own scripts,
## the physics steps it ran, and drawing (the GPU's time when longer).
func _frame_work_ms() -> float:
	var rid := get_viewport().get_viewport_rid()
	var cpu := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	cpu += RenderingServer.viewport_get_measured_render_time_cpu(rid) + RenderingServer.get_frame_setup_time_cpu()
	var physics := Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	var steps_per_frame := float(Engine.physics_ticks_per_second) / maxf(Engine.get_frames_per_second(), 1.0)
	cpu += physics * steps_per_frame
	var gpu := RenderingServer.viewport_get_measured_render_time_gpu(rid)
	return maxf(cpu, gpu)


## Decides on one window's measurement: steps down, up or stays. Returns -1,
## 1 or 0. The tests call this directly with made-up numbers.
func judge(fps: float, work_ms: float) -> int:
	var values: Dictionary = panel.values if panel != null else Settings.DEFAULTS
	var aimed: Array = aim(values)
	var aim_fps: float = aimed[0]
	var held: bool = aimed[1]
	var seconds := Time.get_ticks_msec() / 1000.0
	if fps < aim_fps * SLOW:
		_spare = 0
		_slow += 1
		if _slow >= SLOW_WINDOWS:
			_slow = 0
			if seconds - _raised_at < 15.0:
				# The step it just raised was too much: wait longer before trying it again.
				_blocked_until = seconds + _backoff
				_backoff = minf(_backoff * 2.0, 240.0)
			return -1 if _step(1, values) else 0
		return 0
	_slow = 0
	var spare := work_ms < SPARE_WORK * 1000.0 / aim_fps if held else fps > aim_fps * SPARE_FPS
	if not spare or level == 0 or seconds < _blocked_until:
		_spare = 0
		return 0
	_spare += 1
	if _spare < SPARE_WINDOWS:
		return 0
	_spare = 0
	_raised_at = seconds
	return 1 if _step(-1, values) else 0


## Moves `direction` steps, skipping any step that would change nothing
## with these settings. Returns whether anything changed.
func _step(direction: int, values: Dictionary) -> bool:
	var before := capped(values, level)
	var next := level
	while true:
		next += direction
		if next < 0 or next > STEPS.size():
			return false
		if capped(values, next) != before:
			break
	if direction < 0:
		# Back down to the lowest level that gives the same settings.
		while next > 0 and capped(values, next - 1) == capped(values, next):
			next -= 1
	level = next
	_settle = SETTLE
	_slow = 0
	_spare = 0
	if panel != null:
		panel.call("reapply")
	return true
