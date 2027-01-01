"""Bakes the Montana map (Build 97): the whole state's ground round the
Flathead Lake world, with Helena in the most detail.

    pip install pillow numpy scipy shapely pyarrow
    python tools/fetch_montana.py          # the open map data, into tools/osm_cache/montana/
    python tools/bake_montana.py           # this: the ground, water and woods
    python tools/bake_montana_places.py    # then the roads, buildings and maps

Three new layers of ground, each a picture like the lake map's (red and green
a 16-bit height, blue the surface kind and woods):

    map_data/terrain_state.png    all of Montana and a little round it, one
                                  height every 128 m (from the 10 m USGS data)
    map_data/terrain_helena.png   the Helena Valley and the mountains round it,
                                  one every 16 m
    map_data/terrain_city.png     Helena and East Helena, one every 4 m

The game reads the finest layer that covers a spot: the lake maps and the
far terrain round Flathead Lake first (as before), then the city, the Helena
area, then the state. Where a layer ends it is eased into the one outside it
over its last stretch, so no step shows.

Also here: every lake and reservoir of the state at its real level (flat
water over a bed shaped from the distance to shore), the rivers, and the
woods from the land cover. The far terrain round Flathead Lake loses its
"beyond the wall" marks, since the wall now runs round the whole state.

Writes scripts/map_info.gd's Montana constants and map_data/montana_water.json.

Elevation: Terrain Tiles on AWS Open Data (USGS 3DEP, public domain).
Water and land cover: Overture Maps (water from OpenStreetMap, ODbL; land
cover from ESA WorldCover, CC BY 4.0).
"""

import json
import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import montana_common as mc   # noqa: E402

Image.MAX_IMAGE_PIXELS = None
ROOT = os.path.dirname(HERE)
OUT = os.path.join(ROOT, "map_data")
SRC = os.path.join(HERE, "osm_cache", "montana")
BASE = 901.0   # metres above sea level of the pad (MapInfo.BASE_ELEVATION)

# name: origin x, origin z, spacing, columns, rows, height scale, offset, elevation zoom
LAYERS = {
    "state":  (-138240.0, -129536.0, 128.0, 7040, 4064, 10.0, 400.0, 10),
    "helena": (131008.0, 110016.0, 16.0, 4256, 3760, 20.0, 100.0, 13),
    "city":   (153600.0, 131600.0, 4.0, 6000, 3500, 40.0, 0.0, 14),
}
# How far in from a layer's edge it is eased into the layer outside it (m).
EASE = {"state": 0.0, "helena": 2400.0, "city": 480.0}
OUTER = {"helena": "state", "city": "helena"}

# The far terrain round Flathead Lake (MapInfo.FAR_*), kept as it is but for
# its outer band, eased into the state layer, and its "beyond the wall" marks.
FAR_FILE = os.path.join(OUT, "terrain_far.png")
FAR_ORIGIN = (-62592.0, -68096.0)
FAR_SP = 32.0
FAR_SCALE, FAR_OFFSET = 20.0, 300.0
FAR_EASE = 1536.0

# The wall round the world: the state's box and about a kilometre more.
EDGE_MARGIN = 1200.0

WATER_KIND = 5


def layer_box(name):
    x0, z0, sp, cols, rows = LAYERS[name][:5]
    return x0, z0, x0 + (cols - 1) * sp, z0 + (rows - 1) * sp


def bilinear(h, x0, z0, sp, x, z):
    """The game's own lookup: bilinear between samples (clamped)."""
    rows, cols = h.shape
    gx = np.clip((np.asarray(x) - x0) / sp, 0.0, cols - 1.001)
    gz = np.clip((np.asarray(z) - z0) / sp, 0.0, rows - 1.001)
    c = gx.astype(np.int64)
    r = gz.astype(np.int64)
    fx = gx - c
    fz = gz - r
    h00 = h[r, c]
    h10 = h[r, c + 1]
    h01 = h[r + 1, c]
    h11 = h[r + 1, c + 1]
    return (h00 + (h10 - h00) * fx) + ((h01 + (h11 - h01) * fx) - (h00 + (h10 - h00) * fx)) * fz


