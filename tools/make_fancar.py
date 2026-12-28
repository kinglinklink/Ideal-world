"""Writes the Spéirling Strike: a fan car after the McMurtry Spéirling, on
double-wishbone suspension, that can flip its fans and hover, and is armed.

    python3 tools/make_fancar.py [out.json]     (default saves/Speirling Strike.json)
    python3 tools/make_fancar.py --jointed [out.json]   (the wishbones as below,
                                    joints and all: "Speirling Strike (jointed)")

Since Build 85 each corner is one wheel block (the game's native wheel and
suspension, with no body or joint) with the same tyre, hub motor, steering
and mass; the spring and damper are the wheel block's, and the logic adds
the corner's share of the weight and the fans' push through its Push input,
so it still holds its height under any downforce. --jointed builds the
wishbones described below.

- Four-wheel drive by hub motors held to 1 MW; two fans in the sidepods hold
  it down with 2 t at any speed. 0-100 km/h in about 1.4 s, 320 km/h.
- Double wishbones at every corner: wide A-arms on two pins each at the tub
  and at the upright; the lower arm's back pin is a motor the logic turns
  into a spring and damper that carry the downforce. The front wheels steer
  on a servo straight over each tyre's middle.
- Y (Triangle) flips the fans to lift: it hovers 2 m up, the stick climbs
  and sinks it, cold-gas jets keep it level, turn it and push it along.
- Two pop-up weapons pods in the sidepods (four lock-on guns, four missiles)
  and eight missiles standing in the spine that go up together and come
  down on what the dash seeker has locked.

Controls (controller; keys in brackets): RT gas (W), LT brake, and backs up
when held at a stop (S), RB parking brake (Shift), left stick steer (A D);
Y hover on and off (V), left stick up and down climb and sink (E Q); LB
pods up and down (G), X guns (F, left mouse button), B a missile (R),
D-pad up the barrage (T), A flares (Y).

One metre is 4 cells (0.25 m cells). Up is +Y and ground is y 0; the nose
points along +X (east) and its left is -Z, as the Viper's, so it sits on the
pad facing the bridge road. Lengthwise, a is metres back from the nose's tip;
w is metres out to the left (+) or right (-); h is metres up.
"""
import json
import math
import os
import re
import sys

sys.path.insert(0, os.path.dirname(__file__))
from build_kit import Build, IDENT, cross  # noqa: E402

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
HERE = os.path.dirname(os.path.abspath(__file__))
JOINTED = "--jointed" in sys.argv
OUT = ARGS[0] if ARGS else os.path.join(HERE, "..", "saves", "Speirling Strike (jointed).json" if JOINTED else "Speirling Strike.json")
MAT = "cobalt_titanium"


def material_density(name):
    text = open(os.path.join(HERE, "..", "scripts", "material_library.gd")).read()
    m = re.search(r'"%s":\s*\{[^}]*?"density":\s*([0-9.]+)' % name, text)
    return float(m.group(1))


def _library_fill():
    text = open(os.path.join(HERE, "..", "scripts", "part_library.gd")).read()
    return {m.group(1): float(m.group(2)) for m in
            re.finditer(r'^\t"([a-z_]+)": \["[^"]*", "[^"]*", Vector3\([^)]*\), ([0-9.]+)', text, re.M)}


FILL = _library_fill()


# Colours.
BODY = "#e8e9eb"
ACCENT = "#d4202a"
CARBON = "#1b1c20"
BLACK = "#0c0d10"
STEEL = "#8a8f97"
TYRE = "#141414"
TINT = "#20262e"
GUNMETAL = "#3a3e45"

b = Build("Speirling Strike", pad_width=512)

M = 4.0                  # cells per metre
XN = 470.0               # the nose, 10 m in from the pad's east edge
ZC = 80.0                # the centreline
SIDES = (1, -1)          # +1 the left side (-Z), -1 the right (+Z)
FWD, AFT = [1, 0, 0], [-1, 0, 0]
LEFT, RIGHT = [0, 0, -1], [0, 0, 1]
UP, DOWN = [0, 1, 0], [0, -1, 0]


def snap(v):
    return round(v * 400.0) / 400.0


def box(a0, a1, w0, w1, h0, h1):
    """A box a0 to a1 back from the nose, w0 to w1 out to the left, h0 to h1 up."""
    xs = sorted((XN - snap(a0) * M, XN - snap(a1) * M))
    zs = sorted((ZC - snap(w0) * M, ZC - snap(w1) * M))
    return (xs[0], xs[1], snap(h0) * M, snap(h1) * M, zs[0], zs[1])


def sbox(s, w0, w1, a0, a1, h0, h1):
    """A box w0 to w1 out from the centreline on side s."""
    return box(a0, a1, s * w0, s * w1, h0, h1)


def side(s):
    return LEFT if s > 0 else RIGHT


def axes_from(x, y):
    return (list(x), list(y), cross(x, y))


def part(ptype, bx, axes, color, **kw):
    kw.setdefault("material", MAT)
    return b.add(ptype, bx, axes, color, **kw)


def blk(bx, color, **kw):
    return part("block", bx, IDENT, color, **kw)


def wedge(bx, full_a, full_b, color, **kw):
    kw.setdefault("material", MAT)
    return b.wedge(bx, full_a, full_b, color, **kw)


# ---------------------------------------------------------------------------
# The running gear: four double wishbones.
#
# Each corner: the tyre on a hub motor; at the back the hub motor's housing
# on the upright, at the front on a knuckle that a servo over the tyre
# turns (the steering: the servo pushes straight on the knuckle, with
# nothing light or springy between it and the wheel). The upright hangs
# between the arms' outer ends on hinges along the car, so it rises and
# falls with the arms but can't turn. The lower arm turns on a motor at the
# tub's side (its spring and damper: the logic sets its torque from the
# arm's travel and speed, a spring made of logic, so the car can hold its
# height under any downforce); the upper arm on a hinge whose angle tells
# the logic the travel, and whose limits are the bump and droop stops.
# Real tie rods and ball joints were tried first: the game's joints give a
# little under load, and with light rods and arms in the loop the front
# wheels shimmied at speed until they shook their motors apart.
A_F, A_R = 1.05, 3.65            # the axles, back from the nose
D_F, D_R = 0.62, 0.68            # tyre diameters
W_F, W_R = 0.26, 0.32            # tyre widths
IN_F, IN_R = 0.70, 0.62          # the tyres' inner faces, out from the centreline
T_F, T_R = 0.18, 0.14            # the tub's half width at the front and rear pivots
H_LO = 0.14                      # the lower arms' middle, up from the ground (as built)
H_UP_F, H_UP_R = 0.46, 0.50      # the upper arms'
STEEL_M = "steel"
ARM_M = "aluminum"
UNSPRUNG_M = "aluminum"          # the uprights, knuckles, joints
TOP_SPEED = 89.0                 # m/s at the hub motors' max speed: 320 km/h, a limiter
                                 # (past about 330 km/h it gets twitchy in yaw)
TORQUE_F, TORQUE_R = 2600.0, 3200.0
SUS_TORQUE = 8000.0              # N m: the most the spring motors push
STEER_TORQUE = 3000.0           # N m: the steering servos (a stiffer one only fights the arms)
K_SPRING = float(os.environ.get("FANCAR_K", "150000"))   # N/m at the wheel (the suspension, below)
C_HEAVE = float(os.environ.get("FANCAR_CH", "4000"))     # N s/m at each wheel


def rpm_for(diameter):
    return round(TOP_SPEED / (diameter / 2.0) * 60.0 / (2.0 * math.pi))


CORNERS = {}      # (s, "F"/"R") -> dict of the parts and the geometry


