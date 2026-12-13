"""A small kit for writing Ideal World build files from Python.

Everything is in grid cells (0.25 m). A part is placed by the world box it
fills and the way its own axes point; the kit works out the size along the
part's own axes, so a wedge or a servo can be turned any quarter-turn way.
"""
import json

X0 = 128.0          # the build's centreline on the old 256-block pad
WIDE_X0 = 256.0     # and on the 512-block pad of Build 42 on


def cross(a, b):
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]


def neg(a):
    return [-a[0], -a[1], -a[2]]


def det(x, y, z):
    c = cross(y, z)
    return x[0] * c[0] + x[1] * c[1] + x[2] * c[2]


IDENT = ([1, 0, 0], [0, 1, 0], [0, 0, 1])


def r5(v):
    return round(v * 200.0) / 200.0


class Build:
    def __init__(self, name, pad_width=None):
        """pad_width: the pad's width in blocks the file is laid out for. Left
        out, the game takes it as the old 256 and centres the build on the
        wider pad as it loads."""
        self.name = name
        self.pad_width = pad_width
        self.parts = []

    # --- placing -------------------------------------------------------------
    def add(self, ptype, box, axes=IDENT, color="#18181b", material="balsa", settings=None, links=None):
        """box: (x0, x1, y0, y1, z0, z1) in cells. Returns the part's index."""
        x0, x1, y0, y1, z0, z1 = box
        assert x1 > x0 and y1 > y0 and z1 > z0, (ptype, box)
        world = [x1 - x0, y1 - y0, z1 - z0]
        xa, ya, za = [list(map(float, a)) for a in axes]
        assert abs(det(xa, ya, za) - 1.0) < 1e-6, (ptype, axes)
        size = []
        for axis in (xa, ya, za):
            k = max(range(3), key=lambda i: abs(axis[i]))
            size.append(r5(world[k]))
        part = {
            "type": ptype, "material": material, "color": color,
            "pos": [r5((x0 + x1) / 2), r5((y0 + y1) / 2), r5((z0 + z1) / 2)],
            "size": size, "x_axis": xa, "y_axis": ya, "z_axis": za,
        }
        if settings:
            part["settings"] = settings
        if links:
            part["links"] = links
        self.parts.append(part)
        return len(self.parts) - 1

    def box(self, box, color, ptype="block", **kw):
        return self.add(ptype, box, IDENT, color, **kw)

    def wedge(self, box, full_a, full_b, color, ptype="wedge", **kw):
        """A wedge whose two full faces look along full_a and full_b (outward
        world directions); the slope faces the other way."""
        x = neg(full_a)
        y = neg(full_b)
        z = cross(x, y)
        return self.add(ptype, box, (x, y, z), color, **kw)

    def corner(self, box, a, b, c, color, **kw):
        """A corner wedge with its three full faces looking along a, b, c."""
        x, y, z = neg(a), neg(b), neg(c)
        if det(x, y, z) < 0:
            y, z = z, y
        return self.add("corner_wedge", box, (x, y, z), color, **kw)

    def tri_panel(self, box, u, v, color, ptype="aero_panel_triangle", **kw):
        """A triangle panel filling box, its right angle at the corner the legs
        leave from: u is the world direction of one leg, v of the other."""
        x = list(u)
        z = neg(v)
        y = cross(z, x)
        return self.add(ptype, box, (x, y, z), color, **kw)

    def flat_tri(self, box, u, v, color, **kw):
        """A flat right-triangle plate (a thin wedge): its right angle at the
        corner the legs leave from, along world directions u and v."""
        x = list(u)
        y = list(v)
        z = cross(x, y)
        return self.add("wedge", box, (x, y, z), color, **kw)

    def along(self, ptype, box, direction, color, **kw):
        """A round part (cylinder, cone, frustum) whose own Y runs along a world
        axis direction: (0,0,1) points it at the nose."""
        y = list(direction)
        x = [1, 0, 0] if abs(y[0]) < 0.5 else [0, 1, 0]
        z = cross(x, y)
        return self.add(ptype, box, (x, y, z), color, **kw)

    def link(self, index, port, source, output):
        self.parts[index].setdefault("links", {})[port] = {"part": source, "output": output}

    def fit_carrier_gear(self, hook_reach=4.0):
        """Build 50: a tailhook under the tail and a launch bar under the nose,
        each a small part sunk into the lowest solid fuselage part there (same
        material, so it welds). Returns (hook index, bar index)."""
        solid = {"block", "wedge", "corner_wedge", "rounded_wedge", "curved_wedge", "cylinder", "half_cylinder",
                 "cone", "half_cone", "frustum", "half_frustum", "convex_curve", "pipe"}

        def bounds(p):
            half = [0.0, 0.0, 0.0]
            for axis, size in zip((p["x_axis"], p["y_axis"], p["z_axis"]), p["size"]):
                for i in range(3):
                    half[i] += abs(axis[i]) * size / 2
            return [p["pos"][i] - half[i] for i in range(3)], [p["pos"][i] + half[i] for i in range(3)]

        def overlaps(a, b):
            return all(a[0][i] < b[1][i] - 1e-4 and b[0][i] < a[1][i] - 1e-4 for i in range(3))

        boxes = [bounds(p) for p in self.parts]
        # The airframe only: logic parts sit out on the pad.
        body = [boxes[i] for i, p in enumerate(self.parts) if p["type"] in solid]
        xs = [b[0][0] for b in body] + [b[1][0] for b in body]
        zs = [b[0][2] for b in body] + [b[1][2] for b in body]
        wheels = [p for p in self.parts if p["type"] == "wheel"]
        mid_x = sum(p["pos"][0] for p in wheels) / len(wheels) if wheels else (min(xs) + max(xs)) / 2
        z_lo, z_hi = min(zs), max(zs)
        # The nose is the end the lone front wheels sit nearest.
        nose_z = max(wheels, key=lambda p: abs(p["pos"][2] - (z_lo + z_hi) / 2))["pos"][2] if wheels else z_hi
        nose_high = nose_z > (z_lo + z_hi) / 2

        def sink(ptype, centre_z, span, size, settings):
            boxes = [bounds(p) for p in self.parts]
            best = None
            for i, p in enumerate(self.parts):
                lo, hi = boxes[i]
                # A block: a sloped part's box has empty corners, where the
                # gear would not weld.
                if p["type"] != "block" or p.get("material") in ("glass", "acrylic"):
                    continue
                if any(sorted(abs(v) for v in a) != [0.0, 0.0, 1.0] for a in (p["x_axis"], p["y_axis"], p["z_axis"])):
                    continue   # turned: its box is not all solid either
                if not (lo[0] - 0.5 <= mid_x <= hi[0] + 0.5) or max(lo[2] - centre_z, centre_z - hi[2], 0.0) > span:
                    continue
                if hi[0] - lo[0] < size[0] or hi[1] - lo[1] < size[1] or hi[2] - lo[2] < size[2]:
                    continue
                if best is None or lo[1] < boxes[best][0][1]:
                    best = i
            assert best is not None, ptype
            host = self.parts[best]
            lo, hi = boxes[best]
            cz = min(max(centre_z, lo[2] + size[2] / 2), hi[2] - size[2] / 2)
            box = (mid_x - size[0] / 2, mid_x + size[0] / 2, lo[1], lo[1] + size[1], cz - size[2] / 2, cz + size[2] / 2)
            mine = ([box[0], box[2], box[4]], [box[1], box[3], box[5]])
            for i, p in enumerate(self.parts):
                if overlaps(mine, boxes[i]) and p.get("material") != host.get("material"):
                    raise AssertionError("%s would overlap a %s part" % (ptype, p.get("material")))
            return self.add(ptype, box, IDENT, host["color"], material=host.get("material", "balsa"), settings=settings)

        length = z_hi - z_lo
        tail_z = z_lo + length * 0.12 if nose_high else z_hi - length * 0.12
        hook = sink("tailhook", tail_z, length * 0.1, (1.0, 0.5, 2.0), {"reach": hook_reach})
        bar_z = nose_z - length * 0.04 if nose_high else nose_z + length * 0.04
        bar = sink("launch_bar", bar_z, length * 0.08, (1.0, 0.5, 1.0), {"key": "U"})
        return hook, bar

    def write(self, path):
        data = {"block_size_m": 0.25, "format": "ideal-world-build", "name": self.name,
                "parts": self.parts, "version": 1}
        if self.pad_width:
            data["pad_width_blocks"] = self.pad_width
        with open(path, "w") as f:
            json.dump(data, f, indent=1)


