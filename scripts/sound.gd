extends Node
## The game's sound. One of these is made by main.gd; other scripts reach it
## through its static functions (Sound.play_at and so on), which do nothing
## if it is not there.
##
## Four groups, each with its own volume in Settings: Effects (guns, blasts,
## collapses, splashes), Machines (motors, jets, rockets, propellers,
## engines), Ambience (wind, birds, crickets) and Interface (clicks). The
## sounds themselves are made by tools/make_sounds.py.
##
## Machines are heard from where they are: each running motor, thruster,
## jet, rocket, propeller and pump on a spawned build carries its own
## looping sound, louder and higher as it works harder. Wind rises with the
## character's speed. By day there is a breeze and birds; at night, crickets.
##
## Build 54 adds: a turbine's whine that climbs with the spool and a roar at
## the top of the throttle (the afterburner) on jets, a whine on electric
## motors and a squeal from tyres that slide, a sonic boom when something
## supersonic sweeps its shock cone over you, Doppler on moving sounds,
## gunfire echoing back off nearby hillsides, the world outside muffled in a
## closed cockpit, and the nearest sounds kept when too many play at once.

const Origin = preload("res://scripts/origin.gd")
const Units = preload("res://scripts/units.gd")

const BUSES := ["Effects", "Machines", "Ambience", "Interface"]
const FILES := {
	"motor_loop": "res://sounds/motor_loop.wav", "jet_loop": "res://sounds/jet_loop.wav",
	"rocket_loop": "res://sounds/rocket_loop.wav", "prop_loop": "res://sounds/prop_loop.wav",
	"thruster_loop": "res://sounds/thruster_loop.wav",
	"wind_loop": "res://sounds/wind_loop.wav", "day_loop": "res://sounds/day_loop.wav",
	"night_loop": "res://sounds/night_loop.wav", "gunshot": "res://sounds/gunshot.wav",
	"cannon": "res://sounds/cannon.wav", "explosion": "res://sounds/explosion.wav",
	"collapse": "res://sounds/collapse.wav", "piston_pop": "res://sounds/piston_pop.wav",
	"click": "res://sounds/click.wav", "place": "res://sounds/place.wav",
	"remove": "res://sounds/remove.wav", "spawn": "res://sounds/spawn.wav",
	"splash": "res://sounds/splash.wav",
	"rain_loop": "res://sounds/rain_loop.wav", "tornado_loop": "res://sounds/tornado_loop.wav",
	"car_loop": "res://sounds/car_loop.wav", "plane_loop": "res://sounds/plane_loop.wav",
	"thunder": "res://sounds/thunder.wav", "rumble": "res://sounds/rumble.wav",
	"eruption": "res://sounds/eruption.wav", "wave_crash": "res://sounds/wave_crash.wav",
	"beep": "res://sounds/beep.wav", "go": "res://sounds/go.wav",
	"checkpoint": "res://sounds/checkpoint.wav", "cash": "res://sounds/cash.wav",
	"fire_loop": "res://sounds/fire_loop.wav", "fire_whoosh": "res://sounds/fire_whoosh.wav",
	"sputter": "res://sounds/sputter.wav", "spark": "res://sounds/spark.wav",
	"shutter": "res://sounds/shutter.wav", "boat_loop": "res://sounds/boat_loop.wav",
	"chirp": "res://sounds/chirp.wav",
	"jet_whine_loop": "res://sounds/jet_whine_loop.wav", "afterburner_loop": "res://sounds/afterburner_loop.wav",
	"sonic_boom": "res://sounds/sonic_boom.wav", "tyre_squeal_loop": "res://sounds/tyre_squeal_loop.wav",
	"hub_whine_loop": "res://sounds/hub_whine_loop.wav", "siren_loop": "res://sounds/siren_loop.wav",
}
const LOOPS := ["motor_loop", "jet_loop", "rocket_loop", "thruster_loop", "prop_loop", "wind_loop", "day_loop",
		"night_loop", "rain_loop", "tornado_loop", "car_loop", "plane_loop", "fire_loop", "boat_loop",
		"jet_whine_loop", "afterburner_loop", "tyre_squeal_loop", "hub_whine_loop", "siren_loop"]
const VOICES := 24            # one-shots that can sound at once; the oldest gives way
const MAX_MACHINES := 32      # machine sounds on one build
const GUN_GAP := 0.03         # s: shots from guns closer together than this share one sound
const LOOP_VOICES := 24       # machine loops heard at once, the nearest first
const SOUND_SPEED := 343.0    # m/s
const BOOM_REACH := 6000.0    # m: farther than this, a shock cone passing over is not heard
const BOOM_GAP := 2.0         # s: one boom per thing this often at most
const ECHO_GAP := 0.3         # s: one echo of a burst this often at most
const ECHO_REACH := 1800.0    # m: hillsides farther than this send nothing back worth hearing
const ECHO_RISE := 45.0       # m: ground this much higher than you is a hillside that echoes
const ECHO_RAYS := 12         # directions looked along for hillsides
const ECHO_REFRESH := 120.0   # m: look for hillsides again when you have moved this far
const MUFFLE_WIND := 0.3      # share of the wind heard in a closed cockpit
const BURNER_SHARE := 0.85    # a jet past this share of its best thrust is on its afterburner
const DESIGN_RPM := 12000.0   # engines.gd: a jet's spool flat out

