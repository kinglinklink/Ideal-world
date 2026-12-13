"""Writes the Viper Interceptor: the Dodge Viper (tools/make_viper.py),
modded. Everything that makes the Viper drive is the same; on top:

    python3 tools/make_viper_interceptor.py [out.json]   (default saves/Viper Interceptor.json)

- Two guns hidden in the front bumper, either side of the grille: hit-scan
  machine guns that fire where you aim (the middle of the screen) within
  15 degrees of straight ahead.
- A missile pod hidden under the hood: its lid is a piece of the hood, flush
  with it. Armed, a piston lifts the pod 0.3 m clear of the hood and two
  missiles look out over the nose; disarmed, it sinks back flush. Each
  missile has a seeker (air targets first, then ground targets), a contact
  and proximity fuse, a 12 m warhead and a solid rocket; its rack makes a
  fresh one 5 s after it goes.
- A targeting seeker on the dash that only looks (its lock shows on the
  screen), and flare dispensers either side of the exhausts.
- Gunmetal stripes in place of the white.

Controls on top of the Viper's (RT gas, LT brake, RB parking brake, left
stick steers; W A S D and Shift):
    X / Square, left mouse or F (hold)  guns
    LB / L1 or G                        arm (raise) or disarm (lower) the pod
    B / Circle or R                     fire a missile (pod up)
    A / Cross or Y                      flares
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
OUT = ARGS[0] if ARGS else os.path.join(HERE, "..", "saves", "Viper Interceptor.json")
sys.argv = sys.argv[:1]      # make_viper reads its own out path from these; it doesn't write here

import make_viper as V  # noqa: E402  (builds the Viper into V.b)
from make_viper import (b, box, sbox, part, blk, wedge, axes_from, SIDES, FWD, AFT, UP, DOWN,  # noqa: E402
                        hood_h, logic, pad, key, gate, R, T, MAT)

b.name = "Viper Interceptor"
GUNMETAL = "#3a3e45"
DARK = "#16171a"
WHITE = "#eef0f3"
RED = "#b3121b"
YELLOW = "#e8c020"

# The seat asks for no wear from hard flying (knocks still count): the
# missiles' own 40 g push would otherwise wear them out in the air.
b.parts[V.SEAT]["settings"] = {"g_proof": True}

# Gunmetal in place of the white stripes.
for p_ in b.parts:
    if p_["color"] == V.WHITE:
        p_["color"] = GUNMETAL


# ---------------------------------------------------------------------------
# Cutting room in the body: a block that a new part's box runs into is cut
# into the pieces around it (it keeps its index; the pieces are new parts).
def world_box(p_):
    half = [0.0, 0.0, 0.0]
    for axis, size in zip((p_["x_axis"], p_["y_axis"], p_["z_axis"]), p_["size"]):
        for k in range(3):
            half[k] += abs(axis[k]) * size / 2.0
    return [p_["pos"][k] - half[k] for k in range(3)], [p_["pos"][k] + half[k] for k in range(3)]


def _as_box(lo, hi):
    return (lo[0], hi[0], lo[1], hi[1], lo[2], hi[2])


def carve(hole, only=None):
    """Cuts `hole` (a cell box) out of every block it runs into."""
    h_lo = (hole[0], hole[2], hole[4])
    h_hi = (hole[1], hole[3], hole[5])
    for i in range(len(b.parts)):
        p_ = b.parts[i]
        if only is not None and i not in only:
            continue
        lo, hi = world_box(p_)
        if any(hi[k] <= h_lo[k] + 1e-6 or lo[k] >= h_hi[k] - 1e-6 for k in range(3)):
            continue
        assert p_["type"] == "block" and "links" not in p_, ("can't cut", i, p_["type"])
        pieces = []
        lo, hi = list(lo), list(hi)
        for k in range(3):
            if lo[k] < h_lo[k] - 0.005:
                a, b_ = list(lo), list(hi)
                b_[k] = h_lo[k]
                pieces.append((a, b_))
                lo[k] = h_lo[k]
            if hi[k] > h_hi[k] + 0.005:
                a, b_ = list(lo), list(hi)
                a[k] = h_hi[k]
                pieces.append((a, b_))
                hi[k] = h_hi[k]
        assert pieces, ("wholly inside the cut", i)
        first = True
        for (a, b_) in pieces:
            if first:
                p_["pos"] = [round((a[k] + b_[k]) / 2, 3) for k in range(3)]
                p_["size"] = [round(b_[k] - a[k], 3) for k in range(3)]
                first = False
            else:
                b.add("block", _as_box(a, b_), ([1, 0, 0], [0, 1, 0], [0, 0, 1]), p_["color"],
                      material=p_["material"])


def find(ptype, color, bx):
    """The index of the part of that type and colour filling exactly that box."""
    want_lo, want_hi = [bx[0], bx[2], bx[4]], [bx[1], bx[3], bx[5]]
    for i, p_ in enumerate(b.parts):
        if p_["type"] != ptype or p_["color"] != color:
            continue
        lo, hi = world_box(p_)
        if all(abs(lo[k] - want_lo[k]) < 0.02 and abs(hi[k] - want_hi[k]) < 0.02 for k in range(3)):
            return i
    raise KeyError((ptype, color, bx))


def set_box(i, bx):
    """Moves part i to fill a new box, the same way round."""
    p_ = b.parts[i]
    old_lo, old_hi = world_box(p_)
    scale = [(bx[2 * k + 1] - bx[2 * k]) / (old_hi[k] - old_lo[k]) for k in range(3)]
    sizes = []
    for axis, size in zip((p_["x_axis"], p_["y_axis"], p_["z_axis"]), p_["size"]):
        k = max(range(3), key=lambda j: abs(axis[j]))
        sizes.append(round(size * scale[k], 3))
    p_["size"] = sizes
    p_["pos"] = [round((bx[2 * k] + bx[2 * k + 1]) / 2, 3) for k in range(3)]


# ---------------------------------------------------------------------------
# The guns: in the bumper either side of the grille, their muzzles flush
# with its face. They shoot along their own -Z: forward.
GUN_AXES = ([0, 0, 1], [0, 1, 0], [-1, 0, 0])
GUNS = []
for s in SIDES:
    gun_box = sbox(s, 0.47, 0.57, 0.05, 0.55, 0.24, 0.34)
    carve(gun_box)
    GUNS.append(part("hitscan_gun", gun_box, GUN_AXES, GUNMETAL, material="steel",
                     settings={"fire_rate": 20.0, "range": 800.0, "unlimited_ammo": True, "cone": 30.0,
                               "trigger": "Fire input only"}))

# ---------------------------------------------------------------------------
# The missile pod. A hole in the hood, a.86 to 1.76 m back from the nose and
# 0.29 m either side of the middle, down to 0.30 m; in it the pod on a
# piston, its lid the hood's own shape, 1 cm clear of the hood all round.
A0, A1, HW = 0.86, 1.76, 0.29
FLOOR = 0.30
carve(box(A0, A1, -HW, HW, FLOOR, 0.60))

# The hood over the bay is one wedge rising from the nose (0.60 m up) to the
# windscreen (0.86): keep its sides, and over the middle only the parts in
# front of and behind the hole.
HOOD = find("wedge", V.BLUE, box(0.56, 1.95, -0.44, 0.44, 0.60, 0.86))
set_box(HOOD, box(0.56, 1.95, HW, 0.44, 0.60, 0.86))
wedge(box(0.56, 1.95, -0.44, -HW, 0.60, 0.86), DOWN, AFT, V.BLUE)
wedge(box(0.56, A0, -HW, HW, 0.60, hood_h(A0)), DOWN, AFT, V.BLUE)
blk(box(A1, 1.95, -HW, HW, 0.60, hood_h(A1)), V.BLUE)
wedge(box(A1, 1.95, -HW, HW, hood_h(A1), 0.86), DOWN, AFT, V.BLUE)
# The stripes run over it the same way: 1 cm proud of the hood.
for s in SIDES:
    stripe = find("wedge", GUNMETAL, sbox(s, 0.05, 0.28, 0.56, 1.95, 0.61, 0.87))
    set_box(stripe, sbox(s, 0.05, 0.28, 0.56, A0, 0.61, hood_h(A0) + 0.01))
    blk(sbox(s, 0.05, 0.28, A1, 1.95, 0.61, hood_h(A1) + 0.01), GUNMETAL)
    wedge(sbox(s, 0.05, 0.28, A1, 1.95, hood_h(A1) + 0.01, 0.87), DOWN, AFT, GUNMETAL)

# The pod: a floor, a roof, a wall down the middle and either side, two
# tubes, and its lid. Under it, the piston (closed: it lifts 0.30 m).
P0, P1, PW = A0 + 0.01, A1 - 0.01, HW - 0.01
POD_LO, POD_HI = 0.40, 0.60
LIFT = 0.30
PISTON = part("piston", box(1.25, 1.37, -0.06, 0.06, FLOOR, POD_LO), ([1, 0, 0], [0, 1, 0], [0, 0, 1]), GUNMETAL,
              material="steel",
              settings={"current_length": 0.0, "target_length": round(LIFT * 4, 3), "max_length": round(LIFT * 4, 3),
                        "speed": 0.9, "easing": 6.0, "max_force": 400000.0, "when_idle": "Return to starting length"})
TUBE_W = (0.06, 0.20)      # each tube, out from the middle
TUBE_H = (0.43, 0.57)
blk(box(P0, P1, -PW, PW, POD_LO, TUBE_H[0]), DARK)                # floor
blk(box(P0, P1, -PW, PW, TUBE_H[1], POD_HI), DARK)                # roof
blk(box(P0, P1, -TUBE_W[0], TUBE_W[0], TUBE_H[0], TUBE_H[1]), DARK)   # the middle wall
for s in SIDES:
    blk(sbox(s, TUBE_W[1], PW, P0, P1, TUBE_H[0], TUBE_H[1]), DARK)    # the side wall
# The lid: the hood's slope over the pod, and the stripes on it.
blk(box(P0, P1, -PW, PW, POD_HI, hood_h(P0)), V.BLUE)
wedge(box(P0, P1, -PW, PW, hood_h(P0), hood_h(P1)), DOWN, AFT, V.BLUE)
for s in SIDES:
    blk(sbox(s, 0.05, 0.28, P0, P1, hood_h(P0) - 0.01, hood_h(P0) + 0.01), GUNMETAL)
    wedge(sbox(s, 0.05, 0.28, P0, P1, hood_h(P0) + 0.01, hood_h(P1) + 0.01), DOWN, AFT, GUNMETAL)

# The missiles: each in its tube, 1 cm clear of it all round, on a reload
# gate at the back of the tube (the gate's +Y face is the rail, facing
# forward). Nose to tail: the cone, the warhead, the seeker, the contact
# fuse and the gate between them, and the rocket. All one material, so
# nothing is left out where they overlap.
M_D = 0.12
M_NOSE = P0 + 0.01
M_TAIL = 1.60
BLAST = 12.0
SEEK = {"looks_for": "Air, then ground", "range": 3000.0, "cone": 25.0, "all_round": 0.0,
        "steer": "When let go", "turn_g": 30.0, "delay": 0.3, "fuse": 5.0, "spread": True}
SEEKER_AXES = ([0, 0, 1], [0, 1, 0], [-1, 0, 0])    # its -Z (the eye) forward
MISSILES = []          # (rack, rocket, fuse, warhead)
MISSILE_PARTS = []     # one missile's parts, to weigh for its motor
MAT_M = "aluminum"
for s in SIDES:
    first = len(b.parts)
    w0, w1 = TUBE_W[0] + 0.01, TUBE_W[1] - 0.01
    h0, h1_top = TUBE_H[0] + 0.01, TUBE_H[1] - 0.01
    h1 = h1_top - 0.03
    b.along("cone", sbox(s, w0, w1, M_NOSE, M_NOSE + 0.10, h0, h1_top), FWD, WHITE, material=MAT_M)
    # Its back, a flat lifting surface the length of it: with no target to
    # steer for, it holds the missile up in a long flat shot.
    part("aero_panel_dragless", sbox(s, w0, w1, M_NOSE + 0.10, M_TAIL, h1, h1_top), ([1, 0, 0], [0, 1, 0], [0, 0, 1]),
         WHITE, material=MAT_M)
    warhead = part("explosive_block", sbox(s, w0, w1, M_NOSE + 0.10, M_NOSE + 0.22, h0, h1),
                   ([1, 0, 0], [0, 1, 0], [0, 0, 1]), RED, material=MAT_M, settings={"blast_radius": BLAST})
    seek = part("seeker", sbox(s, w0, w1, M_NOSE + 0.22, M_NOSE + 0.28, h0, h1), SEEKER_AXES, DARK,
                material=MAT_M, settings=dict(SEEK))
    det = part("impact_detector", sbox(s, w0, w1, M_NOSE + 0.28, M_NOSE + 0.34, h0, h1),
               ([1, 0, 0], [0, 1, 0], [0, 0, 1]), WHITE, material=MAT_M,
               settings={"threshold": 150.0, "pulse": 0.2})
    fuse = part("boolean_gate", sbox(s, w0, w1, M_NOSE + 0.34, M_NOSE + 0.38, h0, h1),
                ([1, 0, 0], [0, 1, 0], [0, 0, 1]), WHITE, material=MAT_M,
                settings={"operation": "OR", "seconds": 1.0, "visible_after_spawn": True},
                links={"a": {"part": det, "output": "triggered"}, "b": {"part": seek, "output": "near"}})
    rocket = part("solid_rocket", sbox(s, w0, w1, M_NOSE + 0.38, M_TAIL, h0, h1), SEEKER_AXES, WHITE,
                  material=MAT_M, settings={"thrust": 0.0, "burn_time": 2.5, "ideal": False})
    if not MISSILE_PARTS:
        MISSILE_PARTS = list(range(first, len(b.parts)))
    rack = part("reload_gate", sbox(s, w0, w1, M_TAIL, M_TAIL + 0.04, h0, h1),
                ([0, 0, 1], [1, 0, 0], [0, 1, 0]), YELLOW, material="steel",
                settings={"reload_time": 5.0, "reloads": 0.0, "safe_time": 0.4, "push_speed": 20.0})
    MISSILES.append((rack, rocket, fuse, warhead))
    # Behind the gate, the tube's back wall.
    blk(sbox(s, TUBE_W[0], TUBE_W[1], M_TAIL + 0.04, P1, TUBE_H[0], TUBE_H[1]), DARK)

# The rockets push 40 g of the missile's own weight for 2.5 s.
DENSITY = {MAT_M: 2700.0, "steel": 7850.0}
FILL_M = {"cone": 0.262, "explosive_block": 0.8, "seeker": 0.4, "impact_detector": 0.4, "solid_rocket": 0.5,
          "boolean_gate": 0.5, "aero_panel_dragless": 1.0}
missile_kg = 0.0
for i in MISSILE_PARTS:
    p_ = b.parts[i]
    sx, sy, sz = p_["size"]
    missile_kg += sx * sy * sz / 64.0 * FILL_M.get(p_["type"], 1.0) * DENSITY[p_["material"]]
THRUST = round(40.0 * 9.81 * missile_kg, -1)
for (_rack, rocket, _fuse, _warhead) in MISSILES:
    b.parts[rocket]["settings"]["thrust"] = THRUST

# ---------------------------------------------------------------------------
# The targeting seeker on the dash (only looks: its lock is drawn on the
# screen), and the flare dispensers beside the exhausts.
TARGETING = part("seeker", box(2.05, 2.15, -0.05, 0.05, 0.80, 0.86), SEEKER_AXES, DARK, material="plastic",
                 settings={"looks_for": "Air, then ground", "range": 3000.0, "cone": 25.0, "all_round": 0.0,
                           "steer": "Never", "turn_g": 0.0, "delay": 0.0, "fuse": 0.0, "spread": False})
FLARES = []
for s in SIDES:
    FLARES.append(part("countermeasures", sbox(s, 0.22, 0.34, 4.46, 4.56, 0.26, 0.38), ([1, 0, 0], [0, 1, 0], [0, 0, 1]),
                       GUNMETAL, material="steel",
                       settings={"kind": "Flares", "salvo": 4.0, "gap": 0.12, "load": 60.0}))

# ---------------------------------------------------------------------------
# The controls.


def bgate(op, a=None, b_=None, seconds=1.0):
    links = {}
    for port, src in (("a", a), ("b", b_)):
        if src is not None:
            links[port] = src
    return logic("boolean_gate", {"operation": op, "seconds": seconds}, links)


def P(i):
    return (i, "pressed")


def mouse(button="Left"):
    return logic("mouse_click", {"button": button, "mode": "Hold"})


def key_mode(k, mode):
    return logic("input_block", {"key": k, "mode": mode, "output": "Boolean", "second_key": ""})


# Guns: X (Square), the left mouse button or F, held.
guns_on = bgate("OR", P(pad("X / Square")), P(mouse()))
guns_on = bgate("OR", R(guns_on), P(key_mode("F", "Hold")))
for g in GUNS:
    b.link(g, "fire", *R(guns_on))

# The pod: LB (L1) or G flips it up or down; either works.
armed = bgate("XOR", P(pad("LB / L1", mode="Toggle")), P(key_mode("G", "Toggle")))
b.link(PISTON, "extend", *R(armed))
pod_up = gate("Compare", (PISTON, "length"), value=round(LIFT * 4 * 0.92, 3))

# Missiles: B (Circle) or R, one a press, only with the pod up. Each press
# lets go of the first rack in line that is loaded; its rocket lights 0.1 s
# later, clear of the tube.
press = bgate("OR", P(pad("B / Circle", mode="Pulse")), P(key_mode("R", "Pulse")))
shot = bgate("AND", R(press), T(pod_up))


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


for go, (rack, rocket, fuse, warhead) in zip(one_at_a_time([m_[0] for m_ in MISSILES], shot), MISSILES):
    b.link(rocket, "ignite", *R(pulse_after(go, 0.1)))
    b.link(warhead, "detonate", *R(fuse))

# Flares: A (Cross) or Y, a salvo a press.
flare_press = bgate("OR", P(pad("A / Cross", mode="Pulse")), P(key_mode("Y", "Pulse")))
for d_ in FLARES:
    b.link(d_, "fire", *R(flare_press))


# On the screen, beside the speed: the pod, missiles ready, the lock.
def hud(label, color, show_value, a0, h0):
    return part("hud_indicator", box(a0, a0 + 0.25, -0.125, 0.125, h0, h0 + 0.125), ([1, 0, 0], [0, 1, 0], [0, 0, 1]),
                "#2a2c33", material="plastic", settings={"label": label, "color": color, "show_value": show_value})


loaded = gate("Add", (MISSILES[0][0], "loaded"), (MISSILES[1][0], "loaded"))
ARMED_LIT = hud("MISSILES ARMED", "#ff6040", False, 3.10, 0.55)
b.link(ARMED_LIT, "on", *T(pod_up))
MSL = hud("MSL", "#8cff9a", True, 3.38, 0.55)
b.link(MSL, "value", *R(loaded))
LOCK = hud("LOCK", "#ff3030", False, 3.66, 0.55)
b.link(LOCK, "on", TARGETING, "locked")
AWAY = hud("MISSILE AWAY", "#ffd040", False, 3.10, 0.70)
b.link(AWAY, "on", *R(bgate("Timer", R(shot), seconds=1.5)))
FLARE_LIT = hud("FLARES", "#ffd040", True, 3.38, 0.70)
b.link(FLARE_LIT, "value", FLARES[0], "left")

# ---------------------------------------------------------------------------
# Checks: no two parts of different materials overlap (the game would leave
# one out), and the missiles touch nothing but their racks.
LOGIC_TYPES = {"gamepad_input", "input_block", "number_gate", "boolean_gate", "hud_indicator", "camera",
               "mouse_click", "pid_controller"}


def overlaps():
    boxes = [world_box(p_) for p_ in b.parts]
    found = []
    for i in range(len(b.parts)):
        if b.parts[i]["type"] in LOGIC_TYPES and not b.parts[i].get("settings", {}).get("visible_after_spawn"):
            continue
        for j in range(i + 1, len(b.parts)):
            if b.parts[j]["type"] in LOGIC_TYPES and not b.parts[j].get("settings", {}).get("visible_after_spawn"):
                continue
            if b.parts[i]["material"] == b.parts[j]["material"]:
                continue
            (l1, h1), (l2, h2) = boxes[i], boxes[j]
            if all(l1[k] < h2[k] - 0.01 and l2[k] < h1[k] - 0.01 for k in range(3)):
                found.append((i, b.parts[i]["type"], j, b.parts[j]["type"]))
    return found


bad = overlaps()
assert not bad, bad


def touching(i):
    lo, hi = world_box(b.parts[i])
    out = []
    for j, p_ in enumerate(b.parts):
        if j == i or (p_["type"] in LOGIC_TYPES and not p_.get("settings", {}).get("visible_after_spawn")):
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


# The pod moves on its piston alone: nothing of the car is welded to it.
assert V.SEAT not in welded_to(MISSILES[0][0], {PISTON}), "the pod is welded to the car"
for p_ in b.parts:
    assert min(p_["size"]) > 0.01, p_


def main():
    b.write(OUT)
    names = json.load(open(os.path.join(HERE, "viper.names.json"))) if os.path.exists(
        os.path.join(HERE, "viper.names.json")) else {}
    names.update({"seat": V.SEAT, "speed": V.SPEED, "piston": PISTON, "gun_L": GUNS[0], "gun_R": GUNS[1],
                  "targeting": TARGETING, "flares_L": FLARES[0], "flares_R": FLARES[1],
                  "g_armed": armed, "g_pod_up": pod_up, "g_shot": shot, "g_guns": guns_on,
                  "steer_L": V.STEERS[1], "steer_R": V.STEERS[-1],
                  "motor_FL": V.FRONT_MOTORS[1], "motor_FR": V.FRONT_MOTORS[-1],
                  "motor_RL": V.REAR_MOTORS[1], "motor_RR": V.REAR_MOTORS[-1],
                  "spring_FL": V.SPRINGS[(1, "F")], "spring_FR": V.SPRINGS[(-1, "F")],
                  "spring_RL": V.SPRINGS[(1, "R")], "spring_RR": V.SPRINGS[(-1, "R")]})
    for i, (rack, rocket, fuse, warhead) in enumerate(MISSILES):
        names["mrack_%d" % i] = rack
        names["missile_%d" % i] = rocket
        names["mwarhead_%d" % i] = warhead
    with open(os.path.join(HERE, "viper_interceptor.names.json"), "w") as f:
        json.dump(names, f)
    mass, cg = V.weigh(b.parts)
    print("parts %d (logic %d) | about %.0f kg | missile %.1f kg, rocket %.0f N" % (
        len(b.parts), V._logic_slot[0], mass, missile_kg, THRUST))


if __name__ == "__main__":
    main()
