"""Writes the Wolf: a four-legged walking war machine, built of the game's
parts, that trots on its legs and carries twenty guns and thirty missiles.

    python3 tools/make_wolf.py [out.json]      (default saves/Wolf.json)

One metre is 4 cells. Up is +Y and the ground is y 0; the snout points
along +X (east). Its left is -Z.

How it walks:
- Four legs, each a thigh on a hip servo and a shin on a knee servo, with a
  round paw; the front knees bend back like elbows, the hind ones forward.
  It stands with each thigh 30 degrees off the vertical and the knee bent
  60, its back about 3.75 m up.
- It trots: a clock (a PWM generator's phase) runs 1.4 strides a second
  while you ask it to move, and the diagonal pairs of legs take turns. Down,
  a foot sweeps back at a steady rate; up, it swings forward on a cubic that
  lands it moving back at that same rate (so it doesn't stamp), lifted
  gently on a smooth hump. The leg lengthens as it swings off the vertical
  (1/cos), so the body rides level instead of bobbing.
- The stick sets the stride (up to 22 degrees each way, about 4 m/s); it
  lengthens gently, at 6 degrees a second, so it speeds up and slows down
  smoothly, and when the stride has died away it stops with every foot down.
  Turning lengthens the stride on one side and shortens it on the other; on
  the spot the two sides step opposite ways and it spins round.
- All of this is open loop, and was tuned in tools/wolf_test.gd: faster
  strides, higher steps and feedback from the attitude sensor all made it
  less steady, not more (the servos are stiff, and the legs a ton each).

How it fights (20 guns, 30 missiles):
- A turret on its back, on a servo that turns it right round and a servo
  that lifts it, follows your aim: two heavy cannons (5 m explosive rounds,
  four a second) and four guns.
- Two cannons in the jaws, four guns under the chin and four along the top
  of each missile pod, all firing where you aim when it is within their
  cone (the turret's turns to it).
- Thirty missiles, fifteen in a pod on each shoulder, each on a reload gate
  that makes a fresh one as soon as the last has cleared the rail. They go
  for a target near your aim, or fly to your crosshair. Ripple them ten a
  second, or salvo all thirty, again and again. Flares off the tail.

Controls (controller; keys in brackets):
    left stick        walk and turn (W S A D)
    aim (right stick, or the mouse): the turret, the guns and the missiles go there
    A                 guns, held (left mouse)
    X                 missiles, held: ten a second (R)
    Y                 salvo: all thirty missiles (G)
    B                 flares (F)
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
OUT = ARGS[0] if ARGS else os.path.join(HERE, "..", "saves", "Wolf.json")


def tune(name, default):
    """A tuning number; WOLF_<NAME> in the environment overrides it, for
    trying others in tools/wolf_test.gd."""
    v = os.environ.get("WOLF_" + name)
    return float(v) if v not in (None, "") else default


STEEL_GREY = "#3d4248"
DARK_GREY = "#26292e"
GUNMETAL = "#2e3135"
DARK = "#16171a"
METAL = "#5a5f63"
GLASS = "#6f8894"
EYE_RED = "#ff2a20"
ARMOUR = "cobalt_titanium"   # the game's strongest material, and light
LIMB = "kevlar"              # the legs: strong, and heavy enough to keep the joints stiff
JOINT = "titanium"

b = Build("Wolf", pad_width=512)
M = 4.0                  # cells per metre
XN = 300.0               # the snout's tip
ZC = 256.0               # the centreline
SIDES = (1, -1)          # +1 the left side (-Z), -1 the right (+Z)
FWD, AFT = [1, 0, 0], [-1, 0, 0]
LEFT, RIGHT = [0, 0, -1], [0, 0, 1]
UP, DOWN = [0, 1, 0], [0, -1, 0]
IDENTITY = ([1, 0, 0], [0, 1, 0], [0, 0, 1])
NOSE_AXES = ([0, 0, 1], [0, 1, 0], [-1, 0, 0])     # own -Z forward, Y up (sensors, seekers, guns)


def snap(v):
    return round(v * 200.0) / 200.0


def box(a0, a1, w0, w1, h0, h1):
    """a0 to a1 metres back from the snout, w0 to w1 out to the left, h0 to h1 up."""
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


def blk(bx, color=STEEL_GREY, **kw):
    return part("block", bx, IDENTITY, color, **kw)


# ---------------------------------------------------------------------------
# The legs, built straight down; spawned, the servos bend them to stand.
# Each leg: a hip servo on the body's flank turning the thigh fore and aft,
# a knee servo on the thigh's outside turning the shin, a round paw.
L_THIGH = 1.5            # hip axis to knee axis
L_SHIN = 1.5             # knee axis to the paw's middle
R_PAW = 0.25
H_KNEE = R_PAW + L_SHIN
H_HIP = H_KNEE + L_THIGH
A_HIPS = {"front": 2.05, "rear": 5.45}   # metres back from the snout
W_BODY = 0.95            # the body's half width at the hips
SERVO_SET = {"default_angle": 0.0, "positive_angle": 90.0, "negative_angle": -90.0,
             "speed": tune("SERVO_SPEED", 600.0), "easing": tune("SERVO_EASE", 20000.0),
             "max_torque": tune("SERVO_TORQUE", 800000.0), "when_idle": "Hold position"}

# Body: the torso the legs hang from.
BODY_LO, BODY_HI = H_HIP - 0.40, H_HIP + 0.90
A_BODY = (1.70, 6.40)
BODY = blk(box(A_BODY[0], A_BODY[1], -W_BODY, W_BODY, BODY_LO, BODY_HI))

LEGS = []
for end in ("front", "rear"):
    a = A_HIPS[end]
    for s in SIDES:
        name = ("L" if s > 0 else "R") + ("F" if end == "front" else "H")
        hip = part("servo", sbox(s, W_BODY, W_BODY + 0.40, a - 0.225, a + 0.225, H_HIP - 0.225, H_HIP + 0.225),
                   axes_from(FWD, side(s)), METAL, material=JOINT, settings=dict(SERVO_SET))
        w_thigh = (W_BODY + 0.40, W_BODY + 0.75)
        thigh = part("block", sbox(s, *w_thigh, a - 0.25, a + 0.25, H_KNEE - 0.22, H_HIP + 0.22), IDENTITY,
                     STEEL_GREY, material=LIMB)
        w_knee = (w_thigh[1], w_thigh[1] + 0.40)
        knee = part("servo", sbox(s, *w_knee, a - 0.20, a + 0.20, H_KNEE - 0.20, H_KNEE + 0.20),
                    axes_from(FWD, side(s)), METAL, material=JOINT, settings=dict(SERVO_SET))
        w_shin = (w_knee[1], w_knee[1] + 0.30)
        shin = part("block", sbox(s, *w_shin, a - 0.20, a + 0.20, 2 * R_PAW, H_KNEE + 0.20), IDENTITY,
                    STEEL_GREY, material=LIMB)
        w_mid = (w_shin[0] + w_shin[1]) / 2
        paw = part("sphere", sbox(s, w_mid - R_PAW, w_mid + R_PAW, a - R_PAW, a + R_PAW, 0.0, 2 * R_PAW), IDENTITY,
                   DARK, material=ARMOUR)
        LEGS.append({"name": name, "s": s, "front": end == "front", "hip": hip, "knee": knee, "thigh": thigh,
                     "shin": shin, "paw": paw})

TOP = BODY_HI


def wedge(bx, full_a, full_b, color=STEEL_GREY, **kw):
    kw.setdefault("material", ARMOUR)
    return b.wedge(bx, full_a, full_b, color, **kw)


# The shoulders and haunches: plates over the hips, clear of the thighs as
# they swing (their corners reach 0.33 m round the hip). The front ones
# carry the missile pods.
for s in SIDES:
    blk(sbox(s, W_BODY, 1.85, 1.85, 3.80, 3.65, 3.85), DARK_GREY)
    blk(sbox(s, W_BODY, 1.85, 5.20, 6.20, 3.65, 3.85), DARK_GREY)
    wedge(sbox(s, W_BODY, 1.85, 5.20, 6.20, 3.85, TOP), DOWN, side(-s))            # the haunch, rounded off
# The chest, deep under the front; the neck; a mane over the withers.
blk(box(A_BODY[0], 2.60, -0.70, 0.70, BODY_LO - 0.30, BODY_LO), DARK_GREY)
wedge(box(2.60, 3.30, -0.70, 0.70, BODY_LO - 0.30, BODY_LO), UP, FWD, DARK_GREY)
blk(box(1.45, A_BODY[0], -0.60, 0.60, 3.15, TOP))
wedge(box(1.50, 2.20, -0.45, 0.45, TOP, TOP + 0.30), DOWN, AFT, DARK_GREY)

# The head, with the cockpit in it: you sit behind the snout under a canopy
# of acrylic, the wolf's brow.
HEAD = (0.45, 1.45)
blk(box(HEAD[0], HEAD[1], -0.55, 0.55, 3.00, 3.25))                                # the floor
for s in SIDES:
    blk(sbox(s, 0.40, 0.55, HEAD[0], HEAD[1], 3.25, 4.05))                         # the cheeks
    part("block", sbox(s, 0.50, 0.55, 0.75, HEAD[1], 4.05, 4.65), IDENTITY, GLASS, material="acrylic")
    part("light_panel", sbox(s, 0.55, 0.57, 0.50, 0.80, 3.83, 3.95), axes_from(FWD, side(s)), EYE_RED,
         material="plastic", settings={"color": EYE_RED, "brightness": 0.6})       # the eyes
blk(box(HEAD[0], 0.55, -0.40, 0.40, 3.25, 3.75))                                   # the dash
wedge(box(HEAD[0], 0.75, -0.40, 0.40, 3.75, 4.65), DOWN, AFT, GLASS, material="acrylic")   # the windscreen
part("block", box(0.75, HEAD[1], -0.55, 0.55, 4.65, 4.70), IDENTITY, GLASS, material="acrylic")  # the roof
blk(box(HEAD[1], 1.50, -0.55, 0.55, TOP, 4.70))                                    # the back of the canopy
SEAT = part("seat", box(0.76, 1.44, -0.35, 0.35, 3.25, 3.93), axes_from(RIGHT, UP), DARK, material="foam",
            settings={"g_proof": True})
for s in SIDES:
    wedge(sbox(s, 0.15, 0.40, 1.05, 1.35, 4.70, 5.15), DOWN, AFT)                  # the ears
# The snout: the upper jaw, the nose, the lower jaw, fangs; in the mouth,
# the two jaw cannons.
blk(box(0.05, HEAD[0], -0.32, 0.32, 3.40, 3.75))
wedge(box(0.05, HEAD[0], -0.32, 0.32, 3.75, 3.95), DOWN, AFT)
blk(box(0.00, 0.05, -0.18, 0.18, 3.55, 3.75), DARK)
blk(box(0.10, HEAD[0], -0.28, 0.28, 3.05, 3.25))
for s in SIDES:
    wedge(sbox(s, 0.22, 0.28, 0.08, 0.16, 3.30, 3.40), UP, side(s), "#d8d8d0")     # fangs
SIGHT = part("seeker", box(0.10, 0.20, -0.05, 0.05, 3.95, 4.05), NOSE_AXES, DARK, material="plastic",
             settings={"looks_for": "Air, then ground", "range": 6000.0, "cone": 6.0, "all_round": 0.0,
                       "steer": "Never", "turn_g": 0.0, "delay": 0.0, "fuse": 0.0, "spread": False,
                       "guide": "Your aim (the crosshair)"})

# The tail, rising a little.
blk(box(A_BODY[1], 7.20, -0.22, 0.22, 3.85, TOP))
blk(box(7.20, 8.00, -0.18, 0.18, 3.95, 4.25))
blk(box(8.00, 8.70, -0.14, 0.14, 4.05, 4.35))
wedge(box(8.70, 9.10, -0.14, 0.14, 4.05, 4.35), DOWN, FWD)
FLARES = []
for s in SIDES:
    FLARES.append(part("countermeasures", sbox(s, 0.22, 0.42, 6.45, 6.85, 3.88, 4.10), IDENTITY, DARK_GREY,
                       material="steel", settings={"kind": "Flares", "salvo": 6.0, "gap": 0.08, "load": 60.0}))

ATT = part("attitude_sensor", box(4.0, 4.1, -0.05, 0.05, TOP, TOP + 0.10), NOSE_AXES, DARK, material="plastic")
SPEED = part("speed_sensor", box(4.1, 4.2, -0.05, 0.05, TOP, TOP + 0.10), NOSE_AXES, DARK, material="plastic")

# ---------------------------------------------------------------------------
# Weapons.
GUNS = []
MG = {"fire_rate": 25.0, "range": 2500.0, "unlimited_ammo": True, "cone": 40.0, "trigger": "Fire input only",
      "round_blast": 0.5}
JAW = {"fire_rate": 8.0, "range": 3000.0, "unlimited_ammo": True, "cone": 30.0, "trigger": "Fire input only",
       "round_blast": 3.0}
CANNON = {"fire_rate": 4.0, "range": 4000.0, "unlimited_ammo": True, "cone": 20.0, "trigger": "Fire input only",
          "round_blast": 5.0}

# The jaw cannons, in the mouth.
for (w0, w1) in ((0.05, 0.17), (-0.17, -0.05)):
    GUNS.append(part("hitscan_gun", box(-0.15, HEAD[0], w0, w1, 3.27, 3.38), NOSE_AXES, GUNMETAL, material="steel",
                     settings=dict(JAW)))
# The chin guns: four long barrels under the jaw.
for (w0, w1) in ((0.10, 0.22), (0.30, 0.42), (-0.22, -0.10), (-0.42, -0.30)):
    GUNS.append(part("hitscan_gun", box(-0.05, A_BODY[0], w0, w1, 2.80, 2.92), NOSE_AXES, GUNMETAL, material="steel",
                     settings=dict(MG)))
# The shoulder guns: four along the top of each missile pod.

# The turret on the back: a servo turning it round on a pedestal, a servo
# across lifting the cradle, on the cradle two heavy cannons and four guns.
TUR_A = 4.90
blk(box(TUR_A - 0.35, TUR_A + 0.35, -0.35, 0.35, TOP, 4.75), DARK_GREY)            # the pedestal
TURRET_YAW = part("servo", box(TUR_A - 0.25, TUR_A + 0.25, -0.25, 0.25, 4.75, 5.10), axes_from(FWD, UP), METAL,
                  material=JOINT, settings={"default_angle": 0.0, "positive_angle": 180.0, "negative_angle": -180.0,
                                            "speed": 120.0, "easing": 600.0, "max_torque": 300000.0,
                                            "when_idle": "Return to default angle"})
blk(box(TUR_A - 0.60, TUR_A + 0.60, -0.60, 0.60, 5.10, 5.30))                       # the turret's floor
for s in SIDES:
    blk(sbox(s, 0.45 if s > 0 else 0.46, 0.60, TUR_A - 0.25, TUR_A + 0.25, 5.30, 5.72), DARK_GREY)   # cheeks
TURRET_PITCH = part("servo", box(TUR_A - 0.15, TUR_A + 0.15, 0.05, 0.45, 5.40, 5.70), axes_from(FWD, RIGHT),
                    METAL, material=JOINT,
                    settings={"default_angle": 0.0, "positive_angle": 35.0, "negative_angle": -8.0,
                              "speed": 90.0, "easing": 600.0, "max_torque": 300000.0,
                              "when_idle": "Return to default angle"})
CRADLE = blk(box(TUR_A - 0.35, TUR_A + 0.35, -0.44, 0.05, 5.36, 5.75), GUNMETAL)
blk(box(TUR_A - 0.50, TUR_A + 0.35, -0.44, 0.44, 5.75, 5.95), GUNMETAL)
CANNONS = []
for (w0, w1) in ((0.17, 0.33), (-0.33, -0.17)):
    CANNONS.append(part("hitscan_gun", box(2.00, TUR_A - 0.50, w0, w1, 5.77, 5.93), NOSE_AXES, GUNMETAL,
                        material="steel", settings=dict(CANNON)))
for w0 in (-0.40, -0.26):
    for h0 in (5.42, 5.56):
        GUNS.append(part("hitscan_gun", box(3.55, TUR_A - 0.35, w0, w0 + 0.10, h0, h0 + 0.10), NOSE_AXES, GUNMETAL,
                         material="steel", settings=dict(MG)))
GUNS += CANNONS

# The missile pods on the shoulders: fifteen each, five across in three
# rows, each 1 cm clear of the pod and its neighbours, touching only the
# front of its own reload gate.
M_LEN = 1.60
M_NOSE = 1.95
M_TAIL = M_NOSE + M_LEN
GATE_A = (M_TAIL, M_TAIL + 0.12)
PLATE_A = (GATE_A[1], GATE_A[1] + 0.10)
ROWS = [(4.20, 4.36), (4.42, 4.58), (4.64, 4.80)]
BEAM_H = (4.835, 4.915)
COLS = [0.72, 0.94, 1.16, 1.38, 1.60]
POD_W = (0.68, 1.80)
BLAST = 10.0
SEEK = {"looks_for": "Air, then ground", "range": 6000.0, "cone": 6.0, "all_round": 0.0,
        "steer": "When let go", "turn_g": 30.0, "delay": 0.25, "fuse": 4.0, "spread": True,
        "guide": "Your aim (the crosshair)"}
MAT_M = "aluminum"
MISSILES = []          # (gate, rocket, fuse, warhead, side, column, row)
MISSILE_PARTS = []
for s in SIDES:
    blk(sbox(s, POD_W[0], POD_W[1], M_NOSE + 0.20, PLATE_A[1], BEAM_H[0], BEAM_H[1]), DARK_GREY)   # the rail beam
    blk(sbox(s, POD_W[0], POD_W[1], PLATE_A[0], PLATE_A[1], ROWS[0][0], BEAM_H[0]), DARK_GREY)     # the back plate
    blk(sbox(s, POD_W[0], W_BODY, PLATE_A[0], PLATE_A[1], TOP, ROWS[0][0]), DARK_GREY)             # its feet
    blk(sbox(s, W_BODY, POD_W[1], PLATE_A[0], PLATE_A[1], 3.85, ROWS[0][0]), DARK_GREY)
    for ci, c0 in enumerate(COLS):
        for ri, (r0, r1) in enumerate(ROWS):
            w0, w1 = c0, c0 + 0.16
            first = len(b.parts)
            t = M_NOSE
            b.along("cone", sbox(s, w0, w1, t, t + 0.18, r0, r1), FWD, DARK_GREY, material=MAT_M)
            warhead = part("explosive_block", sbox(s, w0, w1, t + 0.18, t + 0.40, r0, r1), IDENTITY, EYE_RED,
                           material=MAT_M, settings={"blast_radius": BLAST})
            seek = part("seeker", sbox(s, w0, w1, t + 0.40, t + 0.47, r0, r1), NOSE_AXES, DARK, material=MAT_M,
                        settings=dict(SEEK))
            det = part("impact_detector", sbox(s, w0, w1, t + 0.47, t + 0.54, r0, r1), IDENTITY, DARK_GREY,
                       material=MAT_M, settings={"threshold": 150.0, "pulse": 0.2})
            fuse = part("boolean_gate", sbox(s, w0, w1, t + 0.54, t + 0.59, r0, r1), IDENTITY, DARK_GREY,
                        material=MAT_M, settings={"operation": "OR", "seconds": 1.0, "visible_after_spawn": True},
                        links={"a": {"part": det, "output": "triggered"}, "b": {"part": seek, "output": "near"}})
            rocket = part("solid_rocket", sbox(s, w0, w1, t + 0.59, M_TAIL, r0, r1), NOSE_AXES, METAL,
                          material=MAT_M, settings={"thrust": 0.0, "burn_time": 2.2, "ideal": False})
            if not MISSILE_PARTS:
                MISSILE_PARTS = list(range(first, len(b.parts)))
            gate_ = part("reload_gate", sbox(s, w0, w1, GATE_A[0], GATE_A[1], r0, r1),
                         ([0, 0, 1], [1, 0, 0], [0, 1, 0]), "#d8b020", material="steel",
                         settings={"reload_time": 0.0, "reloads": 0.0, "safe_time": 0.4, "push_speed": 20.0})
            MISSILES.append((gate_, rocket, fuse, warhead, s, ci, ri))
    for c0 in (0.74, 1.00, 1.36, 1.62):
        GUNS.append(part("hitscan_gun", sbox(s, c0, c0 + 0.12, 1.40, 2.40, BEAM_H[1], BEAM_H[1] + 0.12), NOSE_AXES,
                         GUNMETAL, material="steel", settings=dict(MG)))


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


MISSILE_KG = weigh(MISSILE_PARTS)
M_THRUST = round(25.0 * 9.81 * MISSILE_KG, -1)
for m_ in MISSILES:
    b.parts[m_[1]]["settings"]["thrust"] = M_THRUST

# Ballast: a tungsten plate under the belly, where it puts the body's centre
# of mass midway between the hips (so each leg carries its share).
LEG_SET = {leg[k] for leg in LEGS for k in ("thigh", "knee", "shin", "paw")}
BODY_KG = tune("BODY_KG", 10000.0)       # the body, all but the legs below the hips
A_MID = (A_HIPS["front"] + A_HIPS["rear"]) / 2


def ballast():
    upper = [i for i in range(len(b.parts)) if i not in LEG_SET]
    (cx, cy, cz), m = centre(upper)
    need = max(BODY_KG - m, 300.0)
    a_body = (XN - cx) / M
    at = A_MID + m * (A_MID - a_body) / need
    hw, th = 0.60, 0.10
    length = need / (DENSITY["tungsten"] * 2 * hw * th)
    a0 = round((at - length / 2) * 400) / 400
    a1 = round((at + length / 2) * 400) / 400
    assert 3.35 <= a0 and a1 <= 6.30, (a0, a1, need)
    return blk(box(a0, a1, -hw, hw, BODY_LO - th, BODY_LO), DARK, material="tungsten"), need, at


BALLAST, BALLAST_KG, BALLAST_AT = ballast()


# ---------------------------------------------------------------------------
# Logic: weightless and hidden once spawned, in rows on the pad's floor.
_logic_slot = [0]


def logic(ptype, settings, links=None):
    n = _logic_slot[0]
    _logic_slot[0] += 1
    col, row = n % 24, n // 24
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


def subk(a, k):
    return R(gate("Subtract", a, value=k))


def mul(a, k):
    return R(gate("Multiply", a, value=k))


def mulv(a, b_):
    return R(gate("Multiply", a, b_))


def select(cond, yes, no):
    return R(gate("Select", cond, yes, no))


def total(sources):
    run = add(sources[0], sources[1])
    for src in sources[2:]:
        run = add(run, src)
    return run


# ---------------------------------------------------------------------------
# Walking. A clock (a PWM generator's phase, 0 to 1 each stride) runs while
# it steps. Each leg reads it a share of a stride on: the diagonal pairs
# half a stride apart, a trot. For the first 55% of its stride a leg is down
# and sweeps back; for the rest it lifts and swings forward.
ALPHA = tune("ALPHA", 30.0)          # standing: thigh this far off vertical, knee bent twice that
F_TROT = tune("F_TROT", 1.4)         # strides a second
DUTY = tune("DUTY", 0.55)            # the share of a stride each foot is down
A_MAX = tune("A_MAX", 22.0)          # degrees of hip swing each way, full stick
A_RATE = tune("A_RATE", 6.0)         # deg/s: how fast the stride may lengthen (so it speeds up gently)
A_TURN = tune("A_TURN", 10.0)        # at most this much more on one side, less on the other, to turn
LIFT = tune("LIFT", 12.0)            # extra knee bend at the top of a swing (the paw comes up about 0.2 m)
RAMP = tune("RAMP", 3.0)             # 1/s: how fast the stepping eases in and out
# Knee unbent per degree squared of swing: the leg, 2 L cos(a), must be
# 1/cos(swing) longer at the ends of the stride (about swing^2 / 2 more).
LEVEL = tune("LEVEL", math.pi / 180.0 / math.tan(math.radians(ALPHA)))
TROT = {"LF": 0.0, "RH": 0.0, "RF": 0.5, "LH": 0.5}


def smooth(target, rate, lo, hi):
    """`target` followed with a lag of 1/rate seconds (a PID that integrates
    toward it, fed back its own output)."""
    p_ = pid(target, None, 0.0, rate, 0.0, lo, hi)
    b.link(p_, "measurement", p_, "output")
    return O(p_)


def limited(target, rate, lo, hi, k=4.0):
    """`target` followed at no more than `rate` a second (closing in at k
    times the gap, nearer it)."""
    p_ = pid(None, const(0.0), 0.0, 1.0, 0.0, lo, hi)
    step = clamp(mul(sub(target, O(p_)), k), -rate, rate)
    b.link(p_, "setpoint", *step)
    return O(p_)


stick_fwd = clamp(add(V(pad("Left stick Y (up +)")), V(key("W", "S"))), -1.0, 1.0)
stick_turn = clamp(add(V(pad("Left stick X (right +)")), V(key("D", "A"))), -1.0, 1.0)
asked = R(bgate("OR", T(gate("Compare", R(gate("Absolute value", stick_fwd)), value=0.05)),
                T(gate("Compare", R(gate("Absolute value", stick_turn)), value=0.05))))
v_fwd = (SPEED, "forward")

# Stride: the hips swing this far each way, lengthening gently (so it
# speeds up gently) and shortening as you let go.
amp = limited(mul(stick_fwd, A_MAX), A_RATE, -A_MAX, A_MAX)
# Turning: longer strides on one side, shorter (or backward) on the other.
steer = limited(mul(stick_turn, A_TURN), 30.0, -A_TURN, A_TURN)
amp_side = {1: clamp(add(amp, steer), -A_MAX, A_MAX), -1: clamp(sub(amp, steer), -A_MAX, A_MAX)}
# How much it is stepping, 0 to 1: up as you push; it keeps stepping until
# the stride has died away, then stops with every foot down.
striding = R(bgate("OR", asked, R(bgate("OR", T(gate("Compare", R(gate("Absolute value", amp)), value=1.0)),
                                            T(gate("Compare", R(gate("Absolute value", steer)), value=1.0))))))
stepping = smooth(select(striding, const(1.0), const(0.0)), RAMP, 0.0, 1.0)
moving = T(gate("Compare", stepping, value=0.02))
CLOCK = logic("pwm_generator", {"frequency": F_TROT, "duty": 50.0}, {"enable": moving})
phase = (CLOCK, "phase")
lift_on = mul(stepping, LIFT)

for leg in LEGS:
    s, kd = leg["s"], (1.0 if leg["front"] else -1.0)   # kd: which way the knee bends
    sign = -1.0 if s > 0 else 1.0          # a left servo turns the foot back for a positive angle
    p_i = R(gate("Modulo", addk(phase, TROT[leg["name"]]), value=1.0))
    down = T(gate("Compare", const(DUTY), p_i))
    sw = clamp(R(gate("Map range", p_i, const(DUTY), const(1.0))), 0.0, 1.0)   # 0 to 1 through the swing
    s2 = mulv(sw, sw)
    s3 = mulv(s2, sw)
    # Down, the foot sweeps back at a steady rate, +1 to -1. In the air it
    # swings forward on a cubic that leaves and lands at that same rate, so
    # it meets the ground standing still on it, not stamping.
    k_ = (1.0 - DUTY) / DUTY
    swing = addk(add(add(mul(s3, -4.0 - 4.0 * k_), mul(s2, 6.0 + 6.0 * k_)), mul(sw, -2.0 * k_)), -1.0)
    tri = select(down, addk(mul(p_i, -2.0 / DUTY), 1.0), swing)
    # And it lifts and sets down gently: 16 s^2 (1 - s)^2, 1 at mid-swing.
    q_ = sub(sw, s2)
    bump = mul(mulv(q_, q_), 16.0)
    swing_fwd = mulv(tri, amp_side[s])
    # The leg lengthens as it swings off the vertical (1/cos), so the hip
    # rides level through the stride instead of being thrown up mid-step.
    level = mul(mulv(swing_fwd, swing_fwd), -LEVEL)
    flex = add(mulv(bump, lift_on), level)                     # more knee bend: a shorter leg
    # The knee bends 2 alpha + flex; the hip takes half that back, so the
    # paw stays under the line the leg swings on.
    knee = mul(addk(flex, 2 * ALPHA), sign * kd)
    hip = mul(add(swing_fwd, mul(addk(mul(flex, 0.5), ALPHA), -kd)), sign)
    b.link(leg["knee"], "angle", *knee)
    b.link(leg["hip"], "angle", *hip)
    leg["g_hip"], leg["g_knee"] = hip[0], knee[0]


# ---------------------------------------------------------------------------
# Weapons.
# The turret follows the aim: round to its bearing, and up or down to it
# (a little lower than your eye's line, the cannons sitting above it).
GUNS_ABOVE_EYE = 1.9
TURN_SIGN, LIFT_SIGN = tune("TURN_SIGN", -1.0), tune("LIFT_SIGN", 1.0)
b.link(TURRET_YAW, "angle", *clamp(mul((SEAT, "aim_right"), TURN_SIGN), -179.0, 179.0))
range_m = R(gate("Max", (SEAT, "aim_distance"), value=5.0))
drop = R(gate("Divide", const(-57.3 * GUNS_ABOVE_EYE), range_m))
gun_up = clamp(add((SEAT, "aim_up"), drop), -8.0, 35.0)
b.link(TURRET_PITCH, "angle", *mul(gun_up, LIFT_SIGN))

# Guns: A (or the left mouse button), held: all twenty.
guns = R(bgate("OR", P(pad("A / Cross")), P(mouse("Left"))))
for g in GUNS:
    b.link(g, "fire", *guns)


def pulse(src, seconds=0.004):
    """One tick on, as `src` switches on."""
    return R(bgate("Timer", src, seconds=seconds))


# Missiles. X (or R), held: ten a second, round the thirty rails in turn,
# left and right by turns; each rail has its next one ready long before its
# turn comes again. Y (or G): all thirty at once.
RIPPLE = 10.0
ripple_held = R(bgate("OR", P(pad("X / Square")), P(key("R"))))
ripple_clock = logic("pwm_generator", {"frequency": RIPPLE / len(MISSILES), "duty": 50.0}, {"enable": ripple_held})
salvo = R(bgate("OR", P(pad("Y / Triangle", mode="Pulse")), P(key("G", mode="Pulse"))))
order = sorted(range(len(MISSILES)), key=lambda i: (MISSILES[i][6], MISSILES[i][5], i))   # top row first, inboard out
left_ = [i for i in order if MISSILES[i][4] > 0]
right_ = [i for i in order if MISSILES[i][4] < 0]
sequence = [x for pair in zip(left_, right_) for x in pair]
n_ = len(sequence)
for slot, i in enumerate(sequence):
    gate_, rocket, fuse, warhead = MISSILES[i][:4]
    turn = T(gate("Between", (ripple_clock, "phase"), const((slot + 0.05) / n_), const((slot + 1.0) / n_)))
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


hud("SPD km/h", "#8cff9a", True, value=mul(v_fwd, 3.6))
hud("MSL", "#ffd040", True, value=total([(m_[0], "loaded") for m_ in MISSILES]))
hud("LOCK", "#ff3030", False, on=(SIGHT, "locked"))
hud("GUNS", "#ff8030", False, on=guns)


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
    at_high = y[k] > 0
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


JOINTS = [leg[k] for leg in LEGS for k in ("hip", "knee")] + [TURRET_YAW, TURRET_PITCH]
bad = overlaps()
assert not bad, bad
for joint in JOINTS:
    tops = [j for j in touching(joint) if touches_box(j, piece_box(joint, "top"))]
    bases = [j for j in touching(joint) if touches_box(j, piece_box(joint, "base"))]
    assert tops and bases, (joint, b.parts[joint]["type"], tops, bases)
    assert not set(tops) & set(bases), (joint, set(tops) & set(bases))
for leg in LEGS:
    lower = welded_to(leg["shin"], {leg["knee"]})
    assert lower == {leg["shin"], leg["paw"]}, (leg["name"], lower)
    upper = welded_to(leg["thigh"], {leg["hip"], leg["knee"]})
    assert upper == {leg["thigh"]}, (leg["name"], upper)

# The turret's cradle is welded only to its side of the pitch servo; a
# missile touches nothing but its own gate's front.
cradle = welded_to(CRADLE, {TURRET_PITCH})
assert all(b.parts[j]["type"] in ("block", "hitscan_gun") for j in cradle), [b.parts[j]["type"] for j in cradle]
turret = welded_to(TURRET_PITCH, {TURRET_YAW, CRADLE}) - {TURRET_PITCH}
for m_ in MISSILES:
    missile = welded_to(m_[1], {m_[0]})
    assert len(missile) == 6, [(j, b.parts[j]["type"]) for j in missile]
    assert m_[0] in touching(m_[1])

MASS = weigh(range(len(b.parts)))
LEG_KG = weigh([LEGS[0][k] for k in ("hip", "thigh", "knee", "shin", "paw")])


def main():
    b.write(OUT)
    names = {"seat": SEAT, "att": ATT, "speed": SPEED, "body": BODY, "turret_yaw": TURRET_YAW,
             "turret_pitch": TURRET_PITCH, "sight": SIGHT, "cannon_0": CANNONS[0],
             "g_amp": amp[0], "g_steer": steer[0], "g_stepping": stepping[0], "clock": CLOCK,
             "g_guns": guns[0], "flares_L": FLARES[0]}
    for i, g in enumerate(GUNS):
        names["gun_%d" % i] = g
    for i, m_ in enumerate(MISSILES):
        names["mgate_%d" % i] = m_[0]
        names["missile_%d" % i] = m_[1]
    for leg in LEGS:
        for k in ("hip", "knee", "paw"):
            names["%s_%s" % (leg["name"], k)] = leg[k]
        names["g_hip_" + leg["name"]] = leg["g_hip"]
        names["g_knee_" + leg["name"]] = leg["g_knee"]
    with open(os.path.join(HERE, "wolf.names.json"), "w") as f:
        json.dump(names, f)
    (cx, cy, cz), _m = centre(range(len(b.parts)))
    print("parts %d (logic %d) | %.2f t, a leg %.0f kg, ballast %.0f kg at %.2f m | centre of mass %.2f m back "
          "(hips %.2f), %.2f m up | %d guns, %d missiles of %.0f kg" % (
              len(b.parts), _logic_slot[0], MASS / 1000.0, LEG_KG, BALLAST_KG, BALLAST_AT, (XN - cx) / M, A_MID,
              cy / M, len(GUNS), len(MISSILES), MISSILE_KG))


if __name__ == "__main__":
    main()