static var instance: Node = null
## How hard it is raining, 0 to 1, and how windy, in m/s: set by weather.gd.
static var rain_amount := 0.0
static var wind_speed := 0.0

var spawner: Node = null      # spawner.gd
var player: Node3D = null     # player.gd
var daylight: Node = null     # daylight.gd
var fleet: Node = null        # fleet.gd: its vehicles' machines are heard too
var terrain: Node = null      # terrain.gd: hillsides for echoes
var air: Array = []           # nodes with air_targets() (enemy_jets.gd): their jets boom and roar
var echoes := true            # gunfire echoes off hillsides
var doppler := true           # moving sounds change pitch

var _streams: Dictionary = {}
var _voices: Array = []       # AudioStreamPlayer3D, reused in turn
var _next_voice := 0
var _flat: AudioStreamPlayer  # interface sounds, not placed in the world
var _wind: AudioStreamPlayer
var _day: AudioStreamPlayer
var _night: AudioStreamPlayer
var _rain: AudioStreamPlayer
var _generation := -1
var _machines: Array = []     # {"uid", "type", "player", "full"}
var _last_gun := -1.0
var _last_echo := -10.0
var _walls: Array = []        # hillside points (world) round where you were, for echoes
var _walls_from := Vector3(INF, 0.0, 0.0)   # map position they were found from
var _pending: Array = []      # [time, key, where (map), loudness, reach, pitch]: echoes still to come
var _booms: Dictionary = {}   # mover id -> {"inside": bool, "last": time}
var _boom_clock := 0.0
var _boom_player: AudioStreamPlayer
var _muffled := false
var _roof_clock := 0.0
var _offset_seen := Vector3.ZERO
var _camera: Camera3D = null
var _wheel_clock := 0.0
var _air_layers: Dictionary = {}   # jet sound player -> its afterburner player
var stats := {"booms": 0, "echoes": 0, "stolen": 0, "dropped": 0, "loops_cut": 0, "squeal": 0.0, "whine": 0.0, "burner": 0.0}


func _enter_tree() -> void:
	instance = self


func _exit_tree() -> void:
	if instance == self:
		instance = null


func _ready() -> void:
	make_buses()
	for key in FILES:
		var path: String = FILES[key]
		if ResourceLoader.exists(path):
			var stream: AudioStream = load(path)
			if LOOPS.has(key) and stream is AudioStreamWAV:
				var wav: AudioStreamWAV = (stream as AudioStreamWAV).duplicate()
				wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
				wav.loop_begin = 0
				wav.loop_end = int(wav.get_length() * wav.mix_rate)
				stream = wav
			_streams[key] = stream
	for index in VOICES:
		var voice := AudioStreamPlayer3D.new()
		voice.bus = "Effects"
		voice.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		add_child(voice)
		_voices.append(voice)
	_flat = AudioStreamPlayer.new()
	_flat.bus = "Interface"
	_flat.process_mode = Node.PROCESS_MODE_ALWAYS   # menu clicks while the game is paused
	add_child(_flat)
	_wind = _ambient("wind_loop")
	_day = _ambient("day_loop")
	_night = _ambient("night_loop")
	_rain = _ambient("rain_loop")
	_boom_player = AudioStreamPlayer.new()
	_boom_player.bus = "Effects"
	_boom_player.stream = _streams.get("sonic_boom")
	add_child(_boom_player)
	_add_muffle()


func _ambient(key: String) -> AudioStreamPlayer:
	var sound := AudioStreamPlayer.new()
	sound.bus = "Ambience"
	sound.process_mode = Node.PROCESS_MODE_ALWAYS   # heard on the title screen and pause menu too
	sound.stream = _streams.get(key)
	sound.volume_db = -80.0
	add_child(sound)
	if sound.stream != null:
		sound.play()
	return sound


## Makes the four sound groups if they are not there yet.
static func make_buses() -> void:
	for bus_name in BUSES:
		if AudioServer.get_bus_index(bus_name) == -1:
			AudioServer.add_bus()
			var index := AudioServer.bus_count - 1
			AudioServer.set_bus_name(index, bus_name)
			AudioServer.set_bus_send(index, "Master")


## Sets the volumes from the settings: volume_master and one per group, 0 to 100.
static func apply_volumes(values: Dictionary) -> void:
	make_buses()
	var pairs := {"Master": "volume_master", "Effects": "volume_effects", "Machines": "volume_machines",
			"Ambience": "volume_ambience", "Interface": "volume_interface"}
	for bus_name in pairs:
		var index := AudioServer.get_bus_index(bus_name)
		if index == -1:
			continue
		var share := clampf(float(values.get(pairs[bus_name], 80.0)) / 100.0, 0.0, 1.0)
		AudioServer.set_bus_mute(index, share <= 0.001)
		AudioServer.set_bus_volume_db(index, linear_to_db(maxf(share, 0.001)))


## Plays a sound at a place in the world. `loudness` is in decibels and
## `reach` sets how far it carries (metres to where it has fallen to half).
static func play_at(key: String, where: Vector3, loudness: float = 0.0, reach: float = 20.0, pitch: float = 1.0) -> void:
	if instance != null:
		instance._play_at(key, where, loudness, reach, pitch)


