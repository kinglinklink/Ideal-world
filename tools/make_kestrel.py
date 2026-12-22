"""Writes the Kestrel: a stealth fighter that turns into a combat mech. An
original design, loosely in the spirit of a twin-tailed stealth fighter
(a chined nose, caret intakes, a diamond wing, twin fins and nozzles), in
dark slate with cobalt and copper trim and amber eyes, the Rampart's
flight-born sibling.

    python3 tools/make_kestrel.py [out.json] [names.json]   (default saves/Kestrel.json)

One metre is 4 cells (0.25 m cells). Up is +Y and the ground is y 0; the
nose points along +X (east) and its left is -Z. Lengthwise, a is metres back
from the nose's tip; w is metres out to the left (+) or right (-); h is
metres up. As a jet it is 32 m long and 23 m across.

How it changes (the Rampart's way, with a jet's skin):
- The jet is the mech lying face down: its nose is the top of the mech's
  head, its belly the mech's front, its back the mech's back, its tail the
  mech's heels. The intakes are its upper arms, the fuselage sides behind
  them its forearms and fists, the tail booms its legs; the wings ride on
  its back, the fins and tailplanes on its calves, the nozzles at its heels.
- Y (T) changes it. On the ground a gyro stabiliser in the chest stands the
  whole jet up on its tail, the seat turning on a servo so you stay upright,
  then the feet unfold: a mech about 31 m tall. In the air it swings upright
  in a few seconds and its jets hold it as it comes down onto its feet; a
  jump, then Y, lays it flat into a jet again with its engines lit.
- As a jet a flight controller built from the game's PIDs and sensors flies
  it: rate commands from the stick, hidden reaction jets and a hidden main
  engine (as on the F-35), the nozzles' flames showing.

Everything is cobalt-titanium but the joints (titanium), tyres (rubber) and
the guns and engines (steel). Made only from part types already in the game.
"""
import json
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from build_kit import Build, IDENT, cross  # noqa: E402

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
OUT = ARGS[0] if ARGS else os.path.join(HERE, "..", "saves", "Kestrel.json")


def tune(name, default):
    """A tuning number; KESTREL_<NAME> in the environment overrides it, for
    trying others in tools/kestrel_test.gd."""
    v = os.environ.get("KESTREL_" + name)
    return float(v) if v not in (None, "") else default


# The look: dark slate, cobalt panels, copper trim, a smoked-gold canopy,
# amber eyes.
SLATE = "#2c3340"
SLATE_DARK = "#1f242d"
COBALT = "#1d3f9e"
GUNMETAL = "#3a3f46"
DARK = "#17191c"
COPPER = "#c06a32"
STEEL_C = "#5a5f63"
GLASS = "#6b5a2c"
AMBER = "#ffb020"
TYRE = "#1b1b1d"
ARMOUR = "cobalt_titanium"
JOINT = "titanium"

b = Build("Kestrel", pad_width=512)
M = 4.0                  # cells per metre
XN = 320.0               # the nose's tip, in cells
ZC = 256.0               # the centreline
SIDES = (1, -1)          # +1 the left side (-Z), -1 the right (+Z)
FWD, AFT = [1, 0, 0], [-1, 0, 0]
LEFT, RIGHT = [0, 0, -1], [0, 0, 1]
UP, DOWN = [0, 1, 0], [0, -1, 0]
IDENTITY = ([1, 0, 0], [0, 1, 0], [0, 0, 1])
NOSE_AXES = ([0, 0, 1], [0, 1, 0], [-1, 0, 0])     # own -Z forward (the nose), Y up
# The mech's own axes, as laid down in the jet: its front is the jet's
# belly (-Y), its top the jet's nose (+X), its right the jet's right (+Z).
MECH_AXES = ([0, 0, 1], [1, 0, 0], [0, 1, 0])      # own -Z the mech's front, Y its up


def snap(v):
    return round(v * 200.0) / 200.0


def box(a0, a1, w0, w1, h0, h1):
    """a0 to a1 metres back from the nose, w0 to w1 out to the left, h0 to h1 up."""
    xs = sorted((XN - a0 * M, XN - a1 * M))
    zs = sorted((ZC - w0 * M, ZC - w1 * M))
    return (snap(xs[0]), snap(xs[1]), snap(h0 * M), snap(h1 * M), snap(zs[0]), snap(zs[1]))


def sbox(s, w0, w1, a0, a1, h0, h1):
    """As box, mirrored: w0 to w1 out to side s (+1 left, -1 right)."""
    return box(a0, a1, s * w0, s * w1, h0, h1)


def side(s):
    return LEFT if s > 0 else RIGHT


def axes_from(x, y):
    return (list(x), list(y), cross(x, y))


def part(ptype, bx, axes, color, **kw):
    kw.setdefault("material", ARMOUR)
    return b.add(ptype, bx, axes, color, **kw)


def blk(bx, color=SLATE, **kw):
    return part("block", bx, IDENTITY, color, **kw)


def wedge(bx, full_a, full_b, color=SLATE, **kw):
    kw.setdefault("material", ARMOUR)
    return b.wedge(bx, full_a, full_b, color, **kw)


def tri_panel(bx, u, v, color=SLATE, ptype="aero_panel_triangle_skin", **kw):
    kw.setdefault("material", ARMOUR)
    return b.tri_panel(bx, u, v, color, ptype=ptype, **kw)


def flat_panel(bx, normal_axes, color=SLATE, ptype="aero_panel_skin", **kw):
    return part(ptype, bx, normal_axes, color, **kw)


def servo(bx, shaft, color=STEEL_C, ptype="sweep_actuator", **settings):
    """A servo whose shaft (its own Y) points along `shaft`: the base welds
    to what its back face touches, the turning top to what its front face
    touches. The big joints are sweep actuators (as on the Rampart)."""
    x = FWD if shaft[0] == 0 else UP
    st = {"default_angle": 0.0, "positive_angle": 90.0, "negative_angle": -90.0, "speed": tune("JOINT_SPEED", 120.0),
          "easing": tune("JOINT_EASE", 1200.0), "max_torque": tune("SERVO_TORQUE", 1.0e8), "when_idle": "Hold position"}
    st.update(settings)
    return part(ptype, bx, axes_from(x, shaft), color, material=JOINT, settings=st)


# ---------------------------------------------------------------------------
# The skeleton: the Rampart's, joint for joint, so it walks, runs and jumps
# the way the Rampart does. Every joint turns about the jet's span.
HIP = (14.5, 3.3)
KNEE = (21.0, 3.3)
ANKLE = (30.3, 2.1)
SHOULDER = (3.6, 3.0)
ELBOW = (11.5, 3.0)

BELLY = 1.0              # the chest's underside, as a jet
TOP = 5.15               # the back's top surface, as a jet
LEG_IN, LEG_OUT = 0.10, 3.20
TORSO_W = 3.15
ARM_IN = 3.45

TORSO_A = (2.6, 12.4)
CHEST_A = (4.9, 9.1)     # the missile bay in its chest (the jet's belly)
CHEST_W = 1.9
CHEST_H = 4.0


def _subtract(p_, h_):
    """The parts of box p_ outside box h_, both (a0, a1, w0, w1, h0, h1) with w signed."""
    if not all(p_[2 * k] < h_[2 * k + 1] and h_[2 * k] < p_[2 * k + 1] for k in range(3)):
        return [p_]
    out = []
    cur = list(p_)
    for k in range(3):
        lo, hi = cur[2 * k], cur[2 * k + 1]
        if h_[2 * k] > lo:
            piece = list(cur)
            piece[2 * k + 1] = h_[2 * k]
            out.append(piece)
            cur[2 * k] = h_[2 * k]
        if h_[2 * k + 1] < hi:
            piece = list(cur)
            piece[2 * k] = h_[2 * k + 1]
            out.append(piece)
            cur[2 * k + 1] = h_[2 * k + 1]
    return out


def carve(whole, holes, color=SLATE, **kw):
    """Blocks filling `whole` (a0, a1, w0, w1, h0, h1; w signed) but the
    holes, where hidden parts sit, wrapped in armour."""
    pieces = [list(whole)]
    for hole in holes:
        pieces = [q for p_ in pieces for q in _subtract(p_, hole)]
    return [blk(box(*p_), color, **kw) for p_ in pieces]


def sides_box(w0, w1, a0, a1, h0, h1):
    """A box on each side, as (a0, a1, w0, w1, h0, h1) with w signed."""
    return [(a0, a1, w0, w1, h0, h1), (a0, a1, -w1, -w0, h0, h1)]


# The hidden engines and reaction jets sit inside the armour as whole slices
# of it (their flames inside it too): each spans a block's full section, so
# the blocks round them stay big and hard to knock out with a blast.
MAIN_HOLES = sides_box(1.0, TORSO_W, 9.6, 9.8, BELLY, CHEST_H)
BURN_HOLES = sides_box(1.0, TORSO_W, 11.4, 11.6, BELLY, CHEST_H)
PITCH_HOLE = (TORSO_A[0], CHEST_A[0], -TORSO_W, TORSO_W, BELLY, BELLY + 0.2)
YAW_HOLE = (TORSO_A[0], CHEST_A[0], -0.1, 0.1, BELLY + 0.2, CHEST_H)
ASSIST_HOLE = (11.6, TORSO_A[1], -TORSO_W, TORSO_W, BELLY, BELLY + 0.2)
ROLL_HOLES = sides_box(TORSO_W, 4.0, 8.0, 10.0, 4.85, TOP)

# The back's top slab, with the shaft down to the cockpit cut through it
# under the canopy (see the cockpit, below).
SHAFT = (9.6, 11.4, -1.0, 1.0)
TORSO = blk(box(TORSO_A[0], SHAFT[0], -TORSO_W, TORSO_W, CHEST_H, TOP))
for s in SIDES:
    blk(sbox(s, 1.0, TORSO_W, SHAFT[0], SHAFT[1], CHEST_H, TOP))
