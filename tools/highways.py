"""The highways, baked by bake_map.py.

The lake loop: an eight-lane divided highway, four lanes each way with a
concrete barrier down the middle, all the way round the lake on the real
route of US 93 (up the west shore from Polson to Somers), MT 82 (across the
north end to Bigfork) and MT 35 (down the east shore and back into Polson,
over the river). The real road is followed, but smoothed into curves no
tighter than MIN_RADIUS and levelled to grades of at most LOOP_GRADE with
long rounded crests and dips, so it can be driven flat out. The ground is
cut and filled along it; where the fill would be deep it stands on a
viaduct instead, and it crosses the river at Polson on a cable-stayed
bridge. The two-lane roads it replaces, and the buildings in its way, are
taken out (towns.py).

The Wild Horse link: a four-lane road from beside the build pad north off
the island, over the water on a tall cable-stayed bridge (boats and small
planes fit under the main span), to a junction with the loop on the north
shore between Dayton and Rollins.

Writes map_data/highways.json for scripts/highways.gd:
    {"lane", "median", "shoulder",
     "highways": [{"name", "lanes" (each way), "closed", "half" (paved half
       width), "step" (metres between points), "points": [[x, y, z], ...],
       "bridges": [{"first", "last", "style": "cable" | "beam", "towers": [...],
                    "tower_height", "name"}],
       "gaps": [[first, last], ...]   (breaks in the middle barrier),
       "junctions": [{"at", "side" (+1 right of the line's direction), "half",
                      "road" (the highway that ends there)}],
       "signs": [{"at", "way" (+1 along the points, -1 against), "text"}]}]}

Map data (c) OpenStreetMap contributors, ODbL.
"""

import json
import math
import os

import numpy as np
from scipy import ndimage
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import dijkstra
from scipy.spatial import cKDTree

import map_common

STEP = 10.0            # metres between the points written out
FINE = 2.0             # metres between points for grading and clearing
LANE = 3.7             # metres
MEDIAN = 1.6           # middle line to the inside edge of the inside lane: half the barrier, and a shoulder
SHOULDER = 3.0         # outside the outside lane
LIFT = 0.3             # the ground is graded this far under the road surface
SKIRT = 45.0           # metres over which a cut or fill blends back into the ground
MIN_RADIUS = 250.0     # the tightest curve, metres
LOOP_GRADE = 0.06
LINK_GRADE = 0.05
VIADUCT_FILL = 10.0    # deeper fill than this, and the road stands on a viaduct
WATER_CLEAR = 8.0      # an ordinary bridge's deck above the lake
POLSON_CLEAR = 18.0    # the middle third of the Polson bridge
LINK_CLEAR = 12.0      # the Wild Horse bridge's approach spans
LINK_MAIN_CLEAR = 55.0 # and its main span, between the towers
LINK_MAIN_HALF = 300.0 # half the main span, metres
ASPHALT = 1

LOOP_NAMES = {"US 93", "MT 35", "MT 82", "Polson Bridge"}
LOOP_KINDS = {"motorway", "trunk", "primary", "secondary", "tertiary", "motorway_link", "trunk_link", "primary_link",
              "secondary_link", "tertiary_link", "unclassified", "residential"}
# The towns the loop passes, in order round the lake.
LOOP_TOWNS = ["Polson", "Big Arm", "Elmo", "Dayton", "Rollins", "Lakeside", "Somers", "Bigfork",
              "Woods Bay", "Yellow Bay", "Finley Point"]
PAD_EAST = 128.0               # the build pad's east edge
LINK_START = (140.25, 40.0)    # its west edge on the pad's east edge: drive straight off the pad onto it
LINK_FLAT = 40.0               # metres of the link level with the pad, beside it, with no barrier
LINK_EASE = 260.0              # then easing into its climb over this far (crests and dips over 1.5 km)
LINK_NORTH = (140.25, -230.0)  # straight north past the hangar, toward the water
JUNCTION_NEAR = (-450.0, -2470.0)


def half_width(lanes):
    """Paved half width of a road with `lanes` lanes each way."""
    return MEDIAN + lanes * LANE + SHOULDER