def side_box(s, dx0, dx1, y0, y1, z0, z1, x0=X0):
    """A box given by distances out from the centreline, on side s (+1 left
    of the pilot, -1 right). x0: the centreline (WIDE_X0 on the wide pad)."""
    a, b = x0 + s * dx0, x0 + s * dx1
    return (min(a, b), max(a, b), y0, y1, z0, z1)


def holes_cut(rect, holes):
    """Splits rectangle (a0, a1, b0, b1) into pieces that leave out the holes."""
    pieces = [rect]
    for h in holes:
        out = []
        for (a0, a1, b0, b1) in pieces:
            if h[1] <= a0 or h[0] >= a1 or h[3] <= b0 or h[2] >= b1:
                out.append((a0, a1, b0, b1))
                continue
            if h[0] > a0:
                out.append((a0, h[0], b0, b1))
            if h[1] < a1:
                out.append((h[1], a1, b0, b1))
            m0, m1 = max(a0, h[0]), min(a1, h[1])
            if h[2] > b0:
                out.append((m0, m1, b0, h[2]))
            if h[3] < b1:
                out.append((m0, m1, h[3], b1))
        pieces = out
    return pieces


# --- Nose landing gear -------------------------------------------------------------------

def nose_gear(b, *, x0, z_hinge, y_hinge, wheel_d, wheel_w, wheel_dx, belly, roof, well_w, fold=1,
              leg_w=None, hinge_size=None, strut_w=None, steer_size=None, skin=None, wall=None,
              material="steel", leg_color="#5a5e66", servo_color="#3a3e46", door_color="#3a3e46",
              wheel_material="aluminum", steer_torque=1000000.0, fold_angle=90.0, wells=True, wheel_friction=20.0,
              hinge_material=None, well_material=None):
    """A nose leg that swings on a hinge servo about the side-to-side axis
    and folds back (fold=1) or forward (fold=-1) into a well in the lower
    nose, with doors over the well. Everything in cells; +Z is the nose, y 0
    the ground. Returns the parts the logic needs (nose_gear_logic).

    Down, the leg stands upright with the hinge straight above the axle, so
    the jet's weight goes through the hinge's pin and not its motor. A brake
    on the same pin locks it down (the down-lock: rolling drag and bumps
    would otherwise turn an aft-folding leg toward retracting), and a stop on
    the well's wall stops it going past upright the other way. The steering
    servo is on the leg below the hinge.

    The well runs from belly (the underside of the skin) up to roof, and
    from the hinge to past where the wheels lie folded; well_w is its half
    width. The caller cuts the well's hole in its belly skin and keeps
    everything else out of that space; the cockpit floor must be above roof.
    """
    hs = hinge_size or max(0.6, round(wheel_d * 0.35 * 4) / 4)
    lw = leg_w or hs
    sw = strut_w or hs * 0.7
    ss = steer_size or hs
    skin = skin or 0.25
    wall = wall or 0.25
    r = wheel_d / 2.0
    axle_y = r
    L = y_hinge - axle_y
    f = fold
    assert y_hinge - r >= belly + skin + 0.1 - 1e-6, ("nose gear: folded wheels would stick out of the belly",
                                                     y_hinge - r, belly + skin)
    assert y_hinge + max(r, hs / 2) + 0.1 <= roof + 1e-6, ("nose gear: folded wheels would reach past the roof",
                                                          y_hinge + r, roof)
    assert well_w >= wheel_dx + wheel_w / 2 + 0.2, ("nose gear: well too narrow for the wheels", well_w)
    hmat = hinge_material or material
    wmat = well_material or material
    sn = lambda v: round(v * 100.0) / 100.0   # noqa: E731

    real = b

    class _Snap:
        # Every edge on a hundredth of a cell, so neighbouring pieces meet
        # exactly and never overlap by a rounding.
        def add(self, ptype, bx, *a, **kw):
            return real.add(ptype, tuple(sn(v) for v in bx), *a, **kw)
    b = _Snap()
    X = lambda dx0, dx1: (x0 + dx0, x0 + dx1)   # noqa: E731
    # The well's ends: the hinge end just past the leg's top, the far end
    # past the folded wheels.
    gap = 0.1
    near = z_hinge + f * (hs / 2 + gap)
    far = z_hinge - f * (L + r + 0.4)
    wz0, wz1 = min(near, far), max(near, far)
    out = {"well": (x0 - well_w, x0 + well_w, wz0, wz1), "doors": []}

    def box(bx, color, mat=material, ptype="block"):
        return b.add(ptype, bx, ([1, 0, 0], [0, 1, 0], [0, 0, 1]), color, material=mat)

    def wbox(bx):
        return box(bx, door_color, wmat)

    if wells:
        # Side walls, roof, and the two end walls (the hinge end is the stop).
        for s in (1, -1):
            a, c = sorted((x0 + s * well_w, x0 + s * (well_w + wall)))
            wbox((a, c, belly + skin, roof + wall, wz0, wz1))
        wbox((x0 - well_w - wall, x0 + well_w + wall, roof, roof + wall, wz0, wz1))
        if f > 0:
            wbox((x0 - well_w, x0 + well_w, belly + skin, roof, wz1, wz1 + wall))
            wbox((x0 - well_w, x0 + well_w, belly + skin, roof, wz0 - wall, wz0))
        else:
            wbox((x0 - well_w, x0 + well_w, belly + skin, roof, wz0 - wall, wz0))
            wbox((x0 - well_w, x0 + well_w, belly + skin, roof, wz1, wz1 + wall))
        # The stop: from the hinge-end wall to just short of the strut, low
        # down, so the leg can't swing past upright.
        stop_y0 = max(belly + skin + 0.05, axle_y + r + 0.3)
        stop_y1 = min(stop_y0 + 0.6, y_hinge - hs / 2 - 0.2)
        if stop_y1 > stop_y0 + 0.1:
            face = z_hinge + f * (sw / 2 + gap)
            za, zb = sorted((face, near))
            if zb - za > 0.05:
                wbox((x0 - sw / 2, x0 + sw / 2, stop_y0, stop_y1, za, zb))

    zc = (z_hinge - hs / 2, z_hinge + hs / 2)
    yc = (y_hinge - hs / 2, y_hinge + hs / 2)
    # The hinge servo on the left of the leg, its top (+Y) facing the leg
    # (+X); positive turns about +X, swinging the bottom back (-Z).
    hinge = b.add("servo", (*X(-lw / 2 - hs, -lw / 2), *yc, *zc), ([0, 0, 1], [1, 0, 0], [0, 1, 0]), servo_color,
                  material=hmat,
                  settings={"default_angle": 0.0, "positive_angle": f * fold_angle, "negative_angle": 0.0,
                            "speed": 45.0, "easing": 200.0, "max_torque": 1000000.0,
                            "when_idle": "Hold position"})
    # Its mount: out to the well's left wall.
    box((x0 - well_w, x0 - lw / 2 - hs, *yc, *zc), servo_color, hmat)
    # The leg's head between the servo and the brake, as deep (fore and aft)
    # as the strut, so the lock pin can drop in right behind it.
    zs = (z_hinge - sw / 2, z_hinge + sw / 2)
    box((*X(-lw / 2, lw / 2), *yc, *zs), leg_color)
    # The down-lock pin: a piston on the well's roof, just behind the leg on
    # the side the leg folds to. Down, it pushes a pin down past the leg's
    # head, so the leg can't swing toward folding however hard the wheels
    # are dragged; it is drawn up out of the way before the leg folds. Drawn
    # up, it sits above where the folding leg passes.
    pin_gap = 0.05
    pw = sw * 0.8
    pd = min(hs * 0.6, 1.0)
    p_near = z_hinge - f * (sw / 2 + pin_gap)
    p_far = p_near - f * pd
    pz = (min(p_near, p_far), max(p_near, p_far))
    hp = min(1.0, (roof - y_hinge) * 0.3)
    pin_bot = y_hinge + sw / 2 + 0.1
    pin_top = roof - hp
    assert pin_top - pin_bot >= 0.4, ("nose gear: no room above the folded leg for the lock pin", pin_top - pin_bot)
    # Reach as far down the strut as the skin allows, so the pin bears on
    # the strut well below the hinge, not beside it.
    pin_low = min(belly + skin + 0.3, y_hinge - hs / 2 - 0.5)
    stroke = pin_bot - pin_low
    pin = b.add("piston", (*X(-pw / 2, pw / 2), pin_top, roof, *pz), ([1, 0, 0], [0, -1, 0], [0, 0, -1]), servo_color,
                material=hmat,
                settings={"current_length": 0.0, "target_length": round(stroke, 3), "max_length": round(stroke, 3),
                          "speed": 2.0, "easing": 20.0, "max_force": 100000000.0,
                          "when_idle": "Return to starting length"})
    # Heavy, so the slide it rides on stays stiff against the strut.
    box((*X(-pw / 2, pw / 2), pin_bot, pin_top, *pz), leg_color, "tungsten")
    # The down-lock: a brake on the same pin, its caliper (+X face) held up
    # to the well's roof by a bracket.
    brake = b.add("brake", (*X(lw / 2, lw / 2 + hs), *yc, *zc), ([0, 1, 0], [1, 0, 0], [0, 0, -1]), servo_color,
                  material=hmat, settings={"max_torque": 1000000.0})
    box((*X(lw / 2 + 0.15 * hs, lw / 2 + hs), y_hinge + hs / 2, roof, *zc), servo_color, hmat)
    # The strut down to the steering servo, the steering servo (top down),
    # and the fork with the axle.
    fork_h = max(0.3, r * 0.5)
    steer_bot = axle_y + fork_h
    steer_top = steer_bot + ss
    assert steer_top < y_hinge - hs / 2 - 0.05, ("nose gear: leg too short for the steering servo", steer_top)
    box((*X(-sw / 2, sw / 2), steer_top, y_hinge - hs / 2, z_hinge - sw / 2, z_hinge + sw / 2), leg_color)
    steer = b.add("servo", (*X(-ss / 2, ss / 2), steer_bot, steer_top, z_hinge - ss / 2, z_hinge + ss / 2),
                  ([1, 0, 0], [0, -1, 0], [0, 0, -1]), servo_color, material=material,
                  settings={"default_angle": 0.0, "positive_angle": 35.0, "negative_angle": -35.0,
                            "speed": 60.0, "easing": 400.0, "max_torque": steer_torque,
                            "when_idle": "Return to default angle"})
    fk = min(ss, wheel_d * 0.3)
    box((*X(-(wheel_dx - wheel_w / 2), wheel_dx - wheel_w / 2), axle_y - fk / 2, steer_bot,
         z_hinge - fk / 2, z_hinge + fk / 2), leg_color)
    for o in (-wheel_dx, wheel_dx):
        b.add("wheel", (*X(o - wheel_w / 2, o + wheel_w / 2), 0.0, wheel_d, z_hinge - r, z_hinge + r),
              ([1, 0, 0], [0, 1, 0], [0, 0, 1]), "#151515", material=wheel_material,
              settings={"free_spinning": True, "friction": wheel_friction})

    # Doors: one along each side of the well, hinged at its edge, swinging
    # down. Their inner edges meet in the middle, but for a notch the strut
    # stands in with the leg down.
    dt = min(0.6, well_w * 0.3)
    notch = (z_hinge - sw / 2 - gap, z_hinge + sw / 2 + gap)
    for s in (1, -1):
        across = (-s, 0, 0)
        x_axis = cross(list(across), [0, 1, 0])
        a, c = sorted((x0 + s * (well_w - dt), x0 + s * well_w))
        servo = b.add("door_hinge_servo", (a, c, belly, belly + dt, wz0 + 0.05, wz1 - 0.05),
                      (x_axis, list(across), [0, 1, 0]), door_color, material=wmat,
                      settings={"default_angle": 0.0, "positive_angle": -100.0, "negative_angle": 0.0,
                                "speed": 240.0, "easing": 2000.0, "max_torque": 1000000.0,
                                "when_idle": "Return to default angle"})
        out["doors"].append(servo)
        pieces = [(wz0 + 0.05, notch[0], 0.02), (notch[0], notch[1], sw / 2 + gap), (notch[1], wz1 - 0.05, 0.02)]
        for (za, zb, inner) in pieces:
            if zb - za < 0.05:
                continue
            a, c = sorted((x0 + s * inner, x0 + s * (well_w - dt)))
            b.add("block", (a, c, belly, belly + skin, za, zb), ([1, 0, 0], [0, 1, 0], [0, 0, 1]), door_color,
                  material=wmat)
    out.update({"hinge": hinge, "brake": brake, "steer": steer, "pin": pin, "fold_angle": fold_angle,
                "leg_length": L, "axle_y": axle_y})
    return out