blk(box(SHAFT[1], TORSO_A[1], -TORSO_W, TORSO_W, CHEST_H, TOP))
carve((TORSO_A[0], CHEST_A[0], -TORSO_W, TORSO_W, BELLY, CHEST_H), [PITCH_HOLE, YAW_HOLE])
for s in SIDES:
    blk(sbox(s, CHEST_W, TORSO_W, CHEST_A[0], CHEST_A[1], BELLY, CHEST_H))
# Behind the bay, the cockpit's well: steel ballast at the bottom, a flat
# gyro on it, and the seat over the gyro, deep in the body (see the cockpit).
GYRO_A = (9.6, 11.6)
GYRO_H = (1.6, 2.4)
blk(box(CHEST_A[1], GYRO_A[0], -TORSO_W, TORSO_W, BELLY, CHEST_H))
carve((GYRO_A[1], TORSO_A[1], -TORSO_W, TORSO_W, BELLY, CHEST_H), [ASSIST_HOLE])
for k_, s in enumerate(SIDES):
    carve((GYRO_A[0], GYRO_A[1]) + ((1.0, TORSO_W) if s > 0 else (-TORSO_W, -1.0)) + (BELLY, CHEST_H),
          [MAIN_HOLES[k_], BURN_HOLES[k_]])
# (Ballast: the gyro was a 2 m cube; flat, it lost about 23 t, put back
# here so the balance stays as it was.)
blk(box(GYRO_A[0], GYRO_A[1], -1.0, 1.0, BELLY, GYRO_H[0]), GUNMETAL, material="steel")
GYRO = part("gyro", box(GYRO_A[0], GYRO_A[1], -1.0, 1.0, GYRO_H[0], GYRO_H[1]), MECH_AXES, GUNMETAL, material="steel",
            settings={"max_torque": tune("GYRO_TORQUE", 1.5e8), "stiffness": tune("GYRO_K", 1.0e7),
                      "damping": tune("GYRO_C", 8.0e6)})

# The nose, which is the mech's head: a chined radome.
HEAD = blk(box(1.6, TORSO_A[0], -1.5, 1.5, BELLY, 4.1))
blk(box(0.6, 1.6, -1.1, 1.1, 1.6, 3.7))
wedge(box(0.6, 1.6, -1.1, 1.1, 3.7, 4.1), DOWN, AFT)
wedge(box(0.6, 1.6, -1.1, 1.1, 1.0, 1.6), UP, AFT)
wedge(box(1.6, TORSO_A[0], -1.5, 1.5, 4.1, TOP), DOWN, AFT)
blk(box(0.0, 0.6, -0.5, 0.5, 2.3, 3.2), GUNMETAL)                                   # the tip
for s in SIDES:
    wedge(sbox(s, 1.1, 1.5, 0.6, 1.6, 1.0, 4.1), side(-s), AFT)
    wedge(sbox(s, 1.5, TORSO_W, 1.6, TORSO_A[0], BELLY, 4.1), side(-s), AFT)         # the chines
    # The eyes, under the nose (the mech's face).
    part("light_panel", sbox(s, 0.3, 1.0, 1.8, 2.3, 0.85, BELLY), axes_from(FWD, DOWN), AMBER,
         material="plastic", settings={"color": AMBER, "brightness": 2.0})
# A copper line down each side of the forward body.
for s in SIDES:
    blk(sbox(s, TORSO_W - 0.05, TORSO_W, 4.9, 9.1, 2.3, 2.5), COPPER)

# Pelvis: a keel under the spine, between the legs, that the hips turn on.
PELVIS = blk(box(TORSO_A[1], 15.6, -0.35, 0.35, 1.7, 4.9), GUNMETAL)

# The cockpit: the seat on a servo across the jet (standing, it turns back
# so you sit upright facing the way the mech faces), deep in the body over
# the gyro, about 2 m from every outside surface, so a cannon round
# bursting on the armour doesn't reach you (and a rifle round never does).
# A shaft goes up from it to the room under the armoured canopy, with a
# ladder on its front wall.
SEAT_H = 2.58
blk(box(10.2, GYRO_A[1], 0.75, 1.0, GYRO_H[1], SEAT_H + 0.62), GUNMETAL)               # the pedestal
SEAT_SERVO = servo(box(10.47, 11.47, 0.5, 0.75, SEAT_H - 0.13, SEAT_H + 0.87), RIGHT, ptype="servo", speed=40.0,
                   easing=200.0, max_torque=1.0e6)
SEAT = part("seat", box(10.6, 11.35, -0.25, 0.5, SEAT_H, SEAT_H + 0.75), axes_from(RIGHT, UP), DARK, material=ARMOUR,
            settings={"g_proof": True})
SHAFT_LADDER = part("ladder", box(GYRO_A[0], GYRO_A[0] + 0.15, -0.5, 0.5, GYRO_H[1] + 0.05, TOP), axes_from(LEFT, UP),
                    GUNMETAL, material="aluminum")
# Sitting that deep you'd see only the shaft, so first person looks out
# from a camera where your eyes were, under the canopy (as a jet it looks
# ahead; standing as the mech it looks up past the head: zoom out there).
CAMERA = part("camera", box(10.0, 10.25, 0.0, 0.25, 6.5, 6.75), axes_from(RIGHT, UP), DARK,
              settings={"fov": 80.0})
b.link(CAMERA, "seat", SEAT, "occupied")
CANOPY = (6.6, 7.8, 11.4, 11.8)          # windscreen from, roof from, bulkhead from, to
wedge(box(CANOPY[0], CANOPY[1], -1.3, 1.3, TOP, 7.3), DOWN, AFT, GLASS)             # the windscreen
blk(box(CANOPY[1], CANOPY[3], -1.3, 1.3, 7.0, 7.3), GLASS)                          # the roof
# The way in: a doorway in the canopy's right side, ahead of the seat, and
# a ladder up the outside of the right intake. As a jet, climb the ladder,
# walk back along the wing root past the missile pack, in at the doorway,
# and sit. The doorway is ahead of the seat, so a round straight through it
# passes in front of you.
DOOR_A = (CANOPY[1], 9.4)
for s in SIDES:
    if s > 0:
        blk(sbox(s, 1.0, 1.3, CANOPY[1], CANOPY[2], TOP, 7.0), GLASS)
    else:
        blk(sbox(s, 1.0, 1.3, DOOR_A[1], CANOPY[2], TOP, 7.0), GLASS)
blk(box(CANOPY[2], CANOPY[3], -1.3, 1.3, TOP, 7.0), SLATE_DARK)                     # the bulkhead
wedge(box(CANOPY[3], TORSO_A[1], -1.3, 1.3, TOP, 7.3), DOWN, FWD)                   # the spine behind it

# The wing glove: a beam along each side of the back, over the intakes,
# that the wings hang from.
GLOVE_A = (tune("LE_ROOT", 4.8), TORSO_A[1])
GLOVE_W = 4.0
GLOVE_H = (4.85, TOP)
for k_, s in enumerate(SIDES):
    carve((GLOVE_A[0], GLOVE_A[1]) + ((TORSO_W, GLOVE_W) if s > 0 else (-GLOVE_W, -TORSO_W)) + GLOVE_H,
          [ROLL_HOLES[k_]], COBALT)

# ---------------------------------------------------------------------------
# The wings: a diamond, swept 42 degrees at the leading edge and forward a
# little at the trailing edge, out to 11.5 m, of living-skin panels (lift
# held up to 60 degrees, as on the F-35).
WING_TIP = 11.5
LE_ROOT, LE_SWEEP = GLOVE_A[0], 0.9            # leading edge: a = LE_ROOT + (w - TORSO_W) x LE_SWEEP
TE_ROOT, TE_SWEEP = GLOVE_A[0] + 12.5, 0.3           # trailing edge: a = TE_ROOT - (w - GLOVE_W) x TE_SWEEP
WING_H = (4.95, 5.05)


def le_at(w):
    return LE_ROOT + (w - TORSO_W) * LE_SWEEP


def te_at(w):
    return TE_ROOT - (w - GLOVE_W) * TE_SWEEP


TIP_LE, TIP_TE = le_at(WING_TIP), te_at(WING_TIP)
WINGS = []
for s in SIDES:
    out_ = side(s)
    WINGS.append(flat_panel(sbox(s, GLOVE_W, WING_TIP, TIP_LE, TIP_TE, WING_H[0], WING_H[1]), IDENTITY))
    WINGS.append(tri_panel(sbox(s, GLOVE_W, WING_TIP, le_at(GLOVE_W), TIP_LE, WING_H[0], WING_H[1]), FWD, out_))
    WINGS.append(tri_panel(sbox(s, GLOVE_W, WING_TIP, TIP_TE, te_at(GLOVE_W), WING_H[0], WING_H[1]), AFT, out_))
    # A copper edge at the tip.
    blk(sbox(s, WING_TIP, WING_TIP + 0.15, TIP_LE, TIP_TE, WING_H[0] - 0.05, WING_H[1] + 0.05), COPPER)

