"""Shared weapons, sensors and defences for the fleet's new marks (the J-27
Mark 2, F-14 Tomcat Mark 3, B-1B Lancer Mark 2, B-2 Spirit Mark 2) and the
SR-72, so they all fight the way the F-35 does.

    from weapons_kit import Arsenal
    arms = Arsenal(b, logic, gate, bgate, pad, key)
    arms.missile(...); arms.bomb(...); arms.radar(...); arms.dispensers(...)
    arms.ecm(...); arms.stealth(...)
    arms.wire(dist_sensor, ...)          # controls, HUD

Everything is in cells (0.25 m), the nose along +Z, up +Y, the pilot's left
+X, as in build_kit.

The control layout is the F-35's:
    Circle (or R)        one missile a press, a side at a time
    Square (or T)        one bomb a press (the bay doors open first)
    Cross (or Y)         a salvo of flares and chaff, and the ECM jams
    Triangle (or LMB)    guns (wired by each plane, which knows its guns)
    D-pad up (or G)      gear (each plane's own)

Missiles: each hangs on a reload gate. A press lets go the first loaded rack
in line (the line alternates sides, so the plane stays balanced); the missile
drops clear on its own push and weight, its motor lights a moment later, and
its seeker turns it onto its target: air targets first, then ground ones,
with an all-round close zone, cued by the radar when nothing is in its own
cone, and split from the others let go at the same moment. The rack hangs a
fresh missile after its reload time; the warhead's safe time is longer than
the fall, so a fresh missile touching the last one can't set it off.

Bombs: the same with ground seekers and no motor, dropped only above a floor
clear of their own blast.
"""
import math
import os
import re

from build_kit import IDENT

FWD = (0, 0, 1)
AFT = (0, 0, -1)

# Share of each part's box it fills, for weighing (as in the generators).
FILL = {"wedge": 0.5, "corner_wedge": 1 / 6, "cylinder": 0.785, "cone": 0.262, "pipe": 0.283,
        "half_cylinder": 0.785, "half_cone": 0.262, "half_frustum": 0.458, "rounded_wedge": 0.524,
        "curved_wedge": 0.667, "convex_curve": 0.785, "aero_panel_triangle": 0.5,
        "aero_panel_triangle_dragless": 0.5, "aero_panel_triangle_skin": 0.5, "impact_detector": 0.4,
        "explosive_block": 0.8, "reload_gate": 0.8, "seeker": 0.4, "solid_rocket": 0.5}
NO_WEIGHT = {"gamepad_input", "input_block", "number_gate", "boolean_gate", "pid_controller", "pwm_generator",
             "camera", "hud_indicator", "mouse_click"}

_DENSITY = {}


def density(name):
    if name not in _DENSITY:
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "scripts", "material_library.gd")
        m = re.search(r'"%s":\s*\{[^}]*?"density":\s*([0-9.]+)' % name, open(path).read())
        _DENSITY[name] = float(m.group(1)) if m else 1000.0
    return _DENSITY[name]


def part_mass(p):
    if p["type"] in NO_WEIGHT:
        return 0.0
    vol = p["size"][0] * p["size"][1] * p["size"][2] * 0.25 ** 3 * FILL.get(p["type"], 1.0)
    return vol * density(p.get("material", "balsa"))


# Seeker settings. Missiles look for air targets first, then ground ones; bombs
# only for ground targets. Both see all round close in.
def missile_seek(range_m=6500.0, cone=30.0, all_round=2000.0, turn_g=60.0, delay=1.2, fuse=40.0):
    return {"looks_for": "Air, then ground", "range": range_m, "cone": cone, "all_round": all_round,
            "steer": "When let go", "turn_g": turn_g, "delay": delay, "fuse": fuse, "spread": True}


