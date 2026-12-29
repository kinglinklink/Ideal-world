extends PanelContainer
## The settings window, opened from the Settings button at the top of the
## screen, the pause menu or the title screen. Four tabs: Display, Sound,
## World and Controls. Every change applies at once and is saved for next
## time. It works while the game is paused.

const Native = preload("res://scripts/native.gd")
const Settings = preload("res://scripts/settings.gd")
const Sound = preload("res://scripts/sound.gd")
const Birds = preload("res://scripts/birds.gd")
const AutoQuality = preload("res://scripts/auto_quality.gd")

signal changed(values: Dictionary)
signal jump_time(fraction: float)   # 0 sunrise, 0.25 noon, 0.5 sunset, 0.75 midnight
signal closed

const MODES := ["vsync", "cap", "unlimited"]
const VOLUMES := [
	["volume_master", "Master"], ["volume_effects", "Effects"], ["volume_machines", "Machines"],
	["volume_ambience", "Wind and nature"], ["volume_interface", "Clicks"],
]
const CONTROLS := [
	"Walking",
	"  W A S D        walk (or swim)          Shift   run",
	"  Space          jump, swim up, or stand up from a seat",
	"  E              sit in the nearest seat",
	"  Scroll         zoom from first person out to third person",
	"  Right mouse    hold to turn the camera",
	"  Esc            free the cursor (first person); again for the pause menu",
	"  P              back to the hangar         M   full map",
	"  E              also talks to race hosts and cargo agents at airports",
	"",
	"Building",
	"  1 to 6         Place, Delete, Config, Transform, Paint, Scale (again to put away)",
	"  7              sub-assemblies: save a selection, drag one onto your build",
	"  G              grab the selection and carry it onto another part (Esc puts it back)",
	"  Left click     use the tool               R / T / Y   turn 90° about X / Y / Z",
	"  Ctrl+Z / Ctrl+Y   undo / redo",
	"  Transform: Shift+click add, arrows and Page Up/Down move,",
	"             Ctrl+C / X / V copy, cut, paste, Ctrl+Shift+V paste in place,",
	"             Ctrl+A select all, Delete remove",
	"  Config: Shift+C / Shift+V copy and paste a part's size and settings",
	"  Enter          Spawn, or back to Build",
	"",
	"Spawned",
	"  Keys you bind in input blocks work while you sit in a seat.",
	"  0              replay the last 30 seconds (Space or Esc skips)",
	"  9              stress view: parts coloured by load, blue to red",
	"  8              inspector: signals, shaft speeds and torque, fluid flow on the build",
	"  Left click     fires hit-scan guns at the crosshair",
	"",
	"Anywhere",
	"  C              camera (wheel zoom, F filter, click: photo)   B   bird guide",
	"  J              mission board            L   failure log      F3   performance",
	"  F              refuel, at a pump",
	"  Hover the mouse over a bird for a close-up",
	"  F1 or the Guide button: what every part does.",
]

var values: Dictionary = {}
var _forest: Node = null
var _events: OptionButton
var _mode: OptionButton
var _cap: SpinBox
var _scale: HSlider
var _scale_label: Label
var _msaa: OptionButton
var _shadows: CheckBox
var _quality_label: Label
var _trees: HSlider
var _trees_label: Label
var _fps: CheckBox
var _auto: CheckBox
var _target: OptionButton
var _auto_label: Label
var _upscaler: OptionButton
var _textures: OptionButton
var _atmosphere: OptionButton
var _shadow_reach: HSlider
var _shadow_label: Label
var _view: HSlider
var _shake: HSlider
var _shake_label: Label
var _view_label: Label
var _cars: HSlider
var _cars_label: Label
var _birds: HSlider
var _birds_label: Label
var _auto_timer := 0.0
var _sky: OptionButton
var _crash: CheckBox
var _checks: Dictionary = {}   # setting key -> CheckBox, for the simple on/off settings
var _choices: Dictionary = {}  # setting key -> [OptionButton, its values], for Build 60's list settings
var _volume_sliders: Dictionary = {}
var _volume_labels: Dictionary = {}


func setup(forest: Node) -> void:
	_forest = forest
	values = Settings.load_settings()
	Settings.apply(values, _forest)
	_build()
	_show_values()


