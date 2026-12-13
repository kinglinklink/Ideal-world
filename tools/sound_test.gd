extends SceneTree
## Tests for Build 54's sound (scripts/sound.gd):
##     godot --headless --path . -s tools/sound_test.gd -- [files|voices|boom|echo|muffle|machines|all]
## files: every sound loads, the new ones too.
## voices: with all 24 one-shot voices busy far off, a near sound takes the
## farthest voice and a farther one is dropped.
## boom: a jet at Mach 1.6 passing 400 m to one side booms once, when its
## shock cone reaches you; a jet at 300 m/s never does; one heading away at
## Mach 2 booms only if you are inside its cone.
## echo: a gunshot in a valley with mountains round it is heard again off
## the hillsides, a quarter second or more later and quieter; on open water
## far from any hill, no echo.
## muffle: a roof and a windscreen over your head count as a closed cockpit
## and switch on the low-pass on Effects and Ambience; open air does not.
## machines: the F-35's turbines whine and its nozzles carry an afterburner
## that roars only near full thrust; the Viper's motors carry a whine and its
## tyres squeal when the car slides sideways.
## Prints SOUND: FAIL lines and a SOUND: N failures total.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Units = preload("res://scripts/units.gd")

var main: Node
var sound: Node
var frame := 0
var failures := 0
var modes: Array = []
var stage := 0
var wait := 0
var data := {}


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg == "all":
			modes = ["files", "voices", "boom", "echo", "muffle", "machines"]
		else:
			modes.append(arg)
	if modes.is_empty():
		modes = ["files", "voices", "boom", "echo", "muffle"]
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("SOUND: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
		Traffic.enabled = false
		sound = main.get_node("Sound")
	if frame < 12:
		return false
	if modes.is_empty():
		print("SOUND: %d failures" % failures)
		return true
	var mode: String = modes[0]
	if call("_" + mode):
		modes.pop_front()
		stage = 0
		wait = 0
		data = {}
	return false


func _files() -> bool:
	var missing: Array = []
	for key in sound.FILES:
		if not sound._streams.has(key):
			missing.append(key)
	_check(missing.is_empty(), "every sound loads (%d), missing %s" % [sound.FILES.size(), str(missing)])
	for key in ["jet_whine_loop", "afterburner_loop", "tyre_squeal_loop", "hub_whine_loop"]:
		var stream = sound._streams.get(key)
		_check(stream is AudioStreamWAV and (stream as AudioStreamWAV).loop_mode == AudioStreamWAV.LOOP_FORWARD, key + " loops")
	return true


func _voices() -> bool:
	var ear: Vector3 = sound.listener()
	for voice in sound._voices:
		(voice as AudioStreamPlayer3D).stop()
	for index in sound.VOICES:
		var angle: float = TAU * index / float(sound.VOICES)
		sound._play_at("explosion", ear + Vector3(cos(angle), 0.0, sin(angle)) * (500.0 + index * 10.0), 0.0, 20.0, 1.0)
	var busy := 0
	for voice in sound._voices:
		if (voice as AudioStreamPlayer3D).playing:
			busy += 1
	_check(busy == sound.VOICES, "%d of %d voices busy" % [busy, sound.VOICES])
	var stolen_before := int(sound.stats["stolen"])
	sound._play_at("gunshot", ear + Vector3(10, 0, 0), 0.0, 20.0, 1.0)
	var near_on := false
	var farthest_gone := true
	for voice in sound._voices:
		var player3d := voice as AudioStreamPlayer3D
		if player3d.global_position.distance_to(ear + Vector3(10, 0, 0)) < 0.5 and player3d.playing:
			near_on = true
		if player3d.global_position.distance_to(ear) > 500.0 + (sound.VOICES - 1) * 10.0 - 1.0 and player3d.playing:
			farthest_gone = false
	_check(near_on and int(sound.stats["stolen"]) == stolen_before + 1, "a near shot takes a voice when all are busy")
	_check(farthest_gone, "the farthest sound gave way")
	var dropped := int(sound.stats["dropped"])
	sound._play_at("gunshot", ear + Vector3(5000, 0, 0), 0.0, 20.0, 1.0)
	_check(int(sound.stats["dropped"]) == dropped + 1, "a sound farther than every busy one is dropped")
	for voice in sound._voices:
		(voice as AudioStreamPlayer3D).stop()
	return true


## Flies a point past the listener and counts booms. Returns [booms, time of first].
func _fly(start: Vector3, velocity: Vector3, seconds: float) -> Array:
	sound._booms.clear()
	var ear := Vector3.ZERO
	var before := int(sound.stats["booms"])
	var first := -1.0
	var t := 0.0
	while t <= seconds:
		var at := start + velocity * t
		sound.check_booms([["test", at, velocity]], ear)
		if first < 0.0 and int(sound.stats["booms"]) > before:
			first = t
		t += 0.05
		# check_booms holds a gap between booms by the clock; this runs instantly.
	return [int(sound.stats["booms"]) - before, first]


func _boom() -> bool:
	var speed := 343.0 * 1.6
	var result := _fly(Vector3(-4000, 0, 400), Vector3(speed, 0, 0), 14.0)
	# The cone reaches you when you are at its half-angle off the tail:
	# the jet is past you by 400 / tan(asin(1 / 1.6)) metres.
	var half := asin(1.0 / 1.6)
	var expected := (4000.0 + 400.0 / tan(half)) / speed
	_check(int(result[0]) == 1, "Mach 1.6 pass 400 m off: %d boom" % int(result[0]))
	_check(absf(float(result[1]) - expected) < 0.15, "boom at %.2f s, the cone arrives at %.2f s" % [float(result[1]), expected])
	result = _fly(Vector3(-3000, 0, 200), Vector3(300, 0, 0), 20.0)
	_check(int(result[0]) == 0, "300 m/s (subsonic) pass: no boom")
	result = _fly(Vector3(-20000, 0, 400), Vector3(343.0 * 1.6, 0, 0), 30.0)
	_check(int(result[0]) == 0, "a pass 20 km off is too far to hear: %d" % int(result[0]))
	# Riding along with a supersonic jet ahead of you, already inside its cone:
	# it went supersonic far away, so no boom until you leave and re-enter.
	result = _fly(Vector3(1000, 0, 0), Vector3(700, 0, 0), 5.0)
	_check(int(result[0]) == 1, "a jet streaking away with you in its wake booms once: %d" % int(result[0]))
	return true


func _echo() -> bool:
	var terrain: Node = main.get_node("Terrain")
	# Find a low spot with hills round it, and a spot out on the lake far from any.
	var valley := Vector3.INF
	var open := Vector3.INF
	for gx in range(-30, 31):
		for gz in range(-30, 31):
			var x := gx * 400.0
			var z := gz * 400.0
			var h: float = terrain.height_at(x, z)
			var highest := -INF
			var lowest := INF
			for k in 8:
				var a := TAU * k / 8.0
				for r in [300.0, 700.0, 1200.0]:
					var hh: float = terrain.height_at(x + cos(a) * r, z + sin(a) * r)
					highest = maxf(highest, hh)
					lowest = minf(lowest, hh)
			if valley == Vector3.INF and highest > h + 250.0:
				valley = Vector3(x, h + 2.0, z)
			if open == Vector3.INF and highest - lowest < 4.0 and absf(highest - h) < 4.0:
				open = Vector3(x, h + 2.0, z)
	_check(valley != Vector3.INF, "found a valley at %s" % str(valley))
	if valley == Vector3.INF:
		return true
	var ear := Origin.to_world(valley)
	sound._walls_from = Vector3(INF, 0, 0)
	sound._pending.clear()
	var made: int = sound._echo("gunshot", ear + Vector3(3, 0, 0), 0.0, 40.0, ear)
	var walls: Array = sound.walls()
	_check(walls.size() >= 1, "%d hillsides round the valley" % walls.size())
	_check(made >= 1 and sound.pending().size() == made, "a shot in the valley sends back %d echo(es)" % made)
	if made >= 1:
		var echo: Array = sound.pending()[0]
		var delay: float = float(echo[0]) - Time.get_ticks_msec() / 1000.0
		_check(delay >= 0.2, "first echo comes back %.2f s later" % delay)
		_check(float(echo[3]) < -8.0, "and quieter (%.1f dB)" % float(echo[3]))
	if open != Vector3.INF:
		sound._walls_from = Vector3(INF, 0, 0)
		sound._pending.clear()
		var open_ear := Origin.to_world(open)
		made = sound._echo("gunshot", open_ear, 0.0, 40.0, open_ear)
		_check(made == 0, "out in the open at %s: no echo (%d)" % [str(open), made])
	else:
		print("SOUND: (no open spot found for the no-echo check)")
	sound._pending.clear()
	sound._walls_from = Vector3(INF, 0, 0)
	return true


func _muffle() -> bool:
	if stage == 0:
		var head := Vector3(0, 300, 0)
		var box := StaticBody3D.new()
		box.collision_layer = Units.LAYER_BODIES
		box.collision_mask = 0
		var shape := CollisionShape3D.new()
		var cube := BoxShape3D.new()
		cube.size = Vector3(1.6, 0.1, 3.0)
		shape.shape = cube
		box.add_child(shape)
		var screen := CollisionShape3D.new()
		var pane := BoxShape3D.new()
		pane.size = Vector3(1.6, 1.0, 0.1)
		screen.shape = pane
		screen.position = Vector3(0, -0.6, -1.4)
		box.add_child(screen)
		main.add_child(box)
		box.global_position = head + Vector3(0, 0.8, 0)
		data["box"] = box
		data["head"] = head
		stage = 1
		return false
	if stage == 1:
		wait += 1
		if wait < 3:
			return false
		var head: Vector3 = data["head"]
		_check(sound.roof_over(head, Vector3.FORWARD), "a canopy over the head counts as closed")
		_check(not sound.roof_over(head + Vector3(10, 0, 0), Vector3.FORWARD), "open air does not")
		_check(not sound.roof_over(head, Vector3.BACK), "a roof with nothing ahead (an open cab) does not")
		sound.set_muffled(true)
		_check(_filter_on("Effects") and _filter_on("Ambience"), "muffled: Effects and Ambience low-passed")
		sound.set_muffled(false)
		_check(not _filter_on("Effects") and not _filter_on("Ambience"), "unmuffled again")
		(data["box"] as Node).queue_free()
		return true
	return true


func _filter_on(bus_name: String) -> bool:
	var index := AudioServer.get_bus_index(bus_name)
	for effect_index in AudioServer.get_bus_effect_count(index):
		if AudioServer.get_bus_effect(index, effect_index) is AudioEffectLowPassFilter:
			return AudioServer.is_bus_effect_enabled(index, effect_index)
	return false


func _load(file: String) -> void:
	var grid: Node = main.get_node("BuildGrid")
	var save_name := "_sound_test"
	DirAccess.copy_absolute(ProjectSettings.globalize_path(file), SaveManager.path_for(save_name))
	SaveManager.load_build(grid, save_name)
	DirAccess.remove_absolute(SaveManager.path_for(save_name))
	main.get_node("BuildController").toggle_spawn()


func _machines() -> bool:
	var spawner: Node = main.get_node("Spawner")
	match stage:
		0:
			_load("res://saves/F-35 Lightning II.json")
			stage = 1
		1:
			wait += 1
			if wait < 20:
				return false
			var counts := {}
			var layered := 0
			for item in sound._machines:
				var machine: Dictionary = item
				counts[machine["type"]] = int(counts.get(machine["type"], 0)) + 1
				if machine.has("burner") and machine.has("whine"):
					layered += 1
			print("SOUND: F-35 machine sounds ", counts)
			_check(layered >= 1 and layered == int(counts.get("thruster", 0)), "each of its %d thrusters carries a whine and an afterburner (%d)" % [int(counts.get("thruster", 0)), layered])
			var jet: Dictionary = {}
			for item in sound._machines:
				if item["type"] == "thruster" and jet.is_empty():
					jet = item
			if not jet.is_empty():
				var full: float = jet["full"]
				var uid := int(jet["uid"])
				var pitches := []
				var roars := []
				for share in [0.3, 0.7, 1.0]:
					spawner.set_outputs(uid, {"thrust": full * share})
					var wanted: Array = []
					sound._run_machines(spawner, [jet], sound.listener(), wanted)
					pitches.append((jet["whine"] as AudioStreamPlayer3D).pitch_scale)
					var roar := false
					for entry in wanted:
						if entry[1] == jet["burner"] and bool(entry[2]):
							roar = true
					roars.append(roar)
				_check(float(pitches[2]) > float(pitches[0]) + 0.3, "the whine climbs with the throttle %s" % str(pitches))
				_check(not roars[0] and not roars[1] and roars[2], "afterburner roars only at full throttle %s" % str(roars))
			main.get_node("BuildController").toggle_spawn()
			stage = 2
			wait = 0
		2:
			wait += 1
			if wait < 5:
				return false
			_load("res://saves/Dodge Viper.json")
			stage = 3
			wait = 0
		3:
			wait += 1
			if wait < 120:
				return false
			var whines := 0
			var wheels: Array = []
			for item in sound._machines:
				if item.has("whine"):
					whines += 1
				if item["type"] == "wheel":
					wheels.append(item)
			_check(whines == 4, "the Viper's four motors whine (%d)" % whines)
			_check(wheels.size() == 4, "its four tyres can squeal (%d)" % wheels.size())
			var resting := 0.0
			for item in wheels:
				resting = maxf(resting, sound._tyre_slide(spawner, item, spawner.outputs_of(int(item["uid"]))))
			_check(resting < 0.01, "standing still: no squeal (%.2f)" % resting)
			data["wheels"] = wheels
			# Throw the car sideways.
			for body in spawner.all_bodies():
				(body as RigidBody3D).linear_velocity = (wheels[0]["player"] as Node3D).global_basis.x.normalized() * 14.0
			stage = 4
			wait = 0
		4:
			wait += 1
			if wait < 6:
				return false
			var sliding := 0.0
			for item in data["wheels"]:
				sliding = maxf(sliding, sound._tyre_slide(spawner, item, spawner.outputs_of(int(item["uid"]))))
			_check(sliding > 0.3, "thrown sideways (along the axles) at 14 m/s: the tyres squeal (%.2f)" % sliding)
			var motor: Dictionary = {}
			for item in sound._machines:
				if item.has("whine"):
					motor = item
					break
			if not motor.is_empty():
				var wanted: Array = []
				spawner.set_outputs(int(motor["uid"]), {"shaft_speed": float(motor["full"]) * 0.8})
				sound._run_machines(spawner, [motor], sound.listener(), wanted)
				var on := false
				for entry in wanted:
					if entry[1] == motor["whine"] and bool(entry[2]):
						on = true
				_check(on, "a motor at 80% speed whines")
			return true
	return false