## A looping sound to carry on a node of your own (a tornado, a car), not
## yet playing. Null if the sound is missing. `bus` is one of BUSES.
static func make_loop(key: String, bus: String = "Effects") -> AudioStreamPlayer3D:
	if instance == null or not instance._streams.has(key):
		return null
	var sound := AudioStreamPlayer3D.new()
	sound.stream = instance._streams[key]
	sound.bus = bus
	sound.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	return sound


## Plays a sound with no place: the interface.
static func play_ui(key: String) -> void:
	if instance != null:
		instance._play_ui(key)


## A gun or cannon firing: guns firing many rounds a second share sounds.
static func gun(key: String, where: Vector3, loudness: float = 0.0, reach: float = 40.0) -> void:
	if instance == null:
		return
	instance._gun(key, where, loudness, reach)


func _gun(key: String, where: Vector3, loudness: float, reach: float) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if key == "gunshot" and now - _last_gun < GUN_GAP:
		return
	_last_gun = now
	_play_at(key, where, loudness, reach, randf_range(0.94, 1.06))
	if echoes and now - _last_echo >= ECHO_GAP:
		_last_echo = now
		_echo(key, where, loudness, reach)


func _play_at(key: String, where: Vector3, loudness: float, reach: float, pitch: float) -> void:
	if not _streams.has(key):
		return
	var voice := _free_voice(where)
	if voice == null:
		stats["dropped"] = int(stats["dropped"]) + 1
		return
	voice.stream = _streams[key]
	voice.volume_db = loudness
	voice.unit_size = reach
	voice.max_distance = reach * 60.0
	voice.pitch_scale = pitch
	voice.global_position = where
	voice.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	voice.play()


## The voice to play a new sound at `where` on: an idle one, or else the one
## farthest from you if the new sound is nearer than it; null if every voice
## is busy with something nearer.
func _free_voice(where: Vector3) -> AudioStreamPlayer3D:
	var ear := listener()
	var farthest: AudioStreamPlayer3D = null
	var far_distance := -1.0
	for index in _voices.size():
		var voice: AudioStreamPlayer3D = _voices[(_next_voice + index) % _voices.size()]
		if not voice.playing:
			_next_voice = (_next_voice + index + 1) % _voices.size()
			return voice
		var distance := voice.global_position.distance_squared_to(ear)
		if distance > far_distance:
			far_distance = distance
			farthest = voice
	if farthest != null and where.distance_squared_to(ear) < far_distance:
		stats["stolen"] = int(stats["stolen"]) + 1
		farthest.stop()
		return farthest
	return null


## Where you hear from: the camera, or the character if there is none.
func listener() -> Vector3:
	if is_instance_valid(_camera):
		return _camera.global_position
	if is_inside_tree():
		var camera := get_viewport().get_camera_3d()
		if camera != null:
			return camera.global_position
	if player != null:
		return player.global_position
	return Vector3.ZERO


func _play_ui(key: String) -> void:
	if not _streams.has(key):
		return
	_flat.stream = _streams[key]
	_flat.play()


# --- Every frame ---------------------------------------------------------------

func _process(delta: float) -> void:
	_track_camera()
	_run_ambience()
	var wanted: Array = []   # [distance², player, on] for every machine loop
	var ear := listener()
	if fleet != null:
		for item in fleet.vehicles:
			var vehicle: Dictionary = item
			if not is_instance_valid(vehicle["spawner"]):
				continue
			var vehicle_spawner: Node = vehicle["spawner"]
			if not bool(vehicle_spawner.spawned):
				continue
			if not vehicle.has("sounds"):
				vehicle["sounds"] = _find_machines(vehicle_spawner)
			_run_machines(vehicle_spawner, vehicle["sounds"], ear, wanted)
	if spawner != null:
		if not bool(spawner.spawned):
			if _generation != -1:
				_generation = -1
				_machines.clear()   # their players went with the bodies
		else:
			if int(spawner.generation) != _generation:
				_generation = int(spawner.generation)
				_machines = _find_machines(spawner)
				if not spawner.parts_added.is_connected(_on_parts_added):
					spawner.parts_added.connect(_on_parts_added)
			_run_machines(spawner, _machines, ear, wanted)
	_choose_loops(wanted)
	_run_air(ear)
	_boom_clock += delta
	if _boom_clock >= 0.05:
		check_booms(_movers(), ear, _boom_clock)
		_boom_clock = 0.0
	_run_pending()
	_roof_clock += delta
	if _roof_clock >= 0.25:
		_roof_clock = 0.0
		set_muffled(_in_closed_cockpit())


## Plays the nearest LOOP_VOICES machine loops that want to sound, and stops
## the rest, so a crowd of machines does not drown everything.
func _choose_loops(wanted: Array) -> void:
	var on: Array = []
	for item in wanted:
		var entry: Array = item
		var sound: AudioStreamPlayer3D = entry[1]
		if bool(entry[2]):
			on.append(entry)
		elif sound.playing:
			sound.stop()
	if on.size() > LOOP_VOICES:
		on.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
		for index in range(LOOP_VOICES, on.size()):
			var cut: AudioStreamPlayer3D = on[index][1]
			if cut.playing:
				cut.stop()
			stats["loops_cut"] = int(stats["loops_cut"]) + 1
		on.resize(LOOP_VOICES)
	for item in on:
		var sound: AudioStreamPlayer3D = item[1]
		if not sound.playing:
			sound.play()


# --- Doppler -------------------------------------------------------------------

