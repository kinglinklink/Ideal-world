"""Writes the Apache: an AH-64-style attack helicopter at real size, built of
the game's parts, that flies on its rotor.

    python3 tools/make_apache.py [out.json]      (default saves/Apache.json)

One metre is 4 cells. Up is +Y and the ground is y 0; the nose points along
+X (east). Its left is -Z.

How it flies:
- The main rotor is a 14.5 m, four-bladed propeller on a motor that holds
  it at 600 rpm (it winds up over 8 s). Its blade pitch is the collective:
  the propeller's Blade pitch input, from 0 (no lift, no load) up to 12
  degrees in the hover and up to 20 flying fast.
- The rotor's motor sits on two servos, one on top of the other, that tilt
  it up to 10 degrees fore and aft and 14 to the sides: the cyclic. A
  tilted rotor pulls the helicopter over and along. The rotor is only
  2.5 mm thick: light, so it is not much of a gyroscope (a heavy one,
  tilted one way, shoves the helicopter the other).
- The rotor's drag turns the helicopter the other way round; a tail rotor
  low on the left of the fin, a smaller propeller spun fast on its own
  motor, pushes the tail back, and its pitch (the pedals) turns the nose.
- A flight computer of PID controllers flies it the way you ask: the left
  stick asks for a speed (forward up to 75 m/s, back and sideways up to
  20), and it tilts the helicopter to get there and to hold it; let go and
  it stops and hovers. The triggers ask for a climb or a descent; let go
  and it holds its height, and near the ground it comes down gently. The
  nose turns to where you aim (or with the bumpers). Sat on the ground
  with nothing pressed, the rotor turns at flat pitch.

How it fights (20 guns and 16 missiles):
- A chin turret under the nose with four 30 mm cannons (hit-scan guns
  firing explosive rounds, a 2 m blast each), turning and lifting to
  follow your aim.
- A six-barrelled gun pod on each wing tip and two guns in each cheek of
  the nose: sixteen more hit-scan guns, 25 explosive rounds a second each
  (a 0.5 m blast). All twenty fire where you aim (the wing and cheek guns
  within 25 degrees of the nose).
- Sixteen missiles, four under each of the four pylons on the stub wings,
  each on its own reload gate that makes a fresh missile the moment the
  last has cleared the rail (about a tenth of a second). Each one looks
  for a target near where you aim (a blimp or an armoured vehicle) and
  flies to it; with none, it flies to your crosshair and goes in there.
  Hold X to ripple them, ten a second; or salvo all sixteen at once,
  again and again.
- Flares, and a targeting sight in the nose that shows its lock.

Controls (controller; keys in brackets):
    left stick        speed: forward and back, and sideways (W S A D); let go to hover
    RT / LT           climb / descend (Shift / Ctrl); let go to hold height
    LB / RB           turn the nose left / right (Q / E)
    aim (right stick, or the mouse): the nose turns to it, the guns and missiles go there
    D-pad down        nose follows the aim: off / on again (V)
    A                 guns, held (left mouse)
    X                 missiles, held: ten a second (R)
    Y                 salvo: all sixteen missiles (G)
    B                 flares (F)
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from build_kit import Build, IDENT, cross  # noqa: E402

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
OUT = ARGS[0] if ARGS else os.path.join(HERE, "..", "saves", "Apache.json")

OD = "#3c4528"           # olive drab
OD_DARK = "#2c331d"
OD_LIGHT = "#4a5434"
METAL = "#5a5f63"
GUNMETAL = "#2e3135"
DARK = "#16171a"
GLASS = "#6f8894"
LAMP_RED = "#ff2a20"
LAMP_GREEN = "#30ff60"
LAMP_WHITE = "#ffffff"
YELLOW = "#d8b020"
ARMOUR = "cobalt_titanium"   # the game's strongest material, and light

b = Build("Apache", pad_width=512)
M = 4.0                  # cells per metre
XN = 470.0               # the nose, 10.5 m in from the pad's east edge
ZC = 100.0               # the centreline, 25 m in: clear of the rotor's sweep
SIDES = (1, -1)          # +1 the left side (-Z), -1 the right (+Z)
FWD, AFT = [1, 0, 0], [-1, 0, 0]
LEFT, RIGHT = [0, 0, -1], [0, 0, 1]
UP, DOWN = [0, 1, 0], [0, -1, 0]
IDENTITY = ([1, 0, 0], [0, 1, 0], [0, 0, 1])
NOSE_AXES = ([0, 0, 1], [0, 1, 0], [-1, 0, 0])     # own -Z forward, Y up (sensors, seekers, guns)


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


def blk(bx, color=OD, **kw):
    return part("block", bx, IDENTITY, color, **kw)


def wedge(bx, full_a, full_b, color=OD, **kw):
    kw.setdefault("material", ARMOUR)
    return b.wedge(bx, full_a, full_b, color, **kw)


# ---------------------------------------------------------------------------
# The fuselage: a narrow armoured body with the two cockpits one behind the
# other, cheek fairings down its sides, the engines up top behind the
# cockpits, and a long thin tail boom. The belly is 0.95 m up.
BELLY = 0.95
A_MAST = 5.60            # the rotor's mast, back from the nose

# The nose: the sight turret, then the nose fairing.
blk(box(0.05, 0.55, -0.30, 0.30, 1.20, 1.70), DARK)                              # the sight turret
blk(box(0.00, 0.05, -0.20, 0.20, 1.32, 1.58), GLASS, material="acrylic")         # its windows
KEEL_TOP = 1.15          # under this the belly is a keel of plates, one of them the ballast
blk(box(0.55, 1.40, -0.48, 0.48, KEEL_TOP, 1.75))                                 # the nose
wedge(box(0.30, 0.55, -0.48, 0.48, BELLY, 1.20), UP, AFT)                         # its chin
# The front cockpit: the gunner's. Sides and floor solid, canopy of acrylic
# panes: the windscreen sloping back from the nose, the sides, the roof.
CAN_F = (1.40, 3.00, 1.75, 2.60)          # a0, a1, h0, h1
CAN_R = (3.00, 4.45, 1.95, 2.72)
# The cockpits' lower body, with a tub in the front one for the gunner to
# sit down in (so the head is under the canopy).
TUB = (1.85, 2.75, 0.40, 1.20)          # a0, a1, half width, floor
blk(box(1.40, TUB[0], -0.55, 0.55, KEEL_TOP, 1.75))
blk(box(TUB[1], 4.50, -0.55, 0.55, KEEL_TOP, 1.75))
blk(box(TUB[0], TUB[1], -0.55, 0.55, KEEL_TOP, TUB[3]))                          # the tub's floor
for s_ in SIDES:
    blk(sbox(s_, TUB[2], 0.55, TUB[0], TUB[1], TUB[3], 1.75))                     # its sides
blk(box(3.00, 4.50, -0.55, 0.55, 1.75, 1.95))                                     # the rear cockpit's raised floor
CANOPY = []
for (a0, a1, h0, h1), front in ((CAN_F, True), (CAN_R, False)):
    for s in SIDES:
        CANOPY.append(part("block", sbox(s, 0.45, 0.48, a0 + 0.04, a1 - 0.04, h0, h1 - 0.03), IDENTITY, GLASS,
                           material="acrylic"))                                  # a side pane
        blk(sbox(s, 0.45, 0.50, a1 - 0.04, a1, h0, h1), OD_DARK)                  # the frame behind it
        blk(sbox(s, 0.45, 0.50, a0, a0 + 0.04, h0, h1), OD_DARK)                  # and in front
    CANOPY.append(part("block", box(a0 + 0.04, a1 - 0.04, -0.45, 0.45, h1 - 0.03, h1), IDENTITY, GLASS,
                       material="acrylic"))                                      # the roof
    blk(box(a1 - 0.04, a1, -0.45, 0.45, h1 - 0.03, h1), OD_DARK)                  # the roof's back frame
    blk(box(a0, a0 + 0.04, -0.45, 0.45, h1 - 0.03, h1), OD_DARK)                  # and front frame
# The front windscreen: a sloping pane from the nose up to the front roof;
# the rear cockpit looks over the front one through a flat pane.
wedge(box(1.05, 1.40, -0.48, 0.48, 1.75, CAN_F[3]), DOWN, AFT, GLASS, material="acrylic")
CANOPY.append(part("block", box(3.00, 3.04, -0.45, 0.45, CAN_F[3], 2.69), IDENTITY, GLASS, material="acrylic"))

# The main body under the engines and the mast.
blk(box(4.50, 8.70, -0.70, 0.70, KEEL_TOP, 2.10))
wedge(box(7.90, 8.70, -0.70, 0.70, BELLY, 1.55), UP, FWD)                         # the belly sweeping up to the boom
blk(box(4.70, 8.20, -0.55, 0.55, 2.10, 2.60), OD_LIGHT)                           # the doghouse over the gearbox
wedge(box(8.20, 8.80, -0.55, 0.55, 2.10, 2.60), DOWN, FWD, OD_LIGHT)              # its tail fairing
wedge(box(4.45, 4.70, -0.55, 0.55, 2.10, 2.60), DOWN, AFT, OD_LIGHT)              # its front
# The cheeks: fairings down each side from the front cockpit to behind the
# wing, the main gear's legs under them.
CHEEK = (1.60, 6.60, 0.55, 1.05, 1.05, 1.85)     # a0, a1, w0, w1, h0, h1
for s in SIDES:
    blk(sbox(s, CHEEK[2], CHEEK[3], CHEEK[0], CHEEK[1], CHEEK[4], CHEEK[5]))
    wedge(sbox(s, CHEEK[2], CHEEK[3], CHEEK[1], CHEEK[1] + 0.6, CHEEK[4], CHEEK[5]), side(-s), FWD)  # its tail, tapering in
# The engines: a nacelle each side of the doghouse, intake in front,
# exhaust behind turned out.
for s in SIDES:
    blk(sbox(s, 0.70, 1.38, 5.10, 8.30, 1.85, 2.55))
    blk(sbox(s, 0.78, 1.30, 4.85, 5.10, 1.93, 2.47), DARK)                        # the intake
    blk(sbox(s, 0.85, 1.25, 8.30, 8.55, 1.95, 2.45), DARK)                        # the exhaust
    blk(sbox(s, 0.70, 0.78, 4.85, 5.10, 1.85, 2.55))                              # the intake's lips
    blk(sbox(s, 1.30, 1.38, 4.85, 5.10, 1.85, 2.55))
    blk(sbox(s, 0.78, 1.30, 4.85, 5.10, 1.85, 1.93))
    blk(sbox(s, 0.78, 1.30, 4.85, 5.10, 2.47, 2.55))

# The tail boom: three hollow sections, narrowing, then the tail cone
# under the fin. Hollow keeps the weight off the tail.
BOOM = [(8.70, 10.60, 0.42, 1.55, 2.25), (10.60, 12.50, 0.35, 1.62, 2.25), (12.50, 14.40, 0.28, 1.70, 2.25)]
SKIN = 0.05
for (a0, a1, hw, h0, h1) in BOOM:
    blk(box(a0, a1, -hw, hw, h1 - SKIN, h1))                                      # top
    blk(box(a0, a1, -hw, hw, h0, h0 + SKIN))                                      # bottom
    for s in SIDES:
        blk(sbox(s, hw - SKIN, hw, a0, a1, h0 + SKIN, h1 - SKIN))                 # sides
blk(box(8.70, 8.75, -0.42, 0.42, 1.55, 2.25))                                     # the boom's front bulkhead
blk(box(14.40, 15.60, -0.22, 0.22, 1.75, 2.20))                                   # the tail cone
blk(box(14.35, 14.40, -0.28, 0.28, 1.70, 2.25))                                   # the boom's end bulkhead
# The fin, swept, and the stabilator across its foot.
FIN_W = 0.08
blk(box(14.20, 15.60, -FIN_W, FIN_W, 2.20, 4.40))
wedge(box(13.55, 14.20, -FIN_W, FIN_W, 2.25, 4.40), DOWN, AFT)                    # the leading edge, swept
blk(box(14.85, 15.60, -1.60, 1.60, 4.40, 4.48))                                   # the stabilator, a T-tail over the tail rotor

# ---------------------------------------------------------------------------
# The rotor head. The mast rises from a pylon on the doghouse: a pitch
# servo across (it tilts the rotor fore and aft), a bracket from its turning
# end up over it, a roll servo along (it tilts the rotor to the sides), a
# bracket from its turning end up over that, the rotor's motor, the rotor.
GIM = "titanium"
BRACKET = "steel"        # heavy enough that the joints between the servos stay stiff
SP_H = (2.75, 3.05)
blk(box(A_MAST - 0.15, A_MAST + 0.15, -0.09, 0.20, 2.60, SP_H[0]), METAL, material=GIM)   # the pylon
SERVO_PITCH = part("servo", box(A_MAST - 0.15, A_MAST + 0.15, -0.20, 0.20, SP_H[0], SP_H[1]),
                   ([1, 0, 0], [0, 0, 1], [0, -1, 0]), METAL, material=GIM,
                   settings={"default_angle": 0.0, "positive_angle": 10.0, "negative_angle": -10.0,
                             "speed": 60.0, "easing": 600.0, "max_torque": 400000.0,
                             "when_idle": "Return to default angle"})
blk(box(A_MAST - 0.15, A_MAST + 0.15, -0.28, -0.20, SP_H[0], 3.25), METAL, material=BRACKET)  # the bracket's side
blk(box(A_MAST - 0.15, A_MAST + 0.09, -0.28, 0.20, 3.15, 3.25), METAL, material=BRACKET)    # and top
SR_H = (3.25, 3.55)
SERVO_ROLL = part("servo", box(A_MAST - 0.20, A_MAST + 0.20, -0.15, 0.15, SR_H[0], SR_H[1]),
                  ([0, 0, 1], [-1, 0, 0], [0, -1, 0]), METAL, material=GIM,
                  settings={"default_angle": 0.0, "positive_angle": 14.0, "negative_angle": -14.0,
                            "speed": 60.0, "easing": 600.0, "max_torque": 400000.0,
                            "when_idle": "Return to default angle"})
blk(box(A_MAST + 0.20, A_MAST + 0.28, -0.15, 0.15, SR_H[0], 3.75), METAL, material=BRACKET)  # the bracket's back
blk(box(A_MAST - 0.20, A_MAST + 0.28, -0.15, 0.15, 3.65, 3.75), METAL, material=BRACKET)     # and top
ROTOR_RPM = 600.0
ROTOR_MOTOR = part("motor", box(A_MAST - 0.20, A_MAST + 0.20, -0.20, 0.20, 3.75, 4.05), IDENTITY, METAL,
                   material=GIM, settings={"max_torque": 400000.0, "max_speed": ROTOR_RPM, "acceleration": 75.0,
                                           "when_idle": "Hold still", "speed_input": "Target speed"})
R_ROTOR = 7.25
ROTOR_H = 4.05
ROTOR_T = 0.0025           # thin: a light rotor, so it is less of a gyroscope (the blades are drawn the same)
ROTOR = part("propeller", box(A_MAST - R_ROTOR, A_MAST + R_ROTOR, -R_ROTOR, R_ROTOR, ROTOR_H, ROTOR_H + ROTOR_T),
             IDENTITY, DARK, settings={"blades": 4.0, "pitch": 0.0})
blk(box(A_MAST - 0.15, A_MAST + 0.15, -0.15, 0.15, ROTOR_H + ROTOR_T, ROTOR_H + 0.20), METAL, material=GIM)  # the hub

# The tail rotor: on the fin's left, its own motor spun fast (the wrong way
# round for a propeller facing out, so it pushes the tail to the right).
TR_A, TR_H = 14.90, 2.40        # low on the fin: its push rolls the helicopter less
R_TAIL = 1.375
TAIL_RPM = 1910.0
TAIL_MOTOR = part("motor", sbox(1, FIN_W, FIN_W + 0.30, TR_A - 0.15, TR_A + 0.15, TR_H - 0.15, TR_H + 0.15),
                  ([1, 0, 0], [0, 0, -1], [0, 1, 0]), METAL, material=GIM,
                  settings={"max_torque": 60000.0, "max_speed": TAIL_RPM, "acceleration": 4000.0,
                            "when_idle": "Hold still", "speed_input": "Target speed"})
TAIL_T = 0.02            # thicker than the main rotor's: it is small, and tough enough for a stray blast
TAIL_ROTOR = part("propeller", sbox(1, FIN_W + 0.30, FIN_W + 0.30 + TAIL_T, TR_A - R_TAIL, TR_A + R_TAIL,
                                    TR_H - R_TAIL, TR_H + R_TAIL),
                  ([1, 0, 0], [0, 0, -1], [0, 1, 0]), DARK, settings={"blades": 4.0, "pitch": 0.0})
blk(sbox(1, FIN_W + 0.30 + TAIL_T, FIN_W + 0.42, TR_A - 0.08, TR_A + 0.08, TR_H - 0.08, TR_H + 0.08), METAL,
    material=GIM)                                                                # its hub

# ---------------------------------------------------------------------------
# The landing gear: a main wheel each side on a leg under the cheek, and a
# tail wheel under the boom. Rubber tyres on free hubs.
MAIN_A = 4.00
MAIN_D, MAIN_W = 0.66, 0.22
WHEEL_AXES = ([0, 0, 1], [0, 1, 0], [-1, 0, 0])     # the axle (own X) across
for s in SIDES:
    blk(sbox(s, 0.90, 1.05, MAIN_A - 0.08, MAIN_A + 0.08, MAIN_D / 2 - 0.08, CHEEK[4]), METAL, material="steel")
    part("wheel", sbox(s, 1.05, 1.05 + MAIN_W, MAIN_A - MAIN_D / 2, MAIN_A + MAIN_D / 2, 0.0, MAIN_D), WHEEL_AXES,
         DARK, material="rubber", settings={"free_spinning": True, "friction": 30.0})
TAIL_A = 13.60
TAIL_D, TAIL_WW = 0.40, 0.14
blk(box(TAIL_A - 0.06, TAIL_A + 0.06, TAIL_WW / 2, TAIL_WW / 2 + 0.06, TAIL_D / 2 - 0.05, BOOM[2][3]), METAL,
    material="steel")                                                            # the fork
part("wheel", box(TAIL_A - TAIL_D / 2, TAIL_A + TAIL_D / 2, -TAIL_WW / 2, TAIL_WW / 2, 0.0, TAIL_D), WHEEL_AXES,
     DARK, material="rubber", settings={"free_spinning": True, "friction": 10.0})

# ---------------------------------------------------------------------------
# The stub wings, and on them the weapons.
WING = (4.65, 6.25, 1.70, 1.82)        # a0, a1, h0, h1
WING_TIP = 2.55
for s in SIDES:
    blk(sbox(s, 0.70, WING_TIP, WING[0], WING[1], WING[2], WING[3]), OD)
    wedge(sbox(s, 0.70, WING_TIP, WING[0] - 0.15, WING[0], WING[2], WING[3]), [0, -1, 0], AFT)  # leading edge

# The gun pods on the wing tips: six machine guns each, three across in
# two rows, firing where you aim within 30 degrees of the nose.
GUN_POD = (4.85, 6.05, 1.58, 1.94)
GUNS = []
MG = {"fire_rate": 25.0, "range": 2500.0, "unlimited_ammo": True, "cone": 50.0, "trigger": "Fire input only",
      "round_blast": 0.5}
for s in SIDES:
    blk(sbox(s, WING_TIP, WING_TIP + 0.42, GUN_POD[0], GUN_POD[1], GUN_POD[2], GUN_POD[3]), OD_DARK)
    wedge(sbox(s, WING_TIP, WING_TIP + 0.42, GUN_POD[1], GUN_POD[1] + 0.35, GUN_POD[2], GUN_POD[3]),
          [0, -1, 0], FWD, OD_DARK)                                                # its tail
    for col in range(3):
        w0 = WING_TIP + 0.04 + col * 0.12
        for h0 in (1.63, 1.79):
            GUNS.append(part("hitscan_gun", sbox(s, w0, w0 + 0.10, GUN_POD[0] - 0.95, GUN_POD[0], h0, h0 + 0.10),
                             NOSE_AXES, GUNMETAL, material="steel", settings=dict(MG)))
# Two guns in each cheek, under the front cockpit.
for s in SIDES:
    for h0 in (1.18, 1.34):
        GUNS.append(part("hitscan_gun", sbox(s, 0.80, 0.92, CHEEK[0] - 0.90, CHEEK[0], h0, h0 + 0.12),
                         NOSE_AXES, GUNMETAL, material="steel", settings=dict(MG)))

# The missiles: a four-round launcher under each pylon, two inboard and two
# outboard. Each missile sits 1 cm clear of the launcher and its neighbours,
# touching only the front of its own reload gate.
PYLONS = [1.30, 2.05]
PYLON_A = (4.95, 5.95)
L_TOP = (1.38, 1.46)                     # the launcher's rail beam
M_LEN = 1.60
M_NOSE = 4.55
M_TAIL = M_NOSE + M_LEN
GATE_A = (M_TAIL, M_TAIL + 0.12)
PLATE_A = (GATE_A[1], GATE_A[1] + 0.10)
ROWS = [(1.185, 1.345), (0.965, 1.125)]      # 6 cm apart, 3.5 cm under the beam: room to leave cleanly
COLS = [(-0.19, -0.03), (0.03, 0.19)]
BLAST = 10.0
SEEK = {"looks_for": "Air, then ground", "range": 6000.0, "cone": 6.0, "all_round": 0.0,
        "steer": "When let go", "turn_g": 30.0, "delay": 0.25, "fuse": 4.0, "spread": True,
        "guide": "Your aim (the crosshair)"}
MAT_M = "aluminum"
MISSILES = []          # (gate, rocket, fuse, warhead)
MISSILE_PARTS = []
for s in SIDES:
    for st in PYLONS:
        blk(sbox(s, st - 0.05, st + 0.05, PYLON_A[0], PYLON_A[1], L_TOP[1], WING[2]), OD_DARK)    # the pylon
        blk(sbox(s, st - 0.22, st + 0.22, M_NOSE + 0.20, PLATE_A[1], L_TOP[0], L_TOP[1]), OD_DARK)  # the rail beam
        blk(sbox(s, st - 0.22, st + 0.22, PLATE_A[0], PLATE_A[1], ROWS[1][0], L_TOP[0]), OD_DARK)   # the back plate
        for (c0, c1) in COLS:
            for (r0, r1) in ROWS:
                w0, w1 = st + c0, st + c1
                first = len(b.parts)
                t = M_NOSE
                b.along("cone", sbox(s, w0, w1, t, t + 0.18, r0, r1), FWD, OD_LIGHT, material=MAT_M)
                warhead = part("explosive_block", sbox(s, w0, w1, t + 0.18, t + 0.40, r0, r1), IDENTITY, OD_LIGHT,
                               material=MAT_M, settings={"blast_radius": BLAST})
                seek = part("seeker", sbox(s, w0, w1, t + 0.40, t + 0.47, r0, r1), NOSE_AXES, DARK, material=MAT_M,
                            settings=dict(SEEK))
                det = part("impact_detector", sbox(s, w0, w1, t + 0.47, t + 0.54, r0, r1), IDENTITY, OD_LIGHT,
                           material=MAT_M, settings={"threshold": 150.0, "pulse": 0.2})
                fuse = part("boolean_gate", sbox(s, w0, w1, t + 0.54, t + 0.59, r0, r1), IDENTITY, OD_LIGHT,
                            material=MAT_M, settings={"operation": "OR", "seconds": 1.0, "visible_after_spawn": True},
                            links={"a": {"part": det, "output": "triggered"}, "b": {"part": seek, "output": "near"}})
                rocket = part("solid_rocket", sbox(s, w0, w1, t + 0.59, M_TAIL, r0, r1), NOSE_AXES, OD_LIGHT,
                              material=MAT_M, settings={"thrust": 0.0, "burn_time": 2.2, "ideal": False})
                if not MISSILE_PARTS:
                    MISSILE_PARTS = list(range(first, len(b.parts)))
                gate = part("reload_gate", sbox(s, w0, w1, GATE_A[0], GATE_A[1], r0, r1),
                            ([0, 0, 1], [1, 0, 0], [0, 1, 0]), YELLOW, material="steel",
                            settings={"reload_time": 0.0, "reloads": 0.0, "safe_time": 0.4,
                                      "push_speed": 20.0})
                MISSILES.append((gate, rocket, fuse, warhead, s, st))

# ---------------------------------------------------------------------------
# The chin turret: a servo turning it about a vertical shaft under the
# front cockpit, a head hanging from it, a servo across the head lifting the
# four cannons on its turning end.
TUR_A = 1.75
blk(box(TUR_A - 0.20, TUR_A + 0.20, -0.20, 0.20, BELLY - 0.04, BELLY), METAL, material="titanium")   # the mount
TURRET_YAW = part("servo", box(TUR_A - 0.18, TUR_A + 0.18, -0.18, 0.18, BELLY - 0.34, BELLY - 0.04),
                  ([1, 0, 0], [0, -1, 0], [0, 0, -1]), METAL, material="titanium",
                  settings={"default_angle": 0.0, "positive_angle": 110.0, "negative_angle": -110.0,
                            "speed": 140.0, "easing": 1400.0, "max_torque": 200000.0,
                            "when_idle": "Return to default angle"})
blk(box(TUR_A - 0.20, TUR_A + 0.20, -0.055, 0.34, 0.47, BELLY - 0.34), GUNMETAL, material="titanium")   # the head
TURRET_PITCH = part("servo", box(TUR_A - 0.15, TUR_A + 0.15, -0.20, 0.34, 0.17, 0.47),
                    ([1, 0, 0], [0, 0, 1], [0, -1, 0]), METAL, material="titanium",
                    settings={"default_angle": 0.0, "positive_angle": 10.0, "negative_angle": -60.0,
                              "speed": 120.0, "easing": 1200.0, "max_torque": 200000.0,
                              "when_idle": "Return to default angle"})
blk(box(TUR_A - 0.20, TUR_A + 0.20, -0.32, -0.20, 0.17, 0.47), GUNMETAL, material="titanium")         # the cannons' breech
blk(box(TUR_A - 0.22, TUR_A - 0.16, -0.32, -0.08, 0.17, 0.47), GUNMETAL, material="titanium")         # and its face
CANNON = {"fire_rate": 10.0, "range": 3000.0, "unlimited_ammo": True, "cone": 40.0, "trigger": "Fire input only",
          "round_blast": 2.0}
CHIN = []
for (w0, w1) in ((-0.315, -0.205), (-0.195, -0.085)):
    for (h0, h1) in ((0.20, 0.31), (0.33, 0.44)):
        CHIN.append(part("hitscan_gun", box(TUR_A - 0.22 - 1.20, TUR_A - 0.22, w0, w1, h0, h1), NOSE_AXES, GUNMETAL,
                         material="steel", settings=dict(CANNON)))
GUNS += CHIN

# ---------------------------------------------------------------------------
# The cockpit seat (the gunner's, in front: it sees best), a dummy pilot's
# seat behind, the sensors, the targeting sight, flares and lights.
SEAT = part("seat", box(1.95, 2.65, -0.35, 0.35, TUB[3], TUB[3] + 0.70), axes_from(RIGHT, UP), DARK, material="foam",
            settings={"g_proof": True})
blk(box(3.50, 4.15, -0.32, 0.32, 1.95, 2.25), DARK, material="foam")             # the pilot's seat
blk(box(3.95, 4.15, -0.32, 0.32, 2.25, 2.60), DARK, material="foam")
SENS_A = A_MAST
ATT = part("attitude_sensor", box(SENS_A - 0.10, SENS_A, -0.05, 0.05, BELLY - 0.10, BELLY), NOSE_AXES, DARK,
           material="plastic")
SPEED = part("speed_sensor", box(SENS_A, SENS_A + 0.10, -0.05, 0.05, BELLY - 0.10, BELLY), NOSE_AXES, DARK,
             material="plastic")
ALT = part("altitude_sensor", box(SENS_A + 0.10, SENS_A + 0.20, -0.05, 0.05, BELLY - 0.10, BELLY), NOSE_AXES, DARK,
           material="plastic")
DIST = part("distance_sensor", box(SENS_A - 0.20, SENS_A - 0.10, -0.05, 0.05, BELLY - 0.10, BELLY),
            ([0, 0, 1], [1, 0, 0], [0, 1, 0]), DARK, material="plastic", settings={"range": 300.0})
DIST_AT_REST = BELLY - 0.05       # metres from the sensor (its middle) to the ground, sat on the wheels
SIGHT = part("seeker", box(0.10, 0.22, -0.06, 0.06, 1.09, 1.20), NOSE_AXES, DARK, material="plastic",
             settings={"looks_for": "Air, then ground", "range": 6000.0, "cone": 6.0, "all_round": 0.0,
                       "steer": "Never", "turn_g": 0.0, "delay": 0.0, "fuse": 0.0, "spread": False,
                       "guide": "Your aim (the crosshair)"})
FLARES = []
for s in SIDES:
    FLARES.append(part("countermeasures", sbox(s, 0.42, 0.62, 9.20, 9.60, 1.70, 1.95), IDENTITY, OD_DARK,
                       material="steel", settings={"kind": "Flares", "salvo": 6.0, "gap": 0.08, "load": 60.0}))
# Navigation lights: red on the left wing tip pod, green on the right, white
# on the tail; a red beacon on the doghouse.
for s, color in ((1, LAMP_RED), (-1, LAMP_GREEN)):
    part("light_panel", sbox(s, WING_TIP + 0.42, WING_TIP + 0.44, 5.25, 5.55, 1.70, 1.82), axes_from(FWD, side(s)),
         color, material="plastic", settings={"color": color, "brightness": 0.6})
part("light_panel", box(15.60, 15.62, -0.05, 0.05, 3.90, 4.10), axes_from(LEFT, AFT), LAMP_WHITE,
     material="plastic", settings={"color": LAMP_WHITE, "brightness": 0.6})
part("light_panel", box(7.40, 7.70, -0.10, 0.10, 2.60, 2.62), IDENTITY, LAMP_RED, material="plastic",
     settings={"color": LAMP_RED, "brightness": 0.5})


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


def weigh(indices):
    return sum(mass_of(b.parts[i]) for i in indices)


def centre(indices):
    total, moment = 0.0, [0.0, 0.0, 0.0]
    for i in indices:
        m = mass_of(b.parts[i])
        total += m
        for k in range(3):
            moment[k] += m * b.parts[i]["pos"][k]
    return [v / total for v in moment], total


# The keel: the belly's bottom plates, cobalt-titanium but for a length of
# tungsten as ballast, ahead of or behind the mast as it needs, so the
# centre of mass sits under the rotor (the hover is then level). The
# missiles count: fired, each one is made again at once.
KEELS = [(0.55, 1.40, 0.48), (1.40, 4.50, 0.55), (4.50, 7.90, 0.70)]


def keel():
    start = len(b.parts)
    for (a0, a1, hw) in KEELS:
        blk(box(a0, a1, -hw, hw, BELLY, KEEL_TOP), OD)
    (cx, cy, cz), total = centre(range(len(b.parts)))
    mast_x = XN - A_MAST * M
    at = 7.40 if cx > mast_x else 0.95      # too far forward: ballast aft; else in the nose
    hw = 0.70 if at > 4.5 else 0.48
    at_x = XN - at * M
    need = total * (mast_x - cx) / (at_x - mast_x)
    length = need / ((DENSITY["tungsten"] - DENSITY[ARMOUR]) * 2 * hw * (KEEL_TOP - BELLY))
    b.parts[start:] = []
    for (a0, a1, w) in KEELS:
        if a0 < at < a1:
            # On the grid's 1/400 m, so the pieces' middles land on it too
            # and they meet without overlapping.
            b0, b1 = round((at - length / 2) * 400) / 400, round((at + length / 2) * 400) / 400
            blk(box(a0, b0, -w, w, BELLY, KEEL_TOP), OD)
            blk(box(b0, b1, -w, w, BELLY, KEEL_TOP), OD, material="tungsten")
            blk(box(b1, a1, -w, w, BELLY, KEEL_TOP), OD)
        else:
            blk(box(a0, a1, -w, w, BELLY, KEEL_TOP), OD)
    return need, at


BALLAST_KG, BALLAST_AT = keel()
(CGX, CGY, CGZ), MASS = centre(range(len(b.parts)))
CG_A = (XN - CGX) / M
CG_H = CGY / M
MISSILE_KG = weigh(MISSILE_PARTS)
M_THRUST = round(25.0 * 9.81 * MISSILE_KG, -1)
for (gate, rocket, fuse, warhead, s, st) in MISSILES:
    b.parts[rocket]["settings"]["thrust"] = M_THRUST

# ---------------------------------------------------------------------------
# Logic: weightless and hidden once spawned, in rows on the pad's floor.
_logic_slot = [0]


def logic(ptype, settings, links=None):
    n = _logic_slot[0]
    _logic_slot[0] += 1
    col, row = n % 16, n // 16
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


def const(v):
    return R(gate("Constant", value=v))


def clamp(src, lo, hi):
    return R(gate("Clamp", src, const(lo), const(hi)))


def add(a, b_):
    return R(gate("Add", a, b_))


def sub(a, b_):
    return R(gate("Subtract", a, b_))


def mul(a, k):
    return R(gate("Multiply", a, value=k))


def select(cond, yes, no):
    return R(gate("Select", cond, yes, no))


# What you ask for, each -1 to 1: the stick (or keys) for speed, the
# triggers for climb, the bumpers for turning.
stick_fwd = clamp(add(V(pad("Left stick Y (up +)")), V(key("W", "S"))), -1.0, 1.0)
stick_side = clamp(add(V(pad("Left stick X (right +)")), V(key("D", "A"))), -1.0, 1.0)
climb = clamp(add(sub(V(pad("RT / R2 trigger", 0.05)), V(pad("LT / L2 trigger", 0.05))), V(key("Shift", "Ctrl"))),
              -1.0, 1.0)
pedal = clamp(add(sub(V(pad("RB / R1")), V(pad("LB / L1"))), V(key("E", "Q"))), -1.0, 1.0)
follow_off = bgate("OR", V(pad("D-pad down", mode="Toggle")), V(key("V", mode="Toggle")))

# Off the ground: the distance sensor under the belly reads more than it
# does sat on the wheels. On the ground with no climb asked for, the rotor
# turns at flat pitch and the flight computer waits (its PIDs don't wind up
# against the ground).
agl = (DIST, "distance")
airborne = T(gate("Compare", agl, value=DIST_AT_REST + 0.35))
climbing = T(gate("Compare", climb, value=0.1))
flying = R(bgate("OR", airborne, climbing))

pitch, roll = (ATT, "pitch"), (ATT, "roll")
pitch_rate, roll_rate, yaw_rate = (ATT, "pitch_rate"), (ATT, "roll_rate"), (ATT, "yaw_rate")
v_fwd, v_side = (SPEED, "forward"), (SPEED, "sideways")

# Gains (tuned in tools/apache_test.gd).
TOP_SPEED = 75.0         # m/s the full stick asks for
SIDE_SPEED = 20.0
BACK_SPEED = 20.0
CLIMB_SPEED = 10.0
K_SPEED = 2.0            # degrees of tilt per m/s off the speed asked for
KI_SPEED = 0.25
MAX_NOSE_DOWN, MAX_NOSE_UP, MAX_BANK = 22.0, 20.0, 30.0
K_ANGLE = 1.2            # deg/s of turn asked per degree off the attitude
MAX_RATE = 35.0
KP_PITCH, KI_PITCH = 0.5, 0.4
KP_ROLL, KI_ROLL = 0.3, 0.3
TILT = 10.0              # fore and aft: more and the rotor would strike the boom
TILT_ROLL = 14.0
SIGN_PITCH, SIGN_ROLL = 1.0, -1.0
KP_YAW, KI_YAW = 0.35, 0.5
ROLL_PER_TAIL = 0.12     # degrees of bank to the left per degree of tail rotor pitch
TURN_RATE = 50.0
K_FOLLOW = 2.0
TAIL_PER_COLLECTIVE = 2.8
HOVER_COLLECTIVE = 9.1
KP_CLIMB, KI_CLIMB = 0.9, 0.4
FLARE = 0.35
COLLECTIVE = (0.0, 12.0)
COLLECTIVE_FAST = 20.0
COLLECTIVE_PER_SPEED = 0.12
TAIL_PITCH = (-30.0, 45.0)

# Vertical: the climb rate from the altitude's change (a PID that only
# differentiates), held to what the triggers ask for.
vz = O(pid(None, (ALT, "altitude"), 0.0, 0.0, -1.0, -1000.0, 1000.0))
# Coming down near the ground it slows: at most 0.35 m/s per metre of
# height left, and 0.8 m/s as the wheels touch.
descent_limit = mul(clamp(add(mul(agl, FLARE), const(0.8 - FLARE * DIST_AT_REST)), 0.8, CLIMB_SPEED), -1.0)
vz_want = R(gate("Max", mul(climb, CLIMB_SPEED), descent_limit))
vz_set = select(flying, vz_want, vz)
collective_pid = pid(vz_set, vz, KP_CLIMB, KI_CLIMB, 0.0, COLLECTIVE[0] - HOVER_COLLECTIVE,
                     COLLECTIVE_FAST - HOVER_COLLECTIVE)
# The collective's top: 12 degrees in the hover (more and the tail rotor
# can't hold the nose against it), rising with speed: flying forward the
# air comes up through the tilted rotor and takes some of its lift away.
top_collective = clamp(add(const(COLLECTIVE[1]), mul(v_fwd, COLLECTIVE_PER_SPEED)), COLLECTIVE[1], COLLECTIVE_FAST)
collective = select(flying, R(gate("Clamp", add(O(collective_pid), const(HOVER_COLLECTIVE)), const(COLLECTIVE[0]),
                                   top_collective)), const(0.0))
b.link(ROTOR, "pitch", *collective)

# Yaw: the bumpers turn it; with the nose following the aim (on unless
# turned off), the aim's bearing off the nose asks for a turn toward it.
follow_on = R(bgate("AND", airborne, R(bgate("NOT", R(follow_off)))))
toward_aim = clamp(mul((SEAT, "aim_right"), K_FOLLOW), -TURN_RATE, TURN_RATE)
r_want = clamp(add(mul(pedal, TURN_RATE), select(follow_on, toward_aim, const(0.0))), -TURN_RATE, TURN_RATE)
r_set = select(airborne, r_want, yaw_rate)
# More tail rotor pitch turns the nose left, so the error is the other way
# round: turning right of what is asked for, more pitch.
yaw_pid = pid(yaw_rate, r_set, KP_YAW, KI_YAW, 0.0, TAIL_PITCH[0], TAIL_PITCH[1])
tail_pitch = clamp(add(O(yaw_pid), mul(collective, TAIL_PER_COLLECTIVE)), *TAIL_PITCH)
b.link(TAIL_ROTOR, "pitch", *select(flying, tail_pitch, const(0.0)))

# Pitch and roll: the speed asked for gives an attitude, the attitude a turn
# rate, the turn rate a tilt of the rotor.
# (Each speed loop is a PID too, so a steady push, the tail rotor's, say,
# is trimmed out and it really stops. On the ground they wait.)
# Backward no faster than 20 m/s: the tail leading into the wind, faster
# than that, would swap ends.
v_fwd_want = select(T(gate("Compare", stick_fwd, value=0.0)), mul(stick_fwd, TOP_SPEED), mul(stick_fwd, BACK_SPEED))
pitch_want = O(pid(select(airborne, v_fwd, v_fwd_want), v_fwd_want, K_SPEED, KI_SPEED, 0.0,
                   -MAX_NOSE_DOWN, MAX_NOSE_UP))
q_want = clamp(mul(sub(pitch_want, pitch), K_ANGLE), -MAX_RATE, MAX_RATE)
q_set = select(airborne, q_want, pitch_rate)
pitch_pid = pid(q_set, pitch_rate, KP_PITCH, KI_PITCH, 0.0, -TILT, TILT)
b.link(SERVO_PITCH, "angle", *mul(O(pitch_pid), SIGN_PITCH))

v_side_want = mul(stick_side, SIDE_SPEED)
roll_speed = O(pid(select(airborne, v_side_want, v_side), v_side, K_SPEED, KI_SPEED, 0.0, -MAX_BANK, MAX_BANK))
# The tail rotor pushes the whole helicopter to the right as well as
# turning it: it hovers a little left side down against that.
roll_want = clamp(add(roll_speed, mul(R(gate("Max", tail_pitch, value=0.0)), -ROLL_PER_TAIL)),
                  -MAX_BANK, MAX_BANK)
p_want = clamp(mul(sub(roll_want, roll), K_ANGLE), -MAX_RATE, MAX_RATE)
p_set = select(airborne, p_want, roll_rate)
roll_pid = pid(p_set, roll_rate, KP_ROLL, KI_ROLL, 0.0, -TILT_ROLL, TILT_ROLL)
b.link(SERVO_ROLL, "angle", *mul(O(roll_pid), SIGN_ROLL))

# The rotors: always turning once spawned (the main one winds up over 8 s).
b.link(ROTOR_MOTOR, "speed", *const(1.0))
b.link(TAIL_MOTOR, "speed", *const(-1.0))

# ---------------------------------------------------------------------------
# Weapons.
# The chin turret follows the aim: round to its bearing, up or down to it
# (a little more for the cannons hanging below your eye); held level on the
# ground so the barrels clear it.
EYE_ABOVE_GUNS = 1.6
TURN_SIGN, LIFT_SIGN = 1.0, 1.0
b.link(TURRET_YAW, "angle", *clamp(mul((SEAT, "aim_right"), TURN_SIGN), -110.0, 110.0))
range_m = R(gate("Max", (SEAT, "aim_distance"), value=5.0))
lift = R(gate("Divide", const(57.3 * EYE_ABOVE_GUNS), range_m))
low_limit = select(airborne, const(-60.0), const(0.0))
gun_up = R(gate("Clamp", add((SEAT, "aim_up"), lift), low_limit, const(10.0)))
b.link(TURRET_PITCH, "angle", *mul(gun_up, LIFT_SIGN))

# Guns: A (or the left mouse button), held: all twenty.
guns = R(bgate("OR", P(pad("A / Cross")), P(mouse("Left"))))
for g in GUNS:
    b.link(g, "fire", *guns)


def pulse(src, seconds=0.004):
    """One tick on, as `src` switches on."""
    return R(bgate("Timer", src, seconds=seconds))


# Missiles. X (or R), held: one every tenth of a second, round the sixteen
# rails in turn, left and right by turns; each rail has its next one ready
# long before its turn comes again. Y (or G): all sixteen at once.
RIPPLE = 10.0
ripple_held = R(bgate("OR", P(pad("X / Square")), P(key("R"))))
clock = logic("pwm_generator", {"frequency": RIPPLE / len(MISSILES), "duty": 50.0},
              {"enable": ripple_held})
salvo = R(bgate("OR", P(pad("Y / Triangle", mode="Pulse")), P(key("G", mode="Pulse"))))
# The firing order: outboard and inboard, left and right by turns.
order = sorted(range(len(MISSILES)), key=lambda i: (MISSILES[i][4], MISSILES[i][5], i))
left_ = [i for i in order if MISSILES[i][4] > 0]
right_ = [i for i in order if MISSILES[i][4] < 0]
sequence = [x for pair in zip(left_, right_) for x in pair]
n = len(sequence)
for slot, i in enumerate(sequence):
    gate_, rocket, fuse, warhead, s, st = MISSILES[i]
    turn = T(gate("Between", (clock, "phase"), const((slot + 0.05) / n), const((slot + 1.0) / n)))
    go = R(bgate("OR", R(bgate("AND", pulse(turn), ripple_held)), salvo))
    release = R(bgate("AND", go, (gate_, "loaded")))
    b.link(gate_, "release", *release)
    b.link(rocket, "ignite", *release)          # lit as it goes: off the rail under its own power
    b.link(warhead, "detonate", fuse, "result")

# Flares: B (or F).
flare_press = R(bgate("OR", P(pad("B / Circle", mode="Pulse")), P(key("F", mode="Pulse"))))
for d_ in FLARES:
    b.link(d_, "fire", *flare_press)


# On the screen.
def hud(label, color, show_value, on=None, value=None):
    h = logic("hud_indicator", {"label": label, "color": color, "show_value": show_value})
    if on is not None:
        b.link(h, "on", *on)
    if value is not None:
        b.link(h, "value", *value)
    return h


def total(sources):
    run = add(sources[0], sources[1])
    for src in sources[2:]:
        run = add(run, src)
    return run


hud("SPD km/h", "#8cff9a", True, value=mul(v_fwd, 3.6))
hud("ALT m", "#8cff9a", True, value=agl)
hud("V/S m/s", "#8cff9a", True, value=vz)
hud("MSL", "#ffd040", True, value=total([(m_[0], "loaded") for m_ in MISSILES]))
hud("LOCK", "#ff3030", False, on=(SIGHT, "locked"))
hud("GUNS", "#ff8030", False, on=guns)
hud("NOSE TO AIM", "#80d0ff", False, on=follow_on)
hud("FLARES", "#d0d0d0", True, value=(FLARES[0], "left"))

# ---------------------------------------------------------------------------
# Checks: no two parts of different materials overlap, and everything that
# moves touches only what it should.


def world_box(p_):
    half = [0.0, 0.0, 0.0]
    for axis, size in zip((p_["x_axis"], p_["y_axis"], p_["z_axis"]), p_["size"]):
        for k in range(3):
            half[k] += abs(axis[k]) * size / 2.0
    return [p_["pos"][k] - half[k] for k in range(3)], [p_["pos"][k] + half[k] for k in range(3)]


def shown(p_):
    return not hidden(p_)


BOXES = None


def overlaps():
    boxes = [world_box(p_) for p_ in b.parts]
    found = []
    for i in range(len(b.parts)):
        if not shown(b.parts[i]):
            continue
        for j in range(i + 1, len(b.parts)):
            if not shown(b.parts[j]) or b.parts[i]["material"] == b.parts[j]["material"]:
                continue
            (l1, h1), (l2, h2) = boxes[i], boxes[j]
            if all(l1[k] < h2[k] - 1e-6 and l2[k] < h1[k] - 1e-6 for k in range(3)):
                found.append((i, b.parts[i]["type"], j, b.parts[j]["type"]))
    return found


def touching(i):
    lo, hi = world_box(b.parts[i])
    out = []
    for j, p_ in enumerate(b.parts):
        if j == i or not shown(p_):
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
            if j in seen or j in stop:
                continue
            seen.add(j)
            queue.append(j)
    return seen


def piece_box(i, piece):
    """The world box of a servo's or motor's base (3/4 at -Y) or top (1/4 at +Y)."""
    p_ = b.parts[i]
    lo, hi = world_box(p_)
    y = p_["y_axis"]
    k = max(range(3), key=lambda n: abs(y[n]))
    length = hi[k] - lo[k]
    lo, hi = list(lo), list(hi)
    at_high = y[k] > 0          # the +Y end is the high side
    if piece == "top":
        if at_high:
            lo[k] = hi[k] - length * 0.25
        else:
            hi[k] = lo[k] + length * 0.25
    elif at_high:
        hi[k] = lo[k] + length * 0.75
    else:
        lo[k] = hi[k] - length * 0.75
    return lo, hi


def touches_box(j, bx):
    lo, hi = bx
    l2, h2 = world_box(b.parts[j])
    return all(lo[k] <= h2[k] + 0.001 and l2[k] <= hi[k] + 0.001 for k in range(3))


bad = overlaps()
assert not bad, bad
# Each joint: what touches its turning end must not touch its base, and
# the other way round.
for joint in (SERVO_PITCH, SERVO_ROLL, ROTOR_MOTOR, TAIL_MOTOR, TURRET_YAW, TURRET_PITCH):
    tops = [j for j in touching(joint) if touches_box(j, piece_box(joint, "top"))]
    bases = [j for j in touching(joint) if touches_box(j, piece_box(joint, "base"))]
    assert tops and bases, (joint, b.parts[joint]["type"], tops, bases)
    assert not set(tops) & set(bases), (joint, set(tops) & set(bases))
# The rotor, the tail rotor and the turret's cannons are welded only to
# their own side of their joints.
rotor_body = welded_to(ROTOR, {ROTOR_MOTOR})
assert all(b.parts[j]["type"] != "servo" for j in rotor_body), rotor_body
assert ROTOR_MOTOR in touching(ROTOR)
tail_body = welded_to(TAIL_ROTOR, {TAIL_MOTOR})
assert all(j == TAIL_ROTOR or b.parts[j]["material"] != ARMOUR for j in tail_body), \
    [b.parts[j]["type"] for j in tail_body]
chin_body = welded_to(CHIN[0], {TURRET_PITCH})
assert all(b.parts[j]["material"] != ARMOUR and b.parts[j]["type"] != "servo" for j in chin_body), \
    [(j, b.parts[j]["type"]) for j in chin_body]
# A missile touches nothing but its own gate's front.
for (gate_, rocket, fuse, warhead, s, st) in MISSILES:
    missile = welded_to(rocket, {gate_})
    assert len(missile) == 6, [(j, b.parts[j]["type"]) for j in missile]
    assert gate_ in touching(rocket)


def main():
    b.write(OUT)
    names = {"seat": SEAT, "rotor": ROTOR, "rotor_motor": ROTOR_MOTOR, "tail_rotor": TAIL_ROTOR,
             "tail_motor": TAIL_MOTOR, "servo_pitch": SERVO_PITCH, "servo_roll": SERVO_ROLL,
             "turret_yaw": TURRET_YAW, "turret_pitch": TURRET_PITCH, "att": ATT, "speed": SPEED, "alt": ALT,
             "dist": DIST, "sight": SIGHT, "flares_L": FLARES[0],
             "g_collective": collective[0], "g_tail": tail_pitch[0], "g_vz": vz[0],
             "g_pitch_want": pitch_want[0], "g_roll_want": roll_want[0], "g_r_want": r_want[0],
             "g_airborne": airborne[0], "g_flying": flying[0], "g_guns": guns[0]}
    for i, g in enumerate(GUNS):
        names["gun_%d" % i] = g
    for i, (gate_, rocket, fuse, warhead, s, st) in enumerate(MISSILES):
        names["mgate_%d" % i] = gate_
        names["missile_%d" % i] = rocket
    with open(os.path.join(HERE, "apache.names.json"), "w") as f:
        json.dump(names, f)
    print("parts %d (logic %d) | %.2f t, ballast %.0f kg at %.1f m | centre of mass %.2f m back (mast %.2f), "
          "%.2f m up, %.3f m off | missile %.1f kg, rocket %.0f N" % (
              len(b.parts), _logic_slot[0], MASS / 1000.0, BALLAST_KG, BALLAST_AT, CG_A, A_MAST, CG_H,
              (CGZ - ZC) / M, MISSILE_KG, M_THRUST))


if __name__ == "__main__":
    main()
