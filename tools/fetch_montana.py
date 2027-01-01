"""Downloads the open map data for the Montana map (Build 97) into
tools/osm_cache/montana/ (not committed; the baked map in map_data/ is).

    pip install pyarrow
    python tools/fetch_montana.py

From Overture Maps (https://overturemaps.org), release 2026-12-16.0, on AWS
Open Data, the parts that fall in Montana's box:

    roads.parquet       every road, street and track (transportation segments,
                        from OpenStreetMap; ODbL)
    buildings.parquet   building outlines (OpenStreetMap, Microsoft and Esri
                        Community Maps footprints; ODbL)
    water.parquet       lakes, reservoirs and rivers (OpenStreetMap; ODbL)
    land_cover.parquet  forest, grass, rock and the rest (ESA WorldCover; CC BY 4.0)
    boundaries.parquet  the state and county lines and towns (divisions; ODbL)
    infrastructure.parquet  airport runways and the like (OpenStreetMap; ODbL)

Elevation tiles are fetched by the bake itself (montana_common.py).
Only the row groups whose boxes reach Montana are read, so it takes a few
minutes and about 1 GB.
"""

import os
import sys
from concurrent.futures import ThreadPoolExecutor

import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.fs as pafs
import pyarrow.parquet as pq

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "osm_cache", "montana")
RELEASE = "overturemaps-us-west-2/release/2026-12-16.0/"
BOX = (-116.2, 44.25, -103.9, 49.1)

SETS = {
    "roads.parquet": ("theme=transportation/type=segment",
                      ["id", "names", "subtype", "class", "subclass", "road_surface", "road_flags", "width_rules",
                       "level_rules", "routes", "geometry", "bbox"]),
    "buildings.parquet": ("theme=buildings/type=building",
                          ["id", "subtype", "class", "height", "num_floors", "roof_shape", "roof_color", "facade_color",
                           "facade_material", "roof_material", "names", "sources", "geometry", "bbox"]),
    "water.parquet": ("theme=base/type=water",
                      ["id", "subtype", "class", "names", "is_intermittent", "is_salt", "level_rules", "geometry", "bbox"]),
    "land_cover.parquet": ("theme=base/type=land_cover", ["subtype", "cartography", "geometry", "bbox"]),
    "infrastructure.parquet": ("theme=base/type=infrastructure", ["subtype", "class", "names", "geometry", "bbox"]),
    "boundaries.parquet": ("theme=divisions/type=division_area",
                           ["id", "subtype", "class", "names", "country", "region", "geometry", "bbox"]),
}


def extract(fs, prefix, columns, box):
    x0, y0, x1, y1 = box
    files = [i.path for i in fs.get_file_info(pafs.FileSelector(RELEASE + prefix, recursive=True))
             if i.type == pafs.FileType.File]

    def overlaps(rg):
        stats = {rg.column(c).path_in_schema: rg.column(c).statistics for c in range(rg.num_columns)}
        try:
            return not (stats["bbox.xmin"].min > x1 or stats["bbox.xmax"].max < x0
                        or stats["bbox.ymin"].min > y1 or stats["bbox.ymax"].max < y0)
        except (KeyError, AttributeError):
            return True

    def one(path):
        f = pq.ParquetFile(path, filesystem=fs)
        groups = [i for i in range(f.metadata.num_row_groups) if overlaps(f.metadata.row_group(i))]
        if not groups:
            return None
        t = f.read_row_groups(groups, columns=columns)
        b = t.column("bbox")
        keep = pc.and_(pc.and_(pc.less_equal(pc.struct_field(b, "xmin"), x1), pc.greater_equal(pc.struct_field(b, "xmax"), x0)),
                       pc.and_(pc.less_equal(pc.struct_field(b, "ymin"), y1), pc.greater_equal(pc.struct_field(b, "ymax"), y0)))
        t = t.filter(keep)
        return t if t.num_rows else None

    with ThreadPoolExecutor(16) as pool:
        tables = [t for t in pool.map(one, files) if t is not None]
    return pa.concat_tables(tables, promote_options="default")


def main():
    os.makedirs(OUT, exist_ok=True)
    fs = pafs.S3FileSystem(anonymous=True, region="us-west-2")
    wanted = sys.argv[1:] or list(SETS)
    for name in wanted:
        prefix, columns = SETS[name]
        table = extract(fs, prefix, columns, BOX)
        pq.write_table(table, os.path.join(OUT, name))
        print("%s: %d rows" % (name, table.num_rows))


if __name__ == "__main__":
    main()
