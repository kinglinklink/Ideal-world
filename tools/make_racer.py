"""Writes the Dart: a small twin-engine air racer with forward-swept wings,
canards, thrust vectoring, air brakes and decoupled flight, in cobalt-titanium
alloy.

    python3 tools/make_racer.py <out.json> [dry_newtons_per_engine] [afterburner_newtons_per_engine]

The nose points along +Z, up is +Y, and the pilot's left is +X. Ground is y 0.

It is the J-27's Su-47 shape drawn at half the J-27's size (three quarters
of the real aeroplane's): every number below is the J-27's layout, in the
J-27's cells, and each part is shrunk by SCALE about the centreline as it is
placed (logic parts, and the seat, keep their size). It carries no guns or
missiles. Living skin on every lifting surface keeps the wings flying far past
the stall.

Racing additions over the J-27:
- B (or D-pad down, or Q) is the air brake: the engines go to idle, four brake
  panels open above and below the body around the centre of mass, the
  flaperons split both ways, and reverse thrust makes up whatever the panels
  can't, holding about BRAKE_A of deceleration whatever the speed.
- L3 (or V) switches decoupled flight on and off: the stick turns the nose
  freely about the jet's own axes while it slides along its flight path, with
  the vectoring and its hidden jets doing the turning when the surfaces can't.
"""
import json
import math
import os
import re
import sys

sys.path.insert(0, os.path.dirname(__file__))
import build_kit  # noqa: E402
from build_kit import Build, X0, side_box, holes_cut, IDENT, cross  # noqa: E402

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
OUT = ARGS[0] if len(ARGS) > 0 else "/tmp/racer.json"
DRY = float(ARGS[1]) if len(ARGS) > 1 else 120000.0          # each engine, right trigger
BURN = float(ARGS[2]) if len(ARGS) > 2 else 3000000.0        # each engine, left trigger on top
MAT = "cobalt_titanium"
SCALE = 0.5              # the J-27's layout, shrunk to this


def material_density(name):
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "scripts", "material_library.gd")
    text = open(path).read()
    m = re.search(r'"%s":\s*\{[^}]*?"density":\s*([0-9.]+)' % name, text)
    return float(m.group(1))


DENSITY_ALLOY = material_density(MAT)

GEAR_UP_AT = 25.0          # m above the ground: the gear goes up by itself
GEAR_DOWN_AT = 18.0        # and comes down by itself below this
REVERSE = 0.5              # reverse thrust on the ground, a share of dry thrust
TOP_SPEED = 1990.0         # m/s, just short of the game's limit (2000)
A_MAX = 60.0               # m/s^2: the afterburners push it along no harder than about 6 g
ALPHA_TW = 3.0             # thrust to weight allowed far past the stall

# Normal and hyper limits (hyper: full throttle and afterburner, or LB).
VEC = (20.0, 45.0)         # degrees the nozzles swivel (pitch, and each against the other for roll)
VEC_GROUND = 20.0          # on the runway
YAW_VEC = (10.0, 30.0)     # degrees of sideways push for yaw (hidden: the nozzles only show pitch)
CANARD = (20.0, 55.0)
RUDDER = (20.0, 40.0)      # the tail fins, turning as rudders
FLAP = (25.0, 50.0)
PITCH_RATE = (60.0, 200.0)     # deg/s the stick asks for, at most
PITCH_G = (11.0, 17.0)         # and no more than this
G_PULL = 17.5              # g on the accelerometer past which the stick is eased off, any mode
ROLL_RATE = (240.0, 400.0)
YAW_RATE = (20.0, 80.0)
YAW_G = (3.0, 8.0)
AOA_LIMIT = 25.0           # normal: past this the stick is eased off
FLAP_DROOP = 15.0          # degrees the flaperons droop as flaps with the gear down, slow
# The vectoring's push per unit of each axis's command: the J-27's, sized to
# this jet (an eighth of the mass at half the arm, a thirty-second of the
# inertia), so a command turns it as hard as it turns the J-27.
KV = 20000.0 / 16.0        # N of vectored push, each side, per unit of pitch command
KR = 8000.0 / 16.0         # per unit of roll command
KY = 10000.0 / 16.0        # per unit of yaw command
# The surfaces turn a jet this size four times as hard per degree, so the
# gain schedule asks a quarter of the J-27's deflection.
SCHED = 0.25
# Decoupled flight: the stick turns the jet freely about its own axes at
# these rates (deg/s), and the hidden jets may push this hard (N, each side)
# whatever the throttle.
DC_RATE = {"pitch": 180.0, "roll": 360.0, "yaw": 150.0}
DC_VERT = 400000.0
DC_SIDE = 250000.0
VERT_RATING = 600000.0     # the hidden vectoring thrusters
SIDE_RATING = 400000.0
DIFF_THRUST = 0.25         # the most each side's dry throttle moves for yaw
# Air brake: the deceleration it holds (m/s^2), the speed below which the
# panels and flaperons are fully open (above it they open less, as drag grows
# with the square of the speed), and the reverse jets that make up the rest.
BRAKE_A = 100.0
BRAKE_V_FULL = 170.0       # below about this the drag alone can't give BRAKE_A
BRAKE_V_BODY = 500.0       # about where the bare jet's drag at idle gives BRAKE_A
BRAKE_PANEL_K = 21000.0    # panel angle (deg) x m/s past that
REV_RATING = 600000.0      # each engine
BRAKE_PANEL = 80.0         # degrees the brake panels open, at most
BRAKE_FLAP = 60.0          # and the split flaperons, each leaf

# Colour scheme: "Race orange", gloss white with a racing orange spine and
# wingtips and a dark blue belly, a smoked canopy, so it stands out at a gate.
BODY = "#e8e6e1"           # gloss white
DARK = "#24303f"           # dark blue
GREY = "#2f343c"
ORANGE = "#f05a12"
GLASS = "#1d2530"          # smoked canopy
ENGINE = "#0b0b0d"
METAL = "#5a5e66"
WHITE = "#e9e9e6"
RED = "#a1111b"

b = Build("Dart")
SIDES = (1, -1)          # +1 the pilot's left (+X), -1 the right (-X)
UP, DOWN, FWD, AFT = (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)

# Every part but these is shrunk by SCALE as it is placed: about the
# centreline across, the ground up and the grid's back edge along. Its edges
# land on hundredths of a cell, so pieces that met in the J-27's layout still
# meet exactly.
UNSCALED = {"gamepad_input", "input_block", "number_gate", "boolean_gate", "pid_controller", "pwm_generator",
            "mouse_click", "hud_indicator"}
KEEP_SIZE = {"seat"}
_add = b.add


def _scaled_add(ptype, box, axes=IDENT, color="#18181b", material="balsa", settings=None, links=None):
    if ptype not in UNSCALED:
        x0, x1, y0, y1, z0, z1 = box
        sc = lambda v: round(v * SCALE * 100.0) / 100.0   # noqa: E731
        if ptype in KEEP_SIZE:
            cx, cy, cz = X0 + sc((x0 + x1) / 2 - X0), sc((y0 + y1) / 2), sc((z0 + z1) / 2)
            hx, hy, hz = (x1 - x0) / 2, (y1 - y0) / 2, (z1 - z0) / 2
            box = (cx - hx, cx + hx, cy - hy, cy + hy, cz - hz, cz + hz)
        else:
            nx0, nx1 = X0 + sc(x0 - X0), X0 + sc(x1 - X0)
            ny0, ny1, nz0, nz1 = sc(y0), sc(y1), sc(z0), sc(z1)
            box = (nx0, max(nx1, nx0 + 0.01), ny0, max(ny1, ny0 + 0.01), nz0, max(nz1, nz0 + 0.01))
        if settings and ptype == "piston":
            settings = dict(settings)
            for k in ("current_length", "target_length", "max_length"):
                if k in settings:
                    settings[k] = round(settings[k] * SCALE, 3)
    return _add(ptype, box, axes, color, material=material, settings=settings, links=links)


b.add = _scaled_add

# Heights (y) and stations (z), in the J-27's cells.
LIFT = 2.0               # how far everything sits above the first layout: room to rotate on takeoff
YC = 12.0 + LIFT         # the engines' axis and the wing
FY, FR = 13.5 + LIFT, 4.5   # the forward fuselage: its axis and radius
NOSE, NOSE_BASE = 188.0, 158.0
FWD_Z0 = 125.0           # the forward fuselage meets the body between the engines
BELLY, SKIN, TOPY = 7.0 + LIFT, 0.5, 15.5 + LIFT
CB_Z0, CB_Z1 = 62.0, 125.0
NAC_DX, NAC_R = 17.0, 5.5
NAC_Z0, NAC_Z1 = 60.0, 120.0
NAC_IN = NAC_DX - NAC_R  # 11.5: the engines' inner side
SPINE_Y = FY + FR        # 18
# Door hinge servos lying flat, the hinge at the front: the top kind's leaf
# is its top face and the bottom kind's its bottom face; a negative angle
# swings the leaf (and what's on it) out into the air.
TOP_AXES = ([-1, 0, 0], [0, 0, -1], [0, -1, 0])
BOTTOM_AXES = ([1, 0, 0], [0, 0, -1], [0, 1, 0])


def r1(v):
    return round(v * 200.0) / 200.0


def snap(v):
    """To a hundredth of a cell, so neighbouring strips meet exactly."""
    return round(v * 100.0) / 100.0


# ---------------------------------------------------------------------------
# Logic parts: weightless and hidden once spawned, in rows on the floor in a
# corner of the grid, clear of the plane.
_logic_slot = [0]


def logic(ptype, settings, links=None):
    n = _logic_slot[0]
    _logic_slot[0] += 1
    col, row = n % 14, n // 14
    x, z = 4 + col * 1.5, 4 + row * 1.5
    d = {}
    if links:
        d = {port: {"part": src, "output": out} for port, (src, out) in links.items()}
    return b.add(ptype, (x, x + 1, 0, 0.5, z, z + 1), IDENT, "#2a2c33", material="plastic",
                 settings=settings, links=d)


def pad(control, scale=1.0, mode="Hold", curve=1.0, deadzone=0.12, second=None):
    s = {"control": control, "mode": mode, "curve": curve, "deadzone": deadzone, "scale": scale,
         "output": "Number from two controls" if second else "One control"}
    if second:
        s["second_control"] = second
    return logic("gamepad_input", s)


def key(k, mode="Hold", second=None):
    s = {"key": k, "mode": mode, "output": "Number from two keys" if second else "Boolean",
         "second_key": second or ""}
    return logic("input_block", s)


def gate(op, a=None, b_=None, c=None, value=0.0):
    links = {}
    if a is not None:
        links["a"] = a
    if b_ is not None:
        links["b"] = b_
    if c is not None:
        links["c"] = c
    return logic("number_gate", {"operation": op, "value": value}, links)