def smooth01(t):
    t = np.clip(t, 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def _game(lon_lat, offset):
    pts = np.asarray(lon_lat, dtype=float)
    x, z = map_common.to_local(pts[:, 0], pts[:, 1])
    return np.stack([x - offset[0], z - offset[1]], axis=1)


# --- Lines ---------------------------------------------------------------------

def _resample(points, closed, step):
    """Evenly spaced points about `step` apart along a line (or a loop)."""
    pts = np.asarray(points, dtype=float)
    if closed:
        pts = np.vstack([pts, pts[:1]])
    seg = np.hypot(*np.diff(pts, axis=0).T)
    keep = np.r_[True, seg > 1e-6]
    pts = pts[keep]
    s = np.r_[0.0, np.cumsum(np.hypot(*np.diff(pts, axis=0).T))]
    total = s[-1]
    n = max(int(round(total / step)), 3)
    t = np.arange(n) * (total / n) if closed else np.linspace(0.0, total, n + 1)
    return np.stack([np.interp(t, s, pts[:, 0]), np.interp(t, s, pts[:, 1])], axis=1)


def _neighbours(p, closed):
    if closed:
        return np.roll(p, 1, axis=0), np.roll(p, -1, axis=0)
    return np.vstack([p[:1], p[:-1]]), np.vstack([p[1:], p[-1:]])


def _curvature(p, closed):
    a, b = _neighbours(p, closed)
    d1 = (b - a) * 0.5
    d2 = b - 2.0 * p + a
    k = np.abs(d1[:, 0] * d2[:, 1] - d1[:, 1] * d2[:, 0]) / np.maximum(np.hypot(*d1.T) ** 3, 1e-9)
    if not closed:
        k[0] = k[-1] = 0.0
    return k


def _tangents(p, closed):
    a, b = _neighbours(p, closed)
    t = b - a
    return t / np.maximum(np.linalg.norm(t, axis=1), 1e-9)[:, None]


def _round_corners(points, closed, min_radius, sigma=0.0, fixed=0):
    """The line smoothed a little (`sigma` points), then eased wherever it
    bends tighter than `min_radius` until it does not. `fixed` points at each
    end of an open line stay put."""
    p = _resample(points, closed, STEP)
    if sigma > 0.0:
        mode = "wrap" if closed else "nearest"
        p = np.stack([ndimage.gaussian_filter1d(p[:, 0], sigma, mode=mode),
                      ndimage.gaussian_filter1d(p[:, 1], sigma, mode=mode)], axis=1)
    for it in range(6000):
        tight = _curvature(p, closed) > 1.0 / min_radius
        if not tight.any():
            break
        tight = ndimage.binary_dilation(tight, iterations=8)
        if not closed and fixed:
            tight[:fixed] = False
            tight[-fixed:] = False
            if not tight.any():
                break
        a, b = _neighbours(p, closed)
        p[tight] += 0.5 * ((a[tight] + b[tight]) * 0.5 - p[tight])
        if it % 200 == 199:
            p = _resample(p, closed, STEP)
    return _resample(p, closed, STEP)


def _loop_route(data, offset, town_points):
    """The real route round the lake: the shortest way from town to town in
    LOOP_TOWNS order and back to the first, along roads named in LOOP_NAMES
    where it can (other roads count six times their length)."""
    index = {}
    coords = []
    rows, cols, costs = [], [], []
    on_loop = set()

    def node(x, z):
        key = (round(float(x), 1), round(float(z), 1))
        if key not in index:
            index[key] = len(coords)
            coords.append((float(x), float(z)))
        return index[key]

    for road in data.get("roads", []):
        if road.get("kind") not in LOOP_KINDS:
            continue
        line = _game(road["line"], offset)
        named = road.get("name") in LOOP_NAMES
        weight = 1.0 if named else (2.0 if road.get("kind") in ("trunk", "primary", "trunk_link", "primary_link")
                                    else 6.0)
        ids = [node(x, z) for x, z in line]
        for i in range(len(ids) - 1):
            a, b = ids[i], ids[i + 1]
            length = float(np.hypot(*(line[i + 1] - line[i])))
            rows += [a, b]
            cols += [b, a]
            costs += [length * weight + 0.01] * 2
            if named:
                on_loop.update((a, b))
    coords = np.array(coords)
    graph = coo_matrix((costs, (rows, cols)), shape=(len(coords), len(coords))).tocsr()
    named_ids = np.array(sorted(on_loop))
    named_tree = cKDTree(coords[named_ids])
    order = [n for n in LOOP_TOWNS if n in town_points]
    path = []
    for a, b in zip(order, order[1:] + order[:1]):
        start = named_ids[named_tree.query(town_points[a])[1]]
        end = named_ids[named_tree.query(town_points[b])[1]]
        _, before = dijkstra(graph, indices=start, return_predecessors=True)
        leg = [end]
        while leg[-1] != start:
            leg.append(before[leg[-1]])
            if leg[-1] < 0:
                raise RuntimeError("no road from %s to %s" % (a, b))
        leg.reverse()
        path += leg if not path else leg[1:]
    return coords[path[:-1]]


# --- Heights --------------------------------------------------------------------

def _forward(values, limit, closed, laps=2):
    """Each value no more than `limit` from the one before it."""
    v = values.copy()
    n = len(v)
    for i in range(1, n * laps if closed else n):
        j, k = i % n, (i - 1) % n
        v[j] = min(max(v[j], v[k] - limit), v[k] + limit)
    return v


def _backward(values, limit, closed, laps=2):
    return _forward(values[::-1], limit, closed, laps)[::-1]


def _spread(values, limit, closed):
    """Each value raised to at least `limit` below its neighbours: every
    high point becomes a cone falling away at `limit` a point each way."""
    v = values.copy()
    n = len(v)
    for indices in (range(1, n * 2 if closed else n), range(n * 2 - 2 if closed else n - 2, -1, -1)):
        for i in indices:
            j = i % n
            k = (i - 1) % n if indices.step == 1 else (i + 1) % n
            if not closed and (k < 0 or k >= n):
                continue
            v[j] = max(v[j], v[k] - limit)
    return v


def _profile(points, closed, height, wet, lake, grade, floor, pins=None):
    """Road heights along a line: the lie of the ground across the road,
    smoothed, never below `floor` (heights per point, e.g. bridges over the
    water) and never steeper than `grade`, with the crests and dips rounded.
    `pins` {index: height} fix heights on an open line (its ends)."""
    n = len(points)
    step = float(np.mean(np.hypot(*np.diff(points, axis=0).T)))
    rise = grade * step
    tangent = _tangents(points, closed)
    normal = np.stack([-tangent[:, 1], tangent[:, 0]], axis=1)
    across = np.array([-20.0, -10.0, 0.0, 10.0, 20.0])
    xs = (points[:, 0:1] + normal[:, 0:1] * across[None, :]).ravel()
    zs = (points[:, 1:2] + normal[:, 1:2] * across[None, :]).ravel()
    ground = height(xs, zs).reshape(n, len(across))
    ground = np.where(wet(xs, zs).reshape(n, len(across)), lake + 3.0, ground)
    mode = "wrap" if closed else "nearest"
    base = ndimage.gaussian_filter1d(ground.mean(axis=1), 10.0, mode=mode)
    # The floors spread out each way at the grade, so the road can climb to them.
    low = _spread(floor, rise, closed)
    road = np.maximum(base, low)
    s = np.arange(n) * step
    lo_pin = np.full(n, -np.inf)
    hi_pin = np.full(n, np.inf)
    for at, value in (pins or {}).items():
        lo_pin = np.maximum(lo_pin, value - grade * np.abs(s - s[at]))
        hi_pin = np.minimum(hi_pin, value + grade * np.abs(s - s[at]))
    for _ in range(8):
        road = np.clip(road, lo_pin, hi_pin)
        road = 0.5 * (_forward(road, rise, closed) + _backward(road, rise, closed))
        road = np.maximum(road, low)
    road = np.clip(road, lo_pin, hi_pin)
    road = _backward(road, rise * 0.98, closed)
    # Round the crests and dips: long vertical curves.
    road = ndimage.gaussian_filter1d(road, 8.0, mode=mode)
    if pins and not closed:
        first, last = 0, n - 1
        a = pins.get(first, road[first]) - road[first]
        b = pins.get(last, road[last]) - road[last]
        road = road + a + (b - a) * (s / s[-1])
    return road, ground[:, 2]


def _runs(flags, closed):
    """[first, last] of each run of True."""
    out = []
    n = len(flags)
    i = 0
    while i < n:
        if not flags[i]:
            i += 1
            continue
        j = i
        while j + 1 < n and flags[j + 1]:
            j += 1
        out.append([i, j])
        i = j + 1
    if closed and len(out) >= 2 and out[0][0] == 0 and out[-1][1] == n - 1:
        raise RuntimeError("a bridge runs over the loop's seam")
    return out


def _bridge_flags(wet, road, ground, closed):
    """Where the road is a bridge: over the water (and a few points onto the
    land each end, for the abutments), and where the fill under it would be
    deeper than VIADUCT_FILL."""
    flags = wet.copy()
    flags = ndimage.binary_dilation(flags, iterations=3)
    flags |= (road - ground) > VIADUCT_FILL
    # Join bridges that nearly meet; drop slivers.
    flags = ndimage.binary_closing(np.r_[False, flags, False], iterations=4)[1:-1]
    for first, last in _runs(flags, closed):
        if last - first < 4:
            flags[first:last + 1] = False
    return flags


# --- Grading ---------------------------------------------------------------------

def _fine(points, heights, closed, flags):
    """Points every FINE metres, with heights and bridge flags."""
    seg = np.hypot(*np.diff(np.vstack([points, points[:1]]) if closed else points, axis=0).T)
    s = np.r_[0.0, np.cumsum(seg)]
    pts = np.vstack([points, points[:1]]) if closed else points
    hs = np.r_[heights, heights[:1]] if closed else heights
    fl = np.r_[flags, flags[:1]] if closed else flags
    t = np.r_[np.arange(0.0, s[-1], FINE), s[-1]]
    fine = np.stack([np.interp(t, s, pts[:, 0]), np.interp(t, s, pts[:, 1])], axis=1)
    fine_h = np.interp(t, s, hs)
    nearest = np.clip(np.round(np.interp(t, s, np.arange(len(pts)))).astype(int), 0, len(pts) - 1)
    return fine, fine_h, fl[nearest]


def _grade(grid, water, fine, fine_h, fine_bridge, flat_half, paved_half, lake, protect=None, lower_only=None):
    """Grades the ground along a road: flat, LIFT under the road, out to
    `flat_half` from its middle, blended back into the ground over SKIRT
    metres beyond. Leaves the ground under bridges, and any `protect`ed
    cells, alone, and only lowers `lower_only` cells where they would come
    up through the road. Water filled above the lake becomes land. Returns
    the cells levelled flat."""
    reach = flat_half + SKIRT + grid.sp
    r = np.round((fine[:, 1] - grid.z0) / grid.sp).astype(int)
    c = np.round((fine[:, 0] - grid.x0) / grid.sp).astype(int)
    pad = int(math.ceil(reach / grid.sp)) + 2
    inside = (r >= -pad) & (r < grid.rows + pad) & (c >= -pad) & (c < grid.cols + pad)
    levelled = np.zeros(grid.h.shape, dtype=bool)
    if not inside.any():
        return levelled
    r0, r1 = max(r[inside].min() - pad, 0), min(r[inside].max() + pad + 1, grid.rows)
    c0, c1 = max(c[inside].min() - pad, 0), min(c[inside].max() + pad + 1, grid.cols)
    if r1 <= r0 or c1 <= c0:
        return levelled
    mark = np.zeros((r1 - r0, c1 - c0), dtype=bool)
    on = (r >= r0) & (r < r1) & (c >= c0) & (c < c1)
    mark[r[on] - r0, c[on] - c0] = True
    if not mark.any():
        # The line only passes near this grid: mark the nearest edge cells.
        mark[np.clip(r - r0, 0, r1 - r0 - 1), np.clip(c - c0, 0, c1 - c0 - 1)] = True
    near = ndimage.distance_transform_edt(~mark) * grid.sp <= reach
    rows, cols = np.nonzero(near)
    rows += r0
    cols += c0
    px = grid.x0 + cols * grid.sp
    pz = grid.z0 + rows * grid.sp
    distance, nearest = cKDTree(fine).query(np.stack([px, pz], axis=1))
    use = ~fine_bridge[nearest] & (distance <= reach)
    if protect is not None:
        use &= ~protect[rows, cols]
    if lower_only is not None:
        guarded = use & lower_only[rows, cols]
        # Another road's levelled ground right under this one is only lowered
        # to clear it (where the bridge road crosses the loop's ground).
        under = guarded & (distance <= paved_half + grid.sp)
        r_u, c_u = rows[under], cols[under]
        grid.h[r_u, c_u] = np.minimum(grid.h[r_u, c_u], fine_h[nearest[under]] - LIFT)
        use &= ~guarded
    rows, cols, distance, nearest = rows[use], cols[use], distance[use], nearest[use]
    keep = smooth01(np.maximum(distance - flat_half, 0.0) / SKIRT)
    made = (fine_h[nearest] - LIFT) * (1.0 - keep) + grid.h[rows, cols] * keep
    grid.h[rows, cols] = made
    dried = water[rows, cols] & (made > lake + 0.2)
    water[rows[dried], cols[dried]] = False
    paved = distance <= paved_half - 4.0
    grid.kind[rows[paved], cols[paved]] = ASPHALT
    flat = distance <= flat_half
    levelled[rows[flat], cols[flat]] = True
    return levelled


# --- The bake --------------------------------------------------------------------

def bake(coarse, detail, coarse_water, detail_water, lake, base, offset, osm_path, town_points, home, out_dir):
    """Lays the highways: grades `coarse` and `detail` (heights above sea
    level) along them, and turns water they fill into land in the water
    masks. `town_points` {name: (x, z)}; `home` the pad area (x0, z0, x1,
    z1) that must not be touched. Writes highways.json. Returns (the roads
    as [(fine points, paved half width)] for towns.py to clear, a function
    telling which of an array of (x, z) points stand clear of the roads,
    and the road lines for the mini map)."""
    if not os.path.exists(osm_path):
        print("  no map/osm.json: no highways")
        return [], None, []
    data = json.load(open(osm_path))

    def height(x, z):
        x = np.asarray(x, dtype=float)
        z = np.asarray(z, dtype=float)
        h = coarse.sample(coarse.h, x, z)
        near = detail.inside(x, z, 8.0)
        if near.any():
            h[near] = detail.sample(detail.h, x[near], z[near])
        return h

    def wet(x, z):
        x = np.asarray(x, dtype=float)
        z = np.asarray(z, dtype=float)
        w = coarse.sample(coarse_water.astype(np.float32), x, z, order=0) > 0.5
        near = detail.inside(x, z, 8.0)
        if near.any():
            w[near] = detail.sample(detail_water.astype(np.float32), x[near], z[near], order=0) > 0.5
        return w

    # The protected pad area, on each grid: the pad and the ground round it,
    # except east of the pad, where the bridge road starts right at its edge.
    hx0, hz0, hx1, hz1 = home
    protect = {}
    for name, grid in (("coarse", coarse), ("detail", detail)):
        protect[name] = (grid.X >= hx0) & (grid.X <= min(hx1, PAD_EAST)) & (grid.Z >= hz0) & (grid.Z <= hz1)

    highways = []

    # --- The lake loop ---
    route = _loop_route(data, offset, town_points)
    loop = _round_corners(route, True, MIN_RADIUS, sigma=6.0)
    # Start the points near Bigfork, far from the river at Polson.
    loop = np.roll(loop, -int(np.argmin(np.hypot(*(loop - np.array(town_points["Bigfork"])).T))), axis=0)
    n = len(loop)
    loop_step = float(np.mean(np.hypot(*np.diff(np.vstack([loop, loop[:1]]), axis=0).T)))
    loop_half = half_width(4)
    centre_wet = wet(loop[:, 0], loop[:, 1])
    floor = np.full(n, lake + 2.5)
    floor[centre_wet] = lake + WATER_CLEAR
    for first, last in _runs(centre_wet, False):
        if last - first >= 20:   # the river at Polson: boats and small planes under the middle
            third = (last - first) // 3
            floor[first + third:last - third + 1] = lake + POLSON_CLEAR
    road, under = _profile(loop, True, height, wet, lake, LOOP_GRADE, floor)
    flags = _bridge_flags(centre_wet, road, under, False)
    # Move the start onto solid ground, so no bridge runs over the seam.
    seam = 0
    while flags[np.arange(seam - 30, seam + 31) % n].any():
        seam = (seam + 10) % n
    loop, road, under, centre_wet, flags, floor = (np.roll(a, -seam, axis=0)
                                                   for a in (loop, road, under, centre_wet, flags, floor))
    bridges = []
    for first, last in _runs(flags, True):
        span_wet = centre_wet[first:last + 1]
        if span_wet.sum() >= 20:
            wet_idx = np.nonzero(span_wet)[0] + first
            a, b = int(wet_idx[0]), int(wet_idx[-1])
            bridges.append({"first": first, "last": last, "style": "cable", "name": "Polson bridge",
                            "towers": [a + (b - a) // 3, a + 2 * (b - a) // 3], "tower_height": 70.0})
        else:
            bridges.append({"first": first, "last": last, "style": "beam",
                            "name": "bridge" if span_wet.any() else "viaduct"})
    grade_loop = np.abs(np.diff(np.r_[road, road[:1]])) / loop_step
    curve = np.diff(np.r_[road[-1:], road, road[:1]], 2) / loop_step ** 2
    print("  lake loop: %.1f km, %d points, steepest %.1f %%, tightest crest %.0f m and dip %.0f m, cut up to %.0f m, "
          "fill up to %.0f m, lowest under its floor %.2f m, %d bridges and viaducts (%.1f km)" % (
              n * loop_step / 1000.0, n, grade_loop.max() * 100.0, 1.0 / max(-curve.min(), 1e-9),
              1.0 / max(curve.max(), 1e-9), (under - road).max(), (road - under).max(), (floor - road).max(),
              len(bridges), sum(b["last"] - b["first"] for b in bridges) * loop_step / 1000.0))
    # Breaks in the middle barrier: a crossing in each town.
    gaps = []
    signs = []
    for name in LOOP_TOWNS:
        if name not in town_points:
            continue
        d = np.hypot(*(loop - np.array(town_points[name])).T)
        k = int(np.argmin(d))
        if d[k] > 2500.0 or flags[max(k - 4, 0):k + 5].any():
            continue
        gaps.append([(k - 3) % n, (k + 3) % n])
        signs.append({"at": (k - 70) % n, "way": 1, "text": name.upper()})
        signs.append({"at": (k + 70) % n, "way": -1, "text": name.upper()})

    # --- The Wild Horse link ---
    j = int(np.argmin(np.hypot(*(loop - np.array(JUNCTION_NEAR)).T)))
    tangent = _tangents(loop, True)[j]
    right = np.array([-tangent[1], tangent[0]])   # 90 degrees clockwise seen from above (x east, z south)
    toward_island = np.array(LINK_START) - loop[j]
    side = 1.0 if np.dot(right, toward_island) > 0.0 else -1.0
    outward = right * side
    end = loop[j] + outward * loop_half
    approach = end + outward * 220.0
    link_half = half_width(2)
    control = np.array([LINK_START, LINK_NORTH, approach, end])
    link = _round_corners(control, False, 320.0, fixed=6)
    m = len(link)
    link_step = float(np.mean(np.hypot(*np.diff(link, axis=0).T)))
    link_wet = wet(link[:, 0], link[:, 1])
    link_floor = np.full(m, lake + 2.5)
    link_floor[link_wet] = lake + LINK_CLEAR
    wet_idx = np.nonzero(link_wet)[0]
    middle = int(round((wet_idx[0] + wet_idx[-1]) * 0.5))
    span = int(round(LINK_MAIN_HALF / link_step))
    link_floor[middle - span:middle + span + 1] = lake + LINK_MAIN_CLEAR + 1.0
    # Level with the pad for its first few points, and with the loop for its
    # last few (they cross the loop's levelled ground).
    pins = {k: base for k in range(3)}
    pins.update({m - 1 - k: float(road[j]) for k in range(6)})
    link_road, link_under = _profile(link, False, height, wet, lake, LINK_GRADE, link_floor, pins=pins)
    # Flush with the pad beside it, so a car drives straight off the pad onto
    # it, then easing into the climb.
    flat = int(round(LINK_FLAT / link_step))
    ease = int(round(LINK_EASE / link_step))
    for k in range(flat + ease):
        t = max(k - flat, 0) / float(ease)
        link_road[k] = base + (link_road[k] - base) * t * t * (3.0 - 2.0 * t)
    link_flags = _bridge_flags(link_wet, link_road, link_under, False)
    link_flags[:6] = False
    link_flags[-4:] = False
    link_bridges = []
    for first, last in _runs(link_flags, False):
        if first <= middle <= last:
            link_bridges.append({"first": first, "last": last, "style": "cable", "name": "Wild Horse bridge",
                                 "towers": [middle - span, middle + span], "tower_height": 110.0})
        else:
            link_bridges.append({"first": first, "last": last, "style": "beam", "name": "viaduct"})
    print("  Wild Horse link: %.1f km, bridge %.1f km, deck up to %.0f m above the lake, steepest %.1f %%" % (
        (m - 1) * link_step / 1000.0, sum(b["last"] - b["first"] for b in link_bridges) * link_step / 1000.0,
        (link_road - lake).max(), np.abs(np.diff(link_road)).max() / link_step * 100.0))
    gaps.append([(j - 5) % n, (j + 5) % n])
    turn = ("NEXT RIGHT", "NEXT LEFT") if side > 0 else ("NEXT LEFT", "NEXT RIGHT")
    signs.append({"at": (j - 60) % n, "way": 1, "text": "WILD HORSE ISLAND\n" + turn[0]})
    signs.append({"at": (j + 60) % n, "way": -1, "text": "WILD HORSE ISLAND\n" + turn[1]})
    link_signs = [{"at": 8, "way": 1, "text": "LAKE LOOP\nUS 93"},
                  {"at": m - 25, "way": -1, "text": "WILD HORSE ISLAND"}]

    # --- Grade the ground: the loop first, then the link (which leaves the loop's road alone) ---
    loop_fine, loop_fine_h, loop_fine_bridge = _fine(loop, road, True, flags)
    link_fine, link_fine_h, link_fine_bridge = _fine(link, link_road, False, link_flags)
    flat_loop = loop_half + 23.0     # a coarse cell's diagonal past the edge, so no ground pokes through
    flat_link = link_half + 23.0
    for name, grid, water in (("coarse", coarse, coarse_water), ("detail", detail, detail_water)):
        done = _grade(grid, water, loop_fine, loop_fine_h, loop_fine_bridge, flat_loop, loop_half, lake,
                      protect[name])
        _grade(grid, water, link_fine, link_fine_h, link_fine_bridge, flat_link, link_half, lake,
               protect[name], done)

    def entry(name, lanes, closed, points, heights, step, bridge_list, gap_list, junctions, sign_list):
        return {
            "name": name, "lanes": lanes, "closed": closed, "half": half_width(lanes), "step": round(step, 4),
            "points": [[round(float(x), 2), round(float(y - base), 2), round(float(z), 2)]
                       for (x, z), y in zip(points, heights)],
            "bridges": bridge_list, "gaps": gap_list, "junctions": junctions, "signs": sign_list,
        }

    highways.append(entry("Lake loop", 4, True, loop, road, loop_step, bridges, gaps,
                          [{"at": j, "side": int(side), "half": link_half, "road": 1}], signs))
    highways.append(entry("Wild Horse link", 2, False, link, link_road, link_step, link_bridges, [[0, flat]], [],
                          link_signs))
    with open(os.path.join(out_dir, "highways.json"), "w") as handle:
        json.dump({"lane": LANE, "median": MEDIAN, "shoulder": SHOULDER, "highways": highways}, handle)

    corridors = [(loop_fine, loop_half), (link_fine, link_half)]
    minimap = [np.vstack([loop, loop[:1]]), link]
    trees = cKDTree(np.vstack([loop_fine, link_fine]))
    clear_half = np.r_[np.full(len(loop_fine), loop_half), np.full(len(link_fine), link_half)]

    def clear_of_highways(xz):
        distance, index = trees.query(xz, distance_upper_bound=loop_half + 10.0)
        keep = np.ones(len(xz), dtype=bool)
        near = np.isfinite(distance)
        keep[near] = distance[near] > clear_half[index[near]] + 6.0
        return keep

    return corridors, clear_of_highways, minimap