func _build() -> void:
	visible = false
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(600, 560)
	visibility_changed.connect(func() -> void:
		if not visible:
			closed.emit())
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	add_child(column)

	var title := Label.new()
	title.text = "Settings"
	title.add_theme_font_size_override("font_size", 22)
	column.add_child(title)

	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.focus_mode = Control.FOCUS_NONE
	column.add_child(tabs)

	# --- Display ---
	# Every setting here takes effect at once, mid-flight included.
	var display := _page(tabs, "Display")
	var presets := HBoxContainer.new()
	display.add_child(presets)
	presets.add_child(_caption("Quality"))
	for pair in [["low", "Low"], ["medium", "Medium"], ["high", "High"], ["ultra", "Ultra"]]:
		var key: String = pair[0]
		var button := _small_button(str(pair[1]))
		button.pressed.connect(func() -> void:
			Settings.use_preset(values, key)
			_commit())
		presets.add_child(button)
	_quality_label = Label.new()
	presets.add_child(_quality_label)

	var auto_row := _row(display, "Auto quality")
	_auto = CheckBox.new()
	_auto.text = "Hold"
	_auto.focus_mode = Control.FOCUS_NONE
	_auto.toggled.connect(func(on: bool) -> void:
		values["auto_quality"] = on
		_commit())
	auto_row.add_child(_auto)
	_target = OptionButton.new()
	_target.focus_mode = Control.FOCUS_NONE
	for fps in Settings.TARGETS:
		_target.add_item("%d fps" % int(fps))
	_target.item_selected.connect(func(index: int) -> void:
		values["target_fps"] = Settings.TARGETS[clampi(index, 0, Settings.TARGETS.size() - 1)]
		_commit())
	auto_row.add_child(_target)
	_auto_label = _note("")
	_auto_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_auto_label.custom_minimum_size = Vector2(500, 0)
	display.add_child(_auto_label)

	var frame_row := _row(display, "Frame rate")
	_mode = OptionButton.new()
	_mode.focus_mode = Control.FOCUS_NONE
	_mode.add_item("VSync (adaptive)")
	_mode.add_item("Limit to")
	_mode.add_item("Unlimited")
	_mode.item_selected.connect(_on_mode)
	frame_row.add_child(_mode)
	_cap = SpinBox.new()
	_cap.min_value = 1
	_cap.max_value = 240
	_cap.step = 1
	_cap.suffix = "fps"
	_cap.value_changed.connect(_on_cap)
	frame_row.add_child(_cap)

	var scale_row := _row(display, "Resolution")
	_scale = _slider(50, 100, 5)
	_scale.value_changed.connect(func(value: float) -> void:
		values["render_scale"] = int(value)
		_commit())
	scale_row.add_child(_scale)
	_scale_label = Label.new()
	scale_row.add_child(_scale_label)

	var upscale_row := _row(display, "Upscaling")
	_upscaler = OptionButton.new()
	_upscaler.focus_mode = Control.FOCUS_NONE
	for option in ["Bilinear", "FSR 1 (sharper)", "FSR 2 (sharpest)"]:
		_upscaler.add_item(option)
	_upscaler.item_selected.connect(func(index: int) -> void:
		values["upscaler"] = Settings.UPSCALERS[clampi(index, 0, Settings.UPSCALERS.size() - 1)]
		_commit())
	upscale_row.add_child(_upscaler)

	var msaa_row := _row(display, "Edge smoothing")
	_msaa = OptionButton.new()
	_msaa.focus_mode = Control.FOCUS_NONE
	for option in ["Off", "FXAA (cheap)", "SMAA (cheap, sharper)", "MSAA 2×", "MSAA 4×", "MSAA 8×", "TAA"]:
		_msaa.add_item(option)
	_msaa.item_selected.connect(func(index: int) -> void:
		values["msaa"] = Settings.MSAA[clampi(index, 0, Settings.MSAA.size() - 1)]
		_commit())
	msaa_row.add_child(_msaa)

	var texture_row := _row(display, "Textures")
	_textures = OptionButton.new()
	_textures.focus_mode = Control.FOCUS_NONE
	for option in ["Low", "Medium", "High"]:
		_textures.add_item(option)
	_textures.item_selected.connect(func(index: int) -> void:
		values["texture_quality"] = Settings.TEXTURES[clampi(index, 0, 2)]
		_commit())
	_textures.tooltip_text = "The ground's detail, and the parts' pictures: Low the small set, Medium and up the\n" \
			+ "detailed set with its bumps and shine (about 110 MB of video memory), High finer bumps close up."
	texture_row.add_child(_textures)

	_shadows = CheckBox.new()
	_shadows.text = "Shadows"
	_shadows.focus_mode = Control.FOCUS_NONE
	_shadows.toggled.connect(func(on: bool) -> void:
		values["shadows"] = on
		_commit())
	var shadow_row := _row(display, "Shadow reach")
	_shadow_reach = _slider(50, 1000, 25)
	_shadow_reach.value_changed.connect(func(value: float) -> void:
		values["shadow_distance"] = value
		_commit())
	shadow_row.add_child(_shadow_reach)
	_shadow_label = Label.new()
	shadow_row.add_child(_shadow_label)
	shadow_row.add_child(_shadows)

	_heading(display, "Lighting")
	var light_row := _row(display, "Light")
	_check(light_row, "ssao", "Ambient occlusion")
	_check(light_row, "glow", "Glow")
	_check(light_row, "ultra_extras", "Sharpest shadows and haze")

	# Build 60: a switch for each new effect, grouped by what it draws. Each
	# note says what it costs. Auto quality gives these up first.
	_choice(display, "Bounce light", "gi", ["Off", "Screen-space (SSIL)", "SDFGI, half resolution", "SDFGI"],
			"Light bouncing into shade. SDFGI costs the most frames, and dims for a moment every km you travel.")
	_choice(display, "Reflections", "reflections", ["Off", "Probes only", "Screen-space, half resolution", "Screen-space (SSR)"],
			"Sky and world in water and metal. Half resolution costs about half as much.")
	_choice(display, "Tonemap", "tonemap", ["Filmic (as before)", "AgX (truer bright colours)"],
			"How bright light fits the screen. Costs nothing.")
	var eye_row := _row(display, "")
	_check(eye_row, "auto_exposure", "Auto exposure")
	_check(eye_row, "lamp_shadows", "Lamp shadows (nearest 4)")
	display.add_child(_note("Auto exposure lets caves and night open up; costs almost nothing. Lamp shadows cost a little each."))
	_heading(display, "Sky")
	_choice(display, "Clouds", "clouds", ["Flat", "Volumetric, low", "Volumetric"],
			"Clouds with depth you can fly through. Volumetric costs the most frames; low about half.")
	var atmosphere_row := _row(display, "Atmosphere")
	_atmosphere = OptionButton.new()
	_atmosphere.focus_mode = Control.FOCUS_NONE
	for option in ["Low (haze only)", "Medium (sky scattering)", "High (volumetric haze, costs more)"]:
		_atmosphere.add_item(option)
	_atmosphere.item_selected.connect(func(index: int) -> void:
		values["atmosphere"] = Settings.ATMOSPHERES[clampi(index, 0, 2)]
		_commit())
	atmosphere_row.add_child(_atmosphere)

	_heading(display, "Ground")
	_choice(display, "Grass", "grass", ["Off", "Short (40 m)", "Medium (80 m)", "Long (150 m)"],
			"Grass and ground clutter near you (stones, flowers, ferns, logs); the further, the more it costs.")
	_choice(display, "Wear", "wear", ["Off (showroom clean)", "Light", "Heavy"],
			"Worn edges, grime and rain streaks on parts, and rain and snow on them. Costs little.")
	_heading(display, "Effects")
	_choice(display, "Effects", "effects", ["Low", "Medium", "High"],
			"Smoke, sparks, trails and hit marks: how many, and how long they last.")
	var post_row := _row(display, "Camera")
	_check(post_row, "dof", "Depth of field")
	_check(post_row, "motion_blur", "Motion blur")
	var look_row := _row(display, "")
	_check(look_row, "grading", "Colour grade")
	_check(look_row, "heat_haze", "Heat haze")
	_check(look_row, "sun_glare", "Sun glare")
	display.add_child(_note("Depth of field blurs far off when you are high up; motion blur only blurs things moving fast. Heat haze shimmers behind exhausts and over lava. Each costs a little."))
	var shake_row := _row(display, "Camera shake")
	_shake = _slider(0, 100, 10)
	_shake.value_changed.connect(func(value: float) -> void:
		values["camera_shake"] = int(value)
		_commit())
	shake_row.add_child(_shake)
	_shake_label = Label.new()
	shake_row.add_child(_shake_label)

	_heading(display, "Distance and detail")
	var tree_row := _row(display, "Tree distance")
	_trees = _slider(500, 5000, 100)
	_trees.value_changed.connect(_on_trees)
	tree_row.add_child(_trees)
	_trees_label = Label.new()
	tree_row.add_child(_trees_label)

	var view_row := _row(display, "View distance")
	_view = _slider(50, 150, 25)
	_view.value_changed.connect(func(value: float) -> void:
		values["view_distance"] = int(value)
		_commit())
	view_row.add_child(_view)
	_view_label = Label.new()
	view_row.add_child(_view_label)

	var cars_row := _row(display, "Real cars")
	_cars = _slider(0, 8, 1)
	_cars.value_changed.connect(func(value: float) -> void:
		values["real_cars"] = int(value)
		_commit())
	cars_row.add_child(_cars)
	_cars_label = Label.new()
	cars_row.add_child(_cars_label)

	var birds_row := _row(display, "Birds")
	_birds = _slider(0, Birds.MAX_BIRDS, 10)
	_birds.value_changed.connect(func(value: float) -> void:
		values["birds"] = int(value)
		_commit())
	birds_row.add_child(_birds)
	_birds_label = Label.new()
	birds_row.add_child(_birds_label)

	_fps = CheckBox.new()
	_fps.text = "Show frames per second"
	_fps.focus_mode = Control.FOCUS_NONE
	_fps.toggled.connect(_on_fps)
	display.add_child(_fps)

	display.add_child(_note("Low suits a laptop on built-in graphics, High is the usual, Ultra a strong graphics\ncard. Auto quality lowers these a step at a time (resolution first) while the game runs\nbelow your frame rate, and puts them back when there is room; it never goes above\nwhat you set and never saves its changes. Upscaling stretches a lower resolution to\nthe screen. View distance is how far buildings, towns, roads and lakes are drawn;\nthe ground always reaches the horizon. Real cars are nearby highway cars built of\nparts. Physics runs 240 steps a second, whatever you pick (120 with the switch in World)."))

	# --- Sound ---
	var sound := _page(tabs, "Sound")
	for pair in VOLUMES:
		var key: String = pair[0]
		var row := _row(sound, str(pair[1]))
		var slider := _slider(0, 100, 1)
		slider.value_changed.connect(func(value: float) -> void:
			values[key] = int(value)
			_commit())
		slider.drag_ended.connect(func(_moved: bool) -> void: Sound.play_ui("click"))
		row.add_child(slider)
		var label := Label.new()
		row.add_child(label)
		_volume_sliders[key] = slider
		_volume_labels[key] = label
	sound.add_child(_note("Machines are motors, jets, rockets, propellers and engines.\nEffects are guns, explosions and things falling down."))

	# --- World ---
	var world := _page(tabs, "World")
	var sky_row := _row(world, "Time of day")
	_sky = OptionButton.new()
	_sky.focus_mode = Control.FOCUS_NONE
	_sky.add_item("Day and night (20 min)")
	_sky.add_item("Always day")
	_sky.add_item("Always night")
	_sky.item_selected.connect(_on_sky)
	sky_row.add_child(_sky)
	var jump_row := _row(world, "Jump to")
	for pair in [["Dawn", 0.0], ["Noon", 0.25], ["Dusk", 0.47], ["Night", 0.75]]:
		var jump := _small_button(str(pair[0]))
		var fraction: float = pair[1]
		jump.pressed.connect(func() -> void: jump_time.emit(fraction))
		jump_row.add_child(jump)
	_crash = CheckBox.new()
	_crash.text = "Crash damage (hard knocks break parts)"
	_crash.focus_mode = Control.FOCUS_NONE
	_crash.toggled.connect(func(on: bool) -> void:
		values["crash_damage"] = on
		_commit())
	world.add_child(_crash)
	_check(world, "structural_failure", "Structural failure (overloaded parts break; see the stress view, key 9)")
	_check(world, "player_damage", "You can be hurt (crashes, falls, blasts, too many g)")
	_check(world, "random_disasters", "Random disasters (a tornado, hurricane, tsunami or eruption every 20 to 40 minutes)")
	_check(world, "traffic", "Traffic: cars on the highways and planes between the airports")
	_check(world, "high_traffic", "High traffic on the eight-lane highway: three times the cars and lorries")
	_check(world, "blimps", "Blimps: targets cruising about the sky, with health to shoot down")
	_check(world, "ground_targets", "Ground targets: armoured vehicles at a few sites round you, with health to bomb")
	_check(world, "enemy_jets", "Enemy jets: MiG-29s and Su-47s that dogfight you when you fly")
	_check(world, "enemy_fire", "Enemies fire back: jets, SAM sites, tanks and armoured carriers shoot at you")
	_check(world, "logic_thread", "Logic gates on their own thread (to try: a little faster on many cores, but gates react one physics step later)")
	var native_box := _check(world, "native_kernel", "Native physics kernel (the gates, wings and drag in C++: the same results, faster)")
	if not Native.loaded():
		native_box.disabled = true
		native_box.text += "  (its library didn't load: the GDScript way)"
	_check(world, "hold_frame_rate", "Hold the frame rate under load (at most 5 physics steps a frame, not 8: the world slows a little instead)")
	_check(world, "physics_120", "Physics at 120 steps a second, not 240 (to try: about half the physics cost; crashes and some jointed builds behave a little differently)")
	var events_row := _row(world, "Event distance")
	_events = OptionButton.new()
	_events.focus_mode = Control.FOCUS_NONE
	for km in Settings.EVENT_DISTANCES:
		_events.add_item("%d km%s" % [int(km), "  (the whole map)" if int(km) == 50 else ""])
	_events.item_selected.connect(func(index: int) -> void:
		values["event_distance"] = Settings.EVENT_DISTANCES[index]
		_commit())
	events_row.add_child(_events)
	world.add_child(_note("How far from you disasters can start and are fully simulated (lava bombs,\ntornado damage). Further off they are still drawn. Higher costs speed."))
	world.add_child(_note("A day lasts 20 minutes: 10 of daylight, 10 of night.\nRunway lights come on after dusk.\nCrash damage: a body whose speed changes faster than 20 g (over 50 ms) damages\nevery part in it, by its mass: heavy, weak parts break first."))

	# --- Controls ---
	var controls := _page(tabs, "Controls")
	var keys := Label.new()
	keys.text = "\n".join(PackedStringArray(CONTROLS))
	keys.add_theme_font_size_override("font_size", 13)
	controls.add_child(keys)

	var close := _small_button("Close")
	close.size_flags_horizontal = Control.SIZE_SHRINK_END
	close.pressed.connect(func() -> void: visible = false)
	column.add_child(close)


