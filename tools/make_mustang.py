"""Writes the Super Mustang: a souped-up P-51D at real size, polished metal
with a red nose and tail, driven by two contra-rotating variable-pitch
propellers.

    python3 tools/make_mustang.py [out.json]       (default saves/Super Mustang.json)

Grid cells are 0.25 m; everything below is laid out in metres and turned
into cells as it is placed. The nose points along +Z, up is +Y and the
pilot's left is +X. Ground is y 0. Lengthwise stations are metres from the
tail end (the rudder's trailing edge) forward to the spinner's tip at 9.85.

How it flies:
- Two three-bladed propellers 3.5 m across turn opposite ways on one axis,
  like the Griffon-engined RB-51 racer's. The rear one is on a motor on the
  nose that holds it at PROP_RPM; the front one is on a second motor that
  sits on the rear propeller's hub and turns it the other way, twice as fast
  against the hub. The front motor carries all the power; the rear one only
  balances the two, so the plane feels no torque from the engine, whatever
  the throttle does (a single big propeller would roll it over).
- The throttle asks for a push; the flight computer sets both propellers'
  blade pitch for it: the pitch whose blade speed is just above the air's
  speed by the margin that gives that push, worked out from the speed, the
  height and the propellers' turning speed (the propeller's own formula,
  solved with a few steps of Newton's method). The engine is "supercharged":
  the push it can give is T_STATIC standing still and RAM more for every m/s
  of speed, but no more than POWER watts of push x speed, x WEP with the
  boost (LT). It holds that up to CRITICAL m above sea level, then falls off
  with the air, so it is fastest about 6 km up: about 1050 km/h low down,
  and supersonic (about 1340 km/h) with the boost.
- RB (or Q), held, is the propeller brake: the blades go to reverse pitch for
  a steady deceleration.
- A flight computer of PID controllers flies the surfaces (an all-moving
  tailplane, ailerons, flaps and a rudder, each on a servo):
  the stick asks for a pitch rate and a roll rate and it holds them, within
  a g limit and an angle-of-attack limit; let go, it holds the attitude.
- It sits on its tail wheel, 10 degrees nose up. The main gear folds inward
  into the wing roots by itself past 25 m above the ground and comes down
  again below 18 m; D-pad up (G) raises or lowers it by hand.

How it fights:
- Six 20 mm hit-scan guns in the wings (three each side, outside the
  propellers' disc), explosive rounds, 3 km. They lock on: each takes the
  enemy jet, blimp or armoured vehicle nearest your crosshair (within 12
  degrees) and puts every round into it, so you only have to get it near
  the middle. The HUD marks the gun lock with a diamond.
- Six radar-guided missiles under the wings on reload gates (a fresh one
  hangs on each rail a moment after the last goes). The radar reaches 14 km
  and cues the seekers, which look 30 degrees either side of the nose out to
  14 km and all round within 3 km.
- Flares and chaff from the tail.
"""
import json
import math
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
from build_kit import Build, X0, IDENT, cross  # noqa: E402
from weapons_kit import Arsenal, missile_seek, part_mass  # noqa: E402

OUT = sys.argv[1] if len(sys.argv) > 1 and not sys.argv[1].startswith("--") else os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "saves", "Super Mustang.json")
MAT = "cobalt_titanium"

# ---------------------------------------------------------------------------
# The engine and propellers.
PROP_R = 1.75              # m, each propeller's radius
BLADES = 3
PROP_RPM = 1700.0          # the rear propeller; the front one turns as fast the other way
K_PROP = 2.0 * math.pi * PROP_R ** 2 * 0.04 * BLADES      # both discs' area x the blades' factor
T_STATIC = 60000.0         # N: the most push, standing still
RAM = 250.0                # N more for every m/s of speed: the supercharger's ram air
POWER = 55.0e6             # W: and no more push than this power gives at the speed (push x speed)
CRITICAL = 6000.0          # m above sea level: the supercharger holds full power up to here
GROUND_PUSH = (40000.0, 1000.0)    # on the ground, no more than this + this x the speed (m/s): the tail stays down
TAIL_DOWN = 4.0            # on the ground, below this pitch (deg) the elevator lifts the nose
WEP = 1.5                  # the boost (LT or Shift) multiplies both by this
BRAKE_A = 30.0             # m/s^2: the propeller brake's deceleration, from the blades alone
PITCH_MAX = 80.0           # degrees of blade pitch at most

# Flight computer limits.
PITCH_G = 12.0             # g the stick may pull
G_PULL = 12.5              # past this on the accelerometer, the stick is eased off
PITCH_RATE = 90.0          # deg/s at most
ROLL_RATE = 240.0
YAW_RATE = 25.0
YAW_G = 3.0
AOA_LIMIT = 22.0
PITCH_FF = 25.0            # the feed-forward gains (see stability_axis)
ROLL_FF = 25.0
ELEVATOR = 25.0            # degrees each surface moves at most
AILERON = 25.0
RUDDER = 30.0
FLAP_DROOP = 35.0          # flaps with the gear down, slow
GEAR_UP_AT = 25.0
GEAR_DOWN_AT = 18.0

# Colours: polished metal, a red nose and tail, an olive drab anti-glare
# panel ahead of the windscreen.
SILVER = "#c3c7cc"
RED = "#c4161c"
OLIVE = "#3b4030"
DARK = "#2a2d33"
BLACK = "#141518"
GLASS = "#3a4c5c"              # the smoked canopy
TYRE = "#141414"
METAL = "#6a6e75"
YELLOW = "#f0c419"

b = Build("Super Mustang")
SIDES = (1, -1)
UP, DOWN, FWD, AFT = (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)
C = 4.0                    # cells per metre
Z_OFF = 40.0               # the tail end, in cells along the grid


def snapm(v):
    """Metres to 2.5 mm (a hundredth of a cell), so the middles of boxes
    land on the file's 0.005-cell steps and pieces that meet in metres meet
    exactly in cells."""
    return round(v * 400.0) / 400.0


def mb(x0, x1, y0, y1, z0, z1):
    """A box in metres (x across from the centreline) to cells."""
    return (X0 + C * x0, X0 + C * x1, C * y0, C * y1, Z_OFF + C * z0, Z_OFF + C * z1)


def sb(s, d0, d1, y0, y1, z0, z1):
    """A box d0..d1 out from the centreline on side s (+1 left, -1 right)."""
    a, c = s * d0, s * d1
    return mb(min(a, c), max(a, c), y0, y1, z0, z1)


def part(ptype, box, axes, color, **kw):
    kw.setdefault("material", MAT)
    return b.add(ptype, box, axes, color, **kw)


def blk(box, color, ptype="block", **kw):
    return part(ptype, box, IDENT, color, **kw)


def along(ptype, box, direction, color, **kw):
    kw.setdefault("material", MAT)
    return b.along(ptype, box, direction, color, **kw)