def corner(s, end):
    front = end == "F"
    a_c = A_F if front else A_R
    D, W, tin, T = (D_F, W_F, IN_F, T_F) if front else (D_R, W_R, IN_R, T_R)
    h_up = H_UP_F if front else H_UP_R
    r = D / 2.0
    # Out from the centreline: the upright, (the knuckle's web,) the hub motor, the tyre.
    hub_w = tin - 0.08
    uw1 = tin - 0.14 if front else hub_w
    uw0 = uw1 - 0.06
    c = {"a": a_c, "h_up": h_up}
    c["tyre"] = part("wheel", sbox(s, tin, tin + W, a_c - r, a_c + r, 0.0, D), axes_from(side(s), UP), TYRE,
                     material="rubber", settings={"free_spinning": False})
    c["hub"] = part("motor", sbox(s, hub_w, tin, a_c - 0.09, a_c + 0.09, r - 0.09, r + 0.09),
                    axes_from(UP, side(s)), STEEL, material=STEEL_M,
                    settings={"max_torque": TORQUE_F if front else TORQUE_R, "max_speed": rpm_for(D),
                              "acceleration": 100000.0, "when_idle": "Spin freely",
                              "speed_input": "Torque (a throttle)"})
    first = len(b.parts)
    lo_top = H_LO + 0.02
    # The arms are wide A-arms, each on two pins at the tub (one at each end
    # of the arm, on one line along the car) and two at the upright: four
    # pins a side, so the upright can only rise and fall, never turn.
    # The lower arm runs out under the upright; its pins there stand under
    # the upright. Its back pin at the tub is the spring motor (its output
    # face forward), its front one a free hinge. The upper arm's back pin is
    # the hinge whose angle the logic reads (positive is bump on both sides);
    # its limits are the bump and droop stops.
    blk(sbox(s, T + 0.08, uw1, a_c - 0.14, a_c + 0.14, H_LO - 0.02, lo_top), CARBON, material=ARM_M)
    for (p0, p1) in ((-0.12, -0.04), (0.04, 0.12)):
        part("hinge", sbox(s, uw0, uw1, a_c + p0, a_c + p1, lo_top, lo_top + 0.08), axes_from(FWD, UP), STEEL,
             material=UNSPRUNG_M)
        part("hinge", sbox(s, uw0 - 0.08, uw0, a_c + p0, a_c + p1, h_up - 0.04, h_up + 0.04),
             axes_from(FWD, side(s)), STEEL, material=UNSPRUNG_M)
    blk(sbox(s, uw0, uw1, a_c - 0.12, a_c + 0.12, lo_top + 0.08, h_up + 0.04), STEEL, material=UNSPRUNG_M)
    blk(sbox(s, T + 0.12, uw0 - 0.08, a_c - 0.22, a_c + 0.22, h_up - 0.02, h_up + 0.02), CARBON, material=ARM_M)
    c["spring"] = part("motor", sbox(s, T, T + 0.12, a_c + 0.14, a_c + 0.28, H_LO - 0.06, H_LO + 0.06),
                       axes_from(UP, FWD), BLACK, material=STEEL_M,
                       settings={"max_torque": SUS_TORQUE, "max_speed": 100000.0, "acceleration": 1000000.0,
                                 "when_idle": "Spin freely", "speed_input": "Torque (a throttle)"})
    part("hinge", sbox(s, T, T + 0.12, a_c - 0.24, a_c - 0.14, H_LO - 0.04, H_LO + 0.04), axes_from(FWD, side(s)),
         BLACK, material=ARM_M)
    c["hinge"] = part("hinge", sbox(s, T, T + 0.12, a_c + 0.12, a_c + 0.22, h_up - 0.04, h_up + 0.04),
                      axes_from(FWD if s > 0 else AFT, side(s)), BLACK, material=ARM_M,
                      settings={"limited": True, "min_angle": -20.0, "max_angle": 14.0,
                                "friction": 150.0})
    part("hinge", sbox(s, T, T + 0.12, a_c - 0.22, a_c - 0.12, h_up - 0.04, h_up + 0.04), axes_from(FWD, side(s)),
         BLACK, material=ARM_M)
    if front:
        # The steering: a servo straight over the tyre's middle, so the
        # wheel turns about its own centre and the road's pull on the tyre
        # doesn't try to steer it. The servo hangs under a neck that reaches
        # from the top of the upright out over the tyre; the knuckle hangs
        # from the servo: a plate over the tyre and a web down its inside to
        # the hub motor, clear of the upright.
        wc = tin + W / 2.0
        c["steer"] = part("servo", sbox(s, wc - 0.06, wc + 0.06, a_c - 0.06, a_c + 0.06, D + 0.08, D + 0.20),
                          axes_from(FWD, DOWN), BLACK, material=UNSPRUNG_M,
                          settings={"default_angle": 0.0, "positive_angle": 30.0, "negative_angle": -30.0,
                                    "speed": 300.0, "easing": 4000.0, "max_torque": STEER_TORQUE,
                                    "when_idle": "Return to default angle"})
        blk(sbox(s, uw0, wc + 0.08, a_c - 0.07, a_c + 0.07, D + 0.20, D + 0.24), STEEL, material=UNSPRUNG_M)
        blk(sbox(s, uw0, uw1, a_c - 0.07, a_c + 0.07, h_up + 0.04, D + 0.20), STEEL, material=UNSPRUNG_M)
        blk(sbox(s, hub_w - 0.03, wc + 0.08, a_c - 0.10, a_c + 0.10, D + 0.04, D + 0.08), STEEL, material=UNSPRUNG_M)
        blk(sbox(s, hub_w - 0.03, hub_w, a_c - 0.10, a_c + 0.10, r - 0.13, D + 0.04), STEEL, material=UNSPRUNG_M)
    c["parts"] = list(range(first, len(b.parts))) + [c["tyre"], c["hub"]]
    c["arm_lower"] = (uw0 + uw1) / 2.0 - (T + 0.06)      # pivot to ball joint, m
    c["arm_upper"] = (uw0 - 0.04) - (T + 0.06)
    CORNERS[(s, end)] = c


def wheel_block(s, end):
    """Swaps a corner's wishbones, upright, hub motor, tyre and steering servo
    for one wheel block in the place of the lower arm's spring motor, at the
    tub: the same tyre where it was, the same motor and steering, all their
    mass. Its spring and damper do what the logic's did (the stiffness and
    the heave damping); the load the logic added comes in at its Push input."""
    c = CORNERS[(s, end)]
    front = end == "F"
    a_c = c["a"]
    D, W, tin, T = (D_F, W_F, IN_F, T_F) if front else (D_R, W_R, IN_R, T_R)
    start = c["tyre"]
    def kg(parts_):
        return sum(p_["size"][0] * p_["size"][1] * p_["size"][2] / 64.0 * FILL.get(p_["type"], 1.0)
                   * material_density(p_["material"]) for p_ in parts_)
    corner_kg = kg(b.parts[start:])
    tyre_kg = kg([b.parts[c["tyre"]]])
    tyre_at = b.parts[c["tyre"]]["pos"]
    del b.parts[start:]
    x_axis, y_axis = side(s), UP
    axes = axes_from(x_axis, y_axis)
    mount = sbox(s, T, T + 0.12, a_c + 0.14, a_c + 0.28, H_LO - 0.06, H_LO + 0.06)
    middle = [(mount[0] + mount[1]) / 2.0, (mount[2] + mount[3]) / 2.0, (mount[4] + mount[5]) / 2.0]
    d = [tyre_at[i] - middle[i] for i in range(3)]
    off = [sum(d[i] * ax[i] for i in range(3)) for ax in axes]
    bump = math.radians(14.0) * c["arm_upper"] * M
    droop = math.radians(20.0) * c["arm_upper"] * M
    settings = {
        "wheel_x": round(off[0], 3), "wheel_y": round(off[1], 3), "wheel_z": round(off[2], 3),
        "diameter": D * M, "width": W * M, "tyre_material": "rubber", "tyre_color": TYRE,
        "mass": round(corner_kg, 2), "wheel_mass": round(tyre_kg, 2), "hub_friction": 0.0,
        "max_torque": TORQUE_F if front else TORQUE_R, "max_speed": rpm_for(D), "acceleration": 100000.0,
        "when_idle": "Spin freely", "speed_input": "Torque (a throttle)",
        "spring_length": 1.0, "rest_length": 1.0, "stiffness": K_SPRING, "damping": C_HEAVE,
        "travel_up": round(bump, 3), "travel_down": round(droop, 3),
    }
    if front:
        settings.update({"steers": True, "default_angle": 0.0, "positive_angle": 30.0, "negative_angle": -30.0,
                         "speed": 300.0, "easing": 4000.0, "steer_idle": "Return to default angle",
                         "steer_reverse": True,   # the servo stood upside down over the tyre
                         "pivot_x": round(off[0], 3), "pivot_z": round(off[2], 3)})
    block = part("wheel_block", mount, axes, BLACK, material=STEEL_M, settings=settings)
    for k_ in ("tyre", "hub", "spring", "hinge"):
        c[k_] = block
    if front:
        c["steer"] = block
    c["parts"] = [block]


for s in SIDES:
    for end in ("F", "R"):
        corner(s, end)
        if not JOINTED:
            wheel_block(s, end)

# ---------------------------------------------------------------------------
# The body. The tub runs down the middle: the nose and the front bulkhead the
# front arms hang from, the cockpit under a smoked canopy, the spine behind
# it (the missile cells), the rear bulkhead the rear arms hang from, and the
# diffuser. Sidepods either side between the wheels hold the battery in their
# floors, a fan each, and up front a pop-up weapons pod each.
# The tub's shell.
wedge(box(0.00, 0.30, -0.15, 0.15, 0.12, 0.34), DOWN, AFT, BODY)                 # the nose's tip
blk(box(0.30, 0.80, -0.15, 0.15, 0.12, 0.40), BODY)
wedge(box(0.30, 0.80, -0.15, 0.15, 0.40, 0.52), DOWN, AFT, BODY)
blk(box(0.80, 1.45, -T_F, T_F, 0.10, 0.52), BODY)                                # the front bulkhead
blk(box(0.80, 1.45, -0.03, 0.03, 0.52, 0.54), ACCENT)                           # a red stripe
# The cockpit: floor, sides, dash and the bulkhead behind the seat.
CK = (1.45, 2.50)
for (a0, a1, w0, w1) in ((CK[0], 1.82, -0.30, 0.30), (2.40, CK[1], -0.30, 0.30), (1.82, 2.40, -0.30, -0.20),
                         (1.82, 2.40, 0.20, 0.30)):
    blk(box(a0, a1, w0, w1, 0.08, 0.12), CARBON)                                # the floor, round the seat
for s in SIDES:
    blk(sbox(s, 0.24, 0.30, CK[0], CK[1], 0.12, 0.62), BODY)
    blk(sbox(s, 0.18, 0.24, CK[0], 1.62, 0.12, 0.62), BODY)                     # the dash's sides
blk(box(CK[0], 1.62, -0.18, 0.18, 0.12, 0.52), BODY)                             # the dash
blk(box(2.40, CK[1], -0.24, 0.24, 0.12, 0.62), BODY)                             # behind the seat
SEAT = part("seat", box(1.82, 2.40, -0.20, 0.20, 0.08, 0.22), axes_from(RIGHT, UP), BLACK, material="foam",
            settings={"g_proof": True})