def bgate(op, a=None, b_=None, seconds=1.0):
    links = {}
    if a is not None:
        links["a"] = a
    if b_ is not None:
        links["b"] = b_
    return logic("boolean_gate", {"operation": op, "seconds": seconds}, links)


def sym_clamp(src, limit):
    """Clamps a signal to within +-limit; limit is a number or a gate."""
    if isinstance(limit, int):
        neg = gate("Multiply", R(limit), value=-1.0)
        hi = gate("Min", R(src), R(limit))
        return gate("Max", R(hi), R(neg))
    hi = gate("Min", R(src), value=limit)
    return gate("Max", R(hi), value=-limit)


def lag(src, rate, low=0.0, high=1.0):
    """Follows a signal smoothly: a PID integrating the gap to its own output."""
    p = logic("pid_controller", {"kp": 0.0, "ki": rate, "kd": 0.0, "output_min": low, "output_max": high},
              {"setpoint": src})
    b.link(p, "measurement", p, "output")
    return p


def V(i):
    return (i, "value")


def P(i):
    return (i, "pressed")


def R(i):
    return (i, "result")


def T(i):
    return (i, "is_true")


def O(i):
    return (i, "output")


# ---------------------------------------------------------------------------
# Shape helpers.
def part(ptype, box, axes, color, **kw):
    kw.setdefault("material", MAT)
    return b.add(ptype, box, axes, color, **kw)


def box_(box, color, ptype="block", **kw):
    return part(ptype, box, IDENT, color, **kw)


def along(ptype, box, direction, color, **kw):
    kw.setdefault("material", MAT)
    return b.along(ptype, box, direction, color, **kw)


def wedge(box, full_a, full_b, color, **kw):
    kw.setdefault("material", MAT)
    return b.wedge(box, full_a, full_b, color, **kw)


def flat_tri(box, u, v, color, **kw):
    kw.setdefault("material", MAT)
    return b.flat_tri(box, u, v, color, **kw)


def tri_panel(box, u, v, color, ptype="aero_panel_triangle", **kw):
    kw.setdefault("material", MAT)
    return b.tri_panel(box, u, v, color, ptype=ptype, **kw)


def half(ptype, box, along_, up, color, **kw):
    """A half cylinder, half cone or tapered half cylinder: its length runs
    along `along_` (toward the point or the narrow end), its round side looks
    along `up` and its flat face the other way."""
    z = list(along_)
    y = list(up)
    x = cross(y, z)
    return part(ptype, box, (x, y, z), color, **kw)


def rounded(box, thin, up, color, ptype="rounded_wedge", **kw):
    """A rounded (or curved) wedge: its thin edge toward `thin`, its curved
    top looking along `up`."""
    x = list(thin)
    y = list(up)
    z = cross(x, y)
    return part(ptype, box, (x, y, z), color, **kw)


def quarter(box, out1, out2, color, **kw):
    """A convex curve (a quarter round, extruded) bulging along out1 and out2."""
    x = list(out1)
    y = list(out2)
    z = cross(x, y)
    return part("convex_curve", box, (x, y, z), color, **kw)


# ---------------------------------------------------------------------------
# The forward fuselage: a long round cone of a nose, then a round section
# back to the engines, with the nose wheel well under it. Chines run from
# behind the nose out to the engine inlets.
along("cone", (X0 - FR, X0 + FR, FY - FR, FY + FR, NOSE_BASE, NOSE), FWD, BODY)
half("half_cylinder", (X0 - FR, X0 + FR, FY, FY + FR, FWD_Z0, NOSE_BASE), FWD, UP, BODY)
# The nose leg folds back into its well (build_kit.nose_gear): the hinge at
# NOSE_Z, the folded wheels back by the leg's length. The well's sides are the
# fuselage's lower quarters; its middle is open, behind the doors.
NOSE_Z = 140.15
NG_W = 2.0                 # the well's half width
NG_HINGE_Y = 13.0          # the hinge, with the folded wheels clear of the doors
NG_ROOF = 14.5             # the well's roof, under the cockpit
NW_D, NW_W, NW_DX = 2.5, 0.8, 1.15        # nose wheels: diameter, width, centre out from the middle
NG_HS = 1.0                # the hinge servo
NOSE_WELL = (NOSE_Z - (NG_HINGE_Y - NW_D / 2) - NW_D / 2 - 0.4, NOSE_Z + NG_HS / 2 + 0.1)
for (z0, z1) in [(FWD_Z0, NOSE_WELL[0]), (NOSE_WELL[1], NOSE_BASE)]:
    half("half_cylinder", (X0 - FR, X0 + FR, FY - FR, FY, z0, z1), FWD, DOWN, BODY)
for s in SIDES:
    quarter(side_box(s, NG_W, FR, FY - FR, FY, NOSE_WELL[0], NOSE_WELL[1]), (s, 0, 0), DOWN, BODY)
CHINE_TIP = 176.0
for s in SIDES:
    flat_tri(side_box(s, FR - 0.5, NAC_IN, FY - 0.3, FY + 0.3, FWD_Z0, CHINE_TIP), (s, 0, 0), FWD, BODY)
    # It lifts, a little, as the body there does.
    tri_panel(side_box(s, FR - 0.5, NAC_IN, FY - 0.2, FY + 0.2, FWD_Z0, CHINE_TIP), (s, 0, 0), FWD, BODY,
              ptype="aero_panel_triangle_dragless")
# Fairings from the round fuselage out to the body between the engines.
for s in SIDES:
    wedge(side_box(s, FR, NAC_IN, BELLY, TOPY, FWD_Z0, FWD_Z0 + 12.0), AFT, (-s, 0, 0), BODY)
# Either side of the nose wheel well, which runs back over it.
for s in SIDES:
    wedge(side_box(s, NG_W, FR, BELLY, FY - FR, FWD_Z0, FWD_Z0 + 12.0), AFT, UP, BODY)


# The canopy: a gold-tinted bubble, the frame across it, and a fairing behind
# running back into the spine.
CAN_W, CAN_Y0, CAN_TOP = 2.4, 17.3 + LIFT, 21.0 + LIFT
rounded((X0 - CAN_W, X0 + CAN_W, CAN_Y0, CAN_TOP, 152.0, 158.0), FWD, UP, GLASS)
half("half_cylinder", (X0 - CAN_W, X0 + CAN_W, CAN_Y0, CAN_TOP, 144.0, 152.0), FWD, UP, GLASS)
half("half_cylinder", (X0 - CAN_W - 0.06, X0 + CAN_W + 0.06, CAN_Y0, CAN_TOP + 0.06, 151.7, 152.0), FWD, UP, DARK)
rounded((X0 - CAN_W, X0 + CAN_W, CAN_Y0, CAN_TOP, 128.0, 144.0), AFT, UP, BODY)
SEAT = part("seat", (X0 - 1.5, X0 + 1.5, 14.5 + LIFT, 17.5 + LIFT, 146.5, 149.5), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]),
            GREY, settings={"g_proof": True})
# The pilot's eyes: seated in first person, the view comes from here.
CAMERA = b.add("camera", (X0 - 0.25, X0 + 0.25, 19.25 + LIFT, 19.75 + LIFT, 148.25, 148.75), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]),
               DARK, material="plastic", settings={"fov": 80.0})
b.link(CAMERA, "seat", SEAT, "occupied")
# Hyper mode's light on the glare shield, in front of the pilot.
HYPER_LIGHT = part("light_panel", (X0 - 0.8, X0 + 0.8, SPINE_Y - 0.1, SPINE_Y + 0.025, 150.4, 151.4), IDENT,
                   DARK, settings={"color": "#33e0ff", "brightness": 4.0})
# Decoupled flight's light, just ahead of it.
DC_LIGHT = part("light_panel", (X0 - 0.8, X0 + 0.8, SPINE_Y - 0.1, SPINE_Y + 0.025, 152.6, 153.6), IDENT,
                DARK, settings={"color": "#ff70e0", "brightness": 4.0})

# ---------------------------------------------------------------------------
# The body between the engines: hollow, a skin top and bottom on a keel and
# ribs, with the main wheel wells and the air brakes. A spine runs along its
# top from the canopy to a point at the tail; a flat tail between the
# nozzles.
BAY_DX = (1.0, 7.0)      # the keel's half width, and the ribs' inner side
MAIN_Z = 100.0
MW_D, MW_W = 3.4, 1.2
WHEEL_DX = (10.1, 11.3)
HINGE_Y = BELLY + MW_D / 2 + 0.55          # retracted, the wheel lies between the skin and the roof
LEG = HINGE_Y - MW_D / 2                    # hinge to axle: how far forward the wheel swings
SLOT = (9.0, NAC_IN - 0.05, MAIN_Z - MW_D / 2 - 0.5, MAIN_Z + LEG + MW_D / 2 + 0.5)
# Air brakes: four panels, two in the top skin either side of the spine and
# two in the belly either side of the keel, around the centre of mass. Each
# is hinged at its front on a door hinge servo and opens into the airflow,
# the top ones up and the bottom ones down. The bottom ones sit further from
# the centre of mass, so they are shorter: open, the two pairs' drag turns
# the nose equally each way.
BRAKE_HINGE = 108.0                         # the hinges' front edge
BRAKE_TOP = (5.0, 10.5, 10.5)               # out from the centreline (from, to), and length
BRAKE_BOTTOM = (1.5, 6.9, 9.0)
BRAKE_GAP = 0.05
holes_bottom, holes_top = [], []
for s in SIDES:
    a, c = sorted((X0 + s * SLOT[0], X0 + s * SLOT[1]))
    holes_bottom.append((a, c, SLOT[2], SLOT[3]))
    for (spec, holes_) in [(BRAKE_TOP, holes_top), (BRAKE_BOTTOM, holes_bottom)]:
        a, c = sorted((X0 + s * (spec[0] - BRAKE_GAP), X0 + s * (spec[1] + BRAKE_GAP)))
        holes_.append((a, c, BRAKE_HINGE - 1.0 - spec[2] - 0.1, BRAKE_HINGE))
for (x0, x1, z0, z1) in holes_cut((X0 - NAC_IN, X0 + NAC_IN, CB_Z0, CB_Z1), holes_bottom):
    box_((x0, x1, BELLY, BELLY + SKIN, z0, z1), DARK)
for (x0, x1, z0, z1) in holes_cut((X0 - NAC_IN, X0 + NAC_IN, CB_Z0, CB_Z1), holes_top):
    box_((x0, x1, TOPY - SKIN, TOPY, z0, z1), BODY)