# ---------------------------------------------------------------------------
# Legs: the tail booms. A thigh on a hip servo either side of the keel, a
# shin on a knee servo, a foot folded flat under the shin.
LEGS = {}
SHIN_END_TOP = 28.4      # the shin's top half stops here, for the nozzle
NOZZLES = []
FIN_PANELS = []
STAB_PANELS = []
for s in SIDES:
    hip = servo(sbox(s, 0.35, 0.60, HIP[0] - 0.6, HIP[0] + 0.6, HIP[1] - 0.6, HIP[1] + 0.6), side(s))
    thigh = blk(sbox(s, 0.60, LEG_OUT, 13.6, 21.4, 1.7, TOP))
    blk(sbox(s, LEG_OUT - 0.05, LEG_OUT, 14.0, 21.0, 3.2, 3.4), COPPER)
    knee = servo(sbox(s, 0.35, 0.60, KNEE[0] - 0.6, KNEE[0] + 0.6, KNEE[1] - 0.6, KNEE[1] + 0.6), side(-s))
    blk(sbox(s, LEG_IN, 0.35, 20.4, 23.0, 1.9, 4.7), GUNMETAL)                     # the knee's flange
    shin = blk(sbox(s, LEG_IN, LEG_OUT, 22.75, SHIN_END_TOP, 1.7, TOP))
    blk(sbox(s, LEG_IN, LEG_OUT, SHIN_END_TOP, 29.6, 1.7, 3.6))                    # its lower half, on to the ankle
    blk(sbox(s, 0.60, LEG_OUT, 29.6, 30.5, 1.7, 3.6))                              # its foot end, beside the ankle
    # The nozzle, in the notch at the shin's end: an engine as a jet, a
    # jump jet standing.
    NOZZLES.append(part("thruster", sbox(s, 0.6, 2.9, SHIN_END_TOP, 30.4, 3.6, TOP), axes_from(RIGHT, UP), DARK,
                        material=ARMOUR, settings={"thrust": 1.0, "ideal": True}))
    # A twin fin on top of each tail boom, the leading edge swept.
    fin_axes = axes_from(FWD, LEFT)
    FIN_PANELS.append(flat_panel(sbox(s, 2.85, 2.95, 26.5, 29.0, TOP, 9.15), fin_axes, COBALT))
    FIN_PANELS.append(tri_panel(sbox(s, 2.85, 2.95, 24.0, 26.5, TOP, 9.15), FWD, UP, COBALT))
    # A tailplane off the outside of each boom.
    STAB_PANELS.append(flat_panel(sbox(s, LEG_OUT, 7.0, 29.0, 31.0, 3.35, 3.45), IDENTITY))
    STAB_PANELS.append(tri_panel(sbox(s, LEG_OUT, 7.0, 26.0, 29.0, 3.35, 3.45), FWD, side(s)))
    ankle = servo(sbox(s, 0.35, 0.60, ANKLE[0] - 0.55, ANKLE[0] + 0.55, ANKLE[1] - 0.5, ANKLE[1] + 0.5), side(-s),
                  max_torque=tune("ANKLE_TORQUE", 8.0e6))
    blk(sbox(s, LEG_IN, 0.35, 29.75, 31.6, 0.9, 2.7), GUNMETAL)                    # the foot's flange
    foot = blk(sbox(s, LEG_IN, 2.9, 24.0, 31.6, 0.9, 1.5), GUNMETAL)               # the sole, folded
    blk(sbox(s, LEG_IN, 2.9, 31.0, 32.0, 0.9, 2.6), GUNMETAL)                      # the heel
    LEGS[s] = {"hip": hip, "knee": knee, "ankle": ankle, "thigh": thigh, "shin": shin, "foot": foot}

# ---------------------------------------------------------------------------
# Landing gear: small tyres on hub motors, the front pair steering, on the
# outsides of the intakes and the tail booms (the mech's arms and calves).
WD, WW = 2.4, 0.7        # tyres: diameter, width
AF, AR = 8.0, 25.5       # the axles, back from the nose
STEER_MAX = tune("STEER_MAX", 15.0)


def motor(s, w0, w1, a, h):
    return part("motor", sbox(s, w0, w1, a - 0.4, a + 0.4, h - 0.4, h + 0.4), axes_from(UP, side(s)), STEEL_C,
                material="steel",
                settings={"max_torque": 2.0e6, "max_speed": 2000.0, "acceleration": 100000.0,
                          "when_idle": "Spin freely", "speed_input": "Torque (a throttle)"})


def tyre(s, w0, w1, a):
    return part("wheel", sbox(s, w0, w1, a - WD / 2, a + WD / 2, 0.0, WD),
                axes_from(side(s), UP), TYRE, material="rubber", settings={"free_spinning": False})


FRONT_MOTORS, REAR_MOTORS, STEERS = {}, {}, {}
for s in SIDES:
    blk(sbox(s, LEG_OUT, LEG_OUT + 0.25, AR - 0.9, AR + 0.9, 0.6, 2.2), STEEL_C, material="steel")   # bracket
    REAR_MOTORS[s] = motor(s, LEG_OUT + 0.25, LEG_OUT + 0.55, AR, WD / 2)
    tyre(s, LEG_OUT + 0.55, LEG_OUT + 0.55 + WW, AR)

# ---------------------------------------------------------------------------
# Arms: the intakes. An upper arm on a shoulder servo at the chest's side,
# its caret intake and the nose gear; a forearm on an elbow servo, the
# fuselage's side under the wing, ending in a fist of missiles.
INTAKE_OUT = 5.0
FORE_OUT = 5.6
ARMS = {}
for s in SIDES:
    shoulder = servo(sbox(s, TORSO_W, ARM_IN, SHOULDER[0] - 0.6, SHOULDER[0] + 0.6, SHOULDER[1] - 0.6,
                          SHOULDER[1] + 0.6), side(s))
    upper = blk(sbox(s, ARM_IN, 3.9, 2.6, 11.6, 1.6, 4.75))                         # the arm's beam
    blk(sbox(s, 3.9, INTAKE_OUT, 4.6, 10.6, 1.6, 4.75))                             # the intake
    wedge(sbox(s, 3.9, INTAKE_OUT, 3.4, 4.6, 1.6, 4.75), side(-s), AFT, GUNMETAL)  # its caret lip
    blk(sbox(s, INTAKE_OUT - 0.05, INTAKE_OUT, 5.0, 10.4, 3.9, 4.1), COPPER)
    if s < 0:
        # The ladder: on the right intake's outside, ahead of the nose
        # wheel, from just off the ground up to the intake's top.
        # A step on the intake's top, level with the wing root and 2 cm
        # clear of it (so the arm doesn't weld to the body): you can't step
        # up from one moving part of a build onto another, only across.
        blk(sbox(s, 4.02, 4.6, 4.8, 5.55, 4.75, TOP), GUNMETAL)
        LADDER = part("ladder", sbox(s, INTAKE_OUT, INTAKE_OUT + 0.25, 5.0, 6.2, 0.4, 4.95), axes_from(AFT, UP),
                      GUNMETAL, material="aluminum")
    # The nose gear: a bracket on the intake, a steering servo hanging from
    # it, the upright, the hub motor and the tyre.
    blk(sbox(s, INTAKE_OUT, 5.6, AF - 0.6, AF + 0.6, 3.0, 3.6), GUNMETAL)
    STEERS[s] = servo(sbox(s, 5.1, 5.5, AF - 0.4, AF + 0.4, 2.6, 3.0), DOWN, speed=60.0, easing=600.0,
                      positive_angle=STEER_MAX, negative_angle=-STEER_MAX, max_torque=2.0e7,
                      when_idle="Return to default angle")
    blk(sbox(s, 5.15, 5.3, AF - 0.6, AF + 0.6, 0.7, 2.6), STEEL_C, material="steel")    # the upright
    FRONT_MOTORS[s] = motor(s, 5.3, 5.6, AF, WD / 2)
    tyre(s, 5.6, 5.6 + WW, AF)
    elbow = servo(sbox(s, 3.9, 4.15, ELBOW[0] - 0.6, ELBOW[0] + 0.6, ELBOW[1] - 0.6, ELBOW[1] + 0.6), side(s))
    blk(sbox(s, 4.15, 4.4, 10.9, 12.6, 1.9, 4.1), GUNMETAL)                         # the elbow's flange
    fore = blk(sbox(s, ARM_IN, FORE_OUT, 12.4, 19.45, 1.6, 4.6))
    blk(sbox(s, ARM_IN, FORE_OUT, 12.4, 19.45, 1.2, 1.6), SLATE_DARK)               # the lower sill
    # The fist: a frame round the four missile tubes that fire out of it.
    fist = blk(sbox(s, 3.6, FORE_OUT, 19.45, 22.6, 1.8, 2.35), GUNMETAL)
    blk(sbox(s, 3.6, FORE_OUT, 19.45, 22.6, 3.70, 4.6), GUNMETAL)
    blk(sbox(s, 3.6, 3.9, 19.45, 22.6, 2.35, 3.70), GUNMETAL)
    blk(sbox(s, 5.25, FORE_OUT, 19.45, 22.6, 2.35, 3.70), GUNMETAL)
    ARMS[s] = {"shoulder": shoulder, "elbow": elbow, "upper": upper, "fore": fore, "fist": fist}

# Jump jets: four on its back behind the cockpit (standing, its shoulder
# blades) and the two nozzles at its heels, which carry twice as much. As
# a jet they all push it along with the engine.
THRUST_EACH = tune("THRUST", 0.8e6)
THRUSTERS = []
JET_AXES = axes_from(RIGHT, UP)          # own -Z to the nose, the flame out the back
for w0 in (1.5, 2.3):
    for s in SIDES:
        THRUSTERS.append(part("thruster", sbox(s, w0, w0 + 0.7, 11.6, 12.4, TOP, TOP + 0.7), JET_AXES, DARK,
                              material=ARMOUR, settings={"thrust": THRUST_EACH, "ideal": True}))
for n_ in NOZZLES:
    b.parts[n_]["settings"]["thrust"] = 2.0 * THRUST_EACH
THRUSTERS += NOZZLES

ATT = part("attitude_sensor", box(3.0, 3.3, -0.15, 0.15, TOP, TOP + 0.3), NOSE_AXES, DARK, material=ARMOUR)
SPEED = part("speed_sensor", box(3.4, 3.7, -0.15, 0.15, TOP, TOP + 0.3), NOSE_AXES, DARK, material=ARMOUR)
ATT_M = part("attitude_sensor", box(5.0, 5.3, -0.15, 0.15, TOP, TOP + 0.3), MECH_AXES, DARK, material=ARMOUR)
SPEED_M = part("speed_sensor", box(5.4, 5.7, -0.15, 0.15, TOP, TOP + 0.3), MECH_AXES, DARK, material=ARMOUR)
ALT = part("altitude_sensor", box(5.8, 6.1, -0.15, 0.15, TOP, TOP + 0.3), IDENTITY, DARK, material=ARMOUR)