## Keeps Doppler on for the camera in use. When the world re-centres
## (origin.gd), every tracked sound and the camera jump at once: their
## trackers are reset so the jump is not heard as a screech.
func _track_camera() -> void:
	if not is_inside_tree():
		return
	var camera := get_viewport().get_camera_3d()
	var mode := Camera3D.DOPPLER_TRACKING_PHYSICS_STEP if doppler else Camera3D.DOPPLER_TRACKING_DISABLED
	if camera != _camera:
		_camera = camera
		if camera != null:
			camera.doppler_tracking = mode
	elif camera != null and camera.doppler_tracking != mode:
		camera.doppler_tracking = mode
	if Origin.offset != _offset_seen:
		_offset_seen = Origin.offset
		_walls_from = Vector3(INF, 0.0, 0.0)
		if camera != null and doppler:
			camera.doppler_tracking = Camera3D.DOPPLER_TRACKING_DISABLED
			camera.doppler_tracking = mode
		for list in _all_machine_lists():
			for item in list:
				var machine: Dictionary = item
				for sound in _layers_of(machine):
					var player3d: AudioStreamPlayer3D = sound
					if player3d.doppler_tracking != AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED:
						player3d.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
						player3d.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP


func _all_machine_lists() -> Array:
	var lists: Array = [_machines]
	if fleet != null:
		for item in fleet.vehicles:
			var vehicle: Dictionary = item
			if vehicle.has("sounds"):
				lists.append(vehicle["sounds"])
	return lists


func _layers_of(machine: Dictionary) -> Array:
	var list: Array = []
	for key in ["player", "whine", "burner"]:
		if machine.has(key) and is_instance_valid(machine[key]):
			list.append(machine[key])
	return list


func _run_ambience() -> void:
	var speed := 0.0
	if player != null:
		var moving: Vector3 = player.ride_velocity if bool(player.seated) else player.velocity
		speed = moving.length()
	# Wind: nothing standing still, loud past 80 m/s, higher as it gets faster.
	var gust := clampf((speed - 3.0) / 80.0, 0.0, 1.0)
	_wind.volume_db = linear_to_db(maxf(gust, 0.0001)) + 2.0
	_wind.pitch_scale = 0.75 + gust * 0.6
	# Birds by day and crickets by night, faded under the wind.
	var night := 0.0
	if daylight != null:
		night = float(daylight.night_amount())
	var quiet := 1.0 - clampf(speed / 30.0, 0.0, 0.9)
	# Birds and crickets hush in the rain; the rain itself, and the wind on a
	# stormy day even standing still.
	var dry := 1.0 - clampf(rain_amount * 1.5, 0.0, 0.95)
	_day.volume_db = linear_to_db(maxf((1.0 - night) * quiet * 0.6 * dry, 0.0001))
	_night.volume_db = linear_to_db(maxf(night * quiet * 0.6 * dry, 0.0001))
	_rain.volume_db = linear_to_db(maxf(rain_amount * 0.8, 0.0001))
	var weather_gust := clampf((wind_speed - 6.0) / 30.0, 0.0, 1.0)
	if weather_gust > gust:
		_wind.volume_db = linear_to_db(maxf(weather_gust * 0.8, 0.0001)) + 2.0
		_wind.pitch_scale = 0.7 + weather_gust * 0.4
	# Under a canopy the rush of air is mostly shut out (and low-passed, see set_muffled).
	if _muffled:
		_wind.volume_db += linear_to_db(MUFFLE_WIND)


## Gives every machine on a newly spawned build a looping sound, carried on
## its part. Returns the list for _run_machines.
## Parts made while the build is out (a reload gate's payload) get their
## sounds too.
func _on_parts_added(uids: Array) -> void:
	if _generation == int(spawner.generation):
		_find_machines(spawner, uids, _machines)


func _find_machines(source: Node, only: Array = [], found: Array = []) -> Array:
	var records: Dictionary = source.all_records()
	var uids: Array = only if not only.is_empty() else records.keys()
	for key in uids:
		if found.size() >= MAX_MACHINES:
			break
		var uid: int = key
		var record: Dictionary = records.get(uid, {})
		if record.is_empty():
			continue
		var type: String = record["type"]
		var props: Dictionary = record.get("props", {})
		var loop := ""
		var layers := {}   # name -> loop: more loops under the first ("whine", "burner")
		var full := 1.0   # the output that counts as working flat out
		match type:
			"motor":
				loop = "motor_loop"
				layers = {"whine": "hub_whine_loop"}
				full = maxf(float(props.get("max_speed", 600.0)), 1.0)
			"pump":
				loop = "motor_loop"
				full = maxf(absf(float(props.get("max_flow", 1.0))), 0.001)
			"thruster":
				# Every jet in the hangar is built from thrusters: they get a
				# turbine's whine and an afterburner's roar too.
				loop = "thruster_loop"
				layers = {"whine": "jet_whine_loop", "burner": "afterburner_loop"}
				full = maxf(float(props.get("thrust", 1000.0)), 1.0)
			"solid_rocket":
				loop = "rocket_loop"
				full = maxf(float(props.get("thrust", 5000.0)), 1.0)
			"nozzle":
				loop = "jet_loop"
				layers = {"burner": "afterburner_loop"}
				full = 12000.0
			"turbine":
				loop = "jet_whine_loop"
				full = DESIGN_RPM
			"propeller":
				loop = "prop_loop"
				full = 2400.0
			"wheel":
				loop = "tyre_squeal_loop"
				var size_m: Vector3 = Units.to_metres(record["size"] as Vector3i)
				full = maxf(maxf(size_m.y, size_m.z) * 0.5, 0.05)   # the tyre's radius
			"wheel_block":
				# Its tyre squeals as a wheel's; its hub motor hums as a motor's.
				loop = "tyre_squeal_loop"
				if float(props.get("max_torque", 0.0)) > 0.0 and _streams.has("motor_loop"):
					_add_machine(source, uid, "wheel_block_motor", _streams["motor_loop"],
							{"whine": "hub_whine_loop"}, maxf(float(props.get("max_speed", 600.0)), 1.0), props, found)
		if loop == "" or not _streams.has(loop):
			continue
		var stream: AudioStream = _streams[loop]
		var unders := {}
		for layer_name in layers:
			if _streams.has(layers[layer_name]):
				unders[layer_name] = _streams[layers[layer_name]]
		var made: Node3D = source.attach_extra(uid, func(place: Transform3D, _size: Vector3) -> Node3D:
			var sound := _machine_player(stream)
			sound.transform = place
			for layer_name in unders:
				var second := _machine_player(unders[layer_name])
				second.name = layer_name
				sound.add_child(second)
			return sound)
		if made == null:
			continue
		var machine := {"uid": uid, "type": type, "player": made, "full": full, "props": props, "peak": 1.0}
		for layer_name in unders:
			var second_made := made.get_node_or_null(NodePath(layer_name))
			if second_made != null:
				machine[layer_name] = second_made
		found.append(machine)
	return found