def half(ptype, box, along_, up, color, **kw):
    z = list(along_)
    y = list(up)
    x = cross(y, z)
    return part(ptype, box, (x, y, z), color, **kw)


def rounded(box, thin, up, color, ptype="rounded_wedge", **kw):
    x = list(thin)
    y = list(up)
    z = cross(x, y)
    return part(ptype, box, (x, y, z), color, **kw)


def tri_panel(box, u, v, color, ptype="aero_panel_triangle_skin", **kw):
    kw.setdefault("material", MAT)
    return b.tri_panel(box, u, v, color, ptype=ptype, **kw)


def panel(box, color, ptype="aero_panel_skin", **kw):
    return part(ptype, box, IDENT, color, **kw)


UPRIGHT = ([0, 1, 0], [1, 0, 0], [0, 0, -1])        # an aero panel standing on edge (a fin)
LOOK_FWD = ([-1, 0, 0], [0, 1, 0], [0, 0, -1])      # own -Z forward: seats, sensors, guns, cameras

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


def sym_clamp(src, limit):
    """Clamps a signal to within +-limit (a number)."""
    hi = gate("Min", R(src), value=limit)
    return gate("Max", R(hi), value=-limit)


def lag(src, rate, low=0.0, high=1.0):
    """Follows a signal smoothly: a PID integrating the gap to its own output."""
    p = logic("pid_controller", {"kp": 0.0, "ki": rate, "kd": 0.0, "output_min": low, "output_max": high},
              {"setpoint": src})
    b.link(p, "measurement", p, "output")
    return p


# ---------------------------------------------------------------------------
# Heights: the thrust line, the fuselage's middle, its half width and height.
Y_T = 2.05
Y_C = 2.035
FW, FH = 0.46, 0.535

# The propellers, motors and spinner. The rear motor's housing welds to the
# nose; the rear propeller to its shaft; on the rear propeller's front face,
# the rear spinner (a pipe) and the front motor's housing; the front
# propeller on the front motor's shaft and the spinner's cone on that.
MOTOR_W = 0.28
Z_NOSE = 8.85
Z_PA = 9.05                # the rear propeller's back face
PROP_T = 0.0025            # the propellers are thin: light, so they are poor gyroscopes
Z_PB = 9.4025              # the front propeller's back face
SPIN_R = 0.29
m_ = MOTOR_W / 2
MOTOR_A = along("motor", mb(-m_, m_, Y_T - m_, Y_T + m_, Z_NOSE, Z_PA), FWD, BLACK,
                settings={"max_torque": 1000000.0, "max_speed": PROP_RPM, "acceleration": 600.0,
                          "when_idle": "Hold still", "speed_input": "Target speed"})
PROP_A = along("propeller", mb(-PROP_R, PROP_R, Y_T - PROP_R, Y_T + PROP_R, Z_PA, Z_PA + PROP_T), FWD, BLACK,
               settings={"blades": float(BLADES), "pitch": 45.0})
along("pipe", mb(-SPIN_R, SPIN_R, Y_T - SPIN_R, Y_T + SPIN_R, Z_PA + PROP_T, Z_PB - 0.0025), FWD, RED)
MOTOR_B = along("motor", mb(-m_, m_, Y_T - m_, Y_T + m_, Z_PA + PROP_T, Z_PB), FWD, BLACK,
                settings={"max_torque": 1000000.0, "max_speed": 2.0 * PROP_RPM, "acceleration": 1200.0,
                          "when_idle": "Hold still", "speed_input": "Target speed"})
PROP_B = along("propeller", mb(-PROP_R, PROP_R, Y_T - PROP_R, Y_T + PROP_R, Z_PB, Z_PB + PROP_T), FWD, BLACK,
               settings={"blades": float(BLADES), "pitch": 45.0})
along("cone", mb(-SPIN_R, SPIN_R, Y_T - SPIN_R, Y_T + SPIN_R, Z_PB + PROP_T, 9.855), FWD, RED)
# A ring on the nose round the rear motor, clear of the propeller.
along("pipe", mb(-SPIN_R, SPIN_R, Y_T - SPIN_R, Y_T + SPIN_R, Z_NOSE, Z_PA - 0.005), FWD, RED)

# ---------------------------------------------------------------------------
# The fuselage: an oval section from the cowling to behind the cockpit, a
# tapering nose to the spinner, and two tapering sections back to the tail.
# The main wheels fold into a well under the wing roots, open underneath.
WELL = (6.55, 7.35)        # the wheel well's length (z), under the wing roots
WELL_ROOF = 1.76
along("frustum", mb(-FW, FW, Y_C - FH, Y_C + FH, 8.40, Z_NOSE), FWD, RED)
half("half_cylinder", mb(-FW, FW, Y_C, Y_C + FH, 6.70, 8.40), FWD, UP, OLIVE)
half("half_cylinder", mb(-FW, FW, Y_C, Y_C + FH, 4.70, 6.70), FWD, UP, SILVER)
for (z0, z1) in [(4.70, WELL[0]), (WELL[1], 8.40)]:
    half("half_cylinder", mb(-FW, FW, Y_C - FH, Y_C, z0, z1), FWD, DOWN, SILVER)
blk(mb(-0.40, 0.40, WELL_ROOF, Y_C, WELL[0], WELL[1]), DARK)
along("frustum", mb(-FW, FW, Y_C - FH, Y_C + FH, 2.40, 4.70), AFT, SILVER)
along("frustum", mb(-FW / 2, FW / 2, Y_C - FH / 2, Y_C + FH / 2, 0.25, 2.40), AFT, SILVER)
# The carburettor intake under the spinner.
blk(mb(-0.12, 0.12, Y_C - FH - 0.10, Y_C - FH + 0.20, 7.90, 8.70), SILVER)
blk(mb(-0.09, 0.09, Y_C - FH - 0.07, Y_C - FH + 0.05, 8.70, 8.72), BLACK)

# Exhaust stacks along the cowling, six each side, glowing with the throttle.
EXHAUST = []
for s in SIDES:
    blk(sb(s, 0.36, 0.47, Y_T + 0.10, Y_T + 0.26, 7.10, 8.30), DARK)
    for i in range(6):
        z0 = 7.15 + i * 0.19
        EXHAUST.append(part("light_panel", sb(s, 0.47, 0.48, Y_T + 0.13, Y_T + 0.23, z0, z0 + 0.11),
                            ([0, 0, 1], [s, 0, 0], [0, s, 0]), BLACK,
                            settings={"color": "#ff7a20", "brightness": 3.0}))

# The radiator scoop under the belly, its intake dark, tapering up behind.
blk(mb(-0.25, 0.25, 1.12, 1.75, 3.30, 5.50), SILVER)
blk(mb(-0.22, 0.22, 1.16, 1.44, 5.50, 5.52), BLACK)
rounded(mb(-0.25, 0.25, 1.12, 1.75, 2.75, 3.30), AFT, DOWN, SILVER)

