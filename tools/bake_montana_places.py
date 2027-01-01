"""Bakes Montana's roads, buildings, rivers and maps (Build 97), after
tools/bake_montana.py has baked the ground.

    python tools/bake_montana_places.py

Writes:
    map_data/montana/<x>_<z>.bin   one file per 16 km region (gzip): the roads
                                   as runs of points on the ground, with their
                                   names, and the buildings, for towns.gd
    map_data/montana_places.json   the regions, the building kinds, the towns
                                   to name on the maps, the state line
    map_data/montana_water.json    gains the rivers
    map_data/minimap_state.png     the state for the full map and mini map
    map_data/minimap_helena.png    the Helena area, street by street

Roads: every road, street and track (not footpaths), by class, as in the
lake towns (tools/towns.py): 0 interstates and other trunk roads, 1 primary,
2 secondary, 3 tertiary, 4 unclassified (most county roads), 5 residential,
6 service, 7 track; +8 unpaved. Divided highways are mapped as their two
carriageways. Bridges run straight from bank to bank; tunnels are left out.
Round Flathead Lake, where the world already has its own roads, only the
bigger highways beyond the lake map are added, and none through the far
towns.

Buildings: every mapped outline, at its height where the data has one (else
from its floors, kind or size), standing on the ground. Kinds pick the roof
and walls; the historic downtowns are brick, barns red, farm sheds metal.
Round Flathead Lake there are none added (the far towns there are drawn
already).

Map data: Overture Maps (OpenStreetMap, Microsoft and Esri Community Maps
buildings; ODbL).
"""

import gzip
import json
import math
import os
import struct
import sys

import numpy as np
from PIL import Image, ImageDraw
from scipy.spatial import cKDTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import bake_montana as bm      # noqa: E402
import montana_common as mc    # noqa: E402

Image.MAX_IMAGE_PIXELS = None
ROOT = bm.ROOT
OUT = bm.OUT
REGION_DIR = os.path.join(OUT, "montana")
CELL = 1024.0
REGION = 16             # squares a region is across
SAMPLE_SCALE = 40.0     # building corners are stored in 1/40 m

KINDS = {
    "motorway": 0, "trunk": 0,
    "primary": 1, "secondary": 2, "tertiary": 3,
    "unclassified": 4, "unknown": 4,
    "residential": 5, "living_street": 5,
    "service": 6, "track": 7,
}
UNPAVED = {"unpaved", "gravel", "dirt", "ground", "compacted", "fine_gravel", "earth", "grass", "sand", "mud"}
KIND_HEIGHTS = {
    "house": 6.0, "residential": 6.5, "detached": 6.0, "cabin": 4.5, "bungalow": 4.5, "garage": 3.5,
    "garages": 3.5, "shed": 3.0, "roof": 4.0, "carport": 3.0, "boathouse": 4.5, "barn": 8.0,
    "warehouse": 8.0, "industrial": 8.0, "commercial": 7.5, "retail": 6.0, "school": 9.0,
    "church": 12.0, "hotel": 12.0, "apartments": 12.0, "hospital": 14.0, "farm_auxiliary": 6.0,
    "silo": 18.0, "grain_silo": 18.0, "storage_tank": 8.0, "transportation": 7.0, "civic": 9.0,
}
# The old downtowns, brick: (lon, lat, radius m).
DOWNTOWNS = [
    (-112.0375, 46.5870, 650.0),   # Helena, Last Chance Gulch
    (-112.5370, 46.0130, 900.0),   # Butte, Uptown
    (-111.3010, 47.5040, 700.0),   # Great Falls
    (-113.9940, 46.8710, 600.0),   # Missoula
    (-111.0365, 45.6795, 550.0),   # Bozeman, Main Street
    (-108.5040, 45.7835, 700.0),   # Billings
    (-110.5610, 45.6615, 400.0),   # Livingston
    (-109.4280, 47.0625, 400.0),   # Lewistown
    (-105.8410, 46.4080, 400.0),   # Miles City
    (-112.6370, 45.2155, 350.0),   # Dillon
    (-112.9430, 46.1280, 450.0),   # Anaconda
    (-111.5170, 46.3200, 300.0),   # Townsend
    (-110.6930, 46.5500, 250.0),   # White Sulphur Springs
    (-111.9060, 46.5880, 300.0),   # East Helena
]
BRICKS = [(0.56, 0.30, 0.23), (0.62, 0.36, 0.26), (0.50, 0.27, 0.21), (0.66, 0.44, 0.33), (0.58, 0.48, 0.38)]
BARN_RED = (0.55, 0.17, 0.13)
METAL = [(0.78, 0.79, 0.80), (0.70, 0.72, 0.74), (0.60, 0.64, 0.66)]
# Walls of houses by what they're clad in (not set = the lake towns' colours).
FACADES = {"brick": (0.58, 0.33, 0.25), "stone": (0.64, 0.61, 0.56), "wood": (0.62, 0.50, 0.38),
           "metal": (0.72, 0.74, 0.76), "concrete": (0.70, 0.70, 0.68), "plaster": (0.88, 0.85, 0.78)}