# Lift: the body between the engines is a wing too.
for (x0, x1, z0, z1) in holes_cut((X0 - 11.0, X0 + 11.0, 70.0, 120.0), holes_top):
    box_((x0, x1, TOPY - 0.45, TOPY - 0.05, z0, z1), BODY, ptype="aero_panel_dragless")
box_((X0 - BAY_DX[0], X0 + BAY_DX[0], BELLY + SKIN, TOPY - SKIN, CB_Z0, CB_Z1), DARK)
BRAKES = {"top": [], "bottom": []}
for s in SIDES:
    box_(side_box(s, BAY_DX[1], BAY_DX[1] + 0.5, BELLY + SKIN, TOPY - SKIN, CB_Z0, CB_Z1), DARK)
    # Ties to the engines: through their walls at the axis, clear of the wheel well.
    for (z0, z1) in [(CB_Z0, SLOT[2] - 0.5), (SLOT[3] + 0.5, CB_Z1 - 5.0)]:
        box_(side_box(s, NAC_IN - 0.8, NAC_IN + 1.0, YC - 2.5, YC + 2.5, z0, z1), DARK)
    box_(side_box(s, BAY_DX[1] + 0.5, NAC_IN - 0.8, YC - 0.5, YC + 0.5, CB_Z0, SLOT[2] - 0.5), DARK)
    # The brakes: each servo's base against the skin ahead of it, its leaf
    # flush with the skin, and the panel on the leaf back to the panel's end.
    settings = {"default_angle": 0.0, "positive_angle": 5.0, "negative_angle": -BRAKE_PANEL - 5.0,
                "speed": 180.0, "easing": 1500.0, "max_torque": 3000000.0,
                "when_idle": "Return to default angle"}
    a, c, n = BRAKE_TOP
    top = part("door_hinge_servo", side_box(s, a, c, TOPY - 1.0, TOPY, BRAKE_HINGE - 1.0, BRAKE_HINGE),
               TOP_AXES, ORANGE, settings=dict(settings))
    box_(side_box(s, a, c, TOPY - 0.3, TOPY, BRAKE_HINGE - 1.0 - n, BRAKE_HINGE - 1.0), ORANGE,
         ptype="aero_panel")
    a, c, n = BRAKE_BOTTOM
    bottom = part("door_hinge_servo", side_box(s, a, c, BELLY, BELLY + 1.0, BRAKE_HINGE - 1.0, BRAKE_HINGE),
                  BOTTOM_AXES, DARK, settings=dict(settings))
    box_(side_box(s, a, c, BELLY, BELLY + 0.3, BRAKE_HINGE - 1.0 - n, BRAKE_HINGE - 1.0), DARK,
         ptype="aero_panel")
    BRAKES["top"].append(top)
    BRAKES["bottom"].append(bottom)
# Front and back walls.
box_((X0 - NAC_IN, X0 + NAC_IN, BELLY + SKIN, TOPY - SKIN, CB_Z1 - 0.5, CB_Z1), BODY)
box_((X0 - NAC_IN, X0 + NAC_IN, BELLY + SKIN, TOPY - SKIN, CB_Z0, CB_Z0 + 0.5), BODY)
# The spine, and the flat tail between the nozzles.
half("half_cylinder", (X0 - FR, X0 + FR, TOPY, SPINE_Y, 80.0, FWD_Z0), FWD, UP, BODY)
half("half_cone", (X0 - FR, X0 + FR, TOPY, SPINE_Y, CB_Z0, 80.0), AFT, UP, BODY)
rounded((X0 - 9.0, X0 + 9.0, BELLY, TOPY, 50.0, CB_Z0), AFT, UP, BODY)

# ---------------------------------------------------------------------------
# Engines: round nacelles from the inlets to the tail, an engine face deep in
# each inlet, a bulkhead at the back, and a fin hidden inside each that turns
# the nose into the airflow, as the small fins outside alone could not.
NOZZLES, LIGHTS_RING, LIGHTS_CORE = [], [], []
for s in SIDES:
    cx = X0 + s * NAC_DX
    along("pipe", (cx - NAC_R, cx + NAC_R, YC - NAC_R, YC + NAC_R, NAC_Z0, NAC_Z1), FWD, BODY)
    along("cylinder", (cx - NAC_R, cx + NAC_R, YC - NAC_R, YC + NAC_R, NAC_Z0, NAC_Z0 + 1.0), FWD, DARK)
    along("cylinder", (cx - 4.6, cx + 4.6, YC - 4.6, YC + 4.6, 111.7, 112.0), FWD, ENGINE)
    along("cone", (cx - 1.6, cx + 1.6, YC - 1.6, YC + 1.6, 112.0, 115.0), FWD, DARK)
    part("aero_panel", (cx - 0.125, cx + 0.125, YC - 4.3, YC + 4.3, NAC_Z0 + 1.0, 88.0),
         ([0, 1, 0], [1, 0, 0], [0, 0, -1]), DARK)

# The swivelling nozzles: each a round can on a servo on the bulkhead,
# turning about a crosswise axis. They are for show: the engines' push is
# all on the nacelles (on a light can, near the game's top speed the speed
# limit would clip each tick's push to it), with hidden thrusters turning it
# up and down as the nozzles show.
NOZ_R = 4.6
NOZ_Z0, NOZ_Z1 = 47.0, 57.0
for s in SIDES:
    cx = X0 + s * NAC_DX
    box_((cx - 1.5, cx + 0.7, YC - 1.5, YC + 1.5, 59.0, NAC_Z0), DARK)
    servo = part("servo", (cx - 1.5, cx + 1.5, YC - 1.5, YC + 1.5, 56.5, 59.0),
                 ([0, 0, 1], [1, 0, 0], [0, 1, 0]), DARK,
                 settings={"default_angle": 0.0, "positive_angle": VEC[1] + 5.0, "negative_angle": -VEC[1] - 5.0,
                           "speed": 150.0, "easing": 1500.0, "max_torque": 8000000.0,
                           "when_idle": "Return to default angle"})
    NOZZLES.append(servo)
    box_((cx + 1.5, cx + 3.5, YC - 2.5, YC + 2.5, 55.5, 59.0), DARK)
    along("cylinder", (cx - 4.0, cx + 4.0, YC - 4.0, YC + 4.0, 54.0, 55.5), FWD, "#1a1110")
    along("pipe", (cx - NOZ_R, cx + NOZ_R, YC - NOZ_R, YC + NOZ_R, NOZ_Z0, NOZ_Z1), FWD, GREY)
    along("cylinder", (cx - 4.0, cx + 4.0, YC - 4.0, YC + 4.0, 52.7, 53.0), FWD, ENGINE)
    LZ0, LZ1 = 52.58, 52.7
    LIGHTS_CORE.append(part("light_panel", (cx - 1.0, cx + 1.0, YC - 1.0, YC + 1.0, LZ0, LZ1),
                            ([1, 0, 0], [0, 0, -1], [0, 1, 0]), ENGINE,
                            settings={"color": "#ffd36a", "brightness": 5.0}))
    for (qx0, qx1, qy0, qy1) in [(-2.9, -1.0, -1.0, 1.0), (1.0, 2.9, -1.0, 1.0),
                                 (-1.0, 1.0, 1.0, 2.9), (-1.0, 1.0, -2.9, -1.0)]:
        LIGHTS_RING.append(part("light_panel", (cx + qx0, cx + qx1, YC + qy0, YC + qy1, LZ0, LZ1),
                                ([1, 0, 0], [0, 0, -1], [0, 1, 0]), ENGINE,
                                settings={"color": "#ff5a14", "brightness": 3.0}))
    for (fx, fy) in [(1, 1), (1, -1), (-1, 1), (-1, -1)]:
        xa, xb = sorted((cx + fx * 1.0, cx + fx * 2.6))
        ya, yb = sorted((YC + fy * 1.0, YC + fy * 2.6))
        LIGHTS_RING.append(part("light_panel", (xa, xb, ya, yb, LZ0, LZ1), ([1, 0, 0], [0, 0, -1], [0, 1, 0]),
                                ENGINE, settings={"color": "#ff5a14", "brightness": 1.5}))

SKIN_FROM = len(b.parts)
# ---------------------------------------------------------------------------
# Canards: small flat all-moving foreplanes beside the cockpit, each on a
# servo in the side of the fuselage turning about a crosswise axis. A swept
# leading edge and a short straight tip.
CANARDS = {}
CAN_Y = FY + 2.5         # above the chines and the fairings
CAN_TE, CAN_LE_ROOT, CAN_LE_TIP = 134.0, 146.0, 137.0
CAN_ROOT, CAN_TIP = 5.0, 13.0
for s in SIDES:
    servo = part("servo", side_box(s, 3.4, CAN_ROOT, CAN_Y - 0.8, CAN_Y + 0.8, 139.7, 141.3),
                 ([0, 0, 1], [s, 0, 0], [0, s, 0]), DARK,
                 settings={"default_angle": 0.0, "positive_angle": CANARD[1] + 5.0,
                           "negative_angle": -CANARD[1] - 5.0, "speed": 200.0, "easing": 2000.0,
                           "max_torque": 3000000.0, "when_idle": "Return to default angle"})
    CANARDS[s] = servo
    box_(side_box(s, CAN_ROOT, CAN_TIP, CAN_Y - 0.3, CAN_Y + 0.3, CAN_TE, CAN_LE_TIP), BODY, ptype="aero_panel")
    tri_panel(side_box(s, CAN_ROOT, CAN_TIP, CAN_Y - 0.3, CAN_Y + 0.3, CAN_LE_TIP, CAN_LE_ROOT), (s, 0, 0), FWD, BODY)

# Tail fins: two small delta fins on top of the engines at the back, canted
# 45 degrees inward. Each turns as a whole on a servo with an upright axis,
# a rudder. Built in strips up its height, each strip a parallelogram in
# section (two thin wedges) with a swept leading edge ahead of it; inside
# each a thin flat level panel and a thin upright one, as only flat panels
# lift (the level ones lift like a tailplane, the upright ones push sideways).
FINS = {}
FIN_TE, FIN_LE_ROOT, FIN_LE_TIP = 61.0, 84.0, 66.0
FIN_SPAN = 11.0
FIN_STRIPS = 13
FIN_AXIS_Z = 72.0
NAC_TOP = YC + NAC_R
FIN_Y0 = NAC_TOP + 1.3
FIN_M0 = NAC_DX + 0.3    # the plate's middle at the first strip's half height, out from the centreline
fd = FIN_SPAN * math.sin(math.radians(45.0)) / FIN_STRIPS     # each strip's height = its lean
fin_top = FIN_Y0 + FIN_STRIPS * fd


def fin_le(y):
    return FIN_LE_ROOT - (y - FIN_Y0) * (FIN_LE_ROOT - FIN_LE_TIP) / (fin_top - FIN_Y0)


