"""Writes the Rampart: a giant front-engined sports car, four lanes wide,
that stands up on its tail and turns into a combat mech. An original
design: a long hood, a cab set well back, wide hips over the rear wheels,
in cobalt blue with gunmetal armour and copper trim.

    python3 tools/make_rampart.py [out.json]   (default saves/Rampart.json)

One metre is 4 cells (0.25 m cells). Up is +Y and the ground is y 0; the
nose points along +X (east) and its left is -Z. Lengthwise, a is metres back
from the nose's tip; w is metres out to the left (+) or right (-); h is
metres up. As a car it is 32 m long and 14 m wide (four highway lanes).

How it changes:
- The car is the mech lying face down: its nose is the top of the mech's
  head, its belly the mech's front, its roof and hood the mech's back, its
  tail the mech's heels. The front wheels are on the mech's shoulders, the
  doors on its forearms, the rear wheels on its calves.
- Y (T) changes it. A gyro stabiliser in the chest (a new part) stands the
  whole car up on its tail, the seat turning on a servo so you stay upright,
  then the feet unfold under it: a mech about 33 m tall, facing the way the
  car was going. Y again folds the feet and lays it down on its wheels.
- On its feet the gyro holds the body upright, so it walks on two legs
  without falling: hip, knee and ankle servos stepping on a clock, the
  ankles keeping the feet flat.

Everything is cobalt-titanium, the game's strongest material, but the
joints (titanium), tyres (rubber) and the guns and engines (steel).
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
OUT = ARGS[0] if ARGS else os.path.join(HERE, "..", "saves", "Rampart.json")


def tune(name, default):
    """A tuning number; RAMPART_<NAME> in the environment overrides it, for
    trying others in tools/rampart_test.gd."""
    v = os.environ.get("RAMPART_" + name)
    return float(v) if v not in (None, "") else default


# The look: cobalt blue paint, gunmetal armour, copper trim, amber eyes.
COBALT = "#1d3f9e"
COBALT_DARK = "#152d70"
GUNMETAL = "#3a3f46"
DARK = "#17191c"
COPPER = "#c06a32"
STEEL_C = "#5a5f63"
GLASS = "#5d7a8a"
AMBER = "#ffb020"
TYRE = "#1b1b1d"
LAMP = "#fff4d8"
ARMOUR = "cobalt_titanium"
JOINT = "titanium"

b = Build("Rampart", pad_width=512)
M = 4.0                  # cells per metre
XN = 320.0               # the nose's tip, in cells
ZC = 256.0               # the centreline
SIDES = (1, -1)          # +1 the left side (-Z), -1 the right (+Z)
FWD, AFT = [1, 0, 0], [-1, 0, 0]
LEFT, RIGHT = [0, 0, -1], [0, 0, 1]
UP, DOWN = [0, 1, 0], [0, -1, 0]
IDENTITY = ([1, 0, 0], [0, 1, 0], [0, 0, 1])
NOSE_AXES = ([0, 0, 1], [0, 1, 0], [-1, 0, 0])     # own -Z forward (the car's nose), Y up
# The mech's own axes, as laid down in the car: its front is the car's
# belly (-Y), its top the car's nose (+X), its right the car's right (+Z).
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


def blk(bx, color=COBALT, **kw):
    return part("block", bx, IDENTITY, color, **kw)


def wedge(bx, full_a, full_b, color=COBALT, **kw):
    kw.setdefault("material", ARMOUR)
    return b.wedge(bx, full_a, full_b, color, **kw)


def servo(bx, shaft, color=STEEL_C, ptype="sweep_actuator", **settings):
    """A servo whose shaft (its own Y) points along `shaft`: the base welds
    to what its back face touches, the turning top to what its front face
    touches. The big joints are sweep actuators: the heavy servo that swings
    a fighter's wings, the only one strong enough (a plain servo tops out at
    1 MN m)."""
    x = FWD if shaft[0] == 0 else UP
    st = {"default_angle": 0.0, "positive_angle": 90.0, "negative_angle": -90.0, "speed": tune("JOINT_SPEED", 120.0),
          "easing": tune("JOINT_EASE", 1200.0), "max_torque": tune("SERVO_TORQUE", 1.0e8), "when_idle": "Hold position"}
    st.update(settings)
    return part(ptype, bx, axes_from(x, shaft), color, material=JOINT, settings=st)


# ---------------------------------------------------------------------------
# The skeleton. Every joint turns about the car's width (the mech's
# left-right), so the limbs swing in their own slices and never cross.
# Joint axes: (a, h) of each.
HIP = (14.5, 3.3)
KNEE = (21.0, 3.3)
ANKLE = (30.3, 2.1)
SHOULDER = (3.6, 3.0)
ELBOW = (11.5, 3.0)

BELLY = 1.0              # the chest's underside, as a car
LEG_IN, LEG_OUT = 0.10, 3.20     # the legs, out from the centreline
TORSO_W = 3.15
ARM_IN = 3.45

# The torso: the hood, the chest, the cab's front; the gyro, the seat.
TORSO_A = (2.6, 12.4)
# Its chest (the car's belly) holds the missile bay: a hollow in the
# middle, CHEST_A along and CHEST_W either way, CHEST_H deep.
CHEST_A = (4.9, 9.1)
CHEST_W = 1.9
CHEST_H = 4.0
TORSO = blk(box(TORSO_A[0], TORSO_A[1], -TORSO_W, TORSO_W, CHEST_H, 5.6))
blk(box(TORSO_A[0], CHEST_A[0], -TORSO_W, TORSO_W, BELLY, CHEST_H))
blk(box(CHEST_A[1], TORSO_A[1], -TORSO_W, TORSO_W, BELLY, CHEST_H))
for s in SIDES:
    blk(sbox(s, CHEST_W, TORSO_W, CHEST_A[0], CHEST_A[1], BELLY, CHEST_H))
# The head, in the nose: the top of its helmet is the car's grille, its
# face looks down at the road.
HEAD = blk(box(0.4, TORSO_A[0], -1.7, 1.7, BELLY, 4.4), GUNMETAL)
blk(box(0.0, 0.4, -1.3, 1.3, 1.4, 4.0), DARK)                                       # the grille
wedge(box(0.4, TORSO_A[0], -1.7, 1.7, 4.4, 5.0), DOWN, AFT)                         # the hood's nose
for s in SIDES:
    blk(sbox(s, 1.7, TORSO_W, 0.6, TORSO_A[0], BELLY, 4.4), COBALT_DARK)              # the bumper's corners
    wedge(sbox(s, 1.7, TORSO_W, 0.6, TORSO_A[0], 4.4, 5.0), DOWN, AFT)
    part("light_panel", sbox(s, 1.85, 3.0, 0.45, 0.6, 3.3, 4.0), axes_from(UP, FWD), LAMP, material="plastic",
         settings={"color": LAMP, "brightness": 1.5})                               # headlights
    part("light_panel", sbox(s, 0.35, 1.25, 1.0, 1.6, 0.85, BELLY), axes_from(FWD, DOWN), AMBER,
         material="plastic", settings={"color": AMBER, "brightness": 2.0})          # the eyes, under the nose
# The hood: a power bulge down the middle, copper vents.
blk(box(TORSO_A[0], 9.0, -TORSO_W, TORSO_W, 5.6, 5.9))
for s in SIDES:
    blk(sbox(s, 1.05, 1.25, 4.3, 7.5, 5.9, 6.0), COPPER)

# Pelvis: a keel under the cab, between the legs, that the hips turn on.
PELVIS = blk(box(TORSO_A[1], 15.6, -0.35, 0.35, 1.7, 4.9), GUNMETAL)

# The gyro: a drum on the hood, behind the bulge, like a blower.
GYRO = part("gyro", box(5.5, 7.5, -1.0, 1.0, 5.9, 7.9), MECH_AXES, GUNMETAL, material="steel",
            settings={"max_torque": tune("GYRO_TORQUE", 1.5e8), "stiffness": tune("GYRO_K", 1.0e7),
                      "damping": tune("GYRO_C", 8.0e6)})

# The seat, on a servo across the car: as the car stands up, it turns the
# seat back so you sit upright facing the way the mech faces.
blk(box(10.1, 12.0, 0.75, 1.5, 5.6, 6.7), GUNMETAL)                                  # the pedestal
SEAT_SERVO = servo(box(10.4, 11.4, 0.5, 0.75, 5.95, 6.95), RIGHT, ptype="servo", speed=40.0, easing=200.0,
                   max_torque=1.0e6)
SEAT = part("seat", box(10.53, 11.28, -0.25, 0.5, 6.08, 6.83), axes_from(RIGHT, UP), DARK, material=ARMOUR,
            settings={"g_proof": True})
# The cab: an armoured tub with armoured glass (cobalt-titanium, tinted),
# every outside face of it about 3 m from the seat or more, so a cannon
# round bursting on it doesn't reach you.
wedge(box(8.0, 9.0, -2.6, 2.6, 5.9, 9.4), DOWN, AFT, GLASS, material=ARMOUR)        # the windscreen
blk(box(12.0, 12.4, -2.6, 2.6, 5.6, 9.4), GUNMETAL)                                 # the back of the cab
blk(box(9.0, 12.4, -TORSO_W, TORSO_W, 9.4, 9.6), COBALT)                            # the roof
# The way in: a doorway in the cab's right side, ahead of the seat, onto
# the right front fender; a ladder up the front of that fender. Walk in,
# stand beside the seat and sit. The doorway is ahead of the seat, so a
# round straight through it passes in front of you.
DOOR_A = (9.0, 10.0)
DOOR_TOP = 7.8
for s in SIDES:
    if s > 0:
        blk(sbox(s, 2.6, 3.1, 8.0, 12.4, 5.6, 9.4), COBALT)                         # the tub's sides
        part("block", sbox(s, 3.1, TORSO_W, 9.0, 11.0, 6.6, 9.4), IDENTITY, GLASS, material=ARMOUR)   # side glass
        blk(sbox(s, 3.1, TORSO_W, 9.0, 11.0, 5.6, 6.6), COBALT)
    else:
        blk(sbox(s, 2.6, 3.1, 8.0, DOOR_A[0], 5.6, 9.4), COBALT)                    # the tub's side, round the door
        blk(sbox(s, 2.6, 3.1, DOOR_A[0], DOOR_A[1], DOOR_TOP, 9.4), COBALT)
        blk(sbox(s, 2.6, 3.1, DOOR_A[1], 12.4, 5.6, 9.4), COBALT)
        part("block", sbox(s, 3.1, TORSO_W, DOOR_A[0], DOOR_A[1], DOOR_TOP, 9.4), IDENTITY, GLASS, material=ARMOUR)
        part("block", sbox(s, 3.1, TORSO_W, DOOR_A[1], 11.0, 6.6, 9.4), IDENTITY, GLASS, material=ARMOUR)
        blk(sbox(s, 3.1, TORSO_W, DOOR_A[1], 11.0, 5.6, 6.6), COBALT)
        # The doorstep: level with the fender, out to just short of it, so
        # you step across and not down into the gap between them.
        blk(sbox(s, 2.6, ARM_IN - 0.02, DOOR_A[0], DOOR_A[1], 5.6, 5.9), COBALT)
        wedge(sbox(s, 1.6, 2.6, DOOR_A[0], DOOR_A[1], 5.6, 5.9), DOWN, side(s))       # a ramp up to it, inside
    blk(sbox(s, 3.1, TORSO_W, 8.0, 9.0, 5.6, 9.4), COBALT)
    blk(sbox(s, 3.1, TORSO_W, 11.0, 12.4, 5.6, 9.4), COBALT)
    blk(sbox(s, 2.6, TORSO_W, 8.0, 9.0, 9.4, 9.6), COBALT)                          # the roof's front corners

# ---------------------------------------------------------------------------
# Legs. A thigh on a hip servo either side of the keel, a shin on a knee
# servo inside the knee, a foot on an ankle servo, folded flat under the
# shin as a car.
LEGS = {}
for s in SIDES:
    hip = servo(sbox(s, 0.35, 0.60, HIP[0] - 0.6, HIP[0] + 0.6, HIP[1] - 0.6, HIP[1] + 0.6), side(s))
    thigh = blk(sbox(s, 0.60, LEG_OUT, 13.6, 21.4, 1.7, 5.6))
    # The roof's back half and the fastback ride on the thighs.
    blk(sbox(s, 0.60, 2.6, 13.6, 16.6, 5.6, 8.4), COBALT)
    wedge(sbox(s, 0.60, 2.6, 16.6, 21.4, 5.6, 8.4), DOWN, FWD, GLASS, material="acrylic")
    wedge(sbox(s, 2.6, LEG_OUT, 13.6, 21.4, 5.6, 7.6), DOWN, side(s))
    knee = servo(sbox(s, 0.35, 0.60, KNEE[0] - 0.6, KNEE[0] + 0.6, KNEE[1] - 0.6, KNEE[1] + 0.6), side(-s))
    blk(sbox(s, LEG_IN, 0.35, 20.4, 23.0, 1.9, 4.7), GUNMETAL)                     # the knee's flange
    shin = blk(sbox(s, LEG_IN, LEG_OUT, 22.75, 29.6, 1.7, 5.6))
    blk(sbox(s, 0.60, LEG_OUT, 29.6, 30.5, 1.7, 5.6))                              # its foot end, beside the ankle
    # The haunch over the rear wheel: the car's wide hips.
    # (it stops short of the heel, so a calf swung back clears the ground)
    blk(sbox(s, LEG_OUT, 4.45, 23.0, 30.5, 1.7, 6.0), COBALT)
    blk(sbox(s, 4.45, 7.0, 22.5, 28.5, 5.1, 6.0), COBALT)                          # the fender
    blk(sbox(s, 4.45, 7.0, 28.5, 30.5, 1.7, 6.0), COBALT)                          # behind the wheel
    blk(sbox(s, LEG_IN, LEG_OUT, 23.0, 30.5, 5.6, 6.0), COBALT)                    # the rear deck
    part("light_panel", sbox(s, 4.5, 6.6, 30.5, 30.65, 4.6, 5.4), axes_from(UP, AFT), "#ff2010", material="plastic",
         settings={"color": "#ff2010", "brightness": 1.5})                         # tail lights
    # The ankle is softer than the rest: strong enough to hold the foot flat,
    # not so strong that it levers the whole mech up off its toes.
    ankle = servo(sbox(s, 0.35, 0.60, ANKLE[0] - 0.55, ANKLE[0] + 0.55, ANKLE[1] - 0.5, ANKLE[1] + 0.5), side(-s),
                  max_torque=tune("ANKLE_TORQUE", 8.0e6))
    blk(sbox(s, LEG_IN, 0.35, 29.75, 31.6, 0.9, 2.7), GUNMETAL)                    # the foot's flange
    foot = blk(sbox(s, LEG_IN, 3.6, 24.0, 31.6, 0.9, 1.5), GUNMETAL)               # the sole, folded
    blk(sbox(s, LEG_IN, 3.0, 31.0, 32.0, 0.9, 2.6), GUNMETAL)                      # the heel
    LEGS[s] = {"hip": hip, "knee": knee, "ankle": ankle, "thigh": thigh, "shin": shin, "foot": foot}

# ---------------------------------------------------------------------------
# Running gear. Each tyre on a hub motor, set as a throttle.
RD, RW = 5.0, 1.9        # rear tyres: diameter, width
FD, FW = 4.8, 1.9
AR, AF = 25.5, 7.0       # the axles, back from the nose
TOP_SPEED = 90.0         # m/s at the motors' top speed
WHEEL_TORQUE = tune("WHEEL_TORQUE", 1.0e6)      # a motor's most


def rpm_for(diameter):
    return round(TOP_SPEED / (diameter / 2.0) * 60.0 / 6.2832)


def motor(s, w0, w1, a, h, diameter):
    return part("motor", sbox(s, w0, w1, a - 0.4, a + 0.4, h - 0.4, h + 0.4), axes_from(UP, side(s)), STEEL_C,
                material="steel",
                settings={"max_torque": WHEEL_TORQUE, "max_speed": rpm_for(diameter), "acceleration": 100000.0,
                          "when_idle": "Spin freely", "speed_input": "Torque (a throttle)"})


def tyre(s, w0, w1, a, diameter):
    return part("wheel", sbox(s, w0, w1, a - diameter / 2, a + diameter / 2, 0.0, diameter),
                axes_from(side(s), UP), TYRE, material="rubber", settings={"free_spinning": False})


REAR_MOTORS, FRONT_MOTORS, STEERS = {}, {}, {}
for s in SIDES:
    tyre(s, 5.05, 5.05 + RW, AR, RD)
    REAR_MOTORS[s] = motor(s, 4.45, 5.05, AR, RD / 2, RD)

# ---------------------------------------------------------------------------
# Arms. An upper arm on a shoulder servo at the chest's side, carrying the
# front wheel and its fender; a forearm on an elbow servo, the car's door
# and sill, ending in a fist.
STEER_MAX = tune("STEER_MAX", 22.0)
ARMS = {}
for s in SIDES:
    shoulder = servo(sbox(s, TORSO_W, ARM_IN, SHOULDER[0] - 0.6, SHOULDER[0] + 0.6, SHOULDER[1] - 0.6,
                          SHOULDER[1] + 0.6), side(s))
    upper = blk(sbox(s, ARM_IN, 3.9, 2.6, 11.6, 1.6, 5.0), COBALT_DARK)              # the arm's beam
    blk(sbox(s, ARM_IN, 7.0, 4.0, 10.0, 5.0, 5.9), COBALT)                          # the fender (the shoulder)
    blk(sbox(s, ARM_IN, 7.0, 2.6, 4.0, 1.6, 5.9), COBALT)                           # ahead of the wheel
    if s < 0:
        # The ladder up to the fender, on the front of it.
        LADDER = part("ladder", sbox(s, 5.4, 6.6, 2.35, 2.6, 0.8, 6.0), axes_from(side(s), UP), GUNMETAL,
                      material="steel")
    wedge(sbox(s, ARM_IN, 7.0, 2.6, 4.0, 5.9, 6.3), DOWN, AFT)
    blk(sbox(s, 3.85, 4.75, AF - 0.6, AF + 0.6, 4.05, 5.0), GUNMETAL)               # the steering's bracket
    # The steering: a servo hanging from the bracket, the upright under it,
    # the hub motor on the upright, the tyre on the motor.
    STEERS[s] = servo(sbox(s, 4.2, 4.7, AF - 0.4, AF + 0.4, 3.55, 4.05), DOWN, speed=60.0, easing=600.0,
                      positive_angle=STEER_MAX, negative_angle=-STEER_MAX, max_torque=2.0e7,
                      when_idle="Return to default angle")
    blk(sbox(s, 4.25, 4.40, AF - 0.7, AF + 0.7, 1.4, 3.55), STEEL_C, material="steel")    # the upright
    FRONT_MOTORS[s] = motor(s, 4.40, 5.0, AF, FD / 2, FD)
    tyre(s, 5.0, 5.0 + FW, AF, FD)
    elbow = servo(sbox(s, 3.9, 4.15, ELBOW[0] - 0.6, ELBOW[0] + 0.6, ELBOW[1] - 0.6, ELBOW[1] + 0.6), side(s))
    blk(sbox(s, 4.15, 4.4, 10.9, 12.6, 1.9, 4.1), GUNMETAL)                         # the elbow's flange
    fore = blk(sbox(s, ARM_IN, 6.6, 12.4, 19.45, 1.6, 4.8), COBALT)                 # the door
    blk(sbox(s, 5.6, 6.6, 12.4, 20.6, 1.2, 1.6), DARK)                               # the sill
    blk(sbox(s, 6.6, 6.7, 13.0, 20.0, 2.4, 2.7), COPPER)                             # the copper line
    # The fist: a frame round the four missile tubes that fire out of it.
    fist = blk(sbox(s, 3.6, 6.4, 19.45, 22.6, 1.8, 2.35), GUNMETAL)
    blk(sbox(s, 3.6, 6.4, 19.45, 22.6, 3.70, 4.6), GUNMETAL)
    blk(sbox(s, 3.6, 4.25, 19.45, 22.6, 2.35, 3.70), GUNMETAL)
    blk(sbox(s, 5.60, 6.4, 19.45, 22.6, 2.35, 3.70), GUNMETAL)
    ARMS[s] = {"shoulder": shoulder, "elbow": elbow, "upper": upper, "fore": fore, "fist": fist}

# Thrusters: four on the hood behind the gyro, four on the rear deck. As a
# car they push it along (a boost); standing, they push it up (the jump
# jets, under its shoulders and at its calves).
THRUST_EACH = tune("THRUST", 1.2e6)
THRUSTERS = []
JET_AXES = axes_from(RIGHT, UP)          # own -Z to the nose, the flame out the back
for (w0, a0, h0) in ((1.3, 6.6, 5.9), (2.3, 6.6, 5.9)):
    for s in SIDES:
        THRUSTERS.append(part("thruster", sbox(s, w0, w0 + 0.8, a0, a0 + 1.2, h0, h0 + 0.8), JET_AXES, DARK,
                              material="steel", settings={"thrust": THRUST_EACH, "ideal": True}))
for (w0, a0, h0) in ((0.8, 28.6, 6.0), (2.0, 28.6, 6.0)):
    for s in SIDES:
        THRUSTERS.append(part("thruster", sbox(s, w0, w0 + 1.0, a0, a0 + 1.4, h0, h0 + 1.0), JET_AXES, DARK,
                              material="steel", settings={"thrust": THRUST_EACH, "ideal": True}))

ATT = part("attitude_sensor", box(4.7, 5.0, -0.15, 0.15, 5.9, 6.2), NOSE_AXES, DARK, material=ARMOUR)
SPEED = part("speed_sensor", box(4.3, 4.6, -0.15, 0.15, 5.9, 6.2), NOSE_AXES, DARK, material=ARMOUR)
# And a pair turned the mech's way, for when it stands.
ATT_M = part("attitude_sensor", box(4.7, 5.0, 0.45, 0.75, 5.9, 6.2), MECH_AXES, DARK, material=ARMOUR)
SPEED_M = part("speed_sensor", box(4.3, 4.6, 0.45, 0.75, 5.9, 6.2), MECH_AXES, DARK, material=ARMOUR)
# ---------------------------------------------------------------------------
# Weapons. Every missile is built like the Wolf's: a cone, a warhead, a
# seeker, an impact detector and a fuse gate, on a solid rocket, hung on a
# reload gate that makes a fresh one as soon as the last has cleared it.
MISSILE_DOWN = axes_from(RIGHT, FWD)          # own -Z down: out of the chest (the mech's front)
FIST_AXES = axes_from(LEFT, UP)               # own -Z aft: out of the fists
GATE_FWD = ([0, 0, 1], [1, 0, 0], [0, 1, 0])  # a reload gate's payload side toward the nose
GATE_AFT = ([0, 0, -1], [-1, 0, 0], [0, 1, 0])
GATE_DOWN = axes_from(FWD, DOWN)
MAT_M = "aluminum"
MISSILES = {"aa": [], "chest": [], "fist": []}   # (gate, rocket, fuse, warhead, side)
MISSILE_PARTS = {}


def missile(kind, s, along, start, w0, w1, h0, h1, lengths, axes, gate_axes, seek, blast):
    """A missile whose nose is at `start` along `along` ("a" aft, "-a" forward
    toward the nose, or "-h" down), across w0-w1 and h0-h1 (or, for "-h",
    a0-a1 as h0-h1). lengths: cone, warhead, seeker, detector, fuse, rocket,
    gate, each in metres."""
    first = len(b.parts)
    pieces = []
    t = start
    for i, length in enumerate(lengths):
        if along == "a":
            seg = sbox(s, w0, w1, t, t + length, h0, h1)
        elif along == "-a":
            seg = sbox(s, w0, w1, t - length, t, h0, h1)
        else:   # down: the nose at h `start`, the tail above it; h0-h1 are a0-a1
            seg = sbox(s, w0, w1, h0, h1, t, t + length)
        pieces.append(seg)
        t = t + length if along != "-a" else t - length
    cone_dir = {"a": AFT, "-a": FWD, "-h": DOWN}[along]
    b.along("cone", pieces[0], cone_dir, DARK, material=MAT_M)
    # The warhead is cobalt-titanium: a blast close by mustn't set off the
    # missiles still on their racks.
    warhead = part("explosive_block", pieces[1], IDENTITY, "#d02818", material=ARMOUR, settings={"blast_radius": blast})
    seeker = part("seeker", pieces[2], axes, DARK, material=MAT_M, settings=dict(seek))
    det = part("impact_detector", pieces[3], IDENTITY, GUNMETAL, material=MAT_M,
               settings={"threshold": 150.0, "pulse": 0.2})
    fuse = part("boolean_gate", pieces[4], IDENTITY, GUNMETAL, material=MAT_M,
                settings={"operation": "OR", "seconds": 1.0, "visible_after_spawn": True},
                links={"a": {"part": det, "output": "triggered"}, "b": {"part": seeker, "output": "near"}})
    rocket = part("solid_rocket", pieces[5], axes, STEEL_C, material=MAT_M,
                  settings={"thrust": 0.0, "burn_time": 4.0, "ideal": False})
    MISSILE_PARTS.setdefault(kind, list(range(first, len(b.parts))))
    gate_ = part("reload_gate", pieces[6], gate_axes, COPPER, material="steel",
                 settings={"reload_time": 0.0, "reloads": 0.0, "safe_time": 0.6, "push_speed": 25.0})
    MISSILES[kind].append((gate_, rocket, fuse, warhead, s))


# The anti-air barrages: two packs on its back, over the shoulders (on the
# hood), twelve each. As a car they fire forward over the nose; standing,
# straight up, and turn onto aircraft out to 20 km.
AA_SEEK = {"looks_for": "Air targets", "range": 20000.0, "cone": 60.0, "all_round": 15000.0,
           "steer": "When let go", "turn_g": 40.0, "delay": 1.2, "fuse": 8.0, "spread": True,
           "guide": "Its own nose"}
AA_A = (2.7, 6.5)
AA_COLS = [1.60, 1.97, 2.34, 2.71]
AA_ROWS = [6.02, 6.39, 6.76]
AA_LEN = (0.4, 0.55, 0.2, 0.2, 0.15, 1.65, 0.3)
AA_GATE_END = AA_A[0] + 0.05 + sum(AA_LEN)
for s in SIDES:
    # The gates' backs sit on the back plate (welded to it, so they hold).
    blk(sbox(s, 1.50, TORSO_W, AA_A[0], AA_A[1], 5.9, 6.0), GUNMETAL)               # its floor
    blk(sbox(s, 1.55, 3.10, AA_GATE_END, AA_A[1], 6.0, 7.2), GUNMETAL)              # the back plate
    blk(sbox(s, 1.50, TORSO_W, AA_A[0], AA_A[1], 7.2, 7.35), COBALT)               # the lid
    for s_wall in (1.50, 3.10):
        blk(sbox(s, s_wall, s_wall + 0.05, AA_A[0], AA_A[1], 6.0, 7.2), COBALT)    # the cheeks
    for w0 in AA_COLS:
        for h0 in AA_ROWS:
            missile("aa", s, "a", AA_A[0] + 0.05, w0, w0 + 0.35, h0, h0 + 0.35,
                    AA_LEN, NOSE_AXES, GATE_FWD, AA_SEEK, 12.0)

# The chest barrage: twenty-four tubes in the bay, firing straight ahead
# of the mech (as a car, at the road, so they're held then).
# They look for their own targets, but only ahead (45 degrees each way), and
# start to steer only once well clear of it (every kind waits like this), so
# none turns back into the Rampart itself.
CHEST_SEEK = {"looks_for": "Ground targets", "range": 4000.0, "cone": 45.0, "all_round": 0.0,
              "steer": "When let go", "turn_g": 30.0, "delay": 1.0, "fuse": 8.0, "spread": True,
              "guide": "Its own nose"}
CHEST_COLS = [-1.575, -1.025, -0.475, 0.075, 0.625, 1.175]
CHEST_ROWS = [5.3, 6.3, 7.3, 8.3]
for a0 in CHEST_ROWS:
    for w0 in CHEST_COLS:
        missile("chest", 1, "-h", BELLY + 0.05, w0, w0 + 0.4, a0, a0 + 0.4,
                (0.35, 0.5, 0.2, 0.2, 0.15, 1.25, 0.3), MISSILE_DOWN, GATE_DOWN, CHEST_SEEK, 12.0)

# The fist blasts: four heavy missiles in each fist, out of its knuckles.
FIST_SEEK = {"looks_for": "Air, then ground", "range": 8000.0, "cone": 25.0, "all_round": 0.0,
             "steer": "When let go", "turn_g": 25.0, "delay": 0.6, "fuse": 10.0, "spread": True,
             "guide": "Your aim (the crosshair)"}
FIST_A = (19.45, 22.6)
for s in SIDES:
    for w0 in (4.30, 5.00):
        for h0 in (2.40, 3.10):
            missile("fist", s, "-a", 22.55, w0, w0 + 0.55, h0, h0 + 0.55,
                    (0.45, 0.8, 0.25, 0.2, 0.15, 0.95, 0.3), FIST_AXES, GATE_AFT, FIST_SEEK, 12.0)

# Guns. Hit-scan guns fire at your aim wherever it is within their cone.
GUNS = {"hood": [], "arm": [], "cannon": [], "knee": []}
MG = {"fire_rate": 30.0, "range": 3000.0, "unlimited_ammo": True, "cone": 180.0, "trigger": "Fire input only",
      "round_blast": 0.8}
HEAVY = {"fire_rate": 3.0, "range": 5000.0, "unlimited_ammo": True, "cone": 120.0, "trigger": "Fire input only",
         "round_blast": 9.0}
# On the hood: four guns over the nose (standing, they point at the sky).
for s in SIDES:
    for w0 in (0.25, 0.65):
        GUNS["hood"].append(part("hitscan_gun", sbox(s, w0, w0 + 0.3, 2.7, 4.2, 5.9, 6.2), NOSE_AXES, DARK,
                                 material="steel", settings=dict(MG)))
# Along each forearm: two guns on its outside and a heavy cannon on top.
GUN_AFT = axes_from(LEFT, UP)       # own -Z aft
for s in SIDES:
    for h0 in (3.40, 3.85):
        GUNS["arm"].append(part("hitscan_gun", sbox(s, 6.6, 6.95, 14.0, 18.5, h0, h0 + 0.35), GUN_AFT, DARK,
                                material="steel", settings=dict(MG, cone=140.0)))
    GUNS["cannon"].append(part("hitscan_gun", sbox(s, 4.6, 5.4, 13.5, 20.4, 4.8, 5.45), GUN_AFT, GUNMETAL,
                               material="steel", settings=dict(HEAVY)))
# Under each knee: two guns pointing the mech's way (as a car, at the road).
for s in SIDES:
    for w0 in (1.0, 2.0):
        GUNS["knee"].append(part("hitscan_gun", sbox(s, w0, w0 + 0.35, 22.8, 23.15, 0.7, 1.7), MISSILE_DOWN, DARK,
                                 material="steel", settings=dict(MG, cone=120.0)))
# A sight in the chin, for the lock on the screen.
SIGHT = part("seeker", box(1.7, 1.95, -0.12, 0.12, 0.75, BELLY), MISSILE_DOWN, DARK, material=ARMOUR,
             settings={"looks_for": "Air, then ground", "range": 8000.0, "cone": 8.0, "all_round": 0.0,
                       "steer": "Never", "turn_g": 0.0, "delay": 0.0, "fuse": 0.0, "spread": False,
                       "guide": "Your aim (the crosshair)"})

# Smoke shells: four on the packs' lids, four on the rear deck, letting go
# off its back (as a car, straight up).
SMOKE = []
SMOKE_AXES = axes_from(FWD, DOWN)   # face -Y up
for s in SIDES:
    for a0 in (3.2, 5.0):
        SMOKE.append(part("countermeasures", sbox(s, 2.0, 2.6, a0, a0 + 0.6, 7.35, 7.95), SMOKE_AXES, DARK,
                          material="steel", settings={"kind": "Smoke", "salvo": 6.0, "gap": 0.15, "load": 120.0}))
    for w0 in (1.0, 2.2):
        SMOKE.append(part("countermeasures", sbox(s, w0, w0 + 0.6, 26.4, 27.0, 6.0, 6.6), SMOKE_AXES, DARK,
                          material="steel", settings={"kind": "Smoke", "salvo": 6.0, "gap": 0.15, "load": 120.0}))

# A distance sensor in the chest looking down past the legs (as a car,
# along it): how high the mech is off the ground, for the landings.
FEET_SENSORS = {}
for s in SIDES:
    # Flush with the sole, beside it: looking down, standing (as a car,
    # folded, it looks at the road).
    FEET_SENSORS[s] = part("distance_sensor", sbox(s, 3.6, 3.9, 30.3, 30.6, 0.9, 1.2), axes_from(RIGHT, FWD), DARK,
                           material=ARMOUR, settings={"range": 200.0})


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


# ---------------------------------------------------------------------------
# Logic: weightless and hidden once spawned, in rows on the pad's floor
# (well clear of the car, which sits in the pad's middle).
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


def pad(control, deadzone=0.12, mode="Hold", curve=1.0):
    return logic("gamepad_input", {"control": control, "mode": mode, "curve": curve, "deadzone": deadzone,
                                   "scale": 1.0, "output": "One control"})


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
    """3x^2 - 2x^3: eases in and out."""
    x2 = mulv(x, x)
    return sub(mul(x2, 3.0), mul(mulv(x2, x), 2.0))


def either(a, b_):
    return R(bgate("OR", a, b_))


def both(a, b_):
    return R(bgate("AND", a, b_))


def is_over(src, k):
    return T(gate("Compare", src, value=k))


def limited(target, rate, lo, hi, k=4.0):
    """`target` followed at no more than `rate` a second (closing in at k
    times the gap, nearer it)."""
    p_ = pid(None, const(0.0), 0.0, 1.0, 0.0, lo, hi)
    step = clamp(mul(sub(target, O(p_)), k), -rate, rate)
    b.link(p_, "setpoint", *step)
    return O(p_)


def smooth(target, rate, lo, hi):
    """`target` followed with a lag of 1/rate seconds."""
    p_ = pid(target, None, 0.0, rate, 0.0, lo, hi)
    b.link(p_, "measurement", p_, "output")
    return O(p_)


# ---------------------------------------------------------------------------
# The controls.
stick_y = clamp(add(V(pad("Left stick Y (up +)")), V(key("W", "S"))), -1.0, 1.0)
stick_x = clamp(add(V(pad("Left stick X (right +)")), V(key("D", "A"))), -1.0, 1.0)
rt = V(pad("RT / R2 trigger", deadzone=0.04))
lt = V(pad("LT / L2 trigger", deadzone=0.04))
rush = either(P(pad("RB / R1")), P(key("Shift")))          # the boost as a car, the run on foot
jump_held = either(P(pad("LB / L1")), P(key("C")))
# Y (T) changes it: either one toggles.
mech_asked = R(bgate("XOR", P(pad("Y / Triangle", mode="Toggle")), P(key("T", mode="Toggle"))))
FV = (SPEED, "forward")

# The change: a clock from 0 (a car) to 1 (standing), run at CHANGE_TIME.
CHANGE_TIME = tune("CHANGE_TIME", 14.0)
change = limited(select(mech_asked, const(1.0), const(0.0)), 1.0 / CHANGE_TIME, 0.0, 1.0, k=1000.0)
standing_up = smoothstep(ramp(change, 0.04, 0.68))     # 0 lying as a car, 1 upright
feet_down = smoothstep(ramp(change, 0.70, 0.90))       # the feet unfold
crouch_in = ramp(change, 0.90, 1.0)                    # and it settles into its stance
not_car = is_over(change, 0.005)
on_feet = is_over(change, 0.995)

# The gyro: off as a car; changing, it stands the car up from -90 (lying
# on its face) to upright; on its feet it holds the body upright, leaning
# into its stride, and turns it.
lean = const(0.0)
b.link(GYRO, "on", *not_car)

# Servo signs. Every limb joint turns about the car's width. A servo's angle
# is a turn about its own shaft, right-handed; "rot" below is a turn about
# +Z (the car's right), which tips a limb hanging aft toward the belly
# (the mech's front). Hips' shafts point out, knees' and ankles' in.
HAND = tune("HAND", 1.0)


def hip_angle(s, flex):        # flex: the thigh forward, degrees
    return mul(flex, -s * HAND)


def knee_angle(s, bend):       # bend: the shin back, degrees
    return mul(bend, -s * HAND)


def ankle_angle(s, rot):       # rot: the foot's turn about +Z from folded
    return mul(rot, s * HAND)


# ---------------------------------------------------------------------------
# Walking. A clock runs a stride while you ask it to move; the legs take
# turns half a stride apart. Each foot is down for DUTY of its stride,
# sweeping back at a steady rate, then lifts and swings forward on a cubic
# that lands it moving back at that rate. The gyro keeps the body upright
# over whichever foot is down, so it needs no sway.
L_THIGH = KNEE[0] - HIP[0]
L_SHIN = ANKLE[0] - KNEE[0]
CROUCH = tune("CROUCH", 16.0)        # knee bend standing
F_WALK = tune("F_WALK", 0.45)        # strides a second, walking
F_RUN = tune("F_RUN", 0.85)          # and at a run
DUTY = tune("DUTY", 0.6)             # the share of a stride each foot is down
A_WALK = tune("A_WALK", 12.0)        # degrees of hip swing each way, full stick
A_RUN = tune("A_RUN", 26.0)          # and running
A_RATE = tune("A_RATE", 10.0)        # deg/s: how fast the stride may lengthen
LIFT = tune("LIFT", 25.0)            # extra knee bend at the top of a swing
RAMP_T = tune("RAMP", 2.0)           # 1/s: how fast the stepping eases in and out
YAW_MAX = tune("YAW_MAX", 22.0)      # deg/s it turns at full stick
LEVEL = tune("LEVEL", 0.0)
HIP_SHARE = L_SHIN / (L_THIGH + L_SHIN)   # of the knee's bend, the hip takes this much (foot under the hip)

# The legs stand still while it jumps or runs on its jets.
on_legs = both(on_feet, R(bgate("NOR", rush, jump_held)))
fwd_on_feet = select(on_legs, stick_y, const(0.0))
a_top = select(rush, const(A_RUN), const(A_WALK))
amp = limited(mulv(fwd_on_feet, a_top), A_RATE, -A_RUN, A_RUN)
turn_on_feet = select(on_feet, stick_x, const(0.0))     # turning goes on in the air too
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
# On its jets the knees tuck up further: a runner's crouch.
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
    bend = add(add(crouch, mulv(bump, lift_on)), level)        # the knee's bend
    flex = add(swing_fwd, mul(bend, HIP_SHARE))                 # the hip: the stride, and its share of the bend
    unfold = mul(feet_down, -90.0)
    foot = add(unfold, sub(bend, flex))                          # keeps the foot flat: -90 - flex + bend
    b.link(leg["hip"], "angle", *hip_angle(s, flex))
    b.link(leg["knee"], "angle", *knee_angle(s, bend))
    b.link(leg["ankle"], "angle", *ankle_angle(s, foot))
    LEG_ANGLES[s] = (flex, bend, foot)

# The gyro: from lying (-90) to upright as it changes; on its feet, upright,
# leaning a little into its stride; the stick turns it.
pitch_hold = addk(mul(standing_up, 90.0), -90.0)
b.link(GYRO, "yaw_rate", *mul(turn_on_feet, YAW_MAX))

# The seat turns back as the car stands up.
b.link(SEAT_SERVO, "angle", *mul(standing_up, -90.0 * HAND))

# ---------------------------------------------------------------------------
# Driving, as a car: the throttle shared out as torque, steady power as it
# speeds up; the motors hold their wheels for the brakes; backing up on LT
# held at a stop. Changing or standing, the wheels are held.
POWER = tune("POWER", 30.0e6)        # W
full_force = 2 * WHEEL_TORQUE / (RD / 2.0) + 2 * WHEEL_TORQUE / (FD / 2.0)
gas = clamp(add(rt, R(gate("Max", stick_y, value=0.0))), 0.0, 1.0)
brake_in = clamp(add(lt, R(gate("Max", mul(stick_y, -1.0), value=0.0))), 0.0, 1.0)
v_floor = R(gate("Max", FV, value=1.0))
share = R(gate("Min", R(gate("Divide", const(POWER / full_force), v_floor)), value=1.0))
rolling_fwd = is_over(FV, 1.0)
# Backing up: LT held for half a second at a stop.
held_at_stop = both(is_over(brake_in, 0.15), R(bgate("NOT", is_over(R(gate("Absolute value", FV)), 0.5))))
waited = smooth(select(held_at_stop, const(1.0), const(0.0)), 2.0, 0.0, 1.0)
backing = both(is_over(brake_in, 0.15), either(is_over(waited, 0.63), is_over(mul(FV, -1.0), 0.5)))
drive = sub(mulv(gas, share), select(backing, mul(brake_in, 0.4), const(0.0)))
drive = select(not_car, const(0.0), drive)
braking = select(not_car, const(1.0), select(backing, const(0.0), brake_in))
for motors in (FRONT_MOTORS, REAR_MOTORS):
    for s in SIDES:
        b.link(motors[s], "speed", *mul(drive, 1.0 if s > 0 else -1.0))
        b.link(motors[s], "brake", *braking)
# Steering: full lock up to 15 m/s, less as it speeds up (wheelbase x 6
# m/s^2 / speed^2).
WHEELBASE = AR - AF
lock = R(gate("Min", R(gate("Divide", const(math.degrees(WHEELBASE * 6.0)),
                            R(gate("Max", mulv(FV, FV), value=1.0)))), value=STEER_MAX))
steer = select(not_car, const(0.0), mulv(stick_x, lock))
for s in SIDES:
    b.link(STEERS[s], "angle", *steer)
# The jets. As a car, RB (Shift) lights them all: a boost. Standing:
# - LB (C) held: a jump, straight up, or with the stick forward the gyro
#   leans it into a long jump.
# - RB (Shift) held: the rocket run. The jets lift it a few metres off the
#   ground, just short of its weight, and the stick leans it into its run:
#   it skims along on them, the legs tucked, up to RUN_TOP.
# - Coming down from either, they fire by themselves to soften the landing.
v_up = (SPEED_M, "upward")
v_fwd_m = (SPEED_M, "forward")
ground_gap = R(gate("Min", (FEET_SENSORS[1], "distance"), (FEET_SENSORS[-1], "distance")))
jumping = both(on_feet, jump_held)
running_on_jets = both(both(on_feet, rush), R(bgate("NOT", jump_held)))
# Let go of RB at speed and it stays up on its jets, leaning back to brake,
# until it is down to a walking pace; then it sets down.
def for_after(src, seconds):
    """On while `src` is on, and for `seconds` after it goes off."""
    return either(src, R(bgate("Timer", R(bgate("NOT", src)), seconds=seconds)))


ran_lately = for_after(running_on_jets, 20.0)
braking_run = both(both(both(on_feet, ran_lately), R(bgate("NOR", rush, jump_held))),
                   is_over(R(gate("Absolute value", (SPEED_M, "forward"))), 2.0))
dashing = either(running_on_jets, braking_run)
# Up in the air after a jump or a run: both feet over 3 m up, within 15 s.
after_jump = for_after(either(jumping, dashing), 15.0)
airborne = both(both(on_feet, after_jump), is_over(ground_gap, tune("AIR_GAP", 0.8)))
# Coming down, the jets hold it to a falling speed that shrinks with the gap
# left (LAND_V0 + LAND_SLOPE a metre), which their thrust over its weight
# can always keep to: it settles onto its feet at a walking pace.
landing_burn = both(both(airborne, R(bgate("NOT", jumping))), R(bgate("NOT", dashing)))
v_want = mul(addk(mul(ground_gap, tune("LAND_SLOPE", 0.3)), tune("LAND_V0", 1.5)), -1.0)
jets_on = either(either(both(R(bgate("NOT", not_car)), rush), jumping), either(landing_burn, dashing))
# The run's height: hold the feet RUN_HEIGHT up, the jets' share of its
# weight (at the lean) and a correction.
TOTAL_THRUST = THRUST_EACH * len(THRUSTERS)
WEIGHT = None   # filled in below, once every part is placed
RUN_HEIGHT = tune("RUN_HEIGHT", 7.0)
RUN_TOP = tune("RUN_TOP", 42.0)          # m/s, about 150 km/h
RUN_LEAN = tune("RUN_LEAN", 24.0)        # degrees forward at full stick
hover_pid = pid(const(RUN_HEIGHT), ground_gap, 0.08, 0.0, 0.12, -0.4, 0.4)
HOVER_SHARE = [None]
HOVER_GATE = gate("Constant", value=0.5)   # the jets' share of its weight: set below, once it is all placed
hover_base = R(HOVER_GATE)
land_throttle = clamp(add(hover_base, mul(sub(v_want, v_up), tune("LAND_K", 0.08))), 0.0, 1.0)
throttle = select(dashing, clamp(add(hover_base, O(hover_pid)), 0.0, 1.0),
                  select(landing_burn, land_throttle, const(1.0)))
for j in THRUSTERS:
    b.link(j, "on", *jets_on)
    b.link(j, "throttle", *throttle)
# The lean: into a long jump, or into the run (less as it nears RUN_TOP).
slow_enough = clamp(mul(addk(v_fwd_m, -RUN_TOP), -0.1), 0.0, 1.0)
run_lean = mulv(mul(clamp(stick_y, 0.0, 1.0), -RUN_LEAN), slow_enough)
# Braking from a run: back against its speed, whichever way it is going.
BRAKE_LEAN = tune("BRAKE_LEAN", 30.0)
brake_lean = clamp(mul(v_fwd_m, tune("BRAKE_KP", 3.0)), -BRAKE_LEAN, BRAKE_LEAN)
# Walking, the lean holds it to the pace its stride sets, so the feet come
# down where the ground is, not dragged along by a body running ahead of
# them (or lagging behind): back when it goes too fast, forward when too slow.
# The stride's pace: the hip sweeps 2 x amp over DUTY of a stride.
HIP_H = tune("HIP_H", 15.0)
v_gait = mul(mulv(mulv(amp, stepping), freq), 2.0 * HIP_H * math.pi / 180.0 / DUTY)
WALK_LEAN = tune("WALK_LEAN", 10.0)
walk_lean = clamp(mul(sub(v_fwd_m, v_gait), tune("WALK_KP", 1.5)), -WALK_LEAN, WALK_LEAN)
lean = select(running_on_jets, run_lean, select(braking_run, brake_lean,
              select(either(jumping, airborne), mul(stick_y, -22.0), select(on_legs, walk_lean, const(0.0)))))
b.link(GYRO, "pitch", *add(pitch_hold, lean))


# ---------------------------------------------------------------------------
# Weapons' controls.
#   A (left mouse), held: every gun that can bear (as a car, the hood guns).
#   X (R), held: the chest barrage, eight a second; standing only.
#   D-pad up (G): the anti-air barrage, all 24 (as a car, over the nose).
#   D-pad down (V): the chest barrage, all 24 at once; standing, arms down.
#   LT (Q), held, standing: the arms come up and aim with you.
#   RT (right mouse), standing, arms up: the fists' missiles, two a press.
#   B (F): smoke shells all round.
# The missiles' motors: 30 g at launch.
def weigh(indices):
    return sum(mass_of(b.parts[i]) for i in indices)


# Each kind's motor (g at launch, burn seconds) and how fast its rack
# reloads (seconds; the racks never run dry).
MOTORS = {"aa": (tune("AA_G", 16.0), 6.0, 5.0), "chest": (20.0, 4.0, 4.0), "fist": (20.0, 4.0, 2.0)}
for kind, (g_, burn, reload_s) in MOTORS.items():
    kg = weigh(MISSILE_PARTS[kind])
    for m_ in MISSILES[kind]:
        b.parts[m_[1]]["settings"]["thrust"] = round(g_ * 9.81 * kg, -1)
        b.parts[m_[1]]["settings"]["burn_time"] = burn
        b.parts[m_[0]]["settings"]["reload_time"] = reload_s


def pulse(src, seconds=0.004):
    """One tick on, as `src` switches on."""
    return R(bgate("Timer", src, seconds=seconds))


standing = on_feet
guns_held = either(P(pad("A / Cross")), P(mouse("Left")))
for g in GUNS["hood"]:
    b.link(g, "fire", *guns_held)
for g in GUNS["arm"] + GUNS["cannon"] + GUNS["knee"]:
    b.link(g, "fire", *both(guns_held, standing))

# The arms: up to the aim with LT (Q) held, standing; or while the fists fire.
aim_held = both(standing, either(is_over(lt, 0.3), P(key("Q"))))
arms_up = smooth(select(aim_held, const(1.0), const(0.0)), 4.0, 0.0, 1.0)
aim_up = clamp((SEAT, "aim_up"), -30.0, 60.0)
# Standing, the arms are held in a guard, elbows bent and fists forward, so
# they swing clear of the wide calves (the rear wheels' haunches) as it walks.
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
    """Fires `kind`'s missiles: `rate` a second round them in turn while `held`,
    or every loaded one on a press of `salvo`."""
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


# The chest fires only with the arms down: raised, the forearms are in front
# of the bay, and its missiles would fly into them.
arms_clear = R(bgate("NOT", is_over(arms_up, 0.15)))
chest_ok = both(standing, arms_clear)
ripple_held = both(chest_ok, either(P(pad("X / Square")), P(key("R"))))
barrage("chest", held=ripple_held, salvo=both(chest_ok, either(P(pad("D-pad down", mode="Pulse")), P(key("V", mode="Pulse")))))
# The anti-air barrage ripples out eight a second, so its missiles fly
# apart: a press lets the whole rack go over three seconds; held, it keeps
# going as the rack reloads.
aa_press = either(P(pad("D-pad up")), P(key("G")))
aa_held = either(aa_press, R(bgate("Timer", aa_press, seconds=3.0)))
barrage("aa", held=aa_held, rate=8.0)
# The fists: two a press (one from each), while the arms are up.
fist_press = both(is_over(arms_up, 0.8), either(is_over(rt, 0.5), P(mouse("Right"))))
barrage("fist", held=fist_press, rate=4.0)

# Smoke: B (F).
smoke_press = either(P(pad("B / Circle", mode="Pulse")), P(key("F", mode="Pulse")))
for d_ in SMOKE:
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


hud("SPD km/h", "#8cff9a", True, value=mul(FV, 3.6))
hud("MECH", "#ffb020", False, on=on_feet)
hud("CHANGING", "#ff8030", False, on=both(not_car, R(bgate("NOT", on_feet))))
hud("JETS", "#40c0ff", False, on=jets_on)
hud("LOCK", "#ff3030", False, on=(SIGHT, "locked"))
hud("AA", "#ffd040", True, value=total_of([(m_[0], "loaded") for m_ in MISSILES["aa"]]))
hud("MSL", "#ffd040", True, value=total_of([(m_[0], "loaded") for m_ in MISSILES["chest"]]))


# ---------------------------------------------------------------------------
# Checks: no two parts of different materials overlap.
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
b.write(OUT)
names = {"seat": SEAT, "gyro": GYRO, "speed": SPEED, "attitude": ATT, "speed_m": SPEED_M, "attitude_m": ATT_M, "torso": TORSO, "head": HEAD,
         "seat_servo": SEAT_SERVO, "clock": CLOCK, "ladder": LADDER}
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
names["thrusters"] = THRUSTERS
names_path = ARGS[1] if len(ARGS) > 1 else os.path.join(HERE, "rampart.names.json")
with open(names_path, "w") as f:
    json.dump(names, f, indent=1)
print("Rampart: %d parts (%d logic), %.0f t" % (len(b.parts), len(b.parts) - len(shown_parts), total / 1000.0))
