"""Builds the Skimmer, a small ground-effect craft for trying Build 66's
ground effect: a light hull that floats, a low wide wing, a T-tail and two
thrusters. Only parts that already exist.

    python3 tools/make_skimmer.py saves/Skimmer.json

Keys: K thrust; W / S nose up / down (the all-moving tailplane);
A / D yaw left / right (the rudder). It takes off from the water (or slides
off the pad) and flies best within a metre or two of the surface, where its
wing is in ground effect.
"""
import json
import sys

OUT = sys.argv[1] if len(sys.argv) > 1 else "saves/Skimmer.json"
CELL = 0.25
CX, CZ = 128.0, 128.0          # the middle of the pad, in cells
MAT = "cobalt_titanium"

IDENTITY = ([1, 0, 0], [0, 1, 0], [0, 0, 1])
# A servo whose top faces +X / -X (it turns about that axis).
TOP_RIGHT = ([0, -1, 0], [1, 0, 0], [0, 0, 1])
TOP_LEFT = ([0, 1, 0], [-1, 0, 0], [0, 0, 1])
# A panel standing on edge, its flat faces looking along X.
ON_EDGE = ([0, -1, 0], [1, 0, 0], [0, 0, 1])

parts = []


def put(kind, centre_m, size_m, axes=IDENTITY, color="#d8dadc", settings=None, links=None, material=MAT):
    """centre in metres from the pad middle (x right, y up, z back), size in
    metres along the part's own axes."""
    part = {
        "type": kind, "material": material, "color": color,
        "pos": [round(CX + centre_m[0] / CELL, 4), round(centre_m[1] / CELL, 4), round(CZ + centre_m[2] / CELL, 4)],
        "size": [round(s / CELL, 4) for s in size_m],
        "x_axis": axes[0], "y_axis": axes[1], "z_axis": axes[2],
    }
    if settings:
        part["settings"] = settings
    if links:
        part["links"] = links
    parts.append(part)
    return len(parts) - 1


HULL_W, HULL_H, HULL_L = 0.8, 0.5, 7.0
PANEL = 0.125 * CELL           # an aero panel's thickness
THRUST = float(sys.argv[2]) if len(sys.argv) > 2 else 2500.0   # newtons, each
TRIM = float(sys.argv[3]) if len(sys.argv) > 3 else 0.0        # degrees of tailplane

# Hull: one long block, bottom on the pad. Nose at -Z.
put("block", (0, HULL_H / 2, 0), (HULL_W, HULL_H, HULL_L), color="#e8e4da")
# Seat near the front, facing -Z.
seat = put("seat", (0, HULL_H + 0.375, -2.0), (0.75, 0.75, 0.75), color="#2a2d33", settings={"g_proof": True})

# Main wing: two halves on the hull's sides, low (like an ekranoplan),
# 9 m span with the hull, 2.5 m chord.
WING_Y = 0.15
WING_Z = 0.2
half_span = 4.1
for side in (-1, 1):
    x = side * (HULL_W / 2 + half_span / 2)
    put("aero_panel", (x, WING_Y, WING_Z), (half_span, PANEL, 2.5))
    # End plates at the tips keep the air under the wing (and are what it
    # rests on at the water's edge).
    put("block", (side * (HULL_W / 2 + half_span + 0.05), WING_Y, WING_Z), (0.1, 0.3, 2.5), color="#e8e4da")

# Fin on the hull's tail, and a rudder behind it on its own servo.
FIN_Z = 2.9
put("block", (0, HULL_H + 1.0, FIN_Z), (0.25, 2.0, 1.0), color="#e8e4da")
rudder_servo = put("servo", (0, HULL_H + 0.125, 3.55), (0.25, 0.25, 0.25), color="#2a2d33",
                   settings={"default_angle": 0.0, "positive_angle": 20.0, "negative_angle": -20.0,
                             "speed": 90.0, "easing": 600.0, "max_torque": 300000.0,
                             "when_idle": "Return to default angle"})
put("aero_panel", (0, HULL_H + 0.25 + 0.75, 3.45 + 0.4), (1.5, PANEL, 0.75), axes=ON_EDGE)

# All-moving tailplane: a half on a servo either side of the fin's top.
TAIL_Y = HULL_H + 1.875
elevators = []
for side, axes in ((1, TOP_RIGHT), (-1, TOP_LEFT)):
    elevators.append(put("servo", (side * 0.25, TAIL_Y, FIN_Z), (0.25, 0.25, 0.25), axes=axes, color="#2a2d33",
                         settings={"default_angle": side * TRIM, "positive_angle": side * TRIM + 6.0, "negative_angle": side * TRIM - 6.0,
                                   "speed": 90.0, "easing": 600.0, "max_torque": 300000.0,
                                   "when_idle": "Return to default angle"}))
    put("aero_panel", (side * (0.375 + 1.0), TAIL_Y, FIN_Z), (2.0, PANEL, 1.0))

# Two thrusters on the hull's sides behind the wing, low, so their push
# runs close to the centre of mass and doesn't tip the nose.
thrusters = []
for side in (-1, 1):
    thrusters.append(put("thruster", (side * (HULL_W / 2 + 0.2), 0.25, 1.6), (0.4, 0.4, 0.4), color="#0b0b0d",
                         settings={"thrust": THRUST}))

# Keys (input blocks sit on the pad's logic area, off the craft).
def key(name, x):
    return put("input_block", ((x - CX) * CELL, 0.0625, (4.5 - CZ) * CELL), (0.25, 0.125, 0.25),
               color="#2a2c33", material="plastic",
               settings={"key": name, "mode": "Hold", "output": "Boolean", "second_key": ""})

k = key("K", 6.0)
w = key("W", 7.5)
s = key("S", 9.0)
a = key("A", 10.5)
d = key("D", 12.0)

for index in thrusters:
    parts[index]["links"] = {"on": {"part": k, "output": "pressed"}}
# W (nose up) tilts the tailplane's leading edge down on both halves, so
# the tail pushes down. A positive angle on the right servo (its top faces
# +X) lifts the leading edge; the left one faces -X, so its angles count
# the other way.
parts[elevators[0]]["links"] = {"go_positive": {"part": s, "output": "pressed"}, "go_negative": {"part": w, "output": "pressed"}}
parts[elevators[1]]["links"] = {"go_positive": {"part": w, "output": "pressed"}, "go_negative": {"part": s, "output": "pressed"}}
parts[rudder_servo]["links"] = {"go_positive": {"part": a, "output": "pressed"}, "go_negative": {"part": d, "output": "pressed"}}

json.dump({"block_size_m": CELL, "format": "ideal-world-build", "name": "Skimmer", "parts": parts, "version": 1},
          open(OUT, "w"), indent=1)
print("wrote", OUT, len(parts), "parts")