# The canopy: a sill on the fuselage, then one smoked bubble sloping down to
# the nose (the windscreen and the hood in one), and a fairing behind. The
# seat and the pilot's eyes inside the bubble: from inside, a part's faces
# all look away and aren't drawn, so the pilot sees out through it, with
# nothing in between.
CY = Y_T + 0.52
blk(mb(-0.32, 0.32, Y_T + 0.30, CY, 4.35, 6.70), SILVER)
rounded(mb(-0.32, 0.32, CY, Y_T + 1.10, 4.95, 6.70), FWD, UP, GLASS)
rounded(mb(-0.32, 0.32, CY, Y_T + 1.10, 4.35, 4.95), AFT, UP, GLASS)
SEAT = part("seat", mb(-0.375, 0.375, Y_T - 0.23, CY, 5.25, 6.00), LOOK_FWD, DARK,
            settings={"g_proof": True})
CAMERA = b.add("camera", mb(-0.0625, 0.0625, Y_T + 0.88, Y_T + 1.005, 5.55, 5.675), LOOK_FWD, DARK,
               material="plastic", settings={"fov": 80.0})
b.link(CAMERA, "seat", SEAT, "occupied")

# ---------------------------------------------------------------------------
# The tail: a dorsal root along the top of the tail cone; a fixed fin and a
# rudder on a servo behind it; an all-moving tailplane, each half on a servo
# in the side of the tail cone.
blk(mb(-0.06, 0.06, Y_C, Y_C + 0.30, 0.25, 2.20), RED)
FIN_Y0, FIN_Y1 = Y_C + 0.30, Y_C + 1.55
part("aero_panel_skin", mb(-0.04, 0.04, FIN_Y0, FIN_Y1, 0.62, 1.15), UPRIGHT, RED)
tri_panel(mb(-0.04, 0.04, FIN_Y0, FIN_Y1, 1.15, 2.20), UP, FWD, RED)
RUDDER_SERVO = part("servo", mb(-0.06, 0.06, FIN_Y0, FIN_Y0 + 0.15, 0.25, 0.55), IDENT, DARK,
                    settings={"default_angle": 0.0, "positive_angle": RUDDER + 5.0, "negative_angle": -RUDDER - 5.0,
                              "speed": 150.0, "easing": 1500.0, "max_torque": 300000.0,
                              "when_idle": "Return to default angle"})
part("aero_panel_skin", mb(-0.04, 0.04, FIN_Y0 + 0.15, FIN_Y1 - 0.05, 0.05, 0.57), UPRIGHT, RED)
TAIL_LIGHT = part("light_panel", mb(-0.04, 0.04, FIN_Y1 - 0.25, FIN_Y1 - 0.10, 0.03, 0.05),
                  ([1, 0, 0], [0, 0, -1], [0, 1, 0]), "#ffffff", settings={"color": "#ffffff", "brightness": 2.0})

STABS = {}
for s in SIDES:
    STABS[s] = part("servo", sb(s, 0.10, 0.22, Y_T - 0.08, Y_T + 0.08, 1.22, 1.38), ([0, 0, 1], [s, 0, 0], [0, s, 0]),
                    DARK, settings={"default_angle": 0.0, "positive_angle": ELEVATOR + 5.0,
                                    "negative_angle": -ELEVATOR - 5.0, "speed": 150.0, "easing": 1500.0,
                                    "max_torque": 300000.0, "when_idle": "Return to default angle"})
    panel(sb(s, 0.22, 2.05, Y_T - 0.04, Y_T + 0.04, 0.55, 1.30), RED)
    tri_panel(sb(s, 0.22, 2.05, Y_T - 0.04, Y_T + 0.04, 1.30, 1.85), (s, 0, 0), FWD, RED)
    tri_panel(sb(s, 0.22, 2.05, Y_T - 0.04, Y_T + 0.04, 0.30, 0.55), (s, 0, 0), AFT, RED)

# ---------------------------------------------------------------------------
# The wing: a centre section through the fuselage, then four sections a
# side, the outer three stepped up for the dihedral. The trailing edge is
# flaps inboard and ailerons outboard, each on a small servo.
ROOT, TIP = 0.46, 5.55
LE_ROOT, LE_TIP = 7.05, 6.85
TE_ROOT, TE_TIP = 4.55, 5.65
Y_W = 1.60
CS = 0.38                  # control surface chord
SL = 0.02                  # the gap between the wing and a surface
SV = 0.12                  # the surfaces' servos (a cube)
PT = 0.05                  # the surfaces' thickness
SECTIONS = [  # (from, to, rise, thickness, kind)
    (ROOT, 1.90, 0.00, 0.28, "flap"),
    (1.90, 3.00, 0.11, 0.24, "flap"),
    (3.00, 4.30, 0.22, 0.22, "aileron"),
    (4.30, TIP, 0.33, 0.20, "aileron"),
]
SURFACES = {}              # (side, section) -> servo


def le_at(dx):
    return LE_ROOT + (max(dx, ROOT) - ROOT) * (LE_TIP - LE_ROOT) / (TIP - ROOT)


def te_at(dx):
    return TE_ROOT + (max(dx, ROOT) - ROOT) * (TE_TIP - TE_ROOT) / (TIP - ROOT)


def holes_cut(rect, holes):
    pieces = [rect]
    for h in holes:
        out = []
        for (a0, a1, b0, b1) in pieces:
            if h[1] <= a0 or h[0] >= a1 or h[3] <= b0 or h[2] >= b1:
                out.append((a0, a1, b0, b1))
                continue
            if h[0] > a0:
                out.append((a0, h[0], b0, b1))
            if h[1] < a1:
                out.append((h[1], a1, b0, b1))
            m0, m1 = max(a0, h[0]), min(a1, h[1])
            if h[2] > b0:
                out.append((m0, m1, b0, h[2]))
            if h[3] < b1:
                out.append((m0, m1, h[3], b1))
        pieces = out
    return pieces


# The main gear: a leg on a servo turning about a fore-and-aft axis in the
# wing, the wheel on the leg's outer side. It folds inward, the wheel lying
# flat in the well under the wing root.
G_DX = 1.81                # the hinge, out from the centreline
G_Y = 1.66
G_Z = 6.90                 # the servo's front face
WHEEL_D, WHEEL_W = 0.70, 0.18
LEG_W = 0.08
WING_HOLE = (0.10, 1.72, WELL[0], WELL[1])           # dx, z: the folded wheel and leg
WING_SLOT = (1.72, 1.90, G_Z - 0.16, WELL[1])        # the servo and the leg