# The canopy: one smoked bubble over the cockpit. From inside, its faces
# look away and aren't drawn, so the driver sees out through it.
# The windscreen is one flat slope from the dash up to the roll hoop, the
# driver's eyes inside it; a rounded fairing behind runs down to the spine.
CANOPY_TOP = 1.16
wedge(box(1.62, 2.40, -0.24, 0.24, 0.62, CANOPY_TOP), DOWN, AFT, TINT)
part("rounded_wedge", box(2.40, 2.70, -0.24, 0.24, 0.62, CANOPY_TOP), axes_from(AFT, UP), TINT)
CAMERA = part("camera", box(2.34, 2.38, -0.03, 0.03, 1.06, 1.10), axes_from(RIGHT, UP), BLACK,
              material="plastic", settings={"fov": 80.0})
b.link(CAMERA, "seat", SEAT, "occupied")

# The spine behind the cockpit: eight missile cells, two across and four
# along, open on top; the missiles stand on reload gates in their floors.
SP = (2.70, 3.40)
SPINE_W = 0.17
SPINE_TOP = 0.80
VLS_A = [2.74 + 0.16 * i for i in range(4)]        # each row's front
VLS_W = (0.02, 0.15)                               # a cell's sides, out from the middle
VLS_FLOOR = 0.12
blk(box(CK[1], SP[0], -0.24, 0.24, 0.08, 0.62), BODY)                            # under the canopy's tail
blk(box(SP[0], SP[1], -SPINE_W, SPINE_W, 0.08, VLS_FLOOR), BODY)                 # the cells' floor
for s in SIDES:
    blk(sbox(s, VLS_W[1], SPINE_W, SP[0], SP[1], VLS_FLOOR, SPINE_TOP), BODY)    # the side walls
blk(box(SP[0], VLS_A[0], -VLS_W[1], VLS_W[1], VLS_FLOOR, SPINE_TOP), BODY)      # the front wall
blk(box(VLS_A[3] + 0.16, SP[1], -VLS_W[1], VLS_W[1], VLS_FLOOR, SPINE_TOP), BODY)   # the back wall
blk(box(SP[0], SP[1], -VLS_W[0], VLS_W[0], VLS_FLOOR, SPINE_TOP), CARBON)        # the middle wall
for i in range(1, 4):
    blk(box(VLS_A[i] - 0.01, VLS_A[i] + 0.01, -VLS_W[1], -VLS_W[0], VLS_FLOOR, SPINE_TOP), CARBON)
    blk(box(VLS_A[i] - 0.01, VLS_A[i] + 0.01, VLS_W[0], VLS_W[1], VLS_FLOOR, SPINE_TOP), CARBON)
for s in SIDES:
    blk(sbox(s, SPINE_W - 0.01, SPINE_W, SP[0], SP[1], SPINE_TOP - 0.05, SPINE_TOP), ACCENT)   # red edges
# The rear bulkhead (the rear arms hang from it) and the diffuser.
blk(box(SP[1], 4.30, -T_R, T_R, 0.08, 0.58), BODY)
wedge(box(SP[1], 3.70, -SPINE_W, SPINE_W, 0.58, SPINE_TOP), DOWN, FWD, BODY)
for s in SIDES:
    wedge(sbox(s, T_R, 0.56, 4.00, 4.40, 0.10, 0.30), DOWN, FWD, CARBON)        # the diffuser's sides
blk(box(4.30, 4.40, -T_R, T_R, 0.08, 0.40), CARBON)

# The sidepods: between the wheels, 0.30 to 0.92 m out. Floors of battery
# (steel, the weight low and wide); walls; a top with two holes, the weapons
# bay up front and the fan's well behind it.
PODS = (1.55, 3.25)
SP_IN, SP_OUT = 0.30, 0.92
SP_TOP = 0.55
BAY_A, BAY_W = (1.62, 2.24), (0.38, 0.86)
WELL_A, WELL_W = (2.30, 2.90), (0.33, 0.89)
FAN_A, FAN_W, FAN_R = 2.60, 0.61, 0.27
for s in SIDES:
    for (a0, a1) in ((PODS[0], WELL_A[0]), (WELL_A[1], PODS[1])):
        blk(sbox(s, SP_IN, SP_OUT, a0, a1, 0.08, 0.11), STEEL, material="steel")            # the battery
    blk(sbox(s, SP_IN, WELL_W[0], PODS[0], PODS[1], 0.11, SP_TOP - 0.05), BODY)            # the inner wall
    blk(sbox(s, WELL_W[1], SP_OUT, PODS[0], PODS[1], 0.11, SP_TOP - 0.05), BODY)           # the outer wall
    blk(sbox(s, WELL_W[0], WELL_W[1], PODS[0], 1.60, 0.11, SP_TOP - 0.05), BODY)           # the front wall
    blk(sbox(s, WELL_W[0], WELL_W[1], 3.10, PODS[1], 0.11, SP_TOP - 0.05), BODY)           # the back
    blk(sbox(s, WELL_W[0], WELL_W[1], WELL_A[1], 3.10, 0.11, 0.20), BODY)
    # The top.
    t0 = SP_TOP - 0.05
    blk(sbox(s, SP_IN, SP_OUT, PODS[0], BAY_A[0], t0, SP_TOP), BODY)
    blk(sbox(s, SP_IN, BAY_W[0], BAY_A[0], BAY_A[1], t0, SP_TOP), BODY)
    blk(sbox(s, BAY_W[1], SP_OUT, BAY_A[0], BAY_A[1], t0, SP_TOP), BODY)
    blk(sbox(s, SP_IN, SP_OUT, BAY_A[1], WELL_A[0], t0, SP_TOP), ACCENT)
    blk(sbox(s, SP_IN, WELL_W[0], WELL_A[0], WELL_A[1], t0, SP_TOP), BODY)
    blk(sbox(s, WELL_W[1], SP_OUT, WELL_A[0], WELL_A[1], t0, SP_TOP), BODY)
    blk(sbox(s, SP_IN, SP_OUT, WELL_A[1], PODS[1], t0, SP_TOP), BODY)
    # The sidepod's nose, sloping down to the floor, and its tail.
    wedge(sbox(s, SP_IN, SP_OUT, 1.45, PODS[0], 0.11, SP_TOP), DOWN, AFT, BODY)
    wedge(sbox(s, SP_IN, SP_OUT, PODS[1], 3.30, 0.08, SP_TOP), DOWN, FWD, BODY)
    # Between the sidepod and the spine.
    blk(sbox(s, SPINE_W, SP_IN, CK[1], PODS[1], 0.08, SP_TOP), BODY)

# The fans: in each sidepod's well, a beam across the bottom, a motor on it,
# the fan on the motor turning about the up axis (the left one way, the
# right the other) and a spinner on top. Blade pitch one way pushes air up
# and the car down; the other way lifts it.
FAN_RPM = 4500.0          # the game holds anything to 500 rad/s (4775 rpm)
FAN_BLADES = 12
FANS, FAN_MOTORS = {}, {}
for s in SIDES:
    blk(sbox(s, WELL_W[0], WELL_W[1], FAN_A - 0.04, FAN_A + 0.04, 0.11, 0.15), CARBON)
    FAN_MOTORS[s] = b.along("motor", sbox(s, FAN_W - 0.08, FAN_W + 0.08, FAN_A - 0.08, FAN_A + 0.08, 0.15, 0.31), UP,
                            BLACK, material=MAT,
                            settings={"max_torque": 1000000.0, "max_speed": FAN_RPM, "acceleration": 3000.0,
                                      "when_idle": "Hold still", "speed_input": "Target speed"})
    FANS[s] = b.along("propeller", sbox(s, FAN_W - FAN_R, FAN_W + FAN_R, FAN_A - FAN_R, FAN_A + FAN_R, 0.31, 0.33),
                      UP, CARBON, material=MAT, settings={"blades": float(FAN_BLADES), "pitch": 0.0})
    b.along("cone", sbox(s, FAN_W - 0.07, FAN_W + 0.07, FAN_A - 0.07, FAN_A + 0.07, 0.33, 0.42), UP, ACCENT,
            material=MAT)
K_FAN = math.pi * FAN_R ** 2 * 0.04 * FAN_BLADES    # one disc's area x the blades' factor

# The wings. Front: a main plane and a flap between end plates, under the
# nose. Back: a plane and a flap on two pylons, end plates down the sides,
# clear of the tyres.
blk(box(0.04, 0.42, -0.94, 0.94, 0.07, 0.10), CARBON)
wedge(box(0.28, 0.46, -0.94, 0.94, 0.10, 0.17), DOWN, AFT, ACCENT)
for s in SIDES:
    blk(sbox(s, 0.92, 0.95, 0.00, 0.50, 0.07, 0.26), CARBON)
    blk(sbox(s, 0.10, 0.14, 0.10, 0.30, 0.10, 0.12), CARBON)                     # the struts to the nose
RW_A = (3.98, 4.42)
RW_H = 0.92
for s in SIDES:
    blk(sbox(s, 0.03, 0.06, 4.00, 4.28, 0.58, RW_H), CARBON)                     # the pylons
    blk(sbox(s, 0.80, 0.83, 4.02, RW_A[1], 0.50, RW_H + 0.12), CARBON)           # the end plates