## A small heading over a group of rows.
func _heading(parent: Control, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 16)
	parent.add_child(label)


## A row with a drop-down for a setting picked from a list (`keys` in
## Settings.CHOICES order), and a one-line note on what it costs under it.
func _choice(parent: Control, caption: String, key: String, labels: Array, cost: String) -> void:
	var row := _row(parent, caption)
	var list: Array = (Settings.CHOICES[key] as Array)[0]
	var button := OptionButton.new()
	button.focus_mode = Control.FOCUS_NONE
	for label in labels:
		button.add_item(str(label))
	button.item_selected.connect(func(index: int) -> void:
		values[key] = list[clampi(index, 0, list.size() - 1)]
		_commit())
	row.add_child(button)
	_choices[key] = [button, list]
	parent.add_child(_note(cost))


## A check box for an on/off setting.
func _check(parent: Control, key: String, text: String) -> CheckBox:
	var box := CheckBox.new()
	box.text = text
	box.focus_mode = Control.FOCUS_NONE
	box.toggled.connect(func(on: bool) -> void:
		values[key] = on
		_commit())
	parent.add_child(box)
	_checks[key] = box
	return box


func _page(tabs: TabContainer, title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = title
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(scroll)
	var page := VBoxContainer.new()
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override("separation", 10)
	scroll.add_child(page)
	return page


func _row(parent: Control, caption: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	parent.add_child(row)
	row.add_child(_caption(caption))
	return row


func _slider(low: float, high: float, step: float) -> HSlider:
	var slider := HSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = step
	slider.custom_minimum_size = Vector2(200, 0)
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.focus_mode = Control.FOCUS_NONE
	return slider


func _small_button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(func() -> void: Sound.play_ui("click"))
	return button


func _note(text: String) -> Label:
	var note := Label.new()
	note.text = text
	note.add_theme_font_size_override("font_size", 12)
	note.modulate = Color(1, 1, 1, 0.7)
	return note


func _caption(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.custom_minimum_size = Vector2(130, 0)
	return label


func _show_values() -> void:
	_mode.select(MODES.find(str(values["frame_mode"])))
	_cap.set_value_no_signal(int(values["frame_cap"]))
	_cap.editable = values["frame_mode"] == "cap"
	_scale.set_value_no_signal(int(values["render_scale"]))
	_scale_label.text = "%d%%" % int(values["render_scale"])
	_msaa.select(Settings.MSAA.find(str(values["msaa"])))
	_upscaler.select(Settings.UPSCALERS.find(str(values["upscaler"])))
	_textures.select(Settings.TEXTURES.find(str(values["texture_quality"])))
	_atmosphere.select(Settings.ATMOSPHERES.find(str(values["atmosphere"])))
	_auto.set_pressed_no_signal(bool(values["auto_quality"]))
	var target := Settings.TARGETS.find(int(values["target_fps"]))
	if target < 0:
		target = Settings.TARGETS.find(60)
	_target.select(target)
	_shadows.set_pressed_no_signal(bool(values["shadows"]))
	_shadow_reach.set_value_no_signal(float(values["shadow_distance"]))
	_shadow_label.text = "%d m" % int(values["shadow_distance"])
	_shake.set_value_no_signal(int(values.get("camera_shake", 50)))
	_shake_label.text = "%d%%" % int(values.get("camera_shake", 50))
	_view.set_value_no_signal(int(values["view_distance"]))
	_view_label.text = "%d%%" % int(values["view_distance"])
	_cars.set_value_no_signal(int(values["real_cars"]))
	_cars_label.text = "%d" % int(values["real_cars"])
	_birds.set_value_no_signal(int(values["birds"]))
	_birds_label.text = "%d" % int(values["birds"])
	_show_auto()
	_trees.set_value_no_signal(float(values["tree_distance"]))
	_trees_label.text = "%.1f km" % (float(values["tree_distance"]) / 1000.0)
	_fps.set_pressed_no_signal(bool(values["show_fps"]))
	var preset := Settings.preset_of(values)
	_quality_label.text = "  now: %s" % preset.capitalize()
	_sky.select(Settings.SKIES.find(str(values["sky"])))
	_crash.set_pressed_no_signal(bool(values["crash_damage"]))
	_events.select(Settings.EVENT_DISTANCES.find(int(values["event_distance"])))
	for key in _checks:
		(_checks[key] as CheckBox).set_pressed_no_signal(bool(values.get(key, true)))
	for key in _choices:
		var choice: Array = _choices[key]
		(choice[0] as OptionButton).select(maxi((choice[1] as Array).find(str(values[key])), 0))
	for key in _volume_sliders:
		var slider: HSlider = _volume_sliders[key]
		slider.set_value_no_signal(int(values[key]))
		(_volume_labels[key] as Label).text = "%d%%" % int(values[key])


func _commit() -> void:
	Settings.apply(values, _forest)
	Settings.save_settings(values)
	_show_values()
	changed.emit(values)


## Puts the settings into effect again without saving: auto mode calls this
## when it lowers or raises a step.
func reapply() -> void:
	Settings.apply(values, _forest)
	_show_auto()
	changed.emit(values)


func _show_auto() -> void:
	if _auto_label == null:
		return
	if not bool(values.get("auto_quality", false)):
		_auto_label.text = "Auto quality is off: your settings are used as they are."
	else:
		_auto_label.text = "Auto: %s." % AutoQuality.status_text()
		var aimed: Array = AutoQuality.aim(values)
		if float(aimed[0]) < float(values.get("target_fps", 60)) - 0.5:
			_auto_label.text += " (VSync or the frame limit holds it to %d fps.)" % int(aimed[0])


func _process(delta: float) -> void:
	if not visible:
		return
	_auto_timer -= delta
	if _auto_timer <= 0.0:
		_auto_timer = 0.5
		_show_auto()


func _on_mode(index: int) -> void:
	values["frame_mode"] = MODES[clampi(index, 0, MODES.size() - 1)]
	_commit()


func _on_cap(value: float) -> void:
	values["frame_cap"] = clampi(int(value), 1, 240)
	_commit()


func _on_trees(value: float) -> void:
	values["tree_distance"] = value
	_commit()


func _on_sky(index: int) -> void:
	values["sky"] = Settings.SKIES[clampi(index, 0, Settings.SKIES.size() - 1)]
	_commit()


func _on_fps(on: bool) -> void:
	values["show_fps"] = on
	_commit()