def surface(s, k, a, c, ym, t, hinge, kind):
    """A flap or aileron from dx a to c: a servo at its inboard end, turning
    about a spanwise axis just behind the hinge line, its housing welded to
    the wing ahead of it; the surface on the servo's outer face, back to the
    swept trailing edge, 2 cm clear of the wing."""
    a_, c_ = snapm(a + 0.0125), snapm(c - 0.0125)
    servo = part("servo", sb(s, a_, a_ + SV, ym - SV / 2, ym + SV / 2, hinge - SV, hinge), ([0, 0, 1], [s, 0, 0], [0, s, 0]),
                 DARK, settings={"default_angle": 0.0, "positive_angle": 45.0, "negative_angle": -45.0,
                                 "speed": 220.0, "easing": 2000.0, "max_torque": 300000.0,
                                 "when_idle": "Return to default angle"})
    te_a, te_c = snapm(te_at(a_ + SV)), snapm(te_at(c))
    y0, y1 = ym - PT / 2, ym + PT / 2
    panel(sb(s, a_ + SV, c_, y0, y1, te_c, hinge - 0.02), SILVER)
    tri_panel(sb(s, a_ + SV, c_, y0, y1, te_a, te_c), (s, 0, 0), AFT, SILVER)
    SURFACES[(s, k)] = servo


SECTION_Y = []
for k, (a, c, rise, t, kind) in enumerate(SECTIONS):
    SECTION_Y.append((Y_W + rise, t))
WING_PANELS_FROM = len(b.parts)
# The centre section, through the fuselage.
holes = [(-WING_HOLE[1], -WING_HOLE[0], WING_HOLE[2], WING_HOLE[3]),
         (WING_HOLE[0], WING_HOLE[1], WING_HOLE[2], WING_HOLE[3])]
for (x0, x1, z0, z1) in holes_cut((-ROOT, ROOT, TE_ROOT, LE_ROOT), holes):
    panel(mb(x0, x1, Y_W - 0.14, Y_W + 0.14, z0, z1), SILVER)
HINGES = []
for s in SIDES:
    for k, (a, c, rise, t, kind) in enumerate(SECTIONS):
        ym = Y_W + rise
        hinge = snapm(te_at(c) + CS + SV)
        if s == 1:
            HINGES.append(hinge)
        le_a, le_c = snapm(le_at(a)), snapm(le_at(c))
        rect = (a, c, hinge, le_c)
        cut = [(WING_HOLE[0], WING_HOLE[1], WING_HOLE[2], WING_HOLE[3]),
               (WING_SLOT[0], WING_SLOT[1], WING_SLOT[2], WING_SLOT[3])] if k == 0 else []
        for (d0, d1, z0, z1) in holes_cut(rect, cut):
            panel(sb(s, d0, d1, ym - t / 2, ym + t / 2, z0, z1), SILVER)
        if k > 0:
            tri_panel(sb(s, a, c, ym - t / 2, ym + t / 2, le_c, le_a), (s, 0, 0), FWD, SILVER)
        surface(s, k, a, c, ym, t, hinge, kind)
    # Yellow tips, and the navigation lights: red on the left, green on the right.
    ym, t = SECTION_Y[-1]
    tri_panel(sb(s, TIP, TIP + 0.12, ym - t / 2, ym + t / 2, snapm(te_at(TIP)) + 0.10, snapm(le_at(TIP))),
              (-s, 0, 0), AFT, YELLOW)
TIPS = {}
for s in SIDES:
    ym, t = SECTION_Y[-1]
    z = snapm(le_at(TIP)) - 0.30
    TIPS[s] = part("light_panel", sb(s, TIP, TIP + 0.03, ym - 0.05, ym + 0.05, z - 0.12, z),
                   ([0, 0, 1], [s, 0, 0], [0, s, 0]), "#ff2222" if s > 0 else "#22ff44",
                   settings={"color": "#ff2222" if s > 0 else "#22ff44", "brightness": 2.0})

# ---------------------------------------------------------------------------
# Landing gear.
MAIN_SERVOS = []
for s in SIDES:
    servo = part("servo", sb(s, 1.72, 1.90, G_Y - 0.08, G_Y + 0.08, G_Z - 0.16, G_Z), ([1, 0, 0], [0, 0, 1], [0, -1, 0]),
                 DARK,
                 settings={"default_angle": 0.0, "positive_angle": -90.0 * s, "negative_angle": 0.0,
                           "speed": 60.0, "easing": 160.0, "max_torque": 300000.0,
                           "when_idle": "Return to default angle"})
    MAIN_SERVOS.append(servo)
    # The leg is a dragless panel standing edge on to the air: it adds no
    # outline for the air to push on, folded or not.
    part("aero_panel_dragless", sb(s, G_DX - LEG_W / 2, G_DX + LEG_W / 2, 0.25, G_Y + 0.04, G_Z, G_Z + LEG_W), UPRIGHT, METAL)
    w0 = G_DX + LEG_W / 2
    wz = G_Z + LEG_W / 2
    part("wheel", sb(s, w0, w0 + WHEEL_W, 0.0, WHEEL_D, wz - WHEEL_D / 2, wz + WHEEL_D / 2), IDENT, TYRE,
         material="rubber", settings={"free_spinning": True, "friction": 20.0})

# The tail wheel, on a steering servo under the tail cone: 10 degrees nose
# up on the ground.
TW_Z = 1.00
TW_D, TW_W = 0.32, 0.12
GROUND_ANGLE = 10.0
TW_BOTTOM = math.tan(math.radians(GROUND_ANGLE)) * (wz - TW_Z)
TW_C = snapm(TW_BOTTOM + TW_D / 2)
TAIL_STEER = part("servo", mb(-0.08, 0.08, 1.70, 1.90, TW_Z - 0.08, TW_Z + 0.08), ([1, 0, 0], [0, -1, 0], [0, 0, -1]),
                  DARK,
                  settings={"default_angle": 0.0, "positive_angle": 40.0, "negative_angle": -40.0,
                            "speed": 120.0, "easing": 1200.0, "max_torque": 200000.0,
                            "when_idle": "Return to default angle"})
# (Steel: a leg as light as the alloy's, between the plane and the ground,
# let the joint give and the tail sink.)
part("aero_panel_dragless", mb(0.07, 0.11, TW_C - 0.05, 1.70, TW_Z - 0.04, TW_Z + 0.04), UPRIGHT, METAL,
     material="steel")
part("wheel", mb(0.07 - TW_W, 0.07, TW_C - TW_D / 2, TW_C + TW_D / 2, TW_Z - TW_D / 2, TW_Z + TW_D / 2), IDENT, TYRE,
     material="rubber", settings={"free_spinning": True, "friction": 5.0})

# ---------------------------------------------------------------------------
# Weapons. Six hit-scan guns, three in each wing's second section, their
# barrels out of the leading edge; six missiles under the third sections;
# the radar in the fuselage behind the cockpit; flares and chaff under the
# tail.
GUN = {"fire_rate": 20.0, "range": 3000.0, "unlimited_ammo": True, "cone": 16.0, "trigger": "Fire input only",
       "aims": "A target near your aim (locks on)", "round_blast": 1.5}