blk(box(RW_A[0], 4.28, -0.80, 0.80, RW_H, RW_H + 0.04), CARBON)
wedge(box(4.22, RW_A[1], -0.80, 0.80, RW_H + 0.04, RW_H + 0.12), DOWN, FWD, ACCENT)

# ---------------------------------------------------------------------------
# The weapons pods: one in each sidepod's bay, on a piston. Down, its lid is
# flush with the sidepod's top; armed, the piston lifts it 0.5 m, so its two
# missiles and two guns look out over the front wheels' steering, and its
# lid is still below the driver's eyes.
LIFT = 0.50
POD_A = (BAY_A[0] + 0.01, BAY_A[1] - 0.01)
POD_W = (BAY_W[0] + 0.01, BAY_W[1] - 0.01)
POD_FLOOR = 0.37                                  # the pod's underside
TUBE_H = (0.40, 0.50)                             # the weapons' slot, under the lid
PISTONS = {}
GUN_SET = {"fire_rate": 20.0, "range": 1500.0, "unlimited_ammo": True, "cone": 30.0, "trigger": "Fire input only",
           "aims": "A target near your aim (locks on)", "round_blast": 1.5}
GUN_AXES = axes_from(RIGHT, UP)                   # its -Z forward
SEEKER_AXES = axes_from(RIGHT, UP)                # its -Z (the eye) forward
SEEKER_UP = axes_from(FWD, RIGHT)                 # its -Z up
GUNS = []
MISSILES = []          # (rack, rocket, fuse, warhead), the forward ones
SEEK_FWD = {"looks_for": "Air, then ground", "range": 3000.0, "cone": 25.0, "all_round": 0.0,
            "steer": "When let go", "turn_g": 30.0, "delay": 0.3, "fuse": 5.0, "spread": True}
MAT_M = "aluminum"
BLAST = 12.0
MISSILE_KG = []


def missile(nose, tail, w0, w1, h0, h1, direction, seek):
    """A missile from its nose to its tail along `direction` (FWD or UP), on
    a reload gate behind it. Returns (rack, rocket, fuse, warhead) and the
    indices of its parts."""
    first = len(b.parts)
    if direction == FWD:
        def seg(x0, x1):
            return box(nose + x0, nose + x1, w0, w1, h0, h1)
        axes_eye = SEEKER_AXES
        gate_axes = axes_from(RIGHT, FWD)          # its +Y face (the rail) forward
        length = tail - nose
    else:
        def seg(x0, x1):
            return box(w0[0], w0[1], w1[0], w1[1], nose - x1, nose - x0)
        axes_eye = SEEKER_UP
        gate_axes = IDENT                          # its +Y face up
        length = nose - tail
    rocket_len = length - 0.35
    b.along("cone", seg(0.0, 0.10), direction, WHITE, material=MAT_M)
    warhead = part("explosive_block", seg(0.10, 0.20), IDENT, ACCENT, material=MAT_M,
                   settings={"blast_radius": BLAST})
    seek_i = part("seeker", seg(0.20, 0.26), axes_eye, BLACK, material=MAT_M, settings=dict(seek))
    det = part("impact_detector", seg(0.26, 0.31), IDENT, WHITE, material=MAT_M,
               settings={"threshold": 150.0, "pulse": 0.2})
    fuse = part("boolean_gate", seg(0.31, 0.35), IDENT, WHITE, material=MAT_M,
                settings={"operation": "OR", "seconds": 1.0, "visible_after_spawn": True},
                links={"a": {"part": det, "output": "triggered"}, "b": {"part": seek_i, "output": "near"}})
    rocket = part("solid_rocket", seg(0.35, 0.35 + rocket_len), axes_eye, WHITE, material=MAT_M,
                  settings={"thrust": 0.0, "burn_time": 2.5, "ideal": False})
    parts_ = list(range(first, len(b.parts)))
    rack = part("reload_gate", seg(length, length + 0.04), gate_axes, YELLOW, material="steel",
                settings={"reload_time": 5.0, "reloads": 0.0, "safe_time": 0.4, "push_speed": 20.0})
    return (rack, rocket, fuse, warhead), parts_


WHITE = "#eef0f3"
YELLOW = "#e8c020"
for s in SIDES:
    PISTONS[s] = part("piston", sbox(s, 0.57, 0.67, 1.88, 1.98, 0.11, POD_FLOOR), IDENT, GUNMETAL,
                      material="steel",
                      settings={"current_length": 0.0, "target_length": round(LIFT * 4, 3),
                                "max_length": round(LIFT * 4, 3), "speed": 1.2, "easing": 8.0,
                                "max_force": 400000.0, "when_idle": "Return to starting length"})
    blk(sbox(s, POD_W[0], POD_W[1], POD_A[0], POD_A[1], POD_FLOOR, TUBE_H[0]), GUNMETAL)       # the floor
    blk(sbox(s, POD_W[0], POD_W[1], POD_A[0], POD_A[1], TUBE_H[1], SP_TOP), BODY)              # the lid
    blk(sbox(s, POD_W[0], POD_W[1], POD_A[1] - 0.03, POD_A[1], TUBE_H[0], TUBE_H[1]), GUNMETAL)   # the back
    # Two missiles, inside; two guns, outside.
    for (w0, w1) in ((0.41, 0.52), (0.56, 0.67)):
        lo, hi = sorted((s * w0, s * w1))
        m_, parts_ = missile(POD_A[0] + 0.01, POD_A[1] - 0.07, lo, hi, TUBE_H[0] + 0.01, TUBE_H[1] - 0.01,
                             FWD, SEEK_FWD)
        MISSILES.append(m_)
        MISSILE_KG.append(parts_)
    for (w0, w1) in ((0.53, 0.55), (0.68, 0.70)):
        blk(sbox(s, w0, w1, POD_A[0], POD_A[1] - 0.03, TUBE_H[0], TUBE_H[1]), GUNMETAL)       # the walls
    for (w0, w1) in ((0.71, 0.77), (0.78, 0.84)):
        GUNS.append(part("hitscan_gun", sbox(s, w0, w1, POD_A[0], POD_A[0] + 0.40, 0.42, 0.48), GUN_AXES,
                         BLACK, material="steel", settings=dict(GUN_SET)))
        blk(sbox(s, w0, w1, POD_A[0] + 0.40, POD_A[1] - 0.03, 0.42, 0.48), GUNMETAL)
    blk(sbox(s, 0.70, POD_W[1], POD_A[0], POD_A[1] - 0.03, TUBE_H[0], 0.42), GUNMETAL)
    blk(sbox(s, 0.70, POD_W[1], POD_A[0], POD_A[1] - 0.03, 0.48, TUBE_H[1]), GUNMETAL)
    blk(sbox(s, 0.77, 0.78, POD_A[0] + 0.40, POD_A[1] - 0.03, 0.42, 0.48), GUNMETAL)

# The barrage: eight missiles standing in the spine's cells, noses up.
SEEK_UP = {"looks_for": "Air, then ground", "range": 3000.0, "cone": 30.0, "all_round": 3000.0,
           "steer": "When let go", "turn_g": 60.0, "delay": 0.35, "fuse": 5.0, "spread": False}
VLS = []
VLS_SEEKERS = []
for i in range(4):
    for s in SIDES:
        w0, w1 = sorted((s * (VLS_W[0] + 0.01), s * (VLS_W[1] - 0.01)))
        a0 = VLS_A[i] + 0.02
        m_, parts_ = missile(SPINE_TOP - 0.04, VLS_FLOOR + 0.04, (a0, a0 + 0.12), (w0, w1), None, None, UP, SEEK_UP)
        VLS.append(m_)
        VLS_SEEKERS.append(parts_[2])
        VLS_PARTS = parts_

# The forward missiles' rockets push 40 g of the missile's own weight for
# 2.5 s; the barrage's 25 g for 3 s, so they come over the top tight
# enough to dive on something only a kilometre or two off.
def weight_of(parts_):
    return sum(b.parts[i]["size"][0] * b.parts[i]["size"][1] * b.parts[i]["size"][2] / 64.0
               * FILL.get(b.parts[i]["type"], 1.0) * 2700.0 for i in parts_)


missile_kg = weight_of(MISSILE_KG[0])
THRUST = round(40.0 * 9.81 * missile_kg, -1)
THRUST_VLS = round(25.0 * 9.81 * weight_of(VLS_PARTS), -1)
for (_rack, rocket, _fuse, _warhead) in MISSILES:
    b.parts[rocket]["settings"]["thrust"] = THRUST
for (_rack, rocket, _fuse, _warhead) in VLS:
    b.parts[rocket]["settings"]["thrust"] = THRUST_VLS
    b.parts[rocket]["settings"]["burn_time"] = 3.0

# The targeting seeker on the dash (it only looks: its lock is drawn on the
# screen), and flare dispensers either side of the rear bulkhead.
TARGETING = part("seeker", box(1.50, 1.58, -0.04, 0.04, 0.52, 0.58), SEEKER_AXES, BLACK, material="plastic",
                 settings={"looks_for": "Air, then ground", "range": 3000.0, "cone": 25.0, "all_round": 0.0,
                           "steer": "Never", "turn_g": 0.0, "delay": 0.0, "fuse": 0.0, "spread": False})
FLARES = []
for s in SIDES:
    FLARES.append(part("countermeasures", sbox(s, T_R, T_R + 0.10, 4.18, 4.30, 0.40, 0.50), IDENT, GUNMETAL,
                       material="steel", settings={"kind": "Flares", "salvo": 4.0, "gap": 0.12, "load": 60.0}))

