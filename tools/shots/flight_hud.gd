extends RefCounted
## The flight HUD in the F-35 on a runway by day, and the runway's approach
## lights and PAPI at night (Build 47).

const SaveManager = preload("res://scripts/save_manager.gd")


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
	if frame == 8:
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/F-35 Lightning II.json"), SaveManager.path_for("_hud_shot"))
		SaveManager.load_build(main.get_node("BuildGrid"), "_hud_shot")
		DirAccess.remove_absolute(SaveManager.path_for("_hud_shot"))
		main.get_node("Player").damage_enabled = false
	if frame == 12:
		main.send_build_to_runway()
	if frame == 16:
		main.get_node("BuildController").sit_in(main.get_node("Spawner"))
	if frame == 60:
		tree.snap("hud_runway")
		main.get_node("Daylight").set_mode("night")
	if frame == 100:
		tree.snap("hud_night")
	return frame > 102
