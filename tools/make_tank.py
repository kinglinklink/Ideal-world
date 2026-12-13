"""Writes the Heavy Tank: a main battle tank about the size of an M1, built
of the game's parts.

    python3 tools/make_tank.py [out.json]      (default saves/Heavy Tank.json)

One metre is 4 cells. The hull is 7.9 m long and 3.8 m wide over the side
skirts, the turret roof 2.55 m up; it weighs about 65 t. Up is +Y and the
ground is y 0; the nose points along +X (east), so it sits on the pad
facing the Wild Horse bridge road. Its left is -Z.

How it is made:
- Armour: cobalt-titanium plate, the game's strongest material: a thick
  sloped glacis, sponsons over the wheels, side skirts, and a turret with
  thick cheeks either side of the gun. It is light, so the weight is steel
  ballast low in the hull and on the turret floor.
- Running gear: seven steel road wheels a side, each on its own motor on a
  heavy hub that hangs from a coil spring under the sponson. There is no
  track part, so the wheels are the tracks: skid steering, each side's
  motors at their own speed, so it turns on the spot.
- The turret turns on a motor in its ring, all the way round, and the gun
  rises and falls on a servo, -3 to +15 degrees. Both follow where you aim:
  the seat on the turret roof (the commander's, in the open hatch) gives
  the way to the middle of the screen, and the turret turns until the gun
  points there and the gun lifts to it, a little more for the gun being
  lower than your eye. With the hull turning under it, the turret holds its
  aim.
- The main gun: a large cannon 6.5 m long with a 0.1 m bore, firing
  explosive shells (5 MJ at the muzzle, and an 8 m blast where it lands),
  one every 3.3 s. It kicks the tank back as it fires.
- A machine gun beside the gun, aimed with it, and one on a pintle in
  front of the hatch that fires where you aim (all round, but not back
  through the turret).
- Four anti-tank missiles in a box on the turret's left side, each with a
  seeker for ground targets (and a straight shot where the gun points if
  it has none), a 15 m warhead and a rocket; each tube makes a fresh one
  8 s after it goes. A seeker on the turret's nose shows its lock on the
  screen, and smoke (flare) launchers sit at the turret's back corners.

Controls (controller; keys in brackets):
    left stick           drive: up and down for speed, left and right to steer (W S A D)
    aim (right stick or the mouse, as you look round): the turret and gun follow
    RT                   main gun, one shot a press (left mouse)
    LT                   machine guns (right mouse)
    RB                   a missile a press (R)
    LB                   smoke (Y)
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from build_kit import Build, IDENT, cross  # noqa: E402

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
OUT = ARGS[0] if ARGS else os.path.join(HERE, "..", "saves", "Heavy Tank.json")

OLIVE = "#4b5326"
OLIVE_DARK = "#394019"
STEEL_C = "#5a5f63"
WHEEL = "#2b2d2e"
DARK = "#16171a"
WHITE = "#eef0f3"
RED = "#b3121b"
YELLOW = "#e8c020"
LAMP = "#f4f1e6"
ARMOUR = "cobalt_titanium"     # the game's strongest: a tank shrugs off knocks that would wreck a car

b = Build("Heavy Tank", pad_width=512)
M = 4.0                  # cells per metre
XN = 470.0               # the nose, 10.5 m in from the pad's east edge
ZC = 80.0                # the centreline
SIDES = (1, -1)          # +1 the left side (-Z), -1 the right (+Z)
FWD, AFT = [1, 0, 0], [-1, 0, 0]
LEFT, RIGHT = [0, 0, -1], [0, 0, 1]
UP, DOWN = [0, 1, 0], [0, -1, 0]
IDENTITY = ([1, 0, 0], [0, 1, 0], [0, 0, 1])


def snap(v):
    return round(v * 100.0) / 100.0


def box(a0, a1, w0, w1, h0, h1):
    """a0 to a1 metres back from the nose, w0 to w1 out to the left, h0 to h1 up."""
    xs = sorted((XN - a0 * M, XN - a1 * M))
    zs = sorted((ZC - w0 * M, ZC - w1 * M))
    return (snap(xs[0]), snap(xs[1]), snap(h0 * M), snap(h1 * M), snap(zs[0]), snap(zs[1]))


def sbox(s, w0, w1, a0, a1, h0, h1):
    return box(a0, a1, s * w0, s * w1, h0, h1)


def side(s):
    return LEFT if s > 0 else RIGHT


def axes_from(x, y):
    return (list(x), list(y), cross(x, y))


def part(ptype, bx, axes, color, **kw):
    kw.setdefault("material", ARMOUR)
    return b.add(ptype, bx, axes, color, **kw)


def blk(bx, color=OLIVE, **kw):
    return part("block", bx, IDENTITY, color, **kw)


def wedge(bx, full_a, full_b, color=OLIVE, **kw):
    kw.setdefault("material", ARMOUR)
    return b.wedge(bx, full_a, full_b, color, **kw)


# ---------------------------------------------------------------------------
# The hull. The belly is 0.45 m up; the inner walls stand 0.92 m out from
# the middle, the hubs hang just outside them, and the sponsons (over the
# wheels, under the deck) reach out to the skirts.
BELLY = 0.45
INNER = 0.92
SPONSON = 0.96           # the sponson floor's underside: the springs hang from it
DECK = 1.45
OUT_W = 1.83             # the deck and sponson floor reach out to here; the skirts are outside
REAR = 7.90

blk(box(0.6, REAR - 0.12, -INNER, INNER, BELLY, BELLY + 0.05))                  # the belly
for s in SIDES:
    blk(sbox(s, INNER - 0.08, INNER, 0.6, REAR - 0.12, BELLY + 0.05, SPONSON + 0.06))   # the inner wall
    blk(sbox(s, INNER, OUT_W, 0.6, REAR - 0.12, SPONSON, SPONSON + 0.06))               # the sponson floor
blk(box(1.6, REAR, -OUT_W, OUT_W, DECK - 0.05, DECK))                           # the deck
blk(box(REAR - 0.12, REAR, -OUT_W, OUT_W, BELLY + 0.05, DECK - 0.05))           # the rear plate
# The nose: a lower plate sloping back under, a block, and the long glacis
# sloping up to the deck.
wedge(box(0.0, 0.6, -INNER, INNER, BELLY, 0.70), UP, AFT)
blk(box(0.0, 0.6, -INNER, INNER, 0.70, SPONSON))
wedge(box(0.0, 1.6, -OUT_W, OUT_W, SPONSON, DECK), DOWN, AFT)
# Headlights on the glacis, the engine deck's grilles, the exhausts.
for s in SIDES:
    part("light_panel", sbox(s, 0.55, 0.80, -0.01, 0.0, 0.78, 0.90), axes_from(side(s), FWD), LAMP,
         material="plastic", settings={"color": "#fff6e0", "brightness": 1.5})
for i in range(5):
    a0 = 6.05 + i * 0.32
    blk(box(a0, a0 + 0.22, -0.85, 0.85, DECK, DECK + 0.02), OLIVE_DARK)
for s in SIDES:
    blk(sbox(s, 0.30, 0.80, REAR, REAR + 0.04, 0.95, 1.25), DARK)                 # an exhaust grille
# Ballast: steel slabs on the belly, between the inner walls.
BALLAST_TOP = 0.80
for i in range(6):
    a0 = 0.70 + i * 1.15
    blk(box(a0, a0 + 1.15, -(INNER - 0.08), INNER - 0.08, BELLY + 0.05, BALLAST_TOP), STEEL_C, material="steel")
ATTITUDE = part("attitude_sensor", box(4.0, 4.07, -0.035, 0.035, BALLAST_TOP, BALLAST_TOP + 0.07), IDENTITY, DARK,
                material="plastic")

# ---------------------------------------------------------------------------
# The running gear: seven road wheels a side.
WHEEL_D, WHEEL_W = 0.64, 0.58
WHEEL_IN, WHEEL_OUT = 1.20, 1.78
STATIONS = [1.25 + 0.92 * i for i in range(7)]
TOP_SPEED = 18.0         # m/s (65 km/h)
DRIVE_TORQUE = 15000.0   # N m each


def rpm_for(diameter):
    return round(TOP_SPEED / (diameter / 2.0) * 60.0 / 6.2832)


def spring(s, w0, w1, a, h0, h1, k, c, load):
    built = h1 - h0
    rest = built + load / k
    return part("spring", sbox(s, w0, w1, a - 0.08, a + 0.08, h0, h1), axes_from(FWD, UP), STEEL_C,
                material="steel",
                settings={"rest_length": round(rest * M, 3), "stiffness": k, "damping": c})


MOTORS = {1: [], -1: []}
SPRINGS = []
SPRING_K = 600000.0      # N/m
SPRING_C = 45000.0       # N s/m
for s in SIDES:
    for a in STATIONS:
        part("wheel", sbox(s, WHEEL_IN, WHEEL_OUT, a - WHEEL_D / 2, a + WHEEL_D / 2, 0.0, WHEEL_D),
             axes_from(side(s), UP), WHEEL, material="steel", settings={"free_spinning": False})
        MOTORS[s].append(part("motor", sbox(s, 1.05, WHEEL_IN, a - 0.12, a + 0.12, WHEEL_D / 2 - 0.12, WHEEL_D / 2 + 0.12),
                              axes_from(UP, side(s)), STEEL_C, material="steel",
                              settings={"max_torque": DRIVE_TORQUE, "max_speed": rpm_for(WHEEL_D),
                                        "acceleration": 150.0, "when_idle": "Hold still",
                                        "speed_input": "Target speed"}))
        blk(sbox(s, 0.97, 1.05, a - 0.10, a + 0.10, 0.20, 0.84), STEEL_C, material="tungsten")   # the upright
        blk(sbox(s, 0.97, 1.66, a - 0.10, a + 0.10, 0.76, 0.84), STEEL_C, material="tungsten")   # the arm
        SPRINGS.append(spring(s, 1.40, 1.60, a, 0.84, SPONSON, SPRING_K, SPRING_C, 0.0))
# The idler and the drive sprocket, for looks: fixed wheels at each end.
for s in SIDES:
    b.add("cylinder", sbox(s, 1.30, 1.70, 0.40, 0.88, 0.42, 0.90), (list(UP), list(side(s)), cross(UP, side(s))),
          WHEEL, material="aluminum")
    b.add("cylinder", sbox(s, 1.30, 1.70, 7.25, 7.75, 0.44, 0.94), (list(UP), list(side(s)), cross(UP, side(s))),
          WHEEL, material="aluminum")
    blk(sbox(s, INNER, 1.30, 0.56, 0.72, 0.58, 0.74), STEEL_C, material="aluminum")   # their axles
    blk(sbox(s, INNER, 1.30, 7.42, 7.58, 0.62, 0.92), STEEL_C, material="aluminum")
# The side skirts, from the glacis to the back, down to 0.55 m.
for s in SIDES:
    blk(sbox(s, OUT_W, OUT_W + 0.05, 0.40, REAR - 0.30, 0.55, DECK))
    wedge(sbox(s, OUT_W, OUT_W + 0.05, 0.10, 0.40, 0.95, DECK), DOWN, AFT)

# ---------------------------------------------------------------------------
# The turret, on a motor in its ring on the deck.
RING_A = 4.0
TURRET_FLOOR = 1.60
T_FLOOR_TOP = 1.66
T_ROOF = 2.49
T_TOP = 2.55
T_FRONT, T_PLATE, T_BACK = 1.90, 2.20, 6.10
T_W = 1.55
PIVOT_A, PIVOT_H = 2.34, 2.05          # the gun's trunnion
RING = part("motor", box(RING_A - 0.30, RING_A + 0.30, -0.30, 0.30, DECK, TURRET_FLOOR), IDENTITY, STEEL_C,
            material="steel",
            settings={"max_torque": 400000.0, "max_speed": 9.0, "acceleration": 80.0, "when_idle": "Hold still",
                      "speed_input": "Target speed"})
# Its floor, with a hole where the gun's breech swings down as it lifts.
HOLE = (2.20, 3.45, 0.33)
blk(box(T_FRONT, HOLE[0], -T_W, T_W, TURRET_FLOOR, T_FLOOR_TOP))
blk(box(HOLE[1], T_BACK, -T_W, T_W, TURRET_FLOOR, T_FLOOR_TOP))
for s in SIDES:
    blk(sbox(s, HOLE[2], T_W, HOLE[0], HOLE[1], TURRET_FLOOR, T_FLOOR_TOP))
blk(box(T_FRONT, T_BACK, -T_W, T_W, T_ROOF, T_TOP))                                  # the roof
for s in SIDES:
    blk(sbox(s, 0.32, T_W, T_FRONT, T_PLATE, T_FLOOR_TOP, T_ROOF))                    # a cheek (0.3 m)
    blk(sbox(s, T_W - 0.12, T_W, T_PLATE, T_BACK, T_FLOOR_TOP, T_ROOF))               # the side
blk(box(T_BACK - 0.12, T_BACK, -(T_W - 0.12), T_W - 0.12, T_FLOOR_TOP, T_ROOF))    # the back
# The front's sloped top edge and the bustle rack, for looks.
wedge(box(T_FRONT - 0.25, T_FRONT, -T_W, -0.32, T_ROOF - 0.25, T_TOP), DOWN, AFT)
wedge(box(T_FRONT - 0.25, T_FRONT, 0.32, T_W, T_ROOF - 0.25, T_TOP), DOWN, AFT)
blk(box(3.50, 4.40, -1.30, 1.30, T_FLOOR_TOP, T_FLOOR_TOP + 0.20), STEEL_C, material="steel")   # turret ballast
for s in SIDES:
    blk(sbox(s, 0.20, 1.20, T_BACK, T_BACK + 0.05, 1.90, 2.30), OLIVE_DARK)            # the bustle rack's frame
blk(box(T_BACK + 0.05, T_BACK + 0.45, -1.20, 1.20, 1.90, 1.95), OLIVE_DARK)
blk(box(T_BACK + 0.40, T_BACK + 0.45, -1.20, 1.20, 1.95, 2.30), OLIVE_DARK)

# The gun: a large cannon (6.5 m: 1 m of it behind the trunnion), on the
# servo beside it, with a collar (the mantlet) round it in front of the
# turret, and the coaxial machine gun on the collar. Nothing of the gun
# touches the turret but the servo.
GUN_AXES = ([0, 0, 1], [0, 1, 0], [-1, 0, 0])      # its -Z forward
GUN_HALF = 0.25
GUN = part("large_cannon", box(PIVOT_A - 5.5, PIVOT_A + 1.0, -GUN_HALF, GUN_HALF, PIVOT_H - GUN_HALF, PIVOT_H + GUN_HALF),
           GUN_AXES, OLIVE, material="steel",
           settings={"projectile_material": "Steel", "unlimited_ammo": True, "shell_blast": 8.0})
ELEVATION = part("servo", box(PIVOT_A - 0.12, PIVOT_A + 0.12, GUN_HALF, GUN_HALF + 0.20, PIVOT_H - 0.12, PIVOT_H + 0.12),
                 ([0, 1, 0], [0, 0, 1], [1, 0, 0]), STEEL_C, material="steel",
                 settings={"default_angle": 0.0, "positive_angle": 15.0, "negative_angle": -3.0,
                           "speed": 20.0, "easing": 80.0, "max_torque": 600000.0, "when_idle": "Hold position"})
blk(box(PIVOT_A - 0.12, PIVOT_A + 0.12, GUN_HALF + 0.20, GUN_HALF + 0.37, T_FLOOR_TOP, PIVOT_H + 0.15), STEEL_C,
    material="steel")                                                                    # the servo's mount
C0, C1 = 0.85, 1.60                                                                      # the collar, back from the nose
blk(box(C0, C1, -0.45, 0.45, PIVOT_H + GUN_HALF, PIVOT_H + 0.45), OLIVE, material="steel")
blk(box(C0, C1, -0.45, 0.45, PIVOT_H - 0.45, PIVOT_H - GUN_HALF), OLIVE, material="steel")
for s in SIDES:
    blk(sbox(s, GUN_HALF, 0.45, C0, C1, PIVOT_H - GUN_HALF, PIVOT_H + GUN_HALF), OLIVE, material="steel")
COAX = part("machine_gun", box(C0 - 0.50, C0, -0.43, -0.31, PIVOT_H + 0.05, PIVOT_H + 0.17), GUN_AXES, DARK,
            material="steel", settings={"fire_rate": 12.0, "range": 1200.0, "unlimited_ammo": True})

# The commander's seat in the open hatch on the roof, the pintle gun in front
# of it, and the targeting seeker on the turret's nose.
SEAT = part("seat", box(4.40, 5.15, -0.375, 0.375, T_TOP, T_TOP + 0.75), axes_from(RIGHT, UP), DARK, material="foam",
            settings={"g_proof": True})   # no wear from hard flying: the missiles' push; knocks still count
blk(box(3.80, 3.90, -0.05, 0.05, T_TOP, T_TOP + 0.20), STEEL_C, material="steel")    # the pintle
PINTLE = part("hitscan_gun", box(3.55, 4.05, -0.06, 0.06, T_TOP + 0.20, T_TOP + 0.32), GUN_AXES, DARK,
              material="steel",
              settings={"fire_rate": 15.0, "range": 1000.0, "unlimited_ammo": True, "cone": 220.0,
                        "trigger": "Fire input only"})
SEEKER_AXES = GUN_AXES
TARGETING = part("seeker", box(2.00, 2.12, -0.06, 0.06, T_TOP, T_TOP + 0.08), SEEKER_AXES, DARK, material="plastic",
                 settings={"looks_for": "Ground targets", "range": 4000.0, "cone": 15.0, "all_round": 0.0,
                           "steer": "Never", "turn_g": 0.0, "delay": 0.0, "fuse": 0.0, "spread": False})
SMOKE = []
for s in SIDES:
    SMOKE.append(part("countermeasures", sbox(s, T_W, T_W + 0.20, 5.55, 5.85, 2.20, 2.45), IDENTITY, OLIVE_DARK,
                      material="steel", settings={"kind": "Flares", "salvo": 6.0, "gap": 0.08, "load": 48.0}))

# ---------------------------------------------------------------------------
# The missiles: four in a box on the turret's left, in two rows of two, each
# 1 cm clear of its tube, on a reload gate at the back.
L_W0, L_W1 = T_W, 2.07
L_H0, L_H1 = 1.80, 2.40
L_A0, L_A1 = 2.40, 3.90
COLS = [(1.585, 1.755), (1.845, 2.015)]
ROWS = [(1.87, 2.04), (2.16, 2.33)]
blk(box(L_A0, L_A1, L_W0, L_W1, L_H0, ROWS[0][0]), material="aluminum")                                  # bottom
blk(box(L_A0, L_A1, L_W0, L_W1, ROWS[1][1], L_H1), material="aluminum")                                  # top
blk(box(L_A0, 3.65, L_W0, L_W1, ROWS[0][1], ROWS[1][0]), material="aluminum")                            # between the rows
for (w0, w1) in ((L_W0, COLS[0][0]), (COLS[0][1], COLS[1][0]), (COLS[1][1], L_W1)):
    for (h0, h1) in ROWS:
        blk(box(L_A0, 3.65, w0, w1, h0, h1), material="aluminum")                                         # the walls
blk(box(3.65, L_A1, L_W0, L_W1, ROWS[0][0], ROWS[1][1]), material="aluminum")                            # the back

M_LEN = 1.20
M_NOSE = L_A0 + 0.01
M_TAIL = M_NOSE + M_LEN
BLAST = 15.0
SEEK = {"looks_for": "Ground targets", "range": 4000.0, "cone": 20.0, "all_round": 0.0,
        "steer": "When let go", "turn_g": 25.0, "delay": 0.4, "fuse": 6.0, "spread": True}
MAT_M = "aluminum"
MISSILES = []
MISSILE_PARTS = []
for (cw0, cw1) in COLS:
    for (ch0, ch1) in ROWS:
        first = len(b.parts)
        w0, w1, h0, h1_top = cw0 + 0.01, cw1 - 0.01, ch0 + 0.01, ch1 - 0.01
        h1 = h1_top - 0.03
        t = M_NOSE
        b.along("cone", box(t, t + 0.15, w0, w1, h0, h1_top), FWD, OLIVE_DARK, material=MAT_M)
        # A flat lifting back: a long flat shot with no target to steer for.
        part("aero_panel_dragless", box(t + 0.15, M_TAIL, w0, w1, h1, h1_top), IDENTITY, OLIVE_DARK, material=MAT_M)
        warhead = part("explosive_block", box(t + 0.15, t + 0.35, w0, w1, h0, h1), IDENTITY, OLIVE_DARK,
                       material=MAT_M, settings={"blast_radius": BLAST})
        seek = part("seeker", box(t + 0.35, t + 0.42, w0, w1, h0, h1), SEEKER_AXES, DARK, material=MAT_M,
                    settings=dict(SEEK))
        det = part("impact_detector", box(t + 0.42, t + 0.49, w0, w1, h0, h1), IDENTITY, OLIVE_DARK,
                   material=MAT_M, settings={"threshold": 150.0, "pulse": 0.2})
        fuse = part("boolean_gate", box(t + 0.49, t + 0.54, w0, w1, h0, h1), IDENTITY, OLIVE_DARK, material=MAT_M,
                    settings={"operation": "OR", "seconds": 1.0, "visible_after_spawn": True},
                    links={"a": {"part": det, "output": "triggered"}, "b": {"part": seek, "output": "near"}})
        rocket = part("solid_rocket", box(t + 0.54, M_TAIL, w0, w1, h0, h1), SEEKER_AXES, OLIVE_DARK,
                      material=MAT_M, settings={"thrust": 0.0, "burn_time": 3.0, "ideal": False})
        if not MISSILE_PARTS:
            MISSILE_PARTS = list(range(first, len(b.parts)))
        rack = part("reload_gate", box(M_TAIL, 3.65, w0, w1, h0, h1), ([0, 0, 1], [1, 0, 0], [0, 1, 0]), YELLOW,
                    material="steel",
                    settings={"reload_time": 8.0, "reloads": 0.0, "safe_time": 0.5, "push_speed": 25.0})
        MISSILES.append((rack, rocket, fuse, warhead))

# ---------------------------------------------------------------------------
# Weights, and the springs' loads from them.
FILL = {"wedge": 0.5, "cylinder": 0.785, "cone": 0.262, "wheel": 0.5, "servo": 0.5, "motor": 0.5, "spring": 0.3,
        "seat": 0.4, "light_panel": 0.5, "large_cannon": 0.3, "machine_gun": 0.3, "hitscan_gun": 0.3,
        "explosive_block": 0.8, "seeker": 0.4, "impact_detector": 0.4, "solid_rocket": 0.5, "reload_gate": 0.8,
        "countermeasures": 0.6, "boolean_gate": 0.5, "attitude_sensor": 0.3, "aero_panel_dragless": 1.0}
DENSITY = {"cobalt_titanium": 220.0, "titanium": 4500.0, "steel": 7850.0, "tungsten": 19250.0, "aluminum": 2700.0, "plastic": 1050.0,
           "foam": 50.0}
LOGIC = {"gamepad_input", "input_block", "number_gate", "boolean_gate", "hud_indicator", "mouse_click", "camera"}


def mass_of(p_):
    sx, sy, sz = p_["size"]
    return sx * sy * sz / 64.0 * FILL.get(p_["type"], 1.0) * DENSITY[p_["material"]]


def weigh(indices):
    total = 0.0
    for i in indices:
        p_ = b.parts[i]
        if p_["type"] in LOGIC and not p_.get("settings", {}).get("visible_after_spawn"):
            continue
        total += mass_of(p_)
    return total


ALL_MASS = weigh(range(len(b.parts)))
# What hangs below the springs: each station's wheel, motor, upright and arm.
UNSPRUNG = sum(mass_of(p_) for p_ in b.parts if p_["type"] in ("wheel", "motor") and p_ is not b.parts[RING]) \
    + sum(mass_of(p_) for p_ in b.parts if p_["material"] == "tungsten")
SPRUNG = ALL_MASS - UNSPRUNG
LOAD = SPRUNG * 9.81 / len(SPRINGS)
for i in SPRINGS:
    built = b.parts[i]["size"][1] / M
    b.parts[i]["settings"]["rest_length"] = round((built + LOAD / SPRING_K) * M, 3)

MISSILE_KG = weigh(MISSILE_PARTS)
THRUST = round(35.0 * 9.81 * MISSILE_KG, -1)
for (_rack, rocket, _fuse, _warhead) in MISSILES:
    b.parts[rocket]["settings"]["thrust"] = THRUST

# ---------------------------------------------------------------------------
# Logic: weightless and hidden once spawned, in rows on the pad's floor.
_logic_slot = [0]


def logic(ptype, settings, links=None):
    n = _logic_slot[0]
    _logic_slot[0] += 1
    col, row = n % 14, n // 14
    x, z = 4 + col * 1.5, 30 + row * 1.5
    d = {}
    if links:
        d = {port: {"part": src, "output": out} for port, (src, out) in links.items()}
    return b.add(ptype, (x, x + 1, 0, 0.5, z, z + 1), IDENT, "#2a2c33", material="plastic",
                 settings=settings, links=d)


def pad(control, deadzone=0.12, mode="Hold"):
    return logic("gamepad_input", {"control": control, "mode": mode, "curve": 1.0, "deadzone": deadzone,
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


def V(i):
    return (i, "value")


def R(i):
    return (i, "result")


def T(i):
    return (i, "is_true")


def P(i):
    return (i, "pressed")


def clamp(src, lo, hi):
    return gate("Max", R(gate("Min", src, value=hi)), value=lo)


# Driving: speed and steer, each -1 to 1; each side's wheels at speed plus
# or minus steer, so with the stick only to one side it turns on the spot.
speed = clamp(R(gate("Add", V(pad("Left stick Y (up +)")), V(key("W", "S")))), -0.55, 1.0)   # backs up at about 35 km/h
steer = clamp(R(gate("Add", V(pad("Left stick X (right +)")), V(key("D", "A")))), -1.0, 1.0)
# With the stick centred, a gyro (the attitude sensor's yaw rate) holds it
# straight: the two sides drift apart on their own otherwise.
YAW_SIGN = -1.0
STEER_SHARE = 0.16       # of full speed each way: it pivots at about 35 degrees a second
straight = gate("Between", R(steer), R(gate("Constant", value=-0.05)), R(gate("Constant", value=0.05)))
hold = gate("Select", R(straight), R(gate("Multiply", (ATTITUDE, "yaw_rate"), value=YAW_SIGN * 0.05)))
steer_share = gate("Add", R(gate("Multiply", R(steer), value=STEER_SHARE)), R(hold))
left = clamp(R(gate("Add", R(speed), R(steer_share))), -1.0, 1.0)
right = clamp(R(gate("Subtract", R(speed), R(steer_share))), -1.0, 1.0)
right_turning = gate("Multiply", R(right), value=-1.0)      # the right side's motors face the other way
for m_ in MOTORS[1]:
    b.link(m_, "speed", *R(left))
for m_ in MOTORS[-1]:
    b.link(m_, "speed", *R(right_turning))

# The turret: turns at full speed while the aim is 5 degrees or more off,
# slowing as it comes round onto it. The gun: lifted to the aim, plus the
# angle the 0.5 m between your eye and the bore makes at that range.
TURN_SIGN = -1.0
turn = clamp(R(gate("Multiply", (SEAT, "aim_right"), value=TURN_SIGN / 5.0)), -1.0, 1.0)
b.link(RING, "speed", *R(turn))
EYE_ABOVE_BORE = 0.5 + 0.2
range_m = gate("Max", (SEAT, "aim_distance"), value=5.0)
lift = gate("Divide", R(gate("Constant", value=57.3 * EYE_ABOVE_BORE)), R(range_m))
ELEV_SIGN = 1.0
elev = clamp(R(gate("Multiply", R(gate("Add", (SEAT, "aim_up"), R(lift))), value=ELEV_SIGN)), -3.0, 15.0)
b.link(ELEVATION, "angle", *R(elev))

# The main gun: one shot a press of RT (or the left mouse button), once it
# has reloaded (3.25 s).
# The trigger is a pulse: the gun fires if it is loaded, and a press while
# it reloads does nothing (hold it for nothing either: one shot a press).
rt_down = gate("Compare", V(pad("RT / R2 trigger", 0.3)), value=0.5)
rt_press = bgate("Timer", T(rt_down), seconds=0.02)
gun_press = bgate("OR", R(rt_press), P(mouse("Left", "Pulse")))
fired = gun_press
b.link(GUN, "fire", *R(fired))

# Machine guns: LT (or the right mouse button), held.
mg = bgate("OR", P(pad("LT / L2 trigger", 0.3)), P(mouse("Right")))
b.link(COAX, "fire", *R(mg))
b.link(PINTLE, "fire", *R(mg))

# Missiles: RB (or R), one a press; each rocket lights 0.1 s after it goes.
missile_press = bgate("OR", P(pad("RB / R1", mode="Pulse")), P(key("R", mode="Pulse")))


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


for go, (rack, rocket, fuse, warhead) in zip(one_at_a_time([m_[0] for m_ in MISSILES], missile_press), MISSILES):
    b.link(rocket, "ignite", *R(pulse_after(go, 0.1)))
    b.link(warhead, "detonate", *R(fuse))

# Smoke: LB (or Y).
smoke_press = bgate("OR", P(pad("LB / L1", mode="Pulse")), P(key("Y", mode="Pulse")))
for d_ in SMOKE:
    b.link(d_, "fire", *R(smoke_press))


# On the screen.
HUD_SLOTS = [(a0, h0) for h0 in (T_FLOOR_TOP, T_FLOOR_TOP + 0.15) for a0 in (4.45, 4.75, 5.05, 5.35)]


def hud(label, color, show_value):
    a0, h0 = HUD_SLOTS.pop(0)
    return part("hud_indicator", box(a0, a0 + 0.25, -0.125, 0.125, h0, h0 + 0.125), IDENTITY, "#2a2c33",
                material="plastic", settings={"label": label, "color": color, "show_value": show_value})


def total(sources):
    run = gate("Add", sources[0], sources[1])
    for src in sources[2:]:
        run = gate("Add", R(run), src)
    return run


lit = hud("GUN READY", "#8cff9a", False)
b.link(lit, "on", GUN, "ready")
lit = hud("RELOADING s", "#ffb030", True)
b.link(lit, "on", *R(bgate("NOT", (GUN, "ready"))))
b.link(lit, "value", GUN, "reload_left")
lit = hud("RANGE m", "#ffffff", True)
b.link(lit, "value", SEAT, "aim_distance")
lit = hud("MSL", "#8cff9a", True)
b.link(lit, "value", *R(total([(m_[0], "loaded") for m_ in MISSILES])))
lit = hud("LOCK", "#ff3030", False)
b.link(lit, "on", TARGETING, "locked")
lit = hud("MISSILE AWAY", "#ffd040", False)
b.link(lit, "on", *R(bgate("Timer", R(missile_press), seconds=1.5)))
lit = hud("SMOKE", "#d0d0d0", True)
b.link(lit, "value", SMOKE[0], "left")

# ---------------------------------------------------------------------------
# Checks: no two parts of different materials overlap; the gun, the
# missiles and the hubs touch nothing they shouldn't.


def world_box(p_):
    half = [0.0, 0.0, 0.0]
    for axis, size in zip((p_["x_axis"], p_["y_axis"], p_["z_axis"]), p_["size"]):
        for k in range(3):
            half[k] += abs(axis[k]) * size / 2.0
    return [p_["pos"][k] - half[k] for k in range(3)], [p_["pos"][k] + half[k] for k in range(3)]


def shown(p_):
    return p_["type"] not in LOGIC or p_.get("settings", {}).get("visible_after_spawn")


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
            if all(l1[k] < h2[k] - 0.01 and l2[k] < h1[k] - 0.01 for k in range(3)):
                found.append((i, b.parts[i]["type"], j, b.parts[j]["type"]))
    return found


def touching(i):
    """Every shown part whose box touches part i's."""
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
    """Every part joined to `start` through touching parts, not passing
    through the parts in `stop` (the joints that let it move)."""
    seen, queue = {start}, [start]
    while queue:
        i = queue.pop()
        for j in touching(i):
            if j in seen or j in stop:
                continue
            seen.add(j)
            queue.append(j)
    return seen