# ---------------------------------------------------------------------------
# The cold-gas jets, hidden in the body (they run on nothing, as a game's
# compressed air would). Each pushes along its own -Z, either way. In the
# nose: one up-and-down (pitch) and one side-to-side (yaw); in the tail the
# same pair; in each sidepod's tip, one up-and-down (roll); and in the tail
# one pushing forward (and back).
JET_V = axes_from(FWD, RIGHT)         # -Z up
JET_S = axes_from(UP, FWD)            # -Z to the right
JET_F = axes_from(UP, LEFT)           # -Z forward
JET_PITCH, JET_YAW, JET_ROLL = 6000.0, 4000.0, 6000.0
JET_PUSH = 9000.0
JETS = {
    "nose_v": part("thruster", box(0.40, 0.50, -0.05, 0.05, 0.18, 0.28), JET_V, BODY,
                   settings={"thrust": JET_PITCH, "ideal": True}),
    "nose_s": part("thruster", box(0.55, 0.65, -0.05, 0.05, 0.18, 0.28), JET_S, BODY,
                   settings={"thrust": JET_YAW, "ideal": True}),
    "tail_v": part("thruster", box(4.10, 4.20, -0.05, 0.05, 0.18, 0.28), JET_V, BODY,
                   settings={"thrust": JET_PITCH, "ideal": True}),
    "tail_s": part("thruster", box(3.95, 4.05, -0.05, 0.05, 0.18, 0.28), JET_S, BODY,
                   settings={"thrust": JET_YAW, "ideal": True}),
    "push": part("thruster", box(4.30, 4.40, -0.05, 0.05, 0.40, 0.50), JET_F, CARBON,
                 settings={"thrust": JET_PUSH, "ideal": True}),
}
for s in SIDES:
    JETS["roll_%d" % s] = part("thruster", sbox(s, 0.74, 0.84, 3.12, 3.22, 0.20, 0.30), JET_V, BODY,
                               settings={"thrust": JET_ROLL, "ideal": True})

# The sensors: speed, attitude and height in the rear bulkhead, a
# ground-distance sensor under the floor looking down.
SPEED = part("speed_sensor", box(3.50, 3.56, -0.04, 0.04, 0.30, 0.36), axes_from(RIGHT, UP), BLACK,
             material=MAT)
ATT = part("attitude_sensor", box(3.50, 3.56, -0.04, 0.04, 0.40, 0.46), axes_from(RIGHT, UP), BLACK,
           material=MAT)
ALT = part("altitude_sensor", box(3.60, 3.66, -0.04, 0.04, 0.30, 0.36), IDENT, BLACK, material=MAT)
GROUND = part("distance_sensor", box(2.56, 2.64, -0.04, 0.04, 0.05, 0.08), axes_from(FWD, LEFT), BLACK,
              material=MAT, settings={"range": 400.0})

LOGIC = {"gamepad_input", "input_block", "number_gate", "boolean_gate", "pid_controller", "camera", "mouse_click"}
DENSITY = {}


def weigh(parts, only=None):
    mass = mx = my = mz = 0.0
    for p_ in parts:
        if p_["type"] in LOGIC or (only and not only(p_)):
            continue
        sx, sy, sz = p_["size"]
        material = p_["material"]
        if material not in DENSITY:
            DENSITY[material] = material_density(material)
        m = sx * sy * sz / 64.0 * FILL.get(p_["type"], 1.0) * DENSITY[material]
        at = list(p_["pos"])
        if p_["type"] == "wheel_block":
            m = p_["settings"]["mass"]   # all it stands for: wheel, hub, upright, arms, at its wheel
            st = p_["settings"]
            for k_, ax in (("wheel_x", "x_axis"), ("wheel_y", "y_axis"), ("wheel_z", "z_axis")):
                at = [at[i] + st[k_] * p_[ax][i] for i in range(3)]
        mass += m
        mx += m * at[0]
        my += m * at[1]
        mz += m * at[2]
    return mass, (mx / mass, my / mass, mz / mass)


# ---------------------------------------------------------------------------
# Logic: weightless and hidden once spawned, in rows on the pad's floor.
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


def pad(control, deadzone=0.08, curve=1.0, mode="Hold"):
    return logic("gamepad_input", {"control": control, "mode": mode, "curve": curve, "deadzone": deadzone,
                                   "scale": 1.0, "output": "One control"})


def key(k, second=None, mode="Hold"):
    return logic("input_block", {"key": k, "mode": mode,
                                 "output": "Number from two keys" if second else "Boolean",
                                 "second_key": second or ""})


def gate(op, a=None, b_=None, c=None, value=0.0):
    links = {}
    for port, src in (("a", a), ("b", b_), ("c", c)):
        if src is not None:
            links[port] = src
    return logic("number_gate", {"operation": op, "value": value}, links)


def bgate(op, a=None, b_=None, seconds=1.0):
    links = {}
    for port, src in (("a", a), ("b", b_)):
        if src is not None:
            links[port] = src
    return logic("boolean_gate", {"operation": op, "seconds": seconds}, links)


def V(i):
    return (i, "value")


def R(i):
    return (i, "result")


def T(i):
    return (i, "is_true")


def O(i):
    return (i, "output")


FV = (SPEED, "forward")
UV = (SPEED, "upward")
one = gate("Constant", value=1.0)


def P(i):
    return (i, "pressed")


def key_mode(k, mode):
    return logic("input_block", {"key": k, "mode": mode, "output": "Boolean", "second_key": ""})


def mouse(button="Left"):
    return logic("mouse_click", {"button": button, "mode": "Hold"})


def num(src):
    """A true/false as 1/0 (a boolean gate's result passed through)."""
    return gate("Multiply", src, value=1.0)


def sym_clamp(x, lim):
    return gate("Max", R(gate("Min", x, value=lim)), value=-lim)


def scaled(src, k):
    return gate("Multiply", src, value=k)


# The masses: everything, and what the springs carry (all but the wheels,
# hubs, uprights, knuckles and arms).
UNSPRUNG = set()
for c in CORNERS.values():
    if JOINTED:   # a wheel block's spring carries its wheel too
        UNSPRUNG.update(c["parts"])
TOTAL_KG, TOTAL_CG = weigh(b.parts)
SPRUNG_KG, SPRUNG_CG = weigh([p_ for i, p_ in enumerate(b.parts) if i not in UNSPRUNG])
SPRUNG_A = (XN - SPRUNG_CG[0]) / M
TOTAL_A = (XN - TOTAL_CG[0]) / M
WB = A_R - A_F
G = 9.81

# ---------------------------------------------------------------------------
# The fans. Driving, their blades push air up through the sidepods and hold
# the car down with DOWNFORCE newtons, at any speed. Hovering (Y / Triangle
# or V flips them), they lift: as much as holds the car at HOVER_H metres
# over the ground, or climbs and sinks as the left stick (E and Q) asks, and
# little jets of cold gas hold it level and turn and push it. Turned back to
# driving in the air, they let it down gently, and they also catch the car
# if it leaves the ground for more than a jump.
DOWNFORCE = float(os.environ.get("FANCAR_DOWNFORCE", "20000"))
HOVER_H = 2.0
GROUND_REST = 0.06            # the ground sensor's height over the road, parked
CLIMB = 5.0                   # m/s at full stick
hover = bgate("XOR", P(pad("Y / Triangle", mode="Toggle")), P(key_mode("V", "Toggle")))
height = gate("Subtract", (GROUND, "distance"), value=GROUND_REST)
# The fans lift while hovering, or once the car is 0.9 m off the ground (a
# jump), until it is back down on its wheels.
landed = bgate("AND", R(bgate("NOT", R(hover))), R(bgate("NOT", T(gate("Compare", R(height), value=0.10)))))
lifting = bgate("Latch", R(bgate("OR", R(hover), T(gate("Compare", R(height), value=0.9)))), R(landed))
stick_y = gate("Add", V(pad("Left stick Y (up +)", 0.15)), V(key("E", "Q")))
stick_y = sym_clamp(R(stick_y), 1.0)
# The height it holds: HOVER_H to start with; while the stick climbs or
# sinks it, the height it would stop at; let go, that's where it stays.
stick_on = gate("Compare", R(gate("Absolute value", R(stick_y))), value=0.1)
hold_h = logic("pid_controller", {"kp": 0.0, "ki": 8.0, "kd": 0.0, "output_min": -10.0, "output_max": 500.0})
stop_at = gate("Add", R(height), R(scaled(UV, 0.37)))
b.link(hold_h, "setpoint", gate("Select", R(stick_on), R(stop_at),
                                R(gate("Select", R(hover), O(hold_h), R(gate("Constant", value=HOVER_H))))), "result")