for s in SIDES:
    servo = part("servo", side_box(s, NAC_DX - 0.8, NAC_DX + 0.8, NAC_TOP - 0.5, NAC_TOP + 1.1,
                                   FIN_AXIS_Z - 0.8, FIN_AXIS_Z + 0.8), IDENT, DARK,
                 settings={"default_angle": 0.0, "positive_angle": RUDDER[1] + 5.0,
                           "negative_angle": -RUDDER[1] - 5.0, "speed": 150.0, "easing": 1500.0,
                           "max_torque": 3000000.0, "when_idle": "Return to default angle"})
    FINS[s] = servo
    box_(side_box(s, NAC_DX - 1.6, NAC_DX + 1.6, NAC_TOP + 1.1, NAC_TOP + 1.9, FIN_AXIS_Z - 5.0, FIN_AXIS_Z + 5.0),
         DARK)     # hub
    for k in range(FIN_STRIPS):
        yb, yt = snap(FIN_Y0 + k * fd), snap(FIN_Y0 + (k + 1) * fd)
        m = FIN_M0 - k * fd                      # the plate's middle at this strip's half height
        le_top, le_bottom = snap(fin_le(FIN_Y0 + (k + 1) * fd)), snap(fin_le(FIN_Y0 + k * fd))
        x_in, x_mid, x_out = snap(m - fd), snap(m), snap(m + fd)
        # Outer half: right angle at the bottom, legs out and up.
        flat_tri(side_box(s, x_mid, x_out, yb, yt, FIN_TE, le_top), (s, 0, 0), UP, BODY)
        # Inner half: right angle at the top, legs in and down.
        flat_tri(side_box(s, x_in, x_mid, yb, yt, FIN_TE, le_top), (-s, 0, 0), DOWN, BODY)
        # The swept leading edge.
        flat_tri(side_box(s, snap(m - 0.5 * fd), snap(m + 0.5 * fd), yb, yt, le_top, le_bottom), FWD, UP, BODY)
        # The flat panels inside: level, and upright.
        ym = (yb + yt) / 2
        box_(side_box(s, snap(m - 0.4 * fd), snap(m + 0.4 * fd), ym - 0.05, ym + 0.05, FIN_TE, le_top), BODY,
             ptype="aero_panel")
        part("aero_panel", side_box(s, snap(m - 0.05), snap(m + 0.05), snap(yb + 0.25 * fd), snap(yt - 0.25 * fd),
                                    FIN_TE, le_top), ([0, 1, 0], [1, 0, 0], [0, 0, -1]), BODY)

# ---------------------------------------------------------------------------
# Wings: swept forward off the engines' outer sides. Thin flat panels; the
# trailing edge in four flaperons, each split (a top and a bottom panel on
# door hinge servos) so they also open both ways as air brakes and drag
# rudders. The trailing edge sweeps forward, so each flaperon's hinge is a
# step ahead of the last, and each tapers to the trailing edge.
WY0, WY1 = YC - 0.3, YC + 0.3
WING_ROOT = NAC_DX + 2.0                  # inside the nacelle, for a deep joint
NAC_OUT = NAC_DX + NAC_R                  # 22.5
TIP = 50.0
LE_ROOT, LE_TIP = 108.0, 118.0
TE_ROOT, TE_TIP = 70.0, 105.0
FLAP_MIN = 3.0
SEGMENTS = 4
SURFACES = {}    # (side, segment, "top"/"bottom") -> servo index


def le_at(dx):
    return LE_ROOT + (dx - NAC_OUT) * (LE_TIP - LE_ROOT) / (TIP - NAC_OUT)


def te_at(dx):
    return TE_ROOT + (dx - NAC_OUT) * (TE_TIP - TE_ROOT) / (TIP - NAC_OUT)


def flaperon(s, i, a, c, hinge):
    """A split flaperon from dx a to c: the door hinge servos in the step at
    `hinge`, the panels behind them back to the swept trailing edge."""
    mid = (WY0 + WY1) / 2
    settings = {"default_angle": 0.0, "positive_angle": 70.0, "negative_angle": -70.0,
                "speed": 220.0, "easing": 2000.0, "max_torque": 5000000.0,
                "when_idle": "Return to default angle"}
    a_, c_ = snap(a + 0.05), snap(c - 0.05)
    top = part("door_hinge_servo", side_box(s, a_, c_, mid, WY1, hinge - 1.0, hinge), TOP_AXES, DARK,
               settings=dict(settings))
    bottom = part("door_hinge_servo", side_box(s, a_, c_, WY0, mid, hinge - 1.0, hinge), BOTTOM_AXES, DARK,
                  settings=dict(settings))
    t = 0.2
    te_a, te_c = snap(te_at(a_)), snap(te_at(c))
    for (y0, y1) in [(WY1 - t, WY1), (WY0, WY0 + t)]:
        box_(side_box(s, a_, c_, y0, y1, te_c, hinge - 1.0), BODY, ptype="aero_panel")
        tri_panel(side_box(s, a_, c_, y0, y1, te_a, te_c), (s, 0, 0), AFT, BODY)
    SURFACES[(s, i, "top")] = top
    SURFACES[(s, i, "bottom")] = bottom


TIPS = {}
edges = [snap(NAC_OUT + (TIP - NAC_OUT) * k / SEGMENTS) for k in range(SEGMENTS + 1)]
HINGES = []
for i in range(SEGMENTS):
    HINGES.append(snap(te_at(edges[i + 1]) + FLAP_MIN + 1.0))
for s in SIDES:
    for i in range(SEGMENTS):
        a, c = edges[i], edges[i + 1]
        hinge = HINGES[i]
        le_a, le_c = snap(le_at(a)), snap(le_at(c))
        box_(side_box(s, a, c, WY0, WY1, hinge, le_a), BODY, ptype="aero_panel")
        tri_panel(side_box(s, a, c, WY0, WY1, le_a, le_c), (-s, 0, 0), FWD, BODY)
        flaperon(s, i, a, c, hinge)
    # Into the nacelle.
    box_(side_box(s, WING_ROOT, NAC_OUT, WY0, WY1, HINGES[0], LE_ROOT), BODY, ptype="aero_panel")
    # Navigation light on each tip: red on the left, green on the right.
    TIPS[s] = part("light_panel", side_box(s, TIP, TIP + 0.125, YC - 0.25, YC + 0.25, 108.0, 110.0),
                   ([0, 0, 1], [s, 0, 0], [0, s, 0]), "#ff2222" if s > 0 else "#22ff44",
                   settings={"color": "#ff2222" if s > 0 else "#22ff44", "brightness": 2.0})

# Living skin on the canards, fins and wings (the flaperons too): the same
# panels, which keep their lift far past the stall.
if True:
    for p_ in b.parts[SKIN_FROM:]:
        if p_["type"] in ("aero_panel", "aero_panel_triangle"):
            p_["type"] = p_["type"].replace("aero_panel", "aero_panel_skin", 1) \
                if p_["type"] == "aero_panel" else "aero_panel_triangle_skin"

# ---------------------------------------------------------------------------
# Landing gear. The nose leg swings back into its well on a hinge servo
# (build_kit.nose_gear); the main legs swing forward into theirs on servos,
# each wheel turning into a slot beside the missile bay.
GEAR_PISTONS, MAIN_SERVOS = [], []
NB = FY - FR             # the belly under the nose
NOSE_GEAR = build_kit.nose_gear(
    b, x0=X0, z_hinge=NOSE_Z, y_hinge=NG_HINGE_Y, wheel_d=NW_D, wheel_w=NW_W, wheel_dx=NW_DX, belly=NB,
    roof=NG_ROOF, well_w=NG_W, fold=1, hinge_size=NG_HS, steer_size=1.2, skin=SKIN, material="steel",
    leg_color=METAL, servo_color=GREY, door_color=BODY, steer_torque=300000.0, well_material=MAT)
assert abs(NOSE_GEAR["well"][2] - NOSE_WELL[0]) < 0.02 and abs(NOSE_GEAR["well"][3] - NOSE_WELL[1]) < 0.02, \
    (NOSE_GEAR["well"], NOSE_WELL)
NOSE_STEER = NOSE_GEAR["steer"]

for s in SIDES:
    sx0, sx1 = BAY_DX[1] + 0.5, BAY_DX[1] + 2.1          # servo, out from the centreline
    servo = part("servo", side_box(s, sx0, sx1, HINGE_Y - 0.8, HINGE_Y + 0.8, MAIN_Z - 0.8, MAIN_Z + 0.8),
                 ([0, 0, s], [s, 0, 0], [0, 1, 0]), GREY, material="steel",
                 settings={"default_angle": 0.0, "positive_angle": -90.0 * s, "negative_angle": 0.0,
                           "speed": 60.0, "easing": 160.0, "max_torque": 3000000.0,
                           "when_idle": "Return to default angle"})
    MAIN_SERVOS.append(servo)
    axle_y = MW_D / 2
    leg0 = sx1
    box_(side_box(s, leg0, leg0 + 0.8, axle_y - 0.6, HINGE_Y + 0.8, MAIN_Z - 0.4, MAIN_Z + 0.4), METAL,
         material="steel")
    box_(side_box(s, leg0 + 0.8, WHEEL_DX[0], axle_y - 0.6, axle_y + 0.6, MAIN_Z - 0.5, MAIN_Z + 0.5), METAL,
         material="steel")
    part("wheel", side_box(s, WHEEL_DX[0], WHEEL_DX[1], 0.0, MW_D, MAIN_Z - MW_D / 2, MAIN_Z + MW_D / 2),
         IDENT, "#151515", material="aluminum", settings={"free_spinning": True, "friction": 20.0})

# ---------------------------------------------------------------------------
# Sensors in the spine; the height finder in the bottom of the left nacelle,
# where nothing the plane fires passes under it. The accelerometer is an
# impact detector set never to go off.
ATT = part("attitude_sensor", (X0 - 0.5, X0 + 0.5, TOPY + 0.5, TOPY + 1.5, 110.0, 111.0), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK)
SPEED = part("speed_sensor", (X0 - 0.5, X0 + 0.5, TOPY + 0.5, TOPY + 1.5, 112.0, 113.0), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK)
ACCEL = part("impact_detector", (X0 - 0.5, X0 + 0.5, TOPY + 0.5, TOPY + 1.5, 114.0, 115.0), IDENT, DARK,
             settings={"threshold": 100000.0, "pulse": 0.1})
DIST = part("distance_sensor", side_box(1, NAC_DX - 0.5, NAC_DX + 0.5, YC - NAC_R, YC - NAC_R + 0.5, 90.0, 91.0),
            ([1, 0, 0], [0, 0, -1], [0, 1, 0]), DARK, settings={"range": 3000.0})