## One more looping sound on a part (a wheel block's hub motor, beside its tyre).
func _add_machine(source: Node, uid: int, type: String, stream: AudioStream, layers: Dictionary, full: float,
		props: Dictionary, found: Array) -> void:
	var unders := {}
	for layer_name in layers:
		if _streams.has(layers[layer_name]):
			unders[layer_name] = _streams[layers[layer_name]]
	var made: Node3D = source.attach_extra(uid, func(place: Transform3D, _size: Vector3) -> Node3D:
		var sound := _machine_player(stream)
		sound.transform = place
		for layer_name in unders:
			var second := _machine_player(unders[layer_name])
			second.name = layer_name
			sound.add_child(second)
		return sound)
	if made == null:
		return
	var machine := {"uid": uid, "type": type, "player": made, "full": full, "props": props, "peak": 1.0}
	for layer_name in unders:
		var second_made := made.get_node_or_null(NodePath(layer_name))
		if second_made != null:
			machine[layer_name] = second_made
	found.append(machine)


func _machine_player(stream: AudioStream) -> AudioStreamPlayer3D:
	var sound := AudioStreamPlayer3D.new()
	sound.stream = stream
	sound.bus = "Machines"
	sound.volume_db = -80.0
	sound.autoplay = false
	if doppler:
		sound.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP
	return sound