def quantise(h, scale, offset):
    v = np.clip(np.round((h + offset) * scale), 0, 65535).astype(np.uint16)
    return v, v.astype(np.float64) / scale - offset


def layer_heights(name):
    x0, z0, sp, cols, rows, scale, offset, zoom = LAYERS[name]
    # The area in degrees: from points round the layer's edge.
    ex = np.r_[x0 + np.arange(cols) * sp, x0 + np.arange(cols) * sp, np.full(rows, x0), np.full(rows, x0 + (cols - 1) * sp)]
    ez = np.r_[np.full(cols, z0), np.full(cols, z0 + (rows - 1) * sp), z0 + np.arange(rows) * sp, z0 + np.arange(rows) * sp]
    elon, elat = mc.lonlat(ex, ez)
    pad = 0.02
    mosaic = mc.Mosaic(float(elon.min()) - pad, float(elon.max()) + pad, float(elat.min()) - pad, float(elat.max()) + pad, zoom)
    if name == "state":
        # 128 m from about 100 m pixels: soften a little first so peaks don't flicker.
        mosaic.h = ndimage.gaussian_filter(mosaic.h, 0.6).astype(np.float32)
    out = np.empty((rows, cols), dtype=np.float64)
    step = 128
    xs = x0 + np.arange(cols) * sp
    for r0 in range(0, rows, step):
        zs = z0 + np.arange(r0, min(rows, r0 + step)) * sp
        gx, gz = np.meshgrid(xs, zs)
        lon, lat = mc.lonlat(gx, gz)
        out[r0:r0 + len(zs)] = mosaic.sample(lon, lat) - BASE
    del mosaic
    return out


def mask_of(name, poly):
    """A polygon filled on a layer's grid: (first row, first column, mask), or None."""
    cols, rows = LAYERS[name][3], LAYERS[name][4]
    ring = to_grid(name, poly.exterior.coords)
    c0 = max(int(math.floor(ring[:, 0].min())) - 1, 0)
    r0 = max(int(math.floor(ring[:, 1].min())) - 1, 0)
    c1 = min(int(math.ceil(ring[:, 0].max())) + 2, cols)
    r1 = min(int(math.ceil(ring[:, 1].max())) + 2, rows)
    if c1 <= c0 or r1 <= r0:
        return None
    image = Image.new("L", (c1 - c0, r1 - r0), 0)
    draw = ImageDraw.Draw(image)
    draw.polygon([tuple(p) for p in ring - [c0, r0]], fill=1)
    for hole in poly.interiors:
        h = to_grid(name, hole.coords) - [c0, r0]
        if len(h) >= 3:
            draw.polygon([tuple(p) for p in h], fill=0)
    mask = np.asarray(image, dtype=bool)
    if not mask.any():
        return None
    return r0, c0, mask


# --- Overture data (fetch_montana.py) -----------------------------------------

def read_parquet(name, columns):
    import pyarrow.parquet as pq
    path = os.path.join(SRC, name)
    if not os.path.exists(path):
        sys.exit("Missing %s: run tools/fetch_montana.py first." % path)
    return pq.read_table(path, columns=columns)


def polygons_of(geom):
    import shapely
    if geom is None:
        return []
    t = shapely.get_type_id(geom)
    if t == 3:
        return [geom]
    if t == 6:
        return list(geom.geoms)
    return []


def to_grid(name, coords):
    x0, z0, sp = LAYERS[name][:3]
    lon = np.asarray(coords)[:, 0]
    lat = np.asarray(coords)[:, 1]
    x, z = mc.game_point(lon, lat)
    return np.stack([(x - x0) / sp, (z - z0) / sp], axis=1)


def rasterise(name, polys, value=1, hole_value=0, image=None):
    cols, rows = LAYERS[name][3], LAYERS[name][4]
    if image is None:
        image = Image.new("L", (cols, rows), 0)
    draw = ImageDraw.Draw(image)
    for poly in polys:
        ring = to_grid(name, poly.exterior.coords)
        if len(ring) >= 3:
            draw.polygon([tuple(p) for p in ring], fill=value)
        for hole in poly.interiors:
            h = to_grid(name, hole.coords)
            if len(h) >= 3:
                draw.polygon([tuple(p) for p in h], fill=hole_value)
    return image