ALT = part("altitude_sensor", (X0 - 0.5, X0 + 0.5, TOPY + 0.5, TOPY + 1.5, 116.0, 117.0), IDENT, DARK)
BEACON = part("light_panel", (X0 - 0.5, X0 + 0.5, SPINE_Y - 0.1, SPINE_Y + 0.025, 100.0, 101.0), IDENT, "#ff1010",
              settings={"color": "#ff1010", "brightness": 3.0})

# ---------------------------------------------------------------------------
# A weigh-in (overlaps counted twice), for the engines' height and for
# tuning: the weight, where its centre is, and where the lift centres.
FILL = {"wedge": 0.5, "corner_wedge": 1 / 6, "cylinder": 0.785, "cone": 0.262, "pipe": 0.283,
        "half_cylinder": 0.785, "half_cone": 0.262, "half_frustum": 0.458, "rounded_wedge": 0.524,
        "curved_wedge": 0.667, "convex_curve": 0.785, "aero_panel_triangle": 0.5,
        "aero_panel_triangle_dragless": 0.5, "servo": 0.5, "door_hinge_servo": 0.5, "piston": 0.5,
        "wheel": 0.5, "light_panel": 0.5, "impact_detector": 0.4, "explosive_block": 0.8, "reload_gate": 0.8,
        "ladder": 0.3, "seat": 0.4, "attitude_sensor": 0.3, "speed_sensor": 0.3, "distance_sensor": 0.3,
        "seeker": 0.4, "thruster": 0.4, "solid_rocket": 0.5, "aero_panel_triangle_skin": 0.5,
        "radar": 0.45, "countermeasures": 0.6, "ecm_pod": 0.5, "stealth_system": 0.5}
LOGIC = {"gamepad_input", "input_block", "number_gate", "boolean_gate", "pid_controller", "pwm_generator",
         "camera", "hud_indicator", "mouse_click"}
DENSITY = {MAT: DENSITY_ALLOY, "aluminum": 2700.0, "steel": 7850.0, "plastic": 1050.0}


def weigh(parts, payload=True):
    mass = mx = my = mz = 0.0
    area = az = 0.0
    for p_ in parts:
        if p_["type"] in LOGIC:
            continue
        if not payload and p_["material"] == "aluminum":
            continue
        sx, sy, sz = p_["size"]
        m = sx * sy * sz / 64.0 * FILL.get(p_["type"], 1.0) * DENSITY.get(p_["material"], 1000.0)
        mass += m
        mx += m * p_["pos"][0]
        my += m * p_["pos"][1]
        mz += m * p_["pos"][2]
        if p_["type"].startswith("aero_panel") and abs(p_["y_axis"][1]) > 0.5:
            a = sx * sz / 16.0 * (0.5 if "triangle" in p_["type"] else 1.0)
            z = p_["pos"][2]
            if "triangle" in p_["type"]:
                z += p_["z_axis"][2] * sz / 6.0 * -1.0
            area += a
            az += a * z
    return mass, (mx / mass, my / mass, mz / mass), (az / area if area else 0.0), area


AIR_MASS, AIR_CG, LIFT_Z, AREA = weigh(b.parts)
# The engines push along a line through the centre of mass, so full
# afterburner doesn't pitch the nose.
TY = 12.3 + LIFT         # measured in the game: the whole jet's centre of mass height
WEIGHT = (AIR_MASS + 500.0) * 9.81      # with the engines' own weight, roughly
ALPHA_SHARE = max(0.0, (ALPHA_TW * WEIGHT - 2.0 * DRY) / (2.0 * BURN))

# Each engine: the dry thrust and the afterburner on the bulkhead, and behind
# them the hidden thrusters that vectoring and yaw push with.
THRUST, BURNERS, VERTS, YAWS, REVS = {}, {}, {}, {}, {}
for s in SIDES:
    cx = X0 + s * NAC_DX
    z = NAC_Z0 + 1.0
    THRUST[s] = part("thruster", (cx - 3.0, cx + 3.0, TY - 3.0, TY + 3.0, z, z + 2.0),
                     ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), ENGINE, settings={"thrust": DRY, "ideal": True})
    BURNERS[s] = part("thruster", (cx - 3.0, cx + 3.0, TY - 3.0, TY + 3.0, z + 2.0, z + 4.0),
                      ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), ENGINE, settings={"thrust": BURN, "ideal": True})
    # Positive throttle pushes the tail down (the nose up).
    VERTS[s] = part("thruster", (cx - 1.0, cx + 1.0, TY - 0.5, TY + 0.5, z + 4.0, z + 6.0),
                    ([-1, 0, 0], [0, 0, 1], [0, 1, 0]), ENGINE, settings={"thrust": VERT_RATING, "ideal": True})
    # Positive throttle pushes the tail to the left (+X): the nose right.
    YAWS[s] = part("thruster", (cx - 0.5, cx + 0.5, TY - 1.0, TY + 1.0, z + 6.0, z + 8.0),
                   ([0, 0, 1], [0, 1, 0], [-1, 0, 0]), ENGINE, settings={"thrust": SIDE_RATING, "ideal": True})
    # The air brake's reverse thrust: pushes the jet back along its axis.
    REVS[s] = part("thruster", (cx - 1.5, cx + 1.5, TY - 1.5, TY + 1.5, z + 8.0, z + 10.0),
                   ([1, 0, 0], [0, 1, 0], [0, 0, 1]), ENGINE, settings={"thrust": REV_RATING, "ideal": True})

# ---------------------------------------------------------------------------
# Controls. Each reads the controller and its keyboard twin together.
pad_pitch = pad("Left stick Y (up +)", curve=1.6, deadzone=0.1)
key_pitch = key("W", second="S")
pitch_in = gate("Add", V(pad_pitch), V(key_pitch))
pad_roll = pad("Left stick X (right +)", curve=1.6, deadzone=0.1)
key_roll = key("D", second="A")
roll_in = gate("Add", V(pad_roll), V(key_roll))
pad_yaw = pad("D-pad right", second="D-pad left")
key_yaw = key("X", second="Z")
yaw_in = gate("Add", V(pad_yaw), V(key_yaw))

# Throttle: the right trigger, M for cruise, K for full power. Once that is
# all the way in, the left trigger (or Shift) lights the afterburners on top.
pad_rt = pad("RT / R2 trigger", deadzone=0.05)
key_k = key("K")
key_m = key("M", mode="Toggle")
cruise = gate("Multiply", V(key_m), value=0.55)
t1 = gate("Max", V(pad_rt), R(cruise))
throttle_ask = gate("Max", R(t1), V(key_k))
# The air brake: B (or D-pad down, or Q), held. The throttle drops to idle
# while it is held.
brake_on = bgate("OR", P(pad("B / Circle")), P(pad("D-pad down")))
brake_on = bgate("OR", (brake_on, "result"), P(key("Q")))
not_braking = bgate("NOT", (brake_on, "result"))
throttle = gate("Multiply", R(throttle_ask), (not_braking, "result"))
engines_on = gate("Compare", R(throttle), value=0.02)
full_power = gate("Compare", R(throttle), value=0.97)
pad_lt = pad("LT / L2 trigger", deadzone=0.05)
key_shift = key("Shift")
burn_ask = gate("Max", V(pad_lt), V(key_shift))
burn_wanted = gate("Multiply", R(burn_ask), T(full_power))

# Hyper mode: on while the throttle and the afterburner are both all the way
# in, or switched on and off with LB (or H). Its limits blend in over a
# quarter of a second.
pad_lb = pad("LB / L1", mode="Toggle")
key_h = key("H", mode="Toggle")
hyper_switch = bgate("XOR", P(pad_lb), P(key_h))
burn_full = gate("Compare", R(burn_wanted), value=0.9)
hyper_auto = bgate("AND", T(full_power), T(burn_full))
hyper = bgate("OR", (hyper_switch, "result"), (hyper_auto, "result"))
hyper_n = gate("Multiply", (hyper, "result"), value=1.0)
hb = lag(R(hyper_n), 4.0)
b.link(HYPER_LIGHT, "on", hyper, "result")

# Decoupled flight: L3 (or V) switches it on and off. It blends in and out
# over about a third of a second.
dc_pad = pad("Left stick click (L3)", mode="Toggle")
dc_key = key("V", mode="Toggle")
decoupled = bgate("XOR", P(dc_pad), P(dc_key))
dc_n = gate("Multiply", (decoupled, "result"), value=1.0)
db = lag(R(dc_n), 3.0)
b.link(DC_LIGHT, "on", decoupled, "result")


def blend(pair):
    """normal + hb x (hyper - normal), as a gate."""
    n, h = pair
    part_ = gate("Multiply", O(hb), value=h - n)
    return gate("Add", R(part_), value=n)


# Speed, height and the airflow.
v_floor = gate("Max", (SPEED, "speed"), value=60.0)
v2 = gate("Multiply", (SPEED, "speed"), (SPEED, "speed"))
fwd_floor = gate("Max", (SPEED, "forward"), value=30.0)
aoa_raw = gate("Divide", (SPEED, "upward"), R(fwd_floor))
aoa = gate("Multiply", R(aoa_raw), value=-57.2958)              # degrees, nose above the flight path +
# How far past about 30 degrees the air meets it (from any side, or from
# behind): above zero, far past the stall.
up_abs = gate("Absolute value", (SPEED, "upward"))
side_abs = gate("Absolute value", (SPEED, "sideways"))
across = gate("Add", R(up_abs), R(side_abs))
fwd_part = gate("Multiply", (SPEED, "forward"), value=0.577)
off_raw = gate("Subtract", R(across), R(fwd_part))
v_any = gate("Max", (SPEED, "speed"), value=30.0)
off_flow = gate("Divide", R(off_raw), R(v_any))

# The air's thickness, from the height: exp(-h / 8500 m) as (1 - h/272000)^32.
h_frac = gate("Multiply", (ALT, "altitude"), value=-1.0 / (32.0 * 8500.0))
sig = gate("Add", R(h_frac), value=1.0)
sig = gate("Max", R(sig), value=0.0)
for _ in range(5):
    sig = gate("Multiply", R(sig), R(sig))
q_est = gate("Multiply", R(v2), R(sig))                         # 1/2 rho v^2 over 1/2 rho0, in m^2/s^2
q_floor = gate("Max", R(q_est), value=1.0)