GUNS = []
ym2, t2 = SECTION_Y[1]
for s in SIDES:
    for d in (2.10, 2.38, 2.66):
        le = snapm(le_at(d))
        GUNS.append(part("hitscan_gun", sb(s, d - 0.04, d + 0.04, ym2 - 0.04, ym2 + 0.04, le - 0.35, le + 0.50),
                         LOOK_FWD, BLACK, settings=dict(GUN)))


def lg(*a):
    return logic(*a)


arms = Arsenal(b, logic, gate, bgate, pad, key, material=MAT, white="#d8dadc", red=RED, dark=DARK, metal=METAL)
ym3, t3 = SECTION_Y[2]
RAIL = ym3 - t3 / 2
M_LEN, M_D = 2.375, 0.20     # 9.5 cells: the missile's sections land on whole half cells
SEEK = missile_seek(range_m=14000.0, cone=30.0, all_round=3000.0, turn_g=60.0, delay=0.5, fuse=30.0)
for s in SIDES:
    for d in (3.20, 3.65, 4.10):
        r_ = M_D / 2
        yc = RAIL - 0.15 - r_
        arms.missile(X0 + C * s * d, C * yc, Z_OFF + C * 5.80, C * RAIL, length=C * M_LEN, d=C * M_D, seek=dict(SEEK),
                     blast=60.0, reload=0.8, safe=2.0, push=6.0, burn=25.0)
RADAR = arms.radar(mb(-0.25, 0.25, Y_T - 0.10, Y_T + 0.15, 3.90, 4.40), 14000.0, color=DARK)
arms.dispenser(mb(-0.125, 0.125, 1.62, 1.87, 1.95, 2.20), "Flares", salvo=4.0, load=60.0)
arms.dispenser(mb(-0.125, 0.125, 1.66, 1.91, 2.25, 2.50), "Chaff", salvo=4.0, load=60.0)

# ---------------------------------------------------------------------------
# Sensors in the fuselage behind the cockpit; the height finder under the
# wing's centre, looking down.
ATT = part("attitude_sensor", mb(-0.125, 0.125, Y_T - 0.10, Y_T + 0.15, 3.30, 3.55), LOOK_FWD, DARK)
SPEED = part("speed_sensor", mb(-0.125, 0.125, Y_T - 0.10, Y_T + 0.15, 3.00, 3.25), LOOK_FWD, DARK)
ACCEL = part("impact_detector", mb(-0.125, 0.125, Y_T - 0.10, Y_T + 0.15, 3.60, 3.85), IDENT, DARK,
             settings={"threshold": 100000.0, "pulse": 0.1})
ALT = part("altitude_sensor", mb(-0.125, 0.125, Y_T - 0.10, Y_T + 0.15, 2.70, 2.95), IDENT, DARK)
DIST = part("distance_sensor", mb(-0.125, 0.125, Y_W - 0.14 - 0.125, Y_W - 0.14, 6.10, 6.35),
            ([1, 0, 0], [0, 0, -1], [0, 1, 0]), DARK, settings={"range": 3000.0})

# ---------------------------------------------------------------------------
# A weigh-in (overlaps counted twice): the weight, its centre, and the
# middle of the lifting area.
def weigh(parts):
    mass = mx = my = mz = 0.0
    area = az = 0.0
    for p_ in parts:
        m = part_mass(p_)
        if p_["type"] in ("propeller",):
            m *= 0.3
        mass += m
        mx += m * p_["pos"][0]
        my += m * p_["pos"][1]
        mz += m * p_["pos"][2]
        if p_["type"].startswith("aero_panel") and abs(p_["y_axis"][1]) > 0.5:
            sx, sy, sz = p_["size"]
            a = sx * sz / 16.0 * (0.5 if "triangle" in p_["type"] else 1.0)
            area += a
            az += a * p_["pos"][2]
    return mass, ((mx / mass - X0) / C, my / mass / C, (mz / mass - Z_OFF) / C), ((az / area - Z_OFF) / C), area


AIR_MASS, AIR_CG, LIFT_Z, AREA = weigh(b.parts)
MISSILE_MASS, MISSILE_PUSH = arms.set_motors(g=30.0)
WEIGHT = AIR_MASS * 9.81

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
# Throttle: the right trigger, M for cruise, K for full. The boost (war
# emergency power): the left trigger or Shift.
pad_rt = pad("RT / R2 trigger", deadzone=0.05)
key_k = key("K")
key_m = key("M", mode="Toggle")
cruise = gate("Multiply", V(key_m), value=0.55)
t1 = gate("Max", V(pad_rt), R(cruise))
throttle_ask = gate("Max", R(t1), V(key_k))
pad_lt = pad("LT / L2 trigger", deadzone=0.05)
boost_ask = gate("Max", V(pad_lt), V(key("Shift")))
# The propeller brake: RB (or Q), held.
brake_on = bgate("OR", P(pad("RB / R1")), P(key("Q")))
not_braking = bgate("NOT", (brake_on, "result"))
throttle = gate("Multiply", R(throttle_ask), (not_braking, "result"))
boost = gate("Multiply", R(boost_ask), (not_braking, "result"))
boost_on = gate("Compare", R(boost), value=0.05)
one = gate("Constant", value=1.0)

# Speed, height and the airflow.
v_fwd = gate("Max", (SPEED, "forward"), value=0.0)
v_floor = gate("Max", (SPEED, "speed"), value=40.0)
v2 = gate("Multiply", (SPEED, "speed"), (SPEED, "speed"))
fwd_floor = gate("Max", (SPEED, "forward"), value=20.0)
aoa_raw = gate("Divide", (SPEED, "upward"), R(fwd_floor))
aoa = gate("Multiply", R(aoa_raw), value=-57.2958)              # degrees, nose above the flight path +
# The air's thickness, from the height: exp(-h / 8500 m) as (1 - h/272000)^32.
h_frac = gate("Multiply", (ALT, "altitude"), value=-1.0 / (32.0 * 8500.0))
sig = gate("Add", R(h_frac), value=1.0)
sig = gate("Max", R(sig), value=0.0)
for _ in range(5):
    sig = gate("Multiply", R(sig), R(sig))
sig_floor = gate("Max", R(sig), value=0.05)
q_est = gate("Multiply", R(v2), R(sig))                          # 1/2 rho v^2 over 1/2 rho0, m^2/s^2
q_floor = gate("Max", R(q_est), value=1.0)