bad = overlaps()
assert not bad, bad
# The gun moves on its servo alone: nothing of the turret is welded to it.
gun_body = welded_to(GUN, {ELEVATION})
assert all(b.parts[j]["material"] != ARMOUR for j in gun_body), [(j, b.parts[j]["type"]) for j in gun_body
                                                                if b.parts[j]["material"] == ARMOUR]
assert ELEVATION in touching(GUN)


def main():
    b.write(OUT)
    names = {"seat": SEAT, "ring": RING, "gun": GUN, "elevation": ELEVATION, "coax": COAX, "pintle": PINTLE,
             "targeting": TARGETING, "smoke_L": SMOKE[0], "smoke_R": SMOKE[1],
             "g_turn": turn, "g_elev": elev, "g_fired": fired, "g_left": left,
             "g_right": right_turning, "g_mg": mg}
    for s, key_ in ((1, "L"), (-1, "R")):
        for i, m_ in enumerate(MOTORS[s]):
            names["motor_%s%d" % (key_, i)] = m_
    for i, sp in enumerate(SPRINGS):
        names["spring_%d" % i] = sp
    for i, (rack, rocket, fuse, warhead) in enumerate(MISSILES):
        names["mrack_%d" % i] = rack
        names["missile_%d" % i] = rocket
        names["mwarhead_%d" % i] = warhead
    with open(os.path.join(HERE, "tank.names.json"), "w") as f:
        json.dump(names, f)
    print("parts %d (logic %d) | about %.1f t (sprung %.1f t, %.0f N a spring) | missile %.1f kg, rocket %.0f N" % (
        len(b.parts), _logic_slot[0], ALL_MASS / 1000.0, SPRUNG / 1000.0, LOAD, MISSILE_KG, THRUST))


if __name__ == "__main__":
    main()