func _run_machines(source: Node, machines: Array, ear: Vector3, wanted: Array) -> void:
	_wheel_clock += get_process_delta_time()
	var check_wheels := _wheel_clock >= 0.05
	if check_wheels:
		_wheel_clock = 0.0
	for item in machines:
		var machine: Dictionary = item
		# The part (and its sound with it) may have been shot off.
		if not is_instance_valid(machine["player"]):
			continue
		var sound: AudioStreamPlayer3D = machine["player"]
		var uid: int = machine["uid"]
		var type: String = machine["type"]
		var outputs: Dictionary = source.outputs_of(uid)
		var level := 0.0   # 0 idle to 1 flat out
		var size := 1.0    # how big it is, for how far it carries
		var distance := sound.global_position.distance_squared_to(ear)
		match type:
			"motor":
				level = absf(float(outputs.get("shaft_speed", 0.0))) / float(machine["full"])
				size = sqrt(maxf(float((machine["props"] as Dictionary).get("max_torque", 100.0)), 1.0)) * 0.3
			"pump":
				level = absf(float(outputs.get("flow", 0.0))) / float(machine["full"]) * 0.6
			"thruster":
				var push := absf(float(outputs.get("thrust", 0.0)))
				level = push / float(machine["full"])
				size = sqrt(float(machine["full"])) * 0.06
				machine["peak"] = float(machine["full"])
				_run_burner(machine, push, distance, wanted)
			"solid_rocket":
				level = absf(float(outputs.get("thrust", 0.0))) / float(machine["full"])
				size = sqrt(float(machine["full"])) * 0.15
			"nozzle":
				# A jet sounds by its thrust; the spool shows in the pitch.
				var thrust := float(outputs.get("thrust", 0.0))
				level = clampf(thrust / 20000.0, 0.0, 1.5)
				size = 25.0
				machine["peak"] = maxf(float(machine["peak"]), thrust)
				_run_burner(machine, thrust, distance, wanted)
			"turbine":
				level = absf(float(outputs.get("shaft_speed", 0.0))) / float(machine["full"])
				size = 18.0
			"propeller":
				level = absf(float(outputs.get("speed", 0.0))) / float(machine["full"])
				size = 12.0
			"wheel":
				if check_wheels:
					machine["slide"] = _tyre_slide(source, machine, outputs)
				level = float(machine.get("slide", 0.0))
				size = 8.0
			"wheel_block":
				# The block works out how fast its tyre slides (m/s) itself.
				var slides := float(outputs.get("slip", 0.0)) if float(outputs.get("grounded", 0.0)) != 0.0 else 0.0
				level = clampf((slides - 2.5) / 7.0, 0.0, 1.0)
				size = 8.0
			"wheel_block_motor":
				level = absf(float(outputs.get("shaft_speed", 0.0))) / float(machine["full"])
				size = sqrt(maxf(float((machine["props"] as Dictionary).get("max_torque", 100.0)), 1.0)) * 0.3
		level = clampf(level, 0.0, 1.5)
		if level < 0.02:
			wanted.append([distance, sound, false])
			if machine.has("whine") and is_instance_valid(machine["whine"]):
				wanted.append([distance, machine["whine"], false])
			continue
		wanted.append([distance, sound, true])
		sound.unit_size = clampf(size, 2.0, 80.0)
		sound.max_distance = sound.unit_size * 150.0
		# Fade in from silence over the first tenth of the range, so a shaft or
		# propeller turning over slowly (say, settling after a spawn) is not a
		# loud low drone.
		var fade := clampf((level - 0.02) / 0.1, 0.0, 1.0)
		sound.volume_db = linear_to_db(maxf(fade * (0.25 + 0.75 * minf(level, 1.0)), 0.0001))
		match type:
			"thruster":
				sound.volume_db -= 10.0   # a steady push should not drown everything else
			"turbine":
				sound.volume_db -= 4.0
				stats["whine"] = maxf(float(stats["whine"]), level)
			"wheel", "wheel_block":
				sound.volume_db -= 3.0
				stats["squeal"] = maxf(float(stats["squeal"]), level)
		match type:
			"motor", "pump", "wheel_block_motor":
				sound.pitch_scale = clampf(0.35 + level * 1.3, 0.2, 3.0)
			"propeller":
				sound.pitch_scale = clampf(0.4 + level * 1.4, 0.2, 3.0)
			"nozzle":
				sound.pitch_scale = clampf(0.7 + level * 0.4, 0.5, 1.6)
			"turbine":
				# The whine climbs with the spool.
				sound.pitch_scale = clampf(0.45 + level * 0.85, 0.3, 2.0)
			"wheel", "wheel_block":
				sound.pitch_scale = clampf(0.85 + level * 0.3, 0.6, 1.4)
			_:
				sound.pitch_scale = clampf(0.85 + level * 0.25, 0.5, 1.5)
		if machine.has("whine") and is_instance_valid(machine["whine"]):
			var whine: AudioStreamPlayer3D = machine["whine"]
			if type == "thruster":
				# A jet's turbine whine climbs with the throttle, loudest at mid power
				# before the roar takes over.
				wanted.append([distance, whine, true])
				whine.unit_size = clampf(size, 2.0, 80.0) * 0.8
				whine.max_distance = whine.unit_size * 120.0
				whine.volume_db = linear_to_db(maxf(fade * (0.35 + 0.4 * minf(level, 1.0)), 0.0001)) - 6.0
				whine.pitch_scale = clampf(0.5 + minf(level, 1.2) * 0.75, 0.4, 1.5)
				stats["whine"] = maxf(float(stats["whine"]), level)
			else:
				# An electric motor whines higher the faster it turns, quiet at a crawl.
				var high := clampf((level - 0.15) / 0.5, 0.0, 1.0)
				wanted.append([distance, whine, high > 0.01])
				whine.unit_size = sound.unit_size * 0.6
				whine.max_distance = sound.max_distance * 0.5
				whine.volume_db = linear_to_db(maxf(high * 0.5, 0.0001))
				whine.pitch_scale = clampf(0.5 + level * 0.9, 0.3, 2.5)


## The afterburner: a roar under the jet once it is near the most thrust it
## has made (the game's jets have no separate reheat; the top of the
## throttle is the afterburner).
func _run_burner(machine: Dictionary, thrust: float, distance: float, wanted: Array) -> void:
	if not machine.has("burner") or not is_instance_valid(machine["burner"]):
		return
	var burner: AudioStreamPlayer3D = machine["burner"]
	var share := thrust / maxf(float(machine["peak"]), 1.0)
	var roar := clampf((share - BURNER_SHARE) / (1.0 - BURNER_SHARE), 0.0, 1.0) * clampf(thrust / 15000.0, 0.0, 1.0)
	wanted.append([distance, burner, roar > 0.02])
	if roar <= 0.02:
		return
	stats["burner"] = maxf(float(stats["burner"]), roar)
	burner.unit_size = 40.0
	burner.max_distance = 8000.0
	burner.volume_db = linear_to_db(roar) + 2.0
	burner.pitch_scale = 0.9 + roar * 0.15


