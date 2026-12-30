#!/usr/bin/env python3
"""Draws converted nose legs folded all the way up (Build 94, bug 3).

The block converter (scripts/block_converter.gd, fold_start/fold_finish)
measures how far each jointed gear leg turns going up with the gear doors
shut, as built. A nose leg hits its own doors after 0 to 5 degrees, and that
angle went into each leg part's Leg fold setting, so in flight the nose wheel
folded away but its strut stayed down. The jammed fold is kept on purpose
for the gear's weight and drag (fold_x/y/z, the outline), so this changes
only the drawn angle: every part whose nearest wheel block turns its leg
(Retract angle up not 0) is drawn turned that far, about the hinge.

The hinge and the axis are the measured ones where the leg turned at all;
where it did not (the Dart's), the axis is the side-to-side one (+X: every
nose leg here folds back, build_kit.nose_gear fold=1) and the hinge is where
the upper of the nose's wheel blocks sits.

    python3 tools/straighten_nose_legs.py saves/Dart.json [more.json ...]
Each file is rewritten in place; a file with nothing to change is left alone.
"""
import json
import math
import re
import sys
from decimal import Decimal

CELL = 0.25          # m: a build cell, the unit of "pos"
MEASURED = 0.002     # rad: below this the jointed leg did not turn (as leg_fold() in block_converter.gd)


def godot_json(data):
    """As Godot writes a save: tabs, and no exponent in a number."""
    text = json.dumps(data, indent="\t")
    return re.sub(r"-?\d+(?:\.\d+)?e[-+]\d+", lambda m: format(Decimal(m.group(0)), "f"), text) + "\n"


def straighten(parts):
    wheels = [p for p in parts if p["type"] == "wheel_block"]
    turning = [w for w in wheels if float(w["settings"].get("retract_to", 0.0)) != 0.0]
    changed = 0
    for part in parts:
        fold = (part.get("settings") or {}).get("leg_fold")
        if not fold or len(fold) != 10 or not wheels:
            continue
        own = min(wheels, key=lambda w: math.dist(w["pos"], part["pos"]))
        up_angle = abs(float(own["settings"].get("retract_to", 0.0)))
        if up_angle == 0.0:
            continue   # a leg that slides (main gear): drawn as measured
        want = math.radians(up_angle)
        if float(fold[6]) > MEASURED:
            axis = [float(v) for v in fold[0:3]]
            pin = [float(v) for v in fold[3:6]]
        else:
            # The hinge: the upper of the nose's turning wheel blocks, the
            # point of its axis nearest the part.
            near = sorted(turning, key=lambda w: math.dist(w["pos"], part["pos"]))[:2]
            hinge = max(near, key=lambda w: w["pos"][1])["pos"]
            axis = [1.0, 0.0, 0.0]
            pin = [(hinge[i] - part["pos"][i]) * CELL for i in range(3)]
            along = sum(pin[i] * axis[i] for i in range(3))
            pin = [pin[i] - axis[i] * along for i in range(3)]
        new = [round(v, 4) + 0.0 for v in axis + pin + [want, 0.0, 0.0, 0.0]]
        if new != [float(v) for v in fold]:
            part["settings"]["leg_fold"] = new
            changed += 1
    return changed


if __name__ == "__main__":
    for path in sys.argv[1:]:
        with open(path) as f:
            build = json.load(f)
        n = straighten(build["parts"])
        if n:
            with open(path, "w") as f:
                f.write(godot_json(build))
        print("%s: %d leg parts drawn folded all the way" % (path, n))
