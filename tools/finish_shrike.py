"""The last step of making the Shrike: the two things the converter
(tools/convert_blocks.gd) leaves undone.

    python3 tools/make_shrike.py /tmp/Shrike.json
    godot --headless --path . -s tools/convert_blocks.gd -- /tmp/Shrike.json --names /tmp/Shrike.json.names.json
    python3 tools/finish_shrike.py /tmp/Shrike.json
    cp /tmp/Shrike.json saves/Shrike.json

1. The gear folds all the way. The converter measures how far each jointed
   gear leg goes up with the build held still and its gear doors shut, as
   built, so a leg that meets its own doors stops there, and is then drawn
   stopping short in the air: a nose strut left hanging out, main wheels
   proud of the belly. The nose leg gets its wheel's whole retract angle
   about the hinge, and the main legs their pistons' whole travel.
2. The main wheels' parking brake, on the gate make_shrike.py made for it
   (g_park in the names file, which must sit beside the build).

The F-35 Mini (make_f35_mini.py) is finished by it too. Running it twice
changes nothing.
"""
import json
import math
import sys

CELL = 0.25              # m
BRAKE_TORQUE = 12000.0   # N m, each main wheel


def straighten(parts):
    wheels = [p for p in parts if p["type"] == "wheel_block"]

    def wheel_of(part):
        return min(wheels, key=lambda w: math.dist(w["pos"], part["pos"]))["settings"]

    for w in wheels:
        s = w["settings"]
        if s["retract_to"] == 0.0 and s["retract_up"] != s["retract_from"]:
            s["retract_speed"] = round(s["retract_speed"] * s["retract_from"] / s["retract_up"], 3)
            s["retract_up"] = s["retract_from"]
    # The nose leg's hinge is where the upper of its two wheel blocks sits.
    pin = max((w for w in wheels if w["settings"]["retract_to"] != 0.0), key=lambda w: w["pos"][1])["pos"]
    for p in parts:
        fold = (p.get("settings") or {}).get("leg_fold")
        if not fold:
            continue
        s = wheel_of(p)
        if s["retract_to"] != 0.0:
            new = [1.0, 0.0, 0.0, 0.0] + [(pin[i] - p["pos"][i]) * CELL for i in (1, 2)]
            new += [math.copysign(math.radians(abs(s["retract_to"])), fold[6]), 0.0, 0.0, 0.0]
        else:
            new = [0.0] * 8 + [s["retract_from"] * CELL, 0.0]
        p["settings"]["leg_fold"] = [round(v, 4) for v in new]


def brakes(parts, gate):
    for p in parts:
        if p["type"] == "wheel_block" and p["settings"]["retract_to"] == 0.0:
            p["settings"]["max_torque"] = BRAKE_TORQUE
            p.setdefault("links", {})["brake"] = {"part": gate, "output": "result"}


if __name__ == "__main__":
    path = sys.argv[1]
    with open(path) as f:
        build = json.load(f)
    with open(path + ".names.json") as f:
        names = json.load(f)
    straighten(build["parts"])
    brakes(build["parts"], names["g_park"])
    with open(path, "w") as f:
        json.dump(build, f, indent="\t", sort_keys=True)
    print("gear legs and brakes done")