# Below about 25 m/s, and on the ground, the sticks move the surfaces
# straight; the stability system has it all by 50 m/s and a couple of
# metres up (the height finder reads about 1.2 m on the ground).
v_over = gate("Subtract", (SPEED, "speed"), value=25.0)
v_share = gate("Multiply", R(v_over), value=1.0 / 25.0)
v_fade = gate("Clamp", R(v_share), value=1.0)
h_over = gate("Subtract", (DIST, "distance"), value=2.0)
h_share = gate("Multiply", R(h_over), value=1.0 / 2.0)
h_fade = gate("Clamp", R(h_share), value=1.0)
fade = gate("Min", R(v_fade), R(h_fade))
unfade = gate("Subtract", R(one), R(fade))

# ---------------------------------------------------------------------------
# The engine. Both propellers wind up when someone sits in the seat.
b.link(MOTOR_A, "speed", SEAT, "occupied")
spin_b = gate("Multiply", (SEAT, "occupied"), value=-1.0)
b.link(MOTOR_B, "speed", spin_b, "result")
# The push asked for: the throttle's share of the most it can give at this
# speed; the boost raises that.
power_k = gate("Multiply", R(boost), value=WEP - 1.0)
power_k = gate("Add", R(power_k), value=1.0)
push_cap = gate("Multiply", R(v_fwd), value=RAM)
push_cap = gate("Add", R(push_cap), value=T_STATIC)
v_push = gate("Max", R(v_fwd), value=1.0)
by_power = gate("Divide", R(gate("Constant", value=POWER)), R(v_push))
push_cap = gate("Min", R(push_cap), R(by_power))
# Past the supercharger's critical height the power falls with the air.
alt_k = gate("Multiply", R(sig), value=math.exp(CRITICAL / 8500.0))
alt_k = gate("Clamp", R(alt_k), value=1.0)
push_cap = gate("Multiply", R(push_cap), R(alt_k))
push_cap = gate("Multiply", R(push_cap), R(power_k))
# On the ground the push is held back at first, or it would lift the tail
# and put the propellers into the runway.
gp = gate("Multiply", R(v_fwd), value=GROUND_PUSH[1])
gp = gate("Add", R(gp), value=GROUND_PUSH[0])
gp = gate("Add", R(gp), R(gate("Multiply", R(h_fade), value=1.0e7)))
push_cap = gate("Min", R(push_cap), R(gp))
push = gate("Multiply", R(push_cap), R(throttle))
# The brake: BRAKE_A of deceleration from the blades, fading out below
# 15 m/s on the ground (it would push the plane backward), and below 90 m/s
# in the air (to nothing by 60), so it can't stall the plane.
brake_floor = gate("Multiply", R(h_fade), value=55.0)
brake_v = gate("Subtract", R(v_fwd), R(brake_floor))
brake_v = gate("Subtract", R(brake_v), value=5.0)
brake_slope = gate("Add", R(gate("Multiply", R(h_fade), value=20.0)), value=10.0)
brake_v = gate("Divide", R(brake_v), R(brake_slope))
brake_v = gate("Clamp", R(brake_v), value=1.0)
brake_push = gate("Multiply", R(brake_v), value=AIR_MASS * BRAKE_A)
brake_n = gate("Multiply", (brake_on, "result"), value=1.0)
want = gate("Select", (brake_on, "result"), R(brake_push), R(push))
# D: the push over (both discs' factor x the air's density). The blade
# speed x solves x (x - v) = D; for the brake, the reverse blade speed is
# v - x for the same D (the air meets the blades from in front).
d_k = gate("Multiply", R(sig_floor), value=K_PROP * 1.225)
D = gate("Divide", R(want), R(d_k))
X_STATIC = math.sqrt(T_STATIC / (K_PROP * 1.1))
x_den = gate("Max", R(v_fwd), value=X_STATIC)
x = gate("Add", R(v_fwd), R(gate("Divide", R(D), R(x_den))))
for _ in range(4):
    x2 = gate("Multiply", R(x), R(x))
    num = gate("Add", R(x2), R(D))
    den = gate("Multiply", R(x), value=2.0)
    den = gate("Subtract", R(den), R(v_fwd))
    den = gate("Max", R(den), value=1.0)
    x = gate("Divide", R(num), R(den))
rev = gate("Subtract", R(x), R(v_fwd))                         # the reverse blade speed's size
blade = gate("Select", (brake_on, "result"), R(rev), R(x))     # the blade speed's size, m/s
# The blade pitch: atan(blade speed / (spin x 0.75 R)), in degrees, from the
# rear propeller's measured turning speed. atan(u) = 45 deg + atan((u-1)/(u+1)),
# and atan(y) ~ y (pi/4 + 0.273 (1 - |y|)) for |y| <= 1.
rpm = gate("Max", (MOTOR_A, "shaft_speed"), value=60.0)
spin_k = gate("Multiply", R(rpm), value=2.0 * math.pi / 60.0 * 0.75 * PROP_R)
u = gate("Divide", R(blade), R(spin_k))
u_m = gate("Subtract", R(u), value=1.0)
u_p = gate("Add", R(u), value=1.0)
y_ = gate("Divide", R(u_m), R(u_p))
y_abs = gate("Absolute value", R(y_))
y_t = gate("Subtract", R(one), R(y_abs))
y_t = gate("Multiply", R(y_t), value=0.273)
y_t = gate("Add", R(y_t), value=math.pi / 4.0)
at = gate("Multiply", R(y_), R(y_t))
pitch_deg = gate("Multiply", R(at), value=57.2958)
pitch_deg = gate("Add", R(pitch_deg), value=45.0)
pitch_deg = gate("Clamp", R(pitch_deg), value=PITCH_MAX)
pitch_sign = gate("Select", (brake_on, "result"), R(gate("Constant", value=-1.0)), R(one))
pitch_a = gate("Multiply", R(pitch_deg), R(pitch_sign))
pitch_b = gate("Multiply", R(pitch_a), value=-1.0)
b.link(PROP_A, "pitch", pitch_a, "result")
b.link(PROP_B, "pitch", pitch_b, "result")

# ---------------------------------------------------------------------------
# The flight computer.
# Gain schedule: the thicker and faster the air, the less surface a turn
# rate takes.
sched_fast = gate("Divide", R(gate("Constant", value=1800.0)), R(q_floor))
sched = gate("Min", R(sched_fast), value=1.0)


def stability_axis(stick, rate_limit, measured, pid_settings, direct_gain, extra=None, own=None, own_un=None,
                   ff=None):
    """Rate command, attitude hold for one axis; the stick moves the
    surface straight at low speed and on the ground. ff: the surface (deg)
    a rate of 1 deg/s takes, steadily, as a gate; the rate asked for times
    that goes straight to the surface, so the controller only trims.
    Returns the surface's command in degrees."""
    own = fade if own is None else own
    own_un = unfade if own_un is None else own_un
    cmd = gate("Multiply", R(stick), R(rate_limit))
    if extra is not None:
        cmd = gate("Add", R(cmd), R(extra))
    err = gate("Subtract", R(cmd), measured)
    err_f = gate("Multiply", R(err), R(own))
    setpoint = gate("Add", measured, R(err_f))
    pid = logic("pid_controller", pid_settings, {"setpoint": R(setpoint), "measurement": measured})
    flying = gate("Multiply", O(pid), R(sched))
    if ff is not None:
        forward = gate("Multiply", R(cmd), R(ff))
        forward = gate("Multiply", R(forward), R(own))
        flying = gate("Add", R(flying), R(forward))
    direct = gate("Multiply", R(stick), value=direct_gain)
    direct_f = gate("Multiply", R(direct), R(own_un))
    return gate("Add", R(flying), R(direct_f)), pid


