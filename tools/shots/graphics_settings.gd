extends RefCounted
## Build 60: the settings window's new Display rows (Lighting, Sky, Ground,
## Effects) and the frame-time readout beside the fps, bottom right.
##     xvfb-run -a -s "-screen 0 1920x1080x24" godot --path . --rendering-driver vulkan \
##         --resolution 1920x1080 -s tools/shot.gd -- graphics_settings
## Saves settings_display_top, settings_display_lighting and
## settings_display_effects (the window scrolled down) in /tmp/shots.

const SCROLLS := [["settings_display_top", 0], ["settings_display_lighting", 420], ["settings_display_effects", 820]]

var shot := 0


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame < 20:
		return false
	var panel: Control = main.get_node("Menus").settings_panel
	if frame == 20:
		# The defaults (High), whatever an earlier run saved.
		var Settings = load("res://scripts/settings.gd")
		Settings.use_preset(panel.values, "high")
		panel.call("_commit")
		panel.visible = true
	if shot >= SCROLLS.size():
		return true
	var scroll: ScrollContainer = panel.find_child("Display", true, false) as ScrollContainer
	if scroll != null:
		scroll.scroll_vertical = int(SCROLLS[shot][1])
	if frame == 26 + shot * 4:
		tree.snap(str(SCROLLS[shot][0]))
		shot += 1
	return false