b.link(hold_h, "measurement", hold_h, "output")
v_hover = gate("Add", R(scaled(R(gate("Subtract", O(hold_h), R(height))), 1.5)), R(scaled(R(stick_y), CLIMB)))
v_hover = gate("Max", R(gate("Min", R(v_hover), value=7.0)), value=-6.0)
# Let down: sink at 0.3 m/s and 0.8 m/s more for every metre up, 4 at most.
v_land = gate("Max", R(gate("Add", R(scaled(R(height), -0.8)), value=-0.3)), value=-4.0)
v_want = gate("Select", R(hover), R(v_hover), R(v_land))
a_up = gate("Max", R(gate("Min", R(scaled(R(gate("Subtract", R(v_want), UV)), 4.0)), value=10.0)), value=-8.0)
# Over the tilt's cosine (1 + tilt^2/2, the tilt in radians).
pitch_r = scaled((ATT, "pitch"), 1.0 / 57.2958)
roll_r = scaled((ATT, "roll"), 1.0 / 57.2958)
tilt2 = gate("Add", R(gate("Multiply", R(pitch_r), R(pitch_r))), R(gate("Multiply", R(roll_r), R(roll_r))))
lift_n = gate("Multiply", R(gate("Add", R(a_up), value=G)), value=TOTAL_KG)
lift_n = gate("Multiply", R(lift_n), R(gate("Add", R(scaled(R(gate("Min", R(tilt2), value=0.5)), 0.5)), value=1.0)))
lift_n = gate("Max", R(lift_n), value=0.0)
# Each fan's push, + up: half the lift, or half the downforce down.
per_fan = gate("Select", R(lifting), R(scaled(R(lift_n), 0.5)), R(gate("Constant", value=-DOWNFORCE / 2.0)))
# The blade speed x that gives that push: x (x - v) = D, D the push over the
# disc's factor x the air's density, v the air coming through (the car's
# upward speed, lifting; downward, pushing down). A guess from a tangent to
# the square root, then Newton's method.
up_sign = gate("Select", R(lifting), R(one), R(gate("Constant", value=-1.0)))
v_ax = gate("Multiply", UV, R(up_sign))
# The air's thickness, from the height: exp(-h / 8500 m) as (1 - h/272000)^32.
sig = gate("Max", R(gate("Add", R(scaled((ALT, "altitude"), -1.0 / (32.0 * 8500.0))), value=1.0)), value=0.0)
for _ in range(5):
    sig = gate("Multiply", R(sig), R(sig))
sig = gate("Max", R(sig), value=0.05)
D = gate("Divide", R(gate("Absolute value", R(per_fan))), R(scaled(R(sig), K_FAN * 1.225)))
X_STATIC = math.sqrt(DOWNFORCE / 2.0 / (K_FAN * 1.225))
x = gate("Add", R(scaled(R(v_ax), 0.5)),
         R(gate("Add", R(scaled(R(D), 1.0 / (2.0 * X_STATIC))), value=X_STATIC / 2.0)))
for _ in range(4):
    num_ = gate("Add", R(gate("Multiply", R(x), R(x))), R(D))
    den = gate("Max", R(gate("Subtract", R(scaled(R(x), 2.0)), R(v_ax))), value=1.0)
    x = gate("Divide", R(num_), R(den))
x = gate("Max", R(x), value=0.0)
# The pitch: atan(x / (spin x 0.75 R)); atan(u) = 45 deg + atan((u-1)/(u+1)),
# and atan(y) ~ y (pi/4 + 0.273 (1 - |y|)) for |y| <= 1.
PITCH_MAX = 80.0
for s in SIDES:
    b.link(FAN_MOTORS[s], "speed", *R(gate("Constant", value=float(s))))
fan_rpm = gate("Max", R(gate("Absolute value", (FAN_MOTORS[1], "shaft_speed"))), value=60.0)
u = gate("Divide", R(x), R(scaled(R(fan_rpm), 2.0 * math.pi / 60.0 * 0.75 * FAN_R)))
y_ = gate("Divide", R(gate("Subtract", R(u), value=1.0)), R(gate("Add", R(u), value=1.0)))
y_t = gate("Add", R(scaled(R(gate("Subtract", R(one), R(gate("Absolute value", R(y_))))), 0.273)), value=math.pi / 4.0)
fan_pitch = gate("Add", R(scaled(R(gate("Multiply", R(y_), R(y_t))), 57.2958)), value=45.0)
fan_pitch = gate("Min", R(fan_pitch), value=PITCH_MAX)
fan_pitch = gate("Multiply", R(fan_pitch), R(up_sign))
for s in SIDES:
    b.link(FANS[s], "pitch", *R(scaled(R(fan_pitch), float(s))))
fans_down = scaled(R(per_fan), -2.0)          # what the fans press the car down with, N

# ---------------------------------------------------------------------------
# The suspension: each lower arm's motor pushes the wheel down with the
# corner's share of the sprung weight and of the fans' push, plus a spring
# on its travel and a damper. Travel: the upper arm's angle (bump +) times
# its length. The damper reads the lower arms' turning speeds, split into
# the car's heave, pitch, roll and twist, each damped as hard as it can be
# without the car's own small roll inertia making the damping ring.
# A motor's positive torque turns its output about its own +Y (forward):
# the left arm up, the right arm down; so the left's push is negative.
C_PITCH = float(os.environ.get("FANCAR_CP", "4000"))
C_ROLL = float(os.environ.get("FANCAR_CR", "2000"))
C_TWIST = float(os.environ.get("FANCAR_CW", "1500"))
SHARE_W = (A_R - SPRUNG_A) / WB        # the front's share of the sprung weight
SHARE_F = (A_R - FAN_A) / WB           # and of the fans' push
SPRING_GATES = {}
RATES, TRAVELS = {}, {}
if JOINTED:
    for (s, end), c in CORNERS.items():
        TRAVELS[(s, end)] = gate("Multiply", (c["hinge"], "angle"), value=math.pi / 180.0 * c["arm_upper"])
        RATES[(s, end)] = gate("Multiply", (c["spring"], "shaft_speed"), value=2.0 * math.pi / 60.0 * c["arm_lower"] * s)
    r_ = {k: R(v) for k, v in RATES.items()}
    FL_, FR_, RL_, RR_ = (1, "F"), (-1, "F"), (1, "R"), (-1, "R")
    sum4 = gate("Add", R(gate("Add", r_[FL_], r_[FR_])), R(gate("Add", r_[RL_], r_[RR_])))
    heave = scaled(R(sum4), 0.25)
    pitch_m = scaled(R(gate("Subtract", R(gate("Add", r_[FL_], r_[FR_])), R(gate("Add", r_[RL_], r_[RR_])))), 0.25)
    roll_m = scaled(R(gate("Subtract", R(gate("Add", r_[FL_], r_[RL_])), R(gate("Add", r_[FR_], r_[RR_])))), 0.25)
    twist_m = scaled(R(gate("Subtract", R(gate("Add", r_[FL_], r_[RR_])), R(gate("Add", r_[FR_], r_[RL_])))), 0.25)
    damp_h = scaled(R(heave), C_HEAVE)
    damp_p = scaled(R(pitch_m), C_PITCH)
    damp_r = scaled(R(roll_m), C_ROLL)
    damp_w = scaled(R(twist_m), C_TWIST)
    for (s, end), c in CORNERS.items():
        front = end == "F"
        share_w = (SHARE_W if front else 1.0 - SHARE_W) / 2.0
        share_f = (SHARE_F if front else 1.0 - SHARE_F) / 2.0
        load = gate("Add", R(scaled(R(fans_down), share_f)), value=share_w * SPRUNG_KG * G)
        travel = TRAVELS[(s, end)]
        force = gate("Add", R(scaled(R(travel), K_SPRING)), R(load))
        d_ = gate("Add", R(damp_h), R(scaled(R(damp_p), 1.0 if front else -1.0)))
        d_ = gate("Add", R(d_), R(scaled(R(damp_r), float(s))))
        d_ = gate("Add", R(d_), R(scaled(R(damp_w), float(s) * (1.0 if front else -1.0))))
        force = gate("Max", R(gate("Add", R(force), R(d_))), value=0.0)
        torque = gate("Multiply", R(force), value=-s * c["arm_lower"] / SUS_TORQUE)
        b.link(c["spring"], "speed", torque, "result")
        SPRING_GATES[(s, end)] = (travel, force, RATES[(s, end)], torque)

else:
    # Wheel blocks: the spring and the heave damping are their own; the logic
    # adds what it added before, the corner's share of the weight and of the
    # fans' push, at each one's Push input. Travel (bump +) is their output.
    heave = gate("Constant", value=0.0)
    for (s, end), c in CORNERS.items():
        front = end == "F"
        share_w = (SHARE_W if front else 1.0 - SHARE_W) / 2.0
        share_f = (SHARE_F if front else 1.0 - SHARE_F) / 2.0
        load = gate("Add", R(scaled(R(fans_down), share_f)), value=share_w * SPRUNG_KG * G)
        b.link(c["spring"], "push", load, "result")
        travel = gate("Multiply", (c["hinge"], "travel"), value=1.0)
        force = gate("Add", R(scaled(R(travel), K_SPRING)), R(load))   # what the spring and Push give, for the tests
        SPRING_GATES[(s, end)] = (travel, force, load, load)

# ---------------------------------------------------------------------------
# Driving (the Viper's): RT gas, LT brake (held at a stop it backs up), RB the
# parking brake, the left stick steers.
rt, lt = pad("RT / R2 trigger", 0.04), pad("LT / L2 trigger", 0.04)
rb = pad("RB / R1")
stick = pad("Left stick X (right +)", 0.12, 1.5)
kw, ks, ksh = key("W"), key("S"), key("Shift")
kturn = key("D", "A")
gas = gate("Max", V(rt), V(kw))
brake = gate("Max", V(lt), V(ks))
handbrake = gate("Max", V(rb), V(ksh))
turn = gate("Max", R(gate("Min", R(gate("Add", V(stick), V(kturn))), value=1.0)), value=-1.0)