# Pitch: the rate the stick asks for, no more than the g limit allows, eased
# off past AOA_LIMIT degrees and past G_PULL on the accelerometer.
g_rate = gate("Divide", R(gate("Constant", value=PITCH_G * 9.81 * 57.2958)), R(v_floor))
pitch_rate = gate("Min", R(g_rate), value=PITCH_RATE)
g_meas = gate("Subtract", (ACCEL, "acceleration"), value=G_PULL)
g_meas = gate("Multiply", R(g_meas), value=1.0 / 3.0)
g_meas = gate("Clamp", R(g_meas), value=1.0)
g_keep = gate("Subtract", R(one), R(g_meas))
pitch_rate = gate("Multiply", R(pitch_rate), R(g_keep))
# In a level turn the nose has to come round as well as across: the pitch
# rate a turn takes (yaw rate x the tangent of the bank) is added, so let go
# in a bank it holds its height.
bank = gate("Multiply", (ATT, "roll"), value=1.0 / 57.2958)
bank_sq = gate("Multiply", R(bank), R(bank))
bank_f = gate("Multiply", R(bank_sq), value=1.0 / 3.0)
bank_f1 = gate("Add", R(bank_f), value=1.0)
bank_tan = gate("Multiply", R(bank), R(bank_f1))
bank_tan = sym_clamp(bank_tan, 1.73)
turn_pitch = gate("Multiply", R(bank_tan), (ATT, "yaw_rate"))
aoa_over = gate("Subtract", R(aoa), value=AOA_LIMIT)
aoa_over = gate("Max", R(aoa_over), value=0.0)
aoa_under = gate("Add", R(aoa), value=12.0)
aoa_under = gate("Min", R(aoa_under), value=0.0)
aoa_push = gate("Add", R(aoa_over), R(aoa_under))
aoa_guard = gate("Multiply", R(aoa_push), value=-6.0)
aoa_guard = gate("Multiply", R(aoa_guard), R(fade))
pitch_extra = gate("Add", R(turn_pitch), R(aoa_guard))
# The tailplane a steady pitch rate takes: about PITCH_FF x the rate x v / q
# (the load factor over the dynamic pressure), in degrees.
pitch_ff = gate("Divide", R(v_floor), R(q_floor))
pitch_ff = gate("Multiply", R(pitch_ff), value=PITCH_FF)
P_raw, P_PID = stability_axis(pitch_in, pitch_rate, (ATT, "pitch_rate"),
                               {"kp": 1.2, "ki": 2.5, "kd": 0.0, "output_min": -600.0, "output_max": 600.0},
                               ELEVATOR, extra=pitch_extra, ff=pitch_ff)
# On the ground, below TAIL_DOWN degrees nose up the elevator lifts the nose,
# 6 degrees for every degree: the tail stays down, clear of a prop strike.
tail_low = gate("Subtract", R(gate("Constant", value=TAIL_DOWN)), (ATT, "pitch"))
tail_low = gate("Max", R(tail_low), value=0.0)
tail_guard = gate("Multiply", R(tail_low), value=6.0)
on_ground = gate("Subtract", (DIST, "distance"), value=3.0)
on_ground = gate("Multiply", R(on_ground), value=-1.0)
on_ground = gate("Clamp", R(on_ground), value=1.0)
tail_guard = gate("Multiply", R(tail_guard), R(on_ground))
P_ = gate("Add", R(P_raw), R(tail_guard))
# Roll: fast, less so when very fast.
roll_fast = gate("Divide", R(gate("Constant", value=90000.0)), R(v_floor))
roll_rate = gate("Min", R(roll_fast), value=ROLL_RATE)
# The ailerons a steady roll rate takes: about ROLL_FF x the rate / v.
roll_ff = gate("Divide", R(gate("Constant", value=ROLL_FF)), R(v_floor))
R_, R_PID = stability_axis(roll_in, roll_rate, (ATT, "roll_rate"),
                           {"kp": 1.2, "ki": 0.8, "kd": 0.0, "output_min": -400.0, "output_max": 400.0}, AILERON,
                           ff=roll_ff)
# Yaw: the D-pad asks for a turn; the sideslip asks for a turn into the
# airflow, as a fin would.
side_rate = gate("Divide", R(gate("Constant", value=YAW_G * 9.81 * 57.2958)), R(v_floor))
yaw_rate = gate("Min", R(side_rate), value=YAW_RATE)
slip = gate("Divide", (SPEED, "sideways"), R(fwd_floor))
slip_deg = gate("Multiply", R(slip), value=57.2958 * 2.0)
slip_lim = sym_clamp(slip_deg, 12.0)
slip_cmd = gate("Multiply", R(slip_lim), R(h_fade))
v_unfade = gate("Subtract", R(one), R(v_fade))
Y_, Y_PID = stability_axis(yaw_in, yaw_rate, (ATT, "yaw_rate"),
                           {"kp": 6.0, "ki": 2.0, "kd": 0.0, "output_min": -400.0, "output_max": 400.0}, RUDDER,
                           extra=slip_cmd, own=v_fade, own_un=v_unfade)

# ---------------------------------------------------------------------------
# Landing gear: up by itself climbing past GEAR_UP_AT m above the ground,
# down by itself sinking below GEAR_DOWN_AT. D-pad up (or G) also raises or
# lowers it any time off the ground.
pad_gear = pad("D-pad up")
key_gear = key("G")
gear_press = bgate("OR", P(pad_gear), P(key_gear))
tap = bgate("Timer", (gear_press, "result"), seconds=0.15)
airborne = gate("Compare", (DIST, "distance"), value=4.0)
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
for sv in MAIN_SERVOS:
    b.link(sv, "go_positive", gear_up, "result")

# ---------------------------------------------------------------------------
# Surfaces.
# The tailplane: positive turns the leading edge down on the left, up on
# the right; stick back raises the trailing edges (leading edges down).
elev = sym_clamp(P_, ELEVATOR)
for s in SIDES:
    b.link(STABS[s], "angle", gate("Multiply", R(elev), value=float(s)), "result")