# Gain schedule: the thicker and faster the air, the less surface a turn
# rate takes. 120/v at low speed, then by the dynamic pressure.
k_const = gate("Constant", value=120.0 * SCHED)
sched_slow = gate("Divide", R(k_const), R(v_floor))
sched_slow = gate("Min", R(sched_slow), value=1.3 * SCHED)
k2_const = gate("Constant", value=50000.0 * SCHED)
sched_fast = gate("Divide", R(k2_const), R(q_floor))
sched = gate("Min", R(sched_slow), R(sched_fast))
# Below about 25 m/s, and on the ground, the sticks move the surfaces
# straight; the stability system has it all by 55 m/s and once the wheels
# are a couple of metres off (the distance sensor reads 1 m on the ground),
# so the climb-out is flown on the rate controller, not on raw surfaces.
v_over = gate("Subtract", (SPEED, "speed"), value=25.0)
v_share = gate("Multiply", R(v_over), value=1.0 / 30.0)
v_fade = gate("Clamp", R(v_share), value=1.0)
h_over = gate("Subtract", (DIST, "distance"), value=1.5)
h_share = gate("Multiply", R(h_over), value=1.0 / 2.0)
h_fade = gate("Clamp", R(h_share), value=1.0)
fade = gate("Min", R(v_fade), R(h_fade))
one = gate("Constant", value=1.0)
unfade = gate("Subtract", R(one), R(fade))
not_db = gate("Subtract", R(one), O(db))     # 1 in normal flight, 0 decoupled
dc_fly = gate("Multiply", O(db), R(fade))    # decoupled, and only once flying


def dc_blend(src, decoupled_value):
    """src in normal flight, eased to decoupled_value in decoupled flight."""
    gap = gate("Subtract", R(gate("Constant", value=decoupled_value)), R(src))
    return gate("Add", R(src), R(gate("Multiply", R(gap), O(db))))


def gain(k):
    """1 in normal flight, k when decoupled and flying."""
    return gate("Add", R(gate("Multiply", R(dc_fly), value=k - 1.0)), value=1.0)



def stability_axis(stick, rate_limit, measured, pid_settings, direct_gain, extra=None, share=None):
    """Rate command, attitude hold for one axis; the stick moves the
    surfaces straight at low speed. Returns (the surfaces' command in
    degrees, the vectoring's command in the same units, unscheduled)."""
    own = fade if share is None else share[0]
    own_un = unfade if share is None else share[1]
    cmd = gate("Multiply", R(stick), R(rate_limit))
    if extra is not None:
        cmd = gate("Add", R(cmd), R(extra))
    err = gate("Subtract", R(cmd), measured)
    err_f = gate("Multiply", R(err), R(own))
    setpoint = gate("Add", measured, R(err_f))
    pid = logic("pid_controller", pid_settings, {"setpoint": R(setpoint), "measurement": measured})
    flying = gate("Multiply", O(pid), R(sched))
    direct = gate("Multiply", R(stick), value=direct_gain)
    direct_f = gate("Multiply", R(direct), R(own_un))
    surfaces = gate("Add", R(flying), R(direct_f))
    vec_fly = gate("Multiply", O(pid), R(own))
    vectoring = gate("Add", R(vec_fly), R(direct_f))
    return surfaces, vectoring, pid


# Pitch: a rate the stick asks for, no more than the g limit allows; in
# normal mode eased off past AOA_LIMIT degrees of angle of attack.
g_lim = blend(PITCH_G)
g_lim_k = gate("Multiply", R(g_lim), value=9.81 * 57.2958)
g_rate = gate("Divide", R(g_lim_k), R(v_floor))
r_lim = blend(PITCH_RATE)
# In hyper mode, slow, the g limit no longer holds the nose: below about
# 140 m/s it pitches as fast as the stick asks (past the stall the flight
# path hardly turns, so the g stays low), blending back to the g limit by
# 180 m/s.
slow = gate("Multiply", (SPEED, "speed"), value=-1.0 / 40.0)
slow = gate("Add", R(slow), value=180.0 / 40.0)
slow = gate("Clamp", R(slow), value=1.0)
slow_rate = gate("Multiply", R(slow), O(hb))
slow_rate = gate("Multiply", R(slow_rate), value=PITCH_RATE[1])
pitch_rate = gate("Max", R(g_rate), R(slow_rate))
pitch_rate = gate("Min", R(pitch_rate), R(r_lim))
# Decoupled, the stick turns the nose at its own rate, past the g limit (the
# flight path hardly turns as the nose swings) but not past G_PULL.
pitch_rate = dc_blend(pitch_rate, DC_RATE["pitch"])
# And whatever the speed, past G_PULL on the accelerometer the stick's ask
# is cut back, to nothing by G_PULL + 3.
g_meas = gate("Subtract", (ACCEL, "acceleration"), value=G_PULL)
g_meas = gate("Multiply", R(g_meas), value=1.0 / 3.0)
g_meas = gate("Clamp", R(g_meas), value=1.0)
g_keep = gate("Subtract", R(one), R(g_meas))
pitch_rate = gate("Multiply", R(pitch_rate), R(g_keep))
# In a level turn the nose has to come round as well as across: the pitch
# rate a turn takes (yaw rate times the tangent of the bank) is added, so let
# go in a bank it holds its height.
bank = gate("Multiply", (ATT, "roll"), value=1.0 / 57.2958)
bank_sq = gate("Multiply", R(bank), R(bank))
bank_f = gate("Multiply", R(bank_sq), value=1.0 / 3.0)
bank_f1 = gate("Add", R(bank_f), value=1.0)
bank_tan = gate("Multiply", R(bank), R(bank_f1))
bank_tan = sym_clamp(bank_tan, 1.73)
turn_pitch = gate("Multiply", R(bank_tan), (ATT, "yaw_rate"))
normal_share = gate("Subtract", R(one), O(hb))
aoa_over = gate("Subtract", R(aoa), value=AOA_LIMIT)
aoa_over = gate("Max", R(aoa_over), value=0.0)
aoa_under = gate("Add", R(aoa), value=12.0)
aoa_under = gate("Min", R(aoa_under), value=0.0)
aoa_push = gate("Add", R(aoa_over), R(aoa_under))
aoa_guard = gate("Multiply", R(aoa_push), value=-6.0)
aoa_guard = gate("Multiply", R(aoa_guard), R(normal_share))
aoa_guard = gate("Multiply", R(aoa_guard), R(fade))
pitch_extra = gate("Add", R(turn_pitch), R(aoa_guard))
pitch_extra = gate("Multiply", R(pitch_extra), R(not_db))   # decoupled: no turn help, no AoA guard
P_raw, PV_raw, P_PID = stability_axis(pitch_in, pitch_rate, (ATT, "pitch_rate"),
                                      {"kp": 2.5, "ki": 1.5, "kd": 0.0, "output_min": -400.0, "output_max": 400.0},
                                      30.0, extra=pitch_extra)
# On the runway, past 9 degrees nose up the stick is eased off, 15 degrees
# of flaperon for every degree more: the nozzles touch the runway at about 10.
over_eight = gate("Subtract", (ATT, "pitch"), value=9.0)
over_pos = gate("Max", R(over_eight), value=0.0)
guard_full = gate("Multiply", R(over_pos), value=15.0)
# Only while the wheels are on the runway (the distance sensor reads 1 m
# there): gone by 2.5, a metre or so up, so a steep climb-out isn't held down.
low_g = gate("Subtract", (DIST, "distance"), value=2.5)
low_g = gate("Multiply", R(low_g), value=-1.0)
low_g = gate("Clamp", R(low_g), value=1.0)
guard = gate("Multiply", R(guard_full), R(low_g))
P_ = gate("Subtract", R(P_raw), R(guard))
PV_ = gate("Subtract", R(PV_raw), R(guard))
# Roll: fast, less so when fast.
roll_cap = gate("Constant", value=90000.0)
roll_fast = gate("Divide", R(roll_cap), R(v_floor))
roll_lim = blend(ROLL_RATE)
roll_rate = gate("Min", R(roll_fast), R(roll_lim))
roll_rate = dc_blend(roll_rate, DC_RATE["roll"])
R_, RV_, R_PID = stability_axis(roll_in, roll_rate, (ATT, "roll_rate"),
                                {"kp": 1.0, "ki": 0.6, "kd": 0.0, "output_min": -400.0, "output_max": 400.0}, 30.0)
# Yaw: the D-pad asks for a turn; the sideslip asks for a turn into the
# airflow, as fins would. Vectoring sideways, the engines against each
# other, and the drag of the split flaperons do it.
yaw_g = blend(YAW_G)
yaw_g_k = gate("Multiply", R(yaw_g), value=9.81 * 57.2958)
side_rate = gate("Divide", R(yaw_g_k), R(v_floor))
yaw_lim = blend(YAW_RATE)
yaw_rate = gate("Min", R(side_rate), R(yaw_lim))
yaw_rate = dc_blend(yaw_rate, DC_RATE["yaw"])
slip = gate("Divide", (SPEED, "sideways"), R(fwd_floor))
slip_deg = gate("Multiply", R(slip), value=57.2958 * 2.0)
slip_lim = sym_clamp(slip_deg, 12.0)
slip_cmd = gate("Multiply", R(slip_lim), R(h_fade))
slip_cmd = gate("Multiply", R(slip_cmd), R(normal_share))
slip_cmd = gate("Multiply", R(slip_cmd), R(not_db))       # decoupled: no turning into the airflow
v_unfade = gate("Subtract", R(one), R(v_fade))
Y_, YV_, Y_PID = stability_axis(yaw_in, yaw_rate, (ATT, "yaw_rate"),
                                {"kp": 4.0, "ki": 1.0, "kd": 0.0, "output_min": -40.0, "output_max": 40.0}, 30.0,
                                extra=slip_cmd, share=(v_fade, v_unfade))

# ---------------------------------------------------------------------------
# Engines.
# The afterburners: no more than the push that keeps it under A_MAX along
# its path; held to ALPHA_TW times its weight far past
# the stall; easing off in the last few m/s short of the game's top speed.
# They light up and die away over a second or two.
top_k = gate("Constant", value=TOP_SPEED + 2.0)
top_room = gate("Subtract", R(top_k), (SPEED, "speed"))
top_share = gate("Multiply", R(top_room), value=1.0 / 6.0)
top_cap = gate("Clamp", R(top_share), value=1.0)
off_k = gate("Constant", value=0.1)
off_lo = gate("Constant", value=-0.1)
alpha_map = gate("Map range", R(off_flow), R(off_lo), R(off_k))
alpha_map = gate("Clamp", R(alpha_map), value=1.0)
alpha_cut = gate("Multiply", R(alpha_map), value=1.0 - ALPHA_SHARE)
alpha_cap = gate("Subtract", R(one), R(alpha_cut))
burn_target = gate("Min", R(burn_wanted), R(top_cap))
burn_target = gate("Min", R(burn_target), R(alpha_cap))
# Acceleration along the path (the speed's rate), smoothed.
dvdt = logic("pid_controller", {"kp": 0.0, "ki": 0.0, "kd": -1.0, "output_min": -5000.0, "output_max": 5000.0},
             {"measurement": (SPEED, "speed")})
