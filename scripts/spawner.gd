extends Node3D
## Spawn: turns the build into moving bodies and runs its machines.
##
## Parts that touch face to face, or overlap, are welded into one rigid body
## with their combined mass and centre of mass. Gravity and collisions then
## act on it.
##
## A "machine" part (hinge, motor, piston, wheel and so on) comes apart into
## pieces when spawned. Each piece welds to what touches it, and the pieces
## are held together by a joint, so one side can turn or slide on the other.
## MACHINES below lists them.
##
## Every tick this script then runs the machines: drives, sliders, springs,
## the gear train, thrusters and the air on aero panels. Signals are read
## from input blocks while the character is seated.
##
## Parts have health. combat.gd deals the damage; this script removes a part
## whose health runs out, and if that leaves a body in separate chunks, each
## chunk becomes a body of its own.
##
## Special cases from the design: a dynamic offsetter is invisible and
## untouchable once spawned, but still welds. A body that contains an anchor
## block, or any part made of the frictionless surface material, is fixed.

const HitMarks = preload("res://scripts/hit_marks.gd")
const Units = preload("res://scripts/units.gd")
const PartLibrary = preload("res://scripts/part_library.gd")
const MaterialLibrary = preload("res://scripts/material_library.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const FailureLog = preload("res://scripts/failure_log.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")
const Aero = preload("res://scripts/aero.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Stress = preload("res://scripts/stress.gd")
const Weather = preload("res://scripts/weather.gd")
const Profiler = preload("res://scripts/profiler.gd")
const Native = preload("res://scripts/native.gd")
const ThrustPlume = preload("res://scripts/thrust_plume.gd")

## Emitted when a part's health runs out and it is removed.
signal part_destroyed(uid: int, type: String, at: Vector3, props: Dictionary)
## Parts made while spawned (a reload gate's new payload), for the scripts
## that look after parts of each kind to take them on.
signal parts_added(uids: Array)
## Every body was just picked up and put down somewhere else, stopped dead
## (To runway): anything that measures a change of speed starts afresh.
signal teleported

const TOUCH := 0.0004   # metres; faces this close together count as touching
const BUCKET := 1.0     # metres; size of the sorting boxes used to find neighbours
const PIECES := 8       # a part's pieces are numbered uid * PIECES + 0, 1, 2 ...

const SERVO_GAIN := 0.2      # share of a position error a servo or piston sets out to close each tick
const SOLENOID_SPEED := 5.0  # m/s; a solenoid snaps across as fast as its force allows, up to this
const WATER_DENSITY := 1000.0   # kg/m^3
const WATER_DRAG := 0.5         # drag coefficient of a submerged float
const CRASH_SECONDS := 0.05     # over which a body's change of speed is measured for crash damage (_crash_window ticks, Build 89)
const CRASH_SAFE_G := 20.0      # average g over that time that does no harm
const CRASH_DAMAGE_PER_SECOND := 12.0   # HP per kg of part, per g over the safe level, per second (0.05 a tick at 240 a second)
const CRASH_GRACE := 1.0        # seconds after spawning before knocks count, while things settle
const KNOCK_DAMAGE := 3.0       # HP per kg of part at a knock's contact, per (g over the safe level)^2
const KNOCK_REACH := 0.6        # metres a knock's harm reaches at the safe level...
const KNOCK_REACH_PER_G := 0.025 # ...and how much further for each g over it
const KNOCK_SHARE := 0.4        # share of a knock's change of speed the push from outside must account for
const KNOCK_LOOK_G := 4.0       # a body's change of speed in one tick past this has its contacts read, to find where it was hit
## How easily each kind of part breaks in a knock, against its material's
## strength: lights, nose cones and thin panels go first; what sits inside
## a machine (logic, sensors, the seat) is shielded by the rest.
const KNOCK_FRAGILE := {
	"light_panel": 4.0, "cone": 2.5, "half_cone": 2.5, "frustum": 2.0, "half_frustum": 2.0,
	"aero_panel": 2.0, "aero_panel_skin": 2.0, "aero_panel_triangle": 2.0, "aero_panel_triangle_skin": 2.0,
	"aero_panel_dragless": 2.0, "camera": 2.0,
}
const KNOCK_SHIELDED := ["number_gate", "boolean_gate", "pid_controller", "input_block", "gamepad_input",
	"mouse_click", "hud_indicator", "instrument", "speed_sensor", "attitude_sensor", "seat", "ejection_seat", "seeker",
	"impact_detector", "reload_gate"]
const KNOCK_SHIELD := 0.15
const BODY_DRAG := 1.0          # drag coefficient of a body's outline (a flat face square to the air is 1.2, a rounded one less)
const FLOAT_CELL := 1.0         # metres; floats are merged into cubes this size
const MAX_AIR_CELLS := 1500000  # bigger builds skip the sealed-air search

## The parts that come apart when spawned. Places and sizes are fractions of
## the part's own size, along the part's own axes.
##   role    what runs it; see _add_turner and _add_slider
##   pieces  one entry each: [model name, middle, size of the box it fills,
##           trim]. Trim scales the piece's collision box, so a square piece
##           has room to turn. A piece welds to whatever touches its box.
##   joints  one entry each: [piece, piece, kind, axis (0 = X, 1 = Y, 2 = Z),
##           a point on the axis]. Kinds: "hinge" turns about the axis,
##           "slide" moves along it, "ball" swivels about the point, and
##           "end" is a linkage bar's end, set by its End joints setting.
const MACHINES := {
	# Two leaves on a pin.
	"hinge": {"role": "hinge",
		"pieces": [["base", Vector3(0, -0.25, 0), Vector3(1, 0.5, 1), Vector3(1, 1, 1)],
			["top", Vector3(0, 0.25, 0), Vector3(1, 0.5, 1), Vector3(1, 1, 1)]],
		"joints": [[0, 1, "hinge", 0, Vector3(0, 0, 0)]]},
	# A housing, with the output on the top face turning about the shaft.
	"motor": {"role": "motor",
		"pieces": [["base", Vector3(0, -0.125, 0), Vector3(1, 0.75, 1), Vector3(1, 1, 1)],
			["top", Vector3(0, 0.375, 0), Vector3(1, 0.25, 1), Vector3(0.7, 1, 0.7)]],
		"joints": [[0, 1, "hinge", 1, Vector3(0, 0, 0)]]},
	"servo": {"role": "servo",
		"pieces": [["base", Vector3(0, -0.125, 0), Vector3(1, 0.75, 1), Vector3(1, 1, 1)],
			["top", Vector3(0, 0.375, 0), Vector3(1, 0.25, 1), Vector3(0.7, 1, 0.7)]],
		"joints": [[0, 1, "hinge", 1, Vector3(0, 0, 0)]]},
	# A heavy servo for swinging whole wings: the same pieces and joint.
	"sweep_actuator": {"role": "servo",
		"pieces": [["base", Vector3(0, -0.125, 0), Vector3(1, 0.75, 1), Vector3(1, 1, 1)],
			["top", Vector3(0, 0.375, 0), Vector3(1, 0.25, 1), Vector3(0.7, 1, 0.7)]],
		"joints": [[0, 1, "hinge", 1, Vector3(0, 0, 0)]]},
	# A plate on the bottom and a leaf standing at the back (-Z), hinged
	# along the edge they share.
	"door_hinge_servo": {"role": "servo",
		"pieces": [["base", Vector3(0, -0.4375, 0), Vector3(1, 0.125, 1), Vector3(1, 1, 1)],
			["top", Vector3(0, 0.0625, -0.4375), Vector3(1, 0.875, 0.125), Vector3(1, 1, 1)]],
		"joints": [[0, 1, "hinge", 0, Vector3(0, -0.3125, -0.3125)]]},
	# Two halves that swivel on a ball.
	"ball_joint": {"role": "ball",
		"pieces": [["base", Vector3(0, -0.25, 0), Vector3(1, 0.5, 1), Vector3(1, 1, 1)],
			["top", Vector3(0, 0.25, 0), Vector3(1, 0.5, 1), Vector3(1, 1, 1)]],
		"joints": [[0, 1, "ball", 1, Vector3(0, 0, 0)]]},
	# A housing that welds by its four sides, and a shaft through it that
	# welds by its two ends and turns freely.
	"bearing": {"role": "bearing",
		"pieces": [["base", Vector3(0, 0, 0), Vector3(1, 0.75, 1), Vector3(1, 1, 1)],
			["top", Vector3(0, 0, 0), Vector3(0.3, 1, 0.3), Vector3(1, 1, 1)]],
		"joints": [[0, 1, "hinge", 1, Vector3(0, 0, 0)]]},
	# A barrel, and a rod end on top that runs out along the barrel's axis.
	"piston": {"role": "piston",
		"pieces": [["base", Vector3(0, -0.125, 0), Vector3(1, 0.75, 1), Vector3(1, 1, 1)],
			["top", Vector3(0, 0.375, 0), Vector3(1, 0.25, 1), Vector3(1, 1, 1)]],
		"joints": [[0, 1, "slide", 1, Vector3(0, 0, 0)]]},
	# Fluid and combustion cylinders: a barrel and a rod end like a piston's,
	# moved by the pressure inside (engines.gd) instead of a drive.
	"fluid_cylinder": {"role": "cylinder",
		"pieces": [["base", Vector3(0, -0.125, 0), Vector3(1, 0.75, 1), Vector3(1, 1, 1)],
			["top", Vector3(0, 0.375, 0), Vector3(1, 0.25, 1), Vector3(1, 1, 1)]],
		"joints": [[0, 1, "slide", 1, Vector3(0, 0, 0)]]},
	"combustion_cylinder": {"role": "cylinder",
		"pieces": [["base", Vector3(0, -0.125, 0), Vector3(1, 0.75, 1), Vector3(1, 1, 1)],
			["top", Vector3(0, 0.375, 0), Vector3(1, 0.25, 1), Vector3(1, 1, 1)]],
		"joints": [[0, 1, "slide", 1, Vector3(0, 0, 0)]]},
	"solenoid": {"role": "solenoid",
		"pieces": [["base", Vector3(0, -0.125, 0), Vector3(1, 0.75, 1), Vector3(1, 1, 1)],
			["top", Vector3(0, 0.375, 0), Vector3(1, 0.25, 1), Vector3(1, 1, 1)]],
		"joints": [[0, 1, "slide", 1, Vector3(0, 0, 0)]]},
	# Two end plates that move toward and away from each other.
	"spring": {"role": "spring",
		"pieces": [["base", Vector3(0, -0.25, 0), Vector3(1, 0.5, 1), Vector3(1, 1, 1)],
			["top", Vector3(0, 0.25, 0), Vector3(1, 0.5, 1), Vector3(1, 1, 1)]],
		"joints": [[0, 1, "slide", 1, Vector3(0, 0, 0)]]},
	# Journals that weld by the two ends (along X), and the webs and crank
	# pin between them, which turn and weld by the other four faces.
	"crankshaft": {"role": "crank",
		"pieces": [["base", Vector3(0, 0, 0), Vector3(1, 0.3, 0.3), Vector3(1, 1, 1)],
			["top", Vector3(0, 0, 0), Vector3(0.5, 1, 1), Vector3(1, 0.7, 0.7)]],
		"joints": [[0, 1, "hinge", 0, Vector3(0, 0, 0)]]},
	# A hub that welds by the two ends of the axle (along X), and the tyre,
	# which turns on it. Only when the wheel is set to spin freely.
	"wheel": {"role": "wheel",
		"pieces": [["base", Vector3(0, 0, 0), Vector3(1, 0.3, 0.3), Vector3(1, 1, 1)],
			["top", Vector3(0, 0, 0), Vector3(0.8, 1, 1), Vector3(1, 1, 1)]],
		"joints": [[0, 1, "hinge", 0, Vector3(0, 0, 0)]]},
	# A bar with a joint at each end. Each end welds to what touches it.
	"linkage_bar": {"role": "link",
		"pieces": [["bar", Vector3(0, 0, 0), Vector3(0.84, 1, 1), Vector3(1, 1, 1)],
			["end_a", Vector3(-0.46, 0, 0), Vector3(0.08, 1, 1), Vector3(1, 1, 1)],
			["end_b", Vector3(0.46, 0, 0), Vector3(0.08, 1, 1), Vector3(1, 1, 1)]],
		"joints": [[0, 1, "end", 1, Vector3(-0.46, 0, 0)], [0, 2, "end", 1, Vector3(0.46, 0, 0)]]},
	# Two plates that turn against each other, or grip.
	"clutch": {"role": "clutch",
		"pieces": [["base", Vector3(0, -0.25, 0), Vector3(1, 0.5, 1), Vector3(0.7, 1, 0.7)],
			["top", Vector3(0, 0.25, 0), Vector3(1, 0.5, 1), Vector3(0.7, 1, 0.7)]],
		"joints": [[0, 1, "hinge", 1, Vector3(0, 0, 0)]]},
	# A caliper that welds by the +X face, and a disc on a hub that welds by
	# its two ends (along Y) and turns with whatever shaft runs through it.
	"brake": {"role": "brake",
		"pieces": [["base", Vector3(0.3, 0, 0), Vector3(0.4, 1, 0.45), Vector3(1, 1, 1)],
			["top", Vector3(0, 0, 0), Vector3(0.6, 1, 0.6), Vector3(1, 1, 1)]],
		"joints": [[0, 1, "hinge", 1, Vector3(0, 0, 0)]]},
}

var spawned := false
var engines: Node = null       # engines.gd: pressures for cylinders, fuel for thrusters
var generation := 0            # goes up by one at every spawn, so other scripts can tell a new one
var occupied_seat := 0         # uid of the seat the character is sitting in; set by the build controller

var _records: Dictionary = {}      # uid -> part record, as spawned
var _dead: Dictionary = {}         # uid -> true for parts that have been destroyed
var _health: Dictionary = {}       # uid -> health points left
var _hurt: Dictionary = {}         # uid -> true for the parts that have taken damage (hurt_parts, Build 87)
var _boxes: Dictionary = {}        # piece -> its bounding box in the grid's space, for welding
var _pieces: Dictionary = {}       # piece -> {"uid", "body", "mesh", "collider", "extras", "mass", "friction", "centre", "place"}
var _bodies: Array = []            # every RigidBody3D
var terrain: Node3D = null         # terrain.gd, to tell lake from dry land
var _floats: Dictionary = {}       # body -> [PackedVector3Array points in the body, PackedFloat32Array volumes, reach]
var _air: Dictionary = {}          # body -> [PackedVector3Array, PackedFloat32Array]: sealed air, merged into cubes
var _drag: Dictionary = {}         # body -> {"count": pieces it was worked out for, "axes": [[area m², point in the body], x3]}
var _speed_history: Dictionary = {} # body -> Array of its last _crash_window + 1 velocities, for crash damage
## CRASH_SECONDS in ticks, and the crash damage a tick, at the physics rate
## now (Settings' "physics at 120": 12 and 0.05 at 240, 6 and 0.1 at 120).
var _crash_window := 12
var _crash_damage := 0.05
var _g_proof := false              # a seat asks for no wear from hard flying: only knocks do crash damage
var _since_touch: Dictionary = {}  # body -> ticks since it last touched anything (with _g_proof)
var _hits: Dictionary = {}         # body -> [point in the body, impulse weight, tick] of its latest knock from outside
var _knock_peak: Dictionary = {}   # body -> g over the safe level already turned into damage, this knock
var _crash_tick := 0
var _alive_time := 0.0             # seconds since spawning
var _crash_kernel: Object = null    # the native loop over the bodies for crash damage (Build 74)
var _crash_log = null               # with the cross-check: what the GDScript loop did, noted
var _parked: Dictionary = {}       # body -> [linear velocity, angular velocity] while parked far from the player
var parked := false
var race_hold := false             # held parked at a race start (races.gd)
var gear_conflicts := 0            # gear trains whose ratios disagree, found at spawn
var conflict_gears: Dictionary = {} # gear uid -> true for gears in a train whose ratios disagree
var gear_load: Dictionary = {}     # gear uid -> torque through its teeth, N m, smoothed (for the inspector)
var held_body: RigidBody3D = null  # the body held fixed on the test stand, or null
var air_force := Vector3.ZERO      # aero forces summed since the test stand last read them (world, N x ticks)
var air_moment := Vector3.ZERO     # and their moment about the held body's centre of mass (N m x ticks)
var air_ticks := 0
var _anchors: Dictionary = {}      # hidden control part uid -> [piece it rides with, offset in that piece's body]
## Pieces whose shape is not their whole box (wedges, triangles, round and
## hollow parts): piece -> [type, part's axes, middle (grid, m), size (m)].
## Welding checks they really meet, not just their boxes.
static var _shaped: Dictionary = {}
var _own_shaped: Dictionary = {}
# Build 79: whether two shaped pieces' real shapes meet (`_shapes_meet`), kept
# for each pair once worked out. A piece's box and shape never change while
# the build is out, so the answer holds until the next spawn; breaking a part
# then sorts the rest into weld groups without testing hundreds of points
# per pair again. Swapped in with `_shaped`.
static var _meets: Dictionary = {}
var _own_meets: Dictionary = {}
# Build 79: each piece's neighbours that it would weld to, leaving aside which
# piece of a machine it picks (`_chooses`, which can change as a machine's
# pieces go): noted while the build is welded at spawn. A body that lost a
# part is sorted into weld groups from these (`_regroup`), without going
# through the sorting boxes again. Swapped in with `_shaped`.
static var _near: Dictionary = {}
var _own_near: Dictionary = {}
var _merge_shares: Dictionary = {}   # Build 79: piece -> its share of its body's merged mesh (_rebuild_merge)
static var _noting_near := false
# Build 79: the weld groups, neighbours and meetings of the last few builds
# spawned, by their parts (`spawn`): hash of the records, colours left out ->
# [their uids in order, those records, the groups, the neighbours, the meetings].
static var _weld_cache: Dictionary = {}
const WELD_CACHE := 32
## Drawing: the plain shapes of each body are merged into one mesh per
## material, so a big build is a few draw calls rather than one per part.
## Their own meshes stay, hidden, and come back when a part needs its own
## look (scorch marks, the stress view).
const MERGE_EVERY := 0.25          # seconds between rebuilds of one body's merged mesh
var merging := true
var _merged: Dictionary = {}       # body -> [MeshInstance3D, piece count it was built from, clock when built]
var _unmerged: Dictionary = {}     # piece -> true: drawn on its own
var _merge_clock := 0.0
var _merged_for_stress := false   # this build's _shaped (every spawner shares the static one while welding)
var _belt_mesh: MeshInstance3D = null
var applied: Dictionary = {}       # piece -> force put on it this check (world), for stress.gd
var mass_changes := 0              # goes up whenever a part's mass changes (stress.gd keeps its masses by it)
var stress: Node = null            # stress.gd
## Damage from hard knocks (Settings): on unless switched off.
static var crash_damage := true
var _body_pieces: Dictionary = {}  # body -> Array of the pieces in it
var _body_count := 0               # for naming bodies
var _shapes: Dictionary = {}       # collision shapes, shared between identical pieces
var _fixed_buckets: Dictionary = {}   # sorting box -> immovable pieces reaching into it
var _grid_frame := Transform3D.IDENTITY

var _joints: Array = []        # {"node", "uid", "a", "b", "local"}: local is the joint's frame inside a's body
var _seats: Dictionary = {}    # seat uid -> [piece, its transform inside the body, its size in metres]
var _cameras: Dictionary = {}  # camera uid -> [the piece it rides on, its transform from that piece]
var _thrusters: Array = []     # [piece, transform inside the body, thrust in newtons, links, flame]
var _gyros: Array = []         # gyro stabilisers: [piece, transform inside the body, props, links]
var _panels: Array = []        # aero panels: [piece, centre inside the body, normal inside it, area, dragless, living skin]
var _wheel_pose_frame := -1        # the physics frame _wheel_poses is from (wheel_pose)
var _wheel_poses: Array = []
var _controls: Array = []      # control-surface hinges (Build 80); see _find_controls
var _control_kernel: Object = null   # the native ControlKernel, or null
var _control_key: Array = []   # what it was set up for (see _control_kernel_key)
var _control_moved: Dictionary = {}  # panel piece -> true: posed since spawning (for tests)
var _control_seen := -1        # _change_count when the hinges last looked at what broke off
# The native wings and body drag (Build 70, native.gd): an AeroKernel set up
# for the bodies and panels as they stand, set up again when they change.
var _machine_kernel: Object = null   # native.gd's MachineKernel (Build 77)
var _thrust_log = null   # Native.cross_check: what _run_thrusters_gd did
var _air_kernel: Object = null
var _air_key: Array = []       # what the kernel was set up for (see _air_kernel_key)
var _air_version := 0          # goes up whenever a body's pieces change, or its mass and centre other than by set_part_mass
var _mass_version := 0         # goes up when set_part_mass changes a body's mass and centre (Build 77)
var _air_mass_seen := 0        # _mass_version the air kernel last took
var _air_bodies: Array = []    # the kernel's bodies: those with panels (in _run_aero's order), then those with drag
var _air_aero_count := 0       # how many of _air_bodies have panels
var _air_owners: Array = []    # the body of each panel in _panels
var _air_uids: Array = []      # the piece of each panel in _panels
var _air_ordnance: Array = []  # bodies whose drag stays in GDScript (_ordnance_drag)
var _air_craft_of := PackedInt32Array()   # per body with panels: which craft (bodies joined to each other) it is in
var _air_record: Dictionary = {}   # with the cross-check on: what the GDScript did this tick
var _drive_kernel: Object = null   # the native drivetrain (DriveKernel), or null
var _drive_key: Array = []         # what it was set up for (see _drive_kernel_key)
var _drive_turners: Array = []     # the kernel's turning joints, in _turners' order
var _drive_sliders: Array = []     # the kernel's sliding joints, in _sliders' order
var _drive_stale := false          # the kernel has moved on from the _turners dictionaries
var _drive_record: Array = []      # with the cross-check on: the GDScript's joint settings and wakes
var _inputs: Dictionary = {}   # input block uid -> its keys and what it is putting out
var _mice: Dictionary = {}     # mouse click block uid -> {"button", "mode", "was_down", "latched", "pressed", "x", "y"}
var _pads: Dictionary = {}     # controller input block uid -> its settings and state; see _new_pad_state
var _outputs: Dictionary = {}  # part uid -> {output id: number}
## Build 77: true while some native gates' outputs wait in their registers;
## gate_flush (logic.gd flush_gate_outputs) puts them in _outputs.
var gate_outputs_stale := false
var gate_waiting: Dictionary = {}   # uid -> true for those gates
var gate_flush: Callable
var _turners: Array = []       # every joint that turns about an axis; see _add_turner
var _sliders: Array = []       # pistons, solenoids and springs; see _add_slider
var _gears: Dictionary = {}    # gear or pulley uid -> where it is and what it turns against; see _find_gears
var _meshes: Array = []        # pairs of gears or pulleys that turn together; see _find_meshes
var _racks: Array = []         # racks, each with the gears that drive it
var _flame_mesh: Mesh = null
## Build 96: one plume per nozzle (thrust_plume.gd): [plume, the rearmost
## thruster's flame, its members [uid, thrust in newtons], burner stage?, engine?,
## the afterburner's own controls [[uid, output], ...]].
## Made again whenever the number of thrusters changes.
var _plumes: Array = []
var _plume_count := -1
var _plume_root: Node3D = null
const BURNER_FULL := 0.4   # with no afterburner control held: this share of the afterburner thrusters' rating shows as full
const PILOT_INPUTS := ["input_block", "gamepad_input", "mouse_click"]
const BURNER_PADS := ["LT / L2 trigger"]
const BURNER_KEYS := ["Shift"]
var _reload_gates: Dictionary = {}  # reload gate uid -> see _find_reload_payloads
var _payload_safe: Dictionary = {}  # payload part uid -> time alive until which its explosives can't be set off
var _changed_bodies: Dictionary = {}   # body -> true: weigh again after this tick's reload gates
var _change_count := 0         # goes up whenever parts are destroyed or move between bodies
var _next_uid := 1             # the uid the next part made while spawned gets

# The physics engine's joint motors may count a positive speed either way
# round. Jolt's are known (a hinge motor turns its second body backwards
# about the hinge's Z, a slider motor moves it forwards along X), measured
# with two loose bodies and nothing else touching them. With any other
# engine the first time a drive moves, its answer is compared with what was
# asked, and the sign is settled for good: once for turning, once for
# sliding. That vote can be fooled by a build landing on its own pistons as
# it spawns, so it is not used where the answer is known.
static var _on_jolt: bool = str(ProjectSettings.get_setting("physics/3d/physics_engine", "")) == "Jolt Physics"
var _turn_sign := -1.0
var _turn_sign_known := _on_jolt
var _turn_votes := 0
var _slide_sign := 1.0
var _slide_sign_known := _on_jolt
var _slide_votes := 0


# --- Machines and pieces -----------------------------------------------------

## The MACHINES entry for a part, or {} for a part that stays in one piece.
## The uid of the part a piece belongs to.
static func _uid_of(piece: int) -> int:
	return floori(float(piece) / PIECES)


static func machine_of(record: Dictionary) -> Dictionary:
	var type: String = record["type"]
	if not MACHINES.has(type):
		return {}
	if is_control_surface(record):
		return {}   # a hinge with no joint: one piece, welded both sides (Build 80)
	if type == "wheel":
		var props: Dictionary = record.get("props", {})
		if not bool(props.get("free_spinning", true)):
			return {}   # a solid wheel, for bolting to a motor
	return MACHINES[type]


static func piece_count(record: Dictionary) -> int:
	var machine: Dictionary = machine_of(record)
	if machine.is_empty():
		return 1
	var listed: Array = machine["pieces"]
	return listed.size()


## One piece's entry from its machine: [model name, middle, size, trim].
static func _piece_spec(piece: int, record: Dictionary) -> Array:
	var listed: Array = machine_of(record)["pieces"]
	return listed[piece % PIECES]


## The middle of a machine's piece, in the grid's space, in metres.
static func _piece_middle(piece: int, record: Dictionary) -> Vector3:
	var rot: Basis = record["rot"]
	var size_units: Vector3i = record["size"]
	var middle: Vector3 = _piece_spec(piece, record)[1]
	return Vector3(record["pos"] as Vector3i) * Units.UNIT + rot * (middle * Units.to_metres(size_units))


## The size of a machine's piece along the part's own axes, in metres.
static func _piece_size(piece: int, record: Dictionary) -> Vector3:
	var size_units: Vector3i = record["size"]
	var share: Vector3 = _piece_spec(piece, record)[2]
	return share * Units.to_metres(size_units)


## The bounding box of a piece, in the grid's space.
static func _piece_box(piece: int, record: Dictionary) -> AABB:
	if machine_of(record).is_empty():
		return BuildGrid.bounds_of(record)
	var rot: Basis = record["rot"]
	var half: Vector3 = _piece_size(piece, record) * 0.5
	var reach: Vector3 = (rot.x * half.x).abs() + (rot.y * half.y).abs() + (rot.z * half.z).abs()
	var centre: Vector3 = _piece_middle(piece, record)
	return AABB(centre - reach, reach * 2.0)


## The mass of a piece in kilograms. A machine's mass is shared among its
## pieces by the size of the box each fills.
static func _piece_mass(piece: int, record: Dictionary) -> float:
	var machine: Dictionary = machine_of(record)
	var whole: float = BuildGrid.mass_of(record) * float(record.get("solid_share", 1.0))
	if machine.is_empty():
		return whole
	var total := 0.0
	var mine := 0.0
	var listed: Array = machine["pieces"]
	for index in listed.size():
		var spec: Array = listed[index]
		var box: Vector3 = spec[2]
		var volume: float = box.x * box.y * box.z
		total += volume
		if index == piece % PIECES:
			mine = volume
	return whole * mine / total


## A piece's centre of mass, in the grid's space.
static func _piece_centre(piece: int, record: Dictionary) -> Vector3:
	if machine_of(record).is_empty():
		return BuildGrid.centroid_of(record)
	return _piece_middle(piece, record)


# --- Spawning ----------------------------------------------------------------

## Builds the bodies from everything on the grid. Returns a short report:
## {"parts", "bodies", "mass" (kg), "hinges" (joints free to move), "locked"
## (joints whose two sides ended up welded to the same body, so they cannot
## move), "thrusters", "panels"}.
func _ready() -> void:
	stress = Stress.new()
	stress.name = "Stress"
	stress.spawner = self
	add_child(stress)


static func is_hidden_control(record: Dictionary) -> bool:
	return BuildGrid.is_hidden_control(record)


func spawn(grid: Node3D) -> Dictionary:
	despawn()
	_grid_frame = grid.global_transform
	for uid in grid.all_uids():
		_records[uid] = grid.get_part(uid)
	var forced := _apply_offsetters()
	_count_overlaps_once()
	_reload_gates.clear()
	_payload_safe.clear()
	_next_uid = 1
	for uid in _records:
		_next_uid = maxi(_next_uid, int(uid) + 1)
	_find_reload_payloads()
	_g_proof = false
	for uid in _records:
		var record: Dictionary = _records[uid]
		if PartLibrary.is_seat(str(record["type"])) and bool((record.get("props", {}) as Dictionary).get("g_proof", false)):
			_g_proof = true
	_since_touch.clear()
	_hits.clear()
	_knock_peak.clear()
	_alive_time = 0.0
	_parked.clear()
	parked = false
	conflict_gears.clear()
	gear_load.clear()
	_anchors.clear()
	held_body = null
	_merged.clear()
	_unmerged.clear()
	_merge_shares.clear()
	_merged_for_stress = false

	# Every piece and its box.
	_shaped = {}
	_own_shaped = _shaped
	_meets = {}
	_own_meets = _meets
	_near = {}
	_own_near = _near
	var all_pieces: Array = []
	for uid in _records:
		var part_uid: int = uid
		var record: Dictionary = _records[part_uid]
		_hurt.erase(part_uid)
		if is_hidden_control(record):
			_health[part_uid] = INF
			continue
		var material: String = record["material"]
		var immovable: bool = MaterialLibrary.is_immovable(material)
		if immovable:
			_health[part_uid] = INF
		else:
			_health[part_uid] = BuildGrid.mass_of(record) * float(MaterialLibrary.info(material)["strength"])
		for index in piece_count(record):
			var piece: int = part_uid * PIECES + index
			var box: AABB = _piece_box(piece, record)
			_boxes[piece] = box
			all_pieces.append(piece)
			_note_shape(piece, record)
			if immovable:
				_file_fixed(piece, box)

	# Weld them into bodies.
	var total_mass := 0.0
	# Build 79: a build spawned again exactly as before (most often a traffic
	# car of a model already seen, or your build respawned) takes the weld
	# groups worked out last time, and the neighbours and meetings noted.
	# A part's colour is left out (each traffic car is painted its own), as
	# welding never looks at it.
	var weld_form: Dictionary = {}
	for uid in _records:
		var plain: Dictionary = (_records[uid] as Dictionary).duplicate()
		plain.erase("color")
		weld_form[uid] = plain
	var weld_key: int = weld_form.hash()
	var cached: Array = _weld_cache.get(weld_key, [])
	var welded: Array
	if not cached.is_empty() and cached[0] == _records.keys() and cached[1] == weld_form:
		welded = (cached[2] as Array).duplicate(true)
		_near = (cached[3] as Dictionary).duplicate(true)
		_own_near = _near
		_meets = (cached[4] as Dictionary).duplicate()
		_own_meets = _meets
		if Native.cross_check:
			var near_kept := _near
			var meets_kept := _meets
			_near = {}
			_meets = {}
			_noting_near = true
			var again: Array = weld_groups(all_pieces, _boxes)
			_noting_near = false
			Native.cross_respawns += 1
			if again != welded or _near != near_kept:
				Native.note_difference("spawn: the weld groups kept from last time differ (%d groups now, %d kept)" % [
						again.size(), welded.size()])
			_near = near_kept
			_own_near = _near
			_meets = meets_kept
			_own_meets = _meets
	else:
		_noting_near = true
		welded = weld_groups(all_pieces, _boxes)
		_noting_near = false
		if _weld_cache.size() >= WELD_CACHE:
			_weld_cache.clear()
		_weld_cache[weld_key] = [_records.keys(), weld_form, welded.duplicate(true), _near.duplicate(true),
				_meets.duplicate()]
	for group in _merge_forced(welded, forced):
		var pieces: Array = group
		# The engine gives one friction value to a whole body, so frictionless
		# parts get a body of their own. They and everything welded to them
		# are fixed, so nothing needs to hold the two bodies together.
		var slick: Array = []
		var rough: Array = []
		for piece in pieces:
			var piece_id: int = piece
			var piece_record: Dictionary = _records[_uid_of(piece_id)]
			var piece_material: String = piece_record["material"]
			if MaterialLibrary.is_immovable(piece_material):
				slick.append(piece_id)
			else:
				rough.append(piece_id)
		if not slick.is_empty():
			total_mass += _make_body(slick, true)
		if not rough.is_empty():
			total_mass += _make_body(rough, not slick.is_empty() or _has_anchor(rough))

	for uid in _records:
		var input_uid: int = uid
		var input_record: Dictionary = _records[input_uid]
		if input_record["type"] == "input_block":
			_inputs[input_uid] = _new_input_state(input_record.get("props", {}))
		elif input_record["type"] == "gamepad_input":
			_pads[input_uid] = _new_pad_state(input_record.get("props", {}))
		elif input_record["type"] == "mouse_click":
			var mouse_props: Dictionary = input_record.get("props", {})
			_mice[input_uid] = {
				"button": {"Right": MOUSE_BUTTON_RIGHT, "Middle": MOUSE_BUTTON_MIDDLE}.get(str(mouse_props.get("button", "Left")), MOUSE_BUTTON_LEFT),
				"mode": str(mouse_props.get("mode", "Hold")), "was_down": false, "latched": false,
				"pressed": 0.0, "x": 0.0, "y": 0.0,
			}

	# Join the pieces of each machine.
	var free_joints := 0
	var locked := 0
	for uid in _records:
		var machine_uid: int = uid
		var machine_record: Dictionary = _records[machine_uid]
		var machine: Dictionary = machine_of(machine_record)
		if machine.is_empty():
			continue
		var listed: Array = machine["joints"]
		for joint_spec in listed:
			var spec: Array = joint_spec
			var a: int = machine_uid * PIECES + int(spec[0])
			var b: int = machine_uid * PIECES + int(spec[1])
			var a_body: RigidBody3D = _piece_body(a)
			var b_body: RigidBody3D = _piece_body(b)
			if a_body == null or b_body == null:
				continue
			if a_body == b_body:
				locked += 1
				continue
			_make_joint(machine_uid, machine_record, str(machine["role"]), spec, a, b)
			free_joints += 1

	_find_controls(all_pieces)
	_find_wheels()
	_find_gear_legs()
	_find_cameras()
	_check_reload_payloads()
	_find_gears()
	_find_meshes()
	gear_conflicts = _check_gear_trains()
	if gear_conflicts > 0:
		FailureLog.note("Gear train locked: %d pair%s of meshed gears turn at ratios that disagree, so they jam" % [
				gear_conflicts, "s" if gear_conflicts != 1 else ""])
	_find_air()
	generation += 1
	spawned = true
	return {
		"parts": _records.size(), "bodies": _bodies.size(), "mass": total_mass,
		"hinges": free_joints, "locked": locked,
		"thrusters": _thrusters.size(), "panels": _panels.size(), "gear_conflicts": gear_conflicts,
	}


## Dynamic offsetters: before welding, everything built on an offsetter's
## top face (its own +Y), and everything joined on beyond that, is turned
## about the middle of that face by the offsetter's turn settings and moved
## by its shift, both along the offsetter's own axes. The offsetter then
## holds what it moved welded to itself, however far it moved. If what is on
## top also reaches round to another face of the offsetter, it cannot be told
## apart from the rest, and nothing moves. Returns [offsetter uid, uids it
## holds] pairs for _merge_forced.
func _apply_offsetters() -> Array:
	var forced: Array = []
	for key in _records.keys():
		var uid: int = key
		var record: Dictionary = _records[uid]
		if str(record["type"]) != "dynamic_offsetter":
			continue
		var props: Dictionary = record.get("props", {})
		var shift_local := Vector3(float(props.get("shift_x", 0.0)), float(props.get("shift_y", 0.0)),
				float(props.get("shift_z", 0.0))) * Units.CELL
		var turn_local := Vector3(float(props.get("turn_x", 0.0)), float(props.get("turn_y", 0.0)),
				float(props.get("turn_z", 0.0)))
		if shift_local.length() < 0.0001 and turn_local.length() < 0.01:
			continue
		var rot: Basis = record["rot"]
		var own_box: AABB = BuildGrid.bounds_of(record)
		var up: Vector3 = rot.y.normalized()
		var size_m: Vector3 = Units.to_metres(record["size"] as Vector3i)
		var top_middle: Vector3 = Vector3(record["pos"] as Vector3i) * Units.UNIT + up * size_m.y * 0.5
		# What sits on the top face, then everything joined on beyond it.
		var boxes: Dictionary = {}
		for other_key in _records:
			if other_key != uid:
				boxes[other_key] = BuildGrid.bounds_of(_records[other_key])
		var seeds: Array = []
		for other_key in boxes:
			var box: AABB = boxes[other_key]
			if _touching(box, own_box) and (box.get_center() - top_middle).dot(up) > -0.001:
				seeds.append(other_key)
		if seeds.is_empty():
			continue
		var moving: Dictionary = {}
		var queue: Array = seeds.duplicate()
		for first_part in seeds:
			moving[first_part] = true
		var tangled := false
		while not queue.is_empty() and not tangled:
			var current: int = queue.pop_back()
			var current_box: AABB = boxes[current]
			for other_key in boxes:
				if moving.has(other_key):
					continue
				if not _touching(boxes[other_key], current_box):
					continue
				var other_box: AABB = boxes[other_key]
				if _touching(other_box, own_box) and (other_box.get_center() - top_middle).dot(up) <= -0.001:
					tangled = true   # it wraps round to the offsetter's other side
					break
				moving[other_key] = true
				queue.append(other_key)
		if tangled:
			continue
		var turn := rot * Basis.from_euler(turn_local * PI / 180.0) * rot.inverse()
		var shift: Vector3 = rot * shift_local
		for moved_key in moving:
			var moved: Dictionary = _records[moved_key]
			var at: Vector3 = Vector3(moved["pos"] as Vector3i) * Units.UNIT
			var new_at: Vector3 = top_middle + turn * (at - top_middle) + shift
			moved["pos"] = Vector3i((new_at / Units.UNIT).round())
			moved["rot"] = (turn * (moved["rot"] as Basis)).orthonormalized()
		forced.append([uid, seeds])
	return forced


## Parts of one material may overlap. The volume they share is counted once:
## for each pair of overlapping parts of the same material, the later part
## gives up its share of the overlap (their boxes' overlap times the smaller
## of their solid fractions). Sets record["solid_share"], used by _piece_mass.
func _count_overlaps_once() -> void:
	var buckets: Dictionary = {}   # 1 m cell -> uids reaching into it
	var boxes: Dictionary = {}
	for key in _records:
		var uid: int = key
		if is_hidden_control(_records[uid]):
			continue
		var box: AABB = BuildGrid.bounds_of(_records[uid])
		boxes[uid] = box
		var low := Vector3i(box.position.floor())
		var high := Vector3i(box.end.floor())
		for x in range(low.x, high.x + 1):
			for y in range(low.y, high.y + 1):
				for z in range(low.z, high.z + 1):
					var cell := Vector3i(x, y, z)
					if not buckets.has(cell):
						buckets[cell] = []
					(buckets[cell] as Array).append(uid)
	var given: Dictionary = {}     # uid -> m³ of its volume counted already in another part
	var checked: Dictionary = {}
	for cell in buckets:
		var members: Array = buckets[cell]
		for i in members.size():
			for j in range(i + 1, members.size()):
				var a: int = mini(int(members[i]), int(members[j]))
				var b: int = maxi(int(members[i]), int(members[j]))
				var pair := Vector2i(a, b)
				if checked.has(pair):
					continue
				checked[pair] = true
				var record_a: Dictionary = _records[a]
				var record_b: Dictionary = _records[b]
				if record_a["material"] != record_b["material"]:
					continue
				var shared: AABB = (boxes[a] as AABB).intersection(boxes[b])
				var volume := shared.size.x * shared.size.y * shared.size.z
				if volume <= 0.000001:
					continue
				var fraction_a: float = PartLibrary.PARTS.get(record_a["type"], [0, 0, 0, 1.0])[3]
				var fraction_b: float = PartLibrary.PARTS.get(record_b["type"], [0, 0, 0, 1.0])[3]
				given[b] = float(given.get(b, 0.0)) + volume * minf(fraction_a, fraction_b)
	for key in given:
		var uid: int = key
		var record: Dictionary = _records[uid]
		var own: float = BuildGrid.volume_of(record)
		if own > 0.0:
			record["solid_share"] = clampf(1.0 - float(given[uid]) / own, 0.05, 1.0)


## Joins the weld groups that an offsetter holds together (see _apply_offsetters).
static func _merge_forced(groups: Array, forced: Array) -> Array:
	if forced.is_empty():
		return groups
	var group_of: Dictionary = {}   # piece -> index into groups
	for index in groups.size():
		for piece in groups[index]:
			group_of[piece] = index
	for item in forced:
		var pair: Array = item
		var holder: int = int(pair[0]) * PIECES
		for held_uid in pair[1]:
			var held: int = int(held_uid) * PIECES
			if not group_of.has(holder) or not group_of.has(held):
				continue
			var keep: int = group_of[holder]
			var gone: int = group_of[held]
			if keep == gone:
				continue
			for piece in groups[gone]:
				(groups[keep] as Array).append(piece)
				group_of[piece] = keep
			groups[gone] = []
	var merged: Array = []
	for group in groups:
		if not (group as Array).is_empty():
			merged.append(group)
	return merged


## Removes every spawned body and joint.
func despawn() -> void:
	for entry in _joints:
		var joint_entry: Dictionary = entry
		var node: Node = joint_entry["node"]
		if is_instance_valid(node):
			node.queue_free()
	for body in _bodies:
		var body_node: Node = body
		if is_instance_valid(body_node):
			body_node.queue_free()
	_records = {}
	_dead.clear()
	_health.clear()
	_hurt.clear()
	_boxes.clear()
	_pieces.clear()
	_bodies.clear()
	_body_pieces.clear()
	_shapes.clear()
	_fixed_buckets.clear()
	_joints.clear()
	_seats.clear()
	_cameras.clear()
	_thrusters.clear()
	_clear_plumes()
	_gyros.clear()
	_panels.clear()
	_controls.clear()
	_control_kernel = null
	_wheels.clear()
	_wheel_kernel = null
	_wheel_query = null
	_wheel_exclude_key = -1
	for loose in _loose_wheels:
		if is_instance_valid(loose):
			(loose as Node).queue_free()
	_loose_wheels.clear()
	_inputs.clear()
	_mice.clear()
	_pads.clear()
	_outputs.clear()
	_turners.clear()
	_sliders.clear()
	_gears.clear()
	_meshes.clear()
	_racks.clear()
	_reload_gates.clear()
	_payload_safe.clear()
	_floats.clear()
	_air.clear()
	_drag.clear()
	_speed_history.clear()
	_parked.clear()
	parked = false
	conflict_gears.clear()
	gear_load.clear()
	_anchors.clear()
	held_body = null
	_merged.clear()
	_unmerged.clear()
	_merged_for_stress = false
	if _belt_mesh != null and is_instance_valid(_belt_mesh):
		_belt_mesh.queue_free()
	_belt_mesh = null
	occupied_seat = 0
	spawned = false
	applied.clear()
	if stress != null:
		stress.clear()


## The body a piece is in, or null if the piece is gone.
func _piece_body(piece: int) -> RigidBody3D:
	if not _pieces.has(piece):
		return null
	var entry: Dictionary = _pieces[piece]
	return entry["body"]


func _has_anchor(pieces: Array) -> bool:
	for piece in pieces:
		var piece_id: int = piece
		var record: Dictionary = _records[_uid_of(piece_id)]
		if record["type"] == "anchor_block":
			return true
	return false


## The velocity of a point on a body. `arm` is the point's offset from the
## body's origin, in world directions.
static func velocity_at(body: RigidBody3D, arm: Vector3) -> Vector3:
	var from_mass_centre: Vector3 = arm - body.global_transform.basis * body.center_of_mass
	return body.linear_velocity + body.angular_velocity.cross(from_mass_centre)


# --- Seats -------------------------------------------------------------------

## Where a spawned seat is now: [its transform in the world, its size in
## metres]. Empty if there is no such seat.
func seat_frame(uid: int) -> Array:
	if not _seats.has(uid):
		return []
	var seat: Array = _seats[uid]
	var body: RigidBody3D = _piece_body(seat[0])
	if body == null:
		return []
	var place: Transform3D = seat[1]
	return [body.global_transform * place, seat[2]]


## Gives each camera the piece it rides on: the one it sits inside (the
## smallest box holding it), else the nearest within a metre. A camera has
## no body of its own.
func _find_cameras() -> void:
	for key in _records:
		var uid: int = key
		var record: Dictionary = _records[uid]
		if str(record["type"]) != "camera":
			continue
		var place := Transform3D(record["rot"] as Basis, Vector3(record["pos"] as Vector3i) * Units.UNIT)
		var best := -1
		var best_score := INF
		for piece_key in _boxes:
			var piece: int = piece_key
			if not _pieces.has(piece):
				continue
			var box: AABB = _boxes[piece]
			var score: float
			if box.grow(0.001).has_point(place.origin):
				score = box.get_volume() * 0.000001   # inside: the smallest box wins
			else:
				var nearest := place.origin.clamp(box.position, box.end)
				var gap := nearest.distance_to(place.origin)
				if gap > 1.0:
					continue
				score = 1.0 + gap
			if score < best_score:
				best_score = score
				best = piece
		if best == -1:
			continue
		# All in the grid's space: the piece's place is inside its body, whose
		# origin is the piece's part's middle less that place.
		var entry: Dictionary = _pieces[best]
		var piece_place: Transform3D = entry["place"]
		var owner_record: Dictionary = _records[_uid_of(best)]
		var body_origin: Vector3 = Vector3(owner_record["pos"] as Vector3i) * Units.UNIT - piece_place.origin
		var in_body := Transform3D(place.basis, place.origin - body_origin)
		_cameras[uid] = [best, piece_place.affine_inverse() * in_body]


## The camera bound to a seat (its Seat input linked to that seat), as [its
## transform in the world, its field of view in degrees]; empty for none.
func camera_for_seat(seat_uid: int) -> Array:
	for key in _cameras:
		var uid: int = key
		var link: Dictionary = (_records[uid].get("links", {}) as Dictionary).get("seat", {})
		if int(link.get("uid", 0)) != seat_uid:
			continue
		var entry: Array = _cameras[uid]
		var piece: int = entry[0]
		if not _pieces.has(piece):
			continue   # what it rode on is gone
		var held: Dictionary = _pieces[piece]
		var body: RigidBody3D = held["body"]
		if not is_instance_valid(body):
			continue
		var props: Dictionary = _records[uid].get("props", {})
		return [body.global_transform * (held["place"] as Transform3D) * (entry[1] as Transform3D),
				float(props.get("fov", 75.0))]
	return []


## How fast a spawned seat is moving, in metres per second.
func seat_velocity(uid: int) -> Vector3:
	if not _seats.has(uid):
		return Vector3.ZERO
	var seat: Array = _seats[uid]
	var body: RigidBody3D = _piece_body(seat[0])
	if body == null:
		return Vector3.ZERO
	var place: Transform3D = seat[1]
	return velocity_at(body, body.global_transform.basis * place.origin)


## The spawned seat nearest to a point in the world and within `reach`
## metres of it. Returns its uid, or 0 for none.
## How fast a spawned seat's body is turning, in degrees per second.
func seat_spin(uid: int) -> float:
	if not _seats.has(uid):
		return 0.0
	var body: RigidBody3D = _piece_body(_seats[uid][0])
	return rad_to_deg(body.angular_velocity.length()) if body != null else 0.0


func nearest_seat(world_point: Vector3, reach: float) -> int:
	var best := 0
	var best_distance := reach
	for uid in _seats:
		var seat: Array = _seats[uid]
		var body: RigidBody3D = _piece_body(seat[0])
		if body == null:
			continue
		var place: Transform3D = seat[1]
		var distance: float = (body.global_transform * place.origin).distance_to(world_point)
		if distance < best_distance:
			best = uid
			best_distance = distance
	return best


# --- Welding -----------------------------------------------------------------

## Sorts pieces into weld groups. Two pieces weld when their bounding boxes
## share a face, or part of one, or overlap. Meeting only along an edge or at
## a corner is not a weld. `boxes` must hold the box of every piece that
## still exists, not only the ones being sorted. Returns an array of arrays.
static func weld_groups(pieces: Array, boxes: Dictionary) -> Array:
	var parent: Dictionary = {}    # piece -> another piece in the same group
	var buckets: Dictionary = {}   # sorting box -> the pieces that reach into it
	for piece in pieces:
		var piece_id: int = piece
		_add_piece(piece_id, parent, boxes, buckets)

	var groups: Dictionary = {}
	for piece in parent:
		var member: int = piece
		var root: int = _root(parent, member)
		if not groups.has(root):
			groups[root] = []
		var members: Array = groups[root]
		members.append(member)
	return groups.values()


## Files one piece and welds it to every piece already filed that it touches.
static func _add_piece(piece: int, parent: Dictionary, boxes: Dictionary, buckets: Dictionary) -> void:
	parent[piece] = piece
	if _noting_near:
		_near[piece] = []
	var box: AABB = boxes[piece]
	# Only pieces that reach into the same sorting box can be touching.
	var margin := Vector3(TOUCH, TOUCH, TOUCH)
	var low: Vector3 = ((box.position - margin) / BUCKET).floor()
	var high: Vector3 = ((box.end + margin) / BUCKET).floor()
	for x in range(int(low.x), int(high.x) + 1):
		for y in range(int(low.y), int(high.y) + 1):
			for z in range(int(low.z), int(high.z) + 1):
				var key := Vector3i(x, y, z)
				if not buckets.has(key):
					buckets[key] = []
				var neighbours: Array = buckets[key]
				for other in neighbours:
					var other_piece: int = other
					if _noting_near:
						_note_near(piece, other_piece, boxes)
					if _welds(piece, other_piece, boxes):
						_join(parent, piece, other_piece)
				neighbours.append(piece)


## While welding at spawn: notes two pieces as neighbours if they would weld
## but for `_chooses`. A pair can share more than one sorting box, so it is
## noted once.
static func _note_near(a: int, b: int, boxes: Dictionary) -> void:
	if _uid_of(a) == _uid_of(b):
		return
	var box_a: AABB = boxes[a]
	var box_b: AABB = boxes[b]
	if not _touching(box_a, box_b):
		return
	if (_shaped.has(a) or _shaped.has(b)) and not _meet(a, b, box_a, box_b):
		return
	var listed: Array = _near[a]
	if listed.has(b):
		return
	listed.append(b)
	(_near[b] as Array).append(a)


## The weld groups of `pieces`, as `weld_groups` gives them (the same groups,
## in the same order, each in the same order), from the neighbours noted at
## spawn. A piece added since (a reload gate's new payload) wasn't noted, and
## then it is `weld_groups` itself.
static func _regroup(pieces: Array, boxes: Dictionary) -> Array:
	var inside: Dictionary = {}
	for piece in pieces:
		if not _near.has(piece):
			return weld_groups(pieces, boxes)
		inside[piece] = true
	var parent: Dictionary = {}
	for piece in pieces:
		parent[piece] = piece
	for piece in pieces:
		var piece_id: int = piece
		for other in _near[piece_id]:
			var other_piece: int = other
			if other_piece > piece_id and inside.has(other_piece) and _chooses(piece_id, other_piece, boxes) \
					and _chooses(other_piece, piece_id, boxes):
				_join(parent, piece_id, other_piece)
	var groups: Dictionary = {}
	for piece in parent:
		var member: int = piece
		var root: int = _root(parent, member)
		if not groups.has(root):
			groups[root] = []
		var members: Array = groups[root]
		members.append(member)
	return groups.values()


## True if two pieces weld to each other.
static func _welds(a: int, b: int, boxes: Dictionary) -> bool:
	if _uid_of(a) == _uid_of(b):
		return false   # pieces of one machine: held by its joints, never welded
	var box_a: AABB = boxes[a]
	var box_b: AABB = boxes[b]
	if not _touching(box_a, box_b):
		return false
	if (_shaped.has(a) or _shaped.has(b)) and not _meet(a, b, box_a, box_b):
		return false
	return _chooses(a, b, boxes) and _chooses(b, a, boxes)


## `_shapes_meet`, worked out once for each pair (it is the same either way round).
static func _meet(a: int, b: int, box_a: AABB, box_b: AABB) -> bool:
	var key: int = (mini(a, b) << 32) | maxi(a, b)
	var known: Variant = _meets.get(key)
	if known != null:
		return known
	var meets := _shapes_meet(a, b, box_a, box_b)
	_meets[key] = meets
	return meets


## Notes a piece whose real shape is less than its box, for welding.
static func _note_shape(piece: int, record: Dictionary) -> void:
	_shaped.erase(piece)
	var type: String = record["type"]
	if not machine_of(record).is_empty() or PartLibrary._row(type)[5] == "box":
		return
	_shaped[piece] = [type, record["rot"] as Basis, Vector3(record["pos"] as Vector3i) * Units.UNIT,
			Units.to_metres(record["size"])]


## Whether two touching pieces really meet: some point of the region where
## their boxes touch lies on or in both of their real shapes. So two
## triangle panels whose empty halves face each other don't weld.
static func _shapes_meet(a: int, b: int, box_a: AABB, box_b: AABB) -> bool:
	var low := Vector3(maxf(box_a.position.x, box_b.position.x), maxf(box_a.position.y, box_b.position.y),
			maxf(box_a.position.z, box_b.position.z)) - Vector3.ONE * TOUCH
	var high := Vector3(minf(box_a.end.x, box_b.end.x), minf(box_a.end.y, box_b.end.y),
			minf(box_a.end.z, box_b.end.z)) + Vector3.ONE * TOUCH
	const STEPS := 6
	for i in STEPS + 1:
		for j in STEPS + 1:
			for k in STEPS + 1:
				var point := low + (high - low) * Vector3(i, j, k) / float(STEPS)
				if _in_shape(a, point) and _in_shape(b, point):
					return true
	return false


static func _in_shape(piece: int, point: Vector3) -> bool:
	if not _shaped.has(piece):
		return true   # a box: the region is inside it already
	var shape: Array = _shaped[piece]
	var size: Vector3 = shape[3]
	var local: Vector3 = (shape[1] as Basis).inverse() * (point - (shape[2] as Vector3))
	var unit := Vector3(local.x / maxf(size.x, 1e-6), local.y / maxf(size.y, 1e-6), local.z / maxf(size.z, 1e-6))
	# Slack of about a millimetre, as a share of the part's size.
	var slack := 0.002 / maxf(minf(size.x, minf(size.y, size.z)), 0.01) + 0.01
	return PartLibrary.contains_unit_point(str(shape[0]), unit, slack)


## Something that touches several pieces of one machine welds to only one of
## them, or it would lock the machine solid. It takes the piece it shares the
## most area with, and the earliest listed if they are even. This answers
## whether `other` welds to `piece` rather than to another piece of the same
## machine.
static func _chooses(other: int, piece: int, boxes: Dictionary) -> bool:
	var first: int = piece - (piece % PIECES)
	if not boxes.has(first + 1):
		return true   # not a machine: it has only the one piece
	var other_box: AABB = boxes[other]
	var best := -1
	var best_contact := -1.0
	for index in PIECES:
		var candidate: int = first + index
		if not boxes.has(candidate):
			break
		var candidate_box: AABB = boxes[candidate]
		if not _touching(other_box, candidate_box):
			continue
		var contact: float = _contact(other_box, candidate_box)
		# A later piece has to share clearly more area to be chosen.
		if best < 0 or contact > best_contact * 1.02 + 0.000001:
			best = candidate
			best_contact = contact
	return best == piece


## How much two touching boxes share: the area of the face they meet over.
static func _contact(a: AABB, b: AABB) -> float:
	var a_high: Vector3 = a.end
	var b_high: Vector3 = b.end
	var spans: Array = []
	for axis in 3:
		spans.append(maxf(minf(a_high[axis], b_high[axis]) - maxf(a.position[axis], b.position[axis]), 0.0))
	spans.sort()
	var middle_span: float = spans[1]
	var widest_span: float = spans[2]
	return middle_span * widest_span


## True if two boxes overlap, or meet over an area rather than a line or point.
static func _touching(a: AABB, b: AABB) -> bool:
	var a_high: Vector3 = a.end
	var b_high: Vector3 = b.end
	var shared_axes := 0
	for axis in 3:
		var overlap: float = minf(a_high[axis], b_high[axis]) - maxf(a.position[axis], b.position[axis])
		if overlap < -TOUCH:
			return false   # a gap between them
		if overlap > TOUCH:
			shared_axes += 1
	return shared_axes >= 2


## The piece that stands for a piece's whole group.
static func _root(parent: Dictionary, piece: int) -> int:
	var root: int = piece
	while parent[root] != root:
		root = parent[root]
	# Point everything on the way straight at the root, to keep later lookups short.
	var current: int = piece
	while current != root:
		var next: int = parent[current]
		parent[current] = root
		current = next
	return root


static func _join(parent: Dictionary, a: int, b: int) -> void:
	var root_a: int = _root(parent, a)
	var root_b: int = _root(parent, b)
	if root_a != root_b:
		parent[root_a] = root_b


## Notes where an immovable piece is, so that later it is quick to tell
## whether a chunk of a damaged body still touches something immovable.
func _file_fixed(piece: int, box: AABB) -> void:
	var margin := Vector3(TOUCH, TOUCH, TOUCH)
	var low: Vector3 = ((box.position - margin) / BUCKET).floor()
	var high: Vector3 = ((box.end + margin) / BUCKET).floor()
	for x in range(int(low.x), int(high.x) + 1):
		for y in range(int(low.y), int(high.y) + 1):
			for z in range(int(low.z), int(high.z) + 1):
				var key := Vector3i(x, y, z)
				if not _fixed_buckets.has(key):
					_fixed_buckets[key] = []
				var filed: Array = _fixed_buckets[key]
				filed.append(piece)


## True if a piece welds to an immovable piece.
func _touches_fixed(piece: int) -> bool:
	var box: AABB = _boxes[piece]
	var margin := Vector3(TOUCH, TOUCH, TOUCH)
	var low: Vector3 = ((box.position - margin) / BUCKET).floor()
	var high: Vector3 = ((box.end + margin) / BUCKET).floor()
	for x in range(int(low.x), int(high.x) + 1):
		for y in range(int(low.y), int(high.y) + 1):
			for z in range(int(low.z), int(high.z) + 1):
				var key := Vector3i(x, y, z)
				if not _fixed_buckets.has(key):
					continue
				var filed: Array = _fixed_buckets[key]
				for other in filed:
					var other_piece: int = other
					if other_piece != piece and _boxes.has(other_piece) and _welds(piece, other_piece, _boxes):
						return true
	return false


# --- Bodies ------------------------------------------------------------------

## A new, empty rigid body, set up the way every spawned body is.
func _new_body(fixed: bool) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	body.center_of_mass = Vector3.ZERO
	var surface := PhysicsMaterial.new()
	surface.bounce = 0.0
	body.physics_material_override = surface
	# An ideal world: nothing slows a body except contact (and, later, drag).
	body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.linear_damp = 0.0
	body.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.angular_damp = 0.0
	if fixed:
		body.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		body.freeze = true
	# Bodies meet the world and each other. They do not look for the
	# character: see the note on layers in units.gd.
	body.collision_layer = Units.LAYER_BODIES
	body.collision_mask = Units.LAYER_WORLD | Units.LAYER_BODIES
	# Contacts are reported so the stress check knows where the body rests.
	body.max_contacts_reported = 8
	body.name = "Body%d" % _body_count
	_body_count += 1
	return body


## Makes one rigid body from a set of welded pieces. `fixed` makes it
## immovable. Returns its mass in kilograms.
func _make_body(pieces: Array, fixed: bool) -> float:
	var mass := 0.0
	var moment := Vector3.ZERO   # sum of mass x position, for the centre of mass
	for piece in pieces:
		var piece_id: int = piece
		var record: Dictionary = _records[_uid_of(piece_id)]
		var piece_mass: float = _piece_mass(piece_id, record)
		mass += piece_mass
		moment += _piece_centre(piece_id, record) * piece_mass
	if mass <= 0.0:
		return 0.0
	# The body's origin is put at the centre of mass.
	var centre: Vector3 = moment / mass

	var body := _new_body(fixed)
	body.transform = _grid_frame * Transform3D(Basis.IDENTITY, centre)
	var solid := false
	var kept: Array = []
	for piece in pieces:
		var built_piece: int = piece
		if _build_piece(body, built_piece, centre):
			solid = true
		kept.append(built_piece)
	if not solid:
		# Nothing to see or touch, so nothing to simulate.
		for piece in kept:
			_pieces.erase(piece)
		body.free()
		return 0.0
	_body_pieces[body] = kept
	_refresh_body(body)
	add_child(body)
	_bodies.append(body)
	return mass


## Builds one piece into a body: what it looks like, what it collides with,
## and whatever it does. `centre` is the body's origin in the grid's space.
## Returns true if the piece is solid.
func _build_piece(body: RigidBody3D, piece: int, centre: Vector3) -> bool:
	var uid: int = _uid_of(piece)
	var record: Dictionary = _records[uid]
	var type: String = record["type"]
	var rot: Basis = record["rot"]
	var size_units: Vector3i = record["size"]
	var size_m: Vector3 = Units.to_metres(size_units)
	var material: String = record["material"]
	var color: Color = record["color"]
	var props: Dictionary = record.get("props", {})
	var machine: Dictionary = machine_of(record)
	# Where the whole part sits inside the body.
	var place := Transform3D(rot, Vector3(record["pos"] as Vector3i) * Units.UNIT - centre)
	var extras: Array = []
	var entry := {
		"uid": uid, "body": body, "mesh": null, "collider": null, "extras": extras,
		"mass": _piece_mass(piece, record),
		"friction": float(MaterialLibrary.info(material)["friction"]),
		"centre": _piece_centre(piece, record) - centre,   # its centre of mass, inside the body
		"place": place,                                    # the whole part's own axes and middle, inside the body
	}
	_pieces[piece] = entry
	if PartLibrary.is_seat(type):
		_seats[uid] = [piece, place, size_m]
	if type == "dynamic_offsetter":
		return false   # it only welds; it has no look and no collision once spawned

	var mesh: Mesh
	var shape_key: String
	var shape_place := place
	var turning_top: MeshInstance3D = null
	if machine.is_empty() and is_control_surface(record):
		# A control-surface hinge (Build 80): its base as the piece's own
		# look, and the top that turns as an extra.
		mesh = PartLibrary.get_mesh(type, {"half": "base"})
		shape_key = type + str(size_units)
		if not _shapes.has(shape_key):
			_shapes[shape_key] = PartLibrary.make_shapes(type, size_m, true)
		turning_top = MeshInstance3D.new()
		turning_top.mesh = PartLibrary.get_mesh(type, {"half": "top"})
		turning_top.transform = Transform3D(Basis(rot.x * size_m.x, rot.y * size_m.y, rot.z * size_m.z), place.origin)
		turning_top.set_surface_override_material(0, MaterialLibrary.surface(material, color))
		turning_top.set_instance_shader_parameter("part_seed", MaterialLibrary.part_seed(uid))
		body.add_child(turning_top)
		extras.append(turning_top)
		entry["top"] = turning_top
	elif machine.is_empty():
		mesh = PartLibrary.mesh_for_record(record)
		shape_key = type + str(size_units)
		if not _shapes.has(shape_key):
			var round_tyre: Shape3D = PartLibrary.wheel_shape(size_m) if type == "wheel" else null
			if type == "propeller":
				round_tyre = PartLibrary.propeller_shape(size_m)
			_shapes[shape_key] = [round_tyre] if round_tyre != null else PartLibrary.make_shapes(type, size_m, true)
		if type == "wheel" and PartLibrary.wheel_shape(size_m) != null:
			shape_place = Transform3D(rot * PartLibrary.WHEEL_TURN, place.origin)
	else:
		# Only this piece of the machine: its model, and a shape for it.
		var spec: Array = _piece_spec(piece, record)
		var piece_name: String = spec[0]
		var options := {"half": piece_name}
		var cylinder := type == "fluid_cylinder" or type == "combustion_cylinder"
		if piece_name == "top" and (type == "piston" or type == "solenoid" or cylinder) and size_m.y > 0.0:
			# Enough rod to show when it is run right out.
			var travel: float = float(props.get("max_length", props.get("stroke", 1.0))) * Units.CELL
			options["reach"] = snappedf(clampf(travel / size_m.y, 0.0, 64.0), 0.01)
		mesh = PartLibrary.get_mesh("piston" if cylinder else type, options)
		shape_key = "%s %s %s" % [type, piece_name, size_units]
		if type == "wheel" and piece_name == "top":
			# The tyre is round, so that it rolls.
			var round_tyre: Shape3D = PartLibrary.wheel_shape(size_m)
			if not _shapes.has(shape_key):
				_shapes[shape_key] = round_tyre if round_tyre != null else PartLibrary.make_shape(type, size_m, true)
			if round_tyre != null:
				shape_place = Transform3D(rot * PartLibrary.WHEEL_TURN, place.origin)
		else:
			if not _shapes.has(shape_key):
				var trim: Vector3 = spec[3]
				var piece_box := BoxShape3D.new()
				piece_box.size = _piece_size(piece, record) * trim
				_shapes[shape_key] = piece_box
			shape_place = Transform3D(rot, _piece_middle(piece, record) - centre)

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = mesh
	mesh_instance.transform = Transform3D(
			Basis(rot.x * size_m.x, rot.y * size_m.y, rot.z * size_m.z), place.origin)
	mesh_instance.set_surface_override_material(0, MaterialLibrary.surface(material, color))
	# Build 62: a number of its own, so worn parts side by side differ a little.
	mesh_instance.set_instance_shader_parameter("part_seed", MaterialLibrary.part_seed(uid))
	body.add_child(mesh_instance)
	entry["mesh"] = mesh_instance

	# One collision shape, or for a hollow part several solid pieces; the
	# first is the piece's own, the rest go with its extras.
	var shapes: Variant = _shapes[shape_key]
	var shape_list: Array = shapes if shapes is Array else [shapes]
	for index in shape_list.size():
		var collider := CollisionShape3D.new()
		collider.shape = shape_list[index]
		collider.transform = shape_place
		collider.set_meta("uid", uid)   # so a hit on this shape can be traced to its part
		body.add_child(collider)
		if index == 0:
			entry["collider"] = collider
		else:
			extras.append(collider)

	if type == "wheel_block":
		# Its wheel, drawn on its own and moved by _draw_wheels (Build 81).
		var wheel_look: MeshInstance3D = BuildGrid.wheel_look(record)
		wheel_look.transform = place * wheel_look.transform
		body.add_child(wheel_look)
		extras.append(wheel_look)
		entry["wheel"] = wheel_look
	if type == "thruster":
		var flame := _new_flame(place, size_m)
		body.add_child(flame)
		extras.append(flame)
		_thrusters.append([piece, place, float(props.get("thrust", 1000.0)), record.get("links", {}), flame])
	elif type == "gyro":
		_gyros.append([piece, place, props, record.get("links", {})])
	elif PartLibrary.is_aero_panel(type):
		var area: float = size_m.x * size_m.z
		if PartLibrary.is_triangle_panel(type):
			area *= 0.5
		# The air acts at the middle of the panel's area. Its flat faces
		# look along its own Y axis.
		_panels.append([piece, BuildGrid.centroid_of(record) - centre, rot.y, area,
				PartLibrary.is_dragless(type), PartLibrary.is_living_skin(type)])
	return true


## Brings a body's mass, centre of mass and friction in line with the pieces
## it now holds.
func _refresh_body(body: RigidBody3D, mass_only := false) -> void:
	# A tank draining or an ammo box filling changes only a body's mass and
	# centre: the native kernels take the new ones instead of being set up
	# again from scratch (Build 77), which they were every other tick.
	if mass_only:
		_mass_version += 1
	else:
		_air_version += 1
	if Native.active():
		# The sums over the pieces in C++ (Build 78), as _refresh_body_gd.
		if _machine_kernel == null:
			_machine_kernel = Native.make("MachineKernel")
		var parts: Array = _body_pieces.get(body, [])
		if Native.cross_check:
			var would: Variant = _machine_kernel.refresh_body(body, parts, _pieces, _records, _boxes, _air,
					MaterialLibrary.MATERIALS, MaterialLibrary.DEFAULT_ID, _floats, false)
			var speed_before := body.linear_velocity
			_refresh_body_gd(body)
			Native.cross_refreshes += 1
			var got: Variant = false
			if would is Array:
				var moved: Variant = null if (would as Array)[4] == null else body.linear_velocity
				got = [body.mass, body.center_of_mass, body.physics_material_override.friction, body.inertia, moved,
						_floats.get(body)]
			if str(got) != str(would) or got != would:
				Native.note_difference("body %s's refresh: native %s, GDScript %s (speed before %s)" % [body.name, would, got,
						speed_before])
			var native_axes: Array = _machine_kernel.drag_areas(parts, _pieces, _records, _boxes)
			var axes_gd: Array = _drag_areas(parts)
			Native.cross_drags += 1
			if native_axes != axes_gd or str(native_axes) != str(axes_gd):
				Native.note_difference("body %s's outline: native %s, GDScript %s" % [body.name, native_axes, axes_gd])
			return
		if not _machine_kernel.refresh_body(body, parts, _pieces, _records, _boxes, _air, MaterialLibrary.MATERIALS,
				MaterialLibrary.DEFAULT_ID, _floats, true):
			return
		var native_drag: Dictionary = _drag.get(body, {})
		if int(native_drag.get("count", -1)) != parts.size():
			# The outline in C++ too (Build 79): 20 ms on the F-35 in GDScript.
			_drag[body] = {"count": parts.size(), "axes": _machine_kernel.drag_areas(parts, _pieces, _records, _boxes)}
		return
	_refresh_body_gd(body)


## _refresh_body the GDScript way.
func _refresh_body_gd(body: RigidBody3D) -> void:
	var pieces: Array = _body_pieces.get(body, [])
	var mass := 0.0
	var moment := Vector3.ZERO
	var grip := 0.0
	for piece in pieces:
		var entry: Dictionary = _pieces[piece]
		var piece_mass: float = entry["mass"]
		var piece_centre: Vector3 = entry["centre"]
		mass += piece_mass
		moment += piece_centre * piece_mass
		grip += float(entry["friction"]) * piece_mass
	if mass <= 0.0:
		return
	var centre: Vector3 = moment / mass
	if body.is_inside_tree() and not body.freeze:
		# The body's speed is that of its centre of mass. Moving the centre
		# along a spinning body changes the number, not the motion. The
		# speeds are read straight from the physics engine, so a push given
		# earlier in the same tick is not lost.
		var shift: Vector3 = body.global_transform.basis * (centre - body.center_of_mass)
		if shift.length_squared() > 0.000000000001:
			body.linear_velocity = _fresh_speed(body) + _fresh_spin(body).cross(shift)
	body.mass = maxf(mass, 0.001)
	body.center_of_mass = centre
	# The mass-weighted average of its materials, as √μ: see the note on
	# friction in units.gd.
	body.physics_material_override.friction = sqrt(maxf(grip / mass, 0.0) * Units.WORLD_FRICTION)
	body.inertia = _inertia_of(pieces, centre, mass)
	_rebuild_floats(body)
	var drag: Dictionary = _drag.get(body, {})
	if int(drag.get("count", -1)) != pieces.size():
		_drag[body] = {"count": pieces.size(), "axes": _drag_areas(pieces)}


## A body's moments of inertia about its centre of mass, along its own axes,
## from each piece's real mass and box (a solid box, moved out by the
## parallel-axis rule). The cross terms are left out, so the engine treats
## the body's axes as its principal axes.
func _inertia_of(pieces: Array, centre: Vector3, mass: float) -> Vector3:
	var total := Vector3.ZERO
	for piece in pieces:
		var entry: Dictionary = _pieces[piece]
		var piece_mass: float = entry["mass"]
		var size: Vector3 = (_boxes[piece] as AABB).size if _boxes.has(piece) else Vector3.ONE * Units.CELL
		var away: Vector3 = (entry["centre"] as Vector3) - centre
		total += piece_mass / 12.0 * Vector3(size.y * size.y + size.z * size.z,
				size.x * size.x + size.z * size.z, size.x * size.x + size.y * size.y)
		total += piece_mass * Vector3(away.y * away.y + away.z * away.z,
				away.x * away.x + away.z * away.z, away.x * away.x + away.y * away.y)
	# Never quite zero, which the solver cannot take.
	var least := maxf(mass, 0.001) * 0.0001
	return Vector3(maxf(total.x, least), maxf(total.y, least), maxf(total.z, least))


const THIN_BODY := 0.5   # m: a body narrower than this along an axis's outline...
const THIN_CELLS := 5.0  # ...is counted in cells this many times finer (bug 6)

## How much a body catches the air from each side: for each of its own three
## axes, the area of its outline seen along that axis (the parts' boxes laid
## on a grid of quarter-block cells, so overlaps count once), and the middle
## of that outline, where the drag acts. Aero panels and propellers are left
## out: they work out their own air forces.
func _drag_areas(pieces: Array) -> Array:
	var axes: Array = []
	var boxes: Array = []
	# Outline a part stands for besides its own box (Build 83: a wheel block or
	# a control-surface hinge carries the outline the bodies it took the place
	# of caught the air with, and no longer catch it with): [areas along the
	# body's axes, where].
	var extras: Array = []
	for piece in pieces:
		var uid: int = _uid_of(piece)
		var record: Dictionary = _records[uid]
		var type: String = record["type"]
		var props: Dictionary = record.get("props", {})
		if int(piece) % PIECES == 0 and props.has("drag_x") and _pieces.has(piece):
			var own := Vector3(float(props.get("drag_x", 0.0)), float(props.get("drag_y", 0.0)), float(props.get("drag_z", 0.0)))
			var turned: Basis = record["rot"]
			var at: Vector3 = (_pieces[piece] as Dictionary)["place"].origin
			if props.has("drag_at_x"):
				at += turned * (Vector3(float(props.get("drag_at_x", 0.0)), float(props.get("drag_at_y", 0.0)),
						float(props.get("drag_at_z", 0.0))) * Units.CELL)
			if own != Vector3.ZERO:
				extras.append([(turned * own).abs(), at])
		if PartLibrary.is_aero_panel(type) or type == "propeller" or not _boxes.has(piece):
			continue
		var entry: Dictionary = _pieces[piece]
		var place: Transform3D = entry["place"]
		var grid_box: AABB = _boxes[piece]
		# The piece's box in the body: the part's own middle, plus where the
		# piece sits from it.
		var middle: Vector3 = place.origin + (grid_box.get_center() - Vector3(record["pos"] as Vector3i) * Units.UNIT)
		boxes.append(AABB(middle - grid_box.size * 0.5, grid_box.size))
	# A body under THIN_BODY across (a missile, a rocket, a wheel, a door) is
	# counted in cells a fifth the size (Build 95, bug 6): a piece narrower
	# than a cell can fall between the cells' middles and count for nothing,
	# so a missile 0.2 m wide could have no drag at all from the front or the
	# side, depending on where it sat. Bigger bodies count as before.
	var low := Vector3.INF
	var high := -Vector3.INF
	for item in boxes:
		low = low.min((item as AABB).position)
		high = high.max((item as AABB).end)
	for axis in 3:
		var u_axis := (axis + 1) % 3
		var v_axis := (axis + 2) % 3
		var cell_size: float = Units.CELL
		if not boxes.is_empty() and minf(high[u_axis] - low[u_axis], high[v_axis] - low[v_axis]) < THIN_BODY:
			cell_size = Units.CELL / THIN_CELLS
		var cells: Dictionary = {}
		for item in boxes:
			var box: AABB = item
			var u0 := int(ceil(box.position[u_axis] / cell_size - 0.5))
			var u1 := int(floor(box.end[u_axis] / cell_size - 0.5))
			var v0 := int(ceil(box.position[v_axis] / cell_size - 0.5))
			var v1 := int(floor(box.end[v_axis] / cell_size - 0.5))
			for u in range(u0, u1 + 1):
				for v in range(v0, v1 + 1):
					cells[Vector2i(u, v)] = true
		var area := cells.size() * cell_size * cell_size
		var sum := Vector2.ZERO
		for key in cells:
			var cell: Vector2i = key
			sum += (Vector2(cell) + Vector2(0.5, 0.5)) * cell_size
		var point := Vector3.ZERO
		if not cells.is_empty():
			sum /= cells.size()
			point[u_axis] = sum.x
			point[v_axis] = sum.y
		if not extras.is_empty():
			var weighted := Vector2(point[u_axis], point[v_axis]) * area
			for item in extras:
				var more: float = (item[0] as Vector3)[axis]
				var where: Vector3 = item[1]
				weighted += Vector2(where[u_axis], where[v_axis]) * more
				area += more
			if area > 0.0:
				point[u_axis] = weighted.x / area
				point[v_axis] = weighted.y / area
		axes.append([area, point])
	return axes


## Air drag on every body, from its outline along each of its own axes:
## force = ½ × air density × BODY_DRAG × area × speed² against the motion
## along that axis, acting at the middle of that outline, so a body with more
## outline behind its centre of mass turns its nose into the wind.
func _run_body_drag() -> void:
	for body in _bodies:
		var spawned_body: RigidBody3D = body
		if not is_instance_valid(spawned_body) or (spawned_body.freeze and spawned_body != held_body) or not _drag.has(spawned_body):
			continue
		var axes: Array = _drag[spawned_body]["axes"]
		var frame: Transform3D = spawned_body.global_transform
		var density: float = Aero.air_density(frame.origin.y)
		var wind: Vector3 = Weather.wind_at(frame.origin)
		if is_ordnance(spawned_body):
			_ordnance_drag(spawned_body, axes, frame, density, wind)
			continue
		var pushed := false
		for axis in 3:
			var pair: Array = axes[axis]
			var area: float = pair[0]
			if area <= 0.0:
				continue
			var point: Vector3 = pair[1]
			point[axis] = spawned_body.center_of_mass[axis]
			var arm: Vector3 = frame.basis * point
			var direction: Vector3 = frame.basis[axis].normalized()
			var speed: float = (velocity_at(spawned_body, arm) - wind).dot(direction)
			if absf(speed) < 0.5:
				continue
			var force: float = 0.5 * density * BODY_DRAG * area * speed * absf(speed)
			# Never more than would stop that motion in one tick.
			if spawned_body != held_body:
				force = minf(absf(force), spawned_body.mass * absf(speed) * float(Engine.physics_ticks_per_second) * 0.5) * signf(force)
			spawned_body.apply_force(-direction * force, arm)
			_note_air(spawned_body, -direction * force, arm)
			if not _air_record.is_empty():
				(_air_record["drag"] as Array).append([spawned_body, -direction * force, arm])
			pushed = true
		if pushed:
			spawned_body.sleeping = false
			if not _air_record.is_empty():
				(_air_record["woken"] as Array).append(spawned_body)


## A dropped bomb's or fired missile's drag: as for any body, but the three
## sides' pushes added up and put on at once, at the middle of its outline,
## and not counted toward the stress model, which leaves it alone. There
## can be hundreds of these falling at once.
func _ordnance_drag(body: RigidBody3D, axes: Array, frame: Transform3D, density: float, wind: Vector3) -> void:
	var moving: Vector3 = body.linear_velocity - wind
	if moving.length_squared() < 0.25:
		return
	var total := Vector3.ZERO
	var weighted := Vector3.ZERO
	var weight := 0.0
	for axis in 3:
		var pair: Array = axes[axis]
		var area: float = pair[0]
		if area <= 0.0:
			continue
		var direction: Vector3 = frame.basis[axis].normalized()
		var speed: float = moving.dot(direction)
		var force: float = 0.5 * density * BODY_DRAG * area * speed * absf(speed)
		force = minf(absf(force), body.mass * absf(speed) * float(Engine.physics_ticks_per_second) * 0.5) * signf(force)
		total -= direction * force
		var point: Vector3 = pair[1]
		point[axis] = body.center_of_mass[axis]
		weighted += point * absf(force)
		weight += absf(force)
	if weight <= 0.0:
		return
	body.apply_force(total, frame.basis * (weighted / weight))


# --- Damage ------------------------------------------------------------------

## The part a collision shape belongs to: its uid, or 0. `collider` is the
## body that was hit and `shape` the index of the shape on it.
func part_of_shape(collider: Object, shape: int) -> int:
	var body := collider as RigidBody3D
	if body == null or not _body_pieces.has(body) or shape < 0:
		return 0
	var owner_node: Object = body.shape_owner_get_owner(body.shape_find_owner(shape))
	if owner_node == null or not owner_node.has_meta("uid"):
		return 0
	return int(owner_node.get_meta("uid"))


## A part's health left, or 0 if it is gone.
func health_of(uid: int) -> float:
	return float(_health.get(uid, 0.0))


## A part's health when it was spawned (INF for a part that can't be hurt).
func full_health_of(uid: int) -> float:
	var record: Dictionary = _records.get(uid, {})
	if record.is_empty():
		return 0.0
	var material := str(record.get("material", "steel"))
	if MaterialLibrary.is_immovable(material):
		return INF
	return BuildGrid.mass_of(record) * float(MaterialLibrary.info(material)["strength"])


## Every live part that isn't a dropped payload, where it is now:
## [uid, world point, body], in live_parts() order (combat.gd's blasts).
## The same as part_place for each, with each body's transform read once
## (Build 91): a body's parts share it, and reading it is a call into the
## engine.
func blast_places() -> Array:
	var places: Array = []
	var frames: Dictionary = {}   # body -> its global_transform
	for key in _health:
		var uid: int = key
		if _payload_safe.has(uid) and float(_payload_safe[uid]) != INF:
			continue
		var entry: Variant = _pieces.get(uid * PIECES)
		if entry == null:
			continue
		var body: RigidBody3D = (entry as Dictionary)["body"]
		var frame: Variant = frames.get(body)
		if frame == null:
			frame = body.global_transform
			frames[body] = frame
		places.append([uid, (frame as Transform3D) * ((entry as Dictionary)["centre"] as Vector3), body])
	return places


## Where a part is now, in the world, and the body it is in: [point, body].
## Empty if the part is gone.
func part_place(uid: int) -> Array:
	var piece: int = uid * PIECES
	if not _pieces.has(piece):
		return []
	var entry: Dictionary = _pieces[piece]
	var body: RigidBody3D = entry["body"]
	var local: Vector3 = entry["centre"]
	return [body.global_transform * local, body]


## A part's own axes and middle as they are now, in the world, and the body
## it is in: [transform, body]. Empty if the part is gone.
func part_frame(uid: int) -> Array:
	var piece: int = uid * PIECES
	if not _pieces.has(piece):
		return []
	var entry: Dictionary = _pieces[piece]
	var body: RigidBody3D = entry["body"]
	var place: Transform3D = entry["place"]
	return [body.global_transform * place, body]


## A part's drawn meshes and collision shapes, for logic.gd to light up or
## hide: [MeshInstance3D or null, CollisionShape3D or null] for each of its
## pieces. Empty if the part is gone.
func part_nodes(uid: int) -> Array:
	var found: Array = []
	for index in PIECES:
		var piece: int = uid * PIECES + index
		if not _pieces.has(piece):
			continue
		var entry: Dictionary = _pieces[piece]
		_unmerge(piece)
		found.append([entry["mesh"], entry["collider"]])
	return found


# --- Merged drawing ------------------------------------------------------------

## Whether a part can be drawn as part of its body's merged mesh: plain
## shapes and aero panels, not see-through ones.
static func mergeable(record: Dictionary) -> bool:
	var type: String = record["type"]
	if not machine_of(record).is_empty() or MaterialLibrary.is_clear(str(record["material"])):
		return false
	if type == "ladder":
		return false   # it can be stowed out of sight, so it keeps its own mesh
	var group := PartLibrary.category(type)
	return group == "Basic" or group == "Structural" or group == "Advanced" or PartLibrary.is_aero_panel(type)


## Draws a piece on its own from now on (its look is about to change).
func _unmerge(piece: int) -> void:
	if _unmerged.has(piece) or not _pieces.has(piece):
		return
	_unmerged[piece] = true
	var entry: Dictionary = _pieces[piece]
	var shown := entry["mesh"] as MeshInstance3D
	if shown != null and is_instance_valid(shown) and shown.has_meta("merged"):
		shown.visible = true
		shown.remove_meta("merged")
		var record: Dictionary = _records.get(_uid_of(piece), {})
		if not record.is_empty():
			_rebuild_merge(entry["body"])   # without it


func _run_merging(delta: float) -> void:
	_merge_clock += delta
	var want := merging and not Stress.view
	if want != (not _merged_for_stress):
		_merged_for_stress = not want
		for body in _merged.keys():
			_clear_merge(body)
		_merged.clear()
	if not want:
		return
	for item in _bodies:
		var body: RigidBody3D = item
		if not is_instance_valid(body):
			continue
		var count: int = (_body_pieces.get(body, []) as Array).size()
		var known: Array = _merged.get(body, [])
		# Small bodies are rebuilt as soon as they change; big ones at most
		# every MERGE_EVERY, as that takes longer.
		if known.is_empty() or (int(known[1]) != count and (count < 400 or _merge_clock - float(known[2]) >= MERGE_EVERY)):
			_rebuild_merge(body)
		elif known[0] != null and known.size() > 3 and bool(known[3]) != (MaterialLibrary.wear_level != "off"):
			_rebuild_merge(body)   # wear switched on or off: the parts' edges go in or come out
	for body in _merged.keys():
		if not is_instance_valid(body):
			_merged.erase(body)


## Puts a body's pieces back to drawing themselves and drops its merged mesh.
func _clear_merge(body: Variant) -> void:
	var known: Array = _merged.get(body, [])
	if not known.is_empty() and is_instance_valid(known[0]):
		(known[0] as Node).queue_free()
	if not is_instance_valid(body):
		return
	for item in _body_pieces.get(body, []):
		var entry: Dictionary = _pieces[item]
		var shown := entry["mesh"] as MeshInstance3D
		if shown != null and is_instance_valid(shown) and shown.has_meta("merged"):
			shown.visible = true
			shown.remove_meta("merged")


## Builds one mesh per material from a body's mergeable pieces, in the
## body's space, and hides their own meshes. Each vertex carries, in its
## colour, which of the body's axes the part's longest side runs along, so
## the wood grain still follows it (shaders/part.gdshader).
func _rebuild_merge(body: RigidBody3D) -> void:
	var known: Array = _merged.get(body, [])
	if not known.is_empty() and is_instance_valid(known[0]):
		(known[0] as Node).free()
	var groups: Dictionary = {}   # material -> the shares of the pieces drawn in it
	var hidden: Array = []
	# Build 62: with wear on, each vertex also carries where it is from its
	# part's middle and the part's half size (CUSTOM0, CUSTOM1: the shader
	# finds the part's edges from them) and the part's own number.
	var worn := MaterialLibrary.wear_level != "off"
	for item in _body_pieces.get(body, []):
		var piece: int = item
		var entry: Dictionary = _pieces[piece]
		var shown := entry["mesh"] as MeshInstance3D
		if shown == null or not is_instance_valid(shown) or _unmerged.has(piece) or shown.is_queued_for_deletion():
			continue
		var record: Dictionary = _records[_uid_of(piece)]
		if not mergeable(record) or shown.mesh == null:
			continue
		var look: Material = shown.get_surface_override_material(0)
		if not groups.has(look):
			groups[look] = []   # the pieces' shares, joined below
		var place: Transform3D = shown.transform
		# Build 79: each piece's share of the merged mesh is kept, so a body
		# that lost a part is merged again by joining the shares, not by
		# working every vertex out again (10 to 20 ms on the F-35).
		var share: Array = _merge_shares.get(piece, [])
		if share.is_empty() or share[0] != place or share[1] != worn or share[2] != shown.mesh:
			share = [place, worn, shown.mesh]
			share.append_array(_merge_share(piece, shown, record, worn))
			_merge_shares[piece] = share
		(groups[look] as Array).append(share)
		hidden.append(shown)
	var count: int = (_body_pieces.get(body, []) as Array).size()
	if hidden.size() < 2:
		_merged[body] = [null, count, _merge_clock]
		for shown in hidden:
			(shown as MeshInstance3D).visible = true
		return
	var merged := ArrayMesh.new()
	for look in groups:
		var out_points := PackedVector3Array()
		var out_normals := PackedVector3Array()
		var out_colours := PackedColorArray()
		var out_middles := PackedFloat32Array()
		var out_sizes := PackedFloat32Array()
		for item_share in groups[look]:
			var share: Array = item_share
			out_points.append_array(share[3])
			out_normals.append_array(share[4])
			out_colours.append_array(share[5])
			if worn:
				out_middles.append_array(share[6])
				out_sizes.append_array(share[7])
		var group: Array = [out_points, out_normals, out_colours, out_middles, out_sizes]
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = group[0]
		arrays[Mesh.ARRAY_NORMAL] = group[1]
		arrays[Mesh.ARRAY_COLOR] = group[2]
		var format := 0
		if worn:
			arrays[Mesh.ARRAY_CUSTOM0] = group[3]
			arrays[Mesh.ARRAY_CUSTOM1] = group[4]
			format = (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) \
					| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
		merged.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, format)
		merged.surface_set_material(merged.get_surface_count() - 1, look)
	var drawn := MeshInstance3D.new()
	drawn.name = "Merged"
	drawn.mesh = merged
	body.add_child(drawn)
	for shown in hidden:
		(shown as MeshInstance3D).visible = false
		(shown as MeshInstance3D).set_meta("merged", true)
	_merged[body] = [drawn, count, _merge_clock, worn]


## One piece's share of its body's merged mesh: its vertices, normals and
## colours in the body, and with wear on where each vertex is from the
## piece's middle and its half size and number (`_rebuild_merge`).
func _merge_share(piece: int, shown: MeshInstance3D, record: Dictionary, worn: bool) -> Array:
	var out_points := PackedVector3Array()
	var out_normals := PackedVector3Array()
	var out_colours := PackedColorArray()
	var out_middles := PackedFloat32Array()
	var out_sizes := PackedFloat32Array()
	var arrays := shown.mesh.surface_get_arrays(0)
	var place: Transform3D = shown.transform
	var turn: Basis = place.basis.inverse().transposed()
	var size := Units.to_metres(record["size"])
	var rot: Basis = record["rot"]
	var longest := rot.x * size.x
	if size.y > longest.length():
		longest = rot.y * size.y
	if size.z > longest.length():
		longest = rot.z * size.z
	var flag := Color(0, 0, 0, 0)
	var across := longest.abs()
	if across.x >= across.y and across.x >= across.z:
		flag = Color(1, 0, 0, 0)
	elif across.z >= across.y:
		flag = Color(0, 0, 1, 0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: Variant = arrays[Mesh.ARRAY_INDEX]
	var start := 0
	if indices is PackedInt32Array and (indices as PackedInt32Array).size() > 0:
		for index in (indices as PackedInt32Array):
			out_points.append(place * points[index])
			out_normals.append((turn * normals[index]).normalized())
			out_colours.append(flag)
	else:
		for index in points.size():
			out_points.append(place * points[index])
			out_normals.append((turn * normals[index]).normalized())
			out_colours.append(flag)
	if worn:
		var b := place.basis
		var half := Vector3(absf(b.x.x) + absf(b.y.x) + absf(b.z.x), absf(b.x.y) + absf(b.y.y) + absf(b.z.y),
				absf(b.x.z) + absf(b.y.z) + absf(b.z.z)) * 0.5
		var each := PackedFloat32Array([half.x, half.y, half.z, MaterialLibrary.part_seed(_uid_of(piece))])
		for at in range(start, out_points.size()):
			var from := out_points[at] - place.origin
			out_middles.append(from.x)
			out_middles.append(from.y)
			out_middles.append(from.z)
			out_middles.append(0.0)
			out_sizes.append_array(each)
	return [out_points, out_normals, out_colours, out_middles, out_sizes]


## Every part that still exists: its uid.
func live_parts() -> Array:
	return _health.keys()


## The live parts that have taken damage, in live_parts() order (Build 87):
## the rest are at full health, which damage_fx.gd passes over anyway.
func hurt_parts() -> Array:
	var hurt: Array = []
	if _hurt.is_empty():
		return hurt
	for key in _health:
		if _hurt.has(key):
			hurt.append(key)
	return hurt


## Takes health from a part. Returns true if that destroyed it.
func damage_part(uid: int, amount: float) -> bool:
	var destroyed: Array = damage_parts({uid: amount})
	return not destroyed.is_empty()


## Takes health from many parts at once: {uid: amount}. Returns the uids of
## the parts that destroyed. The bodies they were in are checked once, after
## all of them have gone, which is far quicker than one part at a time.
func damage_parts(amounts: Dictionary) -> Array:
	var doomed: Array = []
	for key in amounts:
		var uid: int = key
		var amount: float = amounts[key]
		if not _health.has(uid) or amount <= 0.0:
			continue
		var left: float = float(_health[uid]) - amount
		if left > 0.0:
			_health[uid] = left
			_hurt[uid] = true
		else:
			doomed.append(uid)
	_destroy_parts(doomed)
	return doomed


## Removes a part outright, whatever its health.
func destroy_part(uid: int) -> void:
	_destroy_parts([uid])


## Removes parts. If that leaves a body in separate chunks, each chunk
## becomes a body of its own.
func _destroy_parts(uids: Array) -> void:
	_change_count += 1
	var touched: Array = []   # bodies that lost pieces
	var gone: Array = []      # [uid, type, where it was, props]
	for item in uids:
		var uid: int = item
		_remove_part(uid, touched, gone)
	for touched_body in touched:
		_resplit(touched_body)
	for item in gone:
		var news: Array = item
		part_destroyed.emit(news[0], news[1], news[2], news[3])


## Takes one part out of the world. The bodies it was in are added to
## `touched`, and what to announce about it to `gone`.
func _remove_part(uid: int, touched: Array, gone: Array) -> void:
	if not _records.has(uid) or _dead.has(uid):
		return
	var record: Dictionary = _records[uid]
	var place: Array = part_place(uid)
	var at := Vector3.ZERO
	if not place.is_empty():
		at = place[0]
	_dead[uid] = true
	_health.erase(uid)
	_hurt.erase(uid)
	_seats.erase(uid)
	_outputs.erase(uid)
	_gears.erase(uid)

	# Its joints go with it.
	var kept_joints: Array = []
	for item in _joints:
		var joint_entry: Dictionary = item
		if int(joint_entry["uid"]) == uid:
			var joint_node: Node = joint_entry["node"]
			joint_node.queue_free()
		else:
			kept_joints.append(joint_entry)
	_joints = kept_joints

	for index in PIECES:
		var piece: int = uid * PIECES + index
		if not _pieces.has(piece):
			continue
		var entry: Dictionary = _pieces[piece]
		var body: RigidBody3D = entry["body"]
		var collider := entry["collider"] as CollisionShape3D
		if collider != null:
			# Nodes are freed at the end of the frame. Until then nothing more
			# should hit this one.
			collider.disabled = true
		for extra in entry["extras"]:
			if extra is CollisionShape3D:
				(extra as CollisionShape3D).disabled = true
		var owned: Array = [entry["mesh"], entry["collider"]]
		owned.append_array(entry["extras"])
		for thing in owned:
			var node := thing as Node
			if node != null:
				node.queue_free()
		var held: Array = _body_pieces.get(body, [])
		held.erase(piece)
		_pieces.erase(piece)
		_boxes.erase(piece)
		if not touched.has(body):
			touched.append(body)
	gone.append([uid, str(record["type"]), at, record.get("props", {})])


## After a body has lost pieces: frees it if nothing solid is left, and
## otherwise checks whether what is left still hangs together. Each separate
## chunk beyond the heaviest becomes a new body.
func _resplit(body: RigidBody3D) -> void:
	# A hull that has lost a part is holed: its sealed air floods.
	if _air.has(body):
		_air.erase(body)
		_rebuild_floats(body)
	var pieces: Array = _body_pieces.get(body, [])
	if not _any_solid(pieces):
		for piece in pieces:
			_pieces.erase(piece)
			_boxes.erase(piece)
		_body_pieces.erase(body)
		_bodies.erase(body)
		_floats.erase(body)
		_air.erase(body)
		_drag.erase(body)
		body.queue_free()
		return

	_shaped = _own_shaped
	_meets = _own_meets
	_near = _own_near
	var groups: Array = _regroup(pieces, _boxes)
	if Native.cross_check:
		var slow: Array = weld_groups(pieces, _boxes)
		Native.cross_regroups += 1
		if slow != groups:
			Native.note_difference("tick %d, weld groups after a break: %d groups from the neighbours noted, %d sorted again" % [
					Engine.get_physics_frames(), groups.size(), slow.size()])
	if groups.size() > 1:
		# The heaviest chunk keeps the body.
		var heaviest := 0
		var heaviest_mass := -1.0
		for index in groups.size():
			var chunk: Array = groups[index]
			var chunk_mass: float = _mass_of_pieces(chunk)
			if chunk_mass > heaviest_mass:
				heaviest = index
				heaviest_mass = chunk_mass
		for index in groups.size():
			if index != heaviest:
				var moved: Array = groups[index]
				_move_to_new_body(body, moved)
	var remaining: Array = _body_pieces[body]
	body.freeze = _chunk_is_fixed(remaining)
	_refresh_body(body)
	body.sleeping = false


func _any_solid(pieces: Array) -> bool:
	for piece in pieces:
		var entry: Dictionary = _pieces[piece]
		if entry["collider"] != null:
			return true
	return false


func _mass_of_pieces(pieces: Array) -> float:
	var mass := 0.0
	for piece in pieces:
		var entry: Dictionary = _pieces[piece]
		mass += float(entry["mass"])
	return mass


## True if a chunk should be fixed in place: it holds an anchor block or
## something immovable, or still welds to something immovable.
func _chunk_is_fixed(pieces: Array) -> bool:
	for piece in pieces:
		var piece_id: int = piece
		var record: Dictionary = _records[_uid_of(piece_id)]
		var material: String = record["material"]
		if record["type"] == "anchor_block" or MaterialLibrary.is_immovable(material):
			return true
		if not _fixed_buckets.is_empty() and _touches_fixed(piece_id):
			return true
	return false


## Moves a chunk of a body's pieces into a new body, at the same place and
## moving the same way.
func _move_to_new_body(old: RigidBody3D, pieces: Array) -> void:
	_change_count += 1
	var old_held: Array = _body_pieces[old]
	if not _any_solid(pieces):
		# Nothing to see or touch in this chunk: it simply goes.
		for piece in pieces:
			old_held.erase(piece)
			_pieces.erase(piece)
			_boxes.erase(piece)
		return
	var fixed: bool = _chunk_is_fixed(pieces)
	var body := _new_body(fixed)
	# The same frame as the old body, so every piece keeps its place in it.
	body.transform = old.global_transform
	for piece in pieces:
		var entry: Dictionary = _pieces[piece]
		var owned: Array = [entry["mesh"], entry["collider"]]
		owned.append_array(entry["extras"])
		for thing in owned:
			var node := thing as Node
			if node != null:
				old.remove_child(node)
				body.add_child(node)
		entry["body"] = body
		old_held.erase(piece)
	_body_pieces[body] = pieces.duplicate()
	_refresh_body(body)
	add_child(body)
	_bodies.append(body)
	if not fixed and not old.freeze:
		var old_centre: Vector3 = old.global_transform * old.center_of_mass
		var new_centre: Vector3 = body.global_transform * body.center_of_mass
		var old_spin: Vector3 = _fresh_spin(old)
		body.linear_velocity = _fresh_speed(old) + old_spin.cross(new_centre - old_centre)
		body.angular_velocity = old_spin

	# Joints that hold one of the moved pieces now hold the new body.
	var kept_joints: Array = []
	for item in _joints:
		var joint_entry: Dictionary = item
		if pieces.has(joint_entry["a"]) or pieces.has(joint_entry["b"]):
			if not _repoint_joint(joint_entry):
				continue
		kept_joints.append(joint_entry)
	_joints = kept_joints


## Fastens a joint to the bodies its two pieces are in now. Returns false,
## and removes the joint, if it no longer joins two different bodies.
func _repoint_joint(joint_entry: Dictionary) -> bool:
	var node: Joint3D = joint_entry["node"]
	var a_body: RigidBody3D = _piece_body(joint_entry["a"])
	var b_body: RigidBody3D = _piece_body(joint_entry["b"])
	if a_body == null or b_body == null or a_body == b_body:
		node.queue_free()
		return false
	var local: Transform3D = joint_entry["local"]
	node.global_transform = a_body.global_transform * local
	node.node_a = NodePath("")
	node.node_b = NodePath("")
	node.node_a = NodePath("../" + str(a_body.name))
	node.node_b = NodePath("../" + str(b_body.name))
	return true


# --- Joints ------------------------------------------------------------------

## Joins two pieces of a machine. The two bodies a joint connects do not
## collide with each other, so that the machine can move without its own
## pieces or its neighbours jamming it.
func _make_joint(uid: int, record: Dictionary, role: String, spec: Array, a: int, b: int) -> void:
	var a_body: RigidBody3D = _piece_body(a)
	var b_body: RigidBody3D = _piece_body(b)
	var rot: Basis = record["rot"]
	var props: Dictionary = record.get("props", {})
	var size_units: Vector3i = record["size"]
	var size_m: Vector3 = Units.to_metres(size_units)
	var kind: String = spec[2]
	var axis_index: int = spec[3]
	var pivot_share: Vector3 = spec[4]
	if kind == "end":
		# A linkage bar's end is a ball joint or a hinge, as its setting says.
		var ends: String = str(props.get("ends", "Ball joints"))
		kind = "ball"
		if ends == "Hinges about Y":
			kind = "hinge"
			axis_index = 1
		elif ends == "Hinges about Z":
			kind = "hinge"
			axis_index = 2
	var pivot: Vector3 = Vector3(record["pos"] as Vector3i) * Units.UNIT + rot * (pivot_share * size_m)
	var axis: Vector3 = rot[axis_index]
	var across: Vector3 = rot[(axis_index + 1) % 3]
	var third: Vector3 = rot[(axis_index + 2) % 3]
	var world_pivot: Vector3 = _grid_frame * pivot

	var joint: Joint3D
	if kind == "hinge":
		var hinge := HingeJoint3D.new()
		# A hinge joint turns about its own Z axis, so its Z is laid along the pin.
		hinge.transform = _grid_frame * Transform3D(Basis(across, third, axis), pivot)
		joint = hinge
	elif kind == "slide":
		var slide := Generic6DOFJoint3D.new()
		# A six-way joint starts out locked every way. Its X is laid along
		# the line the top slides on, and that one way is opened in _add_slider.
		slide.transform = _grid_frame * Transform3D(Basis(axis, across, third), pivot)
		joint = slide
	else:
		var limited: bool = bool(props.get("limited", false))
		var carries: bool = bool(props.get("carries_rotation", false))
		if role == "ball" and (limited or carries):
			# A cone joint swings up to an angle from its own X axis and
			# twists about it. No twist at all carries rotation through.
			var cone := ConeTwistJoint3D.new()
			cone.transform = _grid_frame * Transform3D(Basis(axis, across, third), pivot)
			var swing: float = PI
			if limited:
				swing = deg_to_rad(float(props.get("max_angle", 45.0)))
			var twist: float = PI
			if carries:
				twist = 0.0
			cone.set_param(ConeTwistJoint3D.PARAM_SWING_SPAN, swing)
			cone.set_param(ConeTwistJoint3D.PARAM_TWIST_SPAN, twist)
			joint = cone
		else:
			var pin := PinJoint3D.new()
			pin.transform = _grid_frame * Transform3D(Basis.IDENTITY, pivot)
			joint = pin

	# Both bodies start out square to the grid, so directions in the grid's
	# space are also directions inside each body.
	if kind == "hinge":
		_add_turner(uid, role, joint as HingeJoint3D, a, b, axis, across, record)
	elif kind == "slide":
		var anchor_a: Vector3 = a_body.transform.affine_inverse() * world_pivot
		var anchor_b: Vector3 = b_body.transform.affine_inverse() * world_pivot
		_add_slider(uid, role, joint as Generic6DOFJoint3D, a, b, axis, anchor_a, anchor_b, record)

	# The joint and the bodies are all children of this node.
	joint.node_a = NodePath("../" + str(a_body.name))
	joint.node_b = NodePath("../" + str(b_body.name))
	add_child(joint)
	_joints.append({
		"node": joint, "uid": uid, "a": a, "b": b,
		"local": a_body.transform.affine_inverse() * joint.transform,
	})


# --- Turning joints ----------------------------------------------------------

## Notes a joint that turns about an axis, and sets up whatever its role
## needs. Every one is measured each tick: its angle and its turning speed.
##   hinge    limits and friction torque from its settings
##   bearing, wheel   friction torque from its settings
##   crank, link      turns freely
##   clutch, brake    grips with up to its max torque when told to
##   motor, servo     driven; see _run_turners
func _add_turner(uid: int, role: String, joint: HingeJoint3D, a: int, b: int,
		axis: Vector3, across: Vector3, record: Dictionary) -> void:
	var props: Dictionary = record.get("props", {})
	var step: float = 1.0 / float(Engine.physics_ticks_per_second)
	var grip := 0.0   # the most torque the joint's motor may use, in N m
	var motor_on := false
	if role == "hinge" and bool(props.get("limited", false)):
		var lowest: float = deg_to_rad(float(props.get("min_angle", -90.0)))
		var highest: float = deg_to_rad(float(props.get("max_angle", 90.0)))
		if lowest <= highest:
			joint.set_flag(HingeJoint3D.FLAG_USE_LIMIT, true)
			joint.set_param(HingeJoint3D.PARAM_LIMIT_LOWER, lowest)
			joint.set_param(HingeJoint3D.PARAM_LIMIT_UPPER, highest)
	if role == "hinge" or role == "bearing" or role == "wheel":
		# Friction torque: a motor that aims for no turning, with only the
		# friction torque to do it with.
		grip = float(props.get("friction", 0.0))
		motor_on = grip > 0.0
	elif role == "motor" or role == "servo":
		# A drive hands the joint's motor the turning speed it wants each
		# tick, and the engine holds that speed as part of solving the joint,
		# with at most the drive's max torque. Solved that way a drive is as
		# stiff as a real one, however light or heavy the things it turns.
		grip = float(props.get("max_torque", 100.0))
		motor_on = true
	# Torque x time step is the motor's impulse limit.
	joint.set_param(HingeJoint3D.PARAM_MOTOR_TARGET_VELOCITY, 0.0)
	joint.set_param(HingeJoint3D.PARAM_MOTOR_MAX_IMPULSE, grip * step)
	joint.set_flag(HingeJoint3D.FLAG_ENABLE_MOTOR, motor_on)
	_turners.append({
		"uid": uid, "role": role, "joint": joint, "a": a, "b": b,
		"axis": axis,                   # the axis, inside a's body
		"from": across, "to": across,   # one direction square to the axis, inside a's body and inside b's
		"props": props, "links": record.get("links", {}),
		"motor_on": motor_on, "grip": grip, "asked": 0.0,   # the joint motor's state
		"last": 0.0, "angle": 0.0, "spin": 0.0,   # the angle, wrapped and then counted through whole turns, and the speed
		"rate": 0.0,                    # the speed being asked for, in rad/s
		"setpoint": 0.0, "hold": 0.0,   # servo: where it should be now, and where it holds when idle
	})


## Measures a turning joint: the angle of b against a, counted through whole
## turns, and its turning speed in rad/s. Positive is counterclockwise seen
## from b looking back at a. Returns false if either side is gone.
func _measure_turner(turner: Dictionary) -> bool:
	var a_body: RigidBody3D = _piece_body(turner["a"])
	var b_body: RigidBody3D = _piece_body(turner["b"])
	if a_body == null or b_body == null:
		return false
	var a_frame: Basis = a_body.global_transform.basis
	var local_axis: Vector3 = turner["axis"]
	var local_from: Vector3 = turner["from"]
	var local_to: Vector3 = turner["to"]
	var axis: Vector3 = (a_frame * local_axis).normalized()
	var from: Vector3 = a_frame * local_from
	var to: Vector3 = b_body.global_transform.basis * local_to
	var wrapped: float = atan2(axis.dot(from.cross(to)), from.dot(to))
	var last: float = turner["last"]
	turner["angle"] = float(turner["angle"]) + wrapf(wrapped - last, -PI, PI)
	turner["last"] = wrapped
	turner["spin"] = (b_body.angular_velocity - a_body.angular_velocity).dot(axis)
	return true


## Runs every turning joint: measures it, works out what its motor should be
## doing, and reports its outputs.
func _run_turners(delta: float) -> void:
	var alive: Array = []
	for item in _turners:
		var turner: Dictionary = item
		if not _measure_turner(turner):
			continue   # one side has been destroyed
		alive.append(turner)
		var role: String = turner["role"]
		var props: Dictionary = turner["props"]
		var links: Dictionary = turner["links"]
		var angle: float = turner["angle"]
		var spin: float = turner["spin"]
		var uid: int = turner["uid"]
		var rpm: float = spin * 60.0 / TAU

		if role == "motor":
			var top_spin: float = float(props.get("max_speed", 600.0)) * TAU / 60.0
			var ramp: float = float(props.get("acceleration", 600.0)) * TAU / 60.0
			var rate: float = turner["rate"]
			# Speed is a share of max speed, -1 to 1. The two switches add a full turn each way.
			var command: float = clampf(_input_value(links, "speed", 0.0), -1.0, 1.0)
			if _input_value(links, "counterclockwise", 0.0) != 0.0:
				command += 1.0
			if _input_value(links, "clockwise", 0.0) != 0.0:
				command -= 1.0
			command = clampf(command, -1.0, 1.0)
			var max_torque: float = float(props.get("max_torque", 100.0))
			# Brake, 0 to 1: the shaft is held still with that share of the
			# max torque, whatever else it is told (a hub motor's brake).
			var braking: float = clampf(_input_value(links, "brake", 0.0), 0.0, 1.0)
			if braking > 0.0:
				turner["rate"] = 0.0
				_set_turner_motor(turner, true, 0.0, max_torque * braking)
			elif command == 0.0 and str(props.get("when_idle", "Hold still")) == "Spin freely":
				turner["rate"] = spin   # so it picks up smoothly from whatever speed it has coasted to
				_set_turner_motor(turner, false, 0.0, max_torque)
			elif str(props.get("speed_input", "Target speed")) == "Torque (a throttle)":
				# Speed as a throttle: that share of the max torque, toward max
				# speed one way or the other. Short of max speed it pushes with
				# just that torque, however fast the shaft is turning.
				turner["rate"] = spin
				_set_turner_motor(turner, true, signf(command) * top_spin, max_torque * absf(command))
			else:
				rate = move_toward(rate, command * top_spin, ramp * delta)
				turner["rate"] = rate
				_set_turner_motor(turner, true, rate, max_torque)
			_outputs[uid] = {"shaft_speed": rpm}
		elif role == "servo":
			var go_positive: bool = _input_value(links, "go_positive", 0.0) != 0.0
			var go_negative: bool = _input_value(links, "go_negative", 0.0) != 0.0
			var target: float = deg_to_rad(float(props.get("default_angle", 0.0)))
			var commanded := true
			if go_positive and not go_negative:
				target = deg_to_rad(float(props.get("positive_angle", 90.0)))
			elif go_negative and not go_positive:
				target = deg_to_rad(float(props.get("negative_angle", -90.0)))
			elif links.has("angle"):
				target = deg_to_rad(_input_value(links, "angle", 0.0))
			else:
				commanded = false
				if str(props.get("when_idle", "Return to default angle")) == "Hold position":
					target = turner["hold"]
			var eased: Vector2 = _ease_toward(float(turner["setpoint"]), float(turner["rate"]), target,
					deg_to_rad(float(props.get("speed", 90.0))), deg_to_rad(float(props.get("easing", 360.0))), delta)
			turner["setpoint"] = eased.x
			turner["rate"] = eased.y
			if commanded:
				turner["hold"] = eased.x
			# Follow the moving setpoint, and close a share of any error each tick.
			var wanted: float = eased.y + SERVO_GAIN * (eased.x - angle) / delta
			_set_turner_motor(turner, true, wanted, float(props.get("max_torque", 100.0)))
			_outputs[uid] = {"angle": rad_to_deg(angle)}
		elif role == "clutch":
			# Engaged, the two plates are held at the same speed with up to
			# the clutch's max torque; past that they slip. With nothing
			# linked the clutch follows its own setting.
			var engaged: bool = bool(props.get("engaged", true))
			var share := 1.0
			if links.has("engage"):
				engaged = _input_value(links, "engage", 0.0) != 0.0
			if links.has("amount"):
				share = clampf(_input_value(links, "amount", 0.0), 0.0, 1.0)
				if not links.has("engage"):
					engaged = share > 0.0
			_set_turner_motor(turner, engaged, 0.0, float(props.get("max_torque", 200.0)) * share)
		elif role == "brake":
			# On, the disc is held still against the caliper with up to the
			# brake's max torque. Amount, 0 to 1, squeezes it part way.
			var braking: bool = _input_value(links, "brake", 0.0) != 0.0
			var squeeze := 1.0
			if not braking and links.has("amount"):
				squeeze = clampf(_input_value(links, "amount", 0.0), 0.0, 1.0)
				braking = squeeze > 0.0
			_set_turner_motor(turner, braking, 0.0, float(props.get("max_torque", 200.0)) * squeeze)
			_outputs[uid] = {"speed": rpm}
		elif role == "crank":
			# Where a rod of the set length on a pin at the set throw puts its far
			# end, measured from the crank's axis: r cos θ + √(L² − r² sin² θ),
			# greatest (top dead centre) as built.
			var throw: float = maxf(float(props.get("throw_radius", 0.35)), 0.0)
			var rod: float = maxf(float(props.get("rod_length", 1.5)), throw)
			var turned: float = fposmod(angle, TAU)
			var reach: float = throw * cos(turned) + sqrt(maxf(rod * rod - pow(throw * sin(turned), 2.0), 0.0))
			_outputs[uid] = {"angle": rad_to_deg(angle), "speed": rpm, "position": reach,
					"near_top": 1.0 if turned < deg_to_rad(15.0) or turned > TAU - deg_to_rad(15.0) else 0.0}
		elif role == "hinge":
			_outputs[uid] = {"angle": rad_to_deg(angle)}
		else:
			_outputs[uid] = {"speed": rpm}
	_turners = alive


## Moves `setpoint` toward `target`: no faster than `top_speed`, easing away
## from rest and easing in to stop on the target. `rate` is the speed it is
## moving at. Returns the new (setpoint, rate).
static func _ease_toward(setpoint: float, rate: float, target: float, top_speed: float,
		easing: float, delta: float) -> Vector2:
	var error: float = target - setpoint
	var approach: float = top_speed
	if easing > 0.0:
		approach = minf(top_speed, sqrt(2.0 * easing * absf(error)))
		rate = move_toward(rate, signf(error) * approach, easing * delta)
	else:
		rate = signf(error) * approach
	if absf(error) <= absf(rate) * delta:
		return Vector2(target, 0.0)
	return Vector2(setpoint + rate * delta, rate)


## Sets a turning joint's motor: on or off, the turning speed to hold in
## rad/s (positive counterclockwise seen from b), and the most torque to use.
func _set_turner_motor(turner: Dictionary, on: bool, wanted_spin: float, max_torque: float) -> void:
	var joint: HingeJoint3D = turner["joint"]
	var asked: float = turner["asked"]
	var motor_on: bool = turner["motor_on"]
	var spin: float = turner["spin"]

	# Settle which way the engine counts a positive motor speed. A motor
	# follows what it is asked almost exactly, so if the joint is turning at
	# the speed asked the sign is right, and if it is turning at the same
	# speed the other way the sign is backwards. Three clear answers decide.
	if not _turn_sign_known and motor_on and absf(asked) > 0.05:
		if absf(spin - asked) < 0.25 * absf(asked):
			_turn_votes += 1
		elif absf(spin + asked) < 0.25 * absf(asked):
			_turn_votes -= 1
		if _turn_votes >= 3:
			_turn_sign_known = true
		elif _turn_votes <= -3:
			_turn_sign = -_turn_sign
			_turn_sign_known = true
			asked = INF   # force the speed to be sent again with the new sign

	if max_torque != float(turner["grip"]):
		joint.set_param(HingeJoint3D.PARAM_MOTOR_MAX_IMPULSE,
				max_torque / float(Engine.physics_ticks_per_second))
		if not _drive_record.is_empty():
			_drive_record.append([0, joint.get_instance_id(), HingeJoint3D.PARAM_MOTOR_MAX_IMPULSE,
					max_torque / float(Engine.physics_ticks_per_second)])
		turner["grip"] = max_torque
	if on != motor_on:
		joint.set_flag(HingeJoint3D.FLAG_ENABLE_MOTOR, on)
		if not _drive_record.is_empty():
			_drive_record.append([1, joint.get_instance_id(), HingeJoint3D.FLAG_ENABLE_MOTOR, 1.0 if on else 0.0])
		turner["motor_on"] = on
		if on:
			asked = INF   # the joint still holds the speed it was last told while off: tell it again
	if not on:
		turner["asked"] = 0.0
		return
	if wanted_spin != asked:
		joint.set_param(HingeJoint3D.PARAM_MOTOR_TARGET_VELOCITY, _turn_sign * wanted_spin)
		if not _drive_record.is_empty():
			_drive_record.append([0, joint.get_instance_id(), HingeJoint3D.PARAM_MOTOR_TARGET_VELOCITY, _turn_sign * wanted_spin])
	turner["asked"] = wanted_spin
	# A body at rest goes to sleep, and a sleeping body ignores its motor.
	if absf(wanted_spin - spin) > 0.005:
		_wake(_piece_body(turner["a"]))
		_wake(_piece_body(turner["b"]))


func _wake(body: RigidBody3D) -> void:
	if not _drive_record.is_empty() and body != null:
		_drive_record.append([2, body.get_instance_id(), 0, 0.0])
	if body != null and not body.freeze:
		body.sleeping = false


# --- Sliding joints ----------------------------------------------------------

## Notes a joint that slides along an axis: a piston, a solenoid or a spring.
## The joint keeps the two sides in line; what moves them is in _run_sliders.
func _add_slider(uid: int, role: String, joint: Generic6DOFJoint3D, a: int, b: int,
		axis: Vector3, anchor_a: Vector3, anchor_b: Vector3, record: Dictionary) -> void:
	var props: Dictionary = record.get("props", {})
	var size_units: Vector3i = record["size"]
	var size_m: Vector3 = Units.to_metres(size_units)
	var start := 0.0     # how far out it is as built, in metres
	var longest := 0.0   # how far out it can go, in metres
	var force := 0.0
	if role == "piston":
		longest = float(props.get("max_length", 1.0)) * Units.CELL
		start = clampf(float(props.get("current_length", 0.0)) * Units.CELL, 0.0, longest)
		force = float(props.get("max_force", 1000.0))
	elif role == "solenoid":
		longest = float(props.get("stroke", 0.5)) * Units.CELL
		force = float(props.get("force", 500.0))
	var hydraulic := false
	if role == "cylinder":
		longest = float(props.get("stroke", 1.0)) * Units.CELL
		hydraulic = str(record["type"]) == "fluid_cylinder" \
				and str(props.get("fluid", "Hydraulic oil")) == "Hydraulic oil"
		force = 1.0

	var sensing: bool = role == "piston" and bool(props.get("sensor_mode", false))
	if role == "spring" or sensing or (role == "cylinder" and not hydraulic):
		# Free along its line: the pressure inside pushes it (engines.gd).
		joint.set_flag_x(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_LIMIT, role == "cylinder" or sensing)
		if sensing:
			joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_LOWER_LIMIT, -longest - 0.01)
			joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_UPPER_LIMIT, longest + 0.01)
		if role == "cylinder":
			joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_LOWER_LIMIT, -longest - 0.01)
			joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_UPPER_LIMIT, longest + 0.01)
	elif role == "spring":
		# A spring is free to move along its line; the spring force is applied by hand.
		joint.set_flag_x(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_LIMIT, false)
	else:
		# The engine may count "out" as either direction along the line, so
		# the joint allows the full travel both ways. The drive itself keeps
		# the piston between closed and its longest reach.
		var room: float = maxf(start, longest - start) + 0.01
		joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_LOWER_LIMIT, -room)
		joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_UPPER_LIMIT, room)
		joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_MOTOR_TARGET_VELOCITY, 0.0)
		joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_MOTOR_FORCE_LIMIT, force)
		joint.set_flag_x(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_MOTOR, true)

	var slider := {
		"uid": uid, "role": role, "joint": joint, "a": a, "b": b,
		"axis": axis, "anchor_a": anchor_a, "anchor_b": anchor_b,   # the axis inside a's body; one point, inside each body
		"props": props, "links": record.get("links", {}),
		"start": start, "longest": longest,
		"asked": 0.0, "rate": 0.0,
		"setpoint": 0.0, "hold": 0.0,   # measured from where it was built
		"built": size_m.y,              # spring: its length as built
		"coils": null, "coils_place": Transform3D.IDENTITY, "coils_size": size_m,
		"hydraulic": hydraulic, "limit": force, "sensing": sensing,
		"area": size_m.x * size_m.z,
	}
	if role == "spring":
		# The coils are drawn on the base and stretched to reach the top.
		var rot: Basis = record["rot"]
		var a_body: RigidBody3D = _piece_body(a)
		var material: String = record["material"]
		var color: Color = record["color"]
		var coils := MeshInstance3D.new()
		coils.mesh = PartLibrary.get_mesh("spring", {"half": "coils"})
		coils.set_surface_override_material(0, MaterialLibrary.surface(material, color))
		var body_origin: Vector3 = _grid_frame.affine_inverse() * a_body.transform.origin
		var origin: Vector3 = Vector3(record["pos"] as Vector3i) * Units.UNIT - body_origin
		coils.transform = Transform3D(Basis(rot.x * size_m.x, rot.y * size_m.y, rot.z * size_m.z), origin)
		a_body.add_child(coils)
		var a_entry: Dictionary = _pieces[a]
		var extras: Array = a_entry["extras"]
		extras.append(coils)
		slider["coils"] = coils
		slider["coils_place"] = Transform3D(rot, origin)
	_sliders.append(slider)


## Runs every piston, solenoid and spring.
func _run_sliders(delta: float) -> void:
	var alive: Array = []
	for item in _sliders:
		var slider: Dictionary = item
		var a_body: RigidBody3D = _piece_body(slider["a"])
		var b_body: RigidBody3D = _piece_body(slider["b"])
		if a_body == null or b_body == null:
			continue   # one side has been destroyed
		alive.append(slider)
		var role: String = slider["role"]
		var props: Dictionary = slider["props"]
		var links: Dictionary = slider["links"]
		var uid: int = slider["uid"]
		var local_axis: Vector3 = slider["axis"]
		var local_a: Vector3 = slider["anchor_a"]
		var local_b: Vector3 = slider["anchor_b"]
		var axis: Vector3 = (a_body.global_transform.basis * local_axis).normalized()
		var point_a: Vector3 = a_body.global_transform * local_a
		var point_b: Vector3 = b_body.global_transform * local_b
		# How far the top has moved out from where it was built, and how fast.
		var out: float = (point_b - point_a).dot(axis)
		var speed_b: Vector3 = velocity_at(b_body, point_b - b_body.global_position)
		var speed_a: Vector3 = velocity_at(a_body, point_a - a_body.global_position)
		var moving: float = (speed_b - speed_a).dot(axis)

		if role == "spring":
			_run_spring(slider, a_body, b_body, axis, point_a, point_b, out, moving, delta)
			_outputs[uid] = {"length": (float(slider["built"]) + out) / Units.CELL}
			continue
		if role == "cylinder":
			_run_cylinder(slider, a_body, b_body, axis, point_a, point_b, out, moving, delta)
			continue
		if bool(slider.get("sensing", false)):
			_run_load_cell(slider, a_body, b_body, axis, point_a, point_b, out, moving, delta)
			continue

		var start: float = slider["start"]
		var longest: float = slider["longest"]
		var target := 0.0   # measured from where it was built
		var top_speed: float = SOLENOID_SPEED
		var easing := 0.0
		if role == "piston":
			top_speed = float(props.get("speed", 0.5))
			easing = float(props.get("easing", 2.0))
			var commanded := true
			if _input_value(links, "extend", 0.0) != 0.0:
				target = float(props.get("target_length", 1.0)) * Units.CELL - start
			elif links.has("length"):
				target = _input_value(links, "length", 0.0) * Units.CELL - start
			else:
				commanded = false
				if str(props.get("when_idle", "Hold position")) == "Hold position":
					target = slider["hold"]
			if commanded:
				slider["hold"] = slider["setpoint"]
		elif _input_value(links, "on", 0.0) != 0.0:
			target = longest
		target = clampf(target, -start, longest - start)
		var eased: Vector2 = _ease_toward(float(slider["setpoint"]), float(slider["rate"]), target,
				top_speed, easing, delta)
		slider["setpoint"] = eased.x
		slider["rate"] = eased.y
		var wanted: float = eased.y + SERVO_GAIN * (eased.x - out) / delta
		_set_slider_motor(slider, wanted, moving)
		if role == "piston":
			_outputs[uid] = {"length": (start + out) / Units.CELL, "pressure": 0.0}
		else:
			_outputs[uid] = {"state": 1.0 if out > longest * 0.5 else 0.0}
	_sliders = alive


## Hands a piston's or solenoid's wanted speed, in m/s outward, to its joint's motor.
func _set_slider_motor(slider: Dictionary, wanted: float, moving: float) -> void:
	var joint: Generic6DOFJoint3D = slider["joint"]
	var asked: float = slider["asked"]
	# Settle which way the engine counts a positive sliding speed, the same
	# way as for turning: by comparing what happens with what was asked.
	if not _slide_sign_known and absf(asked) > 0.02:
		if absf(moving - asked) < 0.25 * absf(asked):
			_slide_votes += 1
		elif absf(moving + asked) < 0.25 * absf(asked):
			_slide_votes -= 1
		if _slide_votes >= 3:
			_slide_sign_known = true
		elif _slide_votes <= -3:
			_slide_sign = -_slide_sign
			_slide_sign_known = true
			asked = INF
	if wanted != asked:
		joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_MOTOR_TARGET_VELOCITY, _slide_sign * wanted)
		if not _drive_record.is_empty():
			_drive_record.append([4, joint.get_instance_id(), Generic6DOFJoint3D.PARAM_LINEAR_MOTOR_TARGET_VELOCITY,
					_slide_sign * wanted])
	slider["asked"] = wanted
	if absf(wanted - moving) > 0.001:
		_wake(_piece_body(slider["a"]))
		_wake(_piece_body(slider["b"]))


## A fluid or combustion cylinder. A hydraulic one is driven at the speed
## the pumps feeding it give, with the force their pressure allows, and
## holds still (the oil locked in) when they stop. A gas or combustion one
## is pushed by the pressure inside it less the air outside, both worked
## out by engines.gd; it cannot be pushed in past closed.
func _run_cylinder(slider: Dictionary, a_body: RigidBody3D, b_body: RigidBody3D, axis: Vector3,
		point_a: Vector3, point_b: Vector3, out: float, moving: float, delta: float) -> void:
	var uid: int = slider["uid"]
	var longest: float = slider["longest"]
	if bool(slider["hydraulic"]):
		var drive: Array = [0.0, 20000000.0 * 0.01]
		if engines != null:
			drive = engines.hydraulic_drive(uid, out)
		var speed: float = drive[0]
		var limit: float = maxf(float(drive[1]), 1.0)
		if absf(limit - float(slider["limit"])) > limit * 0.01:
			var joint: Generic6DOFJoint3D = slider["joint"]
			joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_MOTOR_FORCE_LIMIT, limit)
			if not _drive_record.is_empty():
				_drive_record.append([4, joint.get_instance_id(), Generic6DOFJoint3D.PARAM_LINEAR_MOTOR_FORCE_LIMIT, limit])
			slider["limit"] = limit
		# Oil in, the rod goes out; none, it stays where it is.
		var setpoint := clampf(float(slider["setpoint"]) + speed * delta, 0.0, longest)
		slider["setpoint"] = setpoint
		_set_slider_motor(slider, speed * (1.0 if setpoint > 0.0 and setpoint < longest else 0.0)
				+ SERVO_GAIN * (setpoint - out) / delta, moving)
		return
	var force := 0.0
	if engines != null:
		force = engines.cylinder_force(uid, out, moving, delta)
	# A hard stop at closed, held by a stiff spring the masses can bear.
	if out < 0.0:
		var looseness := 0.0
		if not a_body.freeze:
			looseness += 1.0 / a_body.mass
		if not b_body.freeze:
			looseness += 1.0 / b_body.mass
		if looseness > 0.0:
			var shared_mass: float = 1.0 / looseness
			force += 0.2 * shared_mass / (delta * delta) * -out - 0.5 * shared_mass / delta * minf(moving, 0.0)
	force = clampf(force, -50000000.0, 50000000.0)
	if absf(force) > 0.0001:
		if not a_body.freeze:
			a_body.sleeping = false
			a_body.apply_force(-axis * force, point_a - a_body.global_position)
			if not _drive_record.is_empty():
				_drive_record.append([3, a_body.get_instance_id(), 0, 0.0])
				_drive_record.append([5, a_body.get_instance_id(), -axis * force, point_a - a_body.global_position])
		if not b_body.freeze:
			b_body.sleeping = false
			b_body.apply_force(axis * force, point_b - b_body.global_position)
			if not _drive_record.is_empty():
				_drive_record.append([3, b_body.get_instance_id(), 0, 0.0])
				_drive_record.append([5, b_body.get_instance_id(), axis * force, point_b - b_body.global_position])


## A piston in sensor mode is a load cell: it takes no command, and holds its
## built length with the stiffest spring the masses can bear. The force on
## that spring over the piston's cross-section is the pressure it puts out,
## in kPa (positive when pushed in).
func _run_load_cell(slider: Dictionary, a_body: RigidBody3D, b_body: RigidBody3D, axis: Vector3,
		point_a: Vector3, point_b: Vector3, out: float, moving: float, delta: float) -> void:
	var looseness := 0.0
	if not a_body.freeze:
		looseness += 1.0 / a_body.mass
	if not b_body.freeze:
		looseness += 1.0 / b_body.mass
	var force := 0.0
	if looseness > 0.0:
		var shared_mass: float = 1.0 / looseness
		force = -0.2 * shared_mass / (delta * delta) * out - 0.5 * shared_mass / delta * moving
		if not a_body.freeze:
			a_body.apply_force(-axis * force, point_a - a_body.global_position)
			if not _drive_record.is_empty():
				_drive_record.append([5, a_body.get_instance_id(), -axis * force, point_a - a_body.global_position])
		if not b_body.freeze:
			b_body.apply_force(axis * force, point_b - b_body.global_position)
			if not _drive_record.is_empty():
				_drive_record.append([5, b_body.get_instance_id(), axis * force, point_b - b_body.global_position])
	var start: float = slider["start"]
	_outputs[int(slider["uid"])] = {"length": (start + out) / Units.CELL,
			"pressure": force / maxf(float(slider["area"]), 0.0001) / 1000.0}


## Hangs something drawn (a flame) on a part, so it moves with the part and
## goes when the part is destroyed. `make` gets the part's place inside its
## body and its size, and returns the node.
func attach_extra(uid: int, make: Callable) -> Node3D:
	var piece: int = uid * PIECES
	if not _pieces.has(piece):
		return null
	var entry: Dictionary = _pieces[piece]
	var record: Dictionary = _records[uid]
	var node: Node3D = make.call(entry["place"], Units.to_metres(record["size"] as Vector3i))
	var body: RigidBody3D = entry["body"]
	body.add_child(node)
	var extras: Array = entry["extras"]
	extras.append(node)
	return node


## A spring pushes its two ends apart when shorter than its rest length and
## pulls them together when longer: force = stiffness x (rest - length),
## less damping x the speed the ends are separating at.
func _run_spring(slider: Dictionary, a_body: RigidBody3D, b_body: RigidBody3D, axis: Vector3,
		point_a: Vector3, point_b: Vector3, out: float, moving: float, delta: float) -> void:
	var props: Dictionary = slider["props"]
	var built: float = slider["built"]
	var length: float = built + out
	var stiffness: float = float(props.get("stiffness", 1000.0))
	var damping: float = float(props.get("damping", 10.0))
	# A force worked out once a tick cannot be made arbitrarily stiff: past a
	# point that depends on the masses it would shake itself apart. Hold the
	# stiffness and damping below that point.
	var looseness := 0.0   # 1/mass of each end, added
	if not a_body.freeze:
		looseness += 1.0 / a_body.mass
	if not b_body.freeze:
		looseness += 1.0 / b_body.mass
	if looseness <= 0.0:
		return
	var shared_mass: float = 1.0 / looseness
	stiffness = minf(stiffness, 0.25 * shared_mass / (delta * delta))
	damping = minf(damping, 0.5 * shared_mass / delta)
	var rest: float = float(props.get("rest_length", 1.0)) * Units.CELL
	var force: float = stiffness * (rest - length) - damping * moving
	if absf(force) > 0.0001:
		if not a_body.freeze:
			a_body.sleeping = false
			a_body.apply_force(-axis * force, point_a - a_body.global_position)
			if not _drive_record.is_empty():
				_drive_record.append([3, a_body.get_instance_id(), 0, 0.0])
				_drive_record.append([5, a_body.get_instance_id(), -axis * force, point_a - a_body.global_position])
		if not b_body.freeze:
			b_body.sleeping = false
			b_body.apply_force(axis * force, point_b - b_body.global_position)
			if not _drive_record.is_empty():
				_drive_record.append([3, b_body.get_instance_id(), 0, 0.0])
				_drive_record.append([5, b_body.get_instance_id(), axis * force, point_b - b_body.global_position])
	# Stretch the coils to reach from one plate to the other.
	var coils := slider["coils"] as MeshInstance3D
	if coils != null and built > 0.0:
		var place: Transform3D = slider["coils_place"]
		var size_m: Vector3 = slider["coils_size"]
		var stretch: float = maxf(length / built, 0.05)
		coils.transform = Transform3D(
				Basis(place.basis.x * size_m.x, place.basis.y * (size_m.y * stretch), place.basis.z * size_m.z),
				place.origin + place.basis.y * (out * 0.5))
		if not _drive_record.is_empty():
			_drive_record.append([6, coils.get_instance_id(), coils.transform])


# --- Gears, belts and racks --------------------------------------------------
# Gears that mesh, and pulleys on one belt, are held at the right speeds by
# correcting them a little every tick. Each pair is treated exactly: the
# correction is the one push on the two that makes their speeds agree, shared
# between them by how easy each is to turn. Ratios come from tooth counts for
# gears and from sizes for pulleys.

## Notes every gear, pulley and rack: where it is, which way its axis
## points, and what it turns against.
func _find_gears() -> void:
	for uid in _records:
		var part_uid: int = uid
		var record: Dictionary = _records[part_uid]
		var type: String = record["type"]
		if type != "gear" and type != "bevel_gear" and type != "pulley" and type != "rack":
			continue
		var piece: int = part_uid * PIECES
		var body: RigidBody3D = _piece_body(piece)
		if body == null:
			continue
		var rot: Basis = record["rot"]
		var size_units: Vector3i = record["size"]
		var size_m: Vector3 = Units.to_metres(size_units)
		var props: Dictionary = record.get("props", {})
		var centre: Vector3 = Vector3(record["pos"] as Vector3i) * Units.UNIT
		var body_origin: Vector3 = _grid_frame.affine_inverse() * body.transform.origin
		if type == "rack":
			# A rack runs along its own X with its teeth on its +Y face.
			var driven_by: Array = []
			_racks.append({
				"uid": part_uid, "piece": piece, "along": rot.x, "up": rot.y, "side": rot.z,
				"centre": centre, "size": size_m,
				"teeth_per_metre": float(props.get("teeth_per_block", 5.0)) / Units.CELL,
				"gears": driven_by,
			})
			continue
		# What a gear turns against: the other side of a joint that turns
		# its body about the gear's own axis. With no such joint it is
		# measured against the world.
		var axis: Vector3 = rot.y
		var carrier := -1
		for item in _turners:
			var turner: Dictionary = item
			var turner_axis: Vector3 = turner["axis"]
			if absf(turner_axis.dot(axis)) < 0.99:
				continue
			if _piece_body(turner["b"]) == body:
				carrier = turner["a"]
				break
			if _piece_body(turner["a"]) == body:
				carrier = turner["b"]
				break
		_gears[part_uid] = {
			"uid": part_uid, "type": type, "piece": piece, "carrier": carrier,
			"axis": axis, "centre": centre, "local_centre": centre - body_origin,
			"radius": 0.5 * maxf(size_m.x, size_m.z), "thickness": size_m.y,
			"teeth": clampf(float(props.get("teeth", 12.0)), 4.0, 400.0),
			"belt": int(props.get("belt", 1)),
		}


## Finds the gears that mesh, the pulleys that share a belt and the gears
## that drive racks.
func _find_meshes() -> void:
	var uids: Array = _gears.keys()
	for first in uids.size():
		for second in range(first + 1, uids.size()):
			var a: Dictionary = _gears[uids[first]]
			var b: Dictionary = _gears[uids[second]]
			if _piece_body(a["piece"]) == _piece_body(b["piece"]):
				continue   # on the same body: they cannot turn against each other
			var type_a: String = a["type"]
			var type_b: String = b["type"]
			var axis_a: Vector3 = a["axis"]
			var axis_b: Vector3 = b["axis"]
			var centre_a: Vector3 = a["centre"]
			var centre_b: Vector3 = b["centre"]
			var radius_a: float = a["radius"]
			var radius_b: float = b["radius"]
			var between: Vector3 = centre_b - centre_a
			var lined_up: float = axis_a.dot(axis_b)
			var level: bool = absf(between.dot(axis_a)) <= 0.5 * (float(a["thickness"]) + float(b["thickness"]))
			if type_a == "pulley" and type_b == "pulley":
				# One belt: same number, parallel shafts, in line with each
				# other. The rims move at one speed, so they turn the same way.
				if int(a["belt"]) > 0 and int(a["belt"]) == int(b["belt"]) and absf(lined_up) > 0.99 and level:
					_meshes.append({"a": a["uid"], "b": b["uid"], "weight_a": radius_a, "weight_b": radius_b,
							"sense": signf(lined_up), "belt": true})
			elif type_a == "gear" and type_b == "gear":
				# Spur gears: parallel shafts, level with each other, rims touching.
				var gap: float = between.length() - (radius_a + radius_b)
				if absf(lined_up) > 0.99 and level and absf(gap) <= 0.12 * (radius_a + radius_b) + 0.01:
					var mesh_point: Vector3 = centre_a + between * (radius_a / (radius_a + radius_b))
					_add_gear_mesh(a, b, mesh_point)
			elif type_a == "bevel_gear" and type_b == "bevel_gear":
				# Bevel gears: shafts at right angles, close enough to touch.
				if absf(lined_up) < 0.01 and between.length() <= (radius_a + radius_b) * 1.05 + 0.01:
					_add_gear_mesh(a, b, (centre_a + centre_b) * 0.5)

	# A gear drives a rack when it sits on the rack's teeth with its shaft across the rack.
	for item in _racks:
		var rack: Dictionary = item
		var along: Vector3 = rack["along"]
		var up: Vector3 = rack["up"]
		var side: Vector3 = rack["side"]
		var rack_centre: Vector3 = rack["centre"]
		var rack_size: Vector3 = rack["size"]
		var driven: Array = rack["gears"]
		for uid in _gears:
			var gear: Dictionary = _gears[uid]
			if gear["type"] != "gear" or _piece_body(gear["piece"]) == _piece_body(rack["piece"]):
				continue
			var gear_axis: Vector3 = gear["axis"]
			var gear_centre: Vector3 = gear["centre"]
			var radius: float = gear["radius"]
			var offset: Vector3 = gear_centre - rack_centre
			var height: float = offset.dot(up) - (rack_size.y * 0.5 + radius)
			var across_rack: bool = absf(gear_axis.dot(side)) > 0.99
			var on_teeth: bool = absf(height) <= 0.12 * radius + 0.01
			var over_rack: bool = absf(offset.dot(along)) <= rack_size.x * 0.5 + 0.01
			var in_line: bool = absf(offset.dot(side)) <= 0.5 * (rack_size.z + float(gear["thickness"]))
			if across_rack and on_teeth and over_rack and in_line:
				# Which way the gear's teeth move along the rack, at the rack.
				var sense: float = signf(gear_axis.cross(-up).dot(along))
				driven.append([uid, sense])


## Notes two gears that mesh at a point. Their speeds are in the ratio of
## their tooth counts, and which way round comes from where they touch.
func _add_gear_mesh(a: Dictionary, b: Dictionary, mesh_point: Vector3) -> void:
	var axis_a: Vector3 = a["axis"]
	var axis_b: Vector3 = b["axis"]
	var centre_a: Vector3 = a["centre"]
	var centre_b: Vector3 = b["centre"]
	# The direction a's teeth move at the meshing point when a turns forward,
	# and how b's teeth move there when b turns forward.
	var sweep_a: Vector3 = axis_a.cross(mesh_point - centre_a)
	if sweep_a.length() < 0.0001:
		return
	var sweep_b: float = axis_b.cross(mesh_point - centre_b).dot(sweep_a.normalized())
	if absf(sweep_b) < 0.0001:
		return
	_meshes.append({"a": a["uid"], "b": b["uid"], "weight_a": float(a["teeth"]), "weight_b": float(b["teeth"]),
			"sense": signf(sweep_b)})


## A body's turning speed straight from the physics engine, which is up to
## date even after a push earlier in the same tick.
static func _fresh_spin(body: RigidBody3D) -> Vector3:
	return PhysicsServer3D.body_get_state(body.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY)


## The speed of a body's centre of mass, likewise straight from the engine.
static func _fresh_speed(body: RigidBody3D) -> Vector3:
	return PhysicsServer3D.body_get_state(body.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)


## One over a body's moment of inertia about an axis through `pivot`, both in
## the world. Zero for a body that is fixed in place.
func _inverse_inertia(body: RigidBody3D, axis: Vector3, pivot: Vector3) -> float:
	if body == null or body.freeze:
		return 0.0
	var state: PhysicsDirectBodyState3D = PhysicsServer3D.body_get_direct_state(body.get_rid())
	if state == null:
		return 0.0
	var about_centre: float = axis.dot(state.inverse_inertia_tensor * axis)
	if about_centre <= 0.0:
		return 0.0
	# The body turns about the pivot, not about its own centre of mass, so
	# add mass x distance^2 (the parallel axis rule).
	var arm: Vector3 = pivot - body.global_transform * body.center_of_mass
	var distance_squared: float = maxf(arm.length_squared() - pow(arm.dot(axis), 2.0), 0.0)
	return 1.0 / (1.0 / about_centre + body.mass * distance_squared)


## What the gear train needs to know about one gear right now:
## [its body, what it turns against (or null), its axis in the world,
## its turning speed against that, one over its inertia]. Empty if it is gone.
func _gear_state(uid: int) -> Array:
	if not _gears.has(uid):
		return []
	var gear: Dictionary = _gears[uid]
	var body: RigidBody3D = _piece_body(gear["piece"])
	if body == null:
		return []
	var carrier: RigidBody3D = _piece_body(gear["carrier"])
	var local_axis: Vector3 = gear["axis"]
	var local_centre: Vector3 = gear["local_centre"]
	var axis: Vector3 = (body.global_transform.basis * local_axis).normalized()
	var spin: Vector3 = _fresh_spin(body)
	if carrier != null:
		spin -= _fresh_spin(carrier)
	return [body, carrier, axis, spin.dot(axis), _inverse_inertia(body, axis, body.global_transform * local_centre)]


## Gives a gear a twist about its axis, in N m s, and the thing it turns
## against the opposite twist.
func _twist_gear(state: Array, twist: float) -> void:
	var body: RigidBody3D = state[0]
	var carrier: RigidBody3D = state[1]
	var axis: Vector3 = state[2]
	if not body.freeze:
		body.sleeping = false
		body.apply_torque_impulse(axis * twist)
	if carrier != null and not carrier.freeze:
		carrier.apply_torque_impulse(-axis * twist)


## Holds meshed gears and belted pulleys at the right speeds, and racks at
## the speed of the gears on them.
func _run_gears() -> void:
	var alive: Array = []
	for item in _meshes:
		var mesh: Dictionary = item
		var a: Array = _gear_state(mesh["a"])
		var b: Array = _gear_state(mesh["b"])
		if a.is_empty() or b.is_empty():
			continue   # one of them has been destroyed
		alive.append(mesh)
		var weight_a: float = mesh["weight_a"]
		var weight_b: float = mesh["weight_b"]
		var sense: float = mesh["sense"]
		# Meshed right, weight_a x speed_a = sense x weight_b x speed_b.
		var slip: float = weight_a * float(a[3]) - sense * weight_b * float(b[3])
		var give: float = weight_a * weight_a * float(a[4]) + weight_b * weight_b * float(b[4])
		if give <= 0.0 or absf(slip) < 0.0001:
			continue
		var push: float = slip / give
		_twist_gear(a, -push * weight_a)
		_twist_gear(b, sense * push * weight_b)
		var ticks := float(Engine.physics_ticks_per_second)
		mesh["torque_now_a"] = absf(push * weight_a) * ticks
		mesh["torque_now_b"] = absf(push * weight_b) * ticks
	_meshes = alive
	# The torque through each gear's teeth, smoothed over about a tenth of a second.
	var loads: Dictionary = {}
	for item in _meshes:
		var mesh: Dictionary = item
		loads[mesh["a"]] = float(loads.get(mesh["a"], 0.0)) + float(mesh.get("torque_now_a", 0.0))
		loads[mesh["b"]] = float(loads.get(mesh["b"], 0.0)) + float(mesh.get("torque_now_b", 0.0))
		mesh["torque_now_a"] = 0.0
		mesh["torque_now_b"] = 0.0
	for uid in loads:
		gear_load[uid] = lerpf(float(gear_load.get(uid, 0.0)), float(loads[uid]), 0.04)

	for item in _racks:
		var rack: Dictionary = item
		var rack_body: RigidBody3D = _piece_body(rack["piece"])
		if rack_body == null or rack_body.freeze:
			continue
		var local_along: Vector3 = rack["along"]
		var along: Vector3 = (rack_body.global_transform.basis * local_along).normalized()
		var teeth_per_metre: float = rack["teeth_per_metre"]
		var driven: Array = rack["gears"]
		for driver in driven:
			var pair: Array = driver
			var gear: Array = _gear_state(pair[0])
			if gear.is_empty():
				continue
			var gear_entry: Dictionary = _gears[pair[0]]
			var sense: float = pair[1]
			# Metres of rack per radian of gear: its teeth, over the rack's teeth per metre.
			var reach: float = float(gear_entry["teeth"]) / (teeth_per_metre * TAU)
			var carrier: RigidBody3D = gear[1]
			var rack_speed: Vector3 = PhysicsServer3D.body_get_state(rack_body.get_rid(),
					PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
			if carrier != null:
				rack_speed -= carrier.linear_velocity
			var slip: float = sense * reach * float(gear[3]) - rack_speed.dot(along)
			var give: float = reach * reach * float(gear[4]) + 1.0 / rack_body.mass
			if give <= 0.0 or absf(slip) < 0.0001:
				continue
			var push: float = slip / give
			rack_body.sleeping = false
			rack_body.apply_central_impulse(along * push)
			if carrier != null and not carrier.freeze:
				carrier.apply_central_impulse(-along * push)
			_twist_gear(gear, -sense * reach * push)

	for uid in _gears:
		var state: Array = _gear_state(uid)
		if not state.is_empty():
			_outputs[uid] = {"speed": float(state[3]) * 60.0 / TAU}


# --- Signals -----------------------------------------------------------------
# The first small piece of the logic system: enough to drive machines from
# keys. An input block reads its key, a seat reports whether it is occupied,
# a number gate set to Constant gives its number, and a machine reports its
# outputs. Every other source reads as zero for now.

func _new_input_state(props: Dictionary) -> Dictionary:
	return {
		"key": _keycode(str(props.get("key", "W"))),
		"second_key": _keycode(str(props.get("second_key", "S"))),
		"toggle": str(props.get("mode", "Hold")) == "Toggle",
		"pulse": str(props.get("mode", "Hold")) == "Pulse",
		"two_keys": str(props.get("output", "Boolean")) != "Boolean",
		"was_down": false, "latched": false,
		"pressed": 0.0, "value": 0.0,
	}


func _new_pad_state(props: Dictionary) -> Dictionary:
	return {
		"control": str(props.get("control", "Left stick Y (up +)")),
		"second": str(props.get("second_control", "D-pad left")),
		"two": str(props.get("output", "One control")) != "One control",
		"mode": str(props.get("mode", "Hold")),
		"deadzone": float(props.get("deadzone", 0.12)),
		"curve": float(props.get("curve", 1.0)),
		"scale": float(props.get("scale", 1.0)) * (-1.0 if bool(props.get("invert", false)) else 1.0),
		"was_down": false, "latched": false,
		"pressed": 0.0, "value": 0.0,
	}


## Reads every Controller input block. Like key binds, they work only while
## the character is seated.
func _update_pads(seated: bool) -> void:
	for uid in _pads:
		var state: Dictionary = _pads[uid]
		var amount := 0.0
		if seated:
			amount = Gamepad.read(state["control"], state["deadzone"], state["curve"])
			if state["two"]:
				amount -= Gamepad.read(state["second"], state["deadzone"], state["curve"])
		var down := absf(amount) >= 0.5
		var pressed := down
		match str(state["mode"]):
			"Toggle":
				if down and not state["was_down"]:
					state["latched"] = not state["latched"]
				pressed = state["latched"]
			"Pulse":
				pressed = down and not state["was_down"]
		state["was_down"] = down
		state["pressed"] = 1.0 if pressed else 0.0
		# A toggled button's value follows its switch; anything else reads
		# how far it is pushed.
		var value := amount
		if str(state["mode"]) != "Hold" and not Gamepad.is_analog(state["control"]):
			value = state["pressed"]
		state["value"] = value * float(state["scale"])


## Turns a key's name, such as "W", "Shift" or "Up", into its key code.
static func _keycode(key_name: String) -> int:
	var cleaned := key_name.strip_edges()
	if cleaned.length() == 1:
		cleaned = cleaned.to_upper()
	return OS.find_keycode_from_string(cleaned)


## True while the character sits in this build and one of its input blocks
## uses the key, so the game's own shortcut on that key (M for the map, P to
## respawn ...) should leave it to the build.
func binds_key(keycode: int) -> bool:
	if occupied_seat == 0 or keycode == KEY_NONE:
		return false
	for uid in _inputs:
		var state: Dictionary = _inputs[uid]
		if int(state["key"]) == keycode or int(state["second_key"]) == keycode:
			return true
	return false


## Reads every input block's keys. Key binds only work while the character is
## seated; on foot the same keys walk.
func _update_inputs() -> void:
	# A machine with no input blocks, mouse buttons or gamepad inputs (every
	# traffic car) has nothing here to update (Build 91).
	if _inputs.is_empty() and _mice.is_empty() and _pads.is_empty() and not Native.cross_check:
		return
	var seated: bool = occupied_seat != 0
	if Native.active():
		# The gamepads, mouse buttons and keys in C++ (Build 77), as below.
		if _machine_kernel == null:
			_machine_kernel = Native.make("MachineKernel")
		var mouse := Vector2.ZERO
		var screen := Vector2.ZERO
		var over_window := false
		if not _mice.is_empty():
			var viewport := get_viewport()
			screen = viewport.get_visible_rect().size
			mouse = viewport.get_mouse_position()
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				mouse = screen * 0.5
			over_window = viewport.gui_get_hovered_control() != null
		if not Native.cross_check:
			_machine_kernel.run_inputs(_inputs, _mice, seated, mouse, screen, over_window, _pads,
					Gamepad.CONTROLS, Gamepad.fake)
			return
		var inputs := _inputs.duplicate(true)
		var mice := _mice.duplicate(true)
		var pads := _pads.duplicate(true)
		_machine_kernel.run_inputs(inputs, mice, seated, mouse, screen, over_window, pads, Gamepad.CONTROLS, Gamepad.fake)
		if not _pads.is_empty():
			_update_pads(seated)
		_update_inputs_gd(seated)
		Native.cross_inputs += 1
		if inputs != _inputs or mice != _mice or pads != _pads:
			Native.note_difference("inputs: native %s %s %s, GDScript %s %s %s" % [inputs, mice, pads, _inputs, _mice, _pads])
		return
	if not _pads.is_empty():
		_update_pads(seated)
	_update_inputs_gd(seated)


## The mouse buttons and keys the GDScript way.
func _update_inputs_gd(seated: bool) -> void:
	if not _mice.is_empty():
		var viewport := get_viewport()
		var screen := viewport.get_visible_rect().size
		var mouse := viewport.get_mouse_position()
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			mouse = screen * 0.5
		var over_window := viewport.gui_get_hovered_control() != null
		for uid in _mice:
			var mouse_state: Dictionary = _mice[uid]
			var down: bool = seated and not over_window and Input.is_mouse_button_pressed(mouse_state["button"] as MouseButton)
			var mode: String = mouse_state["mode"]
			var pressed := down
			if mode == "Toggle":
				if down and not mouse_state["was_down"]:
					mouse_state["latched"] = not mouse_state["latched"]
				pressed = mouse_state["latched"]
			elif mode == "Pulse":
				pressed = down and not mouse_state["was_down"]
			mouse_state["was_down"] = down
			mouse_state["pressed"] = 1.0 if pressed else 0.0
			mouse_state["x"] = clampf(mouse.x / maxf(screen.x, 1.0) * 2.0 - 1.0, -1.0, 1.0)
			mouse_state["y"] = clampf(1.0 - mouse.y / maxf(screen.y, 1.0) * 2.0, -1.0, 1.0)
	for uid in _inputs:
		var state: Dictionary = _inputs[uid]
		var key: int = state["key"]
		var second_key: int = state["second_key"]
		var down: bool = seated and key != KEY_NONE and Input.is_key_pressed(key as Key)
		var second_down: bool = seated and second_key != KEY_NONE and Input.is_key_pressed(second_key as Key)
		var pressed: bool = down
		if state["toggle"]:
			if down and not state["was_down"]:
				state["latched"] = not state["latched"]
			pressed = state["latched"]
		elif state["pulse"]:
			pressed = down and not state["was_down"]   # on for the one tick the key goes down
		state["was_down"] = down
		state["pressed"] = 1.0 if pressed else 0.0
		if state["two_keys"]:
			state["value"] = (1.0 if down else 0.0) - (1.0 if second_down else 0.0)
		else:
			state["value"] = state["pressed"]


## The value arriving at one of a part's inputs, or `unlinked` if nothing is
## linked to it. On/off signals are 1 and 0. A destroyed source reads zero.
func input_value(links: Dictionary, input_id: String, unlinked: float) -> float:
	return _input_value(links, input_id, unlinked)


func _input_value(links: Dictionary, input_id: String, unlinked: float) -> float:
	if not links.has(input_id):
		return unlinked
	var link: Dictionary = links[input_id]
	return read_output(int(link.get("uid", 0)), str(link.get("output", "")), unlinked)


## What a part's output reads now: what a link from it gives. `unlinked` if
## the part isn't there; 0 if it has been destroyed.
func read_output(source_uid: int, output_id: String, unlinked: float) -> float:
	if gate_outputs_stale and gate_waiting.has(source_uid):
		gate_flush.call()
	if not _records.has(source_uid):
		return unlinked
	if _dead.has(source_uid):
		return 0.0
	var source: Dictionary = _records[source_uid]
	var type: String = source["type"]
	if type == "input_block":
		var state: Dictionary = _inputs.get(source_uid, {})
		return float(state.get(output_id, 0.0))
	if type == "mouse_click":
		var mouse_state: Dictionary = _mice.get(source_uid, {})
		return float(mouse_state.get(output_id, 0.0))
	if type == "gamepad_input":
		var pad_state: Dictionary = _pads.get(source_uid, {})
		return float(pad_state.get(output_id, 0.0))
	if PartLibrary.is_seat(type):
		# Occupied; the Aim outputs (combat.gd) only while someone sits here.
		if output_id == "occupied" or occupied_seat != source_uid:
			return 1.0 if occupied_seat == source_uid and output_id == "occupied" else 0.0
	if _outputs.has(source_uid):
		var reported: Dictionary = _outputs[source_uid]
		return float(reported.get(output_id, 0.0))
	if type == "number_gate":
		var props: Dictionary = source.get("props", {})
		if str(props.get("operation", "")) == "Constant":
			return float(props.get("value", 0.0))
	return 0.0


## The part a link reads from: its uid, or 0 if the input is not linked.
func link_source(links: Dictionary, input_id: String) -> int:
	if not links.has(input_id):
		return 0
	var link: Dictionary = links[input_id]
	return int(link.get("uid", 0))


## Lets another script publish a part's outputs, for links to read.
## What a part is putting out now: output id -> value. Empty if nothing.
func outputs_of(uid: int) -> Dictionary:
	if gate_outputs_stale and gate_waiting.has(uid):
		gate_flush.call()
	return _outputs.get(uid, {})


func set_outputs(uid: int, values: Dictionary) -> void:
	_outputs[uid] = values


## Where each moving body is and how fast it is going: [position, velocity]
## pairs, for the map to keep the ground solid round them.
func body_motions() -> Array:
	var motions: Array = []
	for item in _bodies:
		var body: RigidBody3D = item
		if is_instance_valid(body) and not body.freeze:
			motions.append([body.global_position, body.linear_velocity])
	return motions


## Where a part is in the world now, or null if it is gone. A hidden
## control part (logic, inputs) has no body of its own: it rides with the
## nearest part that has one, from where it was built.
func part_position(uid: int) -> Variant:
	var place: Array = part_place(uid)
	if not place.is_empty():
		return place[0]
	if not _records.has(uid) or _dead.has(uid):
		return null
	var anchor: Array = _anchors.get(uid, [])
	if anchor.is_empty() or not _pieces.has(anchor[0]):
		var own: Vector3 = _piece_centre(uid * PIECES, _records[uid])
		var nearest := -1
		var best := INF
		for piece in _pieces:
			var other: int = piece
			var distance := own.distance_squared_to(_piece_centre(other, _records[_uid_of(other)]))
			if distance < best:
				best = distance
				nearest = other
		if nearest < 0:
			return null
		var body: RigidBody3D = _pieces[nearest]["body"]
		anchor = [nearest, own - body_origin_in_grid(body)]
		_anchors[uid] = anchor
	var carrier: RigidBody3D = _pieces[anchor[0]]["body"]
	return carrier.global_transform * (anchor[1] as Vector3)


## Every turning joint (see _add_turner), for the inspector and the test
## stand to read; not to be changed.
func turners() -> Array:
	_drive_to_dicts()
	return _turners


## Every sliding joint (see _add_slider), likewise for reading only.
func sliders() -> Array:
	_drive_to_dicts()
	return _sliders


## Gear meshes: {"a", "b"} gear uids, for the inspector to draw.
func gear_meshes() -> Array:
	return _meshes


## How much of each kind of thing the build has, for the performance overlay.
func counts() -> Dictionary:
	return {"bodies": _bodies.size(), "joints": _joints.size(), "parts": _health.size(),
			"turning joints": _turners.size(), "sliders": _sliders.size(), "gear meshes": _meshes.size(),
			"aero panels": _panels.size(), "floating bodies": _floats.size(), "thrusters": _thrusters.size()}


func is_dead(uid: int) -> bool:
	return _dead.has(uid)


## Holds a body fixed where it is, for the test stand: it no longer moves,
## but the air still pushes on it and the push is summed, as a balance
## would read it (read_balance). Null lets it go.
func hold(body: RigidBody3D) -> void:
	if held_body != null and is_instance_valid(held_body):
		held_body.freeze = false
	held_body = body
	air_force = Vector3.ZERO
	air_moment = Vector3.ZERO
	air_ticks = 0
	if body != null:
		body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		body.freeze = true
		body.linear_velocity = Vector3.ZERO
		body.angular_velocity = Vector3.ZERO


## The heaviest body: what the test stand holds.
func heaviest_body() -> RigidBody3D:
	var best: RigidBody3D = null
	for item in _bodies:
		var body: RigidBody3D = item
		if is_instance_valid(body) and (best == null or body.mass > best.mass):
			best = body
	return best


## The test stand's balance: the air's push since the last read, averaged
## per tick: [force (world, N), moment about the held body's centre of mass
## (world, N m)]. Then it starts again.
func read_balance() -> Array:
	var ticks := maxi(air_ticks, 1)
	var reading := [air_force / ticks, air_moment / ticks]
	air_force = Vector3.ZERO
	air_moment = Vector3.ZERO
	air_ticks = 0
	return reading


func _note_air(body: RigidBody3D, force: Vector3, arm: Vector3) -> void:
	if held_body == null or not is_instance_valid(held_body):
		return
	air_force += force
	var about: Vector3 = held_body.global_transform * held_body.center_of_mass
	air_moment += (body.global_position + arm - about).cross(force)


## Every spawned part's record, by uid, as it was spawned. Destroyed parts
## are still listed; ask record_of to leave those out.
func all_records() -> Dictionary:
	return _records


## A part's record as it was spawned, or {} if there is no such part or it
## has been destroyed.
func record_of(uid: int) -> Dictionary:
	if not _records.has(uid) or _dead.has(uid):
		return {}
	return _records[uid]


# --- For stress.gd, rigging.gd and the replay ------------------------------------

## Notes a force put straight on a piece (world space), for the stress view.
func note_force(piece: int, force: Vector3) -> void:
	if not Stress.view and not Stress.failure:
		return
	applied[piece] = (applied.get(piece, Vector3.ZERO) as Vector3) + force


func all_bodies() -> Array:
	return _bodies


func body_pieces(body: RigidBody3D) -> Array:
	return _body_pieces.get(body, [])


func piece_boxes() -> Dictionary:
	return _boxes


func welds(a: int, b: int) -> bool:
	_shaped = _own_shaped
	_meets = _own_meets
	_near = _own_near
	return _boxes.has(a) and _boxes.has(b) and _welds(a, b, _boxes)


## The neighbours noted at spawn for a piece that would weld to it but for
## which piece of a machine each picks (Build 79), or null if the piece
## wasn't there at spawn.
func noted_near(piece: int) -> Variant:
	return _own_near.get(piece)


## For two pieces noted as neighbours: whether each picks the other (as
## `welds` asks last).
func chooses_both(a: int, b: int) -> bool:
	return _chooses(a, b, _boxes) and _chooses(b, a, _boxes)


func contact_area(a: int, b: int) -> float:
	return _contact(_boxes[a], _boxes[b])


## Where a body's own origin sits in the grid's space (bodies keep the
## grid's axes, moved to their centre of mass when made).
func body_origin_in_grid(body: RigidBody3D) -> Vector3:
	for item in _body_pieces.get(body, []):
		var piece: int = item
		var entry: Dictionary = _pieces[piece]
		return _piece_centre(piece, _records[_uid_of(piece)]) - (entry["centre"] as Vector3)
	return Vector3.ZERO


## A piece's centre of mass in its body's own space.
func centre_of_piece(piece: int) -> Vector3:
	var entry: Dictionary = _pieces.get(piece, {})
	return entry.get("centre", Vector3.ZERO)


func mass_of_piece(piece: int) -> float:
	var entry: Dictionary = _pieces.get(piece, {})
	return float(entry.get("mass", 0.0))


func material_of_piece(piece: int) -> String:
	var record: Dictionary = _records.get(_uid_of(piece), {})
	return str(record.get("material", "steel"))


func piece_mesh(piece: int) -> MeshInstance3D:
	var entry: Dictionary = _pieces.get(piece, {})
	return entry.get("mesh") as MeshInstance3D


func piece_body(piece: int) -> RigidBody3D:
	return _piece_body(piece)


## Changes the mass of a part that is in one piece, such as an ammo
## generator as it fills. Its body is brought up to date.
func set_part_mass(uid: int, mass: float) -> void:
	var piece: int = uid * PIECES
	if not _pieces.has(piece):
		return
	var entry: Dictionary = _pieces[piece]
	entry["mass"] = maxf(mass, 0.001)
	mass_changes += 1
	_refresh_body(entry["body"], true)


# --- Forces ------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if not spawned:
		return
	var started := Profiler.start()
	_update_inputs()
	Profiler.add("logic", started)
	started = Profiler.start()
	if not _controls.is_empty():
		_run_controls_any(delta)
	if Native.active():
		if Native.cross_check:
			_cross_check_turners(delta)
			_cross_check_sliders(delta)
		else:
			# With none of a kind the kernel's pass does nothing at all (Build
			# 91): skip the call, as Build 86 did for the other passes.
			if not _turners.is_empty():
				_run_turners_native(delta)
			if not _sliders.is_empty():
				_run_sliders_native(delta)
	else:
		if _drive_kernel != null:
			_drop_drive_kernel()
		_run_turners(delta)
		_run_sliders(delta)
	# A machine with none of a kind of part skips its pass (Build 86): each
	# pass with nothing to do still cost a few microseconds a tick, which a
	# traffic car paid for every kind it lacks.
	if not (_meshes.is_empty() and _racks.is_empty() and _gears.is_empty()):
		_run_gears()
	if not _wheels.is_empty():
		_run_wheels_any(delta)
		_move_gear_mass()
	Profiler.add("drivetrain", started)
	started = Profiler.start()
	if not _thrusters.is_empty():
		_run_thrusters()
	if not _gyros.is_empty():
		_run_gyros()
	_run_reload_gates(delta)
	Profiler.add("fluids and engines", started)
	started = Profiler.start()
	if held_body != null:
		air_ticks += 1
	# The native kernel does the wings and the drag (not with a body held on
	# the test stand, whose readings add up every force in order: that stays
	# the GDScript way).
	if held_body == null and Native.active():
		if Native.cross_check:
			_cross_check_air(delta)
		else:
			_run_air_native(delta)
	else:
		_run_aero(delta)
		_run_body_drag()
	Profiler.add("aero and drag", started)
	started = Profiler.start()
	_run_buoyancy(delta)
	Profiler.add("buoyancy", started)
	started = Profiler.start()
	_alive_time += delta
	_run_crash_damage(delta)
	stress.run(_alive_time)
	Profiler.add("stress", started)


func _process(delta: float) -> void:
	if spawned:
		if not _thrusters.is_empty() or not _plumes.is_empty():
			var started := Profiler.start()
			_draw_plumes(delta)
			Profiler.add("plumes", started)
		_draw_belts()
		_draw_controls()
		if not _wheels.is_empty():
			_draw_wheels(delta)
		_run_merging(delta)


## Damage from hard knocks. Each body's change of speed is measured over the
## last _crash_window ticks (50 ms), which irons out the shaking of engines
## and joints; past CRASH_SAFE_G on average it's a knock.
## A knock from outside (another car, a tree, the ground) harms the parts
## near where it landed: KNOCK_DAMAGE HP per kg at the contact, growing with
## the square of the g over the safe level and fading with distance out to a
## reach that grows with it too. So a hard rear-end smashes one car's front
## and the other's back, a wingtip that clips a tree loses the tip, and a
## light, strong part survives what breaks a heavy, weak one.
## With no contact to blame (hard flying, without a g-proof seat), every part
## in the body takes _crash_damage HP per kg of its own mass, per g over, per
## tick, as before.
func _run_crash_damage(delta: float) -> void:
	_crash_window = maxi(1, roundi(CRASH_SECONDS * Engine.physics_ticks_per_second))
	_crash_damage = CRASH_DAMAGE_PER_SECOND / float(Engine.physics_ticks_per_second)
	if not crash_damage:
		_speed_history.clear()
		_hits.clear()
		return
	_crash_tick += 1
	var damage: Dictionary = {}
	if Native.active():
		if _crash_kernel == null:
			_crash_kernel = Native.make("StressKernel")
		if Native.cross_check:
			_cross_check_crash(delta, damage)
		else:
			# The loop over the bodies the native way (Build 74), as _crash_bodies_gd.
			_crash_kernel.run_crash(_bodies, _speed_history, _since_touch, _knock_peak, _g_proof, _alive_time, delta,
					_crash_window, KNOCK_LOOK_G, CRASH_GRACE, CRASH_SAFE_G, self, damage, true)
	else:
		_crash_kernel = null
		_crash_bodies_gd(delta, damage)
	if not damage.is_empty():
		var worst_g := 0.0
		for item in _bodies:
			var body: RigidBody3D = item
			var history: Array = _speed_history.get(body, [])
			if history.size() > _crash_window:
				worst_g = maxf(worst_g, ((history[history.size() - 1] as Vector3) - (history[0] as Vector3)).length() / (_crash_window * delta) / 9.81)
		var names: Dictionary = {}
		for uid in damage:
			if _records.has(uid):
				names[uid] = PartLibrary.part_name(str(_records[uid]["type"])).to_lower()
		var smashed: Array = damage_parts(damage)
		if not smashed.is_empty():
			var listed: Array = []
			for uid in smashed.slice(0, 4):
				listed.append(str(names.get(uid, "part")))
			FailureLog.note("Crash at %.0f g (over %.0f ms): %d part%s destroyed (%s%s)" % [worst_g, _crash_window * delta * 1000.0,
					smashed.size(), "s" if smashed.size() != 1 else "", ", ".join(listed), ", ..." if smashed.size() > 4 else ""])


## Both ways on one tick: the kernel's loop on copies of the speed histories
## and touch counts, noting each hit read, each body past the safe g and each
## peak forgotten instead of doing them; then the GDScript's loop, noting the
## same; the two compared.
func _cross_check_crash(delta: float, damage: Dictionary) -> void:
	# Copies holding what each live body reads (a destroyed body's key can't
	# be copied faithfully: its hash changes once it is gone).
	var history := {}
	var since := {}
	for item in _bodies:
		if is_instance_valid(item):
			if _speed_history.has(item):
				history[item] = (_speed_history[item] as Array).duplicate()
			if _since_touch.has(item):
				since[item] = _since_touch[item]
	var events: Array = _crash_kernel.run_crash(_bodies, history, since, _knock_peak, _g_proof, _alive_time, delta,
			_crash_window, KNOCK_LOOK_G, CRASH_GRACE, CRASH_SAFE_G, self, {}, false)
	_crash_log = []
	_crash_bodies_gd(delta, damage)
	var log: Array = _crash_log
	_crash_log = null
	Native.cross_crash_ticks += 1
	Native.cross_crash_events += log.size()
	var same_history := true
	var same_since := true
	for item in _bodies:
		if is_instance_valid(item):
			if history.get(item) != _speed_history.get(item):
				same_history = false
			if since.get(item) != _since_touch.get(item):
				same_since = false
	if events != log or not same_history or not same_since:
		Native.note_difference("tick %d, crash damage: GDScript %s, native %s; histories %s, touches %s" % [
				Engine.get_physics_frames(), log, events, "same" if same_history else "differ",
				"same" if same_since else "differ"])


## Crash damage's loop over the bodies the GDScript way.
func _crash_bodies_gd(delta: float, damage: Dictionary) -> void:
	var own: Dictionary = {}   # instance ids of this machine's bodies
	for item in _bodies:
		if is_instance_valid(item):
			own[(item as Object).get_instance_id()] = true
	for item in _bodies:
		var body: RigidBody3D = item
		if not is_instance_valid(body) or body.freeze:
			continue
		var history: Array = _speed_history.get(body, [])
		history.append(body.linear_velocity)
		if history.size() > _crash_window + 1:
			history.pop_front()
		_speed_history[body] = history
		if history.size() >= 2:
			var jolt: float = ((history[history.size() - 1] as Vector3) - (history[history.size() - 2] as Vector3)).length() / delta / 9.81
			if jolt > KNOCK_LOOK_G:
				if _crash_log != null:
					_crash_log.append([0, body])
				_note_hit(body, own)
		if _alive_time < CRASH_GRACE or history.size() <= _crash_window:
			continue
		if _g_proof:
			# Hard flying wears nothing: only a change of speed while the body
			# touched something outside its own machine in the window is a knock.
			var since: int = 0 if _touches_outside(body, own) else int(_since_touch.get(body, _crash_window + 1)) + 1
			_since_touch[body] = since
			if since > _crash_window:
				continue
		var change: Vector3 = (history[history.size() - 1] as Vector3) - (history[0] as Vector3)
		var g: float = change.length() / (_crash_window * delta) / 9.81
		if g <= CRASH_SAFE_G:
			if _crash_log != null:
				_crash_log.append([2, body])
			_knock_peak.erase(body)
			continue
		if _crash_log != null:
			_crash_log.append([1, body, g, change])
		_crash_body(body, g, change, damage)


## A body past the safe g this tick: a knock from outside it, or wear.
func _crash_body(body: RigidBody3D, g: float, change: Vector3, damage: Dictionary) -> void:
	var hit: Array = _hits.get(body, [])
	if not hit.is_empty() and _crash_tick - int(hit[2]) <= _crash_window * 2:
		# Only a change of speed that the push from outside accounts for is
		# a knock here: a wheel yanked by its axle when the car is hit,
		# rolling on the road as ever, is not.
		if float(hit[3]) >= KNOCK_SHARE * body.mass * change.length():
			_knock(body, hit[0], g - CRASH_SAFE_G, damage)
		# Wheels meet the ground hard all the time: they wear as before,
		# a little each tick of a hard knock, and aren't smashed at once.
		for piece in _body_pieces.get(body, []):
			var entry: Dictionary = _pieces[piece]
			var uid: int = entry["uid"]
			if _records.has(uid) and str(_records[uid]["type"]) == "wheel":
				damage[uid] = float(damage.get(uid, 0.0)) + float(entry["mass"]) * (g - CRASH_SAFE_G) * _crash_damage
		return
	for piece in _body_pieces.get(body, []):
		var entry: Dictionary = _pieces[piece]
		var uid: int = entry["uid"]
		damage[uid] = float(damage.get(uid, 0.0)) + float(entry["mass"]) * (g - CRASH_SAFE_G) * _crash_damage


## Reads where a body is touching things outside its machine and keeps the
## impulse-weighted middle of those contacts, in the body's own space, as
## where its latest knock landed, and adds up the push from outside.
func _note_hit(body: RigidBody3D, own: Dictionary) -> void:
	var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
	if state == null:
		return
	var sum := Vector3.ZERO
	var facing := Vector3.ZERO   # Build 62: which way the struck surface faced, for the scrape mark
	var weight := 0.0
	for i in state.get_contact_count():
		if own.has(state.get_contact_collider_id(i)):
			continue
		var push: float = maxf(state.get_contact_impulse(i).length(), 0.001)
		sum += state.get_contact_local_position(i) * push
		facing += state.get_contact_local_normal(i) * push
		weight += push
	if weight <= 0.0:
		return
	var point: Vector3 = body.global_transform.affine_inverse() * (sum / weight)
	var normal: Vector3 = body.global_transform.basis.inverse() * facing
	var hit: Array = _hits.get(body, [])
	if hit.is_empty() or _crash_tick - int(hit[2]) > _crash_window:
		_hits[body] = [point, weight, _crash_tick, weight, normal]
		return
	hit[3] = float(hit[3]) + weight   # all the push from outside, this knock
	hit[2] = _crash_tick
	if weight > float(hit[1]):   # the hardest push says where it landed
		hit[0] = point
		hit[1] = weight
		hit[4] = normal


## Turns a knock `over` g past the safe level, landing at `point` (in the
## body), into damage for the parts round it. Only the rise since the last
## tick of the same knock counts, so a knock is paid for once.
func _knock(body: RigidBody3D, point: Vector3, over: float, damage: Dictionary) -> void:
	var done: float = float(_knock_peak.get(body, 0.0))
	if over <= done:
		return
	_knock_peak[body] = over
	if done <= 0.0:
		_scrape(body, point)
	var hurt: float = KNOCK_DAMAGE * (over * over - done * done)
	var reach: float = KNOCK_REACH + KNOCK_REACH_PER_G * over
	for piece in _body_pieces.get(body, []):
		var entry: Dictionary = _pieces[piece]
		var near: float = 1.0 - ((entry["centre"] as Vector3).distance_to(point) - _piece_half(entry)) / reach
		if near <= 0.0:
			continue
		var uid: int = entry["uid"]
		var type: String = str(_records[uid]["type"]) if _records.has(uid) else ""
		if type == "wheel":
			continue   # worn by the tick instead (see above)
		var fragile: float = KNOCK_SHIELD if type in KNOCK_SHIELDED else float(KNOCK_FRAGILE.get(type, 1.0))
		damage[uid] = float(damage.get(uid, 0.0)) + float(entry["mass"]) * hurt * minf(near, 1.0) * minf(near, 1.0) * fragile


## Build 62: a scrape mark where a knock landed (HitMarks), once a knock.
## The contact normal points out of the body, so the mark faces that way.
func _scrape(body: RigidBody3D, point: Vector3) -> void:
	var hit: Array = _hits.get(body, [])
	if hit.size() < 5:
		return
	var out: Vector3 = body.global_transform.basis * (hit[4] as Vector3)
	if out.length_squared() < 0.0001:
		return
	HitMarks.add("scrape", body, body.global_transform * point, -out.normalized(), 0.8)


## Roughly how far a piece reaches from its centre, so a long panel struck at
## one end is still struck.
func _piece_half(entry: Dictionary) -> float:
	var uid: int = entry["uid"]
	if not _records.has(uid):
		return 0.0
	var size: Vector3 = Units.to_metres(_records[uid]["size"])
	return minf(size.length() * 0.5, 2.0) * 0.5


## Whether a body touches anything that isn't one of `own` (instance ids).
func _touches_outside(body: RigidBody3D, own: Dictionary) -> bool:
	var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
	if state == null:
		return false
	for i in state.get_contact_count():
		if not own.has(state.get_contact_collider_id(i)):
			return true
	return false


## Draws the belts between pulleys that share one: two straight runs from
## rim to rim on either side.
func _draw_belts() -> void:
	var belts: Array = []
	for item in _meshes:
		var mesh: Dictionary = item
		if bool(mesh.get("belt", false)):
			belts.append(mesh)
	if belts.is_empty():
		if _belt_mesh != null:
			_belt_mesh.visible = false
		return
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var drawn := 0
	for item in belts:
		var mesh: Dictionary = item
		var frame_a: Array = part_frame(mesh["a"])
		var frame_b: Array = part_frame(mesh["b"])
		if frame_a.is_empty() or frame_b.is_empty():
			continue
		var gear_a: Dictionary = _gears.get(int(mesh["a"]), {})
		var gear_b: Dictionary = _gears.get(int(mesh["b"]), {})
		if gear_a.is_empty() or gear_b.is_empty():
			continue
		var place_a: Transform3D = frame_a[0]
		var place_b: Transform3D = frame_b[0]
		var normal: Vector3 = place_a.basis.y.normalized()
		var between: Vector3 = place_b.origin - place_a.origin
		between -= normal * between.dot(normal)
		if between.length() < 0.01:
			continue
		var side: Vector3 = normal.cross(between.normalized())
		var width: float = float(gear_a["thickness"]) * 0.6
		var radius_a: float = gear_a["radius"]
		var radius_b: float = gear_b["radius"]
		for sign_side in [1.0, -1.0]:
			var s: float = sign_side
			var from: Vector3 = place_a.origin + side * radius_a * s
			var to: Vector3 = place_b.origin + side * radius_b * s
			var half := normal * width * 0.5
			for corner in [from - half, from + half, to + half, from - half, to + half, to - half]:
				surface.add_vertex(corner)
			drawn += 1
	if drawn == 0:
		return
	if _belt_mesh == null:
		_belt_mesh = MeshInstance3D.new()
		_belt_mesh.top_level = true
		var look := StandardMaterial3D.new()
		look.albedo_color = Color(0.08, 0.08, 0.09)
		look.cull_mode = BaseMaterial3D.CULL_DISABLED
		look.roughness = 0.9
		_belt_mesh.material_override = look
		_belt_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_belt_mesh)
	_belt_mesh.visible = true
	_belt_mesh.global_transform = Transform3D.IDENTITY
	surface.generate_normals()
	_belt_mesh.mesh = surface.commit()


## Gear trains whose ratios disagree round a loop (or with gears fixed
## together on one body) cannot turn at all. Returns how many meshes break
## the ratios already set, for the spawn message.
func _check_gear_trains() -> int:
	var ratio: Dictionary = {}     # gear uid -> its speed as a multiple of its train's first gear
	var links: Dictionary = {}     # gear uid -> [[other uid, factor: other's speed = factor × this one's]]
	for key in _gears:
		links[key] = []
	for item in _meshes:
		var mesh: Dictionary = item
		var a: int = mesh["a"]
		var b: int = mesh["b"]
		if not links.has(a) or not links.has(b):
			continue
		# weight_a × speed_a = sense × weight_b × speed_b
		var factor: float = float(mesh["weight_a"]) / (float(mesh["sense"]) * float(mesh["weight_b"]))
		(links[a] as Array).append([b, factor])
		(links[b] as Array).append([a, 1.0 / factor])
	# Gears fixed on one body with parallel shafts turn together.
	var uids: Array = _gears.keys()
	for i in uids.size():
		for j in range(i + 1, uids.size()):
			var first: Dictionary = _gears[uids[i]]
			var second: Dictionary = _gears[uids[j]]
			if _piece_body(first["piece"]) != _piece_body(second["piece"]):
				continue
			var lined: float = (first["axis"] as Vector3).dot(second["axis"])
			if absf(lined) > 0.99 and int(first["carrier"]) == int(second["carrier"]):
				(links[uids[i]] as Array).append([uids[j], signf(lined)])
				(links[uids[j]] as Array).append([uids[i], signf(lined)])
	var conflicts := 0
	for start in uids:
		if ratio.has(start):
			continue
		ratio[start] = 1.0
		var queue: Array = [start]
		while not queue.is_empty():
			var current = queue.pop_back()
			for link in links[current]:
				var other = link[0]
				var expected: float = float(ratio[current]) * float(link[1])
				if ratio.has(other):
					if absf(float(ratio[other]) - expected) > 0.001 * maxf(absf(expected), 1.0):
						conflicts += 1
						conflict_gears[current] = true
						conflict_gears[other] = true
				else:
					ratio[other] = expected
					queue.append(other)
	return int(conflicts / 2.0)   # each disagreement is seen from both ends


## Parks the build where it stands (far from the player) or sets it going
## again. Parked bodies are frozen; their speeds are kept and given back.
func set_parked(on: bool) -> void:
	if on == parked:
		return
	parked = on
	if on:
		for item in _bodies:
			var body: RigidBody3D = item
			if is_instance_valid(body) and not body.freeze:
				_parked[body] = [body.linear_velocity, body.angular_velocity]
				body.freeze = true
	else:
		for key in _parked:
			var body: RigidBody3D = key
			if not is_instance_valid(body):
				continue
			body.freeze = false
			body.linear_velocity = _parked[key][0]
			body.angular_velocity = _parked[key][1]
		_parked.clear()
		_speed_history.clear()


## Where the build is: the place of its first body, or null if none.
func where() -> Variant:
	for item in _bodies:
		var body: RigidBody3D = item
		if is_instance_valid(body):
			return body.global_position
	return null


# --- Re-centring ---------------------------------------------------------------

## Moves every body and joint by -`shift` when main.gd re-centres the world.
## Moves and turns every body of the build, and its joints, by `move` (put
## on top of where each one is now), and stops them dead. The sudden stop
## isn't a crash: crash damage, the stress model and impact detectors start
## measuring afresh.
func teleport(move: Transform3D) -> void:
	for item in _bodies:
		var body: RigidBody3D = item
		if not is_instance_valid(body):
			continue
		body.global_transform = move * body.global_transform
		body.linear_velocity = Vector3.ZERO
		body.angular_velocity = Vector3.ZERO
		if _parked.has(body):
			_parked[body] = [Vector3.ZERO, Vector3.ZERO]
		else:
			body.sleeping = false
	for entry in _joints:
		var joint_entry: Dictionary = entry
		var node: Node3D = joint_entry["node"]
		if is_instance_valid(node):
			node.global_transform = move * node.global_transform
	_speed_history.clear()
	if stress != null:
		stress.forget_motion()
	teleported.emit()


## Which way the pad's grid faces: a spawned body's frame as built.
func grid_basis() -> Basis:
	return _grid_frame.basis


func shift_origin(shift: Vector3) -> void:
	_grid_frame.origin -= shift
	for item in _bodies:
		var body: RigidBody3D = item
		if is_instance_valid(body):
			body.global_position -= shift
	for entry in _joints:
		var joint_entry: Dictionary = entry
		var node: Node3D = joint_entry["node"]
		if is_instance_valid(node):
			node.global_position -= shift


# --- Floating ------------------------------------------------------------------

## Works out the floats of a body: every part's own solid volume (its mass
## over its material's density), plus any air sealed inside it, merged into
## 1 m cubes. Points are inside the body, measured from its origin.
func _rebuild_floats(body: RigidBody3D) -> void:
	var cubes: Dictionary = {}   # Vector3i -> [volume, volume x position]
	for piece in _body_pieces.get(body, []):
		var entry: Dictionary = _pieces[piece]
		var record: Dictionary = _records[_uid_of(piece)]
		var density: float = MaterialLibrary.density(str(record["material"]))
		if density <= 0.0:
			continue
		var volume: float = float(entry["mass"]) / density
		var point: Vector3 = entry["centre"]
		_add_to_cube(cubes, point, volume)
	if _air.has(body):
		var air: Array = _air[body]
		var points: PackedVector3Array = air[0]
		var volumes: PackedFloat32Array = air[1]
		for index in points.size():
			_add_to_cube(cubes, points[index], volumes[index])
	var out_points := PackedVector3Array()
	var out_volumes := PackedFloat32Array()
	var reach := 0.0
	for key in cubes:
		var cube: Array = cubes[key]
		var volume: float = cube[0]
		if volume <= 0.0:
			continue
		var point: Vector3 = cube[1] / volume
		out_points.append(point)
		out_volumes.append(volume)
		reach = maxf(reach, point.length())
	_floats[body] = [out_points, out_volumes, reach + FLOAT_CELL]


static func _add_to_cube(cubes: Dictionary, point: Vector3, volume: float) -> void:
	var key := Vector3i((point / FLOAT_CELL).floor())
	if not cubes.has(key):
		cubes[key] = [0.0, Vector3.ZERO]
	var cube: Array = cubes[key]
	cube[0] = float(cube[0]) + volume
	cube[1] = (cube[1] as Vector3) + point * volume


## Finds the air sealed inside each body: the empty grid cells inside it that
## cannot be reached from outside without passing through a part. A boat
## with a closed hull floats on that air, as a real one does.
@warning_ignore("integer_division")
func _find_air() -> void:
	var cell := Units.CELL
	var to_grid := _grid_frame.affine_inverse()
	for item in _bodies:
		var body: RigidBody3D = item
		if body.freeze:
			continue
		var pieces: Array = _body_pieces.get(body, [])
		if pieces.is_empty():
			continue
		var bounds := AABB()
		var first := true
		for piece in pieces:
			var box: AABB = _boxes[piece]
			bounds = box if first else bounds.merge(box)
			first = false
		# One empty cell of margin all round, where the flood starts.
		var low := Vector3i((bounds.position / cell).floor()) - Vector3i.ONE
		var high := Vector3i((bounds.end / cell).ceil()) + Vector3i.ONE
		var span := high - low
		var total := span.x * span.y * span.z
		if total <= 0 or total > MAX_AIR_CELLS:
			continue
		var solid := PackedByteArray()
		solid.resize(total)
		for piece in pieces:
			var box: AABB = _boxes[piece]
			var from := Vector3i((box.position / cell + Vector3(0.001, 0.001, 0.001)).floor()) - low
			var to := Vector3i((box.end / cell - Vector3(0.001, 0.001, 0.001)).ceil()) - low
			for x in range(maxi(from.x, 0), mini(to.x, span.x)):
				for y in range(maxi(from.y, 0), mini(to.y, span.y)):
					var row := (x * span.y + y) * span.z
					for z in range(maxi(from.z, 0), mini(to.z, span.z)):
						solid[row + z] = 1
		# Flood the outside: 2 marks a cell the outside water could reach.
		var stack := PackedInt32Array([0])
		solid[0] = 2
		var step_x := span.y * span.z
		var step_y := span.z
		while not stack.is_empty():
			var at: int = stack[stack.size() - 1]
			stack.resize(stack.size() - 1)
			@warning_ignore("integer_division")
			var x := at / step_x
			@warning_ignore("integer_division")
			var y := (at % step_x) / step_y
			var z := at % step_y
			if x > 0 and solid[at - step_x] == 0:
				solid[at - step_x] = 2
				stack.append(at - step_x)
			if x < span.x - 1 and solid[at + step_x] == 0:
				solid[at + step_x] = 2
				stack.append(at + step_x)
			if y > 0 and solid[at - step_y] == 0:
				solid[at - step_y] = 2
				stack.append(at - step_y)
			if y < span.y - 1 and solid[at + step_y] == 0:
				solid[at + step_y] = 2
				stack.append(at + step_y)
			if z > 0 and solid[at - 1] == 0:
				solid[at - 1] = 2
				stack.append(at - 1)
			if z < span.z - 1 and solid[at + 1] == 0:
				solid[at + 1] = 2
				stack.append(at + 1)
		# What is left at 0 is sealed air. Gather it into cubes inside the body.
		var origin_in_grid: Vector3 = to_grid * body.global_position
		var cubes: Dictionary = {}
		var cell_volume := cell * cell * cell
		for index in total:
			if solid[index] != 0:
				continue
			@warning_ignore("integer_division")
			var x := index / step_x
			@warning_ignore("integer_division")
			var y := (index % step_x) / step_y
			var z := index % step_y
			var middle := (Vector3(low + Vector3i(x, y, z)) + Vector3(0.5, 0.5, 0.5)) * cell
			_add_to_cube(cubes, middle - origin_in_grid, cell_volume)
		if cubes.is_empty():
			continue
		var points := PackedVector3Array()
		var volumes := PackedFloat32Array()
		for key in cubes:
			var cube: Array = cubes[key]
			points.append((cube[1] as Vector3) / float(cube[0]))
			volumes.append(float(cube[0]))
		_air[body] = [points, volumes]
		_rebuild_floats(body)


## Water holds up whatever is in it with the weight of the water it pushes
## aside (Archimedes), and drags on whatever moves through it. Each float is
## treated as a cube; the share of it below the surface is what counts.
func _run_buoyancy(delta: float) -> void:
	if terrain == null:
		return
	var surface := MapInfo.LAKE_Y
	# With no tsunami the waves reach no higher than this over the lake
	# (Build 72): a body above it is well clear without asking the waves.
	var calm := Weather.calm_water()
	var clear_above := surface + Weather.wave_reach() + 0.5
	if Native.active():
		# The bodies well above the water are passed over in C++ (Build 77),
		# as below; those near it float the GDScript way.
		if _machine_kernel == null:
			_machine_kernel = Native.make("MachineKernel")
		var sorted: Array = _machine_kernel.floats_near(_floats, surface, calm, clear_above)
		var near: Array = sorted[1]
		if Native.cross_check:
			Native.cross_floats += 1
			var mine := _floats_near_gd(surface, calm, clear_above)
			if mine != sorted:
				Native.note_difference("floating bodies: native %s, GDScript %s" % [sorted, mine])
		for body in near:
			_float_body(body, _floats[body], surface, delta)
		for key in sorted[0]:
			_floats.erase(key)
			_air.erase(key)
		return
	var gone: Array = []
	for key in _floats:
		# A body freed by a blast is still a key here until it is dropped.
		if not is_instance_valid(key):
			gone.append(key)
			continue
		var body: RigidBody3D = key
		if body.freeze:
			continue
		var data: Array = _floats[body]
		var reach: float = data[2]
		var place := body.global_transform
		# Far above the lake, with no tsunami about: nothing to work out.
		if place.origin.y - reach > surface + 30.0 and Weather.calm_water():
			continue
		if calm and place.origin.y - reach > clear_above:
			continue   # above the highest wave: what water_height would say
		_float_body(body, data, surface, delta)
	for key in gone:
		_floats.erase(key)
		_air.erase(key)


## The cross-check of floats_near: [the freed bodies, those near the water].
func _floats_near_gd(surface: float, calm: bool, clear_above: float) -> Array:
	var gone: Array = []
	var near: Array = []
	for key in _floats:
		if not is_instance_valid(key):
			gone.append(key)
			continue
		var body: RigidBody3D = key
		if body.freeze:
			continue
		var reach: float = (_floats[body] as Array)[2]
		var place := body.global_transform
		if place.origin.y - reach > surface + 30.0 and Weather.calm_water():
			continue
		if calm and place.origin.y - reach > clear_above:
			continue
		near.append(body)
	return [gone, near]


## One body near the water: how deep each of its float points is, and the
## lift and the drag there.
func _float_body(body: RigidBody3D, data: Array, surface: float, delta: float) -> void:
	var reach: float = data[2]
	var place := body.global_transform
	var level: float = Weather.water_height(place.origin)
	if place.origin.y - reach > maxf(surface, level) + 0.5:
		return   # well clear of the water
	if not terrain.lake_at(place.origin) and not Weather.flooded(place.origin, terrain.ground_at(place.origin)):
		return
	var current: Vector3 = Weather.water_velocity(place.origin)
	var points: PackedVector3Array = data[0]
	var volumes: PackedFloat32Array = data[1]
	var centre := place * body.center_of_mass
	var count := points.size()
	var drag_cap := body.mass / maxf(float(count), 1.0) / delta * 0.5
	for index in count:
		var at: Vector3 = place * points[index]
		var depth := Weather.water_height(at) - at.y
		var volume: float = volumes[index]
		var height := clampf(pow(volume, 1.0 / 3.0), 0.1, FLOAT_CELL)
		var under := clampf(depth / height + 0.5, 0.0, 1.0)
		if under <= 0.0:
			continue
		var force := Vector3(0.0, WATER_DENSITY * 9.81 * volume * under, 0.0)
		var moving: Vector3 = body.linear_velocity + body.angular_velocity.cross(at - centre) - current
		var speed := moving.length()
		if speed > 0.0001:
			var area := pow(volume, 2.0 / 3.0)
			var drag := 0.5 * WATER_DENSITY * WATER_DRAG * area * speed * under
			drag = minf(drag, drag_cap)   # never more than stops it in one step
			force -= moving * drag
		body.apply_force(force, at - place.origin)


## A thruster pushes its body along the thruster's own -Z, at the thruster.
## With nothing linked it runs flat out. A link to "On" switches it, and a
## link to "Throttle" scales it from -1 to 1.
func _run_thrusters() -> void:
	if not Native.active():
		_run_thrusters_gd()
		return
	if _machine_kernel == null:
		_machine_kernel = Native.make("MachineKernel")
	var note: bool = Stress.view or Stress.failure
	var delta := get_physics_process_delta_time()
	if not Native.cross_check:
		_thrusters = _machine_kernel.run_thrusters(_thrusters, self, engines, delta, note, applied, true)
		return
	# Both ways: what the kernel would push (before the fuel), then the
	# GDScript, noting what it did; compared to the last bit.
	var would: Array = _machine_kernel.run_thrusters(_thrusters, self, engines, delta, note, applied, false)
	_thrust_log = []
	_run_thrusters_gd()
	var log: Array = _thrust_log
	_thrust_log = null
	Native.cross_thrusters += 1
	if would.size() != log.size():
		Native.note_difference("thrusters: native %s, GDScript %s" % [would, log])
		return
	for n in range(0, log.size(), 4):
		var entry: Array = log[n]
		var same: bool = int(would[n]) == int(entry[0]) and float(would[n + 1]) == float(entry[1])
		if same and float(entry[2]) != 0.0:
			var expected: Array = _machine_kernel.thruster_force(entry[3], entry[4], entry[2])
			same = expected[0] == log[n + 1] and expected[1] == log[n + 2]
			if float(entry[2]) == float(entry[1]):
				same = same and would[n + 2] == log[n + 1] and would[n + 3] == log[n + 2]
		if not same:
			Native.note_difference("thruster %s: native %s, GDScript %s" % [entry[0], would.slice(n, n + 4), log.slice(n, n + 4)])
			return


## The thrusters the GDScript way.
func _run_thrusters_gd() -> void:
	var alive: Array = []
	for thruster in _thrusters:
		var body: RigidBody3D = _piece_body(thruster[0])
		if body == null:
			continue   # destroyed
		alive.append(thruster)
		var place: Transform3D = thruster[1]
		var thrust: float = thruster[2]
		var links: Dictionary = thruster[3]
		var flame: MeshInstance3D = thruster[4]
		var on: bool = _input_value(links, "on", 1.0) != 0.0
		var throttle: float = clampf(_input_value(links, "throttle", 1.0), -1.0, 1.0)
		var push: float = thrust * throttle if on else 0.0
		var push_before := push
		if push != 0.0 and engines != null:
			# One that does not run without fuel takes it from its tanks.
			push *= engines.thruster_fuel(_uid_of(thruster[0]), absf(push), get_physics_process_delta_time())
		_outputs[_uid_of(thruster[0])] = {"thrust": push}
		flame.visible = push != 0.0
		if _thrust_log != null and push_before != 0.0 and not body.freeze:
			# Native.cross_check: [[uid, push before the fuel, push, body, place], force, point, -]
			var note_force_at: Vector3 = body.global_transform.basis * (place.basis * Vector3(0.0, 0.0, -push))
			_thrust_log.append_array([[_uid_of(thruster[0]), push_before, push, body, place], note_force_at,
					body.global_transform.basis * place.origin, null])
		if push == 0.0 or body.freeze:
			continue
		var frame: Basis = body.global_transform.basis
		body.sleeping = false
		var thrust_force: Vector3 = frame * (place.basis * Vector3(0.0, 0.0, -push))
		body.apply_force(thrust_force, frame * place.origin)
		note_force(thruster[0], thrust_force)
	_thrusters = alive


## Gyro stabilisers: each turns its own body toward the pitch and roll its
## inputs ask for (degrees, 0 if not linked), level with wherever it is
## heading, and holds it there: a spring of Stiffness N m per degree off,
## damped by Damping N m per degree a second of turning, never more than Max
## torque in all. About the upright it only damps the turning toward the Yaw
## rate input (degrees a second to the right). Like a control-moment gyro
## it needs nothing to push against, and it does nothing while Off.
## Pitch and roll are the attitude sensor's: nose up and right side down
## positive. Its heading is taken from its nose, or from its top when the
## nose is near straight up or down, so it can stand a lying build up on end.
func _run_gyros() -> void:
	var alive: Array = []
	for gyro in _gyros:
		var body: RigidBody3D = _piece_body(gyro[0])
		if body == null:
			continue   # destroyed
		alive.append(gyro)
		var uid := _uid_of(gyro[0])
		var props: Dictionary = gyro[2]
		var links: Dictionary = gyro[3]
		var frame: Basis = (body.global_transform.basis * (gyro[1] as Transform3D).basis).orthonormalized()
		var forward := -frame.z
		var right := frame.x
		var up := frame.y
		var pitch := rad_to_deg(asin(clampf(forward.y, -1.0, 1.0)))
		var roll := rad_to_deg(atan2(-right.y, up.y))
		var on: bool = _input_value(links, "on", 1.0) != 0.0
		if not on or body.freeze:
			_outputs[uid] = {"pitch": pitch, "roll": roll, "effort": 0.0}
			continue
		# Heading: the nose's way over the ground, or the top's when it is on end.
		var heading := Vector3(forward.x, 0.0, forward.z) - Vector3(up.x, 0.0, up.z) * forward.y
		if heading.length() < 0.001:
			heading = Vector3.UP.cross(right)
			heading.y = 0.0
		heading = heading.normalized()
		var level_right := heading.cross(Vector3.UP).normalized()
		var want := Basis(level_right, Vector3.UP, -heading)
		var want_pitch := deg_to_rad(clampf(_input_value(links, "pitch", 0.0), -90.0, 90.0))
		var want_roll := deg_to_rad(clampf(_input_value(links, "roll", 0.0), -90.0, 90.0))
		want = Basis(level_right, want_pitch) * want
		want = Basis(-want.z, want_roll) * want
		var turn := Quaternion((want * frame.inverse()).orthonormalized())
		var angle := turn.get_angle()
		var off := Vector3.ZERO
		if angle > 0.00001:
			if angle > PI:
				angle -= TAU
			off = turn.get_axis() * angle
		off -= Vector3.UP * off.dot(Vector3.UP)   # the heading is its own business
		var spin: Vector3 = body.angular_velocity
		var spin_flat := spin - Vector3.UP * spin.dot(Vector3.UP)
		var stiffness := float(props.get("stiffness", 1000.0))
		var damping := float(props.get("damping", 1000.0))
		var yaw_want := -deg_to_rad(_input_value(links, "yaw_rate", 0.0))
		var torque := stiffness * rad_to_deg(1.0) * off - damping * rad_to_deg(1.0) * spin_flat \
				+ Vector3.UP * damping * rad_to_deg(1.0) * (yaw_want - spin.dot(Vector3.UP))
		var most := float(props.get("max_torque", 10000.0))
		var size := torque.length()
		if size > most:
			torque *= most / size
		_outputs[uid] = {"pitch": pitch, "roll": roll, "effort": minf(size / maxf(most, 0.001), 1.0)}
		if torque.length_squared() > 0.0:
			body.sleeping = false
			body.apply_torque(torque)
	_gyros = alive


## The glow behind a running thruster: a see-through cone trailing along +Z.
func _new_flame(place: Transform3D, size_m: Vector3) -> MeshInstance3D:
	if _flame_mesh == null:
		var cone := CylinderMesh.new()
		cone.height = 1.0
		cone.bottom_radius = 0.5
		cone.top_radius = 0.04
		cone.radial_segments = 16
		cone.rings = 1
		var glow := StandardMaterial3D.new()
		glow.albedo_color = Color(1.0, 0.62, 0.15, 0.7)
		glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		cone.material = glow
		_flame_mesh = cone
	var flame := MeshInstance3D.new()
	flame.mesh = _flame_mesh
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var width: float = 0.6 * minf(size_m.x, size_m.y)
	var length: float = 1.5 * size_m.z
	# The cone is built along Y with its wide end down. Stretch it, then lay
	# it along +Z with the wide end at the nozzle.
	var lay_back := Basis(Vector3.RIGHT, PI * 0.5) * Basis.from_scale(Vector3(width, length, width))
	flame.transform = place * Transform3D(lay_back, Vector3(0.0, 0.0, size_m.z * 0.5 + length * 0.5))
	flame.visible = false
	return flame


# --- Build 96: afterburner plumes -----------------------------------------------

## Groups the thrusters into nozzles and gives each a plume. Thrusters on
## one body that push along the same line, one behind the other, are one
## engine: the fighters put a small dry thruster and a big afterburner
## thruster on each nozzle (make_f35.py's THRUST and BURNER), so in a group
## the one with the least thrust is the dry engine and the rest are its
## afterburner. A thruster with an "On" link is a main engine; one with only
## a throttle (the F-35's roll posts, a jet's steering jets) is a control jet,
## which shows the dry glow but never the afterburner's colours.
## How hard an afterburner runs: the game's jets hold their afterburner
## thrusters well under their rating (make_f35.py keeps the F-35 under 6.5 g
## along its path, so full and a third of the left trigger push the same on
## the runway), so the thrust alone can't show the pilot's setting. While
## the afterburner stage pushes, its level is the controls that work only
## the afterburner: its thrusters' links are followed back to the key,
## gamepad and mouse inputs they read, and of those the left trigger and
## Shift (where every jet in tools/make_*.py puts it) are the afterburner's;
## a build with neither uses the inputs its dry thruster doesn't read. With
## none of them held (a build flown by the game, hyper mode on LB) it is
## the afterburner thrusters' share of their rating over BURNER_FULL.
## The old orange cones stay, undrawn: they are still what the thrusters
## switch on and off, and what the tests look at.
func _make_plumes() -> void:
	_clear_plumes()
	_plume_count = _thrusters.size()
	# Grouped where they are now, in the world: an afterburner thruster can
	# sit on another body from its dry one (the SR-71's).
	var groups: Array = []   # [axis, members, width]; member: [uid, thrust, flame, along, width, engine, origin,
	                         #   body, axis in the body, origin in the body, back face along it in the body]
	for thruster in _thrusters:
		var body: RigidBody3D = _piece_body(thruster[0])
		var flame: MeshInstance3D = thruster[4]
		if body == null or flame == null or not is_instance_valid(flame):
			continue
		var uid := _uid_of(thruster[0])
		var record: Dictionary = _records.get(uid, {})
		if record.is_empty():
			continue
		var size_m: Vector3 = Units.to_metres(record["size"] as Vector3i)
		var place: Transform3D = thruster[1]
		var local_axis := place.basis.z.normalized()
		var world: Transform3D = body.global_transform * place
		var axis := world.basis.z.normalized()
		var width := minf(size_m.x, size_m.y)
		var along := world.origin.dot(axis) + size_m.z * 0.5
		var engine := (record.get("links", {}) as Dictionary).has("on")
		var member := [uid, float(thruster[2]), flame, along, width, engine, world.origin,
				body, local_axis, place.origin, place.origin.dot(local_axis) + size_m.z * 0.5]
		var home: Array = []
		for group in groups:
			if (group[0] as Vector3).dot(axis) < 0.995:
				continue
			var other: Array = (group[1] as Array)[0]
			var offset: Vector3 = world.origin - (other[6] as Vector3)
			var side := (offset - axis * offset.dot(axis)).length()
			var gap := absf(offset.dot(axis))   # one right behind the other, not the two ends of a wing
			if side < 0.35 * maxf(width, float(group[2])) and gap < maxf(4.0 * maxf(width, float(group[2])), 3.0):
				home = group
				break
		if home.is_empty():
			groups.append([axis, [member], width])
		else:
			(home[1] as Array).append(member)
			home[2] = maxf(float(home[2]), width)
	if groups.is_empty():
		return
	_plume_root = Node3D.new()
	_plume_root.name = "Plumes"
	add_child(_plume_root)
	for group in groups:
		var members: Array = group[1]
		members.sort_custom(func(a: Array, b: Array) -> bool: return float(a[1]) < float(b[1]))
		var rear: Array = members[0]
		var engine := false
		for member in members:
			if float(member[3]) > float(rear[3]):
				rear = member
			engine = engine or bool(member[5])
		var plume: Node3D = ThrustPlume.make(0.85 * float(group[2]))
		plume.set("start", _nozzle_exit(rear[7], rear[8], rear[9], float(rear[10]), float(group[2])))
		_plume_root.add_child(plume)
		var list: Array = []
		for member in members:
			list.append([member[0], member[1]])
			(member[2] as MeshInstance3D).layers = 0   # the plume draws it now
		var controls: Array = []
		if members.size() > 1:
			var dry_reach := _inputs_upstream(int(members[0][0]))
			var burner_reach := {}
			for n in range(1, members.size()):
				burner_reach.merge(_inputs_upstream(int(members[n][0])))
			# The game's jets all put the afterburner on the left trigger
			# and Shift; a build that doesn't: whatever only its afterburner reads.
			for key in burner_reach:
				var source: Dictionary = _records.get(int(burner_reach[key][0]), {})
				var props: Dictionary = source.get("props", {})
				if str(props.get("control", "")) in BURNER_PADS or str(props.get("key", "")) in BURNER_KEYS:
					controls.append(burner_reach[key])
			if controls.is_empty():
				for key in burner_reach:
					if not dry_reach.has(key):
						controls.append(burner_reach[key])
		_plumes.append([plume, rear[2], list, members.size() > 1, engine, controls])


## The key, gamepad and mouse inputs a part's links lead back to, through
## any number of gates: "uid:output" -> [uid, output].
func _inputs_upstream(uid: int) -> Dictionary:
	var found := {}
	var seen := {uid: true}
	var waiting: Array = [uid]
	while not waiting.is_empty() and seen.size() < 5000:
		var at: int = waiting.pop_back()
		var links: Dictionary = (_records.get(at, {}) as Dictionary).get("links", {})
		for port in links:
			var link: Variant = links[port]
			if not (link is Dictionary):
				continue
			var source := int((link as Dictionary).get("uid", 0))
			var type := str((_records.get(source, {}) as Dictionary).get("type", ""))
			if type in PILOT_INPUTS:
				var output := str((link as Dictionary).get("output", ""))
				found["%d:%s" % [source, output]] = [source, output]
			elif not seen.has(source) and _records.has(source):
				seen[source] = true
				waiting.append(source)
	return found


## How far past a thruster's back face (`along` on `axis`, through `origin`,
## in `body`'s space) the build's own parts on that line reach: the nozzle
## round the thruster, where the flame comes out into the air. Up to six
## nozzles' widths back.
func _nozzle_exit(body: RigidBody3D, axis: Vector3, origin: Vector3, along: float, width: float) -> float:
	var reach := along
	for piece in _body_pieces.get(body, []):
		var entry: Variant = _pieces.get(piece)
		if entry == null:
			continue
		var record: Dictionary = _records.get(int((entry as Dictionary)["uid"]), {})
		if record.is_empty() or str(record.get("type", "")) == "thruster":
			continue
		var place: Transform3D = (entry as Dictionary)["place"]
		var offset := place.origin - origin
		if (offset - axis * offset.dot(axis)).length() > 0.5 * width:
			continue
		var half: Vector3 = Units.to_metres(record["size"] as Vector3i) * 0.5
		var depth := absf(place.basis.x.dot(axis)) * half.x + absf(place.basis.y.dot(axis)) * half.y + absf(place.basis.z.dot(axis)) * half.z
		var far := place.origin.dot(axis) + depth
		if far > reach and far < along + 6.0 * width:
			reach = far
	return reach - along


func _clear_plumes() -> void:
	if _plume_root != null and is_instance_valid(_plume_root):
		_plume_root.queue_free()
	_plume_root = null
	_plumes.clear()
	_plume_count = -1


## Each frame: every plume follows its nozzle and shows the thrust its
## thrusters made in the last physics tick (their "thrust" outputs).
func _draw_plumes(delta: float) -> void:
	if _thrusters.size() != _plume_count:
		_make_plumes()
	for entry in _plumes:
		if not is_instance_valid(entry[0]):
			continue
		var plume: Node3D = entry[0]
		# (Asked before it is given a type: a nozzle blown off is freed.)
		if not is_instance_valid(entry[1]) or not (entry[1] as Node).is_inside_tree():
			plume.visible = false
			continue
		var flame: MeshInstance3D = entry[1]
		var members: Array = entry[2]
		var dry := 0.0
		var burner := 0.0
		if bool(entry[3]) and bool(entry[4]):
			var first: Array = members[0]
			dry = absf(float(_outputs.get(int(first[0]), {}).get("thrust", 0.0))) / maxf(float(first[1]), 1.0)
			var pushed := 0.0
			var most := 0.0
			for n in range(1, members.size()):
				var member: Array = members[n]
				pushed += absf(float(_outputs.get(int(member[0]), {}).get("thrust", 0.0)))
				most += float(member[1])
			burner = 0.0
			if pushed > 0.0:
				for control in entry[5]:
					burner = maxf(burner, absf(read_output(int(control[0]), str(control[1]), 0.0)))
				if burner < 0.02:
					burner = clampf(pushed / maxf(most, 1.0) / BURNER_FULL, 0.0, 1.0)
		else:
			var pushing := 0.0
			var rated := 0.0
			for member in members:
				pushing += absf(float(_outputs.get(int(member[0]), {}).get("thrust", 0.0)))
				rated += float(member[1])
			dry = pushing / maxf(rated, 1.0)
			if bool(entry[4]) and members.size() == 1:
				burner = clampf((dry - ThrustPlume.BURN_FROM) / (1.0 - ThrustPlume.BURN_FROM), 0.0, 1.0)
		# The flame is a unit cone along its own +Y with its wide end, the
		# nozzle's exit, at -0.5 (_new_flame).
		var frame := flame.global_transform
		var out := frame.basis.y.normalized()
		var up := frame.basis.x.cross(out).normalized()
		if up.length_squared() < 0.5:
			up = out.cross(Vector3.RIGHT).normalized()
		plume.global_transform = Transform3D(Basis(up.cross(out).normalized(), up, out),
				frame * Vector3(0.0, -0.5, 0.0) + out * float(plume.get("start")))
		plume.call("show_thrust", dry, burner, delta)


## Lift and drag on every aero panel. Each panel takes the air's speed at its
## own centre, including the spin of the body it is on. See aero.gd. Wings
## low over the ground or the water are in ground effect (_ground_effect).
func _run_aero(delta: float) -> void:
	# Worked out once per body, not per panel: where it is, how it moves, the
	# wind and the air's density there (a plane is small next to how fast
	# either changes), and the push and twist of all its panels, put on in
	# one go. That is the same as putting each panel's force on at its place.
	var alive: Array = []
	var owners: Array = []        # the body of each panel in alive
	var bodies: Dictionary = {}   # body -> [frame basis, mass centre offset, velocity, spin, wind, density, push, twist, active, mass, position]
	var stressed := Stress.view or Stress.failure
	var lift_slope := 4.0
	var stall_low := deg_to_rad(Aero.STALL_ANGLE - Aero.STALL_BLEND)
	var stall_high := deg_to_rad(Aero.STALL_ANGLE + Aero.STALL_BLEND)
	var skin_max := Aero.SKIN_CL_MAX
	var skin_hold := deg_to_rad(Aero.SKIN_HOLD_TO)
	var skin_fade := (PI / 2.0) / (PI / 2.0 - skin_hold)
	for panel in _panels:
		var entry: Variant = _pieces.get(panel[0])
		if entry == null:
			continue   # destroyed
		var body: RigidBody3D = entry["body"]
		if body == null:
			continue
		alive.append(panel)
		owners.append(body)
		if not bodies.has(body):
			var frame: Transform3D = body.global_transform
			var active: bool = not ((body.freeze or body.sleeping) and body != held_body)
			bodies[body] = [frame.basis, frame.basis * body.center_of_mass, body.linear_velocity, body.angular_velocity,
					Weather.wind_at(frame.origin), Aero.air_density(frame.origin.y), Vector3.ZERO, Vector3.ZERO, active,
					body.mass, frame.origin]
	# body -> [surface height, span, aspect ratio, how flat], for the bodies
	# whose craft is low enough to be in ground effect. Mostly empty.
	var low: Dictionary = _ground_effect(alive, owners, bodies)
	for index in alive.size():
		var panel: Array = alive[index]
		var body: RigidBody3D = owners[index]
		var state: Array = bodies[body]
		if not state[8]:
			continue
		var basis: Basis = state[0]
		var arm: Vector3 = basis * (panel[1] as Vector3)
		var from_mass_centre: Vector3 = arm - (state[1] as Vector3)
		var moving: Vector3 = (state[2] as Vector3) + (state[3] as Vector3).cross(from_mass_centre) - (state[4] as Vector3)
		# Aero.panel_force, inline: it runs for every panel every tick.
		var speed: float = moving.length()
		if speed < 0.05:
			continue
		var normal: Vector3 = basis * (panel[2] as Vector3)
		var heading: Vector3 = moving / speed
		var facing: float = heading.dot(normal)
		var sine: float = minf(absf(facing), 1.0)
		var angle: float = asin(sine)
		var stalled: float
		if panel[5]:
			stalled = 0.0 if angle <= skin_hold else 1.0
		else:
			stalled = smoothstep(stall_low, stall_high, angle)
		# Ground effect (Aero, "Ground effect"): a level panel within a span
		# of the surface loses induced drag and gains lift.
		var lift_gain := 1.0
		var drag_cut := 1.0
		if not low.is_empty():
			var ground: Variant = low.get(body)
			if ground != null:
				var strength: float = smoothstep(GROUND_EFFECT_LEVEL_LOW, GROUND_EFFECT_LEVEL_HIGH, absf(normal.y)) * float(ground[3])
				var high: float = ((state[10] as Vector3).y + arm.y - float(ground[0])) / float(ground[1])
				if strength > 0.0 and high < Aero.GROUND_EFFECT_REACH:
					var cut: float = Aero.ground_effect_drag_cut(high)
					drag_cut = 1.0 - (1.0 - cut) * strength
					lift_gain = 1.0 + (Aero.ground_effect_lift_gain(cut, float(ground[2])) - 1.0) * strength
		var pressure: float = 0.5 * float(state[5]) * speed * speed * float(panel[3])
		var force := Vector3.ZERO
		if not panel[4]:
			force = -heading * (pressure * (0.01 + 2.0 * sine * sine * lerpf(drag_cut, 1.0, stalled)))
		var across: Vector3 = normal - heading * facing
		if across.length_squared() > 0.00000001:
			var lift_way: Vector3 = across.normalized() * -signf(facing)
			var gain: float = lift_gain if lift_way.y > 0.0 else 1.0
			var coefficient: float
			if panel[5]:
				# A living skin: no stall (Aero.skin_lift_coefficient, inline).
				coefficient = minf(lift_slope * angle, skin_max) * gain if angle <= skin_hold \
						else skin_max * sin((PI / 2.0 - angle) * skin_fade)
			else:
				coefficient = lerpf(lift_slope * angle * gain, sin(2.0 * angle), stalled)
			force += lift_way * (pressure * coefficient)
		# A tiny, light body in a fast airflow could be thrown about by one
		# tick's force. Never push harder than would stop it dead in two ticks.
		if body != held_body:
			force = force.limit_length(0.5 * float(state[9]) * speed / delta)
		state[6] = (state[6] as Vector3) + force
		state[7] = (state[7] as Vector3) + from_mass_centre.cross(force)
		if stressed:
			applied[panel[0]] = (applied.get(panel[0], Vector3.ZERO) as Vector3) + force
		if not _air_record.is_empty():
			(_air_record["panels"] as Array).append([panel[0], force])
		if held_body != null:
			_note_air(body, force, arm)
	for key in bodies:
		var state: Array = bodies[key]
		if not _air_record.is_empty():
			(_air_record["pushes"] as Dictionary)[key] = [state[6], state[7]]
		if state[8] and (state[6] as Vector3) != Vector3.ZERO:
			var body: RigidBody3D = key
			body.apply_central_force(state[6])
			body.apply_torque(state[7])
	_panels = alive


# --- Ground effect ---------------------------------------------------------------

const GROUND_EFFECT_LOOK := 150.0       # metres: a craft higher than this over the surface can't be in ground effect
const GROUND_EFFECT_LEVEL_LOW := 0.5    # a panel tipped further than 60 degrees from level gets none...
const GROUND_EFFECT_LEVEL_HIGH := 0.85  # ...and one within 32 degrees of level all of it
const GROUND_EFFECT_ROUGH_LOW := 0.05   # the surface under the wing rising and falling by this share of the span still counts as flat...
const GROUND_EFFECT_ROUGH_HIGH := 0.2   # ...and by this much it is too rough for any ground effect

## The surface under a world position, in game metres: the ground, or the
## water where it is the lake (waves and tsunamis included).
func surface_height(at: Vector3) -> float:
	var ground: float = terrain.ground_at(at)
	if terrain.lake_at(at) or Weather.flooded(at, ground):
		return maxf(ground, Weather.water_height(at))
	return ground


## The bodies of every craft low enough over the surface for ground effect:
## body -> [surface height, wingspan, aspect ratio, flatness 0 to 1].
##
## A craft is all the bodies joined to each other, so a wing's ailerons count
## as part of its span. Its span is how wide its level panels reach across
## the way it is going, and its aspect ratio span^2 / their area. The
## surface is read under the middle of the wing and half a span ahead,
## behind and to each side: its average is the height ground effect counts
## from, and the more it rises and falls (hills, a shore), the less effect.
func _ground_effect(alive: Array, owners: Array, bodies: Dictionary) -> Dictionary:
	if terrain == null:
		return {}
	var near: Array = []
	for key in bodies:
		var state: Array = bodies[key]
		var at: Vector3 = state[10]
		if state[8] and at.y - surface_height(at) < GROUND_EFFECT_LOOK:
			near.append(key)
	if near.is_empty():
		return {}
	# Which craft each body belongs to: joined through any joint.
	var parent: Dictionary = {}
	for joint in _joints:
		var a: RigidBody3D = _piece_body(joint["a"])
		var b: RigidBody3D = _piece_body(joint["b"])
		if a == null or b == null or a == b:
			continue
		var root_a: RigidBody3D = _craft_root(parent, a)
		var root_b: RigidBody3D = _craft_root(parent, b)
		if root_a != root_b:
			parent[root_b] = root_a
	var crafts: Dictionary = {}   # root -> [side, ahead, lowest along side, highest, level area, a body's position]
	for key in near:
		var root: RigidBody3D = _craft_root(parent, key)
		if not crafts.has(root):
			var state: Array = bodies[key]
			var flat_speed: Vector3 = state[2] as Vector3
			flat_speed.y = 0.0
			var ahead: Vector3 = flat_speed.normalized() if flat_speed.length() > 1.0 else ((state[0] as Basis) * Vector3.FORWARD * Vector3(1, 0, 1)).normalized()
			if ahead == Vector3.ZERO:
				ahead = Vector3.FORWARD
			crafts[root] = [Vector3.UP.cross(ahead).normalized(), ahead, INF, -INF, 0.0, Vector3.ZERO, 0.0]
	for index in alive.size():
		var body: RigidBody3D = owners[index]
		var craft: Variant = crafts.get(_craft_root(parent, body))
		if craft == null:
			continue
		var panel: Array = alive[index]
		var state: Array = bodies[body]
		var normal: Vector3 = (state[0] as Basis) * (panel[2] as Vector3)
		var level := absf(normal.y)
		if level < GROUND_EFFECT_LEVEL_LOW:
			continue
		var at: Vector3 = (state[10] as Vector3) + (state[0] as Basis) * (panel[1] as Vector3)
		var area := float(panel[3])
		var half := 0.5 * sqrt(area)
		var along: float = at.dot(craft[0])
		craft[2] = minf(float(craft[2]), along - half)
		craft[3] = maxf(float(craft[3]), along + half)
		craft[4] = float(craft[4]) + area * level
		craft[5] = (craft[5] as Vector3) + at * area
		craft[6] = float(craft[6]) + area
	var low: Dictionary = {}
	for root in crafts:
		var craft: Array = crafts[root]
		if float(craft[4]) <= 0.0:
			continue
		var span: float = maxf(float(craft[3]) - float(craft[2]), 0.25)
		var aspect: float = clampf(span * span / float(craft[4]), 0.5, 30.0)
		var middle: Vector3 = (craft[5] as Vector3) / float(craft[6])
		var side: Vector3 = craft[0] * (0.5 * span)
		var ahead: Vector3 = craft[1] * (0.5 * span)
		var lowest := INF
		var highest := -INF
		var total := 0.0
		for spot in [middle, middle + side, middle - side, middle + ahead, middle - ahead]:
			var height: float = surface_height(spot)
			lowest = minf(lowest, height)
			highest = maxf(highest, height)
			total += height
		var surface := total / 5.0
		if middle.y - surface > span * Aero.GROUND_EFFECT_REACH + 0.5 * span:
			continue
		var flat := 1.0 - smoothstep(GROUND_EFFECT_ROUGH_LOW, GROUND_EFFECT_ROUGH_HIGH, (highest - lowest) / span)
		if flat <= 0.0:
			continue
		craft.append([surface, span, aspect, flat])
	for key in bodies:
		var craft: Variant = crafts.get(_craft_root(parent, key))
		if craft != null and (craft as Array).size() > 7:
			low[key] = craft[7]
	return low


func _craft_root(parent: Dictionary, body: RigidBody3D) -> RigidBody3D:
	var root := body
	while parent.has(root):
		root = parent[root]
	return root


# --- Reload gates -------------------------------------------------------------

## Each reload gate's payload: what is built on its rail (its own +Y face)
## and everything joined on beyond that, found the way the offsetters find
## what they move. If it reaches round to another face of the gate it can't
## be told apart from the rest of the build, and the gate has no payload.
## A copy of every payload record is kept to make it again from.
func _find_reload_payloads() -> void:
	for key in _records.keys():
		var uid: int = key
		var record: Dictionary = _records[uid]
		if str(record["type"]) != "reload_gate":
			continue
		var payload: Array = _parts_on_rail(uid, record)
		var snapshot: Dictionary = {}
		for item in payload:
			snapshot[item] = (_records[item] as Dictionary).duplicate(true)
		# How far the payload reaches out from the rail: a let-go payload
		# has to be that far clear before the next one can be made.
		# The whole payload's length that way, not its longest part's: a
		# missile of several parts must be all of its length clear, or the
		# next one is made inside its tail.
		var up: Vector3 = (record["rot"] as Basis).y.normalized()
		var low := INF
		var high := -INF
		for item in payload:
			var box: AABB = BuildGrid.bounds_of(_records[item])
			for corner in 8:
				var along: float = box.get_endpoint(corner).dot(up)
				low = minf(low, along)
				high = maxf(high, along)
		var reach := high - low if high >= low else 0.0
		_reload_gates[uid] = {"payload": payload, "snapshot": snapshot, "current": payload.duplicate(),
				"released": [], "waited": 0.0, "waiting": false, "used": 0, "reach": reach}
		for item in payload:
			_payload_safe[item] = INF


## A payload has to be welded to its gate to be held and let go. One that
## isn't (it only touches the rail at a corner, say) is not reloaded.
func _check_reload_payloads() -> void:
	for key in _reload_gates:
		var uid: int = key
		var gate: Dictionary = _reload_gates[uid]
		var gate_body: RigidBody3D = _piece_body(uid * PIECES)
		var welded := gate_body != null
		for item in gate["payload"]:
			var piece: int = int(item) * PIECES
			if welded and _pieces.has(piece) and _piece_body(piece) != gate_body:
				welded = false
		if not welded and not (gate["payload"] as Array).is_empty():
			FailureLog.note("Reload gate (part %d): what is on its rail isn't welded to it, so it can't be let go and made again" % uid)
			gate["payload"] = []
			gate["current"] = []


func _parts_on_rail(uid: int, record: Dictionary) -> Array:
	var rot: Basis = record["rot"]
	var own_box: AABB = BuildGrid.bounds_of(record)
	var up: Vector3 = rot.y.normalized()
	var size_m: Vector3 = Units.to_metres(record["size"] as Vector3i)
	var top_middle: Vector3 = Vector3(record["pos"] as Vector3i) * Units.UNIT + up * size_m.y * 0.5
	var boxes: Dictionary = {}
	for other_key in _records:
		if other_key != uid and not is_hidden_control(_records[other_key]):
			boxes[other_key] = BuildGrid.bounds_of(_records[other_key])
	var on_rail: Dictionary = {}
	var queue: Array = []
	for other_key in boxes:
		var box: AABB = boxes[other_key]
		if _touching(box, own_box) and (box.get_center() - top_middle).dot(up) > -0.001:
			on_rail[other_key] = true
			queue.append(other_key)
	while not queue.is_empty():
		var current: int = queue.pop_back()
		var current_box: AABB = boxes[current]
		for other_key in boxes:
			if on_rail.has(other_key):
				continue
			var other_box: AABB = boxes[other_key]
			if not _touching(other_box, current_box):
				continue
			if _touching(other_box, own_box) and (other_box.get_center() - top_middle).dot(up) <= -0.001:
				return []   # it wraps round to the gate's other side
			on_rail[other_key] = true
			queue.append(other_key)
	return on_rail.keys()


## Lets go of each loaded gate's payload while its Release is on, and makes
## the payload again once it has been gone for the reload time.
func _run_reload_gates(delta: float) -> void:
	if _reload_gates.is_empty():
		pass   # nothing to run either way (Build 86); the bodies changed are still weighed below
	elif Native.active():
		_drive_ready()
		if Native.cross_check:
			_cross_check_gates(delta)
		else:
			_drive_kernel.run_gates(delta, occupied_seat, self, _change_count, true)
	else:
		_run_gates(delta)
	# A body that lost or gained payloads is weighed again once, however many
	# of its gates let go or reloaded this tick (a bomber's salvo).
	for body in _changed_bodies:
		if is_instance_valid(body) and _body_pieces.has(body):
			_refresh_body(body)
	_changed_bodies.clear()


## Marks a body to be weighed again at the end of this tick's reload gates.
func _body_changed(body: RigidBody3D) -> void:
	_changed_bodies[body] = true


func _run_gates(delta: float) -> void:
	for key in _reload_gates:
		_run_gate(key, delta)


## One reload gate's tick (see _run_gates).
func _run_gate(uid: int, delta: float) -> void:
	var gate: Dictionary = _reload_gates[uid]
	if _dead.has(uid) or (gate["payload"] as Array).is_empty():
		return
	var gate_body: RigidBody3D = _piece_body(uid * PIECES)
	if gate_body == null:
		return
	var record: Dictionary = _records[uid]
	var props: Dictionary = record.get("props", {})
	# What of the payload is still on the rail: alive, and still part of
	# the gate's body. Worked out again only when the build has changed
	# (a part broken or let go somewhere); otherwise the last answer holds.
	var held: Array = gate.get("held", [])
	if int(gate.get("held_at", -1)) != _change_count:
		held = []
		for item in gate["current"]:
			var part: int = item
			if _dead.has(part):
				continue
			for index in PIECES:
				var piece: int = part * PIECES + index
				if _pieces.has(piece) and (_pieces[piece] as Dictionary)["body"] == gate_body:
					held.append(piece)
		gate["held"] = held
		gate["held_at"] = _change_count
	var loaded := not held.is_empty()
	var links: Dictionary = record.get("links", {})
	if loaded and _input_value(links, "release", 0.0) != 0.0:
		_move_to_new_body(gate_body, held)
		var let_go: RigidBody3D = _piece_body(held[0])
		if let_go != null and let_go != gate_body:
			let_go.collision_layer = Units.LAYER_ORDNANCE
		_change_count += 1
		_body_changed(gate_body)
		gate_body.sleeping = false
		gate["released"] = held
		loaded = false
		var armed_at: float = _alive_time + maxf(float(props.get("safe_time", 0.5)), 0.0)
		for item in gate["current"]:
			_payload_safe[item] = armed_at
		_push_off(uid, record, gate_body, held, float(props.get("push_speed", 0.0)))
	if loaded:
		gate["waiting"] = false
	else:
		if not bool(gate["waiting"]):
			gate["waiting"] = true
			gate["waited"] = 0.0
		gate["waited"] = float(gate["waited"]) + delta
		# The Reload time input, while linked, overrides the setting, so a
		# build can change how fast a gate reloads as it goes.
		var reload_time: float = maxf(_input_value(links, "reload_time", float(props.get("reload_time", 3.0))), 0.0)
		var limit := int(float(props.get("reloads", 0.0)))
		if float(gate["waited"]) >= reload_time and (limit <= 0 or int(gate["used"]) < limit) \
				and not _rail_blocked(gate, gate_body):
			gate["current"] = _remake_payload(gate, gate_body)
			_change_count += 1
			gate["used"] = int(gate["used"]) + 1
			gate["waiting"] = false
			loaded = true
	_outputs[uid] = {"loaded": 1.0 if loaded else 0.0, "reloads": float(gate["used"])}


## True for an explosive (or any part) of a reload gate's payload that is
## still on the rail, or was let go less than the gate's safe time ago: its
## Detonate signal is ignored, so a bump on the rail or a brush with the
## next missile on the way out doesn't set it off. Destroyed while still on
## the rail, it still goes; let go and destroyed within the safe time (it
## hit something close by), it is a dud.
func is_payload_safe(uid: int) -> bool:
	return _alive_time < float(_payload_safe.get(uid, -1.0))


## Sends a payload just let go off the rail at `speed` (m/s), straight out
## from the rail, and pushes the gate's body back by as much (an ejector
## rack), so a bomb clears its bay at once instead of drifting out of it.
func _push_off(uid: int, record: Dictionary, gate_body: RigidBody3D, held: Array, speed: float) -> void:
	if speed <= 0.0 or held.is_empty():
		return
	var body: RigidBody3D = _piece_body(held[0])
	if body == null or body == gate_body or body.freeze:
		return
	var out: Vector3 = (gate_body.global_transform.basis * (record["rot"] as Basis).y).normalized()
	body.linear_velocity += out * speed
	if not gate_body.freeze:
		var centre: Vector3 = body.global_transform * body.center_of_mass
		gate_body.apply_impulse(-out * speed * body.mass, centre - gate_body.global_position)


## True for a body that is nothing but a payload a reload gate let go: a
## dropped bomb, a fired missile.
func is_ordnance(body: RigidBody3D) -> bool:
	var pieces: Array = _body_pieces.get(body, [])
	return not pieces.is_empty() and is_dropped_payload(_uid_of(pieces[0]))


## True for a part of a reload gate's payload, held on its rail or let go.
func is_payload(uid: int) -> bool:
	return _payload_safe.has(uid)


## True for a part of a payload a reload gate has let go: a dropped bomb, a
## fired missile. This build's own blasts pass it by.
func is_dropped_payload(uid: int) -> bool:
	return _payload_safe.has(uid) and float(_payload_safe[uid]) != INF


## True while the last payload let go is still sitting where the new one
## would go (a rocket that didn't light, say), or hasn't yet got clear of
## it (a bomb falling out of its bay).
func _rail_blocked(gate: Dictionary, gate_body: RigidBody3D) -> bool:
	var origin: Vector3 = body_origin_in_grid(gate_body)
	var clear: float = maxf(0.5, float(gate.get("reach", 0.0)) + 0.1)
	for item in gate["released"]:
		var piece: int = item
		if not _pieces.has(piece):
			continue
		var entry: Dictionary = _pieces[piece]
		var body: RigidBody3D = entry["body"]
		if body == gate_body:
			continue
		var now: Vector3 = body.global_transform * (entry["centre"] as Vector3)
		var home: Vector3 = gate_body.global_transform * (_piece_centre(piece, _records[_uid_of(piece)]) - origin)
		if now.distance_to(home) < clear:
			return true
	return false


## Makes a gate's payload again, welded on its rail, from the copy kept at
## spawn. Every part gets a new uid; links between the payload's own parts
## are pointed at the new parts, and links in from the rest of the build
## stay as they were. Returns the new uids.
func _remake_payload(gate: Dictionary, gate_body: RigidBody3D) -> Array:
	var renamed: Dictionary = {}
	for item in gate["payload"]:
		renamed[int(item)] = _next_uid
		_next_uid += 1
	var origin: Vector3 = body_origin_in_grid(gate_body)
	_shaped = _own_shaped
	_meets = _own_meets
	_near = _own_near
	var made: Array = []
	var new_pieces: Array = []
	for old_uid in renamed:
		var record: Dictionary = (gate["snapshot"][old_uid] as Dictionary).duplicate(true)
		var links: Dictionary = record.get("links", {})
		for port in links:
			var link: Dictionary = links[port]
			var source := int(link.get("uid", 0))
			if renamed.has(source):
				link["uid"] = renamed[source]
		var new_uid: int = renamed[old_uid]
		_records[new_uid] = record
		_hurt.erase(new_uid)
		var material: String = record["material"]
		if MaterialLibrary.is_immovable(material):
			_health[new_uid] = INF
		else:
			_health[new_uid] = BuildGrid.mass_of(record) * float(MaterialLibrary.info(material)["strength"])
		for index in piece_count(record):
			var piece: int = new_uid * PIECES + index
			_boxes[piece] = _piece_box(piece, record)
			_note_shape(piece, record)
			_build_piece(gate_body, piece, origin)
			new_pieces.append(piece)
		made.append(new_uid)
		_payload_safe[new_uid] = INF
	(_body_pieces[gate_body] as Array).append_array(new_pieces)
	_body_changed(gate_body)
	gate_body.sleeping = false
	parts_added.emit(made)
	return made


# --- The native wings and drag (Build 70) -----------------------------------------
# The same sums as _run_aero and _run_body_drag, in C++ (native/src/aero_kernel.cpp):
# each body read once from the physics server, the forces put back there in
# the same order. The wind at each body and the ground effect are worked
# out here, as before, and handed in each tick.

## What the kernel was set up for: when any of it changes, it is set up again.
func _air_kernel_key() -> Array:
	return [generation, _air_version, _bodies.size(), _pieces.size(), _panels.size(), _drag.size(), _joints.size()]


func _set_up_air_kernel() -> void:
	if _control_kernel != null and not Native.cross_check:
		_control_to_dicts()   # the carried wings as the native hinges have turned them
	_air_kernel = Native.make("AeroKernel")
	_air_bodies = []
	_air_owners = []
	_air_uids = []
	_air_ordnance = []
	var index_of: Dictionary = {}
	var alive: Array = []
	var panel_body := PackedInt32Array()
	var arms := PackedVector3Array()
	var normals := PackedVector3Array()
	var areas := PackedFloat64Array()
	var flags := PackedInt32Array()
	for panel in _panels:
		var entry: Variant = _pieces.get(panel[0])
		if entry == null:
			continue   # destroyed
		var body: RigidBody3D = entry["body"]
		if body == null:
			continue
		alive.append(panel)
		if not index_of.has(body):
			index_of[body] = _air_bodies.size()
			_air_bodies.append(body)
		_air_owners.append(body)
		_air_uids.append(panel[0])
		panel_body.append(index_of[body])
		arms.append(panel[1])
		normals.append(panel[2])
		areas.append(float(panel[3]))
		flags.append((1 if panel[4] else 0) | (2 if panel[5] else 0))
	_panels = alive
	_air_aero_count = _air_bodies.size()
	var drag_body := PackedInt32Array()
	var drag_areas := PackedFloat64Array()
	var drag_points := PackedVector3Array()
	for item in _bodies:
		if not is_instance_valid(item):
			continue
		var body: RigidBody3D = item
		if not _drag.has(body):
			continue
		if is_ordnance(body):
			_air_ordnance.append(body)
			continue
		if not index_of.has(body):
			index_of[body] = _air_bodies.size()
			_air_bodies.append(body)
		drag_body.append(index_of[body])
		var axes: Array = _drag[body]["axes"]
		for axis in 3:
			var pair: Array = axes[axis]
			var point: Vector3 = pair[1]
			point[axis] = body.center_of_mass[axis]
			drag_areas.append(float(pair[0]))
			drag_points.append(point)
	var rids: Array[RID] = []
	var centres := PackedVector3Array()
	var masses := PackedFloat64Array()
	for body in _air_bodies:
		rids.append((body as RigidBody3D).get_rid())
		centres.append((body as RigidBody3D).center_of_mass)
		masses.append((body as RigidBody3D).mass)
	var skin_hold := deg_to_rad(Aero.SKIN_HOLD_TO)
	var constants := PackedFloat64Array([4.0, deg_to_rad(Aero.STALL_ANGLE - Aero.STALL_BLEND),
			deg_to_rad(Aero.STALL_ANGLE + Aero.STALL_BLEND), Aero.SKIN_CL_MAX, skin_hold,
			(PI / 2.0) / (PI / 2.0 - skin_hold), Aero.SEA_LEVEL_AIR, MapInfo.BASE_ELEVATION, Aero.AIR_SCALE_HEIGHT])
	_air_kernel.setup(rids, centres, masses, panel_body, arms, normals, areas, flags, constants)
	_air_kernel.set_ground_constants(PackedFloat64Array([GROUND_EFFECT_LEVEL_LOW, GROUND_EFFECT_LEVEL_HIGH,
			Aero.GROUND_EFFECT_REACH, Aero.GROUND_EFFECT_LOWEST, Aero.GROUND_EFFECT_MAX_GAIN,
			GROUND_EFFECT_ROUGH_LOW, GROUND_EFFECT_ROUGH_HIGH]))
	_air_kernel.set_drag(drag_body, drag_areas, drag_points, BODY_DRAG)
	# Which craft each body with panels is in, joined as _ground_effect joins them.
	var parent: Dictionary = {}
	for joint in _joints:
		var a: RigidBody3D = _piece_body(joint["a"])
		var b: RigidBody3D = _piece_body(joint["b"])
		if a == null or b == null or a == b:
			continue
		var root_a: RigidBody3D = _craft_root(parent, a)
		var root_b: RigidBody3D = _craft_root(parent, b)
		if root_a != root_b:
			parent[root_b] = root_a
	var craft_ids: Dictionary = {}
	_air_craft_of = PackedInt32Array()
	for i in _air_aero_count:
		var root: RigidBody3D = _craft_root(parent, _air_bodies[i])
		if not craft_ids.has(root):
			craft_ids[root] = craft_ids.size()
		_air_craft_of.append(craft_ids[root])
	_air_kernel.set_crafts(_air_craft_of, craft_ids.size())
	_air_key = _air_kernel_key()
	_map_control_air()
	_air_mass_seen = _mass_version


## The air kernel as the bodies are now: set up again when their pieces
## changed, given the new masses and centres when only those did.
func _air_ready() -> void:
	if _air_kernel == null or _air_key != _air_kernel_key():
		_set_up_air_kernel()
	elif _air_mass_seen != _mass_version:
		_air_masses()


## The bodies' masses and centres, and the drag points that sit at the
## centre, into the air kernel as _set_up_air_kernel puts them there (read
## from the bodies in C++).
func _air_masses() -> void:
	_air_mass_seen = _mass_version
	_air_kernel.refresh_masses(_air_bodies)


## Reads each of the kernel's bodies from its node (what the GDScript
## reads: a node can lag its physics body by a tick, one just made or just
## gone to sleep), with the wind at it and its ground effect (5 per body:
## on, surface height, span, aspect ratio, flatness) as _run_aero works them
## out, and runs the kernel.
func _air_kernel_tick(delta: float, apply: bool, log: bool) -> void:
	if _control_kernel != null:
		_control_kernel.pose_into(_air_kernel)   # the wings on control-surface hinges, turned
	# The kernel reads the bodies from their nodes and the wind at each
	# (Weather.native_state()), and with terrain picks the first low body of
	# each craft, asking surface_height as the GDScript did (Build 74).
	var first_low: PackedInt32Array = _air_kernel.load_nodes(_air_bodies, Weather.native_state(), self,
			terrain != null, _air_aero_count, GROUND_EFFECT_LOOK)
	# Ground effect (as _ground_effect): a craft is low when the first of its
	# awake bodies, in order, that is within GROUND_EFFECT_LOOK of the
	# surface is; the kernel works out each low craft's wings and asks for
	# the surface under five points.
	if terrain != null:
		if not first_low.is_empty():
			var points: PackedVector3Array = _air_kernel.ground_begin(first_low)
			if not points.is_empty():
				var heights := PackedFloat64Array()
				heights.resize(points.size())
				for n in points.size():
					heights[n] = surface_height(points[n])
				_air_kernel.ground_end(heights)
				if log:
					Native.cross_ground_ticks += 1
	_air_kernel.finish(delta, apply, log)


## One tick of the wings and drag the native way.
func _run_air_native(delta: float) -> void:
	_air_ready()
	var stressed := Stress.view or Stress.failure
	_air_kernel_tick(delta, true, false)
	if stressed:
		var pushed: PackedInt32Array = _air_kernel.pushed_panels()
		var forces: PackedVector3Array = _air_kernel.panel_forces()
		for n in pushed.size():
			var piece: int = _air_uids[pushed[n]]
			applied[piece] = (applied.get(piece, Vector3.ZERO) as Vector3) + forces[n]
	for i in _air_kernel.woken_bodies():
		(_air_bodies[i] as RigidBody3D).sleeping = false
	_run_ordnance_drag()


## The drag on dropped bombs and fired missiles, as _run_body_drag does it.
func _run_ordnance_drag() -> void:
	for item in _air_ordnance:
		if not is_instance_valid(item):
			continue
		var body: RigidBody3D = item
		if (body.freeze and body != held_body) or not _drag.has(body):
			continue
		var frame: Transform3D = body.global_transform
		_ordnance_drag(body, _drag[body]["axes"], frame, Aero.air_density(frame.origin.y), Weather.wind_at(frame.origin))


## Both ways in one tick (Native.cross_check): the kernel works its forces
## out without putting them on, then the GDScript runs as always, noting what
## it did; the two are compared to the last bit.
func _cross_check_air(delta: float) -> void:
	_air_ready()
	_air_kernel_tick(delta, false, true)
	var pushes: PackedVector3Array = _air_kernel.body_pushes()
	var pushed: PackedInt32Array = _air_kernel.pushed_panels()
	var forces: PackedVector3Array = _air_kernel.panel_forces()
	var drags: PackedVector3Array = _air_kernel.drag_pushes()
	var drag_bodies: PackedInt32Array = _air_kernel.drag_push_bodies()
	var woken: PackedInt32Array = _air_kernel.woken_bodies()
	_air_record = {"pushes": {}, "panels": [], "drag": [], "woken": []}
	_run_aero(delta)
	_run_body_drag()
	var record := _air_record
	_air_record = {}
	Native.cross_ticks += 1
	var tick := Engine.get_physics_frames()
	# The wings: every body's push and twist, every panel's force.
	var gd_pushes: Dictionary = record["pushes"]
	for i in _air_aero_count:
		var body: Variant = _air_bodies[i]
		var want: Array = gd_pushes.get(body, [Vector3.ZERO, Vector3.ZERO])
		if pushes[i * 2] != want[0] or pushes[i * 2 + 1] != want[1]:
			Native.note_difference("tick %d, wings, body %d: GDScript %s %s, native %s %s" % [tick, i, want[0], want[1],
					pushes[i * 2], pushes[i * 2 + 1]])
	var gd_panels: Array = record["panels"]
	if gd_panels.size() != pushed.size():
		Native.note_difference("tick %d, wings: GDScript pushed %d panels, native %d" % [tick, gd_panels.size(), pushed.size()])
	else:
		for n in pushed.size():
			var item: Array = gd_panels[n]
			if int(item[0]) != int(_air_uids[pushed[n]]) or (item[1] as Vector3) != forces[n]:
				Native.note_difference("tick %d, wings, panel %d: GDScript %s, native %s" % [tick, int(item[0]), item[1], forces[n]])
				break
	# The drag: every push in order (bombs and missiles left out: they
	# stay the GDScript way), and the bodies it woke.
	var gd_drag: Array = []
	for item in record["drag"]:
		if not _air_ordnance.has(item[0]):
			gd_drag.append(item)
	if gd_drag.size() * 2 != drags.size():
		Native.note_difference("tick %d, drag: GDScript %d pushes, native %d" % [tick, gd_drag.size(), drags.size() / 2])
	else:
		for n in gd_drag.size():
			var item: Array = gd_drag[n]
			if item[0] != _air_bodies[drag_bodies[n]] or (item[1] as Vector3) != drags[n * 2] or (item[2] as Vector3) != drags[n * 2 + 1]:
				Native.note_difference("tick %d, drag push %d: GDScript %s at %s, native %s at %s" % [tick, n, item[1], item[2],
						drags[n * 2], drags[n * 2 + 1]])
				break
	var gd_woken: Array = []
	for item in record["woken"]:
		if not _air_ordnance.has(item):
			gd_woken.append(item)
	var native_woken: Array = []
	for i in woken:
		native_woken.append(_air_bodies[i])
	if gd_woken != native_woken:
		Native.note_difference("tick %d, drag: GDScript woke %d bodies, native %d" % [tick, gd_woken.size(), native_woken.size()])


# --- The drivetrain the native way (phase C) -----------------------------------
# The turning joints (_run_turners) and the sliding ones (_run_sliders) worked
# out by the native DriveKernel: each joint compiled once into flat arrays,
# then every tick the same sums in the same order, with the joint settings,
# wakes, forces and outputs put on in the order the GDScript puts them. The
# kernel holds the joints' state (angle, speed, setpoints, what the motor was
# told) while it runs; _drive_to_dicts copies it back into the _turners and
# _sliders dictionaries for anything that reads them.

const TURNER_ROLES := {"motor": 1, "servo": 2, "clutch": 3, "brake": 4, "crank": 5, "hinge": 6}
const TURNER_PORTS := ["speed", "counterclockwise", "clockwise", "brake", "go_positive", "go_negative",
		"angle", "engage", "amount"]
const SLIDER_ROLES := {"piston": 1, "solenoid": 2, "spring": 3, "cylinder": 4}
const SLIDER_PORTS := ["extend", "length", "on"]
const TURNER_FIELDS := ["angle", "last", "spin", "rate", "setpoint", "hold", "asked", "motor_on", "grip"]
const SLIDER_FIELDS := ["asked", "rate", "setpoint", "hold", "limit"]


func _drive_kernel_key() -> Array:
	var rockets := -1
	var engines_generation := -1
	if engines != null:
		rockets = (engines.get("_rockets") as Dictionary).size()
		engines_generation = int(engines.get("_generation"))
	return [generation, _air_version, _bodies.size(), _pieces.size(), _turners.size(), _sliders.size(),
			_reload_gates.size(), rockets, engines_generation]


## Copies the kernel's joint state back into the _turners and _sliders dictionaries.
func _drive_to_dicts() -> void:
	if _drive_kernel == null or not _drive_stale:
		return
	_drive_stale = false
	var state: PackedFloat64Array = _drive_kernel.turner_state()
	for n in _drive_turners.size():
		var turner: Dictionary = _drive_turners[n]
		for f in TURNER_FIELDS.size():
			turner[TURNER_FIELDS[f]] = state[n * 9 + f]
		turner["motor_on"] = state[n * 9 + 7] != 0.0
	var sign: PackedFloat64Array = _drive_kernel.turn_sign_state()
	_turn_sign = sign[0]
	_turn_sign_known = sign[1] != 0.0
	_turn_votes = int(sign[2])
	state = _drive_kernel.slider_state()
	for n in _drive_sliders.size():
		var slider: Dictionary = _drive_sliders[n]
		for f in SLIDER_FIELDS.size():
			slider[SLIDER_FIELDS[f]] = state[n * 5 + f]
	sign = _drive_kernel.slide_sign_state()
	_slide_sign = sign[0]
	_slide_sign_known = sign[1] != 0.0
	_slide_votes = int(sign[2])


## The kernel's index for a link, adding it to the link table.
func _drive_link(links: Dictionary, port: String, table: Array) -> int:
	if not links.has(port):
		return -1
	var link: Dictionary = links[port]
	var source := int(link.get("uid", 0))
	var output := str(link.get("output", ""))
	var kind := 0
	var constant := 0.0
	if _records.has(source):
		var record: Dictionary = _records[source]
		var type: String = record["type"]
		if type == "input_block":
			kind = 1
		elif type == "mouse_click":
			kind = 2
		elif type == "gamepad_input":
			kind = 3
		elif PartLibrary.is_seat(type):
			kind = 4
		if type == "number_gate":
			var props: Dictionary = record.get("props", {})
			if str(props.get("operation", "")) == "Constant":
				kind |= 16
				constant = float(props.get("value", 0.0))
	# Plain arrays: a packed array in an Array is a copy, so append to it there would be lost.
	(table[0] as Array).append(source)
	(table[1] as Array).append(output)
	(table[2] as Array).append(kind)
	(table[3] as Array).append(constant)
	return (table[0] as Array).size() - 1


## Compiles the turning and sliding joints for the kernel, with their state as it stands.
func _set_up_drive_kernel() -> void:
	_drive_to_dicts()
	if _drive_kernel == null:
		_drive_kernel = Native.make("DriveKernel")
	var table: Array = [[], [], [], []]
	# A joint with a side gone would be dropped on this tick's pass.
	var alive: Array = []
	for item in _turners:
		if _piece_body(item["a"]) != null and _piece_body(item["b"]) != null:
			alive.append(item)
	_turners = alive
	_drive_turners = alive.duplicate()
	var uids := PackedInt64Array()
	var roles := PackedInt32Array()
	var joints: Array = []
	var a_bodies: Array = []
	var b_bodies: Array = []
	var vectors := PackedVector3Array()
	var params := PackedFloat64Array()
	var link_index := PackedInt32Array()
	var state := PackedFloat64Array()
	for item in alive:
		var turner: Dictionary = item
		var role: String = turner["role"]
		var props: Dictionary = turner["props"]
		var links: Dictionary = turner["links"]
		uids.append(int(turner["uid"]))
		roles.append(int(TURNER_ROLES.get(role, 0)))
		joints.append(turner["joint"])
		a_bodies.append(_piece_body(turner["a"]))
		b_bodies.append(_piece_body(turner["b"]))
		vectors.append(turner["axis"])
		vectors.append(turner["from"])
		vectors.append(turner["to"])
		var p: Array = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
		if role == "motor":
			p[0] = float(props.get("max_speed", 600.0))
			p[1] = float(props.get("acceleration", 600.0))
			p[2] = float(props.get("max_torque", 100.0))
			p[3] = 1.0 if str(props.get("when_idle", "Hold still")) == "Spin freely" else 0.0
			p[4] = 1.0 if str(props.get("speed_input", "Target speed")) == "Torque (a throttle)" else 0.0
		elif role == "servo":
			p[0] = deg_to_rad(float(props.get("default_angle", 0.0)))
			p[1] = deg_to_rad(float(props.get("positive_angle", 90.0)))
			p[2] = deg_to_rad(float(props.get("negative_angle", -90.0)))
			p[3] = 1.0 if str(props.get("when_idle", "Return to default angle")) == "Hold position" else 0.0
			p[4] = deg_to_rad(float(props.get("speed", 90.0)))
			p[5] = deg_to_rad(float(props.get("easing", 360.0)))
			p[6] = float(props.get("max_torque", 100.0))
		elif role == "clutch":
			p[0] = 1.0 if bool(props.get("engaged", true)) else 0.0
			p[1] = float(props.get("max_torque", 200.0))
		elif role == "brake":
			p[0] = float(props.get("max_torque", 200.0))
		elif role == "crank":
			var throw: float = maxf(float(props.get("throw_radius", 0.35)), 0.0)
			p[0] = throw
			p[1] = maxf(float(props.get("rod_length", 1.5)), throw)
		for value in p:
			params.append(value)
		for port in TURNER_PORTS:
			link_index.append(_drive_link(links, port, table))
		for f in TURNER_FIELDS.size():
			state.append(float(turner[TURNER_FIELDS[f]]) if f != 7 else (1.0 if bool(turner["motor_on"]) else 0.0))
	_drive_kernel.set_turners(uids, roles, joints, a_bodies, b_bodies, vectors, params, link_index, state)
	_drive_kernel.set_turn_sign(_turn_sign, _turn_sign_known, _turn_votes)

	alive = []
	for item in _sliders:
		if _piece_body(item["a"]) != null and _piece_body(item["b"]) != null:
			alive.append(item)
	_sliders = alive
	_drive_sliders = alive.duplicate()
	uids = PackedInt64Array()
	roles = PackedInt32Array()
	joints = []
	a_bodies = []
	b_bodies = []
	var coils: Array = []
	vectors = PackedVector3Array()
	var places: Array = []
	params = PackedFloat64Array()
	link_index = PackedInt32Array()
	state = PackedFloat64Array()
	for item in alive:
		var slider: Dictionary = item
		var props: Dictionary = slider["props"]
		var links: Dictionary = slider["links"]
		uids.append(int(slider["uid"]))
		roles.append(int(SLIDER_ROLES.get(str(slider["role"]), 0)))
		joints.append(slider["joint"])
		a_bodies.append(_piece_body(slider["a"]))
		b_bodies.append(_piece_body(slider["b"]))
		var coil: Variant = slider["coils"]
		coils.append(coil if coil != null and is_instance_valid(coil) else null)
		vectors.append(slider["axis"])
		vectors.append(slider["anchor_a"])
		vectors.append(slider["anchor_b"])
		vectors.append(slider["coils_size"])
		places.append(slider["coils_place"])
		params.append(float(slider["start"]))
		params.append(float(slider["longest"]))
		params.append(float(slider["built"]))
		params.append(float(slider["area"]))
		params.append(float(props.get("speed", 0.5)))
		params.append(float(props.get("easing", 2.0)))
		params.append(float(props.get("target_length", 1.0)) * Units.CELL)
		params.append(1.0 if str(props.get("when_idle", "Hold position")) == "Hold position" else 0.0)
		params.append(float(props.get("stiffness", 1000.0)))
		params.append(float(props.get("damping", 10.0)))
		params.append(float(props.get("rest_length", 1.0)) * Units.CELL)
		params.append(1.0 if bool(slider.get("sensing", false)) else 0.0)
		params.append(1.0 if bool(slider["hydraulic"]) else 0.0)
		for port in SLIDER_PORTS:
			link_index.append(_drive_link(links, port, table))
		for f in SLIDER_FIELDS:
			state.append(float(slider[f]))
	_drive_kernel.set_sliders(uids, roles, joints, a_bodies, b_bodies, coils, vectors, places, params, link_index, state)
	_drive_kernel.set_slide_sign(_slide_sign, _slide_sign_known, _slide_votes)

	# Reload gates and solid rockets: their own dictionaries, their body and Release or Ignite link.
	uids = PackedInt64Array()
	var dicts: Array = []
	var bodies: Array = []
	link_index = PackedInt32Array()
	for key in _reload_gates:
		var uid: int = key
		uids.append(uid)
		dicts.append(_reload_gates[uid])
		bodies.append(_piece_body(uid * PIECES))
		link_index.append(_drive_link((_records[uid] as Dictionary).get("links", {}), "release", table))
	_drive_kernel.set_gates(uids, dicts, bodies, link_index)
	uids = PackedInt64Array()
	dicts = []
	link_index = PackedInt32Array()
	if engines != null:
		var rockets: Dictionary = engines.get("_rockets")
		for key in rockets:
			var uid: int = key
			uids.append(uid)
			dicts.append(rockets[uid])
			var record: Dictionary = _records.get(uid, {})
			link_index.append(_drive_link(record.get("links", {}), "ignite", table))
	_drive_kernel.set_rockets(uids, dicts, link_index)

	_drive_kernel.set_tables(_records, _dead, _inputs, _mice, _pads, _outputs)
	_drive_kernel.set_links(PackedInt64Array(table[0]), PackedStringArray(table[1]), PackedInt32Array(table[2]),
			PackedFloat64Array(table[3]))
	_drive_kernel.set_engines(engines, Units.CELL)
	_drive_key = _drive_kernel_key()


## Puts the kernel down (the switch went off): its state back into the dictionaries.
func _drop_drive_kernel() -> void:
	_drive_to_dicts()
	_drive_kernel = null
	_drive_key = []
	_drive_turners = []
	_drive_sliders = []


func _drive_ready() -> void:
	if _drive_kernel == null or _drive_key != _drive_kernel_key():
		_set_up_drive_kernel()


## The turning joints the native way.
func _run_turners_native(delta: float) -> void:
	_drive_ready()
	var dropped: int = _drive_kernel.run_turners(delta, Engine.physics_ticks_per_second, occupied_seat, true, false)
	_drive_stale = true
	if dropped > 0:
		_drive_key = []   # built again next tick, without the joints that lost a side


## The sliding joints the native way.
func _run_sliders_native(delta: float) -> void:
	_drive_ready()
	var dropped: int = _drive_kernel.run_sliders(delta, Engine.physics_ticks_per_second, occupied_seat, true, false)
	_drive_stale = true
	if dropped > 0:
		_drive_key = []


## Both ways in one tick: the kernel works the joints out without putting
## anything on, the GDScript runs as always noting every joint setting, wake
## and force, and the two are compared to the last bit: those, the outputs
## and every joint's state.
func _cross_check_turners(delta: float) -> void:
	_drive_to_dicts()
	_drive_ready()
	var dropped: int = _drive_kernel.run_turners(delta, Engine.physics_ticks_per_second, occupied_seat, false, true)
	var acts: Array = _drive_kernel.actions()
	var outs: Dictionary = _drive_kernel.pass_outputs()
	_drive_record = [null]
	_run_turners(delta)
	var record := _drive_record.slice(1)
	_drive_record = []
	Native.cross_drive_ticks += 1
	if dropped > 0:
		_drive_key = []
		return
	var differences := Native.cross_differences
	_compare_drive("turning joints", record, acts, outs)
	var state: PackedFloat64Array = _drive_kernel.turner_state()
	var tick := Engine.get_physics_frames()
	for n in _drive_turners.size():
		var turner: Dictionary = _drive_turners[n]
		for f in TURNER_FIELDS.size():
			var want: float = (1.0 if turner["motor_on"] else 0.0) if f == 7 else float(turner[TURNER_FIELDS[f]])
			if want != state[n * 9 + f]:
				Native.note_difference("tick %d, turning joint %d %s: GDScript %s, native %s" % [tick, int(turner["uid"]),
						TURNER_FIELDS[f], want, state[n * 9 + f]])
	var sign: PackedFloat64Array = _drive_kernel.turn_sign_state()
	if sign[0] != _turn_sign or (sign[1] != 0.0) != _turn_sign_known or int(sign[2]) != _turn_votes:
		Native.note_difference("tick %d, turning joints: motor sign GDScript %s, native %s" % [tick,
				[_turn_sign, _turn_sign_known, _turn_votes], sign])
	if Native.cross_differences != differences:
		_drive_key = []   # start again from the GDScript's state


func _cross_check_sliders(delta: float) -> void:
	_drive_ready()
	var dropped: int = _drive_kernel.run_sliders(delta, Engine.physics_ticks_per_second, occupied_seat, false, true)
	var acts: Array = _drive_kernel.actions()
	var outs: Dictionary = _drive_kernel.pass_outputs()
	_drive_record = [null]
	_run_sliders(delta)
	var record := _drive_record.slice(1)
	_drive_record = []
	if dropped > 0:
		_drive_key = []
		return
	var differences := Native.cross_differences
	_compare_drive("sliding joints", record, acts, outs)
	var state: PackedFloat64Array = _drive_kernel.slider_state()
	var tick := Engine.get_physics_frames()
	for n in _drive_sliders.size():
		var slider: Dictionary = _drive_sliders[n]
		for f in SLIDER_FIELDS.size():
			if float(slider[SLIDER_FIELDS[f]]) != state[n * 5 + f]:
				Native.note_difference("tick %d, sliding joint %d %s: GDScript %s, native %s" % [tick, int(slider["uid"]),
						SLIDER_FIELDS[f], slider[SLIDER_FIELDS[f]], state[n * 5 + f]])
	var sign: PackedFloat64Array = _drive_kernel.slide_sign_state()
	if sign[0] != _slide_sign or (sign[1] != 0.0) != _slide_sign_known or int(sign[2]) != _slide_votes:
		Native.note_difference("tick %d, sliding joints: motor sign GDScript %s, native %s" % [tick,
				[_slide_sign, _slide_sign_known, _slide_votes], sign])
	if Native.cross_differences != differences:
		_drive_key = []


## The GDScript's joint settings, wakes and forces against the kernel's, in
## order, and the outputs each put out.
func _compare_drive(what: String, record: Array, acts: Array, outs: Dictionary) -> void:
	var tick := Engine.get_physics_frames()
	if record.size() != acts.size():
		Native.note_difference("tick %d, %s: GDScript %d settings, wakes and forces, native %d" % [tick, what,
				record.size(), acts.size()])
	else:
		for n in acts.size():
			if record[n] != acts[n]:
				Native.note_difference("tick %d, %s, step %d: GDScript %s, native %s" % [tick, what, n, record[n], acts[n]])
				break
	for uid in outs:
		if not _outputs.has(uid) or _outputs[uid] != outs[uid]:
			Native.note_difference("tick %d, %s, part %d outputs: GDScript %s, native %s" % [tick, what, uid,
					_outputs.get(uid), outs[uid]])


## Reload gates both ways: the kernel sorts them (holding, skipped, for the
## GDScript), the GDScript runs them all, and each one the kernel would have
## done itself must have come out as it says: Waiting off, Loaded 1 and its
## reload count.
func _cross_check_gates(delta: float) -> void:
	var sorted: PackedInt32Array = _drive_kernel.run_gates(delta, occupied_seat, self, _change_count, false)
	var native_outs: Dictionary = _drive_kernel.pass_outputs()
	var uids: Array = _reload_gates.keys()
	_run_gates(delta)
	var tick := Engine.get_physics_frames()
	if sorted.size() != uids.size():
		Native.note_difference("tick %d, reload gates: %d in the kernel, %d in the GDScript" % [tick, sorted.size(), uids.size()])
		_drive_key = []
		return
	for n in uids.size():
		if sorted[n] != 1:
			continue
		var uid: int = uids[n]
		var gate: Dictionary = _reload_gates[uid]
		Native.cross_held += 1
		if bool(gate["waiting"]) or _outputs.get(uid) != native_outs.get(uid):
			Native.note_difference("tick %d, reload gate %d: the kernel would hold it, the GDScript gave %s, waiting %s" % [
					tick, uid, _outputs.get(uid), gate["waiting"]])



# --- Control-surface hinges (Build 80) -----------------------------------------
# A servo, door hinge servo or sweep actuator with "Control surface (no
# joint)" on is one piece: it welds on both sides, so what is on its top is
# part of the body its base is on, and the physics engine has no joint and no
# body for it. It works its angle out as a servo works out its setpoint
# (_ease_toward, the same settings and inputs) and is always exactly there.
# Whatever was welded to its top as a servo (found at spawn, with the hinge
# split into its two halves for the search) turns with it in looks, and the
# aero panels among it make their lift and drag at the turned angle: their
# centres and faces turn about the hinge's pin. Collision stays as built.

const CONTROL_TYPES := ["servo", "door_hinge_servo", "sweep_actuator"]


## True for a servo-like part set to be a control-surface hinge.
static func is_control_surface(record: Dictionary) -> bool:
	if not CONTROL_TYPES.has(str(record["type"])):
		return false
	var props: Dictionary = record.get("props", {})
	return bool(props.get("control_surface", false))


## The box one of a control-surface hinge's halves fills (as a servo's piece
## would), in the grid's space.
static func _control_half_box(index: int, record: Dictionary) -> AABB:
	var spec: Array = (MACHINES[str(record["type"])]["pieces"] as Array)[index]
	var rot: Basis = record["rot"]
	var size_m: Vector3 = Units.to_metres(record["size"] as Vector3i)
	var half: Vector3 = (spec[2] as Vector3) * size_m * 0.5
	var reach: Vector3 = (rot.x * half.x).abs() + (rot.y * half.y).abs() + (rot.z * half.z).abs()
	var centre: Vector3 = Vector3(record["pos"] as Vector3i) * Units.UNIT + rot * ((spec[1] as Vector3) * size_m)
	return AABB(centre - reach, reach * 2.0)


## Finds each control-surface hinge and what it carries: the weld group its
## top would be in as a servo. A hinge whose top's group reaches back to its
## base is locked and turns nothing (as a servo welded across would be).
func _find_controls(all_pieces: Array) -> void:
	_controls = []
	_control_kernel = null
	_control_key = []
	_control_moved.clear()
	var hinges: Array = []
	for uid in _records:
		var record: Dictionary = _records[uid]
		if is_control_surface(record) and _pieces.has(int(uid) * PIECES):
			hinges.append(int(uid))
	if hinges.is_empty():
		return
	hinges.sort()
	var is_hinge: Dictionary = {}
	for uid in hinges:
		is_hinge[uid] = true
	var boxes: Dictionary = {}
	var pieces: Array = []
	for item in all_pieces:
		var piece: int = item
		if is_hinge.has(_uid_of(piece)):
			continue
		pieces.append(piece)
		boxes[piece] = _boxes[piece]
	for uid in hinges:
		for index in 2:
			var half: int = int(uid) * PIECES + index
			boxes[half] = _control_half_box(index, _records[uid])
			pieces.append(half)
	_shaped = _own_shaped
	var group_of: Dictionary = {}
	for group in weld_groups(pieces, boxes):
		var members: Dictionary = {}
		for piece in group:
			members[piece] = true
		for piece in group:
			group_of[piece] = members
	var panel_of: Dictionary = {}
	for panel in _panels:
		panel_of[panel[0]] = panel
	for uid in hinges:
		var record: Dictionary = _records[uid]
		var piece: int = int(uid) * PIECES
		var top: Dictionary = group_of[piece + 1]
		var entry: Dictionary = _pieces[piece]
		var body: RigidBody3D = entry["body"]
		var machine: Dictionary = MACHINES[str(record["type"])]
		var spec: Array = (machine["joints"] as Array)[0]
		var rot: Basis = record["rot"]
		var size_m: Vector3 = Units.to_metres(record["size"] as Vector3i)
		var place: Transform3D = entry["place"]
		var control := {
			"uid": uid, "piece": piece, "props": record.get("props", {}), "links": record.get("links", {}),
			"axis": rot[int(spec[3])], "pivot": place.origin + rot * ((spec[4] as Vector3) * size_m),
			"setpoint": 0.0, "rate": 0.0, "hold": 0.0, "posed": 0.0, "drawn": 0.0,
			"looks": [], "panels": [], "carried": [],
		}
		var looks: Array = control["looks"]
		if entry.has("top"):
			looks.append([entry["top"], (entry["top"] as Node3D).transform, piece])
		if not top.has(piece):
			var carried: Array = []
			for item in top:
				var other: int = item
				if is_hinge.has(_uid_of(other)) or not _pieces.has(other):
					continue
				var other_entry: Dictionary = _pieces[other]
				if other_entry["body"] != body:
					continue
				carried.append(other)
			carried.sort()
			control["carried"] = carried
			for other in carried:
				var other_entry: Dictionary = _pieces[other]
				var shown: Variant = other_entry["mesh"]
				if shown != null:
					looks.append([shown, (shown as Node3D).transform, other])
				for extra in other_entry["extras"]:
					if extra is GeometryInstance3D:
						looks.append([extra, (extra as Node3D).transform, other])
				_unmerged[other] = true
				if panel_of.has(other):
					var panel: Array = panel_of[other]
					(control["panels"] as Array).append([panel, panel[1], panel[2], other])
		_controls.append(control)
	_control_seen = _change_count


## One tick of every control-surface hinge, the GDScript way: the setpoint
## as a servo's (_run_turners), its angle output, and the carried panels'
## poses. Returns nothing; the panels' arrays in _panels are turned in place.
func _run_controls(delta: float) -> void:
	for item in _controls:
		var control: Dictionary = item
		if not _pieces.has(control["piece"]):
			continue   # destroyed
		var props: Dictionary = control["props"]
		var links: Dictionary = control["links"]
		var go_positive: bool = _input_value(links, "go_positive", 0.0) != 0.0
		var go_negative: bool = _input_value(links, "go_negative", 0.0) != 0.0
		var target: float = deg_to_rad(float(props.get("default_angle", 0.0)))
		var commanded := true
		if go_positive and not go_negative:
			target = deg_to_rad(float(props.get("positive_angle", 90.0)))
		elif go_negative and not go_positive:
			target = deg_to_rad(float(props.get("negative_angle", -90.0)))
		elif links.has("angle"):
			target = deg_to_rad(_input_value(links, "angle", 0.0))
		else:
			commanded = false
			if str(props.get("when_idle", "Return to default angle")) == "Hold position":
				target = control["hold"]
		var eased: Vector2 = _ease_toward(float(control["setpoint"]), float(control["rate"]), target,
				deg_to_rad(float(props.get("speed", 90.0))), deg_to_rad(float(props.get("easing", 360.0))), delta)
		control["setpoint"] = eased.x
		control["rate"] = eased.y
		if commanded:
			control["hold"] = eased.x
		var angle: float = eased.x
		_outputs[control["uid"]] = {"angle": rad_to_deg(angle)}
		if angle != float(control["posed"]):
			control["posed"] = angle
			_pose_control_panels(control)


## Turns a hinge's carried panels to its posed angle: each panel's centre
## and face turned about the pin. A panel no longer in the hinge's body
## (broken off) goes back to how it was built.
func _pose_control_panels(control: Dictionary) -> void:
	var hinge: Variant = _pieces.get(control["piece"])
	var body: Variant = null if hinge == null else (hinge as Dictionary)["body"]
	var turn := Basis(control["axis"] as Vector3, float(control["posed"]))
	var pivot: Vector3 = control["pivot"]
	for item in control["panels"]:
		var held: Array = item
		var panel: Array = held[0]
		var entry: Variant = _pieces.get(held[3])
		if entry == null:
			continue
		if (entry as Dictionary)["body"] == body:
			panel[1] = pivot + turn * ((held[1] as Vector3) - pivot)
			panel[2] = turn * (held[2] as Vector3)
		else:
			panel[1] = held[1]
			panel[2] = held[2]
		_control_moved[held[3]] = true


## Once a frame: the looks of what each hinge carries, turned to its angle.
func _draw_controls() -> void:
	var angles := PackedFloat64Array()
	if _control_kernel != null:
		angles = _control_kernel.angles()
	for index in _controls.size():
		var control: Dictionary = _controls[index]
		var angle: float = control["posed"]
		if index < angles.size():
			angle = angles[index]
		if angle == float(control["drawn"]):
			continue
		control["drawn"] = angle
		var hinge: Variant = _pieces.get(control["piece"])
		var body: Variant = null if hinge == null else (hinge as Dictionary)["body"]
		var turn := Basis(control["axis"] as Vector3, angle)
		var pivot: Vector3 = control["pivot"]
		var moved := Transform3D(turn, pivot - turn * pivot)
		for look in control["looks"]:
			if not is_instance_valid(look[0]):
				continue
			var node := look[0] as Node3D
			var entry: Variant = _pieces.get(look[2])
			var same: bool = entry != null and (entry as Dictionary)["body"] == body
			node.transform = (moved * (look[1] as Transform3D)) if same else (look[1] as Transform3D)


## The angle a hinge is posed at, in radians.
func _control_angle(control: Dictionary) -> float:
	if _control_kernel != null:
		var angles: PackedFloat64Array = _control_kernel.angles()
		var index: int = _controls.find(control)
		if index >= 0 and index < angles.size():
			return angles[index]
	return control["posed"]


## What each control-surface hinge is doing: uid -> angle in degrees, for
## the inspector and tests.
func control_angles() -> Dictionary:
	var out: Dictionary = {}
	for control in _controls:
		out[control["uid"]] = rad_to_deg(_control_angle(control))
	return out


## The pieces that load nothing in their body (the load tree, Build 85):
## each hinge's carried surfaces (piece -> the hinge's uid), each converted
## gear leg part (-1) and each wheel block (-2). In the jointed build they
## were on bodies of their own, whose loads came in through a joint, which
## the load tree never counted; as parts of the body they still break off
## when shot, crushed or, a wheel block, knocked hard.
func control_carriers() -> Dictionary:
	var out: Dictionary = {}
	for control in _controls:
		for piece in control["carried"]:
			out[piece] = int(control["uid"])
	for leg in _gear_legs:   # a converted gear leg: its joint carried its load, as the hinge's pin does
		for piece in leg["pieces"]:
			out[piece] = -1
	for wheel in _wheels:   # a wheel block stands for a jointed unit too: it breaks off by its knock, not by load
		out[wheel["piece"]] = -2
	return out


## The carried parts of a control-surface hinge, by uid (tests, inspector).
func control_carried(uid: int) -> Array:
	for control in _controls:
		if int(control["uid"]) == uid:
			var out: Array = []
			for piece in control["carried"]:
				out.append(_uid_of(piece))
			return out
	return []


## Runs the hinges whichever way is switched on: the native ControlKernel,
## both ways compared (Native.cross_check), or the GDScript.
func _run_controls_any(delta: float) -> void:
	if _control_seen != _change_count:
		if _control_kernel != null:
			_control_to_dicts()
			_control_kernel = null
		_refresh_controls()
	if not Native.active():
		if _control_kernel != null:
			_drop_control_kernel()
		_run_controls(delta)
		return
	if _control_kernel == null or _control_key != _control_kernel_key():
		_set_up_control_kernel()
	if gate_outputs_stale and gate_flush.is_valid():
		gate_flush.call()
	if not Native.cross_check:
		_control_kernel.run(self, delta)
		return
	# Both ways: the kernel first, then the GDScript, which has the last word.
	_control_kernel.run(self, delta)
	_run_controls(delta)
	Native.cross_controls += 1
	var state: PackedFloat64Array = _control_kernel.state()
	var poses: PackedVector3Array = _control_kernel.poses()
	var mine := PackedFloat64Array()
	var at := 0
	var differ := ""
	for index in _controls.size():
		var control: Dictionary = _controls[index]
		mine.append_array([float(control["setpoint"]), float(control["rate"]), float(control["hold"]), float(control["posed"])])
		for n in 4:
			if differ == "" and state[index * 4 + n] != mine[index * 4 + n]:
				differ = "control hinge %d field %d: native %s, GDScript %s" % [control["uid"], n, state[index * 4 + n], mine[index * 4 + n]]
		for item in control["panels"]:
			var panel: Array = (item as Array)[0]
			if differ == "" and _pieces.has((item as Array)[3]) and (poses[at * 2] != panel[1] or poses[at * 2 + 1] != panel[2]):
				differ = "control hinge %d panel %d: native %s %s, GDScript %s %s" % [control["uid"], (item as Array)[3],
						poses[at * 2], poses[at * 2 + 1], panel[1], panel[2]]
			at += 1
	if differ != "":
		Native.note_difference(differ)
		_control_kernel.set_state(mine)


func _control_kernel_key() -> Array:
	return [generation, _control_seen, _controls.size()]


## After parts break off: a hinge that is gone leaves what it carried as
## built and is dropped; the rest pose their wings again (a wing that broke
## away from its hinge's body goes back to as built).
func _refresh_controls() -> void:
	_control_seen = _change_count
	var kept: Array = []
	for item in _controls:
		var control: Dictionary = item
		if _pieces.has(control["piece"]):
			_pose_control_panels(control)
			control["drawn"] = INF
			kept.append(control)
			continue
		for held in control["panels"]:
			var panel: Array = (held as Array)[0]
			panel[1] = (held as Array)[1]
			panel[2] = (held as Array)[2]
		for look in control["looks"]:
			if is_instance_valid(look[0]):
				(look[0] as Node3D).transform = look[1]
	_controls = kept


## Sets the native hinges up from _controls (after a part broke off, again,
## carrying on from where the kernel was).
func _set_up_control_kernel() -> void:
	if _control_kernel != null:
		_control_to_dicts()
	_control_kernel = Native.make("ControlKernel")
	var same := PackedInt32Array()
	for item in _controls:
		var control: Dictionary = item
		var hinge: Variant = _pieces.get(control["piece"])
		var body: Variant = null if hinge == null else (hinge as Dictionary)["body"]
		for held in control["panels"]:
			var entry: Variant = _pieces.get((held as Array)[3])
			same.append(1 if entry != null and (entry as Dictionary)["body"] == body else 0)
	_control_kernel.setup(_controls, same)
	_control_key = _control_kernel_key()
	_map_control_air()


## Tells the native hinges where each of their panels is in the native
## wings (after either is set up).
func _map_control_air() -> void:
	if _control_kernel == null:
		return
	var index_of: Dictionary = {}
	if _air_kernel != null:
		for n in _air_uids.size():
			index_of[_air_uids[n]] = n
	var air := PackedInt32Array()
	for piece in _control_kernel.panel_pieces():
		air.append(index_of.get(piece, -1))
	_control_kernel.map_air(air)


## Puts the native hinges' state back in _controls and their panels' poses
## back in _panels, for the GDScript to carry on from.
func _control_to_dicts() -> void:
	var state: PackedFloat64Array = _control_kernel.state()
	var poses: PackedVector3Array = _control_kernel.poses()
	var at := 0
	for index in _controls.size():
		var control: Dictionary = _controls[index]
		control["setpoint"] = state[index * 4]
		control["rate"] = state[index * 4 + 1]
		control["hold"] = state[index * 4 + 2]
		control["posed"] = state[index * 4 + 3]
		for item in control["panels"]:
			var panel: Array = (item as Array)[0]
			panel[1] = poses[at * 2]
			panel[2] = poses[at * 2 + 1]
			at += 1


func _drop_control_kernel() -> void:
	_control_to_dicts()
	_control_kernel = null
	_control_key = []


# --- Wheel blocks (Build 81) ----------------------------------------------------
# A wheel block is a wheel with its suspension, hub motor, brake and steering
# in one part. The part is the mount, welded to the chassis like any part;
# the wheel has no body and no joint. Every tick each wheel looks down its
# suspension (the part's own -Y) for the ground, works its spring and damper
# out as a spring does (_run_spring), and its tyre's grip, its motor and its
# brake together for each body: the tyre slides until the ground's push on it
# stops the slide, no harder than its load times the friction (the tyre's and
# the ground's, as the physics engine takes them: the lower of the two body
# frictions), solved a few rounds over the body's wheels as the engine's
# contact solver would. Everything goes on the chassis where the tyre
# touches; the wheel's spin is the wheel's own. A wheel block that breaks
# leaves a loose wheel.

const WHEEL_ROUNDS := 8             # rounds of the tyre solver a tick
const WHEEL_SLIDE := 1.0           # m/s: a tyre sliding faster pushes back along its slide (Build 85)
const WHEEL_STOP := 10.0            # the bump stop is this many times the spring's stiffness
const STOP_RECOVER := 20.0          # per second: how fast it takes back what the wheel went past it
const STOP_SPEED := 0.5             # m/s, at most

var _wheels: Array = []             # see _find_wheels
var _gear_legs: Array = []          # see _find_gear_legs
var _wheel_kernel: Object = null    # the native WheelKernel, or null
var _wheel_key: Array = []          # what it was set up for
var _wheel_logging := false         # with the cross-check: note every push the GDScript puts on
var _wheel_record: Array = []
var _loose_wheels: Array = []       # wheels that broke off: RigidBody3D
var _wheel_query: PhysicsRayQueryParameters3D = null
var _wheel_exclude_key := -1        # _change_count the query's excluded bodies were set for


## Notes every wheel block: where it is in its body, its settings, its state.
func _find_wheels() -> void:
	_wheels = []
	for uid in _records:
		var record: Dictionary = _records[uid]
		if str(record["type"]) != "wheel_block":
			continue
		var piece: int = int(uid) * PIECES
		if not _pieces.has(piece):
			continue
		var entry: Dictionary = _pieces[piece]
		var props: Dictionary = record.get("props", {})
		var rot: Basis = record["rot"]
		var place: Transform3D = entry["place"]
		var radius: float = float(props.get("diameter", 2.6)) * Units.CELL * 0.5
		var tyre: String = str(props.get("tyre_material", "rubber"))
		if not MaterialLibrary.MATERIALS.has(tyre):
			tyre = "rubber"
		var grip: float = float(props.get("tyre_grip", 0.0))
		if grip <= 0.0:
			grip = float(MaterialLibrary.info(tyre)["friction"])
		_wheels.append({
			"uid": int(uid), "piece": piece, "props": props, "links": record.get("links", {}),
			# The steering turns the wheel about the part's own +Y through its middle,
			# or through Steering pivot X/Z (as a twin-wheel leg's strut).
			"mount": place.origin + rot * (Vector3(float(props.get("pivot_x", 0.0)), 0.0,
					float(props.get("pivot_z", 0.0))) * Units.CELL), "axle": rot.x, "up": rot.y,
			"rest": place.origin + rot * BuildGrid.wheel_offset(record),   # the wheel's centre as built, in the body
			"radius": radius, "width": float(props.get("width", 1.2)) * Units.CELL,
			# The wheel turns as a solid disc of its own mass (0.6 of the part's if not set).
			"spin_inertia": maxf(0.5 * _wheel_own_mass(props) * radius * radius, 0.0001),
			"tyre_friction": sqrt(grip * Units.WORLD_FRICTION),
			"built": float(props.get("spring_length", 1.0)) * Units.CELL,
			"rest_length": float(props.get("rest_length", 1.0)) * Units.CELL,
			"up_travel": float(props.get("travel_up", 1.0)) * Units.CELL,
			"down_travel": float(props.get("travel_down", 1.0)) * Units.CELL,
			"retract_up": float(props.get("retract_up", 0.0)) * Units.CELL,
			# Where its mass goes when it is up (Build 85): Folded mass X/Y/Z, or
			# straight up with the wheel.
			"fold": rot * (_wheel_fold(props) * Units.CELL),
			"retract_rate": float(props.get("retract_speed", 4.0)) * Units.CELL,
			"look": entry.get("wheel", null), "tyre": tyre, "rot": rot,
			"reverse": bool(props.get("steer_reverse", false)), "inverted": bool(props.get("retract_inverted", false)),
			# state
			"spin": 0.0, "turned": 0.0, "rate": 0.0,
			"setpoint": 0.0, "steer_rate": 0.0, "hold": 0.0,
			"travel": 0.0, "load": 0.0, "slip": 0.0, "grounded": false, "retracted": 0.0, "latched": false,
			"centre": Vector3.ZERO, "velocity": Vector3.ZERO, "basis": Basis.IDENTITY,
		})


## The wheel's own mass, of the part's: what spins, and what comes off.
static func _wheel_own_mass(props: Dictionary) -> float:
	var own := float(props.get("wheel_mass", 0.0))
	return own if own > 0.0 else 0.6 * float(props.get("mass", 40.0))


## Whether a wheel block is pulling its wheel up: Retract held on (or off,
## inverted); or, with Raise and Lower linked instead, the last one that was
## on, as a servo holds where its Go to positive or negative target left it.
func _wheel_retracting(wheel: Dictionary) -> bool:
	var links: Dictionary = wheel["links"]
	if links.has("retract") or not (links.has("raise") or links.has("lower")):
		return (_input_value(links, "retract", 0.0) != 0.0) != bool(wheel["inverted"])
	if _input_value(links, "raise", 0.0) != 0.0:
		wheel["latched"] = true
	elif _input_value(links, "lower", 0.0) != 0.0:
		wheel["latched"] = false
	return wheel["latched"]


## A wheel block's steering setpoint, as a servo's (_run_turners).
func _steer_wheel(wheel: Dictionary, delta: float) -> float:
	var props: Dictionary = wheel["props"]
	if not bool(props.get("steers", false)):
		return 0.0
	var links: Dictionary = wheel["links"]
	var go_positive: bool = _input_value(links, "go_positive", 0.0) != 0.0
	var go_negative: bool = _input_value(links, "go_negative", 0.0) != 0.0
	var target: float = deg_to_rad(float(props.get("default_angle", 0.0)))
	var commanded := true
	if go_positive and not go_negative:
		target = deg_to_rad(float(props.get("positive_angle", 30.0)))
	elif go_negative and not go_positive:
		target = deg_to_rad(float(props.get("negative_angle", -30.0)))
	elif links.has("angle"):
		target = deg_to_rad(_input_value(links, "angle", 0.0))
	else:
		commanded = false
		if str(props.get("steer_idle", "Return to default angle")) == "Hold position":
			target = wheel["hold"]
	var eased: Vector2 = _ease_toward(float(wheel["setpoint"]), float(wheel["steer_rate"]), target,
			deg_to_rad(float(props.get("speed", 240.0))), deg_to_rad(float(props.get("easing", 3000.0))), delta)
	wheel["setpoint"] = eased.x
	wheel["steer_rate"] = eased.y
	if commanded:
		wheel["hold"] = eased.x
	return eased.x


## What the hub motor and brake ask of the wheel's spin this tick, as a
## motor does it (_run_turners): [on, the spin to hold in rad/s, the most
## torque to do it with]. A wheel with no motor turns against its hub
## friction alone.
func _wheel_drive(wheel: Dictionary, delta: float) -> Array:
	var props: Dictionary = wheel["props"]
	var links: Dictionary = wheel["links"]
	var max_torque: float = float(props.get("max_torque", 0.0))
	var spin: float = wheel["spin"]
	if max_torque <= 0.0:
		var friction: float = float(props.get("hub_friction", 0.0))
		return [friction > 0.0, 0.0, friction]
	var top_spin: float = float(props.get("max_speed", 600.0)) * TAU / 60.0
	var ramp: float = float(props.get("acceleration", 600.0)) * TAU / 60.0
	var command: float = clampf(_input_value(links, "speed", 0.0), -1.0, 1.0)
	if _input_value(links, "counterclockwise", 0.0) != 0.0:
		command += 1.0
	if _input_value(links, "clockwise", 0.0) != 0.0:
		command -= 1.0
	command = clampf(command, -1.0, 1.0)
	var braking: float = clampf(_input_value(links, "brake", 0.0), 0.0, 1.0)
	if braking > 0.0:
		wheel["rate"] = 0.0
		return [true, 0.0, max_torque * braking]
	if command == 0.0 and str(props.get("when_idle", "Spin freely")) == "Spin freely":
		wheel["rate"] = spin
		var friction: float = float(props.get("hub_friction", 0.0))
		return [friction > 0.0, 0.0, friction]
	if str(props.get("speed_input", "Target speed")) == "Torque (a throttle)":
		wheel["rate"] = spin
		return [true, signf(command) * top_spin, max_torque * absf(command)]
	var rate: float = move_toward(float(wheel["rate"]), command * top_spin, ramp * delta)
	wheel["rate"] = rate
	return [true, rate, max_torque]


## One tick of every wheel block, the GDScript way.
func _run_wheels(delta: float) -> void:
	var space := get_world_3d().direct_space_state
	if _wheel_query == null:
		_wheel_query = PhysicsRayQueryParameters3D.new()
	if _wheel_exclude_key != _change_count:
		var rids: Array[RID] = []
		for item in _bodies:
			if is_instance_valid(item):
				rids.append((item as RigidBody3D).get_rid())
		_wheel_query.exclude = rids
		_wheel_exclude_key = _change_count
	var stressed := Stress.view or Stress.failure
	# How many wheels each body stands on: each spring is held below the
	# stiffness its share of the body could take (as _run_spring holds it).
	var shares: Dictionary = {}
	for item in _wheels:
		var entry: Variant = _pieces.get((item as Dictionary)["piece"])
		if entry != null:
			var owner: RigidBody3D = (entry as Dictionary)["body"]
			shares[owner] = int(shares.get(owner, 0)) + 1
	# Each wheel's ground and spring; the bodies' tyres to solve together.
	var groups: Dictionary = {}   # body -> Array of contacts
	var alive: Array = []
	for item in _wheels:
		var wheel: Dictionary = item
		if not _pieces.has(wheel["piece"]):
			_break_off_wheel(wheel)
			continue
		alive.append(wheel)
		var body: RigidBody3D = (_pieces[wheel["piece"]] as Dictionary)["body"]
		var props: Dictionary = wheel["props"]
		var turned: float = _steer_wheel(wheel, delta)
		if wheel["reverse"]:
			turned = -turned
		var drive: Array = _wheel_drive(wheel, delta)
		# Retracting: up to Retracts up by, at Retract speed.
		var retracting: bool = _wheel_retracting(wheel)
		var lifted: float = move_toward(float(wheel["retracted"]), float(wheel["retract_up"]) if retracting else 0.0,
				float(wheel["retract_rate"]) * delta)
		wheel["retracted"] = lifted
		var frame: Transform3D = body.global_transform
		var up_local: Vector3 = wheel["up"]
		var steer := Basis(up_local, turned)
		var mount: Vector3 = wheel["mount"]
		var rest: Vector3 = mount + steer * ((wheel["rest"] as Vector3) - mount)
		var axle: Vector3 = frame.basis * (steer * (wheel["axle"] as Vector3))
		var up: Vector3 = frame.basis * up_local
		var radius: float = wheel["radius"]
		var up_travel: float = wheel["up_travel"]
		var down_travel: float = wheel["down_travel"]
		var travel: float = -down_travel
		var contact: Variant = null
		if lifted <= 0.0 and not body.freeze:
			var top: Vector3 = frame * (rest + up_local * up_travel)
			_wheel_query.from = top
			_wheel_query.to = top - up * (up_travel + down_travel + radius)
			_wheel_query.collision_mask = body.collision_mask
			var hit: Dictionary = space.intersect_ray(_wheel_query)
			if not hit.is_empty():
				var reach: float = (hit["position"] as Vector3).distance_to(top) - radius
				travel = up_travel - reach
				contact = hit
		wheel["travel"] = travel
		# The spring, as _run_spring: its length, and how fast it changes.
		var centre: Vector3 = frame * (rest + up_local * (travel + lifted))
		var com: Vector3 = frame * body.center_of_mass
		var velocity: Vector3 = body.linear_velocity + body.angular_velocity.cross(centre - com)
		wheel["centre"] = centre
		wheel["velocity"] = velocity
		wheel["basis"] = frame.basis * steer
		if contact == null:
			wheel["load"] = 0.0
			wheel["grounded"] = false
			wheel["slip"] = 0.0
			groups[body] = groups.get(body, [])
			(groups[body] as Array).append([wheel, null, drive, axle, up, centre])
			continue
		var hit: Dictionary = contact
		var point: Vector3 = hit["position"]
		var normal: Vector3 = hit["normal"]
		var ground_velocity := Vector3.ZERO
		var ground: Object = hit["collider"]
		var ground_body: RigidBody3D = ground as RigidBody3D
		if ground_body != null and not ground_body.freeze:
			ground_velocity = ground_body.linear_velocity + ground_body.angular_velocity.cross(
					point - ground_body.global_transform * ground_body.center_of_mass)
		elif ground is StaticBody3D:
			# A static body that moves (the carrier, carrier_ops.gd) gives its
			# speed as constant velocities; read as still ground, a jet on its
			# deck slid along it (bug 2, Build 93). As WheelKernel.
			var floor_body := ground as StaticBody3D
			var floor_spin: Vector3 = floor_body.constant_angular_velocity
			ground_velocity = floor_body.constant_linear_velocity
			if floor_spin != Vector3.ZERO:
				ground_velocity += floor_spin.cross(point - floor_body.global_position)
		# How fast the spring's length grows: how fast the wheel's centre leaves
		# the road along the road's normal, put along the spring. (Along the
		# spring itself, a car nosed up 1 degree at 80 m/s read 1.4 m/s of
		# bump and its dampers held it up.)
		var facing: float = maxf(up.dot(normal), 0.1)
		var moving: float = (velocity - ground_velocity).dot(normal) / facing
		var length: float = float(wheel["built"]) - travel
		var stiffness: float = float(props.get("stiffness", 50000.0))
		var damping: float = float(props.get("damping", 2500.0))
		var shared_mass: float = body.mass / float(shares[body])
		stiffness = minf(stiffness, 0.25 * shared_mass / (delta * delta))
		damping = minf(damping, 0.5 * shared_mass / delta)
		# Push (Build 85): force the logic adds to the spring's, for suspension
		# it works itself (the Speirling's holds its height under its fans).
		var push: float = stiffness * (float(wheel["rest_length"]) - length) - damping * moving \
				+ _input_value(wheel["links"], "push", 0.0)
		if travel > up_travel:
			# The bump stop: as stiff as ten springs, but never pushing harder than
			# stops the wheel's closing and takes the rest back at 0.5 m/s (a kerb
			# under a ray-cast wheel would otherwise throw the car).
			var over: float = travel - up_travel
			var closing: float = -moving + minf(over * STOP_RECOVER, STOP_SPEED)
			push += minf(stiffness * WHEEL_STOP * over, maxf(shared_mass * closing / delta, 0.0))
		push = maxf(push, 0.0)
		wheel["load"] = push
		wheel["grounded"] = true
		var friction: float = minf(float(wheel["tyre_friction"]),
				PhysicsServer3D.body_get_param(hit["rid"], PhysicsServer3D.BODY_PARAM_FRICTION))
		groups[body] = groups.get(body, [])
		(groups[body] as Array).append([wheel, [point, normal, ground_velocity, ground_body, friction, push], drive, axle, up, centre])
	_wheels = alive
	for key in groups:
		_solve_wheels(key, groups[key], delta, stressed)
	for item in _wheels:
		var wheel: Dictionary = item
		var spin: float = wheel["spin"]
		_outputs[wheel["uid"]] = {
			"speed": spin * 60.0 / TAU, "shaft_speed": spin * 60.0 / TAU,
			"angle": rad_to_deg(float(wheel["setpoint"])),
			"length": (float(wheel["built"]) - float(wheel["travel"])) / Units.CELL,   # in blocks, as a spring's
			"travel": wheel["travel"], "load": wheel["load"], "slip": wheel["slip"],
			"grounded": 1.0 if wheel["grounded"] else 0.0,
			"retracted": 1.0 if float(wheel["retracted"]) > 0.0 else 0.0,
			"retract_angle": _wheel_retract_angle(wheel),
		}


## How far a wheel block is up, as the angle of the gear leg it stands for:
## Retract angle down, to Retract angle up as it reaches Retracts up by.
func _wheel_retract_angle(wheel: Dictionary) -> float:
	var props: Dictionary = wheel["props"]
	var down := float(props.get("retract_from", 0.0))
	var up := float(props.get("retract_to", 0.0))
	var full: float = wheel["retract_up"]
	return down + (up - down) * (float(wheel["retracted"]) / full if full > 0.0 else 0.0)


## The tyres, motors and brakes of one body's wheels, solved together: a few
## rounds over the wheels, each round pushing each tyre just enough to stop
## its slide (no more than its grip allows) and each motor or brake just
## enough to hold its spin (no more than its torque allows), on a copy of the
## body's motion. The pushes found then go on the body as forces, with the
## springs', and a motor's or brake's torque back on the body.
func _solve_wheels(body: RigidBody3D, contacts: Array, delta: float, stressed: bool) -> void:
	if body.freeze:
		return
	var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
	var inverse_inertia: Basis = state.inverse_inertia_tensor
	var inverse_mass: float = 1.0 / body.mass
	var com: Vector3 = body.global_transform * body.center_of_mass
	var velocity: Vector3 = body.linear_velocity
	var spin: Vector3 = body.angular_velocity
	# Each wheel: [ahead, sideways, arm from the centre of mass, forward mass,
	# sideways mass, grip limit, pushes so far: forward, sideways, motor].
	var rows: Array = []
	for item in contacts:
		var row: Array = item
		var wheel: Dictionary = row[0]
		var contact: Variant = row[1]
		if contact == null:
			rows.append([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, Vector3.ZERO])
			continue
		var axle: Vector3 = row[3]
		var normal: Vector3 = (contact as Array)[1]
		var arm: Vector3 = ((contact as Array)[0] as Vector3) - com
		# The tyre's pull along the road reaches the chassis at the axle: its
		# turn about the axle has gone into the wheel's spin, and the motor's
		# or brake's push back on the chassis is put on as a torque of its own.
		# Only the sideways grip, which the wheel can't turn away from, acts
		# where the tyre meets the road.
		var axle_arm: Vector3 = (row[5] as Vector3) - com
		var side: Vector3 = axle - normal * axle.dot(normal)
		if side.length_squared() < 0.000001:
			side = normal.cross(Vector3.UP if absf(normal.y) < 0.9 else Vector3.RIGHT)
		side = side.normalized()
		var ahead: Vector3 = side.cross(normal)
		var radius: float = wheel["radius"]
		var forward_k: float = inverse_mass + ahead.dot((inverse_inertia * axle_arm.cross(ahead)).cross(axle_arm)) \
				+ radius * radius / float(wheel["spin_inertia"])
		var side_k: float = inverse_mass + side.dot((inverse_inertia * arm.cross(side)).cross(arm))
		var limit: float = float((contact as Array)[4]) * float((contact as Array)[5]) * delta
		rows.append([ahead, side, arm, 1.0 / forward_k, 1.0 / side_k, limit, 0.0, 0.0, 0.0, axle_arm])
	for round_index in WHEEL_ROUNDS:
		for index in contacts.size():
			var row: Array = contacts[index]
			var wheel: Dictionary = row[0]
			var drive: Array = row[2]
			var solved: Array = rows[index]
			var inertia: float = wheel["spin_inertia"]
			# The motor or brake: hold the wheel's spin, pushing back on the body.
			if drive[0]:
				var most: float = float(drive[2]) * delta
				var total: float = clampf(float(solved[8]) + (float(drive[1]) - float(wheel["spin"])) * inertia, -most, most)
				var step: float = total - float(solved[8])
				solved[8] = total
				wheel["spin"] = float(wheel["spin"]) + step / inertia
				spin -= inverse_inertia * ((row[3] as Vector3) * step)
			if row[1] == null:
				continue
			var contact: Array = row[1]
			var ahead: Vector3 = solved[0]
			var side: Vector3 = solved[1]
			var arm: Vector3 = solved[2]
			var radius: float = wheel["radius"]
			# The tyre: how fast it slides over the ground, ahead and sideways.
			var here: Vector3 = velocity + spin.cross(arm) - (contact[2] as Vector3)
			var at_axle: Vector3 = velocity + spin.cross(solved[9] as Vector3) - (contact[2] as Vector3)
			var forward: float = float(solved[6]) - (at_axle.dot(ahead) - radius * float(wheel["spin"])) * float(solved[3])
			var sideways: float = float(solved[7]) - here.dot(side) * float(solved[4])
			var size: float = sqrt(forward * forward + sideways * sideways)
			var limit: float = solved[5]
			if size > limit:
				# Sliding (Build 85): the tyre pushes back against the way it
				# slides, as far as its grip goes. (Scaling what it would take
				# to stop each way down to the grip let a heavy, slow sideways
				# slide outweigh a fast spin: a tank's wheels held it straight.)
				var slide_f: float = at_axle.dot(ahead) - radius * float(wheel["spin"])
				var slide_s: float = here.dot(side)
				var slide: float = sqrt(slide_f * slide_f + slide_s * slide_s)
				if slide > WHEEL_SLIDE:
					forward = -limit * slide_f / slide
					sideways = -limit * slide_s / slide
				else:
					var share: float = limit / size
					forward *= share
					sideways *= share
			var forward_step: float = forward - float(solved[6])
			var pull: Vector3 = ahead * forward_step
			var grip: Vector3 = side * (sideways - float(solved[7]))
			solved[6] = forward
			solved[7] = sideways
			velocity += (pull + grip) * inverse_mass
			spin += inverse_inertia * ((solved[9] as Vector3).cross(pull) + arm.cross(grip))
			wheel["spin"] = float(wheel["spin"]) - radius * forward_step / inertia
	# Put the pushes on the body, wheel by wheel, with the springs.
	var origin: Vector3 = body.global_position
	for index in contacts.size():
		var row: Array = contacts[index]
		var wheel: Dictionary = row[0]
		var solved: Array = rows[index]
		if float(solved[8]) != 0.0:
			var torque: Vector3 = -(row[3] as Vector3) * (float(solved[8]) / delta)
			body.apply_torque(torque)
			if _wheel_logging:
				_wheel_record.append_array([body.get_instance_id(), 1, torque, Vector3.ZERO])
		if row[1] == null:
			continue
		var contact: Array = row[1]
		var point: Vector3 = contact[0]
		var ahead: Vector3 = solved[0]
		var side: Vector3 = solved[1]
		var force: Vector3 = (row[4] as Vector3) * float(contact[5]) + side * (float(solved[7]) / delta)
		var pull: Vector3 = ahead * (float(solved[6]) / delta)
		var axle_at: Vector3 = (row[5] as Vector3) - origin
		body.apply_force(force, point - origin)
		body.apply_force(pull, axle_at)
		if _wheel_logging:
			_wheel_record.append_array([body.get_instance_id(), 0, force, point - origin])
			_wheel_record.append_array([body.get_instance_id(), 0, pull, axle_at])
		var here: Vector3 = velocity + spin.cross(solved[2] as Vector3) - (contact[2] as Vector3)
		var at_axle: Vector3 = velocity + spin.cross(solved[9] as Vector3) - (contact[2] as Vector3)
		var forward_slip: float = at_axle.dot(ahead) - float(wheel["radius"]) * float(wheel["spin"])
		var side_slip: float = here.dot(side)
		wheel["slip"] = sqrt(forward_slip * forward_slip + side_slip * side_slip)
		var ground_body: RigidBody3D = contact[3]
		if ground_body != null and not ground_body.freeze:
			ground_body.apply_force(-(force + pull), point - ground_body.global_position)
			ground_body.sleeping = false
			if _wheel_logging:
				_wheel_record.append_array([ground_body.get_instance_id(), 0, -(force + pull), point - ground_body.global_position])
		# As a jointed wheel's: its loads go into the chassis, not into the stress
		# the chassis's own parts are checked for (a hard knock, as any part's,
		# is what breaks it off).
	body.sleeping = false


## A wheel block that broke: its wheel comes off as a loose wheel, moving as
## it was, spinning as it was.
func _break_off_wheel(wheel: Dictionary) -> void:
	var centre: Vector3 = wheel["centre"]
	if centre == Vector3.ZERO:
		return   # never ran: nothing to throw
	var props: Dictionary = wheel["props"]
	var loose := RigidBody3D.new()
	loose.name = "LooseWheel%d" % int(wheel["uid"])
	loose.mass = maxf(_wheel_own_mass(props), 0.1)
	loose.physics_material_override = PhysicsMaterial.new()
	loose.physics_material_override.friction = float(wheel["tyre_friction"])
	var shape := CollisionShape3D.new()
	var cylinder := CylinderShape3D.new()
	cylinder.radius = wheel["radius"]
	cylinder.height = wheel["width"]
	shape.shape = cylinder
	shape.transform = Transform3D(PartLibrary.WHEEL_TURN, Vector3.ZERO)
	loose.add_child(shape)
	var look := MeshInstance3D.new()
	look.mesh = PartLibrary.get_mesh("wheel")
	look.scale = Vector3(wheel["width"], 2.0 * float(wheel["radius"]), 2.0 * float(wheel["radius"]))
	look.set_surface_override_material(0, MaterialLibrary.surface(str(wheel["tyre"]), props.get("tyre_color", Color(0.08, 0.08, 0.08))))
	loose.add_child(look)
	add_child(loose)
	loose.global_transform = Transform3D((wheel["basis"] as Basis).orthonormalized(), centre)
	loose.linear_velocity = wheel["velocity"]
	loose.angular_velocity = (wheel["basis"] as Basis).x * float(wheel["spin"])
	_loose_wheels.append(loose)
	var look_node: Variant = wheel["look"]
	if look_node != null and is_instance_valid(look_node):
		(look_node as Node).queue_free()


## Gear legs (Build 85): the parts a converted gear leg kept, welded into the
## body, that the jointed leg carried up as it folded. Each has its fold as
## a part setting (leg_fold: the turn's axis, its pin relative to the part's
## middle, the angle, and any slide, all in the build's axes and metres, as
## the converter measured the jointed leg going up). They are drawn turned
## that far of the way as their nearest wheel block in the body is up; and
## like a hinge's surfaces they load nothing in the body (control_carriers).
func _find_gear_legs() -> void:
	_gear_legs = []
	for item in _pieces:
		var piece: int = item
		var uid := _uid_of(piece)
		var props: Dictionary = (_records[uid] as Dictionary).get("props", {})
		var fold: Variant = props.get("leg_fold")
		if not (fold is Array) or (fold as Array).size() != 10 or piece % PIECES != 0:
			continue
		var entry: Dictionary = _pieces[piece]
		var body: RigidBody3D = entry["body"]
		var place: Transform3D = entry["place"]
		var best := -1
		var best_distance := INF
		for index in _wheels.size():
			var wheel: Dictionary = _wheels[index]
			var wheel_entry: Variant = _pieces.get(wheel["piece"])
			if wheel_entry == null or (wheel_entry as Dictionary)["body"] != body:
				continue
			var distance: float = place.origin.distance_to(wheel["mount"] as Vector3)
			if distance < best_distance:
				best_distance = distance
				best = index
		var f: Array = fold
		var moves: bool = absf(float(f[6])) > 0.0001 or Vector3(float(f[7]), float(f[8]), float(f[9])) != Vector3.ZERO
		if best < 0 and moves:
			continue
		var looks: Array = []
		var own: Array = []
		for part_piece in range(uid * PIECES, uid * PIECES + PIECES):
			if not _pieces.has(part_piece):
				continue
			own.append(part_piece)
			if not moves:
				continue   # held still: only out of the load tree, its look merged as any
			var part_entry: Dictionary = _pieces[part_piece]
			var shown: Variant = part_entry["mesh"]
			if shown != null:
				looks.append([shown, (shown as Node3D).transform])
			for extra in part_entry["extras"]:
				if extra is GeometryInstance3D and extra != part_entry.get("wheel"):
					looks.append([extra, (extra as Node3D).transform])
			_unmerged[part_piece] = true
		_gear_legs.append({"piece": piece, "pieces": own, "body": body, "wheel": best, "looks": looks, "drawn": -1.0,
				"axis": Vector3(float(f[0]), float(f[1]), float(f[2])),
				"pin": place.origin + Vector3(float(f[3]), float(f[4]), float(f[5])),
				"angle": float(f[6]), "slide": Vector3(float(f[7]), float(f[8]), float(f[9]))})


## Once a frame: each gear leg turned as far up as its wheel block is.
func _draw_gear_legs(view: Array) -> void:
	for leg in _gear_legs:
		var index: int = leg["wheel"]
		if index < 0 or (leg["looks"] as Array).is_empty() or index >= view.size() or index >= _wheels.size():
			continue
		var wheel: Dictionary = _wheels[index]
		var full: float = wheel["retract_up"]
		var share: float = clampf(float(view[index][3]) / full, 0.0, 1.0) if full > 0.0 else 0.0
		var entry: Variant = _pieces.get(leg["piece"])
		var wheel_entry: Variant = _pieces.get(wheel["piece"])
		if entry == null or wheel_entry == null or (entry as Dictionary)["body"] != (wheel_entry as Dictionary)["body"]:
			share = 0.0   # broken off, or its wheel is: as built
		if share == float(leg["drawn"]):
			continue
		leg["drawn"] = share
		var axis: Vector3 = leg["axis"]
		var turn := Basis(axis, float(leg["angle"]) * share) if axis != Vector3.ZERO else Basis.IDENTITY
		var pin: Vector3 = leg["pin"]
		var moved := Transform3D(turn, pin - turn * pin + (leg["slide"] as Vector3) * share)
		for look in leg["looks"]:
			if is_instance_valid(look[0]):
				(look[0] as Node3D).transform = moved * (look[1] as Transform3D)


## Once a frame: each wheel drawn where its suspension, steering and
## retraction have it, turned as far as it has rolled.
func _draw_wheels(delta: float) -> void:
	var view := _wheel_view()
	for index in _wheels.size():
		var wheel: Dictionary = _wheels[index]
		var look_node: Variant = wheel["look"]
		if look_node == null or not is_instance_valid(look_node):
			continue
		var now: Array = view[index]
		wheel["turned"] = fposmod(float(wheel["turned"]) + float(now[0]) * delta, TAU)
		var up: Vector3 = wheel["up"]
		var steer := Basis(up, -float(now[1]) if wheel["reverse"] else float(now[1]))
		var mount: Vector3 = wheel["mount"]
		var rest: Vector3 = mount + steer * ((wheel["rest"] as Vector3) - mount)
		var axle: Vector3 = wheel["axle"]
		var rolled := Basis(axle, float(wheel["turned"]))
		var size := Vector3(wheel["width"], 2.0 * float(wheel["radius"]), 2.0 * float(wheel["radius"]))
		var frame: Basis = steer * rolled * (wheel["rot"] as Basis)
		(look_node as Node3D).transform = Transform3D(frame * Basis.from_scale(size),
				rest + up * (float(now[2]) + float(now[3])))
	if not _gear_legs.is_empty():
		_draw_gear_legs(view)


## Each wheel block's wheel as it is now, from the native kernel if that is
## what runs them (the GDScript's own copies then wait): [spin, steering
## setpoint, travel, how far up, centre, velocity, basis] (the last three in
## the world, as of the last tick).
func _wheel_view() -> Array:
	var out: Array = []
	if _wheel_kernel != null and not Native.cross_check and _wheel_key == [generation, _change_count, _wheels.size()]:
		var state: PackedFloat64Array = _wheel_kernel.state()
		var poses: PackedVector3Array = _wheel_kernel.poses()
		for index in _wheels.size():
			var at := index * 11
			out.append([state[at], state[at + 2], state[at + 5], state[at + 8], poses[index * 5], poses[index * 5 + 1],
					Basis(poses[index * 5 + 2], poses[index * 5 + 3], poses[index * 5 + 4])])
		return out
	for item in _wheels:
		var wheel: Dictionary = item
		out.append([wheel["spin"], wheel["setpoint"], wheel["travel"], wheel["retracted"], wheel["centre"],
				wheel["velocity"], wheel["basis"]])
	return out


## Spins every wheel block's wheel up to roll at the speed its body is moving
## (a car placed already moving, as the traffic is).
func match_wheel_spin() -> void:
	var state := PackedFloat64Array()
	var native: bool = _wheel_kernel != null and _wheel_key == [generation, _change_count, _wheels.size()]
	if native:
		state = _wheel_kernel.state()
	for index in _wheels.size():
		var wheel: Dictionary = _wheels[index]
		var entry: Variant = _pieces.get(wheel["piece"])
		if entry == null:
			continue
		var body: RigidBody3D = (entry as Dictionary)["body"]
		var frame: Transform3D = body.global_transform
		var centre: Vector3 = frame * (wheel["rest"] as Vector3)
		var velocity: Vector3 = body.linear_velocity + body.angular_velocity.cross(centre - frame * body.center_of_mass)
		var rolling: Vector3 = frame.basis * (wheel["axle"] as Vector3).cross(wheel["up"] as Vector3)
		var spin: float = velocity.dot(rolling) / float(wheel["radius"])
		wheel["spin"] = spin
		if native:
			state[index * 11] = spin
	if native:
		_wheel_kernel.set_state(state)


## The lowest point of each wheel block's tyre, hanging at its rest length:
## what the build stands on, for putting it on a runway or the ground (its
## collision is the block; the wheel is a ray below it).
func wheel_bottoms() -> PackedVector3Array:
	var out := PackedVector3Array()
	for item in _wheels:
		var wheel: Dictionary = item
		var entry: Variant = _pieces.get(wheel["piece"])
		if entry == null:
			continue
		var body: RigidBody3D = (entry as Dictionary)["body"]
		if not is_instance_valid(body):
			continue
		var frame: Transform3D = body.global_transform
		var up: Vector3 = (frame.basis * (wheel["up"] as Vector3)).normalized()
		out.append(frame * (wheel["rest"] as Vector3) - up * float(wheel["radius"]))
	return out


## A wheel block's wheel as it is now, for the dust, spray and tyre marks:
## [centre, axle, velocity, radius, width] in the world, or [] if it is gone
## or has not run yet.
func wheel_pose(uid: int) -> Array:
	if _wheel_pose_frame != Engine.get_physics_frames():
		_wheel_pose_frame = Engine.get_physics_frames()
		_wheel_poses = _wheel_view()
	for index in mini(_wheels.size(), _wheel_poses.size()):
		var wheel: Dictionary = _wheels[index]
		if int(wheel["uid"]) != uid:
			continue
		var now: Array = _wheel_poses[index]
		if not _pieces.has(wheel["piece"]) or (now[4] as Vector3) == Vector3.ZERO:
			return []
		return [now[4], (now[6] as Basis).x.normalized(), now[5], wheel["radius"], wheel["width"]]
	return []


## Runs the wheel blocks whichever way is switched on: the native
## WheelKernel, both ways compared (Native.cross_check), or the GDScript.
## Gear that folds takes its weight with it (Build 85): each body's centre of
## mass moves as its wheel blocks go up and down, by where their mass goes
## (Folded mass X/Y/Z) times how far up they are. Only while that changes.
static func _wheel_fold(props: Dictionary) -> Vector3:
	var fold := Vector3(float(props.get("fold_x", 0.0)), float(props.get("fold_y", 0.0)), float(props.get("fold_z", 0.0)))
	return fold if fold != Vector3.ZERO else Vector3(0.0, float(props.get("retract_up", 0.0)), 0.0)


var _gear_shift: Dictionary = {}   # body -> [the centre as built, the shift now, the centre set]
func _move_gear_mass() -> void:
	if _wheels.is_empty():
		return
	# Most wheel blocks never retract (every traffic car's): with none that
	# does, there is nothing to move, so the wheels' state isn't fetched
	# (Build 91).
	var any_retract := false
	for item in _wheels:
		if float((item as Dictionary)["retract_up"]) > 0.0:
			any_retract = true
			break
	if not any_retract:
		return
	var view: Array = _wheel_view()
	var want: Dictionary = {}
	for index in _wheels.size():
		var wheel: Dictionary = _wheels[index]
		var full: float = wheel["retract_up"]
		if full <= 0.0:
			continue
		var entry: Variant = _pieces.get(wheel["piece"])
		if entry == null:
			continue
		var body: RigidBody3D = (entry as Dictionary)["body"]
		var share: float = clampf(float(view[index][3]) / full, 0.0, 1.0)
		want[body] = (want.get(body, Vector3.ZERO) as Vector3) \
				+ (wheel["fold"] as Vector3) * (share * float((wheel["props"] as Dictionary).get("mass", 0.0)))
	for key in want:
		var body: RigidBody3D = key
		if not is_instance_valid(body) or body.mass <= 0.0:
			continue
		var shift: Vector3 = (want[key] as Vector3) / body.mass
		var had: Array = _gear_shift.get(body, [body.center_of_mass, Vector3.ZERO, body.center_of_mass])
		if body.center_of_mass != (had[2] as Vector3):
			had = [body.center_of_mass, Vector3.ZERO, body.center_of_mass]   # set again from its parts: as built
		if shift.is_equal_approx(had[1] as Vector3):
			continue
		var centre: Vector3 = (had[0] as Vector3) + shift
		body.center_of_mass = centre
		_gear_shift[body] = [had[0], shift, centre]
		_mass_version += 1   # the air kernel takes the new centre


func _run_wheels_any(delta: float) -> void:
	if not Native.active():
		if _wheel_kernel != null:
			_wheel_to_dicts()
			_wheel_kernel = null
		_run_wheels(delta)
		return
	if _wheel_kernel == null or _wheel_key != [generation, _change_count, _wheels.size()]:
		_set_up_wheel_kernel()
	if gate_outputs_stale and gate_flush.is_valid():
		gate_flush.call()
	var stressed := Stress.view or Stress.failure
	if not Native.cross_check:
		var broken: PackedInt32Array = _wheel_kernel.run(self, delta, stressed, applied, true)
		if not broken.is_empty():
			_wheel_to_dicts()
			_wheel_kernel = null
			var alive: Array = []
			for index in _wheels.size():
				if broken.has(index):
					_break_off_wheel(_wheels[index])
				else:
					alive.append(_wheels[index])
			_wheels = alive
		return
	# Both ways: the kernel works it out without putting anything on, then
	# the GDScript runs as always; their states and pushes are compared.
	_wheel_kernel.run(self, delta, stressed, applied, false)
	var forces: Array = _wheel_kernel.last_forces()
	var state: PackedFloat64Array = _wheel_kernel.state()
	var count := _wheels.size()
	_wheel_record = []
	_wheel_logging = true
	_run_wheels(delta)
	_wheel_logging = false
	Native.cross_wheels += 1
	if _wheels.size() != count:
		_wheel_kernel = null   # one broke off: set up again next tick
		return
	var mine := _wheel_state_of(_wheels)
	var differ := ""
	for n in mine.size():
		if state[n] != mine[n]:
			differ = "wheel %d field %d: native %s, GDScript %s" % [int(_wheels[n / 11]["uid"]), n % 11, state[n], mine[n]]
			break
	if differ == "" and forces != _wheel_record:
		differ = "wheel pushes: native %s, GDScript %s" % [str(forces).left(300), str(_wheel_record).left(300)]
	if differ != "":
		Native.note_difference(differ)
		_wheel_kernel.set_state(mine)


## Each wheel's state as the kernel keeps it (11 a wheel).
func _wheel_state_of(wheels: Array) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for item in wheels:
		var wheel: Dictionary = item
		out.append_array([float(wheel["spin"]), float(wheel["rate"]), float(wheel["setpoint"]), float(wheel["steer_rate"]),
				float(wheel["hold"]), float(wheel["travel"]), float(wheel["load"]), float(wheel["slip"]),
				float(wheel["retracted"]), 1.0 if wheel["grounded"] else 0.0, 1.0 if wheel["latched"] else 0.0])
	return out


func _set_up_wheel_kernel() -> void:
	if _wheel_kernel != null:
		_wheel_to_dicts()
	_wheel_kernel = Native.make("WheelKernel")
	_wheel_kernel.setup(_wheels)
	var rids: Array = []
	for item in _bodies:
		if is_instance_valid(item):
			rids.append((item as RigidBody3D).get_rid())
	_wheel_kernel.set_exclude(rids)
	_wheel_key = [generation, _change_count, _wheels.size()]


## Puts the native wheels' state back in _wheels, for the GDScript (or a
## wheel breaking off) to carry on from.
func _wheel_to_dicts() -> void:
	var state: PackedFloat64Array = _wheel_kernel.state()
	var poses: PackedVector3Array = _wheel_kernel.poses()
	for index in _wheels.size():
		var wheel: Dictionary = _wheels[index]
		var at := index * 11
		wheel["spin"] = state[at]
		wheel["rate"] = state[at + 1]
		wheel["setpoint"] = state[at + 2]
		wheel["steer_rate"] = state[at + 3]
		wheel["hold"] = state[at + 4]
		wheel["travel"] = state[at + 5]
		wheel["load"] = state[at + 6]
		wheel["slip"] = state[at + 7]
		wheel["retracted"] = state[at + 8]
		wheel["grounded"] = state[at + 9] != 0.0
		wheel["latched"] = state[at + 10] != 0.0
		wheel["centre"] = poses[index * 5]
		wheel["velocity"] = poses[index * 5 + 1]
		wheel["basis"] = Basis(poses[index * 5 + 2], poses[index * 5 + 3], poses[index * 5 + 4])