# Rudder: positive swings the trailing edge right (seen from above, the
# servo turns counterclockwise), for nose right.
rud = sym_clamp(Y_, RUDDER)
b.link(RUDDER_SERVO, "angle", rud, "result")
# Tail wheel: the yaw input and the roll stick steer it, fully to 15 m/s and
# not at all by 40.
steer_in = gate("Add", R(roll_in), R(yaw_in))
v_left = gate("Subtract", (SPEED, "speed"), value=40.0)
v_left_neg = gate("Multiply", R(v_left), value=-1.0 / 25.0)
steer_share = gate("Clamp", R(v_left_neg), value=1.0)
steer = gate("Multiply", R(steer_in), R(steer_share))
steer = gate("Multiply", R(steer), value=-30.0)
b.link(TAIL_STEER, "angle", steer, "result")

# Flaps and ailerons. A positive deflection lifts the trailing edge. Stick
# right lifts the right aileron's trailing edge and drops the left's. The
# flaps droop with the gear down below 70 m/s, less up to 100.
v_room = gate("Multiply", (SPEED, "speed"), value=-1.0 / 30.0)
v_room = gate("Add", R(v_room), value=100.0 / 30.0)
v_room = gate("Clamp", R(v_room), value=1.0)
droop = gate("Multiply", R(v_room), (gear_down_now, "result"))
droop = gate("Multiply", R(droop), value=-FLAP_DROOP)
ail = sym_clamp(R_, AILERON)
for k, (a, c, rise, t, kind) in enumerate(SECTIONS):
    for s in SIDES:
        if kind == "flap":
            d = droop
        else:
            # The left aileron drops (negative) for a roll right.
            d = gate("Multiply", R(ail), value=-1.0 if s > 0 else 1.0)
        # Positive turns the left surface's trailing edge up, the right's down.
        b.link(SURFACES[(s, k)], "angle", gate("Multiply", R(d), value=float(s)), "result")

# ---------------------------------------------------------------------------
# Weapons. Guns: Triangle (or the left mouse button). Missiles: Circle (or
# R), one a press, alternating sides. Flares and chaff: Cross (or Y).
guns_on = bgate("OR", P(pad("Y / Triangle")), P(logic("mouse_click", {"button": "Left", "mode": "Hold"})))
for g_ in GUNS:
    b.link(g_, "fire", guns_on, "result")
m_press = bgate("OR", P(pad("B / Circle", mode="Pulse")), P(key("R", mode="Pulse")))
m_high = gate("Compare", (DIST, "distance"), value=10.0)
m_shot = bgate("AND", R(m_press), T(m_high))
# Racks in an order that alternates sides, outboard first.
racks = arms.missiles
order = []
n_side = len(racks) // 2
for i in range(n_side):
    order.append(racks[n_side - 1 - i])          # left, outboard first
    order.append(racks[2 * n_side - 1 - i])      # right
for go, (rack, rocket, fuse, exp, seek) in zip(arms.one_at_a_time([m[0] for m in order], m_shot), order):
    b.link(rocket, "ignite", arms.pulse_after(go, 0.35), "result")
    b.link(exp, "detonate", fuse, "result")
cm = bgate("OR", P(pad("A / Cross", mode="Pulse")), P(key("Y", mode="Pulse")))
for d_ in arms.dispensers:
    b.link(d_, "fire", cm, "result")

# ---------------------------------------------------------------------------
# Lights: the exhaust stacks glow orange with the throttle, brighter and
# yellower with the boost; a beacon on the fin blinks.
running = gate("Compare", (MOTOR_A, "shaft_speed"), value=200.0)
glow_r = gate("Add", R(gate("Multiply", R(throttle), value=150.0)), value=105.0)
glow_g = gate("Add", R(gate("Multiply", R(throttle), value=60.0)), R(gate("Multiply", R(boost), value=120.0)))
glow_g = gate("Add", R(glow_g), value=20.0)
glow_b = gate("Multiply", R(boost), value=60.0)
for l in EXHAUST:
    b.link(l, "on", running, "is_true")
    b.link(l, "red", glow_r, "result")
    b.link(l, "green", glow_g, "result")
    b.link(l, "blue", glow_b, "result")
beacon = logic("pwm_generator", {"frequency": 1.0, "duty": 12.0})
b.link(TAIL_LIGHT, "on", beacon, "output")

# The HUD: a few quiet lines.
arms.indicator("WEP", "#ffb020", on=R(boost_on))
arms.indicator("PROP BRAKE", "#ffb020", on=(brake_on, "result"))
arms.indicator("MSL", "#8cff9a", value=R(arms.total([(m[0], "loaded") for m in arms.missiles])))
arms.indicator("MISSILE AWAY", "#ffd040", on=R(bgate("Timer", R(m_shot), seconds=1.5)))
arms.indicator("FLARES", "#ffd040", on=R(bgate("Timer", R(cm), seconds=1.2)))

b.write(OUT)

# Names of the parts the tests look at, by index in the file.
names = {"seat": SEAT, "camera": CAMERA, "att": ATT, "speed": SPEED, "dist": DIST, "alt": ALT, "accel": ACCEL,
         "motor_a": MOTOR_A, "motor_b": MOTOR_B, "prop_a": PROP_A, "prop_b": PROP_B,
         "rudder": RUDDER_SERVO, "stab_L": STABS[1], "stab_R": STABS[-1], "tail_steer": TAIL_STEER,
         "main_L": MAIN_SERVOS[0], "main_R": MAIN_SERVOS[1], "tip_L": TIPS[1], "tip_R": TIPS[-1],
         "g_throttle": throttle, "g_boost": boost, "g_brake": brake_on, "g_push": want, "g_D": D, "g_x": x,
         "g_blade": blade, "g_pitch": pitch_a, "g_P": P_, "g_R": R_, "g_Y": Y_, "g_aoa": aoa, "g_q": q_est,
         "g_gearup": gear_up, "g_fade": fade, "g_sched": sched, "g_guns": guns_on, "g_mshot": m_shot}
for i, g_ in enumerate(GUNS):
    names["gun_%d" % i] = g_
for (s_, k), idx in SURFACES.items():
    names["surf%d_%s" % (k, "L" if s_ > 0 else "R")] = idx
arms.names(names)
# Next to the file, or for the saves folder's copy in tools/ (a .json in
# saves/ would be listed as a build).
NAMES = OUT + ".names.json" if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                                   "mustang.names.json")
with open(NAMES, "w") as f:
    json.dump(names, f)

print("parts %d logic %d | ~%.2f t, centre of mass (%.2f, %.2f, %.2f) m, lift middle z %.2f m, area %.1f m2 | "
      "missile %.0f kg, push %.0f N | hinges %s" % (
          len(b.parts), _logic_slot[0], AIR_MASS / 1000.0, AIR_CG[0], AIR_CG[1], AIR_CG[2], LIFT_Z, AREA,
          MISSILE_MASS, MISSILE_PUSH, HINGES))