dv_s = lag(O(dvdt), 20.0, -5000.0, 5000.0)
a_over = gate("Subtract", O(dv_s), value=A_MAX)
a_over = gate("Max", R(a_over), value=0.0)
# (No cut on the total g, as on the J-27: at these speeds the drag alone is
# tens of g, so cutting the burners for it would only slow the jet harder.)
a_cut = gate("Multiply", R(a_over), value=0.5)
burn_set = gate("Subtract", R(burn_target), R(a_cut))
burn_lag = lag(R(burn_set), 0.8)
burn = gate("Min", O(burn_lag), R(alpha_cap))
burn = gate("Multiply", R(burn), (not_braking, "result"))   # out at once under the air brake
burning = gate("Compare", R(burn), value=0.002)

# Each side's dry throttle, with the engines against each other for yaw (not
# at taxiing speeds, where the nose wheel steers). Reverse thrust on the
# ground: RB (or N, or R) pushes the jet back in place of the throttle.
diff_raw = gate("Multiply", R(Y_), value=DIFF_THRUST / 40.0)
diff = gate("Multiply", R(diff_raw), R(v_fade))
pad_rb = pad("RB / R1")
key_n = key("N")
rev_ask = bgate("OR", P(pad_rb), P(key_n))
rev_high = gate("Compare", (DIST, "distance"), value=5.0)
rev_low = bgate("NOT", T(rev_high))
reversing = bgate("AND", (rev_ask, "result"), (rev_low, "result"))
not_reversing = bgate("NOT", (reversing, "result"))
rev_part = gate("Multiply", (reversing, "result"), value=-REVERSE)

# Vectoring: the pitch command pushes both tails up or down, the roll
# command each against the other; no more than the engines' push turned
# through the nozzles' limit, which hyper mode opens right out (and the
# runway holds to VEC_GROUND).
vec_deg = blend(VEC)
vec_air = gate("Multiply", R(vec_deg), R(fade))
vec_gnd = gate("Multiply", R(unfade), value=VEC_GROUND)
vec_lim = gate("Add", R(vec_air), R(vec_gnd))
vec_rad = gate("Multiply", R(vec_lim), value=1.0 / 57.2958)
vr2 = gate("Multiply", R(vec_rad), R(vec_rad))
vr2_6 = gate("Multiply", R(vr2), value=-1.0 / 6.0)
vr_f = gate("Add", R(vr2_6), value=1.0)
vec_sin = gate("Multiply", R(vec_rad), R(vr_f))                # sin of the limit
yaw_deg = blend(YAW_VEC)
yaw_rad = gate("Multiply", R(yaw_deg), value=1.0 / 57.2958)
fp = gate("Multiply", R(PV_), value=KV)
fr = gate("Multiply", R(RV_), value=KR)
fy = gate("Multiply", R(YV_), value=KY)
# Decoupled, a full rate error asks for the hidden jets' whole decoupled
# strength (the rate loops' outputs stop at 30, 45 and 40), and that
# strength is there whatever the throttle.
fp = gate("Multiply", R(fp), R(gain(DC_VERT / (30.0 * KV))))
fr = gate("Multiply", R(fr), R(gain(DC_VERT / (45.0 * KR))))
fy = gate("Multiply", R(fy), R(gain(DC_SIDE / (40.0 * KY))))
dc_vert_cap = gate("Multiply", R(dc_fly), value=DC_VERT)
dc_side_cap = gate("Multiply", R(dc_fly), value=DC_SIDE)
SIDE_THR, SIDE_PUSH = {}, {}
for s in SIDES:
    side_thr = gate("Add" if s > 0 else "Subtract", R(throttle), R(diff))
    side_thr = gate("Clamp", R(side_thr), value=1.0)
    SIDE_THR[s] = side_thr
    dry_n = gate("Multiply", R(side_thr), value=DRY)
    wet_n = gate("Multiply", R(burn), value=BURN)
    push = gate("Add", R(dry_n), R(wet_n))           # this engine's push, N
    SIDE_PUSH[s] = push
    # Rolling right lifts the left side: its tail is pushed up.
    f_side = gate("Subtract" if s > 0 else "Add", R(fp), R(fr))
    f_cap = gate("Multiply", R(push), R(vec_sin))
    f_cap = gate("Max", R(f_cap), R(dc_vert_cap))
    f_side = sym_clamp(f_side, f_cap)
    y_cap = gate("Multiply", R(push), R(yaw_rad))
    y_cap = gate("Max", R(y_cap), R(dc_side_cap))
    f_yaw = sym_clamp(fy, y_cap)
    b.link(VERTS[s], "throttle", gate("Multiply", R(f_side), value=1.0 / VERT_RATING), "result")
    b.link(YAWS[s], "throttle", gate("Multiply", R(f_yaw), value=1.0 / SIDE_RATING), "result")
    # What's turned aside is lost along: cos = sqrt(1 - r^2) ~ 1 - r^2/2 - r^4/8.
    push_floor = gate("Max", R(push), value=1.0)
    rp = gate("Divide", R(f_side), R(push_floor))
    ry = gate("Divide", R(f_yaw), R(push_floor))
    rp = sym_clamp(rp, 1.0)
    ry = sym_clamp(ry, 1.0)
    rp2 = gate("Multiply", R(rp), R(rp))
    ry2 = gate("Multiply", R(ry), R(ry))
    r2 = gate("Add", R(rp2), R(ry2))
    r4 = gate("Multiply", R(r2), R(r2))
    c1 = gate("Multiply", R(r2), value=-0.5)
    c2 = gate("Multiply", R(r4), value=-0.125)
    cos_ = gate("Add", R(c1), R(c2))
    cos_ = gate("Add", R(cos_), value=1.0)
    cos_ = gate("Max", R(cos_), value=0.3)
    fwd_part_ = gate("Multiply", R(side_thr), (not_reversing, "result"))
    fwd_part_ = gate("Multiply", R(fwd_part_), R(cos_))
    side_final = gate("Add", R(fwd_part_), R(rev_part))
    side_on = gate("Compare", R(side_thr), value=0.02)
    side_run = bgate("OR", T(side_on), (reversing, "result"))
    b.link(THRUST[s], "throttle", side_final, "result")
    b.link(THRUST[s], "on", side_run, "result")
    burn_cos = gate("Multiply", R(burn), R(cos_))
    b.link(BURNERS[s], "throttle", burn_cos, "result")
    b.link(BURNERS[s], "on", burning, "is_true")
    # The nozzle shows the angle: asin(r) ~ r (1 + r^2/6), in degrees.
    ang_f = gate("Multiply", R(rp2), value=1.0 / 6.0)
    ang_f = gate("Add", R(ang_f), value=1.0)
    ang = gate("Multiply", R(rp), R(ang_f))
    ang = gate("Multiply", R(ang), value=57.2958)
    ang = sym_clamp(ang, vec_lim)
    b.link(NOZZLES[SIDES.index(s)], "angle", ang, "result")

# Landing gear: up by itself climbing past GEAR_UP_AT m above the ground,
# down by itself sinking below GEAR_DOWN_AT. D-pad up (or G) also raises or
# lowers it any time off the ground (on the ground a press does nothing),
# and that holds until the next time the jet climbs or sinks past those
# heights.
pad_gear = pad("D-pad up")
key_gear = key("G")
gear_press = bgate("OR", P(pad_gear), P(key_gear))
tap = bgate("Timer", (gear_press, "result"), seconds=0.15)
airborne = gate("Compare", (DIST, "distance"), value=5.0)
high = gate("Compare", (DIST, "distance"), value=GEAR_UP_AT)
not_low = gate("Compare", (DIST, "distance"), value=GEAR_DOWN_AT)
low = bgate("NOT", T(not_low))
climbed_past = bgate("Timer", T(high), seconds=0.15)
sank_past = bgate("Timer", (low, "result"), seconds=0.15)
gear_up = bgate("Latch")
up_fresh = bgate("Timer", (gear_up, "result"), seconds=0.4)
gear_down_now = bgate("NOT", (gear_up, "result"))
down_fresh = bgate("Timer", (gear_down_now, "result"), seconds=0.4)
can_raise = bgate("AND", (gear_down_now, "result"), T(airborne))
can_raise2 = bgate("AND", (can_raise, "result"), (bgate("NOT", (down_fresh, "result")), "result"))
go_up = bgate("AND", (tap, "result"), (can_raise2, "result"))
can_lower = bgate("AND", (gear_up, "result"), (bgate("NOT", (up_fresh, "result")), "result"))
go_down = bgate("AND", (tap, "result"), (can_lower, "result"))
raise_gear = bgate("OR", (go_up, "result"), (climbed_past, "result"))
lower_gear = bgate("OR", (go_down, "result"), (sank_past, "result"))
b.link(gear_up, "a", raise_gear, "result")
b.link(gear_up, "b", lower_gear, "result")
for p in GEAR_PISTONS:
    b.link(p, "extend", gear_up, "result")
NOSE_GATES = build_kit.nose_gear_logic(b, logic, NOSE_GEAR, (gear_up, "result"))
for sv in MAIN_SERVOS:
    b.link(sv, "go_positive", gear_up, "result")

# ---------------------------------------------------------------------------
# Surfaces.
# Canards: leading edge up for nose up, within the mode's limit.
can_lim = blend(CANARD)
can_cmd = gate("Multiply", R(P_), value=0.8)
can_cmd = sym_clamp(can_cmd, can_lim)
for s in SIDES:
    # Positive turns the leading edge down on the left, up on the right.
    b.link(CANARDS[s], "angle", gate("Multiply", R(can_cmd), value=-float(s)), "result")
# Tail fins: positive swings the trailing edge right, for nose right.
fin_lim = blend(RUDDER)
fin_cmd = sym_clamp(Y_, fin_lim)
for s in SIDES:
    b.link(FINS[s], "angle", fin_cmd, "result")