def bomb_seek(range_m=6500.0, cone=75.0, all_round=2000.0, turn_g=25.0, delay=0.6, fuse=25.0):
    return {"looks_for": "Ground targets", "range": range_m, "cone": cone, "all_round": all_round,
            "steer": "When let go", "turn_g": turn_g, "delay": delay, "fuse": fuse, "spread": True}


def R(i):
    return (i, "result")


def P(i):
    return (i, "pressed")


def T(i):
    return (i, "is_true")


class Arsenal:
    def __init__(self, b, logic, gate, bgate, pad, key, material="cobalt_titanium", white="#e9e9e6",
                 red="#b0121c", dark="#24252a", metal="#55585f"):
        self.b, self.logic, self.gate, self.bgate, self.pad, self.key = b, logic, gate, bgate, pad, key
        self.mat = material
        self.white, self.red, self.dark, self.metal = white, red, dark, metal
        self.missiles = []        # (rack, rocket, fuse, warhead, seeker)
        self.bombs = []           # (rack, fuse, warhead, seeker)
        self.missile_parts = []   # each missile's part indices
        self.bomb_parts = []
        self.dispensers = []
        self.ecm_pod = None
        self.stealth_sys = None
        self.radar_part = None
        self.pod = None
        self.missile_g = 25.0
        # The motor and the warhead are the heavy middle of a missile: denser
        # than the alloy, so a thin missile carries its speed against the drag
        # (all alloy, it weighed 61 kg and topped out near 340 m/s). The motor
        # is carbon fibre: a plastic one broke at its joint on the rack in a
        # fast climb (56 MPa, past plastic's 40 MPa).
        self.missile_core = "plastic"
        self.missile_motor = "carbon_fiber"
        # A bomb's warhead is steel, like a real bomb's case. All alloy, a
        # bomb weighed about 70 kg: its fins and body slowed it from 240 to
        # about 45 m/s and it glided past the end of a 50 s test run.
        self.bomb_core = "steel"

    # --- the payload ------------------------------------------------------------
    def _add(self, store, ptype, box, axes, color, **kw):
        kw.setdefault("material", self.mat)
        i = self.b.add(ptype, box, axes, color, **kw)
        store.append(i)
        return i

    def _round(self, store, ptype, cx, yc, r, z0, z1, direction, color):
        x = [1, 0, 0]
        y = list(direction)
        z = [x[1] * y[2] - x[2] * y[1], x[2] * y[0] - x[0] * y[2], x[0] * y[1] - x[1] * y[0]]
        return self._add(store, ptype, (cx - r, cx + r, yc - r, yc + r, z0, z1), (x, y, z), color)

    def _fins(self, store, cx, yc, r, z0, chord, span, ways, color):
        for (ux, uy) in ways:
            if ux:
                xa = cx + ux * r
                fb = (min(xa, xa + ux * span), max(xa, xa + ux * span), yc - 0.05, yc + 0.05, z0, z0 + chord)
            else:
                ya = yc + uy * r
                fb = (cx - 0.05, cx + 0.05, min(ya, ya + uy * span), max(ya, ya + uy * span), z0, z0 + chord)
            store.append(self.b.tri_panel(fb, (ux, uy, 0), FWD, color, material=self.mat))

    def _guts(self, store, cx, yc, inner, z_front, seek):
        """Seeker (front forward), contact fuse and the OR gate between them,
        in a body whose front inside is at z_front."""
        q = inner / 2
        k = max(0.4, inner / 2)
        seek_i = self._add(store, "seeker", (cx - q, cx + q, yc - q, yc + q, z_front - k, z_front),
                           ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), self.dark, settings=dict(seek))
        det = self._add(store, "impact_detector", (cx - q, cx + q, yc - q, yc + q, z_front - 2 * k, z_front - k),
                        IDENT, self.red, settings={"threshold": 150.0, "pulse": 0.2})
        fuse = self._add(store, "boolean_gate", (cx - q, cx + q, yc - q / 2, yc + q / 2, z_front - 3 * k,
                                                 z_front - 2 * k), IDENT, self.dark,
                         settings={"operation": "OR", "seconds": 1.0, "visible_after_spawn": True},
                         links={"a": {"part": det, "output": "triggered"}, "b": {"part": seek_i, "output": "near"}})
        return seek_i, fuse

    def missile(self, cx, yc, z, rail_top, length=19.0, d=1.2, seek=None, blast=100.0, reload=0.8, safe=2.0,
                push=12.0, burn=8.0, color=None, band=None, fins_down=True, fins=0.6):
        """A missile `length` cells long and `d` across, its middle at (cx, yc),
        its tail at z, nose forward, hung on a reload gate reaching up to
        rail_top. Fins out to the sides and down (and up, if not fins_down:
        for a missile in a bay with room above), the tail's `fins` of its width
        long and the front ones 0.4 of it at most."""
        color = color or self.white
        band = band or self.red
        seek = seek or missile_seek()
        store = []
        r = d / 2
        k = length / 19.0
        rocket = self._add(store, "solid_rocket", (cx - r, cx + r, yc - r, yc + r, z, z + 7.0 * k),
                           ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), color,
                           settings={"thrust": 0.0, "burn_time": burn, "ideal": False}, material=self.missile_motor)
        self._round(store, "cylinder", cx, yc, r, z + 7.0 * k, z + 12.0 * k, FWD, color)
        seek_i, fuse = self._guts(store, cx, yc, d * 0.7, z + 12.0 * k, seek)
        self._round(store, "cylinder", cx, yc, r, z + 12.0 * k, z + 13.4 * k, FWD, band)
        exp = self._add(store, "explosive_block", (cx - r, cx + r, yc - r, yc + r, z + 13.4 * k, z + 16.0 * k),
                        IDENT, color, settings={"blast_radius": blast}, material=self.missile_core)
        self._round(store, "cone", cx, yc, r, z + 16.0 * k, z + 19.0 * k, FWD, color)
        ways = [(1, 0), (-1, 0), (0, -1)] if fins_down else [(1, 0), (-1, 0)]
        self._fins(store, cx, yc, r, z, 2.2 * k, fins * d, ways, color)
        self._fins(store, cx, yc, r, z + 13.6 * k, 1.5 * k, min(0.4, fins) * d, ways, color)
        rack = self._add(store, "reload_gate", (cx - 0.25, cx + 0.25, yc + r, rail_top, z + 5.0 * k, z + 13.0 * k),
                         ([1, 0, 0], [0, -1, 0], [0, 0, -1]), self.metal,
                         settings={"reload_time": reload, "reloads": 0.0, "safe_time": safe, "push_speed": push})
        self.missiles.append((rack, rocket, fuse, exp, seek_i))
        self.missile_parts.append(store)
        return rack

    def bomb(self, cx, yc, z, rail_top, length=12.0, d=1.6, seek=None, blast=500.0, reload=0.8, safe=2.0,
             push=4.0, color=None, band=None, nose_color=None):
        """A guided bomb, its tail at z, nose forward, on a reload gate."""
        color = color or self.white
        band = band or self.red
        seek = seek or bomb_seek()
        store = []
        r = d / 2
        k = length / 12.0
        # Section ends on a 0.01-cell grid: unrounded (a 10-cell bomb has
        # k = 0.833...) the saved file's rounding made the steel warhead
        # overlap the alloy body by a hair, and the game left it out on load.
        zk = lambda f: round((z + f * k) * 100.0) / 100.0   # noqa: E731
        self._round(store, "cone", cx, yc, r, zk(0), zk(1.5), AFT, color)
        self._round(store, "cylinder", cx, yc, r, zk(1.5), zk(6.5), FWD, color)
        seek_i, fuse = self._guts(store, cx, yc, d * 0.6, zk(6.5), seek)
        self._round(store, "cylinder", cx, yc, r, zk(6.5), zk(7.5), FWD, band)
        exp = self._add(store, "explosive_block", (cx - r, cx + r, yc - r, yc + r, zk(7.5), zk(10.5)),
                        IDENT, color, settings={"blast_radius": blast}, material=self.bomb_core)
        self._round(store, "cone", cx, yc, r, zk(10.5), zk(12.0), FWD, nose_color or color)
        self._fins(store, cx, yc, r, zk(0.2), zk(2.2) - zk(0.2), 0.35 * d, [(1, 0), (-1, 0), (0, -1), (0, 1)], color)
        rack = self._add(store, "reload_gate", (cx - 0.25, cx + 0.25, yc + r, rail_top, z + 3.0 * k, z + 9.0 * k),
                         ([1, 0, 0], [0, -1, 0], [0, 0, -1]), self.metal,
                         settings={"reload_time": reload, "reloads": 0.0, "safe_time": safe, "push_speed": push})
        self.bombs.append((rack, fuse, exp, seek_i))
        self.bomb_parts.append(store)
        return rack

    # --- sensors and defences ---------------------------------------------------
    def radar(self, box, range_m, color=None):
        self.radar_part = self.b.add("radar", box, IDENT, color or self.white, material=self.mat,
                                     settings={"range": range_m})
        return self.radar_part

    def targeting_pod(self, box, range_m=6500.0, cone=60.0, all_round=0.0):
        """A ground seeker that only looks, pointing down and ahead from the
        nose: it draws the lock box on the ground target before a drop."""
        self.pod = self.b.add("seeker", box, ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), self.dark, material=self.mat,
                              settings={"looks_for": "Ground targets", "range": range_m, "cone": cone,
                                        "all_round": all_round, "steer": "Never", "turn_g": 0.0, "delay": 0.0,
                                        "fuse": 0.0, "spread": False})
        return self.pod

    def dispenser(self, box, kind, salvo=4.0, gap=0.12, load=30.0):
        """Flares or chaff, the tubes (its -Y face) down."""
        i = self.b.add("countermeasures", box, IDENT, self.dark, material=self.mat,
                       settings={"kind": kind, "salvo": salvo, "gap": gap, "load": load})
        self.dispensers.append(i)
        return i

    def ecm(self, box, burst=8.0, cooldown=20.0):
        self.ecm_pod = self.b.add("ecm_pod", box, IDENT, self.dark, material=self.mat,
                                  settings={"burst": burst, "cooldown": cooldown})
        return self.ecm_pod

    def stealth(self, box, share):
        self.stealth_sys = self.b.add("stealth_system", box, IDENT, self.dark, material=self.mat,
                                      settings={"share": share})
        return self.stealth_sys

    # --- after building ---------------------------------------------------------
    def set_motors(self, g=25.0):
        """Each missile's motor pushes `g` times its own weight. Returns
        (missile mass kg, motor push N)."""
        if not self.missiles:
            return 0.0, 0.0
        m = sum(part_mass(self.b.parts[i]) for i in self.missile_parts[0])
        thrust = round(g * 9.81 * m, -1)
        for (rack, rocket, fuse, exp, seek) in self.missiles:
            self.b.parts[rocket]["settings"]["thrust"] = thrust
        return m, thrust

    def payload_mass(self):
        return sum(part_mass(self.b.parts[i]) for s in self.missile_parts + self.bomb_parts for i in s)

    # --- controls ---------------------------------------------------------------
    def one_at_a_time(self, racks, shot, also=None):
        """Each press of `shot` lets the first loaded rack go. `also`, if
        given, lets every rack go at once (a carpet)."""
        out = []
        none_before = None
        # One tick of the press only: a longer pulse (the bay doors' release
        # window) would let each rack go in turn as the one before it empties.
        shot = self.bgate("Timer", R(shot), seconds=0.001)
        for rack in racks:
            go = self.bgate("AND", R(shot), (rack, "loaded"))
            if none_before is not None:
                go = self.bgate("AND", R(go), R(none_before))
            self.b.link(rack, "release", go if also is None else self.bgate("OR", R(go), R(also)), "result")
            out.append(go)
            empty = self.bgate("NOT", (rack, "loaded"))
            none_before = empty if none_before is None else self.bgate("AND", R(none_before), R(empty))
        return out

    def pulse_after(self, src, seconds):
        longer = self.bgate("Timer", R(src), seconds=seconds + 0.05)
        shorter = self.bgate("Timer", R(src), seconds=seconds)
        return self.bgate("AND", R(longer), (self.bgate("NOT", R(shorter)), "result"))

    def indicator(self, label, color, on=None, value=None):
        links = {}
        if on is not None:
            links["on"] = on
        if value is not None:
            links["value"] = value
        return self.logic("hud_indicator", {"label": label, "color": color, "show_value": value is not None}, links)

    def total(self, sources):
        if len(sources) == 1:
            return self.gate("Add", sources[0], value=0.0)
        run = self.gate("Add", sources[0], sources[1])
        for src in sources[2:]:
            run = self.gate("Add", R(run), src)
        return run

    def wire(self, dist, missile_floor=20.0, bomb_floor=550.0, bomb_doors=(), missile_doors=(),
             bomb_release=0.4, missile_release=0.4, ignite=0.5, door_time=1.6, door_port="go_positive",
             modes=(), bomb_also=None, open_on=(), open_on_drop=False, open_signal=None):
        """Controls and HUD. `dist` is the downward distance sensor (height
        over the ground). Door servos in bomb_doors open for each bomb; those
        in missile_doors for each missile (missiles in a bay). `modes`: extra
        HUD lights, each (label, colour, on, value). For bays with no doors
        (open underneath), open_on_drop counts the bay as open for door_time
        after each bomb, and after any signal in open_on, so stealth is off
        while bombs fall out of it. `bomb_also` drops every bomb at once.
        open_signal is a (part, output) that is on while a bay that opens by
        itself is open.
        Returns the gates."""
        bg, g = self.bgate, self.gate
        out = {}
        # Missiles.
        m_press = bg("OR", P(self.pad("B / Circle", mode="Pulse")), P(self.key("R", mode="Pulse")))
        m_high = g("Compare", (dist, "distance"), value=missile_floor)
        m_shot = bg("AND", R(m_press), T(m_high))
        out["missile_shot"] = m_shot
        m_doors = None
        if missile_doors:
            m_doors = bg("Timer", R(m_shot), seconds=door_time)
            waiting = bg("Timer", R(m_shot), seconds=missile_release)
            waited = bg("NOT", R(waiting))
            m_go = bg("AND", R(bg("Timer", R(waited), seconds=0.05)), R(m_doors))
        else:
            m_go = m_shot
        if self.missiles:
            for go, (rack, rocket, fuse, exp, seek) in zip(
                    self.one_at_a_time([m_[0] for m_ in self.missiles], m_go), self.missiles):
                self.b.link(rocket, "ignite", self.pulse_after(go, ignite), "result")
                self.b.link(exp, "detonate", fuse, "result")
        # Bombs.
        b_press = bg("OR", P(self.pad("X / Square", mode="Pulse")), P(self.key("T", mode="Pulse")))
        b_high = g("Compare", (dist, "distance"), value=bomb_floor)
        b_shot = bg("AND", R(b_press), T(b_high))
        out["bomb_shot"] = b_shot
        b_doors = None
        if bomb_doors:
            b_doors = bg("Timer", R(b_shot), seconds=door_time)
            waiting = bg("Timer", R(b_shot), seconds=bomb_release)
            waited = bg("NOT", R(waiting))
            b_go = bg("AND", R(bg("Timer", R(waited), seconds=0.05)), R(b_doors))
        else:
            b_go = b_shot
        out["bomb_go"] = b_go
        if self.bombs:
            self.one_at_a_time([b_[0] for b_ in self.bombs], b_go, also=bomb_also)
            for (rack, fuse, exp, seek) in self.bombs:
                self.b.link(exp, "detonate", fuse, "result")
        # Doors: open for either.
        doors = [d for d in list(bomb_doors) + list(missile_doors)]
        open_any = None
        if b_doors is not None and m_doors is not None:
            both = set(bomb_doors) & set(missile_doors)
            open_any = bg("OR", R(b_doors), R(m_doors))
            for sv in set(doors):
                src = open_any if sv in both else (b_doors if sv in bomb_doors else m_doors)
                self.b.link(sv, door_port, src, "result")
        elif b_doors is not None:
            open_any = b_doors
            for sv in bomb_doors:
                self.b.link(sv, door_port, b_doors, "result")
        elif m_doors is not None:
            open_any = m_doors
            for sv in missile_doors:
                self.b.link(sv, door_port, m_doors, "result")
        if open_any is None and (open_on_drop or open_on):
            sigs = ([b_go] if open_on_drop else []) + list(open_on)
            any_drop = sigs[0]
            for s_ in sigs[1:]:
                any_drop = bg("OR", R(any_drop), R(s_))
            open_any = bg("Timer", R(any_drop), seconds=door_time)
        if open_any is None and open_signal is not None:
            open_any = bg("AND", open_signal, open_signal)
        out["doors"] = open_any
        # Countermeasures and the ECM, on one button.
        cm = bg("OR", P(self.pad("A / Cross", mode="Pulse")), P(self.key("Y", mode="Pulse")))
        out["cm"] = cm
        for d_ in self.dispensers:
            self.b.link(d_, "fire", cm, "result")
        if self.ecm_pod is not None:
            self.b.link(self.ecm_pod, "jam", cm, "result")
        # Stealth, off while a bay is open.
        if self.stealth_sys is not None and open_any is not None:
            self.b.link(self.stealth_sys, "on", bg("NOT", R(open_any)), "result")
        # HUD.
        for (label, color, on, value) in modes:
            self.indicator(label, color, on=on, value=value)
        if open_any is not None:
            self.indicator("BAY OPEN", "#ffb030", on=R(open_any))
        if self.missiles:
            self.indicator("MSL", "#8cff9a", value=R(self.total([(m_[0], "loaded") for m_ in self.missiles])))
        if self.bombs:
            self.indicator("BOMB", "#8cff9a", value=R(self.total([(b_[0], "loaded") for b_ in self.bombs])))
        self.indicator("MISSILE AWAY", "#ffd040", on=R(bg("Timer", R(m_shot), seconds=1.5)))
        if self.bombs:
            self.indicator("BOMB AWAY", "#ffd040", on=R(bg("Timer", R(b_go), seconds=1.5)))
        self.indicator("COUNTERMEASURES", "#ffd040", on=R(bg("Timer", R(cm), seconds=1.2)))
        return out

    def names(self, names, prefix=""):
        """Adds the weapons and defences to a generator's names dict, in the
        F-35's naming, so tools/f35_test.gd can test any of the planes."""
        for i, (rack, rocket, fuse, exp, seek) in enumerate(self.missiles):
            names["missile_%d" % i] = rocket
            names["mseeker_%d" % i] = seek
            names["mrack_%d" % i] = rack
            names["mwarhead_%d" % i] = exp
        for i, (rack, fuse, exp, seek) in enumerate(self.bombs):
            names["bseeker_%d" % i] = seek
            names["brack_%d" % i] = rack
            names["bwarhead_%d" % i] = exp
        if self.radar_part is not None:
            names["radar"] = self.radar_part
        if self.ecm_pod is not None:
            names["ecm"] = self.ecm_pod
        if self.stealth_sys is not None:
            names["stealth"] = self.stealth_sys
        if self.pod is not None:
            names["pod"] = self.pod
        for i, d_ in enumerate(self.dispensers):
            names["dispenser_%d" % i] = d_
        return names