# ---------------------------------------------------------------------------
# Weapons, the Rampart's: every missile a cone, a warhead, a seeker, an
# impact detector and a fuse gate on a solid rocket, on a reload gate.
MISSILE_DOWN = axes_from(RIGHT, FWD)          # own -Z down: out of the chest (the jet's belly)
FIST_AXES = axes_from(LEFT, UP)               # own -Z aft: out of the fists
GATE_FWD = ([0, 0, 1], [1, 0, 0], [0, 1, 0])
GATE_AFT = ([0, 0, -1], [-1, 0, 0], [0, 1, 0])
GATE_DOWN = axes_from(FWD, DOWN)
MAT_M = "aluminum"
MISSILES = {"aa": [], "chest": [], "fist": []}   # (gate, rocket, fuse, warhead, side)
MISSILE_PARTS = {}


DETECT_G = 300.0
def missile(kind, s, along, start, w0, w1, h0, h1, lengths, axes, gate_axes, seek, blast, destruct=None):
    """As the Rampart's: the nose at `start` along `along` ("a" aft, "-a"
    forward, "-h" down), across w0-w1 and h0-h1 (for "-h", a0-a1). With
    `destruct` (seconds), three more gates between the fuse and the motor
    blow it up that long after its motor lights if it has hit nothing."""
    first = len(b.parts)
    pieces = []
    t = start
    for length in lengths:
        if along == "a":
            seg = sbox(s, w0, w1, t, t + length, h0, h1)
        elif along == "-a":
            seg = sbox(s, w0, w1, t - length, t, h0, h1)
        else:
            seg = sbox(s, w0, w1, h0, h1, t, t + length)
        pieces.append(seg)
        t = t + length if along != "-a" else t - length
    cone_dir = {"a": AFT, "-a": FWD, "-h": DOWN}[along]
    b.along("cone", pieces[0], cone_dir, DARK, material=MAT_M)
    warhead = part("explosive_block", pieces[1], IDENTITY, "#d02818", material=ARMOUR, settings={"blast_radius": blast})
    seeker = part("seeker", pieces[2], axes, DARK, material=MAT_M, settings=dict(seek))
    # The contact fuse trips at 150 g, as the Rampart's; the anti-air ones
    # at 300 g: a seeker that swings one round onto a target behind (all
    # round) spins it up at once, and with its fuse a little off its middle
    # that read as 150 to 600 g, setting it off by the jet. A hit on the
    # ground or a building reads thousands.
    det = part("impact_detector", pieces[3], IDENTITY, GUNMETAL, material=MAT_M,
               settings={"threshold": DETECT_G if kind == "aa" else 150.0, "pulse": 0.2})
    rocket = part("solid_rocket", pieces[-2], axes, STEEL_C, material=MAT_M,
                  settings={"thrust": 0.0, "burn_time": 4.0, "ideal": False})
    near = {"part": seeker, "output": "near"}
    if destruct is not None:
        # Self-destruct: the timer is on for `destruct` s from the motor
        # lighting, the motor burns on (an ideal motor, see MOTORS), and the
        # two differ only after the timer runs out, while the motor burns. A missile that
        # found nothing never coasts on ahead, slowing, for a fast jet
        # behind it to run into.
        lit = {"part": rocket, "output": "thrust"}
        timer = part("boolean_gate", pieces[5], IDENTITY, GUNMETAL, material=MAT_M,
                     settings={"operation": "Timer", "seconds": destruct, "visible_after_spawn": True},
                     links={"a": lit})
        late = part("boolean_gate", pieces[6], IDENTITY, GUNMETAL, material=MAT_M,
                    settings={"operation": "XOR", "seconds": 1.0, "visible_after_spawn": True},
                    links={"a": lit, "b": {"part": timer, "output": "result"}})
        either_ = part("boolean_gate", pieces[7], IDENTITY, GUNMETAL, material=MAT_M,
                       settings={"operation": "OR", "seconds": 1.0, "visible_after_spawn": True},
                       links={"a": near, "b": {"part": late, "output": "result"}})
        near = {"part": either_, "output": "result"}
    fuse = part("boolean_gate", pieces[4], IDENTITY, GUNMETAL, material=MAT_M,
                settings={"operation": "OR", "seconds": 1.0, "visible_after_spawn": True},
                links={"a": {"part": det, "output": "triggered"}, "b": near})
    MISSILE_PARTS.setdefault(kind, list(range(first, len(b.parts))))
    gate_ = part("reload_gate", pieces[-1], gate_axes, COPPER, material="steel",
                 settings={"reload_time": 0.0, "reloads": 0.0, "safe_time": 0.6, "push_speed": 25.0})
    MISSILES[kind].append((gate_, rocket, fuse, warhead, s))


# The anti-air barrages: two packs on its back beside the canopy (standing,
# over its shoulders), twelve each. As a jet they fire forward over the
# nose; standing, straight up, and turn onto aircraft out to 20 km.
AA_SEEK = {"looks_for": "Air targets", "range": 20000.0, "cone": 60.0, "all_round": 15000.0,
           "steer": "When let go", "turn_g": 40.0, "delay": 1.2, "fuse": 8.0, "spread": True,
           "guide": "Its own nose"}
AA_A = (2.7, 6.5)
AA_COLS = [1.60, 1.97, 2.34, 2.71]
AA_FLOOR = TOP + 0.10
AA_ROWS = [AA_FLOOR + 0.02, AA_FLOOR + 0.39, AA_FLOOR + 0.76]
AA_LID = AA_FLOOR + 1.20
AA_LEN = (0.4, 0.55, 0.2, 0.2, 0.15, 0.15, 0.15, 0.15, 1.2, 0.3)
AA_BURN = 20.0
AA_DESTRUCT = 19.0
AA_GATE_END = AA_A[0] + 0.05 + sum(AA_LEN)
for s in SIDES:
    blk(sbox(s, 1.50, TORSO_W, AA_A[0], AA_A[1], TOP, AA_FLOOR), GUNMETAL)          # its floor
    blk(sbox(s, 1.55, 3.10, AA_GATE_END, AA_A[1], AA_FLOOR, AA_LID), GUNMETAL)      # the back plate
    blk(sbox(s, 1.50, TORSO_W, AA_A[0], AA_A[1], AA_LID, AA_LID + 0.15), COBALT)    # the lid
    for s_wall in (1.50, 3.10):
        blk(sbox(s, s_wall, s_wall + 0.05, AA_A[0], AA_A[1], AA_FLOOR, AA_LID), SLATE)   # the cheeks
    for w0 in AA_COLS:
        for h0 in AA_ROWS:
            missile("aa", s, "a", AA_A[0] + 0.05, w0, w0 + 0.35, h0, h0 + 0.35,
                    AA_LEN, NOSE_AXES, GATE_FWD, AA_SEEK, 12.0, destruct=AA_DESTRUCT)

# The chest barrage: twenty-four tubes in the bay, firing straight ahead
# of the mech (as a jet, straight down out of its belly, at the ground).
CHEST_SEEK = {"looks_for": "Ground targets", "range": 4000.0, "cone": 45.0, "all_round": 0.0,
              "steer": "When let go", "turn_g": 30.0, "delay": 1.0, "fuse": 8.0, "spread": True,
              "guide": "Its own nose"}
CHEST_COLS = [-1.575, -1.025, -0.475, 0.075, 0.625, 1.175]
CHEST_ROWS = [5.3, 6.3, 7.3, 8.3]
for a0 in CHEST_ROWS:
    for w0 in CHEST_COLS:
        missile("chest", 1, "-h", BELLY + 0.05, w0, w0 + 0.4, a0, a0 + 0.4,
                (0.35, 0.5, 0.2, 0.2, 0.15, 1.25, 0.3), MISSILE_DOWN, GATE_DOWN, CHEST_SEEK, 12.0)

# The fist blasts: four heavy missiles in each fist.
FIST_SEEK = {"looks_for": "Air, then ground", "range": 8000.0, "cone": 25.0, "all_round": 0.0,
             "steer": "When let go", "turn_g": 25.0, "delay": 0.6, "fuse": 10.0, "spread": True,
             "guide": "Your aim (the crosshair)"}
for s in SIDES:
    for w0 in (3.95, 4.65):
        for h0 in (2.40, 3.10):
            missile("fist", s, "-a", 22.55, w0, w0 + 0.55, h0, h0 + 0.55,
                    (0.45, 0.8, 0.25, 0.2, 0.15, 0.95, 0.3), FIST_AXES, GATE_AFT, FIST_SEEK, 12.0)

# Guns. Hit-scan guns fire at your aim wherever it is within their cone.
GUNS = {"nose": [], "arm": [], "cannon": [], "knee": []}
MG = {"fire_rate": 30.0, "range": 3000.0, "unlimited_ammo": True, "cone": 180.0, "trigger": "Fire input only",
      "round_blast": 0.8}
HEAVY = {"fire_rate": 3.0, "range": 5000.0, "unlimited_ammo": True, "cone": 120.0, "trigger": "Fire input only",
         "round_blast": 9.0}
# In the nose, ahead of the canopy: four guns. They fire only as a jet,
# within 30 degrees of the nose: standing they point at the sky, and a round
# fired at your aim down past them would go through the AA missiles beside
# them (a gun's rounds hit its own build).
NOSE_MG = dict(MG, cone=30.0)
for s in SIDES:
    for w0 in (0.25, 0.65):
        GUNS["nose"].append(part("hitscan_gun", sbox(s, w0, w0 + 0.3, 3.0, 4.5, TOP, TOP + 0.3), NOSE_AXES, DARK,
                                 material="steel", settings=dict(NOSE_MG)))
# Along each forearm: two guns on its outside and a heavy cannon under them,
# their muzzles just past the knuckles: a round fired across the fist from
# behind it would burst on the fist, close to the cockpit.
GUN_AFT = axes_from(LEFT, UP)       # own -Z aft
MUZZLE = 22.8
for s in SIDES:
    for h0 in (3.40, 3.85):
        GUNS["arm"].append(part("hitscan_gun", sbox(s, FORE_OUT, FORE_OUT + 0.35, 17.0, MUZZLE, h0, h0 + 0.35), GUN_AFT,
                                DARK, material="steel", settings=dict(MG, cone=140.0)))
    GUNS["cannon"].append(part("hitscan_gun", sbox(s, FORE_OUT, FORE_OUT + 0.65, 14.5, MUZZLE, 1.85, 2.5), GUN_AFT,
                               GUNMETAL, material="steel", settings=dict(HEAVY)))
