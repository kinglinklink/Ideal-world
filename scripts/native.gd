extends RefCounted
## The native sim kernel (native/, a GDExtension in C++): the one place that
## checks whether its library loaded and holds the switch (Build 70).
##
## The library does some of the physics tick's sums in C++: the logic gates
## (GateVM), the wings and the body drag (AeroKernel), and since Build 72 the
## drivetrain: turning and sliding joints, waiting reload gates and rockets
## (DriveKernel), and since Build 73 the seekers' target search (SeekKernel)
## and the stress model's loads (StressKernel); since Build 74 the seekers'
## whole tick, the impact detectors, the gates' inputs and outputs, the
## wings' readings and the stress and crash damage loops over the bodies;
## since Build 75 the world round you (TerrainKernel: the ground's heights,
## the lake map and the aim's look along the ground; WorldKernel: the
## highway, town and plane traffic with the cars' lamps, the ground targets,
## boats, blimps and birds, and the lake's waves).
## It gives exactly what the GDScript gives, to the last bit (the same sums
## in the same order), and
## the GDScript stays as the yardstick: with `enabled` off, or with no
## library (a load failure, or a platform it wasn't built for), everything
## runs the GDScript way, as before. The game never names a native class
## where the parser would see it, so it runs without the library.
##
## Settings > Game > "Native physics kernel" switches it (on by default when
## the library is there). `cross_check` runs both ways every tick, compares
## them and uses the GDScript's answer (tools/native_match_test.gd).

## Settings > Game: use the library when it is there.
static var enabled := true
## Both ways every tick, compared; the GDScript's forces are the ones used.
static var cross_check := OS.get_environment("IW_CROSS_CHECK") == "1"   # tests can turn it on (Build 77)
## What the cross-check found: ticks compared, differences, the first one.
static var cross_ticks := 0
static var cross_differences := 0
static var cross_first := ""
static var cross_ground_ticks := 0   # ticks compared with some wing in ground effect
static var cross_drive_ticks := 0    # ticks the drivetrain was compared
static var cross_held := 0           # reload gates and rockets the kernel would have held, compared
static var cross_seeks := 0          # seeker target searches compared
static var cross_seek_hits := 0      # of those, the ones that found something
static var cross_stress := 0         # bodies whose stress check was compared
static var cross_seek_ticks := 0     # seeker ticks compared whole (Build 74)
static var cross_seek_pushes := 0    # homing pushes compared
static var cross_stress_runs := 0    # stress checks compared whole, every body (Build 74)
static var cross_crash_ticks := 0    # crash damage ticks compared
static var cross_crash_events := 0   # of those, knocks read and bodies past the safe g
static var cross_detectors := 0      # impact detector ticks compared
static var cross_lamps := 0          # traffic cars' lamps compared (Build 75)
static var cross_highway := 0        # highway rail cars' ticks compared
static var cross_town := 0           # town rail cars' ticks compared
static var cross_heights := 0        # ground heights and lake lookups compared
static var cross_ground_hits := 0    # shots and aims along the ground compared
static var cross_ground := 0         # ground target vehicles' drives compared
static var cross_ground_lists := 0   # ground target lists compared
static var cross_boats := 0          # boats' ticks compared
static var cross_water := 0          # water heights compared
static var cross_blimps := 0         # blimps' ticks compared
static var cross_blimp_lists := 0    # blimp target lists compared
static var cross_planes := 0         # traffic planes' ticks compared
static var cross_birds := 0          # bird groups' moves compared
static var cross_sensors := 0        # machines' sensor ticks compared (Build 77)
static var cross_thrusters := 0      # machines' thruster ticks compared (Build 77)
static var cross_floats := 0         # floating bodies' checks compared (Build 77)
static var cross_targets := 0        # seekers' target lists compared (Build 77)
static var cross_rockets := 0        # rocket ticks compared, all of them (Build 78)
static var cross_refreshes := 0      # bodies' masses, inertia and floats compared (Build 78)
static var cross_guns := 0           # combat ticks with the guns compared (Build 80)
static var cross_explosives := 0     # combat ticks with the explosives' detonate links compared (Build 80)
static var cross_respawns := 0       # builds spawned again with their weld groups kept, welded again (Build 79)
static var cross_drags := 0          # bodies' outlines for drag compared (Build 79)
static var cross_trees := 0          # load tree neighbours from the noted neighbours and found again (Build 79)
static var cross_regroups := 0       # weld groups after a break, from the noted neighbours and sorted again (Build 79)
static var cross_inputs := 0         # machines' key and mouse inputs compared (Build 77)
static var cross_controls := 0       # control-surface hinge ticks compared (Build 80)
static var cross_wheels := 0         # wheel block ticks compared (Build 81)