## How hard a tyre is sliding, 0 to 1: its sideways speed over the ground,
## and the gap between how fast it turns and how fast it rolls. Nothing when
## it is off the ground.
func _tyre_slide(source: Node, machine: Dictionary, outputs: Dictionary) -> float:
	var uid := int(machine["uid"])
	var body: RigidBody3D = source.piece_body(uid * 8 + 1)   # the tyre, when it spins on its own hub
	if body == null:
		body = source.piece_body(uid * 8)   # a solid wheel: it turns with what it is bolted to
	if body == null or not is_instance_valid(body) or body.freeze:
		return 0.0
	var marker: Node3D = machine["player"]
	var centre := marker.global_position
	var velocity := body.linear_velocity + body.angular_velocity.cross(centre - body.global_position)
	if velocity.length_squared() < 4.0:
		return 0.0
	var radius: float = machine["full"]
	var axle := marker.global_basis.x.normalized()
	var space := body.get_world_3d().direct_space_state
	var down := PhysicsRayQueryParameters3D.create(centre, centre + Vector3.DOWN * (radius + 0.35), Units.LAYER_WORLD)
	if space.intersect_ray(down).is_empty():
		return 0.0
	var sideways := absf(velocity.dot(axle))
	var along := (velocity - axle * velocity.dot(axle)).length()
	var spin := absf(float(outputs.get("speed", 0.0))) * TAU / 60.0 * radius   # rpm to m/s at the tread
	var skid := absf(along - spin) if outputs.has("speed") else 0.0
	return clampf((maxf(sideways, skid * 0.5) - 2.5) / 7.0, 0.0, 1.0)


# --- Jets flown by the game -----------------------------------------------------

## Enemy jets already carry a roar (enemy_jets.gd); this adds Doppler and an
## afterburner over it when their throttle is past 0.8 (where their flight
## model lights it).
func _run_air(ear: Vector3) -> void:
	for node in air:
		if not is_instance_valid(node) or not node.has_method("jets"):
			continue
		for item in node.jets():
			var jet: Dictionary = item
			var roar: AudioStreamPlayer3D = jet.get("sound") as AudioStreamPlayer3D
			if roar == null or not is_instance_valid(roar):
				continue
			if doppler and roar.doppler_tracking == AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED:
				roar.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP
			var burner: AudioStreamPlayer3D = _air_layers.get(roar)
			var lit := not bool(jet.get("dead", false)) and float(jet.get("throttle", 0.0)) > 0.8
			if burner == null:
				if not lit or not _streams.has("afterburner_loop"):
					continue
				burner = _machine_player(_streams["afterburner_loop"])
				burner.unit_size = 45.0
				burner.max_distance = 8000.0
				burner.volume_db = 3.0
				roar.add_child(burner)
				_air_layers[roar] = burner
			if lit and not burner.playing and roar.global_position.distance_to(ear) < burner.max_distance:
				burner.play()
			elif not lit and burner.playing:
				burner.stop()
	for key in _air_layers.keys():
		if not is_instance_valid(key):
			_air_layers.erase(key)


# --- Sonic booms ----------------------------------------------------------------

## Everything that can fly faster than sound: [id, world position, velocity].
func _movers() -> Array:
	var list: Array = []
	var riding := player != null and bool(player.seated)
	var sources: Array = []
	if spawner != null and bool(spawner.spawned):
		sources.append(["build", spawner])
	if fleet != null:
		for index in fleet.vehicles.size():
			var vehicle: Dictionary = fleet.vehicles[index]
			if is_instance_valid(vehicle["spawner"]) and bool((vehicle["spawner"] as Node).spawned):
				sources.append(["fleet%d" % index, vehicle["spawner"]])
	for pair in sources:
		var source: Node = pair[1]
		var fastest: Array = []
		for motion in source.body_motions():
			var velocity: Vector3 = motion[1]
			if fastest.is_empty() or velocity.length_squared() > (fastest[1] as Vector3).length_squared():
				fastest = motion
		if fastest.is_empty():
			continue
		# The build you are riding in can't boom at you.
		if riding and player.global_position.distance_to(fastest[0]) < 40.0:
			continue
		list.append([pair[0], fastest[0], fastest[1]])
	for node in air:
		if not is_instance_valid(node) or not node.has_method("air_targets"):
			continue
		for item in node.air_targets():
			var target: Dictionary = item
			list.append(["air%d_%d" % [node.get_instance_id(), int(target["id"])], target["position"], target["velocity"]])
	return list


## Booms for anything supersonic whose shock cone has just swept over `ear`.
## A thing faster than sound trails a cone of half-angle asin(1 / Mach);
## you hear the boom when you pass from outside it to inside it.
func check_booms(movers: Array, ear: Vector3, elapsed: float = 0.05) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	var seen := {}
	for item in movers:
		var mover: Array = item
		var id: String = mover[0]
		var at: Vector3 = mover[1]
		var velocity: Vector3 = mover[2]
		seen[id] = true
		var state: Dictionary = _booms.get(id, {"inside": false, "last": -100.0})
		var speed := velocity.length()
		var offset := ear - at
		var distance := offset.length()
		var inside := false
		if speed > SOUND_SPEED and distance < BOOM_REACH and distance > 1.0:
			var behind := offset.dot(-velocity / speed) / distance   # cos of the angle off the tail
			var half := asin(SOUND_SPEED / speed)
			inside = behind > cos(half)
		if inside and not bool(state["inside"]) and now - float(state["last"]) >= BOOM_GAP:
			state["last"] = now
			_boom(distance, speed)
		state["inside"] = inside
		_booms[id] = state
	for id in _booms.keys():
		if not seen.has(id):
			_booms.erase(id)


func _boom(distance: float, speed: float) -> void:
	stats["booms"] = int(stats["booms"]) + 1
	if _boom_player == null or _boom_player.stream == null:
		return
	# Louder close by and faster; a far boom is a dull thud.
	var loud := 6.0 - 20.0 * log(maxf(distance, 150.0) / 300.0) / log(10.0) * 0.6 + clampf((speed / SOUND_SPEED - 1.0) * 2.0, 0.0, 3.0)
	_boom_player.volume_db = clampf(loud, -30.0, 8.0)
	_boom_player.pitch_scale = clampf(1.15 - distance / 8000.0, 0.7, 1.15)
	_boom_player.play()