POWER = float(os.environ.get("FANCAR_POWER", "1000000"))      # W: 1340 hp
HUBS_F = {s: CORNERS[(s, "F")]["hub"] for s in SIDES}
HUBS_R = {s: CORNERS[(s, "R")]["hub"] for s in SIDES}
full_force = 2 * TORQUE_F / (D_F / 2.0) + 2 * TORQUE_R / (D_R / 2.0)
v_floor = gate("Max", FV, value=1.0)
power_share = gate("Divide", R(gate("Constant", value=POWER / full_force)), R(v_floor))
share = gate("Min", R(power_share), value=1.0)
push = gate("Multiply", R(gas), R(share))
rolling = gate("Compare", FV, value=0.6)
asking = gate("Compare", R(brake), value=0.15)
gas_on = gate("Compare", R(gas), value=0.05)
held_at_stop = bgate("AND", T(asking), R(bgate("NOR", T(rolling), T(gas_on))))
waited = logic("pid_controller", {"kp": 0.0, "ki": 5.0, "kd": 0.0, "output_min": 0.0, "output_max": 1.0},
               {"setpoint": R(held_at_stop)})
b.link(waited, "measurement", waited, "output")
backing = bgate("AND", R(held_at_stop), T(gate("Compare", (waited, "output"), value=0.7)))
not_too_fast = gate("Compare", FV, value=-9.0)
backing_go = bgate("AND", R(backing), T(not_too_fast))
reverse = gate("Select", R(backing_go), R(gate("Multiply", R(brake), value=0.4)))
drive = gate("Subtract", R(push), R(reverse))
drive_right = gate("Multiply", R(drive), value=-1.0)

speed_abs = gate("Absolute value", FV)
allowed = gate("Add", R(gate("Multiply", R(speed_abs), value=1.08)), value=1.0)
TRACTION, RIMS = {}, {}
for hubs, diameter in ((HUBS_F, D_F), (HUBS_R, D_R)):
    grips = []
    for s in SIDES:
        rim = gate("Absolute value", R(gate("Multiply", (hubs[s], "shaft_speed"),
                                            value=2.0 * math.pi / 60.0 * diameter / 2.0)))
        RIMS[hubs[s]] = rim
        spare = gate("Map range", R(gate("Subtract", R(rim), R(allowed))), value=2.5)
        grips.append(gate("Clamp", R(spare), value=1.0))
    grip = gate("Min", R(grips[0]), R(grips[1]))
    for s in SIDES:
        TRACTION[hubs[s]] = grip
        b.link(hubs[s], "speed", *R(gate("Multiply", R(drive if s > 0 else drive_right), R(grip))))

braking = gate("Select", R(backing), c=R(brake), value=0.0)
floor_speed = gate("Subtract", R(gate("Multiply", R(speed_abs), value=0.9)), value=1.0)
ANTILOCK = {}
for hubs in (HUBS_F, HUBS_R):
    holds = []
    for s in SIDES:
        under = gate("Subtract", R(floor_speed), R(RIMS[hubs[s]]))
        holds.append(gate("Clamp", R(gate("Map range", R(under), value=3.0)), value=1.0))
    ANTILOCK[id(hubs)] = gate("Min", R(holds[0]), R(holds[1]))
# Stopped, with neither pedal: the brakes hold it (it would roll for ever:
# nothing in its wheels drags).
creeping = bgate("NOT", T(gate("Compare", R(speed_abs), value=0.4)))
pedals = bgate("OR", T(gas_on), T(asking))
held = num(R(bgate("AND", R(creeping), R(bgate("NOT", R(pedals))))))
braking = gate("Max", R(braking), R(held))
front_brake = gate("Multiply", R(braking), R(ANTILOCK[id(HUBS_F)]))
rear_brake = gate("Max", R(gate("Multiply", R(gate("Multiply", R(braking), value=0.7)), R(ANTILOCK[id(HUBS_R)]))),
                  R(handbrake))
for s in SIDES:
    b.link(HUBS_F[s], "brake", *R(front_brake))
    b.link(HUBS_R[s], "brake", *R(rear_brake))

# Steering: full stick asks for about as hard a turn as the tyres can hold
# at that speed, never more than 28 degrees at the wheels; in a slide, as
# much as the slide's angle. The servos turn the knuckles about the down
# axis: positive to the right, like the stick.
STEER_G = float(os.environ.get("FANCAR_STEER_G", "28.0"))
v_sq = gate("Multiply", R(v_floor), R(v_floor))
grip_lock = gate("Divide", R(gate("Constant", value=(A_R - A_F) * STEER_G * 57.3)), R(v_sq))
slide = gate("Multiply", R(gate("Divide", R(gate("Absolute value", (SPEED, "sideways"))), R(v_floor))), value=57.3)
slide_lock = gate("Multiply", R(gate("Subtract", R(slide), value=3.0)), value=1.3)
lock = gate("Min", R(gate("Max", R(grip_lock), R(slide_lock))), value=28.0)
steer_angle = gate("Multiply", R(turn), R(lock))
for s in SIDES:
    b.link(CORNERS[(s, "F")]["steer"], "angle", *R(steer_angle))

# ---------------------------------------------------------------------------
# The jets, while the fans lift. Pitch and roll held level (PD on the
# attitude); the stick (A and D) asks for a yaw rate; RT and LT (W and S)
# push it forward and slow it, a pull against the speed standing in for
# drag; and drifting sideways is slowed.
# The fans lift a little behind the centre of mass: the jets hold the nose
# up against that from the start.
LEVER = (4.15 - TOTAL_A) + (TOTAL_A - 0.45)
pitch_fix = gate("Add", R(scaled((ATT, "pitch"), -0.08)), R(scaled((ATT, "pitch_rate"), -0.025)))
pitch_fix = gate("Add", R(pitch_fix), R(scaled(R(lift_n), (FAN_A - TOTAL_A) / (LEVER * JET_PITCH))))
pitch_fix = sym_clamp(R(pitch_fix), 1.0)
roll_fix = gate("Add", R(scaled((ATT, "roll"), -0.08)), R(scaled((ATT, "roll_rate"), -0.02)))
roll_fix = sym_clamp(R(roll_fix), 1.0)
yaw_fix = scaled(R(gate("Subtract", R(scaled(R(turn), 70.0)), (ATT, "yaw_rate"))), 0.035)
yaw_fix = sym_clamp(R(yaw_fix), 0.8)
drift = sym_clamp(R(scaled((SPEED, "sideways"), -0.15)), 0.5)
# LT pushes against the way it's going (a brake), whichever way that is.
asked = gate("Subtract", R(gas), R(gate("Multiply", R(brake), R(sym_clamp(R(scaled(FV, 0.5)), 1.0)))))
idle = gate("Max", R(gate("Subtract", R(one), R(gate("Max", R(gas), R(brake))))), value=0.0)
push = gate("Subtract", R(asked), R(scaled(FV, 1.0 / 35.0)))
push = gate("Subtract", R(push), R(gate("Multiply", R(scaled(FV, 0.15)), R(idle))))
push = sym_clamp(R(push), 1.0)
for name_, src in (("nose_v", R(pitch_fix)), ("tail_v", R(scaled(R(pitch_fix), -1.0))),
                   ("nose_s", R(gate("Add", R(yaw_fix), R(drift)))),
                   ("tail_s", R(gate("Subtract", R(drift), R(yaw_fix)))),
                   ("roll_1", R(roll_fix)), ("roll_-1", R(scaled(R(roll_fix), -1.0))),
                   ("push", R(push))):
    b.link(JETS[name_], "throttle", *src)
    b.link(JETS[name_], "on", *R(lifting))

# ---------------------------------------------------------------------------
# The weapons.
# Guns: X (Square), the left mouse button or F, held, with the pods up.
# The pods: LB (L1) or G flips them up or down.
# Missiles: B (Circle) or R, one a press, pods up; each press lets go of the
# first loaded rack in line, its rocket lighting 0.1 s later.
# The barrage: D-pad up or T, with something locked: all eight cells go,
# 0.12 s apart; straight up off their racks, then each turns for the target.
# Flares: A (Cross) or Y, a salvo a press.
armed = bgate("XOR", P(pad("LB / L1", mode="Toggle")), P(key_mode("G", "Toggle")))
for s in SIDES:
    b.link(PISTONS[s], "extend", *R(armed))
pods_up = bgate("AND", T(gate("Compare", (PISTONS[1], "length"), value=round(LIFT * 4 * 0.92, 3))),
                T(gate("Compare", (PISTONS[-1], "length"), value=round(LIFT * 4 * 0.92, 3))))
guns_on = bgate("OR", P(pad("X / Square")), P(mouse()))
guns_on = bgate("OR", R(guns_on), P(key_mode("F", "Hold")))
guns_on = bgate("AND", R(guns_on), R(pods_up))
for g_ in GUNS:
    b.link(g_, "fire", *R(guns_on))


def one_at_a_time(racks, go_signal):
    out, none_before = [], None
    for rack in racks:
        go = bgate("AND", R(go_signal), (rack, "loaded"))
        if none_before is not None:
            go = bgate("AND", R(go), R(none_before))
        b.link(rack, "release", *R(go))
        out.append(go)
        empty = bgate("NOT", (rack, "loaded"))
        none_before = empty if none_before is None else bgate("AND", R(none_before), R(empty))
    return out