# Under each knee: two guns pointing the mech's way (as a jet, at the ground).
for s in SIDES:
    for w0 in (1.0, 2.0):
        GUNS["knee"].append(part("hitscan_gun", sbox(s, w0, w0 + 0.35, 22.8, 23.15, 0.7, 1.7), MISSILE_DOWN, DARK,
                                 material="steel", settings=dict(MG, cone=120.0)))
SIGHT = part("seeker", box(2.0, 2.25, -0.12, 0.12, 0.75, BELLY), MISSILE_DOWN, DARK, material=ARMOUR,
             settings={"looks_for": "Air, then ground", "range": 8000.0, "cone": 8.0, "all_round": 0.0,
                       "steer": "Never", "turn_g": 0.0, "delay": 0.0, "fuse": 0.0, "spread": False,
                       "guide": "Your aim (the crosshair)"})
# And a forward one for the lock as a jet.
SIGHT_JET = part("seeker", box(0.0, 0.25, -0.12, 0.12, 3.2, 3.45), NOSE_AXES, DARK, material=ARMOUR,
                 settings={"looks_for": "Air, then ground", "range": 15000.0, "cone": 10.0, "all_round": 0.0,
                           "steer": "Never", "turn_g": 0.0, "delay": 0.0, "fuse": 0.0, "spread": False,
                           "guide": "Its own nose"})

# Smoke shells on the packs' lids and flares and smoke on the tail booms,
# all letting go off its back (as a jet, straight up).
SMOKE = []
SMOKE_AXES = axes_from(FWD, DOWN)   # face -Y up
for s in SIDES:
    for a0 in (3.2, 5.0):
        SMOKE.append(part("countermeasures", sbox(s, 2.0, 2.6, a0, a0 + 0.6, AA_LID + 0.15, AA_LID + 0.75), SMOKE_AXES,
                          DARK, material="steel", settings={"kind": "Smoke", "salvo": 6.0, "gap": 0.15, "load": 120.0}))
    for w0 in (0.6, 1.5):
        SMOKE.append(part("countermeasures", sbox(s, w0, w0 + 0.6, 26.4, 27.0, TOP, TOP + 0.6), SMOKE_AXES, DARK,
                          material="steel", settings={"kind": "Smoke", "salvo": 6.0, "gap": 0.15, "load": 120.0}))
FLARES = []
for s in SIDES:
    for w0, kind in ((0.6, "Flares"), (1.5, "Chaff")):
        FLARES.append(part("countermeasures", sbox(s, w0, w0 + 0.6, 25.0, 25.6, TOP, TOP + 0.6), SMOKE_AXES, DARK,
                           material="steel", settings={"kind": kind, "salvo": 4.0, "gap": 0.12, "load": 60.0}))

FEET_SENSORS = {}
for s in SIDES:
    FEET_SENSORS[s] = part("distance_sensor", sbox(s, 2.9, 3.2, 30.3, 30.6, 0.9, 1.2), axes_from(RIGHT, FWD), DARK,
                           material=ARMOUR, settings={"range": 400.0})


# ---------------------------------------------------------------------------
# Weights: every part's volume share from the game's part list.
def _fills():
    text = open(os.path.join(HERE, "..", "scripts", "part_library.gd")).read()
    out = {}
    for m in re.finditer(r'^\t"([a-z_]+)": \["[^"]*", "[^"]*", Vector3\([^)]*\), ([0-9.]+),', text, re.M):
        out[m.group(1)] = float(m.group(2))
    return out


def _densities():
    text = open(os.path.join(HERE, "..", "scripts", "material_library.gd")).read()
    return {m.group(1): float(m.group(2)) for m in re.finditer(r'"([a-z_]+)": \{"name": "[^"]*", "density": ([0-9.]+)', text)}


FILL = _fills()
DENSITY = _densities()
CONTROL = {"input_block", "boolean_gate", "number_gate", "pid_controller", "pwm_generator", "mouse_click",
           "gamepad_input", "camera", "hud_indicator"}


def hidden(p_):
    return p_["type"] in CONTROL and not p_.get("settings", {}).get("visible_after_spawn")


def mass_of(p_):
    if hidden(p_):
        return 0.0
    sx, sy, sz = p_["size"]
    return sx * sy * sz / 64.0 * FILL.get(p_["type"], 1.0) * DENSITY[p_["material"]]


def centre_of(parts):
    """The mass and the centre of mass, in (a, w, h) metres."""
    m = sa = sw = sh = 0.0
    for p_ in parts:
        k = mass_of(p_)
        m += k
        sa += k * (XN - p_["pos"][0]) / M
        sh += k * p_["pos"][1] / M
        sw += k * (ZC - p_["pos"][2]) / M
    return m, (sa / m, sw / m, sh / m)


def inertia_about(parts, c):
    """Point-mass moments about (a, w, h): pitch (about w), roll (about a), yaw (about h)."""
    ip = ir = iy = 0.0
    for p_ in parts:
        k = mass_of(p_)
        if k == 0.0:
            continue
        a = (XN - p_["pos"][0]) / M - c[0]
        w = (ZC - p_["pos"][2]) / M - c[1]
        h = p_["pos"][1] / M - c[2]
        ip += k * (a * a + h * h)
        ir += k * (w * w + h * h)
        iy += k * (a * a + w * w)
    return ip, ir, iy


# ---------------------------------------------------------------------------
# The flight engines and reaction jets, hidden in the body (as the F-35's
# are): every one welded to the torso, so the whole jet turns about it.
AIR_MASS, AIR_CG = centre_of(b.parts)
I_PITCH, I_ROLL, I_YAW = inertia_about(b.parts, AIR_CG)
WEIGHT = AIR_MASS * 9.81
CG_H = AIR_CG[2]
DRY = tune("DRY_TW", 1.3) * WEIGHT           # N: the right trigger
BURN = tune("BURN", 64.0e6)                   # N on top: the left trigger
# Reaction jets: their push and lever arm give the angular accelerations asked for.
PITCH_ARM = AIR_CG[0] - (PITCH_HOLE[0] + PITCH_HOLE[1]) / 2
YAW_ARM = AIR_CG[0] - (YAW_HOLE[0] + YAW_HOLE[1]) / 2
ROLL_ARM = (ROLL_HOLES[0][2] + ROLL_HOLES[0][3]) / 2
PITCH_RCS = tune("PITCH_ACC", 5.0) * I_PITCH / PITCH_ARM
YAW_RCS = tune("YAW_ACC", 1.2) * I_YAW / YAW_ARM
ROLL_RCS = tune("ROLL_ACC", 12.0) * I_ROLL / ROLL_ARM / 2.0
ASSIST = tune("ASSIST_G", 7.5) * WEIGHT      # straight lift at full stick (a game's turn, as the F-35's)
UP_AXES = axes_from(FWD, RIGHT)               # own -Z up: pushes up
DOWN_AXES = axes_from(FWD, LEFT)              # pushes down
HIDDEN = ARMOUR


def hidden_jet(hole, axes, thrust):
    return part("thruster", box(*hole), axes, DARK, material=HIDDEN, settings={"thrust": thrust, "ideal": True})


MAIN = [hidden_jet(h_, JET_AXES, DRY / 2.0) for h_ in MAIN_HOLES]
BURNERS = [hidden_jet(h_, JET_AXES, BURN / 2.0) for h_ in BURN_HOLES]
PITCH_T = hidden_jet(PITCH_HOLE, UP_AXES, PITCH_RCS)                    # positive: the nose up
YAW_T = hidden_jet(YAW_HOLE, axes_from(UP, FWD), YAW_RCS)              # positive: the nose to the right
ROLLS = {s: hidden_jet(ROLL_HOLES[k_], UP_AXES if s > 0 else DOWN_AXES, ROLL_RCS) for k_, s in enumerate(SIDES)}
ASSIST_T = hidden_jet(ASSIST_HOLE, UP_AXES, ASSIST)                     # straight lift


# ---------------------------------------------------------------------------
# Logic: weightless and hidden once spawned, in rows on the pad's floor.
_logic_slot = [0]


def logic(ptype, settings, links=None):
    n = _logic_slot[0]
    _logic_slot[0] += 1
    col, row = n % 40, n // 40
    x, z = 4 + col * 1.5, 4 + row * 1.5
    d = {}
    if links:
        d = {port: {"part": src, "output": out} for port, (src, out) in links.items()}
    return b.add(ptype, (x, x + 1, 0, 0.5, z, z + 1), IDENT, "#2a2c33", material="plastic",
                 settings=settings, links=d)


def pad(control, deadzone=0.12, mode="Hold", curve=1.0, second=None):
    s_ = {"control": control, "mode": mode, "curve": curve, "deadzone": deadzone, "scale": 1.0,
          "output": "Number from two controls" if second else "One control"}
    if second:
        s_["second_control"] = second
    return logic("gamepad_input", s_)


def key(k, second=None, mode="Hold"):
    return logic("input_block", {"key": k, "mode": mode,
                                 "output": "Number from two keys" if second else "Boolean",
                                 "second_key": second or ""})


def mouse(button, mode="Hold"):
    return logic("mouse_click", {"button": button, "mode": mode})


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


def pid(setpoint, measured, kp, ki=0.0, kd=0.0, lo=-1.0, hi=1.0):
    links = {}
    if setpoint is not None:
        links["setpoint"] = setpoint
    if measured is not None:
        links["measurement"] = measured
    return logic("pid_controller", {"kp": kp, "ki": ki, "kd": kd, "output_min": lo, "output_max": hi}, links)


def V(i):
    return (i, "value")


def R(i):
    return (i, "result")


def T(i):
    return (i, "is_true")


def P(i):
    return (i, "pressed")


def O(i):
    return (i, "output")


_consts = {}


def const(v):
    if v not in _consts:
        _consts[v] = R(gate("Constant", value=v))
    return _consts[v]