class Ground:
    """The game's ground (terrain.gd height_at) beyond the lake maps."""

    def __init__(self):
        data = np.load(os.path.join(HERE, "osm_cache", "montana", "baked_heights.npz"))
        self.q = {}
        self.kind = {}
        for name in ("city", "helena", "state"):
            x0, z0, sp, cols, rows, scale, offset, _ = bm.LAYERS[name]
            self.q[name] = data[name].astype(np.float64) / scale - offset
            self.kind[name] = data["kind_" + name]
        far = np.asarray(Image.open(bm.FAR_FILE).convert("RGB"))
        self.far = (far[:, :, 0].astype(np.float64) * 256.0 + far[:, :, 1]) / bm.FAR_SCALE - bm.FAR_OFFSET
        self.far_blue = far[:, :, 2]

    def layer_of(self, x, z):
        """0 far terrain, 1 city, 2 Helena, 3 state, per point."""
        x = np.asarray(x, dtype=np.float64)
        z = np.asarray(z, dtype=np.float64)
        out = np.full(x.shape, 3, dtype=np.int8)
        fx = (x - bm.FAR_ORIGIN[0]) / bm.FAR_SP
        fz = (z - bm.FAR_ORIGIN[1]) / bm.FAR_SP
        in_far = (fx >= 0) & (fz >= 0) & (fx <= 4095 - 0.001) & (fz <= 4095 - 0.001)
        for code, name in ((2, "helena"), (1, "city")):
            x0, z0, sp, cols, rows = bm.LAYERS[name][:5]
            gx = (x - x0) / sp
            gz = (z - z0) / sp
            inside = (gx >= 0) & (gz >= 0) & (gx <= cols - 1.001) & (gz <= rows - 1.001)
            out[inside] = code
        out[in_far] = 0
        return out

    def height(self, x, z):
        x = np.asarray(x, dtype=np.float64)
        z = np.asarray(z, dtype=np.float64)
        which = self.layer_of(x, z)
        h = np.empty(x.shape)
        for code, name in ((1, "city"), (2, "helena"), (3, "state")):
            m = which == code
            if m.any():
                x0, z0, sp = bm.LAYERS[name][:3]
                h[m] = bm.bilinear(self.q[name], x0, z0, sp, x[m], z[m])
        m = which == 0
        if m.any():
            h[m] = bm.bilinear(self.far, bm.FAR_ORIGIN[0], bm.FAR_ORIGIN[1], bm.FAR_SP, x[m], z[m])
        return h

    def water(self, x, z):
        x = np.asarray(x, dtype=np.float64)
        z = np.asarray(z, dtype=np.float64)
        which = self.layer_of(x, z)
        out = np.zeros(x.shape, dtype=bool)
        for code, name in ((1, "city"), (2, "helena"), (3, "state")):
            m = which == code
            if m.any():
                x0, z0, sp, cols, rows = bm.LAYERS[name][:5]
                c = np.clip(np.round((x[m] - x0) / sp).astype(int), 0, cols - 1)
                r = np.clip(np.round((z[m] - z0) / sp).astype(int), 0, rows - 1)
                out[m] = self.kind[name][r, c] == bm.WATER_KIND
        return out

    def spacing(self, x, z):
        which = self.layer_of(np.array([x]), np.array([z]))[0]
        return {0: bm.FAR_SP, 1: 4.0, 2: 16.0, 3: 128.0}[int(which)]


def densify(pts, step):
    """Points along a polyline no more than `step` apart, keeping its corners."""
    out = [pts[0]]
    for a, b in zip(pts[:-1], pts[1:]):
        d = float(np.hypot(*(b - a)))
        n = max(1, int(math.ceil(d / step)))
        for i in range(1, n + 1):
            out.append(a + (b - a) * (i / n))
    return np.array(out)