def main():
    import shapely
    import pyarrow.compute as pc

    os.makedirs(OUT, exist_ok=True)
    far_box = (FAR_ORIGIN[0], FAR_ORIGIN[1], FAR_ORIGIN[0] + 4095 * FAR_SP, FAR_ORIGIN[1] + 4095 * FAR_SP)

    heights = {}
    for name in ("state", "helena", "city"):
        print("Elevation for the %s layer" % name)
        heights[name] = layer_heights(name)

    # Water: lakes and reservoirs, and the rivers drawn as ribbons.
    print("Water")
    water = read_parquet("water.parquet", ["subtype", "class", "names", "is_intermittent", "geometry"])
    geoms = shapely.from_wkb(water["geometry"].to_numpy(zero_copy_only=False))
    subtypes = water["subtype"].to_pylist()
    classes = water["class"].to_pylist()
    names = pc.struct_field(water["names"], "primary").to_pylist()
    intermittent = water["is_intermittent"].to_pylist()
    km2 = 76000.0 * 111200.0 / 1e6   # square degrees to km2, near enough to pick sizes
    lakes = []
    for g, s, c, n, i in zip(geoms, subtypes, classes, names, intermittent):
        if s not in ("lake", "reservoir", "water", "river") or c in ("wastewater", "basin", "swimming_pool", "fairway"):
            continue
        if i:
            continue
        for poly in polygons_of(g):
            area = shapely.area(poly) * km2
            if area < 0.02:
                continue
            lakes.append((poly, n or "", area, s))
    print("  %d water areas" % len(lakes))

    kinds = {name: np.zeros((LAYERS[name][4], LAYERS[name][3]), dtype=np.uint8) for name in LAYERS}
    min_area = {"state": 0.6, "helena": 0.03, "city": 0.02}
    boxes = {}
    for name in LAYERS:
        box = layer_box(name)
        blon, blat = mc.lonlat(np.array([box[0], box[2], box[0], box[2]]), np.array([box[1], box[1], box[3], box[3]]))
        boxes[name] = (blon.min() - 0.05, blon.max() + 0.05, blat.min() - 0.05, blat.max() + 0.05)
    kept = []
    counts = {name: 0 for name in LAYERS}
    for poly, n, area, s in lakes:
        bx0, by0, bx1, by1 = poly.bounds
        level = None
        mesh_layer = None
        for name in ("state", "helena", "city"):
            if area < min_area[name]:
                continue
            w, e, s_, n_ = boxes[name]
            if bx1 < w or bx0 > e or by1 < s_ or by0 > n_:
                continue
            got = mask_of(name, poly)
            if got is None:
                continue
            r0, c0, mask = got
            if mask.sum() < 3:
                continue
            sp = LAYERS[name][2]
            h = heights[name][r0:r0 + mask.shape[0], c0:c0 + mask.shape[1]]
            if level is None:
                # Its level: the flat water in the elevation data.
                level = float(np.percentile(h[mask], 30))
            inside = ndimage.distance_transform_edt(np.pad(mask, 1)) [1:-1, 1:-1] * sp
            depth = np.minimum(1.5 + inside * 0.06, 40.0)
            h[mask] = np.minimum(h[mask], level - depth[mask])
            kinds[name][r0:r0 + mask.shape[0], c0:c0 + mask.shape[1]][mask] = WATER_KIND
            counts[name] += 1
            if mesh_layer is None:
                mesh_layer = name
                # Runs of samples for the water mesh (far_land.gd's format),
                # a sample wider all round so it reaches under the shore.
                wide = ndimage.binary_dilation(np.pad(mask, 1), iterations=1)
                runs = []
                for r in np.where(wide.any(axis=1))[0]:
                    row = wide[r]
                    edges = np.flatnonzero(np.diff(np.r_[0, row.astype(np.int8), 0]))
                    for ea, eb in zip(edges[::2], edges[1::2]):
                        runs.append([int(r + r0 - 1), int(ea + c0 - 1), int(eb - 1 + c0 - 1)])
                x0, z0 = LAYERS[name][0], LAYERS[name][1]
                rr = np.array([q[0] for q in runs], dtype=np.float64)
                middle = (x0 + np.mean([(q[1] + q[2]) * 0.5 for q in runs]) * sp, z0 + rr.mean() * sp)
                kept.append({"name": n, "layer": name, "level": round(level, 2), "runs": runs, "middle": middle})
    for name in LAYERS:
        print("  %s: %d lakes and reservoirs" % (name, counts[name]))
    hel_box = layer_box("helena")

    def in_rect(p, b, margin=0.0):
        return b[0] - margin <= p[0] <= b[2] + margin and b[1] - margin <= p[1] <= b[3] + margin

    kept = [k for k in kept if not in_rect(k["middle"], far_box)]
    print("  %d lake meshes" % len(kept))

    # Woods from the land cover: forest polygons.
    print("Woods")
    cover = read_parquet("land_cover.parquet", ["subtype", "geometry"])
    forest = [g for g, s in zip(shapely.from_wkb(cover["geometry"].to_numpy(zero_copy_only=False)), cover["subtype"].to_pylist())
              if s == "forest"]
    forest_polys = [p for g in forest for p in polygons_of(g)]
    print("  %d forest areas" % len(forest_polys))
    woods = {}
    for name in ("state", "helena", "city"):
        img = rasterise(name, forest_polys, 255, 0)
        wood = np.asarray(img, dtype=np.float32) / 255.0
        # Soften the edges a little, and thin the woods over steep rock and above the tree line.
        wood = ndimage.gaussian_filter(wood, 1.0 if name == "state" else 1.5)
        h = heights[name]
        asl = h + BASE
        sp = LAYERS[name][2]
        gz, gx = np.gradient(h, sp)
        slope = np.hypot(gx, gz)
        # Montana's woods are mostly open pine and fir: thin them by a broad,
        # smooth noise so they aren't one even carpet.
        rng = np.random.default_rng(970 + len(name))
        cells = max(4, int(1500.0 / sp))
        noise = ndimage.zoom(rng.random((wood.shape[0] // cells + 2, wood.shape[1] // cells + 2)), cells, order=1)
        wood *= 0.35 + 0.55 * noise[:wood.shape[0], :wood.shape[1]]
        wood *= np.clip((3050.0 - asl) / 250.0, 0.0, 1.0)
        wood *= np.clip((1.3 - slope) / 0.4, 0.0, 1.0)
        wood[kinds[name] == WATER_KIND] = 0.0
        woods[name] = np.clip(np.round(wood * 31.0), 0, 31).astype(np.uint8)

    # The big airports: their runways levelled, in every layer they cross.
    runways = airport_runways(heights, far_box)

    # Ease each inner layer into the one outside it, then quantise.
    print("Seams")
    quant = {}
    codes = {}
    for name in ("state", "helena", "city"):
        x0, z0, sp, cols, rows, scale, offset, _ = LAYERS[name]
        h = heights[name]
        if name in OUTER:
            outer = OUTER[name]
            ox0, oz0, osp = LAYERS[outer][:3]
            xs = x0 + np.arange(cols) * sp
            zs = z0 + np.arange(rows) * sp
            gx, gz = np.meshgrid(xs, zs)
            outer_h = bilinear(quant[outer], ox0, oz0, osp, gx, gz)
            d = np.minimum(np.minimum(np.arange(cols)[None, :], cols - 1 - np.arange(cols)[None, :]),
                           np.minimum(np.arange(rows)[:, None], rows - 1 - np.arange(rows)[:, None])) * sp
            t = np.clip(d / EASE[name], 0.0, 1.0)
            t = t * t * (3.0 - 2.0 * t)
            h = outer_h + (h - outer_h) * t
        v, q = quantise(h, scale, offset)
        quant[name] = q
        codes[name] = v
        lo, hi = float(q.min()), float(q.max())
        print("  %s: %.0f to %.0f m above sea level" % (name, lo + BASE, hi + BASE))

    # The far terrain: its outer band eased into the state's, and no more
    # "beyond the wall" marks.
    print("The far terrain round Flathead Lake")
    # Eased from bake_far.py's own picture, kept aside the first time, so the
    # bake can run again without easing twice.
    pristine = os.path.join(HERE, "osm_cache", "montana", "terrain_far_before_montana.png")
    if not os.path.exists(pristine):
        import shutil
        shutil.copyfile(FAR_FILE, pristine)
    far = np.asarray(Image.open(pristine).convert("RGB")).copy()
    far_h = (far[:, :, 0].astype(np.float64) * 256.0 + far[:, :, 1]) / FAR_SCALE - FAR_OFFSET
    n = far.shape[0]
    xs = FAR_ORIGIN[0] + np.arange(n) * FAR_SP
    zs = FAR_ORIGIN[1] + np.arange(n) * FAR_SP
    gx, gz = np.meshgrid(xs, zs)
    s = LAYERS["state"]
    state_at = bilinear(quant["state"], s[0], s[1], s[2], gx, gz)
    idx = np.arange(n)
    d = np.minimum(np.minimum(idx[None, :], n - 1 - idx[None, :]), np.minimum(idx[:, None], n - 1 - idx[:, None])) * FAR_SP
    t = np.clip(d / FAR_EASE, 0.0, 1.0)
    t = t * t * (3.0 - 2.0 * t)
    far_new = state_at + (far_h - state_at) * t
    fv = np.clip(np.round((far_new + FAR_OFFSET) * FAR_SCALE), 0, 65535).astype(np.uint16)
    far[:, :, 0] = (fv >> 8).astype(np.uint8)
    far[:, :, 1] = (fv & 255).astype(np.uint8)
    blue = far[:, :, 2]
    beyond = (blue & 7) == 4
    blue[beyond] = blue[beyond] & np.uint8(0xF8)
    far[:, :, 2] = blue
    print("  %d samples were beyond the old wall" % int(beyond.sum()))
    Image.fromarray(far, "RGB").save(FAR_FILE, optimize=True)

    # The state layer inside the far terrain: the far terrain's own heights,
    # so the distant ground drawn from the state layer matches.
    # (Only for looks far off: the game reads the far terrain there.)

    print("Writing the layers")
    for name in ("state", "helena", "city"):
        v = codes[name]
        rgb = np.zeros(v.shape + (3,), dtype=np.uint8)
        rgb[:, :, 0] = (v >> 8).astype(np.uint8)
        rgb[:, :, 1] = (v & 255).astype(np.uint8)
        rgb[:, :, 2] = (kinds[name] & 7) | (woods[name] << 3)
        path = os.path.join(OUT, "terrain_%s.png" % ("city" if name == "city" else name))
        Image.fromarray(rgb, "RGB").save(path, optimize=True)
        print("  %s %d x %d, %.1f MB" % (os.path.basename(path), v.shape[1], v.shape[0], os.path.getsize(path) / 1e6))

    # Kinds are also needed by the places bake (roads on water are bridges).
    np.savez_compressed(os.path.join(HERE, "osm_cache", "montana", "baked_heights.npz"),
                        **{k: v for k, v in codes.items()},
                        **{"kind_" + k: v for k, v in kinds.items()})

    water_out = {
            "layers": {k: [LAYERS[k][0], LAYERS[k][1], LAYERS[k][2]] for k in LAYERS},
        "lakes": [{"name": k["name"], "layer": k["layer"], "level": k["level"], "runs": k["runs"]} for k in kept],
        "runways": runways,
    }
    # bake_montana_places.py adds the rivers: keep them if they're there.
    old_path = os.path.join(OUT, "montana_water.json")
    if os.path.exists(old_path):
        try:
            water_out["rivers"] = json.load(open(old_path)).get("rivers", [])
        except ValueError:
            pass
    with open(os.path.join(OUT, "montana_water.json"), "w") as f:
        json.dump(water_out, f, separators=(",", ":"))
    print("  montana_water.json %.1f MB" % (os.path.getsize(os.path.join(OUT, "montana_water.json")) / 1e6))

    write_map_info()


BIG_RIVERS = {"Missouri River", "Yellowstone River", "Clark Fork", "Kootenai River", "Flathead River",
              "Bighorn River", "Milk River", "Marias River", "Musselshell River", "Powder River",
              "Bitterroot River", "Madison River", "Jefferson River", "Gallatin River", "Sun River",
              "Blackfoot River", "Big Hole River", "Beaverhead River", "Tongue River", "Teton River",
              "Smith River", "Clark Fork River", "Dearborn River"}


def airport_runways(heights, far_box):
    """Montana's runways of 1,800 m and more (Overture's airport lines, from
    OpenStreetMap), each named for the nearest town, levelled flat at the
    height of its middle with the ground eased back over 60 m beside it.
    Returns them in world.json's runway form for landmarks.gd."""
    import shapely
    import pyarrow.compute as pc
    infra = read_parquet("infrastructure.parquet", ["class", "geometry"])
    places = read_parquet("boundaries.parquet", ["subtype", "region", "names", "geometry"])
    towns = []
    montana = None
    for st, rg, nm, g in zip(places["subtype"].to_pylist(), places["region"].to_pylist(), places["names"].to_pylist(),
                             shapely.from_wkb(places["geometry"].to_numpy(zero_copy_only=False))):
        if st == "locality" and rg == "US-MT" and nm and nm.get("primary") and "/" not in nm["primary"]:
            towns.append((nm["primary"], g, shapely.area(g)))
        if st == "region" and rg == "US-MT":
            montana = g
    out = []
    for c, g in zip(infra["class"].to_pylist(), shapely.from_wkb(infra["geometry"].to_numpy(zero_copy_only=False))):
        if c != "runway" or shapely.get_type_id(g) != 1:
            continue
        coords = np.asarray(g.coords)
        if montana is not None and not shapely.contains_xy(montana, coords[:, 0].mean(), coords[:, 1].mean()):
            continue   # in Idaho, Wyoming or Canada
        lonlat_mid = shapely.Point(coords[:, 0].mean(), coords[:, 1].mean())
        x, z = mc.game_point(coords[[0, -1], 0], coords[[0, -1], 1])
        a = np.array([x[0], z[0]])
        b = np.array([x[1], z[1]])
        length = float(np.hypot(*(b - a)))
        centre = (a + b) * 0.5
        if length < 1800.0:
            continue
        if far_box[0] <= centre[0] <= far_box[2] and far_box[1] <= centre[1] <= far_box[3]:
            continue
        along = (b - a) / length
        heading = math.degrees(math.atan2(along[0], -along[1])) % 360.0
        if heading >= 180.0:
            heading -= 180.0
            along = -along
        width = 45.0
        mid = None
        for name in ("state", "helena", "city"):
            x0, z0, sp, cols, rows = LAYERS[name][:5]
            h = heights[name]
            reach = length * 0.5 + 120.0
            c0 = int(max((centre[0] - reach - x0) / sp, 0))
            c1 = int(min((centre[0] + reach - x0) / sp + 2, cols))
            r0 = int(max((centre[1] - reach - z0) / sp, 0))
            r1 = int(min((centre[1] + reach - z0) / sp + 2, rows))
            if c1 <= c0 or r1 <= r0:
                continue
            gx, gz = np.meshgrid(x0 + np.arange(c0, c1) * sp, z0 + np.arange(r0, r1) * sp)
            t = (gx - centre[0]) * along[0] + (gz - centre[1]) * along[1]
            s_ = -(gx - centre[0]) * along[1] + (gz - centre[1]) * along[0]
            if mid is None:
                on = (np.abs(t) < length * 0.5) & (np.abs(s_) < max(width, sp))
                if not on.any():
                    continue
                mid = float(np.median(h[r0:r1, c0:c1][on]))
            out_t = np.maximum(np.abs(t) - (length * 0.5 + 60.0), 0.0)
            out_s = np.maximum(np.abs(s_) - (width * 0.5 + 40.0), 0.0)
            gap = np.hypot(out_t, out_s)
            w = np.clip(1.0 - gap / 60.0, 0.0, 1.0)
            w = w * w * (3.0 - 2.0 * w)
            block = h[r0:r1, c0:c1]
            block[:] = block + (mid - 0.25 - block) * w
        if mid is None:
            continue
        # Named for the town whose limits hold it, or the nearest.
        near = min(towns, key=lambda tw: (round(shapely.distance(tw[1], lonlat_mid), 3), -tw[2]))
        out.append({"name": "%s airport" % near[0], "surface": "asphalt", "centre": [round(float(centre[0]), 1), round(float(centre[1]), 1)],
                    "heading": round(heading, 3), "length": round(length, 1), "width": width,
                    "height_mid": round(mid, 2), "slope": 0.0})
    # One name each: the longest runway of a town keeps the plain name.
    seen = {}
    for r in sorted(out, key=lambda r: -r["length"]):
        if r["name"] in seen:
            seen[r["name"]] += 1
            r["name"] = r["name"].replace(" airport", " airport %d" % seen[r["name"]])
        else:
            seen[r["name"]] = 1
    print("  %d runways levelled: %s" % (len(out), ", ".join(sorted(set(r["name"] for r in out)))))
    return out


def ground_height(quant, x, z):
    """The game's ground at map points, from the finest new layer there."""
    x = np.asarray(x, dtype=np.float64)
    z = np.asarray(z, dtype=np.float64)
    out = np.empty_like(x)
    done = np.zeros(x.shape, dtype=bool)
    for name in ("city", "helena", "state"):
        x0, z0, sp, cols, rows = LAYERS[name][:5]
        gx = (x - x0) / sp
        gz = (z - z0) / sp
        inside = (~done) & (gx >= 0) & (gz >= 0) & (gx <= cols - 1.001) & (gz <= rows - 1.001)
        if name == "state":
            inside = ~done
        if inside.any():
            out[inside] = bilinear(quant[name], x0, z0, sp, x[inside], z[inside])
            done |= inside
    return out


def write_map_info():
    path = os.path.join(ROOT, "scripts", "map_info.gd")
    text = open(path).read()
    marker = "## --- Montana (written by tools/bake_montana.py) ---"
    if marker in text:
        text = text[:text.index(marker)].rstrip() + "\n"
    # bake_far.py's wall round the far terrain is kept as FAR_EDGE; EDGE is
    # now the wall round the state.
    text = text.replace("const EDGE := Vector4(", "const FAR_EDGE := Vector4(")
    s = layer_box("state")
    edge = (s[0] + 512.0, s[1] + 512.0, s[2] - 512.0, s[3] - 512.0)
    # Fit the wall to the state's box, with a margin.
    wx0, wz0 = mc.game_point(mc.MT_WEST, mc.MT_NORTH)
    wx1, wz1 = mc.game_point(mc.MT_EAST, mc.MT_SOUTH)
    edge = (max(edge[0], math.floor(wx0 - EDGE_MARGIN)), max(edge[1], math.floor(wz0 - EDGE_MARGIN)),
            min(edge[2], math.ceil(wx1 + EDGE_MARGIN)), min(edge[3], math.ceil(wz1 + EDGE_MARGIN)))
    lines = [marker]
    for name, const in (("state", "STATE"), ("helena", "HELENA"), ("city", "CITY")):
        x0, z0, sp, cols, rows, scale, offset, _ = LAYERS[name]
        lines.append('const %s_FILE := "res://map_data/terrain_%s.png"' % (const, name))
        lines.append("const %s_ORIGIN := Vector2(%.1f, %.1f)" % (const, x0, z0))
        lines.append("const %s_SPACING := %.1f" % (const, sp))
        lines.append("const %s_SIZE := Vector2i(%d, %d)" % (const, cols, rows))
        lines.append("const %s_SCALE := %.1f" % (const, scale))
        lines.append("const %s_OFFSET := %.1f" % (const, offset))
    lines.append('const MONTANA_WATER_FILE := "res://map_data/montana_water.json"')
    lines.append("## The wall round the world since Build 97: round the whole state, x0, z0, x1, z1.")
    lines.append("const EDGE := Vector4(%.1f, %.1f, %.1f, %.1f)" % edge)
    text = text.rstrip() + "\n\n" + "\n".join(lines) + "\n"
    open(path, "w").write(text)
    print("Wrote %s (wall %.0f x %.0f km)" % (path, (edge[2] - edge[0]) / 1000.0, (edge[3] - edge[1]) / 1000.0))


if __name__ == "__main__":
    if sys.argv[1:] == ["info"]:
        write_map_info()
    else:
        main()