def clamp(src, lo, hi):
    return R(gate("Clamp", src, const(lo), const(hi)))


def add(a, b_):
    return R(gate("Add", a, b_))


def addk(a, k):
    return R(gate("Add", a, value=k))


def sub(a, b_):
    return R(gate("Subtract", a, b_))


def mul(a, k):
    return R(gate("Multiply", a, value=k))


def mulv(a, b_):
    return R(gate("Multiply", a, b_))


def select(cond, yes, no):
    return R(gate("Select", cond, yes, no))


def ramp(src, lo, hi):
    """0 at lo, 1 at hi, held between."""
    return clamp(R(gate("Map range", src, const(lo), const(hi))), 0.0, 1.0)


def smoothstep(x):
    x2 = mulv(x, x)
    return sub(mul(x2, 3.0), mul(mulv(x2, x), 2.0))


def either(a, b_):
    return R(bgate("OR", a, b_))


def both(a, b_):
    return R(bgate("AND", a, b_))


def not_(a):
    return R(bgate("NOT", a))


def is_over(src, k):
    return T(gate("Compare", src, value=k))


def smooth(target, rate, lo, hi):
    """`target` followed with a lag of 1/rate seconds."""
    p_ = pid(target, None, 0.0, rate, 0.0, lo, hi)
    b.link(p_, "measurement", p_, "output")
    return O(p_)


def for_after(src, seconds):
    """On while `src` is on, and for `seconds` after it goes off (and not
    at the start, before it has ever been on)."""
    ever = bgate("Latch", src)
    return either(src, both(R(bgate("Timer", not_(src), seconds=seconds)), R(ever)))


# ---------------------------------------------------------------------------
# The controls.
stick_y = clamp(add(V(pad("Left stick Y (up +)")), V(key("W", "S"))), -1.0, 1.0)
stick_x = clamp(add(V(pad("Left stick X (right +)")), V(key("D", "A"))), -1.0, 1.0)
yaw_in = clamp(add(V(pad("D-pad right", second="D-pad left")), V(key("X", "Z"))), -1.0, 1.0)
rt = V(pad("RT / R2 trigger", deadzone=0.04))
lt = V(pad("LT / L2 trigger", deadzone=0.04))
key_shift = P(key("Shift"))
rush = either(P(pad("RB / R1")), key_shift)                 # the run on foot
jump_held = either(P(pad("LB / L1")), P(key("C")))
mech_asked = R(bgate("XOR", P(pad("Y / Triangle", mode="Toggle")), P(key("T", mode="Toggle"))))
FV = (SPEED, "forward")
V_ALL = (SPEED, "speed")
ground_gap = R(gate("Min", (FEET_SENSORS[1], "distance"), (FEET_SENSORS[-1], "distance")))
aloft = is_over(ground_gap, tune("ALOFT", 8.0))

# The change: a clock from 0 (a jet) to 1 (standing). On the ground it runs
# at about the Rampart's pace, standing the whole jet up on its tail; in the
# air it swings round in AIR_CHANGE seconds.
CHANGE_TIME = tune("CHANGE_TIME", 12.0)
AIR_CHANGE = tune("AIR_CHANGE", 4.0)
# Whether it changes in the air is settled at either end of the clock and
# kept through the change: half-way, the folding feet see nothing below.
clock_ = pid(None, const(0.0), 0.0, 1.0, 0.0, 0.0, 1.0)
at_end = either(not_(is_over(O(clock_), 0.005)), is_over(O(clock_), 0.995))
air_mode = bgate("Latch")
b.link(air_mode, "a", *both(at_end, aloft))
b.link(air_mode, "b", *both(at_end, not_(aloft)))
in_air = R(air_mode)
rate_now = select(in_air, const(1.0 / AIR_CHANGE), const(1.0 / CHANGE_TIME))
step_ = R(gate("Clamp", mul(sub(select(mech_asked, const(1.0), const(0.0)), O(clock_)), 1000.0),
               mul(rate_now, -1.0), rate_now))
b.link(clock_, "setpoint", *step_)
change = O(clock_)
standing_up = smoothstep(ramp(change, 0.04, 0.68))     # 0 lying as a jet, 1 upright
feet_down = smoothstep(ramp(change, 0.70, 0.90))       # the feet unfold
crouch_in = ramp(change, 0.90, 1.0)
not_jet = is_over(change, 0.005)
jet = not_(not_jet)
on_feet = is_over(change, 0.995)
# Changing in the air, each way.
air_to_mech = both(both(mech_asked, not_jet), both(not_(on_feet), in_air))
air_to_jet = both(both(not_(mech_asked), not_jet), in_air)
flying = both(jet, aloft)
b.link(GYRO, "on", *not_jet)

HAND = tune("HAND", 1.0)


def hip_angle(s, flex):
    return mul(flex, -s * HAND)


def knee_angle(s, bend):
    return mul(bend, -s * HAND)


def ankle_angle(s, rot):
    return mul(rot, s * HAND)


# ---------------------------------------------------------------------------
# Walking: the Rampart's gait.
L_THIGH = KNEE[0] - HIP[0]
L_SHIN = ANKLE[0] - KNEE[0]
CROUCH = tune("CROUCH", 16.0)
F_WALK = tune("F_WALK", 0.45)
F_RUN = tune("F_RUN", 0.85)
DUTY = tune("DUTY", 0.6)
A_WALK = tune("A_WALK", 12.0)
A_RUN = tune("A_RUN", 26.0)
A_RATE = tune("A_RATE", 10.0)
LIFT = tune("LIFT", 25.0)
RAMP_T = tune("RAMP", 2.0)
YAW_MAX = tune("YAW_MAX", 22.0)
LEVEL = tune("LEVEL", 0.0)
HIP_SHARE = L_SHIN / (L_THIGH + L_SHIN)


def limited(target, rate, lo, hi, k=4.0):
    p_ = pid(None, const(0.0), 0.0, 1.0, 0.0, lo, hi)
    step = clamp(mul(sub(target, O(p_)), k), -rate, rate)
    b.link(p_, "setpoint", *step)
    return O(p_)


on_legs = both(on_feet, R(bgate("NOR", rush, jump_held)))
fwd_on_feet = select(on_legs, stick_y, const(0.0))
a_top = select(rush, const(A_RUN), const(A_WALK))
amp = limited(mulv(fwd_on_feet, a_top), A_RATE, -A_RUN, A_RUN)
turn_on_feet = select(on_feet, stick_x, const(0.0))
asked = either(is_over(R(gate("Absolute value", fwd_on_feet)), 0.05),
               is_over(R(gate("Absolute value", turn_on_feet)), 0.05))
striding = either(asked, is_over(R(gate("Absolute value", amp)), 1.0))
stepping = smooth(select(striding, const(1.0), const(0.0)), RAMP_T, 0.0, 1.0)
moving = is_over(stepping, 0.02)
freq = add(const(F_WALK), mul(clamp(R(gate("Divide", R(gate("Absolute value", amp)), const(A_RUN))), 0.0, 1.0),
                              F_RUN - F_WALK))
CLOCK = logic("pwm_generator", {"frequency": F_WALK, "duty": 50.0}, {"enable": moving, "frequency": freq})
phase = (CLOCK, "phase")
lift_on = mul(stepping, LIFT)
crouch = mulv(crouch_in, add(const(CROUCH), select(on_legs, const(0.0), const(tune("TUCK", 22.0)))))

LEG_ANGLES = {}
for s in SIDES:
    leg = LEGS[s]
    p_i = R(gate("Modulo", addk(phase, 0.0 if s > 0 else 0.5), value=1.0))
    down = T(gate("Compare", const(DUTY), p_i))
    sw = clamp(R(gate("Map range", p_i, const(DUTY), const(1.0))), 0.0, 1.0)
    s2 = mulv(sw, sw)
    s3 = mulv(s2, sw)
    k_ = (1.0 - DUTY) / DUTY
    swing = addk(add(add(mul(s3, -4.0 - 4.0 * k_), mul(s2, 6.0 + 6.0 * k_)), mul(sw, -2.0 * k_)), -1.0)
    tri = select(down, addk(mul(p_i, -2.0 / DUTY), 1.0), swing)
    q_ = sub(sw, s2)
    bump = mul(mulv(q_, q_), 16.0)
    swing_fwd = mulv(tri, mulv(amp, stepping))
    level = mul(mulv(swing_fwd, swing_fwd), -LEVEL)
    bend = add(add(crouch, mulv(bump, lift_on)), level)
    flex = add(swing_fwd, mul(bend, HIP_SHARE))
    unfold = mul(feet_down, -90.0)
    foot = add(unfold, sub(bend, flex))
    b.link(leg["hip"], "angle", *hip_angle(s, flex))
    b.link(leg["knee"], "angle", *knee_angle(s, bend))
    b.link(leg["ankle"], "angle", *ankle_angle(s, foot))
    LEG_ANGLES[s] = (flex, bend, foot)

pitch_hold = addk(mul(standing_up, 90.0), -90.0)
b.link(GYRO, "yaw_rate", *mul(turn_on_feet, YAW_MAX))
b.link(SEAT_SERVO, "angle", *mul(standing_up, -90.0 * HAND))

# ---------------------------------------------------------------------------
# The engines. RT (K, or M for cruise) is the throttle, LT (Shift) the
# afterburner, which runs the throttle full. Changing into a jet in the air,
# they light by themselves.
key_m = V(key("M", mode="Toggle"))
throttle_in = clamp(R(gate("Max", R(gate("Max", rt, mul(key_m, 0.55))), V(key("K")))), 0.0, 1.0)
# The afterburner holds off while the anti-air missiles go and for 2 s
# after: lit, a fast jet would run into its own missiles still speeding up
# ahead of it (they turn onto aircraft behind it too).
aa_press = either(P(pad("D-pad up")), P(key("G")))
aa_held = either(aa_press, R(bgate("Timer", aa_press, seconds=3.0)))
aa_going = either(aa_press, R(bgate("Timer", aa_press, seconds=5.0)))
burn_in = both(either(is_over(lt, 0.5), key_shift), not_(aa_going))
burning = both(jet, burn_in)
thr = select(either(burning, air_to_jet), const(1.0), select(jet, throttle_in, const(0.0)))
for m_ in MAIN:
    b.link(m_, "throttle", *thr)