# --- Echoes ---------------------------------------------------------------------

## A gunshot or cannon heard again off the nearest hillsides, later and
## quieter, the way it rolls back off mountains.
func _echo(key: String, where: Vector3, loudness: float, reach: float, ear: Vector3 = Vector3(INF, 0.0, 0.0)) -> int:
	if terrain == null or (key != "gunshot" and key != "cannon"):
		return 0
	if ear.x == INF:
		ear = listener()
	_find_walls(ear)
	var now := Time.get_ticks_msec() / 1000.0
	var used := 0
	for item in _walls:
		if used >= 2:
			break
		var wall: Vector3 = Origin.to_world(item)
		var path := where.distance_to(wall) + wall.distance_to(ear)
		var direct := where.distance_to(ear)
		var delay := (path - direct) / SOUND_SPEED
		if delay < 0.25 or path > ECHO_REACH * 2.4:
			continue
		used += 1
		stats["echoes"] = int(stats["echoes"]) + 1
		var fall := 20.0 * log(path / maxf(direct, 30.0)) / log(10.0)
		_pending.append([now + delay, key, item, loudness - 9.0 - fall * 0.5, reach * 6.0, 0.82])
	return used


## Looks out round `ear` for the nearest ground well above it, in each of
## ECHO_RAYS directions. Kept until you move ECHO_REFRESH metres.
func _find_walls(ear: Vector3) -> void:
	var from := Origin.to_map(ear)
	if Vector2(from.x, from.z).distance_to(Vector2(_walls_from.x, _walls_from.z)) < ECHO_REFRESH:
		return
	_walls_from = from
	_walls.clear()
	var floor_height: float = terrain.height_at(from.x, from.z)
	var base := maxf(from.y, floor_height)
	var found: Array = []
	for index in ECHO_RAYS:
		var angle := TAU * index / ECHO_RAYS
		var way := Vector2(cos(angle), sin(angle))
		var step := 60.0
		while step <= ECHO_REACH:
			var x := from.x + way.x * step
			var z := from.z + way.y * step
			var ground: float = terrain.height_at(x, z)
			if ground > base + ECHO_RISE:
				found.append([step, Vector3(x, ground - ECHO_RISE * 0.5, z)])
				break
			step += 60.0 if step < 600.0 else 120.0
	found.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for item in found:
		_walls.append(item[1])


func walls() -> Array:
	return _walls


func _run_pending() -> void:
	if _pending.is_empty():
		return
	var now := Time.get_ticks_msec() / 1000.0
	var left: Array = []
	for item in _pending:
		var echo: Array = item
		if now >= float(echo[0]):
			_play_at(echo[1], Origin.to_world(echo[2]), echo[3], echo[4], echo[5])
		else:
			left.append(echo)
	_pending = left


func pending() -> Array:
	return _pending


# --- A closed cockpit -----------------------------------------------------------

## Adds a low-pass filter to the Effects and Ambience groups, switched on in
## a closed cockpit.
func _add_muffle() -> void:
	for pair in [["Effects", 1800.0], ["Ambience", 900.0]]:
		var index := AudioServer.get_bus_index(pair[0])
		if index == -1:
			continue
		var found := false
		for effect_index in AudioServer.get_bus_effect_count(index):
			if AudioServer.get_bus_effect(index, effect_index) is AudioEffectLowPassFilter:
				found = true
		if found:
			continue
		var filter := AudioEffectLowPassFilter.new()
		filter.cutoff_hz = pair[1]
		AudioServer.add_bus_effect(index, filter)
		AudioServer.set_bus_effect_enabled(index, AudioServer.get_bus_effect_count(index) - 1, false)


func set_muffled(on: bool) -> void:
	if on == _muffled:
		return
	_muffled = on
	for bus_name in ["Effects", "Ambience"]:
		var index := AudioServer.get_bus_index(bus_name)
		if index == -1:
			continue
		for effect_index in AudioServer.get_bus_effect_count(index):
			if AudioServer.get_bus_effect(index, effect_index) is AudioEffectLowPassFilter:
				AudioServer.set_bus_effect_enabled(index, effect_index, on)


func is_muffled() -> bool:
	return _muffled


## Seated with something solid of the build over your head and in front of
## your face: a canopy.
func _in_closed_cockpit() -> bool:
	if player == null or not bool(player.seated) or not player.is_inside_tree():
		return false
	var head: Vector3 = player.global_position + Vector3.UP * 1.45
	var forward := -player.global_basis.z
	if player.has_method("get_heading"):
		var heading: float = player.get_heading()
		forward = Vector3(-sin(heading), 0.0, -cos(heading))
	return roof_over(head, forward)


func roof_over(head: Vector3, forward: Vector3) -> bool:
	var space := get_viewport().world_3d.direct_space_state if is_inside_tree() else null
	if space == null:
		return false
	var up := PhysicsRayQueryParameters3D.create(head, head + Vector3.UP * 1.5, Units.LAYER_BODIES)
	if space.intersect_ray(up).is_empty():
		return false
	var ahead := PhysicsRayQueryParameters3D.create(head, head + forward * 2.5 + Vector3.UP * 0.2, Units.LAYER_BODIES)
	return not space.intersect_ray(ahead).is_empty()
