extends RefCounted
## Written by tools/bake_map.py. Do not edit by hand: run the script again.
##
## Where the map's data sits in game coordinates. The origin is the corner of
## the build pad on Wild Horse Island, east is +X, north is -Z, and Y = 0 is
## the level of the pad.

const BASE_ELEVATION := 901.00   ## metres above sea level of Y = 0
const LAKE_Y := -20.40           ## the lake surface

const COARSE_FILE := "res://map_data/terrain_coarse.png"
const COARSE_ORIGIN := Vector2(-25664.0, -34912.0)   ## X and Z of the first sample
const COARSE_SPACING := 16.0
const COARSE_SIZE := Vector2i(3893, 4096)
const COARSE_SCALE := 20.0    ## height = value / scale - offset
const COARSE_OFFSET := 300.0

const DETAIL_FILE := "res://map_data/terrain_detail.png"
const DETAIL_ORIGIN := Vector2(-7636.0, -3872.0)
const DETAIL_SPACING := 4.0
const DETAIL_SIZE := Vector2i(3074, 2458)
const DETAIL_SCALE := 100.0
const DETAIL_OFFSET := 200.0

const TILE := 128.0    ## collision squares, metres
const CELL := 1024.0    ## tree drawing squares, metres
const WORLD_FILE := "res://map_data/world.json"
const TREES_FILE := "res://map_data/trees.bin"
const TREE_TILES_FILE := "res://map_data/tree_tiles.bin"
const MINIMAP_FILE := "res://map_data/minimap.png"

## --- The far terrain and the world's edge (written by tools/bake_far.py) ---
const FAR_FILE := "res://map_data/terrain_far.png"
const FAR_ORIGIN := Vector2(-62592.0, -68096.0)
const FAR_SPACING := 32.0
const FAR_SIZE := Vector2i(4096, 4096)
const FAR_SCALE := 20.0
const FAR_OFFSET := 300.0
const FAR_MINIMAP_FILE := "res://map_data/minimap_far.png"
const FAR_MINIMAP_AREA := Rect2(-62592.0, -68096.0, 131072.0, 131072.0)   ## the world X and Z the far mini map covers
## The wall round the world: x0, z0, x1, z1 in map metres.
const FAR_EDGE := Vector4(-61056.0, -66560.0, 66912.0, 61408.0)

## --- Montana (written by tools/bake_montana.py) ---
const STATE_FILE := "res://map_data/terrain_state.png"
const STATE_ORIGIN := Vector2(-138240.0, -129536.0)
const STATE_SPACING := 128.0
const STATE_SIZE := Vector2i(7040, 4064)
const STATE_SCALE := 10.0
const STATE_OFFSET := 400.0
const HELENA_FILE := "res://map_data/terrain_helena.png"
const HELENA_ORIGIN := Vector2(131008.0, 110016.0)
const HELENA_SPACING := 16.0
const HELENA_SIZE := Vector2i(4256, 3760)
const HELENA_SCALE := 20.0
const HELENA_OFFSET := 100.0
const CITY_FILE := "res://map_data/terrain_city.png"
const CITY_ORIGIN := Vector2(153600.0, 131600.0)
const CITY_SPACING := 4.0
const CITY_SIZE := Vector2i(6000, 3500)
const CITY_SCALE := 40.0
const CITY_OFFSET := 0.0
const MONTANA_WATER_FILE := "res://map_data/montana_water.json"
## The wall round the world since Build 97: round the whole state, x0, z0, x1, z1.
const EDGE := Vector4(-137664.0, -128972.0, 761039.0, 389696.0)