# The afterburner grows with the square of the speed, as the drag does, so
# it pulls along at about 6 g however fast it goes, short of its missiles'
# 16 to 20 g (lit at once it would catch them up), and full near the top.
V_FULL = tune("V_FULL", 1100.0)
burn_share = clamp(addk(mul(mulv(FV, FV), 1.0 / (V_FULL * V_FULL)), tune("BURN_FLOOR", 0.2)), 0.0, 1.0)
for m_ in BURNERS:
    b.link(m_, "throttle", *select(burning, burn_share, const(0.0)))

# On the ground as a jet: the nose wheels steer with the roll stick and the
# yaw keys; the wheels brake with the throttle shut. Changing or standing,
# they are held.
for motors in (FRONT_MOTORS, REAR_MOTORS):
    for s in SIDES:
        b.link(motors[s], "brake", *select(not_jet, const(1.0), select(is_over(thr, 0.01), const(0.0), const(1.0))))
WHEELBASE = AR - AF
lock = R(gate("Min", R(gate("Divide", const(math.degrees(WHEELBASE * 6.0)),
                            R(gate("Max", mulv(FV, FV), value=1.0)))), value=STEER_MAX))
steer = select(not_jet, const(0.0), mulv(clamp(add(stick_x, yaw_in), -1.0, 1.0), lock))
for s in SIDES:
    b.link(STEERS[s], "angle", *steer)

# ---------------------------------------------------------------------------
# Flight controls: rate commands from the stick, a PID on each axis driving
# its reaction jet, and straight lift with the pitch stick (a game's turn).
# In pitch the rate is held to what G_MAX allows at the speed.
PITCH_RATE = tune("PITCH_RATE", 50.0)
ROLL_RATE = tune("ROLL_RATE", 200.0)
YAW_RATE = tune("YAW_RATE", 20.0)
G_MAX = tune("G_MAX", 24.0)
v_floor = R(gate("Max", V_ALL, value=40.0))
g_rate = R(gate("Divide", const(G_MAX * 9.81 * 57.3), v_floor))
pitch_lim = R(gate("Min", g_rate, value=PITCH_RATE))
# Past AOA_MAX degrees of angle of attack a pull is eased off, so a hard
# turn holds its speed instead of mushing (the F-35's limit is 30).
aoa = mul(R(gate("Divide", (SPEED, "upward"), R(gate("Max", FV, value=30.0)))), -57.3)
aoa_over = R(gate("Max", addk(aoa, -tune("AOA_MAX", 25.0)), value=0.0))
pitch_cmd = sub(mulv(stick_y, pitch_lim), mulv(mul(aoa_over, tune("AOA_K", 4.0)), select(flying, const(1.0), const(0.0))))
roll_cmd = select(aloft, mul(stick_x, ROLL_RATE), const(0.0))     # on the ground the stick steers
slip = mul(R(gate("Divide", (SPEED, "sideways"), v_floor)), 57.3)
# On the ground the yaw jet helps the nose wheels round: the roll stick and
# the yaw keys ask for up to GROUND_YAW degrees a second.
GROUND_YAW = tune("GROUND_YAW", 12.0)
yaw_cmd = select(aloft, add(mul(yaw_in, YAW_RATE), mul(slip, tune("SLIP_K", 0.6))),
                 mul(clamp(add(stick_x, yaw_in), -1.0, 1.0), GROUND_YAW))
rates = {"pitch": (ATT, "pitch_rate"), "roll": (ATT, "roll_rate"), "yaw": (ATT, "yaw_rate")}


def axis_pid(cmd, measured, kp, ki):
    """A rate loop: its setpoint is the command as a jet, the rate itself
    otherwise, so it rests when not flying."""
    p_ = pid(select(jet, cmd, measured), measured, kp, ki, 0.0, -1.0, 1.0)
    return select(jet, O(p_), const(0.0))


pitch_out = axis_pid(pitch_cmd, rates["pitch"], tune("KP_PITCH", 0.08), tune("KI_PITCH", 0.15))
roll_out = axis_pid(roll_cmd, rates["roll"], tune("KP_ROLL", 0.03), tune("KI_ROLL", 0.02))
yaw_out = axis_pid(yaw_cmd, rates["yaw"], tune("KP_YAW", 0.1), tune("KI_YAW", 0.1))
b.link(PITCH_T, "throttle", *pitch_out)
# On the ground the wheels hold it level: the roll jets rest.
b.link(YAW_T, "throttle", *yaw_out)
for s in SIDES:
    b.link(ROLLS[s], "throttle", *select(aloft, roll_out, const(0.0)))
# The lift: fading in from 40 to 120 m/s, flying only.
lift_fade = ramp(V_ALL, 40.0, 120.0)
b.link(ASSIST_T, "throttle", *select(flying, mulv(stick_y, lift_fade), const(0.0)))

# ---------------------------------------------------------------------------
# The jump jets, standing: the Rampart's jump, rocket run and landings, and
# the descent after changing in the air.
v_up = (SPEED_M, "upward")
# How fast it climbs or sinks, straight up, whichever way it leans: the
# height against itself a moment ago.
alt_lag = smooth((ALT, "altitude"), 8.0, -1.0e6, 1.0e6)
v_vert = mul(sub((ALT, "altitude"), alt_lag), 8.0)
v_fwd_m = (SPEED_M, "forward")
jumping = both(on_feet, jump_held)
running_on_jets = both(both(on_feet, rush), not_(jump_held))
ran_lately = for_after(running_on_jets, 20.0)
braking_run = both(both(both(on_feet, ran_lately), R(bgate("NOR", rush, jump_held))),
                   is_over(R(gate("Absolute value", (SPEED_M, "forward"))), 2.0))
dashing = either(running_on_jets, braking_run)
flew_lately = for_after(either(flying, air_to_jet), 40.0)
after_jump = either(for_after(either(jumping, dashing), 15.0), flew_lately)
airborne = both(both(on_feet, after_jump), is_over(ground_gap, tune("AIR_GAP", 0.8)))
landing_burn = either(both(both(airborne, not_(jumping)), not_(dashing)),
                      both(air_to_mech, is_over(standing_up, 0.25)))
v_want = mul(addk(mul(R(gate("Min", ground_gap, value=tune("LAND_CAP", 100.0))), tune("LAND_SLOPE", 0.3)),
                 tune("LAND_V0", 1.5)), -1.0)
jets_on = either(either(jumping, landing_burn), either(dashing, either(both(jet, is_over(thr, 0.02)), air_to_jet)))
TOTAL_THRUST = THRUST_EACH * 8
RUN_HEIGHT = tune("RUN_HEIGHT", 7.0)
RUN_TOP = tune("RUN_TOP", 42.0)
RUN_LEAN = tune("RUN_LEAN", 24.0)
hover_pid = pid(const(RUN_HEIGHT), ground_gap, 0.08, 0.0, 0.12, -0.4, 0.4)
HOVER_GATE = gate("Constant", value=0.5)   # the jets' share of its weight: set below
hover_base = R(HOVER_GATE)
land_throttle = clamp(add(hover_base, mul(sub(v_want, v_vert), tune("LAND_K", 0.08))), 0.0, 1.0)
mech_throttle = select(dashing, clamp(add(hover_base, O(hover_pid)), 0.0, 1.0),
                       select(landing_burn, land_throttle, const(1.0)))
throttle = select(either(jet, air_to_jet), thr, mech_throttle)
for j in THRUSTERS:
    b.link(j, "on", *jets_on)
    b.link(j, "throttle", *throttle)
slow_enough = clamp(mul(addk(v_fwd_m, -RUN_TOP), -0.1), 0.0, 1.0)
run_lean = mulv(mul(clamp(stick_y, 0.0, 1.0), -RUN_LEAN), slow_enough)
BRAKE_LEAN = tune("BRAKE_LEAN", 30.0)
brake_lean = clamp(mul(v_fwd_m, tune("BRAKE_KP", 3.0)), -BRAKE_LEAN, BRAKE_LEAN)
HIP_H = tune("HIP_H", 15.0)
v_gait = mul(mulv(mulv(amp, stepping), freq), 2.0 * HIP_H * math.pi / 180.0 / DUTY)
WALK_LEAN = tune("WALK_LEAN", 10.0)
walk_lean = clamp(mul(sub(v_fwd_m, v_gait), tune("WALK_KP", 1.5)), -WALK_LEAN, WALK_LEAN)
# Down from a flight, it leans back against its speed over the ground too.
coming_down = both(either(airborne, air_to_mech), flew_lately)
lean = select(running_on_jets, run_lean, select(either(braking_run, coming_down), brake_lean,
              select(either(jumping, airborne), mul(stick_y, -22.0), select(on_legs, walk_lean, const(0.0)))))
b.link(GYRO, "pitch", *add(pitch_hold, lean))


# ---------------------------------------------------------------------------
# Weapons' controls.
#   A (left mouse), held: every gun that can bear (as a jet, the nose guns).
#   X (R), held: the chest barrage, eight a second; standing, or as a jet
#     over 30 m up (out of its belly, at the ground).
#   D-pad down (V): the chest barrage, all 24 at once.
#   D-pad up (G): the anti-air barrage, all 24 (as a jet, over the nose).
#   LT (Q), held, standing: the arms come up and aim with you.
#   RT (right mouse), standing, arms up: the fists' missiles.
#   B (F): smoke shells all round, and flares and chaff.
def weigh(indices):
    return sum(mass_of(b.parts[i]) for i in indices)