def pulse_after(src, seconds):
    longer = bgate("Timer", R(src), seconds=seconds + 0.05)
    shorter = bgate("Timer", R(src), seconds=seconds)
    return bgate("AND", R(longer), R(bgate("NOT", R(shorter))))


press = bgate("OR", P(pad("B / Circle", mode="Pulse")), P(key_mode("R", "Pulse")))
shot = bgate("AND", R(press), R(pods_up))
for go, (rack, rocket, fuse, warhead) in zip(one_at_a_time([m_[0] for m_ in MISSILES], shot), MISSILES):
    b.link(rocket, "ignite", *R(pulse_after(go, 0.1)))
    b.link(warhead, "detonate", *R(fuse))

locked = bgate("OR", (TARGETING, "locked"), (TARGETING, "locked"))
barrage_press = bgate("OR", P(pad("D-pad up", mode="Pulse")), P(key_mode("T", "Pulse")))
barrage = bgate("AND", R(barrage_press), R(locked))
for i, (rack, rocket, fuse, warhead) in enumerate(VLS):
    go = pulse_after(barrage, 0.12 * i) if i else barrage
    b.parts[rack]["settings"]["reload_time"] = 8.0
    b.link(rack, "release", *R(go))
    b.link(rocket, "ignite", *R(pulse_after(go, 0.1)))
    b.link(warhead, "detonate", *R(fuse))

flare_press = bgate("OR", P(pad("A / Cross", mode="Pulse")), P(key_mode("Y", "Pulse")))
for d_ in FLARES:
    b.link(d_, "fire", *R(flare_press))


# On the screen: the speed, R backing up, the parking brake, and the
# weapons and the hover. The indicators ride in the car (inside the rear
# bulkhead), not on the pad with the logic, so they go where it goes.
_hud_slot = [0]


def hud(label, color, show_value):
    n = _hud_slot[0]
    _hud_slot[0] += 1
    a0, h0 = 3.72 + 0.10 * (n % 5), 0.14 + 0.12 * (n // 5)
    return part("hud_indicator", box(a0, a0 + 0.10, -0.10, 0.10, h0, h0 + 0.10), IDENT, "#2a2c33",
                settings={"label": label, "color": color, "show_value": show_value})


b.link(hud("KM/H", "#ffffff", True), "value", *R(scaled(R(speed_abs), 3.6)))
b.link(hud("R", "#ffb020", False), "on", *R(backing))
b.link(hud("PARKING BRAKE", "#ff5040", False), "on", *T(gate("Compare", R(handbrake), value=0.5)))


def count(racks):
    total = num((racks[0], "loaded"))
    for r in racks[1:]:
        total = gate("Add", R(total), (r, "loaded"))
    return total


b.link(hud("HOVER", "#60d0ff", False), "on", *R(lifting))
b.link(hud("PODS UP", "#ff6040", False), "on", *R(pods_up))
b.link(hud("MSL", "#8cff9a", True), "value", *R(count([m_[0] for m_ in MISSILES])))
b.link(hud("BARRAGE", "#ffb040", True), "value", *R(count([m_[0] for m_ in VLS])))
b.link(hud("LOCK", "#ff3030", False), "on", *R(locked))
b.link(hud("MISSILE AWAY", "#ffd040", False), "on",
       *R(bgate("Timer", R(bgate("OR", R(shot), R(barrage))), seconds=1.5)))
b.link(hud("FLARES", "#ffd040", True), "value", FLARES[0], "left")


# ---------------------------------------------------------------------------
# Checks: no two parts of different materials overlap (the game would leave
# one out), no part is too thin, and the pods and missiles are free of the
# car.
def world_box(p_):
    half = [0.0, 0.0, 0.0]
    for axis, size in zip((p_["x_axis"], p_["y_axis"], p_["z_axis"]), p_["size"]):
        for k in range(3):
            half[k] += abs(axis[k]) * size / 2.0
    return [p_["pos"][k] - half[k] for k in range(3)], [p_["pos"][k] + half[k] for k in range(3)]


def solid(p_):
    return p_["type"] not in LOGIC or p_.get("settings", {}).get("visible_after_spawn")


def overlaps():
    boxes = [world_box(p_) for p_ in b.parts]
    found = []
    for i in range(len(b.parts)):
        if not solid(b.parts[i]):
            continue
        for j in range(i + 1, len(b.parts)):
            if not solid(b.parts[j]) or b.parts[i]["material"] == b.parts[j]["material"]:
                continue
            (l1, h1), (l2, h2) = boxes[i], boxes[j]
            if all(l1[k] < h2[k] - 0.01 and l2[k] < h1[k] - 0.01 for k in range(3)):
                found.append((i, b.parts[i]["type"], b.parts[i]["material"], j, b.parts[j]["type"],
                              b.parts[j]["material"], [round(v / M, 2) for v in b.parts[i]["pos"]]))
    return found


def touching(i):
    lo, hi = world_box(b.parts[i])
    out = []
    for j, p_ in enumerate(b.parts):
        if j == i or not solid(p_):
            continue
        l2, h2 = world_box(p_)
        if all(lo[k] <= h2[k] + 0.001 and l2[k] <= hi[k] + 0.001 for k in range(3)):
            out.append(j)
    return out


def welded_to(start, stop):
    seen, queue = {start}, [start]
    while queue:
        i = queue.pop()
        for j in touching(i):
            if j not in seen and j not in stop:
                seen.add(j)
                queue.append(j)
    return seen


bad = overlaps()
assert not bad, bad
for p_ in b.parts:
    assert min(p_["size"]) > 0.01 * M * 0.99, (p_["type"], p_["size"])
# Everything is joined to the rest: nothing left floating to fall off.
reached = welded_to(SEAT, set())
loose = [(i, b.parts[i]["type"], [round(v / M, 2) for v in b.parts[i]["pos"]])
         for i, p_ in enumerate(b.parts) if solid(p_) and i not in reached]
assert not loose, ("not joined to the car", loose)
JOINTS = {"piston", "motor", "servo", "hinge", "ball_joint", "reload_gate", "wheel"}
STOPS = {i for i, p_ in enumerate(b.parts) if p_["type"] in JOINTS}
assert SEAT not in welded_to(MISSILES[0][0], STOPS), "the pod is welded to the car"
for (rack, rocket, fuse, warhead) in MISSILES + VLS:
    for j in touching(rocket) + touching(warhead):
        assert b.parts[j]["material"] == MAT_M or j == rack, ("a missile touches", b.parts[j]["type"],
                                                               [round(v / M, 2) for v in b.parts[j]["pos"]])


# ---------------------------------------------------------------------------
def main():
    b.write(OUT)
    names = {"seat": SEAT, "speed": SPEED, "att": ATT, "ground": GROUND, "targeting": TARGETING,
             "g_drive": drive, "g_braking": braking, "g_steer": steer_angle, "g_hover": hover, "g_lifting": lifting,
             "g_height": height, "g_per_fan": per_fan, "g_fan_pitch": fan_pitch, "g_v_want": v_want,
             "g_hold_h": hold_h, "g_backing": backing,
             "g_armed": armed, "g_pods_up": pods_up, "g_guns": guns_on, "g_shot": shot, "g_barrage": barrage,
             "g_locked": locked, "g_push": push, "g_heave": heave}
    for s_, tag in ((1, "L"), (-1, "R")):
        names["fan_" + tag] = FANS[s_]
        names["fanmotor_" + tag] = FAN_MOTORS[s_]
        names["piston_" + tag] = PISTONS[s_]
        names["flares_" + tag] = FLARES[0 if s_ > 0 else 1]
    for k_, v_ in JETS.items():
        names["jet_" + k_] = v_
    for i, g_ in enumerate(GUNS):
        names["gun_%d" % i] = g_
    for i, (rack, rocket, fuse, warhead) in enumerate(MISSILES):
        names["mrack_%d" % i] = rack
        names["missile_%d" % i] = rocket
    for i, (rack, rocket, fuse, warhead) in enumerate(VLS):
        names["vrack_%d" % i] = rack
        names["vls_%d" % i] = rocket
        names["vseek_%d" % i] = VLS_SEEKERS[i]
    for (s, end), c in CORNERS.items():
        tag = end + ("L" if s > 0 else "R")
        for k_ in ("hub", "spring", "hinge", "tyre"):
            names["%s_%s" % (k_, tag)] = c[k_]
        if "steer" in c:
            names["steer_" + tag] = c["steer"]
        names["travel_" + tag] = SPRING_GATES[(s, end)][0]
        names["force_" + tag] = SPRING_GATES[(s, end)][1]
        names["rate_" + tag] = SPRING_GATES[(s, end)][2]
        names["torque_" + tag] = SPRING_GATES[(s, end)][3]
    names_path = OUT + ".names.json" if ARGS else os.path.join(HERE, "fancar_jointed.names.json" if JOINTED else "fancar.names.json")
    with open(names_path, "w") as f:
        json.dump(names, f)
    mass, cg = weigh(b.parts)
    print("sprung %.0f kg, its centre %.2f m back | fans' factor %.4f | missile %.1f kg, rocket %.0f N" % (
        SPRUNG_KG, SPRUNG_A, K_FAN, missile_kg, THRUST))
    print("parts %d (logic %d) | %.0f kg | centre of mass %.2f m back from the nose, %.2f m up, %.3f m to the left" % (
        len(b.parts), _logic_slot[0], mass, (XN - cg[0]) / M, cg[1] / M, (ZC - cg[2]) / M))


if __name__ == "__main__":
    main()