static var _checked := false
static var _loaded := false


## True when the library loaded and has all its classes.
static func loaded() -> bool:
	if not _checked:
		_checked = true
		_loaded = ClassDB.class_exists("GateVM") and ClassDB.class_exists("AeroKernel") \
				and ClassDB.class_exists("DriveKernel") and ClassDB.class_exists("SeekKernel") \
				and ClassDB.class_exists("StressKernel") and ClassDB.class_exists("WorldKernel") \
				and ClassDB.class_exists("TerrainKernel") \
				and ClassDB.class_exists("MachineKernel") and ClassDB.class_exists("ControlKernel") \
				and ClassDB.class_exists("WheelKernel")
	return _loaded


## True when the native path should run: the library is there and switched on.
static func active() -> bool:
	return enabled and loaded()


## A new native object of the class named (GateVM or AeroKernel), or null.
static func make(class_title: String) -> Object:
	if not loaded():
		return null
	return ClassDB.instantiate(class_title)


## Notes a difference the cross-check found.
## True with IW_SEED set: tests that compare two runs of the game to the
## last bit (Build 77), so nothing may depend on how fast a thread is.
static var repeatable := OS.get_environment("IW_SEED") != ""


## A random number generator seeded at random, or, with IW_SEED set (tests
## that compare two runs of the game, Build 77), from that and `name`.
static func seed_rng(rng: RandomNumberGenerator, name: String) -> void:
	var fixed := OS.get_environment("IW_SEED")
	if fixed == "":
		rng.randomize()
	else:
		rng.seed = hash(fixed + "/" + name)


static func note_difference(text: String) -> void:
	cross_differences += 1
	if cross_first == "":
		cross_first = text
		if OS.get_environment("IW_CROSS_CHECK") == "1":
			print("NATIVE DIFFERENCE: ", text)


static func reset_check() -> void:
	cross_ticks = 0
	cross_differences = 0
	cross_first = ""
	cross_ground_ticks = 0
	cross_drive_ticks = 0
	cross_held = 0
	cross_seeks = 0
	cross_seek_hits = 0
	cross_stress = 0
	cross_seek_ticks = 0
	cross_seek_pushes = 0
	cross_stress_runs = 0
	cross_crash_ticks = 0
	cross_crash_events = 0
	cross_detectors = 0
	cross_lamps = 0
	cross_highway = 0
	cross_town = 0
	cross_heights = 0
	cross_ground_hits = 0
	cross_ground = 0
	cross_ground_lists = 0
	cross_boats = 0
	cross_water = 0
	cross_blimps = 0
	cross_blimp_lists = 0
	cross_planes = 0
	cross_birds = 0
	cross_inputs = 0
	cross_controls = 0
	cross_wheels = 0
	cross_refreshes = 0
	cross_regroups = 0
	cross_trees = 0
	cross_drags = 0
	cross_respawns = 0
	cross_guns = 0
	cross_explosives = 0
	cross_rockets = 0
	cross_targets = 0
	cross_floats = 0
	cross_thrusters = 0
	cross_sensors = 0