def grid_crossings(pts, x0, z0, sp):
    """Adds the points where a polyline crosses the lines of a height grid, so
    a straight piece between two points never cuts through a bend in the ground."""
    out = [pts[0]]
    for a, b in zip(pts[:-1], pts[1:]):
        ts = []
        for axis, origin in ((0, x0), (1, z0)):
            ga = (a[axis] - origin) / sp
            gb = (b[axis] - origin) / sp
            if abs(gb - ga) < 1e-9:
                continue
            lo, hi = sorted((ga, gb))
            for k in range(int(math.floor(lo)) + 1, int(math.ceil(hi))):
                ts.append((k - ga) / (gb - ga))
        for t in sorted(ts):
            if 1e-4 < t < 1 - 1e-4:
                out.append(a + (b - a) * t)
        out.append(b)
    return np.array(out)


def flag_ranges(flags, wanted):
    """The stretches (0 to 1 along the segment) where a road flag holds."""
    ranges = []
    for item in flags or []:
        values = item.get("values") or []
        if wanted in values:
            between = item.get("between")
            ranges.append(tuple(between) if between else (0.0, 1.0))
    return ranges


def main():
    import pyarrow.compute as pc
    import shapely

    ground = Ground()
    far_box = (bm.FAR_ORIGIN[0], bm.FAR_ORIGIN[1], bm.FAR_ORIGIN[0] + 4095 * bm.FAR_SP, bm.FAR_ORIGIN[1] + 4095 * bm.FAR_SP)
    import map_common
    coarse_box = (-25664.0, -34912.0, -25664.0 + 3892 * 16.0, -34912.0 + 4095 * 16.0)
    far_land = json.load(open(os.path.join(OUT, "far_land.json")))
    far_towns = [np.array(t["at"]) for t in far_land.get("town_names", [])]
    far_road_pts = [p for road in far_land.get("roads", []) for p in road[1]]
    far_road_tree = cKDTree(np.array([[p[0], p[2]] for p in far_road_pts])) if far_road_pts else None

    def in_box(x, z, b):
        return (x >= b[0]) & (x <= b[2]) & (z >= b[1]) & (z <= b[3])

    regions = {}   # (rx, rz) -> {"samples": [], "runs": [], "names": {}, "buildings": {square: [bytes]}}

    def region_of(square):
        key = (square[0] // REGION, square[1] // REGION)
        if key not in regions:
            regions[key] = {"samples": [], "runs": [], "names": {"": 0}, "buildings": {}}
        return regions[key]

    # --- Roads ----------------------------------------------------------------
    print("Roads")
    roads = bm.read_parquet("roads.parquet", ["subtype", "class", "subclass", "names", "road_surface", "road_flags", "geometry"])
    subtypes = roads["subtype"].to_pylist()
    classes = roads["class"].to_pylist()
    names = pc.struct_field(roads["names"], "primary").to_pylist()
    surfaces = roads["road_surface"].to_pylist()
    flags = roads["road_flags"].to_pylist()
    geoms = shapely.from_wkb(roads["geometry"].to_numpy(zero_copy_only=False))
    hel = bm.layer_box("helena")
    kept = 0
    total_len = 0.0
    total_samples = 0
    minimap_lines = []   # [kind, unpaved, points]
    for number, (g, st, cl, nm, surf, fl) in enumerate(zip(geoms, subtypes, classes, names, surfaces, flags)):
        if number % 50000 == 0:
            print("  ... %d of %d" % (number, len(geoms)), flush=True)
        if st != "road" or cl not in KINDS:
            continue
        kind = KINDS[cl]
        coords = np.asarray(shapely.get_coordinates(g))
        if len(coords) < 2:
            continue
        x, z = mc.game_point(coords[:, 0], coords[:, 1])
        pts = np.stack([x, z], axis=1)
        if len(pts) > 2:
            # Corners that bend the road by less than 0.75 m go: the grid
            # crossings below put points back where the ground needs them.
            pts = np.asarray(shapely.get_coordinates(shapely.simplify(shapely.LineString(pts), 0.75)))
            x, z = pts[:, 0], pts[:, 1]
        # Driveways, parking lots and ranch tracks only round Helena: over
        # the whole state they'd be 190,000 km more.
        if kind >= 6 and not in_box(x, z, hel).any():
            continue
        # Round Flathead Lake: only the bigger highways beyond the lake map.
        inf = in_box(x, z, far_box)
        if inf.any():
            if kind > 2 or in_box(x, z, coarse_box).any():
                continue
            if any(np.hypot(*(pts.mean(axis=0) - t)) < 5000.0 for t in far_towns):
                continue
            if far_road_tree is not None and (far_road_tree.query(pts)[0] < 40.0).mean() > 0.3:
                continue
        paved = True
        if surf:
            value = surf[0].get("value")
            if value in UNPAVED:
                paved = False
        elif kind == 7:
            paved = False
        code = kind + (0 if paved else 8)
        tunnels = flag_ranges(fl, "is_tunnel")
        bridges = flag_ranges(fl, "is_bridge")
        seg_len = np.r_[0.0, np.cumsum(np.hypot(*np.diff(pts, axis=0).T))]
        length = seg_len[-1]
        if length < 1.0:
            continue
        # Where along the segment each point is (0 to 1), for the flags.
        if tunnels:
            t = seg_len / length
            keep = np.ones(len(pts), dtype=bool)
            for a, b in tunnels:
                keep &= ~((t > a + 1e-6) & (t < b - 1e-6))
            if not keep.any() or (len(tunnels) == 1 and tunnels[0] == (0.0, 1.0)):
                continue
        # Points close enough together for the ground under them.
        mid = pts[len(pts) // 2]
        sp = ground.spacing(*mid)
        # In the city, a point every 8 m; elsewhere wherever the road crosses
        # a line of the height grid (between two, the ground along a straight
        # road is a gentle curve), and no more than 400 m apart.
        if sp == 4.0:
            dense = densify(pts, 8.0)
        elif sp == 16.0:
            dense = grid_crossings(pts, bm.LAYERS["helena"][0], bm.LAYERS["helena"][1], 16.0)
        elif sp == 128.0:
            dense = grid_crossings(densify(pts, 400.0), bm.LAYERS["state"][0], bm.LAYERS["state"][1], 128.0)
        else:
            dense = densify(pts, 24.0)
        y = ground.height(dense[:, 0], dense[:, 1])
        cum = np.r_[0.0, np.cumsum(np.hypot(*np.diff(dense, axis=0).T))]
        tt = cum / max(cum[-1], 1e-9)
        for a, b in bridges:
            span = (tt >= a - 1e-6) & (tt <= b + 1e-6)
            idx = np.flatnonzero(span)
            if len(idx) >= 2:
                i0, i1 = idx[0], idx[-1]
                ya, yb = y[i0], y[i1]
                f = (cum[idx] - cum[i0]) / max(cum[i1] - cum[i0], 1e-9)
                y[idx] = np.maximum(ya + (yb - ya) * f, y[idx] - 30.0) + 0.15
        skip = np.zeros(len(dense), dtype=bool)
        for a, b in tunnels:
            skip |= (tt > a + 1e-6) & (tt < b - 1e-6)
        # Split into pieces outside tunnels, then into runs by square.
        pieces = []
        current = []
        for i in range(len(dense)):
            if skip[i]:
                if len(current) >= 2:
                    pieces.append(current)
                current = []
            else:
                current.append(i)
        if len(current) >= 2:
            pieces.append(current)
        for piece in pieces:
            p = dense[piece]
            py = y[piece]
            # Beyond the far terrain only (the far band's highways use its heights).
            squares = np.floor(p / CELL).astype(int)
            start = 0
            for i in range(1, len(p) + 1):
                if i == len(p) or (squares[i] != squares[start]).any():
                    first = max(start - 1, 0)
                    count = i - first
                    if count >= 2:
                        sq = (int(squares[start][0]), int(squares[start][1]))
                        reg = region_of(sq)
                        middle = (np.array(sq) + 0.5) * CELL
                        base = len(reg["samples"]) // 3
                        for j in range(first, i):
                            reg["samples"].extend((float(p[j][0] - middle[0]), float(py[j]), float(p[j][1] - middle[1])))
                        nid = reg["names"].setdefault(nm or "", len(reg["names"]))
                        reg["runs"].append((sq[0], sq[1], base, count, code, nid))
                        total_samples += count
                    start = i
            minimap_lines.append((kind, not paved, p))
        kept += 1
        total_len += length
    print("  %d roads, %.0f km, %d points" % (kept, total_len / 1000.0, total_samples))

    # --- Buildings ------------------------------------------------------------
    print("Buildings")
    table = bm.read_parquet("buildings.parquet", ["class", "height", "num_floors", "facade_material", "geometry"])
    bclass = table["class"].to_pylist()
    bheight = table["height"].to_pylist()
    bfloors = table["num_floors"].to_pylist()
    bfacade = table["facade_material"].to_pylist()
    bgeoms = shapely.from_wkb(table["geometry"].to_numpy(zero_copy_only=False))
    kinds_list = ["yes"]
    kind_ids = {"yes": 0}
    rng = np.random.default_rng(97)
    downtowns = [(np.array(mc.game_point(lo, la)), r) for lo, la, r in DOWNTOWNS]
    count = 0
    blocks = {}
    skipped = {"far": 0, "water": 0, "small": 0}
    # Centroids first, in one go.
    cent = shapely.get_coordinates(shapely.centroid(bgeoms))
    cx, cz = mc.game_point(cent[:, 0], cent[:, 1])
    in_far = in_box(cx, cz, far_box)
    wet = ground.water(cx, cz)
    for i, g in enumerate(bgeoms):
        if i % 100000 == 0:
            print("  ... %d of %d" % (i, len(bgeoms)), flush=True)
        if in_far[i]:
            skipped["far"] += 1
            continue
        if wet[i]:
            skipped["water"] += 1
            continue
        polys = bm.polygons_of(g)
        if not polys:
            continue
        poly = max(polys, key=lambda p: p.area)
        poly = shapely.simplify(poly, 0.0000025)   # about 0.2 m: drops corners on straight walls
        ring = np.asarray(poly.exterior.coords)[:-1]
        if len(ring) < 3:
            continue
        if len(ring) > 60:
            ring = np.asarray(shapely.simplify(poly, 0.00001).exterior.coords)[:-1]
        x, z = mc.game_point(ring[:, 0], ring[:, 1])
        outline = np.stack([x, z], axis=1)
        area = 0.5 * float(np.sum(outline[:, 0] * np.roll(outline[:, 1], -1) - np.roll(outline[:, 0], -1) * outline[:, 1]))
        if abs(area) < 4.0:
            skipped["small"] += 1
            continue
        if area < 0:
            outline = outline[::-1]
        middle = outline.mean(axis=0)
        under = ground.height(np.r_[outline[:, 0], middle[0]], np.r_[outline[:, 1], middle[1]])
        kind = bclass[i] or "yes"
        height = bheight[i]
        if not height and bfloors[i]:
            height = float(bfloors[i]) * 3.2 + 1.0
        if not height:
            height = KIND_HEIGHTS.get(kind)
        if not height:
            size = abs(area)
            height = 5.0 if size < 150 else (6.5 if size < 600 else 8.5)
        height = float(min(max(height, 2.5), 160.0))
        base = float(under.min()) - 0.6
        top = float(under.max()) + height
        colour = (0.0, 0.0, 0.0)
        in_downtown = any(np.hypot(*(middle - c)) < r for c, r in downtowns)
        facade = bfacade[i]
        if facade in FACADES:
            colour = FACADES[facade]
        if in_downtown and kind in ("yes", "commercial", "retail", "office", "civic", "public", "hotel", "apartments") \
                and abs(area) > 80.0 and len(outline) != 4 or in_downtown and abs(area) > 200.0 and kind != "house":
            colour = BRICKS[int(rng.integers(0, len(BRICKS)))]
            if kind == "yes":
                kind = "commercial"
        elif kind == "barn":
            colour = BARN_RED
        elif kind in ("farm_auxiliary", "shed", "warehouse", "industrial", "silo", "grain_silo", "storage_tank"):
            colour = METAL[int(rng.integers(0, len(METAL)))]
        if kind not in kind_ids:
            kind_ids[kind] = len(kinds_list)
            kinds_list.append(kind)
        sq = (int(math.floor(middle[0] / CELL)), int(math.floor(middle[1] / CELL)))
        rel = np.round((outline - (np.array(sq) + 0.5) * CELL) * SAMPLE_SCALE).astype(np.int64)
        if np.abs(rel).max() > 32767:
            continue
        shade = int(rng.integers(0, 8))
        record = struct.pack("<HBBBBBBff", len(rel), shade, 1, kind_ids[kind] & 255,
                             int(round(colour[0] * 255)), int(round(colour[1] * 255)), int(round(colour[2] * 255)),
                             round(base, 2), round(top, 2)) + rel.astype("<i2").tobytes()
        region_of(sq)["buildings"].setdefault(sq, []).append(record)
        count += 1
        # Its far look: a block the size and turn of the smallest box round it
        # (houses thinned to every other one).
        if abs(area) >= 110.0 or count % 2 == 0:
            box = shapely.minimum_rotated_rectangle(shapely.Polygon(outline))
            corners = np.asarray(box.exterior.coords)[:4]
            e1 = corners[1] - corners[0]
            e2 = corners[2] - corners[1]
            centre = corners.mean(axis=0)
            angle = math.atan2(e1[1], e1[0])
            reg_key = (sq[0] // REGION, sq[1] // REGION)
            blocks.setdefault(reg_key, []).append((centre[0], centre[1], float(np.hypot(*e1)), float(np.hypot(*e2)), angle,
                                                   base + 0.6, top - base - 0.6,
                                                   colour if sum(colour) > 0 else WALLS_FAR[shade], sq))
    print("  %d buildings (left out: %s)" % (count, skipped))

    # --- Write the regions ------------------------------------------------------
    print("Writing regions")
    os.makedirs(REGION_DIR, exist_ok=True)
    for f in os.listdir(REGION_DIR):
        if f.endswith(".bin"):
            os.remove(os.path.join(REGION_DIR, f))
    index = []
    total_bytes = 0
    for (rx, rz), reg in sorted(regions.items()):
        samples = np.array(reg["samples"], dtype="<f4")
        runs = np.array(reg["runs"], dtype="<i4").reshape(-1, 6)
        names_list = [None] * len(reg["names"])
        for n, k in reg["names"].items():
            names_list[k] = n
        name_bytes = "\n".join(names_list).encode("utf-8")
        squares = sorted(reg["buildings"])
        table_rows = []
        blob = bytearray()
        for sq in squares:
            records = reg["buildings"][sq]
            table_rows.append((sq[0], sq[1], len(blob), len(records)))
            for rec in records:
                blob += rec
        table_arr = np.array(table_rows, dtype="<i4").reshape(-1, 4)
        head = struct.pack("<4siiiii", b"MTR1", 1, len(samples) // 3, len(runs), len(table_rows), len(name_bytes))
        data = head + samples.tobytes() + runs.tobytes() + table_arr.tobytes() + name_bytes + bytes(blob)
        path = os.path.join(REGION_DIR, "%d_%d.bin" % (rx, rz))
        with open(path, "wb") as f:
            f.write(gzip.compress(data, 9, mtime=0))
        total_bytes += os.path.getsize(path)
        index.append([rx, rz, int(sum(r[3] for r in table_rows)), len(runs)])
    print("  %d regions, %.1f MB" % (len(index), total_bytes / 1e6))

    # --- Far blocks -----------------------------------------------------------------
    write_blocks(blocks)

    # --- Rivers -----------------------------------------------------------------
    write_rivers(ground, far_box)

    # --- Towns, the state line, the maps ------------------------------------------
    print("Towns and maps")
    div = bm.read_parquet("boundaries.parquet", ["subtype", "region", "names", "geometry"])
    towns = []
    state_line = []
    for s, r, nm, g in zip(div["subtype"].to_pylist(), div["region"].to_pylist(), div["names"].to_pylist(),
                           shapely.from_wkb(div["geometry"].to_numpy(zero_copy_only=False))):
        if r != "US-MT":
            continue
        if s == "locality" and nm and nm.get("primary"):
            name = nm["primary"]
            if "/" in name or "District" in name or "Mobile Home" in name or "Court" in name:
                continue
            p = shapely.get_coordinates(shapely.point_on_surface(g))[0]
            x, z = mc.game_point(p[0], p[1])
            if in_box(x, z, far_box):
                continue
            towns.append({"name": name, "at": [round(float(x), 1), round(float(z), 1)],
                          "size": round(float(shapely.area(g)) * 76000 * 111200 / 1e6, 1)})
        if s == "region":
            for poly in bm.polygons_of(g):
                c = np.asarray(shapely.simplify(poly, 0.002).exterior.coords)
                x, z = mc.game_point(c[:, 0], c[:, 1])
                state_line.append([[round(float(a), 0), round(float(b), 0)] for a, b in zip(x, z)])
    # Extra names for the Helena area's parts of town, placed from public map coordinates.
    for name, lon, lat in (("East Helena", -111.9150, 46.5890), ("Montana City", -111.9360, 46.5370),
                           ("Helena Valley", -111.9700, 46.6800), ("North Hills", -112.0050, 46.7050),
                           ("Westside", -112.0600, 46.5950), ("Ten Mile", -112.1300, 46.5780),
                           ("Lake Helena", -111.9307, 46.6952), ("Hauser Lake", -111.8976, 46.7071),
                           ("Canyon Ferry Lake", -111.6300, 46.5000)):
        x, z = mc.game_point(lon, lat)
        towns.append({"name": name, "at": [round(float(x), 1), round(float(z), 1)], "size": 0.0, "part": True})
    print("  %d town names" % len(towns))

    places = {
        "region_size": REGION,
        "cell": CELL,
        "sample_scale": SAMPLE_SCALE,
        "regions": index,
        "kinds": kinds_list,
        "towns": towns,
        "state_line": state_line,
        "helena": [round(float(v), 1) for v in mc.game_point(-112.0375, 46.5870)],
        "helena_airport": [round(float(v), 1) for v in mc.game_point(-111.9828, 46.6068)],
        "minimaps": {},
    }
    places["minimaps"]["state"] = draw_state_map(ground, minimap_lines, state_line)
    places["minimaps"]["helena"] = draw_helena_map(ground, minimap_lines)
    with open(os.path.join(OUT, "montana_places.json"), "w") as f:
        json.dump(places, f, separators=(",", ":"))
    print("  montana_places.json %.1f MB" % (os.path.getsize(os.path.join(OUT, "montana_places.json")) / 1e6))


def write_rivers(ground, far_box):
    """The named rivers of the state, as ribbons on the ground, into
    montana_water.json: the big ones everywhere, the rest of 8 km and more."""
    import pyarrow.compute as pc
    import shapely

    def in_box(x, z, b):
        return (x >= b[0]) & (x <= b[2]) & (z >= b[1]) & (z <= b[3])

    print("Rivers")
    water = bm.read_parquet("water.parquet", ["subtype", "class", "names", "is_intermittent", "geometry"])
    wnames = pc.struct_field(water["names"], "primary").to_pylist()
    rivers_out = []
    river_km = 0.0
    hel_box = bm.layer_box("helena")
    for g, s, c, n, inter in zip(shapely.from_wkb(water["geometry"].to_numpy(zero_copy_only=False)),
                                 water["subtype"].to_pylist(), water["class"].to_pylist(), wnames,
                                 water["is_intermittent"].to_pylist()):
        if s != "river" or c != "river" or inter or not n:
            continue
        tid = shapely.get_type_id(g)
        lines = [g] if tid == 1 else (list(g.geoms) if tid == 5 else [])
        for line in lines:
            coords = np.asarray(line.coords)
            if len(coords) < 2:
                continue
            x, z = mc.game_point(coords[:, 0], coords[:, 1])
            pts = np.stack([x, z], axis=1)
            cum = np.r_[0.0, np.cumsum(np.hypot(*np.diff(pts, axis=0).T))]
            if cum[-1] < 1500.0 or (n not in bm.BIG_RIVERS and cum[-1] < 8000.0):
                continue
            if not (mc.MT_WEST < coords[:, 0].mean() < mc.MT_EAST and mc.MT_SOUTH < coords[:, 1].mean() < mc.MT_NORTH):
                continue
            middle = pts[len(pts) // 2]
            if in_box(middle[0], middle[1], far_box):
                continue
            near = in_box(middle[0], middle[1], hel_box)
            step = 20.0 if near else 60.0
            t = np.linspace(0.0, cum[-1], max(2, int(cum[-1] / step) + 1))
            rx_ = np.interp(t, cum, pts[:, 0])
            rz_ = np.interp(t, cum, pts[:, 1])
            ry = ground.height(rx_, rz_)
            big = n in bm.BIG_RIVERS
            width = (90.0 if near else 60.0) if big else 24.0
            rivers_out.append({"name": n, "width": width,
                               "points": [[round(float(a), 1), round(float(b) + 0.4, 2), round(float(cc), 1)]
                                          for a, b, cc in zip(rx_, ry, rz_)]})
            river_km += cum[-1] / 1000.0
    water_json = json.load(open(os.path.join(OUT, "montana_water.json")))
    water_json["rivers"] = rivers_out
    with open(os.path.join(OUT, "montana_water.json"), "w") as f:
        json.dump(water_json, f, separators=(",", ":"))
    print("  %d stretches, %.0f km; montana_water.json %.1f MB" % (len(rivers_out), river_km,
          os.path.getsize(os.path.join(OUT, "montana_water.json")) / 1e6))


# towns.gd WALLS, for the blocks of buildings that have no colour of their own.
WALLS_FAR = [(0.86, 0.83, 0.76), (0.93, 0.92, 0.88), (0.70, 0.74, 0.78), (0.78, 0.68, 0.55),
             (0.62, 0.48, 0.38), (0.82, 0.80, 0.70), (0.66, 0.70, 0.64), (0.90, 0.86, 0.80)]


def write_blocks(blocks):
    """map_data/montana_blocks.bin (gzip): for montana_blocks.gd, every
    region's blocks. Header: magic, region count; then per region: x, z,
    first block, count (int32); then the blocks, 21 bytes each: centre x
    and z from the region's middle in 0.5 m (int16), width and length in
    0.1 m (uint16), turn in 1/10000 rad (int16), base (float32), height in
    0.1 m (uint16), red, green, blue, and the square's x and z from the
    region's corner (uint8 x5)."""
    span = CELL * REGION
    table = []
    blob = bytearray()
    total = 0
    for (rx, rz), items in sorted(blocks.items()):
        middle = ((rx + 0.5) * span, (rz + 0.5) * span)
        table.append((rx, rz, total, len(items)))
        for cx, cz, w, l, angle, base, height, colour, sq in items:
            blob += struct.pack("<hhHHhfHBBBBB", int(round((cx - middle[0]) * 2.0)), int(round((cz - middle[1]) * 2.0)),
                                min(int(round(w * 10.0)), 65535), min(int(round(l * 10.0)), 65535),
                                int(round(angle * 10000.0)), float(base), min(int(round(height * 10.0)), 65535),
                                int(round(colour[0] * 255)), int(round(colour[1] * 255)), int(round(colour[2] * 255)),
                                sq[0] - rx * REGION, sq[1] - rz * REGION)
        total += len(items)
    head = struct.pack("<4si", b"MTB1", len(table)) + np.array(table, dtype="<i4").tobytes()
    path = os.path.join(OUT, "montana_blocks.bin")
    with open(path, "wb") as f:
        f.write(gzip.compress(head + bytes(blob), 9, mtime=0))
    print("  %d far blocks, %.1f MB" % (total, os.path.getsize(path) / 1e6))


def shaded_ground(ground, name, x0, z0, spacing, cols, rows):
    """A picture of the ground as the maps draw it: green lowland to brown
    and white heights, woods darker, water blue, with hill shading."""
    xs = x0 + (np.arange(cols) + 0.5) * spacing
    zs = z0 + (np.arange(rows) + 0.5) * spacing
    gx, gz = np.meshgrid(xs, zs)
    h = ground.height(gx, gz) + bm.BASE
    wet = ground.water(gx, gz)
    dzdx = np.gradient(h, spacing, axis=1)
    dzdz = np.gradient(h, spacing, axis=0)
    shade = np.clip(1.0 - (dzdx - dzdz) * 0.9, 0.55, 1.35)
    t = np.clip((h - 600.0) / 2600.0, 0.0, 1.0)
    low = np.array([0.55, 0.62, 0.42])
    mid = np.array([0.62, 0.55, 0.40])
    high = np.array([0.90, 0.90, 0.92])
    col = np.where(t[..., None] < 0.55, low + (mid - low) * (t[..., None] / 0.55),
                   mid + (high - mid) * ((t[..., None] - 0.55) / 0.45) ** 2)
    col = col * shade[..., None]
    col[wet] = [0.25, 0.42, 0.62]
    return (np.clip(col, 0, 1) * 255).astype(np.uint8)


def draw_state_map(ground, lines, state_line):
    x0, z0, x1, z1 = bm.layer_box("state")
    cols = 4096
    spacing = (x1 - x0) / cols
    rows = int((z1 - z0) / spacing)
    img = Image.fromarray(shaded_ground(ground, "state", x0, z0, spacing, cols, rows), "RGB")
    draw = ImageDraw.Draw(img)

    def px(p):
        return [((a - x0) / spacing, (b - z0) / spacing) for a, b in p]

    for kind, unpaved, p in lines:
        if kind <= 1:
            draw.line(px(p), fill=(250, 215, 90) if kind == 0 else (245, 240, 225), width=2 if kind == 0 else 1)
        elif kind <= 2:
            draw.line(px(p), fill=(225, 220, 205), width=1)
    for ring in state_line:
        draw.line(px(ring + ring[:1]), fill=(180, 40, 60), width=2)
    img.save(os.path.join(OUT, "minimap_state.png"), optimize=True)
    return [x0, z0, cols * spacing, rows * spacing]


def draw_helena_map(ground, lines):
    x0, z0, x1, z1 = bm.layer_box("city")
    spacing = 8.0
    cols = int((x1 - x0) / spacing)
    rows = int((z1 - z0) / spacing)
    img = Image.fromarray(shaded_ground(ground, "helena", x0, z0, spacing, cols, rows), "RGB")
    draw = ImageDraw.Draw(img)
    widths = [4, 3, 3, 2, 2, 2, 1, 1]
    for kind, unpaved, p in sorted(lines, key=lambda l: -l[0]):
        if p[:, 0].max() < x0 or p[:, 0].min() > x1 or p[:, 1].max() < z0 or p[:, 1].min() > z1:
            continue
        colour = (250, 215, 90) if kind == 0 else ((245, 240, 225) if kind <= 3 else (230, 228, 222))
        if unpaved:
            colour = (190, 165, 125)
        draw.line([((a - x0) / spacing, (b - z0) / spacing) for a, b in p], fill=colour, width=widths[kind])
    img.save(os.path.join(OUT, "minimap_helena.png"), optimize=True)
    return [x0, z0, cols * spacing, rows * spacing]


if __name__ == "__main__":
    if sys.argv[1:] == ["rivers"]:
        write_rivers(Ground(), (bm.FAR_ORIGIN[0], bm.FAR_ORIGIN[1], bm.FAR_ORIGIN[0] + 4095 * bm.FAR_SP,
                                bm.FAR_ORIGIN[1] + 4095 * bm.FAR_SP))
    else:
        main()