# Air brake (B, D-pad down or Q, held). Drag grows with the square of the
# speed, so the panels and flaperons open fully only below BRAKE_V_FULL (in
# sea-level air; thinner air opens them more), and less the faster it goes,
# for about BRAKE_A of deceleration from the drag alone; below that speed,
# reverse thrust makes up the rest, and a closer look at the deceleration
# itself trims it. The bottom panels stay shut on the ground, where they
# would hit the runway.
q_b = gate("Max", R(q_est), value=1.0)
# The jet's own drag already gives about BRAKE_A near BRAKE_V_BODY with the
# engines at idle, so the panels open from nothing there, wider the slower it
# goes (a panel's drag goes as sin^2 of its angle, so the angle runs about
# as 1/v), fully near BRAKE_V_FULL. Any deceleration measured past BRAKE_A
# closes them again a little, so the g stays near BRAKE_A whatever the air.
v_b = gate("Max", (SPEED, "speed"), value=1.0)
brake_k = BRAKE_PANEL_K / BRAKE_PANEL
brake_ff = gate("Divide", R(gate("Constant", value=brake_k)), R(v_b))
brake_ff = gate("Subtract", R(brake_ff), value=brake_k / BRAKE_V_BODY)
over_a = gate("Add", O(dv_s), value=BRAKE_A)          # negative when slowing harder than BRAKE_A
over_a = gate("Min", R(over_a), value=0.0)
over_a = gate("Multiply", R(over_a), value=0.02)
brake_ff = gate("Add", R(brake_ff), R(over_a))
brake_ff = gate("Clamp", R(brake_ff), value=1.0)
brake_share = gate("Multiply", R(brake_ff), (brake_on, "result"))
panel_deg = gate("Multiply", R(brake_share), value=-BRAKE_PANEL)
for sv in BRAKES["top"]:
    b.link(sv, "angle", panel_deg, "result")
panel_low = gate("Multiply", R(panel_deg), T(airborne))
for sv in BRAKES["bottom"]:
    b.link(sv, "angle", panel_low, "result")
brake = gate("Multiply", R(brake_share), value=BRAKE_FLAP)
# Reverse thrust: what the drag can't give at this speed (a share of
# BRAKE_A, from the same estimate), and half of any shortfall measured.
drag_share = gate("Multiply", R(q_b), value=1.0 / BRAKE_V_FULL ** 2)
drag_share = gate("Clamp", R(drag_share), value=1.0)
rev_ff = gate("Subtract", R(one), R(drag_share))
rev_ff = gate("Multiply", R(rev_ff), value=BRAKE_A)
short = gate("Add", O(dv_s), value=BRAKE_A)
short = gate("Max", R(short), value=0.0)
short = gate("Multiply", R(short), value=0.5)
rev_a = gate("Add", R(rev_ff), R(short))
rev_thr = gate("Multiply", R(rev_a), value=(WEIGHT / 9.81) / (2.0 * REV_RATING))
rev_thr = gate("Clamp", R(rev_thr), value=1.0)
rev_thr = gate("Multiply", R(rev_thr), (brake_on, "result"))
# Not below about 50 m/s, where it would push the jet backward.
rev_v = gate("Subtract", (SPEED, "speed"), value=40.0)
rev_v = gate("Multiply", R(rev_v), value=1.0 / 20.0)
rev_v = gate("Clamp", R(rev_v), value=1.0)
rev_thr = gate("Multiply", R(rev_thr), R(rev_v))
rev_running = gate("Compare", R(rev_thr), value=0.001)
for s in SIDES:
    b.link(REVS[s], "throttle", rev_thr, "result")
    b.link(REVS[s], "on", rev_running, "is_true")
# Steering by drag too: the yaw command opens the outer flaperons on the side
# to turn toward.
yaw_right = gate("Max", R(Y_), value=0.0)
neg_y = gate("Multiply", R(Y_), value=-1.0)
yaw_left = gate("Max", R(neg_y), value=0.0)
drag_r = gate("Multiply", R(yaw_right), value=0.5)
drag_l = gate("Multiply", R(yaw_left), value=0.5)
drag = {-1: R(drag_r), 1: R(drag_l)}

# Flaperons. A positive deflection lifts the trailing edge (the top panel
# opens); a negative one drops it. Stick back lifts every trailing edge;
# stick right lifts the right side's and drops the left's, more outboard.
# On the runway they leave pitch to the nozzles and canards and droop as
# flaps; with the gear down they droop below 90 m/s, less up to 130.
flap_lim = blend(FLAP)
P_flaps = gate("Multiply", R(P_), R(fade))
v_room = gate("Multiply", (SPEED, "speed"), value=-1.0 / 40.0)
v_room = gate("Add", R(v_room), value=130.0 / 40.0)
v_room = gate("Clamp", R(v_room), value=1.0)
droop = gate("Multiply", R(v_room), (gear_down_now, "result"))
droop = gate("Multiply", R(droop), value=FLAP_DROOP)
P_flaps = gate("Subtract", R(P_flaps), R(droop))
ROLL_W = [0.4, 0.7, 1.0, 1.0]
for i in range(SEGMENTS):
    r_part = gate("Multiply", R(R_), value=ROLL_W[i])
    for s in SIDES:
        d = gate("Add" if s < 0 else "Subtract", R(P_flaps), R(r_part))
        d = sym_clamp(d, flap_lim)
        neg_d = gate("Multiply", R(d), value=-1.0)
        up_only = gate("Max", R(d), value=0.0)
        down_only = gate("Max", R(neg_d), value=0.0)
        if i >= 2:
            up_only = gate("Add", R(up_only), drag[s])
            down_only = gate("Add", R(down_only), drag[s])
        up_only = gate("Add", R(up_only), R(brake))
        down_only = gate("Add", R(down_only), R(brake))
        top_g = gate("Multiply", R(up_only), value=-1.0)       # positive turns both leaves inward
        bottom_g = gate("Multiply", R(down_only), value=-1.0)
        b.link(SURFACES[(s, i, "top")], "angle", top_g, "result")
        b.link(SURFACES[(s, i, "bottom")], "angle", bottom_g, "result")

# Nose wheel: steered by the yaw input and the roll stick, fully up to
# 15 m/s and not at all by 40.
steer_in = gate("Add", R(roll_in), R(yaw_in))
v_left = gate("Subtract", (SPEED, "speed"), value=40.0)
v_left_neg = gate("Multiply", R(v_left), value=-1.0 / 25.0)
steer_share = gate("Clamp", R(v_left_neg), value=1.0)
steer_scaled = gate("Multiply", R(steer_in), R(steer_share))
# (+30: the folding nose leg's steering servo turns the other way to the old
# leg's; at -30 the stick and rudder turned the nose wheel the wrong way.)
steer = gate("Multiply", R(steer_scaled), value=30.0)
b.link(NOSE_STEER, "angle", steer, "result")

# The glow: orange with the throttle, yellow and then white-blue at the core
# as the afterburners come in.
ring_r = gate("Multiply", R(throttle), value=255.0)
ring_g_dry = gate("Multiply", R(throttle), value=80.0)
ring_g_wet = gate("Multiply", R(burn), value=120.0)
ring_g = gate("Add", R(ring_g_dry), R(ring_g_wet))
ring_b = gate("Multiply", R(burn), value=40.0)
core_g_dry = gate("Multiply", R(throttle), value=200.0)
core_g_wet = gate("Multiply", R(burn), value=55.0)
core_g = gate("Add", R(core_g_dry), R(core_g_wet))
core_b = gate("Multiply", R(burn), value=255.0)
for l in LIGHTS_RING:
    b.link(l, "on", engines_on, "is_true")
    b.link(l, "red", ring_r, "result")
    b.link(l, "green", ring_g, "result")
    b.link(l, "blue", ring_b, "result")
for l in LIGHTS_CORE:
    b.link(l, "on", engines_on, "is_true")
    b.link(l, "red", ring_r, "result")
    b.link(l, "green", core_g, "result")
    b.link(l, "blue", core_b, "result")
beacon = logic("pwm_generator", {"frequency": 1.0, "duty": 12.0})
b.link(BEACON, "on", beacon, "output")

# The HUD: the modes.
def indicator(label, color, on):
    return logic("hud_indicator", {"label": label, "color": color, "show_value": False}, {"on": on})


indicator("HYPER", "#33e0ff", (hyper, "result"))
indicator("DECOUPLED", "#ff70e0", (decoupled, "result"))
indicator("AIR BRAKE", "#ffb020", (brake_on, "result"))

b.write(OUT)

# Names of the parts the tests look at, by index in the file.
names = {"seat": SEAT, "camera": CAMERA, "att": ATT, "speed": SPEED, "dist": DIST, "alt": ALT, "accel": ACCEL,
         "steer": NOSE_STEER, "nozzle_L": NOZZLES[0], "nozzle_R": NOZZLES[1],
         "thrust_L": THRUST[1], "thrust_R": THRUST[-1], "burner_L": BURNERS[1], "burner_R": BURNERS[-1],
         "vert_L": VERTS[1], "vert_R": VERTS[-1], "yaw_L": YAWS[1], "yaw_R": YAWS[-1],
         "rev_L": REVS[1], "rev_R": REVS[-1],
         "canard_L": CANARDS[1], "canard_R": CANARDS[-1], "fin_L": FINS[1], "fin_R": FINS[-1],
         "hyper_light": HYPER_LIGHT, "dc_light": DC_LIGHT,
         "core_L": LIGHTS_CORE[0], "tip_L": TIPS[1], "tip_R": TIPS[-1],
         "main_L": MAIN_SERVOS[0], "main_R": MAIN_SERVOS[1],
         "brake_top_L": BRAKES["top"][0], "brake_top_R": BRAKES["top"][1],
         "brake_bottom_L": BRAKES["bottom"][0], "brake_bottom_R": BRAKES["bottom"][1],
         "g_hyper": hyper, "g_hb": hb, "g_burn": burn, "g_accel": dv_s, "g_aoa": aoa, "g_P": P_, "g_R": R_,
         "g_Y": Y_, "g_off": off_flow, "g_q": q_est, "g_burn_target": burn_target, "g_dc": decoupled,
         "g_db": db, "g_brake": brake_on, "g_rev": rev_thr, "g_brake_share": brake_share, "g_throttle": throttle}
for (s_, i, half_), idx in SURFACES.items():
    names["flap%d_%s_%s" % (i, "L" if s_ > 0 else "R", half_)] = idx
for k_ in ("hinge", "brake", "pin"):
    names["nose_" + k_] = NOSE_GEAR[k_]
for i, d_ in enumerate(NOSE_GEAR["doors"]):
    names["nose_door_%d" % i] = d_
for k_, g_ in NOSE_GATES.items():
    names["g_ng_" + k_] = g_
with open(OUT + ".names.json", "w") as f:
    json.dump(names, f)

mass, cg, lift_z, area = weigh(b.parts)
print("parts %d logic %d | ~%.2f t, centre of mass (%.2f, %.2f, %.2f), of lift z %.2f (cells), area %.1f m2 | "
      "alloy %.0f kg/m3 | alpha share %.3f" % (
          len(b.parts), _logic_slot[0], mass / 1000.0, cg[0] - X0, cg[1], cg[2], lift_z, area, DENSITY_ALLOY,
          ALPHA_SHARE))