def nose_gear_logic(b, logic, gear, gear_up):
    """The nose gear's sequence. gear_up: (part, output) that is on while the
    gear should be up. Going either way the doors open first, then the leg
    swings, then the doors close; the brake holds the leg while it is down.
    Returns the gates, for test readouts."""
    def bg(op, a=None, b_=None):
        links = {}
        if a is not None:
            links["a"] = a
        if b_ is not None:
            links["b"] = b_
        return logic("boolean_gate", {"operation": op, "seconds": 1.0}, links)

    def ng(op, a=None, value=0.0):
        return logic("number_gate", {"operation": op, "value": value}, {"a": a} if a is not None else None)

    leg = ng("Absolute value", (gear["hinge"], "angle"))
    leg_up = ng("Compare", (leg, "result"), gear["fold_angle"] - 3.0)
    leg_moved = ng("Compare", (leg, "result"), 2.0)
    leg_down = bg("NOT", (leg_moved, "is_true"))
    want_down = bg("NOT", gear_up)
    # The down-lock latches on once the leg is down with the gear wanted
    # down, and lets go only when the gear is asked up, so a knock that moves
    # the leg a little can't unlock it.
    down_now = bg("AND", (want_down, "result"), (leg_down, "result"))
    lock = bg("Latch", (down_now, "result"), gear_up)
    unlocked = bg("NOT", (lock, "result"))
    not_up = bg("NOT", (leg_up, "is_true"))
    going_up = bg("AND", gear_up, (not_up, "result"))
    moved_free = bg("AND", (leg_moved, "is_true"), (unlocked, "result"))
    going_down = bg("AND", (want_down, "result"), (moved_free, "result"))
    doors_cmd = bg("OR", (going_up, "result"), (going_down, "result"))
    door = ng("Absolute value", (gear["doors"][0], "angle"))
    doors_open = ng("Compare", (door, "result"), 90.0)
    # The lock pin goes in once the leg is locked down and comes out as soon
    # as the gear is asked up; the leg folds only with the pin out.
    pin_out = ng("Compare", (gear["pin"], "length"), 0.05)
    pin_in = bg("NOT", (pin_out, "is_true"))
    clear = bg("AND", (doors_open, "is_true"), (pin_in, "result"))
    swing_up = bg("AND", gear_up, (clear, "result"))
    # Down, the servo keeps driving the leg to upright: while the doors are
    # open on the way down, and on from there while it is locked.
    down_drive = bg("OR", (doors_open, "is_true"), (lock, "result"))
    swing_down = bg("AND", (want_down, "result"), (down_drive, "result"))
    for d in gear["doors"]:
        b.link(d, "go_positive", doors_cmd, "result")
    b.link(gear["hinge"], "go_positive", swing_up, "result")
    b.link(gear["hinge"], "go_negative", swing_down, "result")
    b.link(gear["brake"], "brake", lock, "result")
    b.link(gear["pin"], "extend", lock, "result")
    return {"doors_cmd": doors_cmd, "doors_open": doors_open, "lock": lock, "leg_up": leg_up}