MOTORS = {"aa": (tune("AA_G", 30.0), AA_BURN, 5.0), "chest": (20.0, 4.0, 4.0), "fist": (20.0, 4.0, 2.0)}
# The anti-air motors are "ideal" (no propellant to carry, and they burn
# until the missile hits or blows itself up at AA_DESTRUCT): twenty seconds
# of propellant on each of the 24 would weigh some 20 t on its back.
for kind, (g_, burn, reload_s) in MOTORS.items():
    kg = weigh(MISSILE_PARTS[kind])
    for m_ in MISSILES[kind]:
        b.parts[m_[1]]["settings"]["thrust"] = round(g_ * 9.81 * kg, -1)
        b.parts[m_[1]]["settings"]["burn_time"] = burn
        b.parts[m_[1]]["settings"]["ideal"] = kind == "aa"
        b.parts[m_[0]]["settings"]["reload_time"] = reload_s


def pulse(src, seconds=0.004):
    return R(bgate("Timer", src, seconds=seconds))


standing = on_feet
guns_held = either(P(pad("A / Cross")), P(mouse("Left")))
for g in GUNS["nose"]:
    b.link(g, "fire", *both(guns_held, jet))
for g in GUNS["arm"] + GUNS["cannon"] + GUNS["knee"]:
    b.link(g, "fire", *both(guns_held, standing))

aim_held = both(standing, either(is_over(lt, 0.3), P(key("Q"))))
arms_up = smooth(select(aim_held, const(1.0), const(0.0)), 4.0, 0.0, 1.0)
aim_up = clamp((SEAT, "aim_up"), -30.0, 60.0)
GUARD_SHOULDER = tune("GUARD_SHOULDER", 20.0)
GUARD_ELBOW = tune("GUARD_ELBOW", 80.0)
guard = smoothstep(ramp(change, 0.60, 0.76))
not_up = addk(mul(arms_up, -1.0), 1.0)
arm_flex = add(mulv(arms_up, addk(aim_up, 90.0)), mul(mulv(guard, not_up), GUARD_SHOULDER))
elbow_flex = mul(mulv(guard, not_up), GUARD_ELBOW)
for s in SIDES:
    b.link(ARMS[s]["shoulder"], "angle", *mul(arm_flex, -s * HAND))
    b.link(ARMS[s]["elbow"], "angle", *mul(elbow_flex, -s * HAND))


def barrage(kind, held=None, salvo=None, rate=8.0, allowed=None):
    group = MISSILES[kind]
    order = sorted(range(len(group)), key=lambda i: (group[i][4], i))
    left_ = [i for i in order if group[i][4] > 0]
    right_ = [i for i in order if group[i][4] < 0]
    seq = [x for pair in zip(left_, right_) for x in pair] if right_ else order
    n_ = len(seq)
    clock = None
    if held is not None:
        clock = logic("pwm_generator", {"frequency": rate / n_, "duty": 50.0}, {"enable": held})
    for slot, i in enumerate(seq):
        gate_, rocket, fuse, warhead = group[i][:4]
        go = None
        if clock is not None:
            turn = T(gate("Between", (clock, "phase"), const((slot + 0.05) / n_), const((slot + 1.0) / n_)))
            go = both(pulse(turn), held)
        if salvo is not None:
            go = salvo if go is None else either(go, salvo)
        if allowed is not None:
            go = both(go, allowed)
        release = both(go, (gate_, "loaded"))
        b.link(gate_, "release", *release)
        b.link(rocket, "ignite", *release)
        b.link(warhead, "detonate", fuse, "result")


arms_clear = not_(is_over(arms_up, 0.15))
chest_ok = either(both(standing, arms_clear), both(jet, is_over(ground_gap, 30.0)))
ripple_held = both(chest_ok, either(P(pad("X / Square")), P(key("R"))))
barrage("chest", held=ripple_held, salvo=both(chest_ok, either(P(pad("D-pad down", mode="Pulse")), P(key("V", mode="Pulse")))))
barrage("aa", held=aa_held, rate=8.0)
fist_press = both(is_over(arms_up, 0.8), either(is_over(rt, 0.5), P(mouse("Right"))))
barrage("fist", held=fist_press, rate=4.0)

smoke_press = either(P(pad("B / Circle", mode="Pulse")), P(key("F", mode="Pulse")))
for d_ in SMOKE + FLARES:
    b.link(d_, "fire", *smoke_press)


# ---------------------------------------------------------------------------
# On the screen.
def total_of(sources):
    run = add(sources[0], sources[1])
    for src in sources[2:]:
        run = add(run, src)
    return run


def hud(label, color, show_value, on=None, value=None):
    h = logic("hud_indicator", {"label": label, "color": color, "show_value": show_value})
    if on is not None:
        b.link(h, "on", *on)
    if value is not None:
        b.link(h, "value", *value)
    return h


hud("SPD km/h", "#8cff9a", True, value=mul(V_ALL, 3.6))
hud("ALT m", "#8cff9a", True, on=jet, value=(ALT, "altitude"))
hud("THR %", "#8cff9a", True, on=jet, value=mul(thr, 100.0))
hud("BURNER", "#ff8030", False, on=burning)
hud("MECH", "#ffb020", False, on=on_feet)
hud("CHANGING", "#ff8030", False, on=both(not_jet, not_(on_feet)))
hud("JETS", "#40c0ff", False, on=both(jets_on, not_(jet)))
hud("LOCK", "#ff3030", False, on=either(both(on_feet, (SIGHT, "locked")), both(jet, (SIGHT_JET, "locked"))))
hud("AA", "#ffd040", True, value=total_of([(m_[0], "loaded") for m_ in MISSILES["aa"]]))
hud("MSL", "#ffd040", True, value=total_of([(m_[0], "loaded") for m_ in MISSILES["chest"]]))


# ---------------------------------------------------------------------------
# Checks: no two parts of different materials, or any but blocks and
# wedges, overlap.
def world_box(p_):
    half = [0.0, 0.0, 0.0]
    for axis, size in zip((p_["x_axis"], p_["y_axis"], p_["z_axis"]), p_["size"]):
        for k in range(3):
            half[k] += abs(axis[k]) * size / 2.0
    return [p_["pos"][k] - half[k] for k in range(3)], [p_["pos"][k] + half[k] for k in range(3)]


def overlap(a, c):
    return all(a[0][k] < c[1][k] - 1e-3 and c[0][k] < a[1][k] - 1e-3 for k in range(3))


shown_parts = [i for i, p_ in enumerate(b.parts) if not hidden(p_)]
boxes = {i: world_box(b.parts[i]) for i in shown_parts}
bad = []
for n, i in enumerate(shown_parts):
    for j in shown_parts[n + 1:]:
        pi, pj = b.parts[i], b.parts[j]
        if pi["material"] != pj["material"] or pi["type"] not in ("block", "wedge") or pj["type"] not in ("block", "wedge"):
            if overlap(boxes[i], boxes[j]):
                bad.append((i, pi["type"], j, pj["type"]))
assert not bad, bad[:10]

total = sum(mass_of(p_) for p_ in b.parts)
b.parts[HOVER_GATE]["settings"]["value"] = round(total * 9.81 / TOTAL_THRUST, 3)


def panel_centre(indices):
    """Area and its centre (a, m back) of the level panels."""
    area = moment = 0.0
    for i in indices:
        p_ = b.parts[i]
        if abs(p_["y_axis"][1]) < 0.5:
            continue
        sx, _, sz = p_["size"]
        tri = "triangle" in p_["type"]
        ar = sx * sz / 16.0 * (0.5 if tri else 1.0)
        x = p_["pos"][0]
        if tri:
            # The centroid sits a sixth of the box along each leg from the middle, toward the right angle.
            x += -p_["x_axis"][0] * p_["size"][0] / 6.0 + p_["z_axis"][0] * p_["size"][2] / 6.0
        area += ar
        moment += ar * (XN - x) / M
    return area, moment / area


wing_area, wing_at = panel_centre(WINGS)
stab_area, stab_at = panel_centre(STAB_PANELS)
all_area, lift_at = panel_centre(WINGS + STAB_PANELS)
b.write(OUT)
names = {"seat": SEAT, "camera": CAMERA, "gyro": GYRO, "speed": SPEED, "attitude": ATT, "speed_m": SPEED_M, "attitude_m": ATT_M,
         "torso": TORSO, "head": HEAD, "alt": ALT, "seat_servo": SEAT_SERVO, "ladder": LADDER, "clock": CLOCK, "sight_jet": SIGHT_JET,
         "pitch_rcs": PITCH_T, "yaw_rcs": YAW_T, "assist": ASSIST_T, "main_L": MAIN[0], "burner_L": BURNERS[0]}
for s in SIDES:
    k = "L" if s > 0 else "R"
    for j, v in LEGS[s].items():
        names[j + "_" + k] = v
    for j, v in ARMS[s].items():
        names[j + "_" + k] = v
    names["steer_" + k] = STEERS[s]
    names["front_motor_" + k] = FRONT_MOTORS[s]
    names["rear_motor_" + k] = REAR_MOTORS[s]
    names["foot_sensor_" + k] = FEET_SENSORS[s]
    names["roll_rcs_" + k] = ROLLS[s]
names["thrusters"] = THRUSTERS
names_path = ARGS[1] if len(ARGS) > 1 else os.path.join(HERE, "kestrel.names.json")
with open(names_path, "w") as f:
    json.dump(names, f, indent=1)
print("Kestrel: %d parts (%d logic), %.0f t | centre of mass %.2f m back, %.2f m up | wings %.0f m2 at %.2f m, "
      "tailplanes %.0f m2 at %.2f m, all level panels at %.2f m | I pitch %.2e roll %.2e yaw %.2e | "
      "dry %.1f MN, burner %.1f MN, jump jets %.1f MN | RCS pitch %.1f yaw %.1f roll %.1f MN, lift %.1f MN" % (
          len(b.parts), len(b.parts) - len(shown_parts), total / 1000.0, AIR_CG[0], AIR_CG[2], wing_area, wing_at,
          stab_area, stab_at, lift_at, I_PITCH, I_ROLL, I_YAW, DRY / 1e6, BURN / 1e6, TOTAL_THRUST / 1e6,
          PITCH_RCS / 1e6, YAW_RCS / 1e6, ROLL_RCS / 1e6, ASSIST / 1e6))
