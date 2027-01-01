# Ideal World

Ideal World is a single-player 3D physics sandbox built in Godot 4. Build machines from blocks on a grid, press Spawn, and drive, fly or float them through an open world. Real units, idealized physics, exact gears. A free personal project.

## Status

Early development. **Milestone 1: Build mode** is mostly in place, and **Milestone 2: Spawn** has its first basic version.

### New in Build 100

Highway cars turning real: each traffic model (hatch, sedan, SUV, pickup, box van) is now built once while the game loads, out of sight, and taken apart again at once, so the first car of each model no longer pays for the setup the game keeps for every later one (its weld groups, part meshes and shapes, and its looks in every paint). About 45 ms more at load on the cloud computer.

- **What it changed.** Time for a highway car to turn real in `viper_traffic` (the swap, `traffic.gd _make_real`), four 20 s runs each on the cloud computer, Build 99 against Build 100: the first car of each model 8.3 ms on average (worst 12.7), now 7.1 (worst 11.4); every later car the same as before, about 6.6 to 6.8 ms. Smaller than I first guessed (an earlier measurement with timing code in it put the first car at 18 ms).
- **What it didn't.** A swap still builds a whole car in GDScript on the main thread, about 6 to 7 ms here (roughly half that on a Ryzen 3700X). That can't go on other cores: building a car makes nodes and physics bodies and fills caches the whole game shares. Cutting it further means building each car over several frames, a bigger change to `spawner.gd`.
- **Cars drive the same.** With a fixed seed (`IW_SEED=1` and `2`, `--fixed-fps 60`, 24 s of `viper_traffic`), every highway car's place, lane and speed and every real car's position, turn and velocity at the end are identical to Build 99, to the bit. The warming car is freed within the same call, so no physics step sees it, and it draws no random numbers. `Traffic.warm_models = false` turns it off.
- **Tests:** the same 68 runs as Build 99 give the same results. highway_test and montana_test change from run to run on both builds (Build 99 too: the Wild Horse junction, cars in the same place, the character at West Yellowstone 2.95 m up); a second pair of runs on each build showed the same spread.

### New in Build 99

More of your CPU's cores at work: the plants and the trees round you are now worked out on worker threads, not on the game's main thread, so flying and driving no longer stall the frame each time a new square of ground comes into view. Looks and physics only change in when a square appears (a frame or two later, still well beyond where you see it built): every plant, shrub collider and tree is the same, to the bit.

- **What was on one core.** On the cloud computer the main thread was busy 86% of the time and the worker threads about 10% each. With `BENCH_SPIKES` (below), every slow frame in the moving scenes was the same thing: building a 32 m square of plants (`plants.gd`, 5 to 20 ms) or a 2 km square of trees (`forest.gd`, 15 to 50 ms) in the middle of the frame.
- **How.** Each square is worked out by `_plan_square` (plants) or `_plan_cell` (trees) on `WorkerThreadPool`, which reads only the map and the catalog and makes no node: it fills the MultiMesh buffers (and, for plants, the solid shrubs' places). The main thread then only makes the nodes and hands each buffer over in one call (`_place_square`, `_place_cell`). Up to 4 plant squares and 3 tree squares are worked out at once, nearest first; the nearest finished one is placed each frame, as before. They run as low-priority tasks, so Jolt's own threads come first. `Plants.threaded` and `Forest.threaded` (both on) switch back to the old way; with the native cross-check on, plants are built the old way (the check counts from one thread).
- **The same plants and trees.** The old `_build` (main's code, with its MultiMesh writes recorded) against the new worker-thread plan: 2,700 plant squares at Long, Short and Medium, 265,505 plants and 10,663 shrub colliders, and 2,510 tree squares (1,302 of them far land), 1,280,982 trees, with 0 differences. The buffer layout was checked on Vulkan and OpenGL.
- **Not threaded, and why.** The machines: the kernel's Build 86 found the per-machine sums are 0.02 to 0.03 ms a tick; what's left is reading GDScript data and the physics server, which must stay on the main thread. Jolt: it already uses the worker threads (one worker instead of all changed pad_battle by about 0.3 ms a tick). Highway car swaps (`traffic.gd`, 8 to 12 ms when a far car becomes a real one): spawning a car makes nodes, which only the main thread can, and traffic.gd waits for your OK. Towns: `towns.gd` changed in Build 97 (the Montana map), so it is left for now.
- **Drawing on its own thread** (Godot's "Separate" thread model) would likely help most on your PC, but it can't be measured without a graphics card and Godot still warns of bugs with it, so it isn't in this build.

Headless on the cloud computer (4 cores), `BENCH_SPIKES=16.7 tools/benchmark.gd -- <scene> 12 high`, three runs each, Build 96 (main at the time) against this build: mean / p99 / worst frame in ms, and frames over 16.7 ms (a missed frame at 60 fps):

| Scene | Build 96 | Build 99 |
|---|---|---|
| f35_lake | 7.12 / 17.0 / 39.1, 17 · 7.12 / 18.8 / 30.1, 19 · 7.13 / 17.3 / 42.5, 19 | 6.90 / 11.0 / 14.0, 0 · 6.90 / 10.7 / 13.8, 0 · 6.90 / 10.7 / 13.8, 0 |
| jet_forest | 6.96 / 11.2 / 71.5, 2 · 6.96 / 11.0 / 67.3, 3 · 6.94 / 10.8 / 67.0, 2 | 6.92 / 11.4 / 17.2, 1 · 6.90 / 10.8 / 17.3, 1 · 6.92 / 10.9 / 19.4, 1 |
| viper_traffic | 7.06 / 17.9 / 23.9, 22 · 7.12 / 19.7 / 33.9, 26 · 7.13 / 19.8 / 28.7, 26 | 6.93 / 12.7 / 19.7, 2 · 6.92 / 11.0 / 23.0, 2 · 6.97 / 12.9 / 20.3, 6 |
| pad_battle | 7.61 / 18.1 / 38.2, 21 · 14.70 / 65.5 / 163.0, 212 · 11.03 / 45.4 / 153.6, 128 | 7.38 / 18.1 / 29.3, 24 · 9.05 / 27.5 / 108.2, 54 · 6.92 / 12.5 / 17.7, 1 |

The means sit at the 6.9 ms floor this computer measures, as before, so the gain is in the stalls: no frame over 16.7 ms left flying over the lake, and the worst frame over the forest from about 70 ms to under 20. pad_battle stands still on the pad, so nothing here changes it; its runs swing both ways when it falls behind at 120 ticks a second (Build 90), on either build. viper_traffic's few slow frames left are the highway car swaps.

**Tests:** all 80 runs (every `tools/*_test.gd` plus the usual argument runs) give the same results as main. The ones that fail fail on main too: highway_test (jolts and time in the air), and the plane tests run without their save argument. `native_match_test`: every save it reached passed with 0 differences on both before the 900 s limit. `plants_test` now waits for the worker threads in the one check that calls `_process` 400 times inside a single frame.

**`BENCH_SPIKES=<ms>`** (tools/benchmark.gd): every frame over that many ms prints a `SPIKE` line with the six subsystems (and, with `deep`, scripts) that took the most of it. That's how the stalls above were found.

On your PC the 3700X has 16 threads, so Godot's pool gives the low-priority plant and tree work about 4 of them; the Iris laptop gets about 1 to 2, still off the main thread.

### New in Build 98

**The F-35 Mini, with six stealth drones in its bay** (`saves/F-35 Mini.json`, `saves/Stealth Drone.json`), and the block they come out of, the **Drone bay** (Combat).

- **Its size.** A real F-35A is 15.7 m long and a real F-22 18.9 m, so the mini is 0.83 of the Shrike's 19.6 m: 16.3 m long and 11.1 m across, about 8 t (the big F-35 is 54.9 m and 308 t). The airframe is `make_f35.py`'s at that scale, with flat leaning fins, a life-size seat and so a taller canopy, and the Shrike's control laws, as a jet this light pulls more g than its parts stand. It has everything the F-35 has: VTOL, hyper mode, decoupled flight, swinging wings, four missiles that come back in 0.8 s, two guns, radar, stealth, flares, chaff and the jammer. The drones are where the bombs were.
- **Measured** (`tools/f35_mini_test.gd`): 1,200 m/s level on the afterburner, 217 m/s without; 150 to 600 m/s in 7.8 s; turns 81 degrees in 4 s from 250 m/s (130 in hyper mode); holds 100 m/s level within 5 m; swings its nose 130 degrees off its path decoupled. No parts lost in the flight tests, but for `stop` (full afterburner from a stop with the stick never touched): it sits a degree nose down, so it doesn't lift off by itself, and it ran off the end of the runway into the ground. Pull back and it is flying.
- **The drones** hang in the bay in a stack with their wings folded over their backs. Let go, they drop out one after another, 0.28 s apart, unfold, light up and form a V beside you. Each has four little missiles (14 m blast) that come back 6 s after they are fired.

| D-pad, a tap | Key | Orders |
| --- | --- | --- |
| Up | 1 | All out; again, all home |
| Right | 2 | Attack: each hunts its own target within 10 km of you |
| Left | 3 | Form up beside you |
| Down | 4 | Strike: everything at the target you look at, and those beside it (also X / Square and T) |

- **The D-pad still flies the jet when held:** right and left are the rudder, down the air brake, reverse thrust and the way down in a hover (each from a quarter of a second), up the gear (half a second).
- **Whatever their orders, they shoot down missiles that come for you**, two at each. In formation they also take on jets that are after you within 3 km. They start nothing by themselves there, so flying past a patrol in formation earns no stars. What they destroy on an order counts as yours. With the wanted system on, Attack goes for every enemy jet, but on the ground only for units that are after you; Strike hits whatever you aim at.
- **Home again** they are mended and loaded in 5 s. A lost one is built again in the bay in 40 s. With the jet parked they slide out to the sides and circle it; if the jet is destroyed they fight on.
- **On the screen:** a small panel at the bottom right (each drone, its missiles, their orders), a blue mark over each drone away from you, orange brackets round what they are after, blue arrowheads on the mini map.
- **The Drone bay works in any build.** It holds up to 12 copies of any saved build, by name. Put it at the top of a space with its own -Y side down, link its inputs to buttons and its **Doors open** output to the doors. Its settings are the build, how many, missiles on each, the reload and rebuild times, where the wings fold, and a tap time for a button that does two jobs.
- **How they work, and the limit of it.** A drone is not simulated part by part: it is one body flown by a flight model, like the enemy jets (`scripts/drones.gd`), and the saved build is only its look. That keeps six of them cheap: 0.05 ms a physics step in the bay, and 0.35 to 0.8 ms in a fight (headless; a step has 8.3 ms). `f35_lake` with the Mini in place of the F-35 runs at the same median, 6.9 ms a frame. So a build with its own engines and guns flies as a drone like any other.

Tested (`tools/f35_mini_test.gd`, physics at 120, and form, strike and guard at 240 too):

| Run | What happened |
| --- | --- |
| form | Six out in 2 s. They keep their places (the outermost stays 26 to 27 m off) straight, in a hard turn and on full afterburner to 427 m/s. The D-pad held worked the rudder and the gear and gave no orders. All six home 7 s after the tap, and out again later |
| hunt | Three enemy jets and a ground site, then whatever the wanted system sent: the three jets down 12 s after the tap, 27 kills in 60 s with 46 missiles; no drone lost, nothing on the jet hit |
| strike | A site 4.5 km ahead: 24 missiles away 7 s after the tap, all 5 vehicles out at 12 s |
| guard | A radar missile from 5 km ahead, a heat seeker from 1.5 km behind and another radar missile: all three shot down with six missiles |
| parked | Six out from under the parked jet, round it, and home again |
| rebuild, gone | One shot down was back in the bay in 40 s; with the jet destroyed the drones fought on, and Build cleared them all away |

The usual tests pass too (`smoke_test`, `flight_hud_test`, `load_all`, and `native_match_test` on the two F-35s).

Not tested: a real controller (the tests press its buttons in code), and the drawing on a graphics card.

Two bugs found on the way and fixed: an error every frame while a shot-down enemy jet fell (`enemy_jets.gd`, a spin axis that wasn't quite one long), and an error when a nozzle with a plume was blown off (`spawner.gd`, since Build 96).

### New in Build 97

**All of Montana.** The wall now runs round the whole state, 899 km east to west and 519 km north to south, and everything inside it is real ground: every mountain range, valley, lake and river, the roads and streets, and about 960,000 buildings on their real outlines. Helena is built in the most detail: its ground is one height every 4 metres, its streets carry their real names, and the traffic, traffic lights and stop signs of the lake towns work there too. The Flathead Lake world is exactly as it was, now the north-west corner of the state.

**Getting there.** Helena is about 230 km south-east of Wild Horse Island: a few minutes in a fast jet. Helena's airport (its real 2.7 km main runway) and the other big airports of the state are in the **To runway** list, after the lake's own runways. The full map (M) zooms out to the whole state.

#### How it was built, in four phases

**1. The statewide ground** (`tools/bake_montana.py`). Three new layers of height, like the lake map's: all of Montana and a little round it at one height every 128 m (`terrain_state.png`, 7,040 x 4,064), the Helena Valley and the mountains round it, 68 x 60 km, at one every 16 m (`terrain_helena.png`), and Helena and East Helena, 24 x 14 km, at one every 4 m (`terrain_city.png`). The game reads the finest layer that covers a spot: the lake maps and the far terrain round Flathead Lake first, as before, then the city, the Helena area, the state. Each layer is eased into the one outside it over its last stretch, so no step shows.
- **Water:** every lake and reservoir of 0.6 km² and more (0.02 km² round Helena) at its real level, flat water over a bed that deepens away from the shore: Fort Peck, Canyon Ferry, Hauser, Lake Helena, Holter, Koocanusa, Hebgen and 460 more. The named rivers are ribbons on the valley floors, built a stretch at a time near you.
- **Woods** from the land cover (forest areas), thinned by a broad noise so they read as Montana's open pine and fir, thinning out over steep rock and gone above 3,050 m.
- **Airports:** the state's 17 runways of 1,800 m and more are levelled, with runway lights, numbers and the ILS, each named for its town (Helena, Great Falls, Billings, Belgrade for Bozeman, Butte, Glasgow, West Yellowstone and more). Their real terminals and hangars are among the buildings.
- **Placement:** the map is flat. Over the state it is the lake's own flat map (north-south distances true everywhere, east-west ones 2.4 % short at Helena and up to 6 % short at the Wyoming line), so the lake world didn't move. Round Helena it bends: within 20 km of the city it is true to scale in every direction (downtown to East Helena is 9,406 m in the game and for real), easing back over the next 27 km of open country.
- **Renderer:** the ground's grids round the camera reach out to about 196 km now (12 grids, was 10), so distant ranges show from the air.

**2. The roads** (`tools/bake_montana_places.py`). 179,000 km of road: every interstate (I-15, I-90, I-94), US and state highway, county road and town street, by class as in the lake towns, each at its mapped width class (divided highways as their two carriageways). Round Helena also every driveway, parking lane and ranch track. Bridges run straight from bank to bank; tunnels are left out. Roads are points on the ground wherever they cross a line of the height grid, so they never cut into a bend in the ground. Round Flathead Lake, where the world has its own roads, only the bigger highways beyond the lake map join it. The game reads them (and the buildings) a 16 km region at a time as you come within 6 km (`map_data/montana/`, one file per region). **Street names:** the name of the street you're on shows above the health bar.

**3. Helena and the buildings.** Every mapped building outline in the state stands at its mapped height (else from its floors, kind or size) on the ground under it, solid, with windows, and pitched roofs on the smaller four-cornered ones. The historic downtowns (Helena's Last Chance Gulch, Butte's Uptown, Great Falls, Missoula, Bozeman, Billings and eight more) are brick, barns red, farm sheds and warehouses metal. They can be shot down like the lake towns' (Destruction). Close in (3.2 km) they are built square by square, a dense square a part a frame; further off, out to 24 km, every building is a plain block of its size and colour (`scripts/montana_blocks.gd`), so towns show from the air. The mini map and full map have the whole state and a street map of Helena and East Helena.

**4. Checks** (`tools/montana_test.gd`, all pass):

| Check | Result |
| --- | --- |
| Seams, largest step beyond the slope | far terrain to state 0.47 m, Helena area to state 0.03 m, city to Helena area 0.13 m |
| Downtown Helena (Last Chance Gulch at 6th Ave) | 1,263 m, real 1,245 m |
| Helena airport runway / East Helena | 1,170 m, real 1,180 m / 1,186 m, real 1,187 m |
| Mount Helena | 1,665 m, real 1,666 m |
| Great Falls, Billings, Missoula, Bozeman, Butte | within 14 m of their real heights (Butte exact) |
| Granite Peak | 3,754 m, real 3,904 m (128 m squares round a sharp summit off) |
| Canyon Ferry, Hauser, Fort Peck lakes | 1,152, 1,111 and 679 m, real 1,158, 1,113 and 678 m |
| Downtown Helena to East Helena / across the valley | 9,406 m and 15,567 m, the same as for real |
| Helena to Great Falls / Missoula to Billings | 0.3 % and 2.6 % short (the flat map, above) |
| C++ heights against GDScript | 0 differences in 40,000 points |
| The wall | 4 sides, 898.7 x 518.7 km, round the whole state |
| Downtown Helena | 787 street runs within 800 m, 96 street names |
| Dropped in downtown Helena, East Helena, Montana City, Billings, Glasgow, Libby, West Yellowstone | lands on the ground every time; 750 to 7,600 buildings built within 2 km; the nearest street's name read |

The Flathead tests still pass: `far_map_test` (the old seams and heights, drops 50 km out) and `town_traffic_test streets polson`.

#### Data and its limits

- **Google Maps can't be used.** Its terms don't allow copying its imagery, roads or building data into a game, so none of it is here. Everything comes from open data instead:
  - Elevation: USGS 3DEP (1/3 arc-second, about 10 m), through the AWS Terrain Tiles, public domain.
  - Roads, buildings, water, runways and town limits: Overture Maps (release 2026-12-16), built from OpenStreetMap and Microsoft's building footprints (ODbL), with a few from Esri Community Maps (CC BY 4.0).
  - Land cover (the woods): ESA WorldCover 2021 through Overture Maps, CC BY 4.0.
- **Licences.** The ODbL asks for credit and that anyone who shares a changed copy of the data shares it under the ODbL too. That applies to the map data files, not the game's code or art. The lake towns were already OpenStreetMap data under the ODbL, so this adds no new kind of licence. It is credited in CREDITS.md. If the map ever has to be free of it (CC0 only), the roads can come from the US Census's TIGER/Line or the USGS National Transportation Dataset (public domain, with names, but less tidy in towns) and the water from the USGS National Hydrography Dataset; there is no public-domain set of building outlines for the whole state.
- **How old it is.** OpenStreetMap is as current as its mappers (Helena is well mapped); the Microsoft outlines were traced by computer from aerial pictures several years old, so the newest houses of a subdivision can be missing. The elevation is from USGS surveys that can also be years old, so a road cut or gravel pit dug since isn't in it. The land cover is from 2021.
- **What the game leaves out or simplifies.** Outside the Helena area the ground is one height every 128 m, so a sharp summit comes out lower (Granite Peak by about 150 m) and a road through a narrow canyon rides a smoothed valley. Interchanges are drawn as their ramps on the ground, without stacked overpasses, and cars can't drive on the river bridges' decks (they're drawn, not solid). Driveways, parking lanes and ranch tracks are only round Helena (over the whole state they'd be 190,000 km more). Buildings with no height in the data get one from their kind or size. East-west distances over the state are short, as above. Enemy jets, blimps and the military base stay round Flathead Lake, and the highway traffic stays on the lake loop; town traffic drives any town you're in.
- **Rebuilding it.** `tools/fetch_montana.py` downloads the Overture data (about 1 GB, not committed), then `tools/bake_montana.py` and `tools/bake_montana_places.py` bake it; the elevation tiles are fetched into `tools/terrain_cache/`. The baked map in `map_data/` is committed (about 200 MB more).

#### Performance

Headless on the cloud computer (`tools/benchmark.gd`, 12 to 20 s, High), ms a frame. About 6.9 ms is the fastest this computer ever shows a frame.

| Scene | Build 96 | Build 97 |
| --- | --- | --- |
| town_traffic (Polson), mean / 99th percentile | 6.90 / 8.7 | 6.90 / 8.7 |
| f35_lake, mean / 99th percentile | 6.92 / 10.1 | 6.92 / 10.1 |
| helena_town (downtown Helena, town traffic on), mean / 99th / worst | | 6.90 / 8.5 / 14 |
| helena_flight (F-35 250 m over Helena at 150 m/s), mean / 99th / worst | | 7.29 / 19.0 / 49 |
| state_flight (F-35 600 m up at 250 m/s, Great Falls toward Lewistown), mean / 99th / worst | | 7.01 / 13.7 / 21 |

Low gives the same frame times headless (the CPU side doesn't change with the preset). Building a dense Helena square took up to 220 ms in one go; it is now built 80 buildings a frame (about 28 ms at most here), which took helena_flight's worst frame from 161 ms to 49 ms. Memory: the game uses about 280 MB more at the start (758 MB against 480), and the new height and map pictures take about 320 MB of the graphics card. **Not measured on your PC or the HP laptop:** the cloud computer has no graphics card. To check: `godot --path . -s tools/benchmark.gd -- helena_flight 30 low` (and `helena_town`, `state_flight`).

### New in Build 96

Afterburners you can see: a 3D flame out of the nozzle and a glowing trail behind it, coloured by how hard the afterburner runs. Orange as it lights, red at half, purple flat out. Below the afterburner the engine shows a short, faint heat glow that grows with the throttle. Looks only: the physics, the thrust and the match test are untouched.

- **What it follows.** The game's jets hold their afterburner thrusters well under their rating (`make_f35.py` keeps the F-35 under 6.5 g along its path), so on the runway a third of the left trigger and the whole of it push the same 19 MN, and the thrust can't show the trigger. So while the afterburner stage pushes, the colour follows the afterburner's own controls: the left trigger and Shift, where every jet in `tools/make_*.py` puts it, found by following the afterburner thruster's links back to its inputs (a build that uses other controls: the inputs only its afterburner reads). With none held (a build the game flies, hyper mode on LB) it follows the afterburner thrust, full at 40% of its rating.
- **Which engines.** `spawner.gd` groups thrusters into nozzles: thrusters on one body pushing along one line, one behind the other, are one engine, the one with the least thrust the dry engine and the rest its afterburner (the F-35, Shrike, J-27s, F-14s, SR-71, SR-72, B-1Bs and Dart all have one). A lone thruster with an "On" link (the B-2s, the Kestrel's and Rampart's jets, the F-35's lift fan) shows the afterburner colours past 80% throttle, as the sound and the enemy jets do. A thruster with only a throttle (roll posts, steering jets) is a control jet: the heat glow only. The flame starts where the build's own parts on that line end (the F-35's is 7.2 m behind its thruster, at the nozzle's lip). The enemy jets get the same flames, their afterburner past 0.8 throttle.
- **By preset.** Low: the flame and a short trail (two plain meshes). Medium: a white-hot core with shock diamonds, trail 0.2 s of the nozzle's path. High: trail 0.35 s (about 100 m behind a jet at 300 m/s). Ultra: trail 0.5 s and a light that throws the flame's colour on the tail and the ground. The trail is a ribbon through where the nozzle was, so it stays one smooth streak at any speed and frame rate.
- **The old cones** stay on the thrusters, undrawn: they are still what the thrusters switch on and off.

Cost, headless on the cloud computer (`BENCH_BURN=1 tools/benchmark.gd -- f35_lake 12 <preset>`: the F-35 at full throttle and full afterburner, held at 300 m/s on the rail), Build 95 against Build 96, two runs each, mean / median ms a frame, and what the profiler puts on the plumes:

| | Build 95 | Build 96 | plumes |
|---|---|---|---|
| Low | 6.90 / 6.81, 6.90 / 6.80 | 6.91 / 6.81, 7.29 / 6.99 | 0.12, 0.15 ms |
| Ultra | 7.93 / 6.92, 8.65 / 7.01 | 8.16 / 6.93, 7.84 / 6.98 | 0.04, 0.14 ms |

6.9 ms is as fast as a frame measures here, so all four sit at the floor. Headless draws nothing, and the cloud computer has no graphics card, so the drawing cost is still to be measured on a PC: on the GPU the flame is two or three additive meshes per nozzle and the trail one more (about 40 triangles), with no particles and, on Ultra only, one light per afterburner.

`tools/plume_test.gd` checks the grouping, the colours, what each preset draws, and flies the F-35's real controls on the pad (full throttle: the dry glow; half the left trigger: half afterburner, red; the whole trigger: purple; throttle off: out). `tools/shots/plumes.gd` takes the pictures (`PLUME_FLY=1` flies the jet 300 m up, so the trail shows).

### New in Build 95

The XQ-92's stealth set as the README says, and thin missiles always feel the air (bugs 5 and 6 of the Dec 29 bug report).

- **XQ-92 stealth (bug 5).** A stealth system's share is how far enemy radars see you, as a share of their range: lower is stealthier (the F-35 has 0.35, the B-2 Mark 2 0.2). The XQ-92's was 0.85, as if it were the size of the cut, so radars saw it at 85% of their range instead of 15%. Now 0.15 (`tools/make_xq92.py`, part 222 of the save), which makes it the stealthiest aircraft in the game.
- **Drag on thin bodies (bug 6).** A body's drag area along each of its axes counts the 25 cm cells its pieces cover, by the cells' middles. A piece narrower than a cell could fall between two middles and count for nothing, so a missile 0.2 m wide had no drag from the front or the side, depending on where it lined up (an early Shrike missile reached about 1,840 m/s). A body under 0.5 m across along an outline is now counted in 5 cm cells (`spawner.gd` `_drag_areas`, `machine_kernel.cpp` `drag_areas`, to the last bit the same). The main body of every save in `saves/` is unchanged; only small bodies change: missiles, rockets, wheels, gear doors, propellers.

The 206 kg missile the XQ-92 and the Super Mustang carry, just fired (m², side, top, front):

| | Build 94 | Build 95 |
|---|---|---|
| XQ-92 | 0.00, 0.62, 0.00 | 0.47, 0.47, 0.04 |
| Super Mustang | 0.56, 0.56, 0.06 | 0.48, 0.48, 0.04 |

It is 2.375 m long and 0.2 m across: 0.475 m² from the side and 0.04 m² from the front. The XQ-92 and Super Mustang missile tests still down their MiG-29 with nothing broken, and `tools/native_match_test.gd` passes every save. Libraries rebuilt for Linux and Windows.
### New in Build 94

Gear drawn where it really goes with the wheels up: nose struts fold away on 13 planes, and the F-14s' main wheels go all the way into their wells (bugs 3 and 4 of the Dec 29 bug report). Weight and drag work as before, except the F-14s', whose main wheels no longer hang in the air.

- **Nose struts (bug 3).** The converter (`scripts/block_converter.gd`) measured how far each jointed gear leg turns going up with the gear doors shut, as built. A nose leg met its own doors after 0 to 5°, and that went into each leg part's Leg fold, so the nose wheel folded away but its strut stayed down. In flight the doors open first and the jointed leg goes the full 90° (the jointed F-35's nose wheel goes 4.33 m up and 4.35 m back about its hinge). The weight and drag of the jammed leg are kept on purpose (they kept the converted F-35 within 1% of the jointed one), so only the drawn angle changes: `drawn_fold()` turns a leg whose wheel block has a Retract angle up that far, about the measured hinge (or, where the leg never turned, about the side-to-side axis through the upper nose wheel block). `tools/straighten_nose_legs.py` did the same to the 13 converted saves, changing only their Leg fold settings: Dart 0.0°, F-35 0.8°, B-2 and B-2 Mark 2 3.9°, B-1B and B-1B Mark 2 4.1°, F-14, Mark 2 and Mark 3 4.5°, SR-71 and SR-72 4.7°, J-27 and J-27 Mark 2 5.1°, all now 90°.
- **F-14 main wheels (bug 4).** They rose 0.55 m of their 2.05 m and hung below the belly, jointed (before Build 85) and converted alike. Each wheel sits beside its strut, and the gear piston's barrel was 1.8 wide around the strut: the tyre met the barrel's underside 0.45 m up. The barrel (`tools/make_f14.py`, `gear_leg`) now runs from its mount on the well wall to the strut's outer face, clear of the wheel. Converted again, the jointed leg goes the full 2.05 m, so the wheel blocks keep Retracts up by 8.2 and their full speed, the legs are drawn sliding 2.05 m, and the gear's folded weight and drag are measured where it now goes. Everything else in the three F-14 saves is as it was. With the gear up the tyres sit about 0.18 m above the belly skin's top, overlapping no part, and the doors close under them.
- **The F-35's main wheels** stop 3.73 m up of 3.85 m. That is the jointed F-35's own limit in flight too (3.72 to 3.73 m), so they are left as they are.
- `tools/build_shot.gd` takes `folded`: every leg drawn folded all the way, wheel blocks left out.
### New in Build 93

Jets stay put on the moving carrier's deck, and the carrier tests run again (bugs 2 and 7 of the Dec 29 bug report).

- **The carrier tests (bug 7).** `tools/carrier_test.gd` found how high the F-35's hook and launch bar sit by looking for wheel parts; the converted F-35 (Build 85) has only wheel blocks, so the height came out as minus infinity, the jet was put there and the game crashed in terrain.gd (signal 11) right after the setup checks, in every mode. It now measures from the wheel blocks too (`spawner.wheel_bottoms()`): the hook sits 3.91 m above the wheels' bottoms. All seven modes (circle, launch, trap1 to trap4, bolter) run to the end.
- **Sliding on the deck (bug 2).** A wheel block asked only a rigid body how fast the ground under it moves. The carrier is a static body that gives its speed as constant velocities (`carrier_ops.gd`), so the wheels read its deck as still ground and the jet slid along it once a pilot was in (parked, it is held still). Both copies (`spawner.gd` `_run_wheels`, `wheel_kernel.cpp`) now take a static body's constant velocities as the ground's; the C++ looks each one up once a pass. On ground that doesn't move nothing changes.

`carrier_test.gd circle`, the F-35 with its pilot in it for 15 s on the carrier steaming round its circle:

| | Build 92 (with the test fix) | Build 93 |
|---|---:|---:|
| 120 steps a second | 23.8 m along the deck: FAIL | 1.3 m |
| 240 steps a second | 10.2 m: FAIL | 2.4 m |
| 120, the GDScript only | | 2.2 m |

With `IW_CROSS_CHECK=1` the C++ and the GDScript wheels agree on the moving deck, and `tools/native_match_test.gd` passes every save. Libraries rebuilt for Linux and Windows.
### New in Build 92

Decoupled flight and the wing modes work again on the F-35 at 120 steps a second (bug 1 of the Dec 29 bug report).

Tapping L3 (or N) did nothing at the default physics rate since Build 90. The F-35 counted taps with a PID controller set to Ki 240 fed by a pulse one step long: that adds 1 a tap at 240 steps a second but 2 at 120, so the count was always even and decoupled flight never came on. Holding L3 used the same trick, so the wings stepped Auto, Back, Forward instead of Auto, Forward, Back.

- **The fix (`tools/make_f35.py`, `count()`).** Each counter now counts switch-ons, not how long the signal stays on: a first PID with only Kd -1 turns the signal's rise into a one-step spike of 1/step, and a second with Ki 1 adds that up, so each tap adds exactly 1 at any rate. Both counters (taps and wing steps) use it. The F-35 save gets the two new PIDs; everything else in it, the measured gear and drag numbers included, is as it was.
- **New test mode** `tools/f35_test.gd <save> taps`: on the pad, three L3 taps then three one-second holds, printing both counts after each.

| `saves/F-35 Lightning II.json` | Build 91, 120 | Build 91, 240 | Build 92, 120 | Build 92, 240 |
|---|---|---|---|---|
| Count after 1, 2, 3 taps | 2, 4, 6 | 1, 2, 3 | 1, 2, 3 | 1, 2, 3 |
| Decoupled after 1, 2, 3 taps | off, off, off | on, off, on | on, off, on | on, off, on |
| Wings after 1, 2, 3 holds | Back, Forward, Auto | Forward, Back, Auto | Forward, Back, Auto | Forward, Back, Auto |
| `flip`: most angle off the path at 600 m/s | 6° | 66° | 63° | 58° |

### New in Build 91

pad_battle's steps made cheaper, so it stops falling behind at 120 steps a second. Everything gives exactly the same results as Build 90, to the last bit (every build in saves/ gives the same fingerprints as on Build 90, second by second, 51 of 51).

At 120 a step covers 8.3 ms of game time. In a busy pad_battle a step cost about 8.5 ms on Build 90, so the game fell behind and ran the most steps a frame allowed (8). Most of what came off was paid by the highway cars built of parts near the pad (ten of them, each its own machine), every step:

- **Wheel blocks (`WheelKernel::run`).** Each wheel read its links (steering, speed, brake) through their dictionaries every step, about 25 µs a car. Each link is now worked out once (`Links::resolve`, `read_source` in links.h: the part it comes from, its output and what kind of part it is) and read with the same checks in the same order; an input with nothing linked reads 0 without a look. The ground ray's query is kept between steps and set with its own setters, instead of made and set by name each step (build_profile.json adds PhysicsDirectSpaceState3D and PhysicsRayQueryParameters3D). 0.76 → 0.62 ms a step for the ten cars.
- **Passes with nothing to do.** The landing-gear weight pass (`_move_gear_mass`) fetched every wheel's state even when no wheel retracts (no traffic car's does): 0.13 → 0.05 ms. The joint passes are skipped for a machine with no turning or sliding joints, and the input pass for one with no input blocks, mouse buttons or gamepad inputs, as Build 86 did for the others: each cost a call into C++ that did nothing.
- **Blasts (combat.gd `_set_off_blasts`, spawner.gd `blast_places`).** Finding the parts a blast reaches worked out where every live part is, reading its body's transform from the engine once per part; it now reads each body's once. 0.35 → 0.26 ms a step averaged over the battle (each blast tick about a quarter cheaper).

Headless on the cloud computer, Build 90 → this build:

| pad_battle, real time, seed (`IW_SEED`) | Steps a frame | Mean ms a frame |
|---|---:|---:|
| 1 | 6.38 → 1.46 | 69.1 → 12.5 |
| 2 | 6.24 → 2.85 | 58.6 → 25.1 |
| 3 | 7.97 → 2.25 | 88.9 → 19.2 |
| 4 | 2.71 → 0.93 | 22.5 → 7.7 |
| 5 | 1.81 → 1.18 | 15.3 → 9.9 |

On Build 90, seeds 1 to 3 spent most of the run at the 8-step limit; now none does. One step a frame (`--fixed-fps 120`, seed 3), a step's scripts and Jolt go from about 9.0 to 7.8 ms: machines 3.68 → 3.03, other scripts (mostly combat.gd) 1.98 → 1.75, traffic and enemies 0.72 → 0.65, Jolt and the engine 2.62 → 2.38 (that last one is noise: nothing in it changed). f35_lake (7.9 → 8.1 ms a frame) and viper_traffic (7.6 → 7.9) were already inside their steps and are the same within the noise between runs.

Tried and not kept: fewer Jolt solver passes (20 and 5 again: the XQ-92 loses its landing gear), and running Jolt on its own thread (the game's ground rays and contact reads can't run while it steps).

Tests: 180 of 186 pass. highway and rampart_run fail on main too (since Build 85), sound runs out of time as on main, and one Polson town car crashed on its own (as in Build 90's run). traffic_crash and traffic_uturn failed in this run and passed in Build 90's; seeded (`IW_SEED=7`, one worker thread) both print exactly the same in the two builds (uturn fails in both), and Build 90 fails traffic_crash 1 run in 4 unseeded too.

### New in Build 90

**Physics at 120 steps a second by default (Settings → World: "Physics at 240 steps a second, as before Build 90" brings 240 back, to compare).** Build 89 added 120 as a switch, off, because some builds behaved worse at 120. This build fixes those, so 120 is on for everyone.

What was wrong at 120, and the fix (project.godot, Jolt's settings):

- **Jolt's push-apart share** (`baumgarte_stabilization_factor`) 0.2 → 0.1: the share of any overlap Jolt pushes apart each step. Each step is twice as long, so 0.1 a step is the same push per second as 0.2 at 240. At 0.2 the Rampart's rolling wheels read 23 g instead of about 10 and crash damage took them off on a plain drive.
- **Solver passes** (`velocity_steps` 20 → 40, `position_steps` 5 → 10): the same passes per second as at 240. With half as many, the planes' landing-gear wheels shook loose as they settled after spawning (XQ-92) or on the takeoff run (Mustang).
- **How far ahead Jolt looks for contacts** (`speculative_contact_distance` 2 cm → 0.5 cm): a step at 120 is long enough for the 2 cm reach to catch the Wolf's feet early, and they chattered against the ground (a foot's speed flipped about 2 m/s each step) until crash damage broke them.

Jolt reads these only when the game starts, so they stay with the 240 switch on as well: 240 is no longer exactly Build 89's 240. Nothing else in the game changed; what follows the rate (crash and injury windows, hard-flying damage, the drag limit, the aim and seat rates) already did in Build 89.

Headless on the cloud computer (`tools/benchmark.gd -- <scene> 12 high deep`), main (Build 89, 240) against this build (120), two runs each:

| Scene | Steps a frame | Mean ms a frame | p99 ms |
|---|---:|---:|---:|
| f35_lake | 4.24, 4.58 → 0.96, 1.05 | 18.0, 20.1 → 8.0, 8.8 | 47, 58 → 26, 32 |
| viper_traffic | 2.99, 3.19 → 0.94, 1.01 | 12.9, 14.1 → 7.9, 8.5 | 49, 49 → 29, 32 |
| pad_battle | 8.00, 8.00 → 1.59, 7.76 | 48.7, 67.7 → 13.2, 83.9 | 108, 112 → 38, 158 |

pad_battle is on the edge at 120: a step there costs about 6 to 8 ms (machines 2.7 to 4.7, Jolt and the engine 1.8 to 2.5, depending on how the battle goes), against the 8.3 ms a step covers at 120. Of five runs, two stayed inside it (10.5 and 13.2 ms a frame) and three fell behind to the most steps a frame (82 to 95 ms). With Build 89's Jolt settings at 120 it fell behind in two of three runs too, so the extra solver passes aren't what tips it; measured one step a frame (`--fixed-fps 120`), they cost about the same as the noise between runs. At 240 it falls behind every time. Settings → World → "Hold the frame rate under load" caps a frame at 5 steps.

Tests (186, with 120 on by default): 179 pass. The other seven fail on main at 240 too, or now and then at both rates:

- highway (cars airborne and jolting), rampart_run (leans 25 degrees), wolf_weapons (a missile takes 2 of 61 parts; 0 on main): fail on main too, since the vehicle conversion (Build 85).
- sound: runs out of time; on main it floods the same "Out of bounds" error at sound_test.gd:331 (the converted Viper has no "wheel" machines).
- wolf_walk: veers 8 to 26 degrees; failed 2 of 4 runs here and 2 of 4 on main.
- mustang_takeoff: something breaks in about 1 run in 4, here and on main (main lost 14 parts in one run).
- town_streets_polson: one car crashed on its own once; no crash in three more runs.

The seven carrier tests pass their checks and then crash Godot at the end, on main too (terrain.gd:309, from the F-35's "-inf" hook height). crash_rear_end and crash_tank pass; both are a coin toss at either rate (moving the striker's start by a few centimetres flips the rear-end at 240 too). The native and GDScript ways still give the same results: 0 differences in the match runs (F-35, Wolf, Super Mustang, XQ-92).

### New in Build 89

**Physics at 120 steps a second, as a switch (Settings → World: "Physics at 120 steps a second, not 240").** Off, the game is exactly as before, to the last bit (every build in saves/ gives the same fingerprints as on Build 88, second by second, 51 of 51). On, each second of game needs half the physics steps, and the busy scenes stop falling behind.

Headless on the cloud computer (`tools/benchmark.gd -- <scene> 12 high deep`), this build with the switch off and on, one run each:

| Scene | Steps a frame | Mean ms a frame | p99 ms | Machines, ms a step | Jolt and the engine, ms a step |
|---|---:|---:|---:|---:|---:|
| pad_battle | 8.00 / 0.99 | 51.2 / 8.3 | 129 / 21 | 3.23 / 2.64 | 1.28 / 1.80 |
| f35_lake | 3.74 / 0.92 | 16.0 / 7.7 | 48 / 26 | 1.23 / 1.26 | 1.07 / 2.63 |
| viper_traffic | 2.07 / 0.92 | 8.7 / 7.7 | 40 / 28 | 0.59 / 0.81 | 1.49 / 3.38 |

pad_battle shows why it matters so much there: at 240 each frame took longer than the game time it covered, so the next frame ran the most physics steps allowed (8), and so on; at 120 a frame needs one step and stays well inside it. A step costs about the same or a little more (Jolt does more work in a longer step), but there are half as many.

What follows the rate now, so it is the same in time either way: the crash and injury windows (50 ms: 12 steps at 240, 6 at 120), hard-flying crash damage (12 HP per kg per g over, per second), the aim ray (60 a second), the seat search (15 a second), and the drag limit on a body (spawner.gd and `AeroKernel`, the physics rate in place of 240). Gate chains still pass four gates a step, so a long chain takes twice as long at 120; the stress check and the traffic drivers still run every 4 steps (30 a second at 120, within the 30 to 60 you chose in Build 69).

What behaves differently with it on (the tests run with the switch on): 17 of 20 driving, flying and crash tests pass (the Viper's eight, the F-35's takeoff and flight, the Apache's hover and flight, the Wolf standing, the Kestrel, the town at night, the wheel block, traffic_crash, and the bump and wingtip crashes). Three don't: the Rampart loses two wheels on a plain drive (rampart_drive), and a rear-end and a tank crash read a little softer (22 g against 24) and break fewer parts (crash_rear_end, crash_tank). An earlier run of the whole list also had highway cars jumping and jolting on the road (highway). These are why it is a switch, off by default, for now.

### New in Build 88

The seekers' and impact detectors' state kept in C++ (the first piece of keeping every part's outputs in C++, as the gates' outputs already are since Build 77). Comes after Builds 85 to 87. Everything gives exactly the same results as before, to the last bit.

- **Seekers (`SeekKernel::run_seekers`, `Held`).** Each tick the kernel read every seeker's twelve settings and four state values out of its dictionary, asked spawner.gd's `input_value` (a call into GDScript) for its On link, and wrote all seven outputs back, changed or not. It now holds the settings and the state between ticks, reads the On link in C++ (`links.h`; a link from a gate whose outputs still wait in the VM goes through `input_value` as before, which puts them out), and writes an output or a state value into its dictionary only when it changed, compared to the bit. The dictionaries stay exactly what they were, so everything that reads them (the gates, the HUD, `chasing`) sees the same. logic.gd raises `_seekers_version` whenever its list changes, the GDScript runs the seekers, or the cross-check does, and the kernel loads everything again then.
- **Impact detectors (`SeekKernel::run_detectors`, `HeldDetector`).** The same: settings and state held, Triggered and the state written only when they change (the speed and Acceleration change every tick and are still written each time). `_detectors_version` is also raised on a teleport, which resets every detector.

Checks: in pad_battle with `IW_SEED=7` and one worker thread, every seeker's and every detector's dictionary was compared with Build 87's every 30 ticks for 20 s, through a salvo and its hits: the same all 583 times. All 56 match runs pass with 0 differences; every build in saves/ gives the same fingerprints as on Build 87, second by second (51 of 51).

Timed in pad_battle (logic.gd `_run_seekers` wrapped, 10 s): the Wolf's and the Apache's 48 seekers take 0.18 ms a tick against 0.33 on Build 87. The whole frame times aren't given: the test list for the next build was running on the same computer.

### New in Build 85

Every vehicle converted to the native blocks (Builds 80, 81 and 83): control surfaces on hinges, wheel units as wheel blocks. Merged after Build 87; the kernel work kept this number for it.

**What changed, save by save** (bodies as spawned, jointed → converted):

| Save | Hinges | Wheel blocks | Bodies |
|---|---:|---:|---:|
| F-35 Lightning II | 18 | 4 | 36 → 10 |
| F-14 Tomcat (and Marks 2, 3) | 14 | 4 | 34 → 12 |
| J-27 (and Mark 2) | 20 | 4 | 38 → 10 |
| SR-71 Blackbird, SR-72 | 8 | 4 | 26 → 10 |
| B-1B Lancer (and Mark 2) | 11 | 6 | 39 → 18 |
| B-2 Spirit (and Mark 2) | 8 | 6 | 27 → 9 |
| Dart | 24 | 4 | 38 → 6 |
| Super Mustang | 10 | 0 | 20 → 10 |
| XQ-92 | 6 | 0 | 19 → 13 |
| Skimmer | 3 | 0 | 4 → 1 |
| Dodge Viper | 2 | 4 | 13 → 1 |
| Viper Interceptor | 2 | 4 | 14 → 2 |
| Heavy Tank | 0 | 14 | 31 → 3 |
| Speirling Strike (tools/make_fancar.py) | 0 | 4 | 23 → 5 |
| Traffic: sedan, hatchback, SUV, pickup, box van (tools/make_traffic.py) | 0 | 4 each | 11 → 1 each |

The jointed originals of the Dodge Viper and the Speirling Strike are kept as **Dodge Viper (jointed)** and **Speirling Strike (jointed)** (`python3 tools/make_fancar.py --jointed`). Left as they were: the Apache (its wheels sit straight on the body, with no leg to put a wheel block in), the Kestrel and the Rampart (their legs have sweep actuators), the Super Mustang's and XQ-92's wheels (their units carry a dragless panel), and the Wolf, which has nothing to convert.

**Against the jointed builds**, the same tests, same seed:

| | Jointed | Converted |
|---|---:|---:|
| F-35 bench: speed after 60 s flat out | 1387 m/s | 1399 (+0.8%) |
| F-35 bench: best climb rate / height in 10 s | 877.8 m/s / 4906 m | 877.6 (-0.02%) / 4891 (-0.3%) |
| F-35 bench: turn rate / turned in 4 s / g | 18.03 °/s / 56.7° / 9.19 | 18.03 / 56.3 (-0.8%) / 9.23 |
| Dodge Viper: 0-100 / top / braking / lane change | 3.23 s / 316 km/h / 1.05 g / 0.64 g | 3.20 s / 312 / 1.06 / 0.62 |
| Speirling Strike: 0-100 / top / braking / lane change | 1.40 s / 320 km/h / 2.22 g / 1.26 g | 1.35 s / 320 / 2.19 / 1.19 |

Each plane's own top-speed run (`fast`, with the test pilot holding height), jointed / converted: B-1B 744 / 736 m/s (-1.1%), F-14 746 / 744 (-0.3%), F-14 Mark 2 616 / 652 (+5.8%), F-14 Mark 3 931 / 917 (-1.6%), J-27 393 / 394 (+0.4%), SR-71 832 / 824 (-1.0%). Cruising with the pilot holding height (`air`) every plane is within 0.5%, the B-2 within 2.2%. These runs aren't as steady as the F-35 bench: the same jointed F-14 run gave 718 and 746 m/s on two builds, and the jointed J-27 and F-14 Mark 3 crash in some of their own runs. The F-14 Mark 2's +5.8% I haven't pinned down; my guess is that at Mach 1.8 the jointed jet's surfaces blow back against their servos while a hinge holds the angle it is asked for.

**Fixes this needed** (each in GDScript and, where the C++ runs it, C++):

- **Load tree (stress.gd):** a hinge's carried surfaces, a converted gear leg's parts and every wheel block load nothing in the body. In the jointed build they were on bodies of their own, whose loads came in through a joint that the load tree never counted; welded in, the B-2's drag rudders tore its balsa wing off and the SR-71's nose gear mount broke at top speed. They still break off when shot, crushed or, a wheel block, knocked hard. Between joints of the same area a part now hangs from the stronger one.
- **Gear legs fold:** the plain parts of a gear leg that the converter keeps are drawn folding up with their wheel block, each as its jointed body turned (part setting `leg_fold`, written by the converter, kept whole on any part). The converter raises each jointed gear once to see where its weight, its drag and its legs go, jammed where it jams.
- **Sliding tyre:** a wheel block's tyre sliding faster than 1 m/s pushes back along its slide. Without it the converted Heavy Tank couldn't skid round; now it turns 145° on the spot in 4 s.
- **Push input** on the wheel block ("Spring push added (N)"), which the Speirling's logic uses for its load.
- **To runway** and the plane tests' runway placement stand wheel blocks on their tyres, not their blocks.

**Before and after, measured** (`tools/benchmark.gd -- <scene> 30 none deep`, headless on the cloud computer, Build 87 against Build 85 on top of it, two runs each, ms per physics tick):

| Per tick | f35_lake | viper_traffic | pad_battle |
|---|---:|---:|---:|
| Jolt and the engine | 1.29, 1.36 / 1.18, 1.16 | 1.63, 1.68 / 1.37, 1.34 | 2.07, 1.96 / 1.39, 1.49 |
| Machines (the kernels) | 0.95, 1.14 / 1.17, 1.26 | 0.80, 0.79 / 0.99, 0.96 | 3.21, 2.97 / 3.36, 3.60 |
| All of it: machines, traffic and enemies, other scripts, Jolt | 3.04, 3.43 / 3.11, 3.24 | 3.54, 3.74 / 3.54, 3.48 | 6.81, 6.38 / 6.22, 6.64 |

Jolt and the engine take 12 to 30% less a tick with fewer bodies and joints. The hinges and wheel blocks now run in the machines' kernels instead, which costs about as much again, so the whole tick is much the same. In plain runs (no deep timing), viper_traffic went from 13.7 and 15.0 to 11.9 and 13.7 ms a frame, f35_lake from 8.7 and 8.1 to 7.6 and 9.9, and pad_battle from 49.8 and 50.7 to 48.9 and 53.5: within the runs' own spread.

**Real highway cars:** a real car is now 1 body instead of 11. In viper_traffic, up to 6 were real at once before and up to 5 after with the same cap of 8. With the cap raised to 12, one run reached 8. The cap (`MAX_REAL` in traffic.gd, 8) stays as it is: runs with 12 and 16 never went past 8. The game's own guard brings the cap down whenever the frame rate drops under 45, and on the cloud computer it held 2 to 8. Whether a bigger cap pays needs a run on a real PC.

Tests on this build: the 91 vehicle runs (Viper, Speirling both ways, tank, traffic, F-35, converter, hinges, wheel blocks, the 50 C++ match runs: 49 with 0 differences, the Wolf has nothing that flies), every plane's own ground, takeoff, air, fast and gear runs, and the F-35 bench: all pass.

### New in Build 87

Native sim kernel, round 2, step 7: the floor (native/BRIEF.md, phase F), each kept only if the benchmark and the physics tests agree. Comes after Build 86.

- **Nodeless parts: not done.** `tools/xform_cost.gd` (with `--fixed-fps 240`, so it runs flat out headless) moves 36 bodies every tick: 0.230 ms a tick with nothing under them, 0.325 with 1,268 hidden part meshes and a collision shape each, 0.399 shown. Taking every part off its nodes would save at most about 0.1 ms a tick on a build that size, and every part of the game (drawing, the scorch marks, the inspector, the highlights) reads those nodes.
- **Merged collision boxes: not repeated.** Round 1 tried it (Build 74's side branch): the F-35 went from 624 to 620 shapes and the frame time didn't move.
- **Fewer solver steps for traffic cars: not possible here.** Godot's Jolt has the solver's step counts only for the whole world (`physics/jolt_physics_3d/simulation`), not per body, and fewer for everything would change how every machine behaves. Build 85 makes each traffic car one body with no joints anyway, which takes away the joints the extra steps were for.

**Damage effects (damage_fx.gd), found while timing the frame.** Four times a second it went over every live part of every machine (1,400 in pad_battle) to find the damaged ones: about 6 ms each time, 1.6 ms a frame on average. Only a part that has taken damage can smoke or burn, so the spawner now keeps a list of those (`hurt_parts`, in the same order as `live_parts`) and damage_fx goes over that. A check run in pad_battle with parts hurt and broken at random compared the parts picked both ways on each of 1,175 passes: the same every time.

Headless on the cloud computer, the script's time in ms a frame, Build 86 against Build 87, two runs each:

| Scene | damage_fx.gd |
|---|---:|
| pad_battle | 1.58, 1.84 / 0.03, 0.02 |
| f35_lake | 0.87, 0.96 / 0.02, 0.03 |

The whole frame times of these runs aren't compared: another job was running on the cloud computer at the same time, and f35_lake took 25 to 36 ms a frame both ways against 12 to 14 an hour earlier.

Tests on this build: camera, fuel, merge, eject (eject and fire), and the Wolf's and Apache's weapons pass.

### New in Build 86

Native sim kernel, round 2, step 6: all machines in one call (native/BRIEF.md, phase E). Comes after Build 84; numbered 86 because converting the vehicles to the new blocks is Build 85. Everything gives exactly the same results as before, to the last bit.

**Why the machines don't run side by side on the cores.** The plan was one native object a tick holding every machine, with the pure sums spread over `WorkerThreadPool` and the results the same on 1 thread and 16. Timing each piece first (a timer inside each kernel, pad_battle and f35_lake, 12 s) showed there is almost nothing to spread:

| Per tick | pad_battle (Wolf, Apache, 10 traffic cars) | f35_lake |
|---|---:|---:|
| Wings' forces, the sums alone (`AeroKernel::forces`) | 0.001 ms | 0.011 ms |
| Gates' program, the sums alone (`GateVM::tick`) | 0.016 ms | 0.017 ms |
| Gates reading their inputs out of the parts' dictionaries | 0.092 ms | 0.034 ms |
| Wings reading the bodies and the wind (`load_nodes`) | 0.075 ms | 0.044 ms |

Each read of a GDScript dictionary from C++ costs about 0.1 to 0.5 microseconds, and the engine's nodes and physics server may only be used from the main thread, so the reading and writing that make up most of every kernel's time have to stay there. Handing the 0.02 to 0.03 ms of pure sums to other cores would cost more than it saves, as GDScript threads did in Build 59. So no threads were added.

What the timing found instead, kept:

- **The wind is unpacked once a call (`aero_kernel.cpp` `wind_state`).** `Weather.native_state()` was read again, item by item, for every body. pad_battle has 138 bodies across its 12 machines.
- **A machine skips the passes it has no parts for (spawner.gd `_physics_process`).** The gears, thrusters, gyros and reload gates each cost a few microseconds a tick with nothing to do, and each traffic car paid that for every kind it lacks.
- **The gates hold their input dictionaries directly (`gate_vm.cpp`).** Before, each was taken out of an Array on every read.

Checks: all 52 match runs pass with 0 differences; with one worker thread and `IW_SEED=7`, every build in saves/ gives the same fingerprints as on Build 84, second by second, on the pad and in the air (47 of 47, the other 3 have nothing to trace). apache_fly, apache_weapons, f35_air, f35_missile, f35_bomb, kestrel, town_night, highway, the wheel block (cross) and the hinge tests pass with the C++ on; f35_air, f35_missile, apache_weapons and the wheel block (GDScript) pass with it off.

Headless on the cloud computer (`tools/benchmark.gd -- <scene> 12 high deep`), Build 84 against Build 86, runs in turn, the medians (pad_battle 3 runs each, the others 2):

| Scene | Machines, ms a tick | Mean ms a frame |
|---|---:|---:|
| pad_battle | 3.08 / 2.85 | 57.4 / 54.8 |
| f35_lake | 1.03 / 0.99 | 13.9 / 12.2 |
| viper_traffic | 0.66 / 0.70 | 11.6 / 12.2 |

viper_traffic's runs differ by more than the change. f35_lake was already much faster on Build 84 than in Build 79's table, because Build 83 converted the F-35 to hinges (36 bodies to 10).

**What is left.** Most of what the machines still cost is reading and writing GDScript dictionaries: the parts' outputs, the seekers' and detectors' state, the gates' inputs. The cure is the one step 2 aimed at: each machine's state kept in C++ for good, with the dictionaries filled only when GDScript asks, as the gates' outputs already are (Build 77).

### New in Build 84

Native sim kernel, round 2, step 5: the traffic (native/BRIEF.md). Comes after Build 79; numbered 84 because the blocks are Builds 80, 81 and 83 and step 4 (guns and explosives, #100) is Build 82. Nothing about how the traffic drives changed.

Most of what step 5 asked for was already done in Build 75: the highway stand-ins, the planes, the town cars and the ground targets move in C++, and the drivers decide 10 times a second (traffic.gd and town_traffic.gd `THINK`) and the real cars' drivers drive 60 times a second (`DRIVE_EVERY`). Timing the traffic's tick call by call in viper_traffic (0.85 ms a tick for traffic and enemies) showed the biggest piece left was the cars' lamps: 0.18 ms a tick.

- **The cars' lamps keep their state in C++ (`WorldKernel.run_lamps`, town_traffic.gd `_lights_tick`).** Every tick, for every town and highway car, the lamp's braking, signal and headlight flags were written, its blink read and written and what it shows read back, even when nothing it showed changed. The kernel now keeps each lamp's flags, blink and what it shows, writes a flag only when it changes and writes the blink only before the lamp's own update (the one thing that reads it); lamps gone are put right and forgotten once a second, and before the GDScript's loop runs (`flush_lamps`). After a seeded 10 s in town_traffic, every one of the 45 lamps ends in exactly the same state as on Build 82: the same blink to the last bit, the same flags, the same lit lamps. 0.18 to 0.12 ms a tick in viper_traffic.

All 54 match runs pass with 0 differences, and town_traffic's cross-check shows none. The traffic, town and wanted tests all pass with the C++ on (33; highway, wanted_civilian and wanted_roads on a second, quieter run, as they do on Build 79), and the 10 town and traffic tests with it off.

The deep benchmark, Build 79 against Build 84, three runs each in turn, the medians, ms per physics tick:

| Scene | town_traffic.gd | Traffic and enemies | Mean ms a frame |
|---|---:|---:|---:|
| viper_traffic | 0.32 / 0.24 | 1.01 / 0.94 | 17.8 / 16.0 |
| town_traffic | 0.13 / 0.10 | 0.66 / 0.63 | 6.9 / 6.9 |

**What is left.** The round 2 target for traffic and enemies in viper_traffic was 0.4 ms. What remains is the highway stand-ins' C++ (0.16, mostly setting each car's place on its body), the ground targets (0.14 to 0.2, the same), the lamps' loop over the highway cars (0.12), the drivers' decisions (0.05) and the real cars' drivers (0.05). Getting near 0.4 would mean moving fewer cars' bodies each tick (for example the far ones less often), which changes how the traffic looks from close by, so it is for you to decide.

### New in Build 83

The converter: it turns a jointed build into one with the two native blocks, keeping its links, sizes, materials and colours. Comes after Build 81 (the wheel block, PR #99), which it is branched from, and Build 82 (PR #100). No save is converted in this build; applying it to saves/ and traffic/ is the next step.

`tools/convert_blocks.gd` (scripts/block_converter.gd does the work) reads each build, spawns it as built to find its bodies and joints, converts it, spawns it again to check nothing came loose, and writes it back. Run with no files, it converts every build in the game's own saves folder and first copies each to "<name> (jointed)". On a PC: `Godot.exe --headless --path <the game's folder> -s tools/convert_blocks.gd -- [--dry] [files]` (`--out` writes somewhere else, `--names` renumbers a names file, `--no-hinges` and `--no-wheels` leave that kind alone).

- **Control surfaces.** A servo, door hinge servo or sweep actuator whose moving side holds only wings and plain shapes, and has nothing else hanging off it, gets its Control surface (no joint) switch turned on (Build 80).
- **Wheels.** A wheel with the machines that hold it (its hub motor or the motor it hangs from, its brake, its spring, its steering servo, the servo or piston that folds a gear leg) becomes one wheel block in the place of the machine nearest the chassis, with all their settings: the motor's and brake's, the spring's (stiffness and damping held below what that spring's bodies could take, as the spring itself is; rest length so it sits where it sat, now that the wheel's weight hangs on the spring), the steering servo's (and Steers the other way for one built mirrored), and for gear, which input raises it, how far and how fast. A leg with two wheels gets a wheel block for each, the second in a plain block of the leg. The machines and the arms between them go; parts that were only carried on them (a light, a fairing) are kept on the chassis, and the mass of everything that went is the wheel block's.
- **Links.** Every link that read a motor's speed, a spring's length, a steering servo's angle or a gear leg's angle reads the wheel block's, so traction control, ABS and gear logic keep working. A names file (as the Viper's) is renumbered with it.
- **The air drag stays as it was.** The game counts each body's outline against the air on its own, so the parts welded into the main body would catch less: the outline they no longer catch is carried by the hinges and wheel blocks that took their places, each in proportion to what its own bodies caught, at the point they caught it (new settings on both: Air drag outline it stands for, along X, Y and Z, and where). A spinning wheel on its own body caught only 8 / (3π), about 85%, of its outline across its plane, as a body's drag is worked out along its own axes, which turn with it; a car's wheels are carried at that. Its outline against the air comes out the same along all three axes on the builds the test converts. The C++ outline (Build 79) counts it too, to the last bit.
- **What it leaves.** A wheel straight on the body (Apache), a leg moved by a sweep actuator (Kestrel, Rampart), wishbones on hinges with active suspension (Speirling Strike) and gear that carries a dragless panel (Super Mustang, XQ-92) stay as they are, and the converter says so. Of the 27 saves, 19 have something to convert.

Converting the Viper found two faults in the wheel block, fixed in Build 81: the tyre's pull counted twice about the axle (the nose lifted under power, 0-100 in 3.63 s), and the damper read the car's speed along a tilted spring as bump (it rode 3 to 6 cm high at speed).

**How they drive and fly against the jointed builds.** On the cloud computer, the same tests on each:

| Dodge Viper (13 bodies to 1) | Jointed | Converted |
|---|---:|---:|
| 0-100 km/h | 3.23 s | 3.20 s |
| 0-200 km/h | 7.25 s | 7.22 s |
| Top speed | 316 km/h | 312 km/h |
| Braking from 260 km/h | 1.05 g | 1.06 g |
| Lane change at 148 km/h | 0.64 g, 1.6° of roll | 0.62 g, 2.9° of roll |
| Bridge road | 2509 of 2569 m in 59 s | the same |

| F-35 (36 bodies to 10), `tools/f35_test.gd -- <jet> bench` | Jointed | Converted | |
|---|---:|---:|---:|
| Top speed | 1387 m/s | 1375 m/s | -0.9% |
| Most climb | 878 m/s | 877 m/s | -0.1% |
| Height gained in 10 s | 4955 m | 4933 m | -0.5% |
| Turn rate, most | 18.1°/s | 18.1°/s | -0.2% |
| Turned in 4 s | 57.2° | 56.8° | -0.7% |
| Pitch rate, most | 39.9°/s | 40.0°/s | +0.2% |
| Roll rate, most | 106.2°/s | 109.4°/s | +2.9% |
| Hyper turn, turned in 4 s | 56.9° | 58.9° | +3.4% |

The F-35 is within 1% on top speed, climb and turn. It rolls 3% faster because one of the jointed jet's aileron servos reaches only about 1° of the 21° asked of it in the roll (the air holds it back); a hinge is always on its angle. The Viper corners within 3%, but leans more: a wheel block pushes on the chassis where the tyre meets the road, while the jointed car's wishbones carried some of that through their own geometry. The traffic sedan goes from 11 bodies to 1.

Tests on this build: tools/convert_test.gd converts the Viper, the F-35 and the traffic sedan as you would and checks their bodies, that every link reads a part and output that is there, the Viper's names file, their outlines against the air, and that the converted Viper stands level on its four wheel blocks at its built height with their loads adding up to its weight. tools/native_match_test.gd on the converted F-35 and Viper, ground and air: 0 differences. The F-35 and Viper tests above; load_all, smoke, both block tests both ways. tools/f35_test.gd and tools/viper_test.gd each copy their build under a name of their own now, so two runs at once don't load each other's (they did, and a first comparison of the F-35s compared the converted jet with itself).

### New in Build 82

Native sim kernel, round 2, step 4: guns and explosives (native/BRIEF.md). Comes after Build 79; it is numbered 82 because the control-surface hinge (#98) and the wheel block (#99) are Builds 80 and 81. Everything moved gives exactly the GDScript's results, to the last bit, and the GDScript stays as the yardstick.

- **The guns' tick in C++ (combat.gd `_run_guns`, `CombatKernel.run_guns`).** In pad_battle the Wolf and the Apache have 40 hit-scan guns between them, and each tick every one read its Fire link, its trigger and the mouse, worked out its muzzle, aimed and wrote its outputs: 0.63 ms a tick. That is now C++ for every machine gun and hit-scan gun that doesn't fire this tick. A gun that fires, a gun that locks on and a cannon are handed back to the GDScript (`_run_gun`, `_gun_shots`) at their place in the loop, so everything still happens in the same order. Within a tick, the mouse buttons, the control under the mouse and whether the build has a seat are asked once, and again after any gun fires (a shot could break a seat).
- **The explosives' detonate links in C++ (combat.gd `_run_explosives`, `CombatKernel.run_explosives`).** The 46 explosives looked at their Detonate links every tick (0.12 ms). Setting them off stays GDScript.
- **The shells in flight stay GDScript** (0.03 ms a tick in pad_battle): they are few and cast rays.
- **The cross-check** compares what every gun ended each tick with (cooldown, outputs, aim, whether it fired) and the explosives' look. Deliberate errors in a gun's aiming cone and in the explosives' safe time were caught (in the Wolf's weapons test and the Apache's). It also caught a real mistake on the way: the C++ still looked at guns and explosives that had been destroyed, which record_of passes over. All 54 match runs pass with 0 differences (47,784 gun ticks and 66,149 explosive ticks compared), and the Wolf's and Apache's weapons tests pass with the cross-check on.

Every build in saves/ gives the same body fingerprints, second by second, as on Build 79 (50 of 50, parts breaking halfway), and the same with the C++ on and off (47).

combat.gd's tick in pad_battle, every call of it timed: 0.95 to 0.56 ms a tick (the guns 0.63 to 0.26, of which finding the aim point under the crosshair is 0.10; the explosives 0.12 to 0.09). The deep benchmark, Build 79 against Build 82, three runs each in turn, the medians, ms per physics tick:

| Scene | combat.gd | Other scripts | Machines | Mean ms a frame |
|---|---:|---:|---:|---:|
| pad_battle | 0.95 / 0.73 | 1.11 / 0.92 | 2.96 / 3.28 | 57.0 / 60.0 |
| f35_lake | 0.06 / 0.05 | 0.21 / 0.21 | 1.00 / 1.08 | 15.3 / 21.1 |
| viper_traffic | 0.03 / 0.04 | 0.15 / 0.16 | 0.63 / 0.69 | 12.1 / 11.6 |

Only combat.gd and the other scripts changed; the rest moved by the cloud computer's usual 10 to 30% from run to run, so the frame times don't show this step. The round 2 target for combat.gd in pad_battle was 0.4 ms: what is left is the aim point (a ray and a look along the ground), the seat's aim outputs, the blasts and the shells.

The tests: 183 of the 186 pass with the C++ on (6 of them only when run alone; they fail when the computer is busy, as before). ladder, rampart_run and wolf_turns fail the same way on Build 79. With the C++ off, the 18 flying, floating and walking tests pass.

### New in Build 81

The wheel block, the second of the two native blocks that take bodies and joints out of the physics engine. Comes after Build 80 (the control-surface hinges, PR #98), which it is branched from.

A new part, **Wheel block** (Mechanical): one part for a wheel, its suspension, its hub motor and brake, and its steering. The part is the mount, welded to the chassis; the wheel hangs off it at its Wheel centre, its axle along the part's own X, its suspension and steering along the part's own +Y. Spawned, it has no body and no joint. Each tick it looks down its suspension for the ground (one ray), works the spring and damper out as a spring does (the same settings: length as built, rest length, stiffness, damping, held below what its share of the chassis can take in one tick, with a bump stop at Travel up; the damper reads how fast the wheel nears the ground, along the ground's normal), works the tyre's grip out from how much it slides (the friction is the tyre's and the ground's, the lower of the two, as everywhere in the game) and the motor's drive and the brake on the wheel's own spin (the motor's settings and inputs: max torque, which is also the brake, max speed, acceleration, target speed or throttle, clockwise and counterclockwise, with no input), solves all of a body's tyres together, and puts the spring and the tyre's sideways grip on the chassis where the tyre touches, its pull along the road at the axle (its turn about the axle went into the wheel's spin, and the motor's and brake's push back is a torque of its own), and all of it back on whatever it stands on if that moves. The steering works its angle out as a servo does (the same settings and inputs; Steers the other way for one built upside down). Retract (on) lifts the wheel off the ground by Retracts up by, at Retract speed (Retracted with Retract off for gear built the other way round): landing gear. It puts out the wheel's speed and shaft speed (rpm), the steering angle, the spring's length (blocks), how far the suspension has moved, the load on the tyre, how fast it slides, whether it is on the ground and whether it is up, so traction control and ABS read it as they read a motor and a spring. When the part breaks, the wheel comes off as a loose wheel, moving and spinning as it was.

- **GDScript and C++.** spawner.gd `_find_wheels`, `_run_wheels` and `_solve_wheels` are the yardstick; `WheelKernel` (native/src/wheel_kernel.cpp) does the same sums in the same order. With `Native.cross_check` both run every tick and are compared, every wheel's state and every push (`Native.cross_wheels`). Without the library the GDScript runs.
- **Plane gear.** A wheel block can stand for a gear leg: Raise and Lower inputs that hold, as a servo's Go to positive and negative target do (so gear sequenced with its doors still works); Retract angle down and up, to put out where the leg is for logic that waits on it; Steering pivot X and Z, for a leg with twin wheels that steers about its strut; and the wheel's own mass, of the part's, for how hard it spins up and what comes off.
- **The rest of the game sees it as a wheel.** It squeals when its tyre slides and its hub motor hums (sound.gd), it throws dust and spray and leaves tyre marks where its wheel is (vfx.gd), and the flight HUD's gear light reads its Retract (flight_hud.gd). Its wheel is drawn where the suspension, steering and retraction have it, and rolls, from the C++ when that is what runs it.
- **tools/wheel_block_test.gd** builds a 2.7 t box car on four wheel blocks and checks that the tyres carry its weight, that it drives, brakes and steers, that the wheels roll at the car's speed, that a wheel block broken off throws its wheel and leaves three, that Retract held lifts two wheels and a short Raise lifts and holds the other two until a short Lower, and that Retract angle reads the leg's angle. Both ways: C++ against GDScript every tick (5,280 wheel ticks, 0 differences), and with the C++ off.

**Limits.** The wheel touches only what is under it, one ray down its suspension: a kerb or a wall at its side meets the chassis or the mount instead, and the mount collides as a box, as built. Past Travel up it meets a bump stop as stiff as ten springs, which pushes no harder than it takes to stop the wheel closing in and lift the rest back at up to 0.5 m/s, so a kerb under the ray lifts the car rather than throwing it. Its brake holds with the motor's max torque, as a motor's brake does. Its loads go into the chassis, not into the stress its parts are checked for, as a jointed wheel's never did; a hard knock is what breaks it off, as for any part. `match_wheel_spin()` spins every wheel up to roll at its body's speed, for a car placed already moving.

**Two fixes found by converting the Viper (Build 82).** The first version put the tyre's pull at the road as well as the motor's push back on the chassis, which counted the pull's turn about the axle twice and lifted the nose under power: the converted Viper's front wheels unloaded and spun, and it took 3.63 s to 100 km/h against the jointed car's 3.23. And its damper read the car's speed along its spring, so a car nosed up a degree at 80 m/s read 1.4 m/s of bump and was held 3 to 6 cm high. With both fixed the converted Viper does 0-100 in 3.20 s and sits within a centimetre of the jointed car at its top speed.

**Numbers.** In the test car, its four wheel blocks cost 170 microseconds a physics tick in GDScript and 38 in C++ (one ray each, the tyres solved together, the outputs). No save uses the wheel block yet: the converter is the next step.

Tests on this build: tools/wheel_block_test.gd both ways; tools/native_match_test.gd on every save, ground and air (55 runs), 0 differences; tools/control_hinge_test.gd both ways; load_all, smoke, the F-35 on the ground and in the air, the Viper launch, the traffic models, the armed tank and Viper, and the wanted ground test all pass.

### New in Build 80

Control-surface hinges, the first of the two native blocks that take bodies and joints out of the physics engine. Comes after Build 79 (PR #97).

A servo, door hinge servo or sweep actuator has a new switch, **Control surface (no joint)**. Turned on, it is a hinge with no joint and no body of its own: it welds on both sides, so everything on its top stays part of the body its base is on, and the physics engine never sees it. It works its angle out exactly as a servo works out its setpoint (the same settings and inputs: Angle, Go to positive and negative target, speed, easing, default angle, With no input) and is always exactly there; it puts out its angle as a servo does. Whatever was welded to its top (found at spawn by splitting the hinge into its two halves, as a servo is split) turns with it in looks, and the aero panels among it make their lift and drag at the turned angle: each one's centre and face turn about the pin, every tick. What it carries still collides as built. A hinge shot off leaves its wings as built; a hinge whose top reaches round to its base again is locked, as a servo would be.

- **GDScript and C++.** spawner.gd `_find_controls`, `_run_controls` and `_pose_control_panels` are the yardstick; `ControlKernel` (native/src/control_kernel.cpp) does the same sums in the same order and puts the turned wings straight into the wings' `AeroKernel`. With `Native.cross_check` both run every tick and are compared (`Native.cross_controls`). Without the library the GDScript runs, as before.
- **tools/control_hinge_test.gd** sets the F-35's 18 servo-like parts whose moving side is only wings and plain shapes (the 14 flaps and ailerons on door hinge servos, the two rudders and the two all-moving tails, each tail with 48 wedges and a block besides its 32 panels) to control surfaces, flies it with the stick moving, checks every wing's face against its hinge's angle, shoots a hinge off, and runs both ways: 1,440 hinge ticks, 0 differences; and with the C++ off.
- **tools/benchmark.gd** takes `BENCH_F35=<build.json>` to fly another build in f35_lake and jet_forest.

Headless on the cloud computer, the F-35 against that copy of it, f35_lake, 12 s, High, three runs each in turn: 36 bodies became 18, and Jolt and the engine went from 1.37 to 1.25 ms a tick (medians; 1.36 to 1.41 against 1.21 to 1.37). The hinges themselves cost 71 microseconds a tick in GDScript and 18 in C++, all 18 of them with the stick moving. No save uses the switch yet: converting the builds is a later step.

How the copy flies against the jointed F-35 (`tools/f35_test.gd -- <jet> bench`): top speed +0.5%, climb rate +0.1%, height gained in 10 s +0.6%, turn rate +2.1%, roll rate +3.3%; in the hyper turn it turned 8% less in 4 s. A servo follows its setpoint about 20 ms behind and can be held back by the air at its max torque; a hinge is always exactly on it. That is for the step that converts the builds to settle against the 1% you asked for.

Tests on this build: tools/native_match_test.gd on every save, ground and air (55 runs), 0 differences; tools/control_hinge_test.gd both ways; load_all, smoke, the F-35 on the ground and in the air, the Viper launch, the traffic models, the armed tank and Viper, and the wanted ground test all pass.

### New in Build 79

Native sim kernel, round 2, step 3: the hitches when parts break (native/BRIEF.md). Comes after Build 78 (#96). Everything gives exactly the same results as before, to the last bit, and the old way stays as the yardstick, cross-checked.

- **A new benchmark scene, f35_break**: f35_lake with 3 of the jet's parts broken off every 2 s (the same parts every run). Its summary gives the worst frame within a second of each break, and every summary now has `worst_ms`. On Build 78 each break that split the jet froze it for 1.8 to 2.9 s.
- **Two shaped parts' real shapes are tested against each other once (spawner.gd `_meet`).** Welding a wedge or a panel to its neighbour tests up to 343 points of the region where their boxes touch (`_shapes_meet`). Each break sorted the body's pieces into weld groups again and tested every pair again: nearly all of the 1.8 to 2.9 s. A piece's box and shape never change while the build is out, so the answer is kept for each pair from spawn.
- **A body that lost a part is sorted into weld groups from the neighbours noted at spawn (`_regroup`).** While the build is welded at spawn, each piece's neighbours are noted (the pairs that would weld, leaving aside which piece of a machine each picks, which can change as a machine's pieces go). A break then joins only those pairs, without the sorting boxes. The groups come out the same, in the same order, each in the same order; a reload gate's new payload, which wasn't there at spawn, still goes the old way.
- **The stress check's load tree from the same neighbours (stress.gd `_near_noted`).** Its neighbour lists are rebuilt in exactly the order the 1 m sorting boxes gave them (that order breaks ties in the tree), from the noted neighbours and the first box each pair shares. 21 to about 10 ms a break.
- **A body's outline for drag in C++ (`MachineKernel.drag_areas`, spawner.gd `_drag_areas`).** The 25 cm cells it covers along each axis, added up in the same order, in float as the GDScript does. 20 ms a break.
- **Merged meshes are joined from each piece's kept share (spawner.gd `_merge_share`).** A body that lost a part had every vertex of every part worked out again (10 to 20 ms). The shares are kept until the piece's place or mesh changes, and the joined mesh is the same exactly (checked by hashing every body's merged surfaces after breaks, Build 78 against Build 79).
- **A build spawned again exactly as before takes its weld groups from last time (spawner.gd `spawn`, the last 32 builds).** A traffic car of a model already seen this run (paint left out, as welding never looks at it), or your build respawned. That was 3 to 6 ms of the 12 to 21 ms a real traffic car takes to appear; the rest is making its bodies and nodes, its sealed-air flood and its overlaps, left for later.
- **damage_fx.gd** put a smoke node that had been freed with a body that broke away into a typed variable: an error every frame until the effect ended (it made wolf_weapons fail when the computer was busy). Now it makes the smoke again.
- **The cross-check** (`Native.cross_check`, `IW_CROSS_CHECK=1`) works each of these out the old way too and compares: weld groups after a break, load tree neighbours, outlines and respawned weld groups. Deliberate errors in each (a pair skipped, the tie order reversed, a cell's middle moved 0.1 mm, the kept groups reversed) were caught. All 54 match runs pass with 0 differences (1,109 regroupings, 1,882 load trees and 22,175 outlines among them).

Every build in saves/ gives the same body fingerprints, second by second, as on Build 78 (50 of 50 runs, its parts breaking halfway), and the same with the C++ on and off (47; hand build car has no parts and the Wolf doesn't fly).

Headless on the cloud computer (`tools/benchmark.gd -- <scene> 12 high deep`), Build 78 against Build 79, three runs each in turn, the medians; the worst frame's three runs in brackets:

| Scene | Machines, ms a tick | Mean ms a frame | Worst 1% of frames, ms | Worst frame, ms |
|---|---:|---:|---:|---:|
| f35_break | 2.47 / 0.99 | 29.1 / 13.5 | 492 / 51 | 2905 / 80 (2824, 2917, 2905 / 51, 133, 80) |
| f35_lake | 1.39 / 0.94 | 17.0 / 11.5 | 56 / 43 | 1464 / 56 (1464, 82, 2340 / 56, 62, 48) |
| pad_battle | 2.88 / 2.65 | 59.9 / 51.2 | 129 / 115 | 153 / 136 |
| viper_traffic | 0.67 / 0.65 | 11.2 / 12.0 | 47 / 51 | 69 / 64 |

f35_break's worst frame within a second of each break went from 1.8 to 2.9 s (the breaks that split the jet) to 33 to 72 ms. f35_lake isn't made to break anything, but the jet's own stress broke parts in 2 of the 3 Build 78 runs, with 1.5 and 2.3 s stalls; none on Build 79. The worst frames left come from the plants building the squares that come into reach (up to 25 ms a frame), the terrain and damage effects, not from breaks. viper_traffic is unchanged: in 12 s few cars of a model already seen become real.

The tests: 181 of the 186 pass with the C++ on. rampart_run and wolf_turns fail the same way on Build 77; wolf_walk fails at random; wanted_roads and town_streets_polson fail only when the computer is busy (they fail the same way on Build 78 then) and pass alone. With the C++ off, the 18 flying, floating and walking tests pass.

**Left for later.** A break still costs 30 to 70 ms: weld regrouping in GDScript (about 10 ms), the body refresh (9), the load tree (10) and its packing, and the damage effects. A real traffic car still takes 8 to 15 ms to appear. Both could be spread over frames or go into C++ in a later step.

### New in Build 78

Native sim kernel, round 2, step 2, second part (native/BRIEF.md). Comes after Build 77. Everything moved gives exactly the GDScript's results, to the last bit, and the GDScript stays as the yardstick.

- **The wings' and joints' kernels were built again from scratch every other tick.** Every time a fuel tank drained or a rocket burnt (`set_part_mass`), the body's refresh counted as a new body, and both kernels were set up again. Now a refresh that only changes a body's mass bumps a separate mass version: the wings' kernel just takes each body's new mass and centre (`AeroKernel.refresh_masses`, which also moves the drag points with the centre), and the joints' kernel, which doesn't use the mass, is left alone. In a steady F-35 flight the joints went from 0.20 to 0.04 ms a tick and the wings from 0.29 to 0.17.
- **Burning and burnt-out rockets in C++ (engines.gd `_run_rockets`, `DriveKernel.run_all_rockets`).** The flame, the thrust output, the fuel and mass, and the force at the part. A rocket that is lighting, or whose smoke trail is let go, still goes to the GDScript, in the same order. 0.11 to 0.06 ms a tick.
- **A body's new mass, centre, friction, inertia and floating cubes in C++ (spawner.gd `_refresh_body`, `MachineKernel.refresh_body`).** The inertia's squares are done in double, as GDScript does them.
- **The cross-check** now compares the rockets and the body refreshes too, and catches a deliberately wrong rocket thrust and body refresh. All 52 match runs pass with 0 differences (75,296 rocket ticks and 21,574 body refreshes among them). With the C++ on and off, every build in saves/ gives the same fingerprints second by second (47 runs; hand build car has no parts and the Wolf doesn't fly).

A steady F-35 flight from 900 m (`IW_SEED=7`, no parts broken on purpose, one worker thread, 12 s), every call of the machine's tick timed, Build 77 against Build 78, ms per physics tick:

| | Build 77 | Build 78 |
|---|---:|---:|
| Wings (`_run_air_native`) | 0.29 | 0.17 |
| Joints (`_run_turners_native`) | 0.20 | 0.04 |
| Rockets | 0.11 | 0.06 |
| Everything else but breaking | 0.43 | 0.42 |
| Stress and crash upkeep (parts the missiles knock off) | 0.85 | 0.82 |
| Total | 1.88 | 1.50 |

Headless on the cloud computer (`tools/benchmark.gd -- <scene> 12 high deep`), Build 77 against Build 78, runs in turn, the medians. ms per physics tick:

| Scene | Machines | Traffic and enemies | Other scripts | Jolt and the engine | Mean ms a frame |
|---|---:|---:|---:|---:|---:|
| f35_lake | 1.51 / 1.46 | 0.58 / 0.59 | 0.21 / 0.21 | 1.23 / 1.23 | 21.1 / 16.5 |
| pad_battle | 3.15 / 3.04 | 0.63 / 0.64 | 1.05 / 1.16 | 1.83 / 1.99 | 58.2 / 61.0 |
| viper_traffic | 0.74 / 0.65 | 0.87 / 0.86 | 0.17 / 0.16 | 1.59 / 1.59 | 12.6 / 11.7 |

The benchmark scenes barely move: f35_lake's machine time is mostly parts breaking (the stress check building its trees again and the crash upkeep splitting bodies), and pad_battle's fleets are mostly stress, crash upkeep and joints. Their runs differ by 10 to 20%, more than this part saves. Breaking parts is step 3.

The tests: 178 of the 186 pass with the C++ on. Of the rest, highway, rampart_run and wolf_turns fail the same way on Build 77; rampart_raid, traffic_crash, traffic_uturn, viper_top and town_streets_bigfork fail only when the computer is busy and pass alone. With the C++ off, the 18 flying, floating and walking tests pass (wolf_weapons only alone: when busy, damage_fx.gd line 119 puts a smoke node that was already freed into a typed variable, which isn't new).

**What was left for later.** The rest of step 2's plan (every part's outputs kept in C++, the gyros, gears, propellers, tanks, graphs, vanish blocks and defence on it, one call a tick per machine) is worth about 0.3 ms a tick on the F-35 at most, while breaking parts costs 0.8 ms a tick in steady flight and 1 to 2 s stalls in f35_lake. So step 3 comes first, and the rest of step 2 after it.

### New in Build 77

Native sim kernel, round 2, step 2, first part: more of the machine's tick in C++ (native/BRIEF.md). Comes after Build 76. Everything moved gives exactly the GDScript's results, to the last bit, and the GDScript stays as the yardstick.

- **Keys, mouse buttons and gamepads (spawner.gd `_update_inputs`, `MachineKernel.run_inputs`).** Each input block, mouse click block and controller block's state, toggles and pulses as before.
- **Speed, altitude, attitude and distance sensors (logic.gd `_run_sensors`).** The distance sensor's ray and its walk along the ground and the lake too (the ground read straight from `TerrainKernel`).
- **Thrusters (spawner.gd `_run_thrusters`).** Their On and Throttle links are read in C++ (`links.h`, spawner.gd `read_output`); the fuel is still asked of engines.gd, in the same order.
- **Floating bodies (spawner.gd `_run_buoyancy`).** The bodies well above the water are passed over in C++; those near it float the GDScript way, as before.
- **The seekers' targets.** Each tick logic.gd built every target's dictionary and then copied them into packed arrays for the seeker kernel (0.10 ms a tick in f35_lake). The ground targets and blimps now go straight into `SeekKernel`; enemy jets still give their dictionaries.
- **The gates' outputs wait in the C++ until something reads them.** The gate VM put all 673 of the F-35's gates' outputs in their dictionaries every tick: 78 of its 135 microseconds. Now only the 75 that a part's link reads go there every tick; the rest go there when anything asks (`spawner.outputs_of`, `read_output`, the inspector, the HUD) or the program is built again. A test can set `IW_GATE_EAGER=1` to put them all there every tick as before.
- **Two runs of the game can now be compared to the last bit.** With `IW_SEED` set, every random number generator in the world is seeded from it, the town streets are built on the same tick every run (not when the other core finishes) and the traffic doesn't add or drop real cars by how fast the computer runs. Run with one worker thread (an `override.cfg` with `[threading] worker_pool/max_threads=1`; Jolt's own threads otherwise make a busy run differ once in a while), `tools/native_match_test.gd -- run <build.json> 8 ground|air trace` prints a fingerprint of every body each second. With the C++ on and with it off (`native_kernel=false` in settings), every build in saves/ gives the same fingerprints, second by second, on the pad and from 900 m at 160 m/s, with its parts breaking halfway. This is how the gate outputs above were checked: the first try missed that building the program again reads the gates' dictionaries, and the flights parted after the first part broke.
- **The cross-check** compares the inputs, sensors, thrusters, floating bodies and target lists every tick, and `tools/benchmark.gd -- <scene> 12 high cross` prints the counts. A test can run with the cross-check on with `IW_CROSS_CHECK=1`; any difference is printed as `NATIVE DIFFERENCE:`. Deliberate small errors in the altitude sensor, the distance sensor's ground step, a thruster's force and a target's length were each caught. All 52 match runs pass with 0 differences (about 75,000 input, thruster and floating ticks, 71,000 sensor ticks and 51,000 target lists), and all 7 flying tests run with the cross-check on show none.

Headless on the cloud computer (`tools/benchmark.gd -- <scene> 12 high deep`), Build 76 (with Build 75) against Build 77, three runs each in turn, the medians. ms per physics tick:

| Scene | Machines | Traffic and enemies | Other scripts | Jolt and the engine | Mean ms a frame |
|---|---:|---:|---:|---:|---:|
| f35_lake | 2.09 / 1.49 | 0.73 / 0.77 | 0.25 / 0.28 | 1.34 / 1.42 | 41.1 / 36.7 |
| pad_battle | 4.03 / 4.19 | 0.98 / 0.89 | 1.93 / 1.49 | 2.87 / 2.54 | 84.7 / 79.2 |
| viper_traffic | 0.72 / 0.73 | 1.07 / 0.91 | 0.18 / 0.17 | 1.60 / 1.54 | 20.0 / 16.1 |
| Targets | 0.4 / 1.0 / 0.3 | 0.3 / 0.35 / 0.4 | 0.15 / 0.4 / 0.15 | 0.9 / 2.1 / 1.3 | |

The targets row is f35_lake / pad_battle / viper_traffic. f35_lake's machines include the parts breaking. pad_battle's machines didn't move: most of its machine time is the fleets' stress and crash upkeep and their joints, which this part doesn't touch, and its runs differ by about 10%.

The tests: 176 of the 186 pass with the C++ on; of the rest, highway, rampart_run and xq92_ground fail on Build 76 too, wolf_walk fails at random on both (it turned 13 degrees in 2 of 3 runs on Build 76), and ladder, wolf_weapons, wanted_naval, viper_top and town_streets_polson fail only when the computer is busy and pass alone. The logic match test failed at first: it reads the gates' dictionaries straight, so under its cross-check they now go there every tick. With the C++ off, the 18 flying, floating and walking tests touched here pass.

**What didn't help, or was left.** Moving a piece into C++ while it still reads and writes GDScript dictionaries saves less than hoped: a link read costs about 1.5 microseconds in C++ and an output dictionary about 2, so the 8 thrusters still take about 55 microseconds a tick. The second part of step 2 keeps every part's outputs in C++, with the dictionaries filled only when GDScript asks (as the gates' now are), and then moves the gyros, gears, propellers, tanks, graphs, vanish blocks, defence, engines.gd's tick and the ordnance drag onto it, one call a tick per machine. The joints' kernel (0.11 ms a tick on the F-35) and reading the bodies for the wings (0.09) are next to that.

### New in Build 76

Native sim kernel, round 2, step 1: the deep benchmark (native/BRIEF.md). Comes after Build 75 (the world round you in C++, PR #93); this one was branched from main at Build 74, so its numbers are against Build 74; it was merged on top of Build 75.

- **`tools/benchmark.gd -- <scene> 12 high deep`.** Before anything runs, every game script's `_process` and `_physics_process` is renamed and called from a wrapper that times it ("tick: x.gd" and "frame: x.gd" in the profiler): the same calls in the same order, so the results don't change, only the time. Whatever no script accounts for is Jolt and the engine (the physics server, the scene tree's own upkeep, signals, and drawing when there is a screen). The last lines give the full split, ms per physics tick: machines (spawner.gd, logic.gd, engines.gd, rigging.gd, test_stand.gd), traffic and enemies, other scripts, Jolt and the engine; then ms per frame, each script's tick and frame, and round 2's targets for f35_lake, pad_battle and viper_traffic. Every later round 2 build reports this split.
- **Plants are picked again only when the eye goes into another 32 m square, or the reach changes.** Flying, the eye moved more than 2 m every frame, so the squares were picked every frame. That turned out to be only about 0.2 ms of the 1.9 ms plants take in flight: most of it is building the squares that come into reach, one a frame, each sampling the communities and placing every plant. That stays for a later step (it would need the plant builder in C++).
- **The flight HUD looked through every part of the build 30 times a second** for its engines (the throttle readout) and its wheels (the gear). Now it finds them once, and again only when the build's parts change: 2.5 to 0.35 ms a frame in f35_lake. The same readings, in the same order.

Headless on the cloud computer, main (Build 74) against Build 76, three runs each in turn, the medians. ms per physics tick, then ms a frame. The cloud computer was slow for these runs (8 physics ticks in most frames, where Build 75's runs had 2 to 4), so the per-tick numbers are the ones to compare with the targets:

| Scene | Machines | Traffic and enemies | Other scripts | Jolt and the engine | Flight HUD a frame | Plants a frame | Mean ms a frame |
|---|---:|---:|---:|---:|---:|---:|---:|
| f35_lake | 2.10 / 2.49 | 1.20 / 1.11 | 0.26 / 0.25 | 1.32 / 1.25 | 2.54 / 0.35 | 1.89 / 1.75 | 48.7 / 47.1 |
| pad_battle | 4.95 / 5.36 | 1.45 / 1.61 | 2.50 / 1.72 | 3.04 / 2.99 | - | - | 101.5 / 101.2 |
| viper_traffic | 1.02 / 0.94 | 1.98 / 1.92 | 0.22 / 0.20 | 1.80 / 1.70 | 0.64 / 0.23 | 2.21 / 1.74 | 44.5 / 37.5 |
| Targets | 0.4 / 1.0 / 0.3 | 0.3 / 0.35 / 0.4 | 0.15 / 0.4 / 0.15 | 0.9 / 2.1 / 1.3 | | | |

The targets row is f35_lake / pad_battle / viper_traffic. Nothing in the tick changed in this build, so its per-tick differences are the cloud computer's: up to 10% between runs of the same build. The traffic and enemies column here is before Build 75, which moves most of it to C++.

**What didn't help, or was left.** Picking the plants per square instead of every 2 m (above). The worst 1% of frames, and f35_lake's stalls when the F-35 breaks parts, are step 3.

### New in Build 75

Native sim kernel: the world round you in C++ (native/BRIEF.md). Comes after Build 74. Phase F's measuring showed Jolt and the parts' nodes are only about 15 ms of pad_battle's 78 ms frame, and merging each body's welded boxes into bigger ones cut the F-35's 624 collision shapes to 620 (most of its parts are wedges, panels and moving parts), so that experiment isn't in this build. The world's AI was 9 to 13 ms of every frame instead, and that is what moved. Everything moved gives exactly the GDScript's results, to the last bit, and the GDScript stays as the yardstick.

- **The ground's heights and the lake map (`TerrainKernel`).** terrain.gd's `height_at` and `is_lake` read the same baked maps the same way in C++; everything that asks them (traffic, ground targets, birds, the forest, caves and the rest) gets the C++ answer. Aiming into the sky looked along the ground up to 10 km ahead every tick, thousands of heights a tick: `ground_hit` now walks that line in C++ too (combat.gd `_ground_hit`).
- **The traffic (`WorldKernel`).** The highway cars on their rails (traffic.gd `_drive`, `_step`, `_place_fast`), the town streets' cars (town_traffic.gd `_move`, `_place_rail`), the planes, and every car's lamps. The lamps alone were about 4 ms a frame in viper_traffic: each car's flags set and its lamps' update called every tick. Now a lamp's own update runs only when what it shows changes. Real cars (a driver) are still driven by traffic_driver.gd, and the cars' decisions and swaps stay in GDScript: the kernel calls back for them in the same order.
- **Ground targets, boats, blimps and birds.** Each one's move and place each tick, the lake's waves under the boats (`Weather.water_height` is C++ for everyone), and the ground and air target lists the guns and seekers ask for twice a tick. What a vehicle is ordered to do, its stance in the wanted system and its firing stay in GDScript, and so does picking a new spot, which draws random numbers: the kernel calls `_orders`, `_pick_goal`, `_pick_target` and the rest, and draws from the same random number generator, in the same order.
- **The cross-check** compares each of these, every tick: `tools/benchmark.gd -- <scene> 12 high cross` prints the counts, and `tools/native_match_test.gd` adds them to each run's line. Where the GDScript would call out or draw a random number, the C++ copy stops there and the two are compared up to that point. All 52 match runs pass with 0 differences (about 41 million heights, 1.3 million highway car ticks, 380,000 plane ticks, 810,000 ground target moves, 141,000 bird group moves, and every boat, blimp and lamp). Deliberate small errors in a car's acceleration, a lamp's braking, a town car's height, a tank's turn rate, a boat's draft, a blimp's roll and a bird's wing beat were each caught.

Frame times headless on the cloud computer (`tools/benchmark.gd -- <scene> 12 high`), main (Build 74) against Build 75, three runs each taken in turn. Median ms a frame, then what the profiler puts on the world's AI (traffic, town traffic and birds, which take in the ground targets, boats and blimps), ms a frame, median of the three:

| Scene | Build 74 | Build 75 | The world's AI |
|---|---:|---:|---:|
| pad_battle | 68.0 | 46.4 | 9.2 to 3.9 |
| f35_lake | 25.7 | 26.5 | 5.2 to 3.4 |
| viper_traffic | 13.2 | 10.2 | 5.0 to 3.1 |

Runs here differed by up to 3 times (viper_traffic on Build 74 took 8 to 29), so the totals are rough; the last column is the one to go by. Earlier in the day, with busier traffic, viper_traffic went from 28 to 42 ms a frame to about 17.

**What didn't help, or was left.** Merging welded boxes (above). Halving Jolt's solver steps made pad_battle slower, not faster. Nodeless parts would save about 1 ms a frame, not worth the change. Each lamp still costs about 3 microseconds in C++, mostly setting its script's properties; birds' close-up picking, the cars' decisions, a ground target's orders and the real cars' driving are still GDScript (about 1.5 ms a frame together in viper_traffic). C++ leaves the order of a function's arguments open, so two random numbers in one expression are drawn one at a time, in the GDScript's order. The tests that fail on Build 75 fail on main too: rampart_run every time, xq92_ground at random (three of four runs on main), and the traffic tests whose real cars sometimes crash when the computer is busy pass when run alone, on both.

### New in Build 74

Native sim kernel, phase E, first part: the rest of the machine systems in C++ (native/BRIEF.md). Comes after Build 73 (phase D). Before spreading the work over the cores, the GDScript round the C++ had to go: in pad_battle the C++ was only about 8 ms of a 105 ms frame, and spreading that over 8 cores saves 4 ms at most. Everything moved gives exactly the GDScript's results, to the last bit, and the GDScript stays as the yardstick.

- **The seekers' whole tick (logic.gd, `SeekKernel.run_seekers`).** Each seeker's part, whether it has been let go, its On input, keeping or choosing a target, splitting targets with the seekers already let go, the radar cue, its outputs and the homing push and spin on its body, all in one call for all the seekers. Your aim and an On input that is linked are still asked of the GDScript, in the same order.
- **The impact detectors (`SeekKernel.run_detectors`).** One in every bomb and missile, every tick.
- **The gates' inputs and outputs (`GateVM.step`).** The VM now reads the sensors', seekers' and other parts' outputs itself, as `spawner.read_output` does, runs the passes and puts the outputs that changed back in their dictionaries: a whole gate tick is one call.
- **The wings' readings (`AeroKernel.load_nodes`).** Each body read from its node, the wind at each (`Weather.native_state` hands over what `wind_at` works from) and the first low body of each craft for ground effect.
- **The stress model's loop over the bodies (`StressKernel.run_bodies`)** and **crash damage's (`StressKernel.run_crash`).** Each body's motion, its load tree (built in GDScript the first time), the speed histories and the touches with a g-proof seat. A knock to read, or a body past the safe g, goes to the GDScript (`_note_hit`, the new `_crash_body`), in order.
- **The cross-check** compares each seeker's state, outputs and pushes, each detector, the stress check's motion, ratios and counts for every body, and crash damage step by step. `tools/native_match_test.gd` prints those counts too. All 55 runs: 0 differences. A deliberate one-in-a-trillion error in a seeker's closing speed was caught.

Frame times headless on the cloud computer (`tools/benchmark.gd -- <scene> 12 high`), main (Build 73) against Build 74, three runs each taken in turn. Median ms a frame, then what the profiler puts on logic, the stress model with crash damage, and the wings and drag, ms a frame:

| Scene | Build 73 | Build 74 | Logic | Stress and crash | Wings and drag |
|---|---:|---:|---:|---:|---:|
| pad_battle | 78.7 | 72.2 | 19.5 to 11.7 | 8.3 to 5.5 | 5.3 to 3.5 |
| f35_lake | 46.6 | 40.5 | 10.0 to 6.1 | swings | 2.2 to 1.6 |
| viper_traffic | 32.2 | 35.3 | 1.4 to 1.0 | 1.7 to 1.2 | 1.3 to 0.9 |

Runs here differ by 10 to 50% (one pad_battle run of Build 74 took 129), so the totals are rough; the columns are the ones to go by. In pad_battle the scripts went from 55 to 45 ms a frame.

**What didn't help, or was left.** Spreading the machines over the cores is next, but there is less to spread than the brief hoped: the sums that could go to other cores (gate passes, wing sums, target searches, stress loads) come to about 2 ms a frame in pad_battle, which has two machines, and f35_lake has one. Everything else has to stay on the main thread, because it reads and writes nodes and the machines' dictionaries. What's left in the scripts is mostly traffic (about 13 ms a frame in pad_battle), engines and fluids, the joint settings put on each tick, buoyancy and the reload gates that are busy. f35_lake stalls for 1 to 2 seconds when the F-35 breaks parts under stress; it does on Build 73 too. Copying a dictionary whose keys are bodies that have been destroyed doesn't keep their keys (their hash changes once they are gone), so the cross-checks copy only the live bodies' entries.

### New in Build 73

Native sim kernel, phase D: damage and sensors (native/BRIEF.md). Comes after Build 72 (phase C). Two more jobs run in C++, again with exactly the GDScript's results and the GDScript kept as the yardstick.

- **The seekers' target search (logic.gd, `SeekKernel`).** `_choose_target` and `_any_in_sight`, with the distance to each target's surface and how far it is off the seeker's nose. The air and ground targets are handed over once a tick as flat arrays, and every seeker searches them in C++. In pad_battle this was the biggest single cost in logic: about 48 seekers searching every tick.
- **The stress model's loads (stress.gd, `StressKernel`).** `_check_body`'s sums: each part's own load from the body's motion, the forces put on directly, the contacts on the nearest part, and the loads handed in along the load tree with each face's stress over its limit. The forces put on directly are handed over once a check, so each body only looks up its own.
- **The match test** (`tools/native_match_test.gd`) now puts sixteen enemy vehicles round the build on the pad (supply trucks in a ring 100 m out, tanks 300 m out), so the seekers have targets to choose between, and compares every seeker search and every body's stress check: which part breaks, every face's ratio, and the counts of checks in a row past the limit. All 50 runs: 0 differences. A deliberate one-in-a-trillion error in the stress sums, and a wrong target id, were both caught.

Frame times headless on the cloud computer (`tools/benchmark.gd -- <scene> 12 high`), Build 72 (phase C) against Build 73, four runs each taken in turn (six of viper_traffic). Mean ms a frame, then what the profiler puts on logic (gates, sensors, seekers) and on the stress model with crash damage, ms a frame:

| Scene | Build 72 | Build 73 | Logic | Stress and crash damage |
|---|---:|---:|---:|---:|
| pad_battle | 117.6 | 107.0 (9% less) | 34.4 to 25.1 | 11.7 to 10.3 |
| viper_traffic | 41.4 | 45.8 | same | same |
| f35_lake | 65 and 109 | 59 and 74 | same | swings 10 to 57 on both |

The cloud computer was busier for these runs: viper_traffic went from 33 to 53 ms between runs of the same build, so its two totals are the same within that, and f35_lake swings with the stress model as before. pad_battle's logic column is the one to go by.

**What didn't help, or was left.** The stress model gains less than its sums suggest: most of its time is upkeep for each body (about 260 a frame in pad_battle, most of them a wheel or a leg of a few parts), not the loads themselves. Doing the whole check in C++, bodies and all, would be the next step there. Crash damage (`_run_crash_damage`, about 4 ms a frame in pad_battle), the impact detectors (2.5) and the sensors (1.2) stay in GDScript for now: they are per-body and per-part bookkeeping with many calls back into the game, the same shape as the stress upkeep.

### New in Build 72

Native sim kernel, phase C: the drivetrain (native/BRIEF.md). Comes after Build 71 (phase B). The joints that turn and slide now run in C++ too, in a third class, `DriveKernel`, with the same rule as before: exactly what the GDScript gives, to the last bit, with the GDScript kept as the yardstick.

- **Turning joints (spawner.gd `_run_turners`).** Motors, servos, clutches, brakes, cranks, hinges, wheels and bearings. Each machine's joints are compiled once into flat arrays (their settings, links and state), and each tick the kernel measures every joint from its bodies' nodes, works out what its motor should do, and puts the joint settings, wakes and outputs on in the order the GDScript does. A link to another joint's output reads this tick's value, as before.
- **Sliding joints (`_run_sliders`).** Pistons, solenoids, springs (and their drawn coils), load cells and fluid cylinders. A cylinder still asks engines.gd for its push, called from C++ in the same order.
- **Reload gates and solid rockets (`_run_gate`, engines.gd `_run_rocket`).** The kernel does the tick of every gate that is loaded with Release off and every rocket that is unlit with Ignite off, which is nearly all of them nearly all the time. The first one that has something to do (a release, a reload, an ignition), and every one after it that tick, goes to the GDScript, in order.
- **Buoyancy.** With no tsunami, a body higher than the highest the waves can reach skips the wave sums. That is the answer the sums would give, so nothing changes (Weather.wave_reach). This one is GDScript, so it helps with the kernel off too.
- **The kernel's state.** While it runs, each joint's angle, speed and setpoints live in the kernel and go back into the joint dictionaries whenever something reads them: `spawner.turners()` and the new `spawner.sliders()` (the inspector, the test stand and the tests use these), the cross-check, or the switch going off.
- **Sine, cosine, exp and atan2** in the C++ now go through Godot's own functions, so the Windows DLL gets the same bits as the GDScript there, whatever C library it was built with.
- **The cross-check** compares every joint setting, wake, force and coil placement in order, every output and every joint's state. `tools/native_match_test.gd` now also breaks a quarter of the turning joints halfway. All 50 runs: 1448 ticks each, 0 differences, with tens of thousands of waiting gates and rockets compared as well. A deliberate one-in-a-trillion error in a piston's speed was caught.

Frame times headless on the cloud computer (`tools/benchmark.gd -- <scene> 12 high`), main (Build 69) against Build 71 (phase B) and Build 72, two runs each (seven of f35_lake for Builds 71 and 72), taken in turn in one session. Mean ms a frame, then what the profiler puts on each job, ms a frame: 
| Scene | Main (Build 69) | Build 71 | Build 72 | Drivetrain | Buoyancy | Gates, rockets, thrusters |
|---|---:|---:|---:|---:|---:|---:|
| pad_battle | 116.8 | 119.4 | 93.7 (22% less than 71) | 16.5 to 4.3 | 4.0 to 1.6 | 7.8 to 4.8 |
| viper_traffic | 39.6 | 31.4 | 27.5 (12% less) | 3.6 to 1.0 | same | same |
| f35_lake | 69.8 | 52 to 92 | 52 to 87 | 4.4 to 1.3 | same | same |

The last three columns are Build 71 to Build 72. In f35_lake the stress model swings from 4 to 41 ms a frame from one run to the next on both builds (the flight differs a little with the frame timing), and that swamps the 3 ms the drivetrain saves, so the total there says little either way.

**What didn't help, or was left.** Gears, belts and racks (`_run_gears`) stay in GDScript: each push changes the speeds the next gear pair reads from the physics server, so the kernel would have to call the server pair by pair anyway, and they cost under 0.5 ms a frame. Thrusters and gyros stay too, at about 0.2 ms a frame each. Working out every reload gate and rocket in C++, the busy ones too, would have meant porting the payload code (new bodies, flames, smoke); the busy ones are a few ticks in thousands, so they go back to the GDScript.

### New in Build 71

Native sim kernel, phase B: the foundations (native/BRIEF.md). Comes after Build 70 (phase A, PR #88). Three of the physics tick's jobs now run in C++, in a GDExtension in `native/`. They give exactly what the GDScript gives, to the last bit, and the GDScript stays as the yardstick.

- **The extension.** `native/` holds the C++ (`native/src`) and the built libraries for Linux and Windows (`native/bin`), so you need no compiler. `tools/build_native.sh` rebuilds both (scons, g++, MinGW, and godot-cpp, which it fetches). The Windows DLL needs only KERNEL32 and msvcrt. **It hasn't been run on Windows yet**: open the project once in the editor so Godot picks up `native/iw_native.gdextension`, then try `godot --path . -s tools/native_match_test.gd -- 6` on your PC.
- **The switch (scripts/native.gd).** This is the one place that checks for the library. Settings > Game > "Native physics kernel" is on by default when the library is there. Off, or with no library, everything runs the GDScript way, exactly as before; no GDScript names a native class where the parser would see it.
- **The gates (logic.gd, `GateVM`).** The compiled gate program (Build 59's registers) runs in C++. While it runs, the gates' memories (latches, timers, PWM and PID) live in the VM and go back to the `_state` dictionaries before anything reads or changes them: the cross-check, a teleport, a part destroyed or added, the old path.
- **The wings and body drag (spawner.gd, `AeroKernel`).** These are `_run_aero` and `_run_body_drag`, with ground effect (the crafts, their level panels, spans and flatness; only the surface heights under each low craft are read in GDScript), the wind at each body, and each panel's force for the stress model. Each body's state is read from its node, not the physics server: a node can trail its body by a tick (one just made or just gone to sleep), and the GDScript reads the node. The forces go on through the physics server in the same order as before. Dropped bombs and missiles keep the GDScript drag, and a body held on the test stand keeps the GDScript way altogether (its readings add up every force in order).
- **The cross-check.** `Native.cross_check` runs both ways every tick: the kernel works its forces out without putting them on, then the GDScript runs as always, and every body's push and twist, every panel's force, every drag push and the bodies it woke are compared. The gates use `Logic.cross_check` as before (old way against native).
- **tools/native_match_test.gd.** Every save in `saves/` is driven on the pad, flown from 900 m at 160 m/s if anything on it flies, and the Skimmer, Dart, F-35, Super Mustang and B-2 also go 12 m over the lake (ground effect). Each runs 6 s with scripted stick, triggers and buttons, and halfway a sixth of the gates and a fifth of the panels are destroyed. All 50 runs: 1448 ticks each, 0 gate and 0 air differences. A deliberate one-in-a-trillion error in the wing sums was caught, so the test does see small differences.

Frame times headless on the cloud computer (`tools/benchmark.gd -- <scene> 12 high`), main (Build 68) against Build 71, three runs each, taken in turn in one session. Mean ms a frame, then what the profiler puts on the wings and drag and on logic (gates, sensors, seekers), ms a frame:

| Scene | Main (Build 68) | Build 71 | Wings and drag | Logic |
|---|---:|---:|---:|---:|
| f35_lake | 71.7 | 57.9 (19% less) | 11.2 to 2.1 | 12.2 to 8.4 |
| viper_traffic | 45.8 | 41.2 | 3.4 to 1.6 | 2.0 to 1.6 |
| pad_battle | 143.6 | 131.9 | 10.4 to 5.6 | 33.0 to 27.7 |

Runs here differ by about 10%, so look at the wings and logic columns more than the totals. What's left of "logic" in pad_battle is mostly the seekers and sensors (phase D), and the drivetrain and Jolt are untouched until phases C and F.

**What didn't help.** Reading the bodies from the physics server, as the prototype did, isn't exact: a missile just let go, or a body that has just gone to sleep, has a node one tick behind its body, and that was enough for a difference. Reading the nodes costs about 0.1 ms a tick for the F-35's 36 bodies. Ground effect done in GDScript cost 0.65 ms a tick low over the lake, more than all the rest of the wings, so it moved into the kernel too.

### New in Build 70

Native sim kernel, phase A: the quick wins in GDScript (native/BRIEF.md, on the native-kernel-prototype branch). No native code yet. Nothing here changes the physics of your own build; the real traffic cars steer a little less often.

- **Hold the frame rate under load (Settings > Game, off by default).** Up to 8 physics steps can run in one frame to catch up with real time. When a frame runs long, the next one runs more steps and takes longer still, so a heavy scene falls off a cliff. With this on, at most 5 steps run a frame: the world slows down a little for a moment instead (settings.gd, `hold_frame_rate`). Try it in the heavy scenes on your PC.
- **Flight HUD at 30 a second (flight_hud.gd).** Its readings walk every part of the build, which cost 3.1 ms a frame in the F-35. They're now taken, and the HUD redrawn, at most 30 times a second; the time left over carries into the next slot, so 45 fps still refreshes 30 times and not 22. Sitting down or changing builds refreshes it at once.
- **Plants only picked again after the eye moves (plants.gd).** Which squares of plants are wanted was worked out every frame (2.3 ms in f35_lake). Now it's worked out again only once the camera has moved 2 m, or the grass setting or the reach changed (flying high); in between, the squares still to build go on being built one a frame, nearest first.
- **Tests.** `flight_hud_test.gd` counts the refreshes (at most 30 a second); `plants_test.gd` checks a 1 m move picks nothing again and a 60 m move builds every square wanted there and no other; `graphics_test.gd` checks the switch sets 5 steps and back to 8.
- **Real traffic cars steer 60 times a second (traffic.gd, town_traffic.gd).** The highway and town cars that are real builds had their drivers (traffic_driver.gd, town_driver.gd) steer and work the pedals every physics tick. Now each does it every 4th tick, staggered across the cars, with the time since; the cars' motors, brakes and springs still run every tick on what the driver last set. In viper_traffic the highway cars went from 4.6 to 3.7 ms a frame and town traffic from 4.1 to 3.6 (three runs each). They keep their lanes as well as before (0.16 m out on average in `traffic_test near`, the same as main). The enemy jets and ground targets are left as they are: they cost about 0.02 ms a tick here, and their moving is part of their deciding.

Frame times headless on the cloud computer (`tools/benchmark.gd -- <scene> 12 high`, mean ms a frame; main measured twice, in this session and earlier, to show the noise):

| Scene | Main (Build 68) | Build 70 | Build 70, holding the frame rate |
|---|---:|---:|---:|
| f35_lake | 71.9 (77.9) | 66.2 | 42.5 (5 steps a frame) |
| viper_traffic | 51.9 (49.8) | 46.3 | 34.0 (4.8 steps a frame) |
| pad_battle | 143.1 (149.5) | 117.8 | 90.5 (5 steps a frame) |

viper_traffic again after the traffic change, three runs each, main against Build 70: 46.0 against 42.4 ms a frame on average.

Runs here differ by about 10%, so the HUD and plants fixes show as a few ms at best; pad_battle's drop is mostly noise in the gates (Build 70 doesn't touch them). Holding the frame rate gives a higher frame rate by running fewer steps a frame: the world runs at about 5/8 speed while a scene is that heavy.

### New in Build 69

Getting into the Rampart, and its controls in one table. Built on main (Build 68).

- **A way in.** In Build 68 the seat sat deep in a closed armoured cab, more than 2.5 m from anywhere you could stand, so on foot Y found no seat to sit in, and the Rampart's controller binds (which only work from the seat) never came on. Now there is a ladder up the front of the right front fender and a doorway in the right side of the cab, just ahead of the seat, with a doorstep level with the fender and a ramp down inside. Park it as a car, climb the ladder, walk back along the fender, step in, and press Y (E) beside the seat. View stands you up on the seat; walk out the same way.
- **Armour.** The doorway is 1 m wide and 1.9 m tall. Its nearest edge is about 2.8 m from the seat, so a round straight through it passes ahead of you, and the left side of the cab stays closed.
- **The controls,** below. They were in the Build 68 notes, which a later merge left out of this file; those notes are back too.
- **Test.** `rampart_test.gd board`: stands up from the seat with the pad's View button, walks out the door, along the fender, down and back up the ladder, in at the door, and sits with the pad's Y button.
- **Cost.** 6 parts more: 1,263, 701 of them logic.

#### Rampart controls

Sit in the seat first (Y on foot, beside it). As a car:

| Controller | Keyboard / mouse | |
| --- | --- | --- |
| RT | W | Drive |
| LT | S | Brake; held at a stop, back up |
| Left stick | A D | Steer |
| RB (held) | Shift | Jets: a boost |
| Y / Triangle | T | Stand up into the mech (and lay it back down) |
| A / Cross | Left mouse button | The hood's machine guns |
| B / Circle | F | Smoke all round |

On foot, as the mech:

| Controller | Keyboard / mouse | |
| --- | --- | --- |
| Left stick | W S A D | Walk; the stick turns it |
| RB (held) | Shift | Rocket run |
| LB (held) | C | Jump: straight up, or with the stick forward a long jump |
| A / Cross | Left mouse button | All 12 machine guns and the 2 heavy cannons |
| LT (held) | Q | Raise the arms to your aim |
| RT, arms up | Right mouse button | Fist missiles |
| X / Square (held) | R | Chest barrage, rippled |
| D-pad down | V | Chest barrage, all 24 at once |
| D-pad up | G | Anti-air barrage |
| B / Circle | F | Smoke all round |
| Y / Triangle | T | Lie back down as a car |
| View | Space | Stand up from the seat |

### New in Build 68

The Rampart: a giant sports car that stands up into a combat mech. An original design (its own name, shape and colours: cobalt blue, gunmetal armour, copper trim, amber eyes), built by `tools/make_rampart.py` into `saves/Rampart.json`. Load it from the saved builds. Built on main (Build 66); Build 67 is the ground effect PR (#83), and nothing here touches the wing or lift code, so either can merge first.

- **The car.** About 32 m long, 14 m wide (four highway lanes) and 9.6 m tall, 573 t, all cobalt-titanium armour. Four hub motors, front-wheel steering that eases off with speed, about 100 km/h in 12 s on the wheels alone; RB (Shift) lights the eight jets for a boost. RT (W) drives, the left stick (A, D) steers, LT (S) brakes and, held at a stop, backs it up. It is heavy, and its brakes are the motors' own (the strongest a motor or a brake part can be): from 100 km/h it takes about 18 s to stop, so stand it up or let go of the throttle early.
- **Standing up.** Y (T) folds the feet down and swings the whole machine up onto them over 14 s, nose first, so it faces the way the car was going; the head is 30 m up. Y again lays it back down on its wheels. The seat turns as it goes, so you sit upright either way.
- **On foot.** The left stick walks it (about 19 km/h; the stick turns it). RB (Shift) held is the rocket run: the jets hold it 7 m up and the stick leans it into a skim at up to 150 km/h; let go and it leans back on its jets until it is down to a walk. LB (C) held is the jump: straight up (over 50 m), or with the stick forward a long jump (over 200 m). Coming down, the jets set it on its feet at a walking pace.
- **Weapons.** A (left mouse): 12 machine guns (4 on the hood, 4 on the forearms, 4 on the knees) and 2 heavy cannons on the forearms; as a car only the hood guns. D-pad up (G): the anti-air barrage, 24 missiles from the two shoulder racks, rippled out 8 a second, that climb away and then turn onto aircraft out to 15 km (one MiG-29 went down 12 s after the first missile left). X (R) held: the chest barrage, 8 a second from 24 tubes; D-pad down (V) lets all 24 go at once. They find ground targets ahead of it on their own. LT (Q) held raises the arms to your aim; RT (right mouse) with the arms up fires the fist missiles, 4 a fist. B (F): smoke all round. The racks reload (anti-air every 5 s, chest 4 s, fists 2 s) and never run dry. The chest fires only with the arms down, and every missile flies clear of it before it steers, so none turns back into it.
- **Armour.** The cab is an armoured tub with armoured glass and the seat sits deep in it, so a cannon round bursting on the outside doesn't reach you. The warheads are cobalt-titanium too, so a blast close by doesn't set off the missiles still on its racks.
- **Two new things for every build.** The **Gyro stabiliser** (Mechanical): a torque on its own body that holds a pitch and roll you give it and turns at a yaw rate you give it, with Max torque, Stiffness and Damping settings; it is what keeps the Rampart upright on two legs and does the standing up. The **Countermeasures** part has a third kind, **Smoke**: each shell lets go a flare and a chaff cloud in a thick cloud of grey smoke.
- **Tests: tools/rampart_test.gd.** bodies, drive, change, walk, jump, raid (outside the military base with the wanted system on: in over the fence on its jets, guns and missiles into the base, out again) and planes (a MiG-29 coming for it). In the raid it took down the headquarters, a barracks and a hangar, knocked out 9 of the base's vehicles and 2 jets, and got 1.9 km away having lost 7% of its parts, with you at 65% health at the worst. Pictures: `tools/shots/rampart.gd`.
- **Cost.** 1,257 parts, 701 of them logic (the 56 missiles bring their own seekers and fuses): see the PR for what it costs a physics tick.

### New in Build 67

The graphics overhaul's package 7: performance. Built on Build 66, the last of the overhaul already merged. Nothing here changes how anything looks. Measured first, then the biggest cost fixed: the town on Medium now draws in a little over half the time it did.

- **Plants draw one shape each (plants.gd).** The biggest cost the measuring found: in the town on Medium the native plants were 55% of each frame, nearly all of it the bunchgrasses within 40 m. Each species' mesh holds its three shapes, and every plant drew all three and hid two, so a close plant cost three times the points it showed (and a bunchgrass is 2,000 to 3,500 points). Now each species' mesh is split by shape when the game starts and each plant draws its own: a third of the points, the same plants in the same places. Town on Medium 2.8 s to 1.6 s a frame in software (44% faster), High 40%, Ultra 19%; over the forest 17% on Medium, within the noise on High and Ultra.
- **Occlusion culling (towns.gd, caves.gd).** Every town building at least 5 m tall is also a hidden box that hides what is behind it (an occluder, set a little inside the walls), and each cave's rock hides the world outside it. Godot skips drawing what they hide. Project setting `rendering/occlusion_culling/use_occlusion_culling` is on.
- **Draw ranges (view_distance.gd).** Any hand-made mesh that had no draw range gets one from its size (250 times its size, 500 m to 8 km), fading out over the last 10%, scaled by Settings > Display > View distance. Terrain and things that must always show are left alone. There are no imported meshes to give LODs: everything is built in code, and the only baked meshes, the plants', now draw a third of what they did (above) and turn into crossed cards past 25 m as before.
- **Shadows.** Lamps that cast shadows were already capped at 4 (daylight.gd), and grass, clutter, plants under a metre, effects and spent cases cast none.
- **No first-time hitches (vfx.gd).** On the title screen every effect plays once out of sight, so its shader is ready before the first shot, blast or rain shower.
- **Which renderer.** The F3 overlay now says which graphics driver and card the game is drawing with, and the benchmark puts them in its result. project.godot sets no driver, so on Windows the game runs on Vulkan, Godot's default for a project that doesn't choose.
- **Tools.** `tools/performance_test.gd` checks the occluders, the ranges and the warm-up; `tools/wear_cost.gd` times the part shader's wear on a wall of 2,000 parts.

**What things cost, and the presets.** Measured on the cloud computer, which has no graphics card: Mesa's software Vulkan draws at 1920×1080 on the CPU, so these only compare settings with each other, and runs differ by about 5%. `BENCH_SET="key=value,..."` now changes settings on top of a preset in `tools/benchmark.gd`, which is how each was tried alone.

- **In the town on Medium**, each switched off alone: grass and plants 66% of the frame before the fix above, shadows 9%; render scale 85 to 70, glow, haze, tree distance, texture quality, reflections and SSAO each within the noise.
- **In the battle on High**, the effects: Medium effects save 11%, Low effects 26%. That's the switch if a fight feels heavy.
- **FSR 2 at 77% against native on Ultra:** 17% faster in the battle, 2% in the town, 28% over the forest. At 1080p it's visibly softer: the grass blades blur and the build pad's fine grid lines go. So Ultra keeps native with 4x MSAA, and FSR 2 stays a choice under Display (at 1440p or 4K it would be the better trade). With no saving taken, nothing moves to SDFGI or the clouds.
- **Wear on a 2,000-part wall:** light +1.2%, heavy nothing measurable, against the 10% allowed.
- **The presets stay as they were.** With the plant fix every step costs clearly more than the one below it in all three scenes, Low is unchanged, and the biggest cost left (effects in a battle) already has its own setting.

Median frame time, Build 67 against Build 66 (software, three scenes, `tools/benchmark.gd -- <scene> 0.6 <preset>`, `BENCH_WARM=0.7`):

| Scene | Low | Medium | High | Ultra |
|---|---:|---:|---:|---:|
| pad_battle | 746 ms, was 704 | 2593 ms, was 2585 | 5719 ms, was 5965 | 13549 ms, was 13259 |
| town_traffic | 419 ms, was 409 | 1587 ms, was 2836 | 2072 ms, was 3530 | 5698 ms, was 6702 |
| jet_forest | 686 ms, was 752 | 1852 ms, was 2078 | 3600 ms, was 3454 | 9962 ms, was 10363 |

**Vulkan or Direct3D 12 on Windows:** not measurable here. The game uses Vulkan (no driver is set, and Godot's default is Vulkan). To compare on your PC: `godot --path . --rendering-driver d3d12 -s tools/benchmark.gd -- town_traffic 30 high`, then the same with `vulkan`; F3 shows which one is running. If Direct3D 12 is faster on the 3070 Ti, set `rendering/rendering_device/driver.windows="d3d12"` in project.godot.

### New in Build 66

The graphics overhaul's package 5: the camera and finishing. Built on Build 65 (the effects): merge #72, #74, #75, #76, #77 and #80 first. Every part is subtle by default and has its own switch; Low has none of them, so it looks and runs as before.

- **Colour grading (scripts/camera_fx.gd).** A 3D lookup table on the Environment's colour correction: one gentle grade for the game (a touch more contrast, shadows a shade cooler, highlights a shade warmer; no colour moves more than about 4%). Medium and up. Settings > Display > Colour grade.
- **Photo mode.** The F key's filters are now grades on the picture itself, on top of the game's grade, so they are in the saved photo: no filter, warm, cool, film (new), black and white, sepia and vivid. The old filter's dark corners are gone. Depth of field focuses on whatever is in the middle of the viewfinder; [ and ] set how much it blurs (none to strong).
- **Depth of field in play.** Only a light far blur when you are more than 120 m above the ground and looking across, starting at least 1.5 km off, so the build you drive is never blurred. High and Ultra.
- **Motion blur (scripts/motion_blur.gd, shaders/motion_blur.glsl).** Godot has none, so this is a compositor effect from the renderer's motion vectors. It blurs only what moves on the screen by itself (a jet going past, a spinning rotor or wheel), taking the camera's own movement out, capped at 28 pixels at 1080p; it is off in menus and while building, and never touches the HUD. Ultra.
- **Heat haze (shaders/heat_haze.gdshader).** The picture shimmers behind jet and rocket exhausts and over the volcano's lava (within 6 km). High and Ultra.
- **Sun glare (shaders/sun_glare.gdshader).** A soft glow, a faint streak and four faint lens ghosts when you look near the sun, dimmed by cloud and gone when a hill is in the way. Medium and up.
- **Camera feel.** Blasts near you shake the camera (more the bigger and nearer; nothing from a blast 2 km off), a cannon kicks it when you are on its build, and hard landings and the Wolf's footfalls thump it. Settings > Display > Camera shake, 0 to 100% (50% by default; the volcano's earthquakes are as before at 50%). It turns only the picture: the camera itself, and so where you aim and walk, stays put, and it never moves anything in the world.
- **Left out, as asked:** film grain, chromatic aberration and heavy vignette.
- **Settings.** New switches Colour grade, Heat haze and Sun glare, and the Camera shake slider; Depth of field and Motion blur are now drawn. Presets: Low none; Medium grade and glare; High also haze and the far blur; Ultra also motion blur. A settings file from an earlier build still on its preset gets these; one changed by hand keeps its look. Auto quality drops heat haze right after depth of field. Costs: grade and glare nearly nothing; haze one screen read where it shows; motion blur one full-screen pass of 12 samples (Ultra only).

### New in Build 65

The graphics overhaul's package 6: effects. Built on Build 64 (the native plants): merge #72, #74, #75, #76 and #77 first. Effects are only looks: nothing here touches the physics, the damage or anything the tests measure.

- **One home for every effect (scripts/vfx.gd).** The fire, smoke, fireballs, missile trails, tracers, flashes and dust that were made in `combat.gd`, `fire_fx.gd`, `damage_fx.gd` and `enemy_fire.gd` are made here now (`fire_fx.gd` is gone). Each kind of short effect has a pool of emitters, so a salvo of thirty missiles reuses nodes instead of making new ones, with a cap per Settings > Display > Effects level.
- **Guns.** A flash sized by the bore, a puff of smoke, a spent case thrown out to the side of a machine gun, and a short light. The tracers are as before.
- **Hits, by what they hit.** Sparks off metal (with the Build 62 hole), splinters off wood, dirt and bits of grass flung up from the ground, a splash on the lake, grey chips off anything else.
- **Explosions.** A burst of flame in place of the old glowing ball, a bright light for a moment, a ring running out over the ground, bits of earth thrown out, a column of smoke rising after, and a scorched crater on the ground that stays (the oldest goes past the cap). Effects Low keeps the ball.
- **Rockets and jets.** A burning solid rocket leaves a white smoke trail that widens and drifts with the wind for 5 to 9 s, and stays in the air after it burns out; missiles' trails do the same. A jet at full throttle grows an afterburner cone with shock diamonds, and above 8,000 m leaves a contrail that widens behind it. Damaged engines smoke as before. Heat haze is part of package 5.
- **Dust, spray and tyre marks.** Wheels rolling on dirt and grass raise dust, on the lake or a wet road spray; a wheel sliding on a road leaves a tyre mark that fades over a minute. Anything that lands hard, a Wolf's paw or a plane's wheels, kicks up a puff; a rotor turning fast near the ground blows a ring of dust or spray under it.
- **Weather.** Splashes on the ground round you in the rain, ash falling near the volcano while it erupts, and in a snowstorm flakes blown past the screen.
- **Lit properly.** On Medium and up, smoke, dust and spray are soft round puffs lit by the sun (they were plain squares), fading where they meet the ground on Medium and up and taking shadows on High and Ultra. Fire, flashes, sparks and afterburners glow past white, so they feed the bloom.
- **Settings.** Effects Low (the Low preset) has none of the new effects and puts back exactly the old look (smoke, fire and rocket trails as they were), so it also runs as before. Medium and High have them all, High with twice as many at once and trails of 9 s. Every pooled effect together stays inside a particle budget per level (6,000 on Medium, 12,000 on High), and lights at once are capped (6, 12). Auto quality turns effects to Medium early and to Low with the grass. No new setting.

### New in Build 64

The graphics overhaul's package 4b: the native plants of the Flathead. Built on Build 63 (PR #76): merge #72, #74, #75 and #76 first. Low looks and runs as before.

- **45 native species (scripts/plants.gd, shaders/plant.gdshader).** The grasses, wildflowers, ferns and shrubs that really grow round Kalispell and Flathead Lake, in six communities placed by the same lie of the land the trees use (height, slope, which way it faces, how wooded it is, nearness to the lake): valley bunchgrass prairie, the dry forest edge on warm slopes, the moist cedar-hemlock forest on shaded ones, subalpine forest and meadow, the lakeshore, and wet meadow on low flat ground by the lake. Old burns fill with fireweed and avalanche paths with Sitka alder. Flowers grow in drifts and shrubs in clumps, from a slow noise per species, and no species is more than about 40% of a patch but rough fescue on the prairie. Nothing grows on roads, the pads or the lake.
- **Seasons.** Each species greens up later the higher it grows, flowers in its own window (balsamroot, pasqueflower and camas in spring, lupine and geranium in early summer, fireweed and paintbrush in midsummer), sets berries and seed heads, and turns in autumn (huckleberry and menziesia red, fireweed crimson). The valley bunchgrasses cure to gold by midsummer and some green again in autumn. In winter the shrubs go bare, dogwood keeps its red stems and snowberry its white berries, and everything small is under the snow. Glacier lilies come out only as the snow line climbs past them, and beargrass blooms in mass every few years.
- **Settings.** The plants follow Settings > Display > Ground > Grass: Off (Low) none; Short (Medium) the grasses to 40 m and the shrubs over a metre to 80 m; Medium (High) and Long (Ultra) everything, small plants to 40 m and shrubs to 120 m and 150 m. Within 25 m each plant is its full mesh (one of three shapes); further off, crossed cards. Where they grow on High and Ultra, the plain grass blades of Build 63 thin to half. Shrubs over a metre are solid to the character where they're drawn, so you walk round them; builds, cars and planes pass through, so nothing you drive or fly changes. No plants grow on roads, in towns or in the water. No new setting: nothing to move in old settings files.
- **Made from scratch (tools/make_plants.py, tools/plants/catalog.json).** One catalog holds every species' kind, height, colours, bloom and fruit months, autumn colour, winter habit and share in each community; `python3 tools/make_plants.py` builds every mesh (`plants/meshes/`) and paints the leaf and petal atlas (`textures/plants/atlas.png`). Heights and bloom months are approximate field-guide values from the brief; I couldn't check them against the Montana Field Guide from here.

What it costs: not measured on a graphics card yet. Within 25 m the plants are a few hundred triangles each and there are about 0.9 a square metre at the thickest, so High and Ultra draw a few hundred thousand more triangles near you; past 25 m each plant is two cards. Building a 32 m square takes about 8 ms, one a frame. The software frame times are in the PR.

The species and where each grows:

| Plant | Kind | Height | Where it grows (most first) | Flowers |
|---|---|---|---|---|
| Rough fescue (*Festuca campestris*) | bunchgrass | 0.4 to 0.9 m | prairie, dry forest, subalpine | early Jun to mid Jul |
| Idaho fescue (*Festuca idahoensis*) | bunchgrass | 0.3 to 0.6 m | prairie, dry forest | early Jun to early Jul |
| Bluebunch wheatgrass (*Pseudoroegneria spicata*) | bunchgrass | 0.5 to 1 m | prairie, dry forest | early Jun to mid Jul |
| Prairie Junegrass (*Koeleria macrantha*) | bunchgrass | 0.2 to 0.5 m | prairie | late May to early Jul |
| Needle-and-thread (*Hesperostipa comata*) | bunchgrass | 0.3 to 0.6 m | prairie | late May to early Jul |
| Geyer's sedge (*Carex geyeri*) | sedge | 0.2 to 0.4 m | dry forest, moist forest | early May to early Jun |
| Arrowleaf balsamroot (*Balsamorhiza sagittata*) | wildflower | 0.6 to 0.9 m | dry forest, prairie | late Apr to early Jun |
| Sticky geranium (*Geranium viscosissimum*) | wildflower | 0.3 to 0.6 m | prairie, dry forest | late May to mid Jul |
| Prairie smoke (*Geum triflorum*) | wildflower | 0.2 to 0.4 m | prairie | late Apr to early Jun |
| Silky lupine (*Lupinus sericeus*) | wildflower | 0.3 to 0.6 m | prairie, dry forest | late May to early Jul |
| Blanketflower (*Gaillardia aristata*) | wildflower | 0.3 to 0.6 m | prairie | early Jun to early Sep |
| Common yarrow (*Achillea millefolium*) | wildflower | 0.2 to 0.6 m | prairie, dry forest, subalpine, lakeshore | early Jun to late Aug |
| Bitterroot (*Lewisia rediviva*) | wildflower | 0.03 to 0.06 m | prairie | early May to mid Jun |
| Pasqueflower (*Pulsatilla patens*) | wildflower | 0.1 to 0.3 m | prairie | early Apr to early May |
| Harebell (*Campanula rotundifolia*) | wildflower | 0.1 to 0.4 m | prairie, subalpine | mid Jun to early Sep |
| Lewis flax (*Linum lewisii*) | wildflower | 0.3 to 0.6 m | prairie | late May to late Jul |
| Western blue iris (*Iris missouriensis*) | wildflower | 0.3 to 0.6 m | wet meadow | early May to mid Jun |
| Common camas (*Camassia quamash*) | wildflower | 0.3 to 0.6 m | wet meadow | early May to early Jun |
| Nodding onion (*Allium cernuum*) | wildflower | 0.2 to 0.5 m | lakeshore, prairie | mid Jun to early Aug |
| Fireweed (*Chamerion angustifolium*) | wildflower | 0.6 to 1.5 m | old burns, subalpine, moist forest | late Jun to late Aug |
| Pearly everlasting (*Anaphalis margaritacea*) | wildflower | 0.3 to 0.6 m | old burns, dry forest, subalpine | early Jul to early Sep |
| Indian paintbrush (*Castilleja spp.*) | wildflower | 0.2 to 0.5 m | subalpine, prairie | early Jun to mid Aug |
| Glacier lily (*Erythronium grandiflorum*) | wildflower | 0.15 to 0.3 m | subalpine | mid May to mid Jul |
| Beargrass (*Xerophyllum tenax*) | wildflower | 0.5 to 1.5 m | subalpine, dry forest | mid Jun to early Aug |
| Queen's cup (*Clintonia uniflora*) | wildflower | 0.1 to 0.2 m | moist forest | late May to early Jul |
| Subalpine daisy (*Erigeron peregrinus*) | wildflower | 0.2 to 0.6 m | subalpine | early Jul to late Aug |
| Lady fern (*Athyrium filix-femina*) | fern | 0.5 to 1 m | moist forest, lakeshore |  |
| Kinnikinnick (*Arctostaphylos uva-ursi*) | groundcover | 0.05 to 0.15 m | dry forest, prairie | early May to early Jun |
| Oregon grape (*Mahonia repens*) | groundcover | 0.1 to 0.3 m | dry forest, moist forest | late Apr to late May |
| Common snowberry (*Symphoricarpos albus*) | shrub | 0.6 to 1.5 m | moist forest, dry forest, lakeshore | early Jun to mid Jul |
| Ninebark (*Physocarpus malvaceus*) | shrub | 1 to 2 m | dry forest | early Jun to early Jul |
| Woods' rose (*Rosa woodsii*) | shrub | 0.5 to 1.5 m | lakeshore, dry forest, prairie | early Jun to early Jul |
| White spirea (*Spiraea betulifolia*) | shrub | 0.3 to 0.8 m | moist forest, dry forest | early Jun to late Jul |
| Shrubby cinquefoil (*Dasiphora fruticosa*) | shrub | 0.3 to 1 m | subalpine, prairie | early Jun to early Sep |
| Thinleaf huckleberry (*Vaccinium membranaceum*) | shrub | 0.5 to 1.5 m | subalpine, moist forest | mid May to mid Jun |
| Thimbleberry (*Rubus parviflorus*) | shrub | 0.5 to 2 m | moist forest, old burns, lakeshore | early Jun to mid Jul |
| Sitka alder (*Alnus viridis*) | tall shrub | 1 to 3 m | avalanche paths, subalpine | mid May to early Jun |
| Rusty menziesia (*Menziesia ferruginea*) | shrub | 1 to 2 m | subalpine, moist forest | early Jun to early Jul |
| Pink mountain heath (*Phyllodoce empetriformis*) | dwarf shrub | 0.1 to 0.3 m | subalpine | late Jun to early Aug |
| Red-osier dogwood (*Cornus sericea*) | shrub | 1 to 3 m | lakeshore, wet meadow | late May to early Jul |
| Drummond's and sandbar willow (*Salix spp.*) | shrub | 1 to 4 m | lakeshore, wet meadow | mid Apr to mid May |
| Thinleaf alder (*Alnus incana*) | tall shrub | 2 to 5 m | lakeshore | early Apr to early May |
| Chokecherry (*Prunus virginiana*) | shrub | 1 to 4 m | lakeshore, dry forest | early May to late May |
| Cattail (*Typha latifolia*) | marsh | 1 to 2.5 m | wet meadow | mid Jun to early Aug |
| Swordleaf rush (*Juncus ensifolius*) | rush | 0.2 to 0.5 m | wet meadow, lakeshore | mid Jun to mid Aug |

### New in Build 63

The graphics overhaul's fourth package: ground, grass, trees and water. Built on Build 62 (PR #75): merge #72, #74 and #75 first. Low looks and runs as before; Medium, High and Ultra change.

- **Grass (scripts/grass.gd, shaders/grass.gdshader).** Blades near you: Medium to 40 m, High 80 m, Ultra 150 m (Settings > Display > Ground > Grass). The ground round the camera is cut into 16 m squares, built as you come near and freed behind you; every square shares one field of blades laid out once, so a square costs one node. Each blade finds its own ground in the shader from the same height pictures the ground is drawn from, so it never floats or sinks, and folds away where nothing grows: roads, gravel, the pads and runways, water and beaches, cliffs, bare rock above the tree line, and snow. Under the trees most fold away. Blades sway with the weather's wind, turn gold in autumn, dull in winter and fresh in spring, shrink into the ground at the end of their range, and catch shadows without casting any. None more than a few hundred metres up, where they're too small to see.
- **Clutter (shaders/clutter.gdshader):** stones, more on stony slopes and above the tree line; wildflowers in open meadow in spring and summer; ferns and the odd fallen log under the trees. In the same squares, sparser.
- **Trees sway (shaders/tree_crown.gdshader):** trunks lean and sway with the wind, crowns flutter, more in a storm, from the weather's wind (`tree_wind`). Not with effects on Low.
- **The ground close up (shaders/terrain.gdshader, textures/ground/):** within 150 m, on Medium textures and up, the ground gets real patterns for grass, earth, rock and sand, blended by height so stones poke through the earth, with rock laid on cliffs from the side so it doesn't stretch, and two sizes mixed by a broad noise so no repeat shows. Drawn by `tools/make_textures.py --ground`. The ground's colours and everything past 150 m are exactly as before. The ground's height lookups moved to `shaders/terrain_lookup.gdshaderinc`, shared with the grass.
- **The lake (shaders/water_detail.gdshader, water.gdshaderinc):** with effects on Medium and up you see the bed and anything sunk through the water, bent by the ripples and coloured by how much water the light crosses (clear green-blue in the shallows, deep blue further out); light plays on the bed in the shallows; rain makes rings; calm water is glassier, so the sun glints off the swells. The wave heights are untouched, so boats still ride what is drawn. Low draws the lake as before.
- **Old settings move on.** A Build 62 file still on Medium, High or Ultra gets the grass; anything you changed keeps what it had (settings.gd, `BEFORE`).
- **Auto quality** takes the grass in to 40 m early on, as before, and now switches it off after "view distance 75%", so a slow computer loses it before shadows and textures.

What it costs: not measured on a graphics card yet, since the cloud computer has none. The grass is the biggest new cost, so Long (150 m) is on Ultra only; tree sway is a few sums per vertex; the close-up ground reads two more pictures per pixel near you; the detailed lake copies the screen once a frame. The software frame times are in the PR, and the GPU readout (F3) shows the real cost on your PC.

### New in Build 62

The graphics overhaul's third package: building materials. Built on Build 61 (PR #74): merge #72 and #74 first. Low looks and runs as before; Medium, High and Ultra change.

- **A detailed set of pictures for all 32 materials (Medium textures and up).** 1024 px where the old set is 256 px: the same patterns (wood grain, brushed metal, weave, bricks...) with a finer grain under them, each with a normal map and a packed map of ambient occlusion in its pits and seams, a change of roughness, and how metal it is. Drawn by `tools/make_textures.py --detailed`, from scratch like the old set, so nothing is downloaded and nothing needs credit (`textures/CREDITS.md`). Imported compressed for the graphics card, with mipmaps. High and Ultra add a second, four-times-finer layer of bumps close up. The colour you pick still multiplies the pattern, so every saved build keeps its colours. Low keeps the 256 px set.
- **Wear (scripts/material_library.gd, shaders/part.gdshader).** Light on Medium and up, off on Low; Settings > Display > Ground > Wear has Off, Light and Heavy. On painted metal the paint thins at the edges and corners to the metal under it; grime gathers underneath and low on each part, and runs in streaks down the sides; each part is a little different in tint and shine, so a wall of the same block doesn't look copied. The shader finds each part's edges from its size, also in the merged body meshes (spawner.gd puts each part's middle and size into them while wear is on; with wear off they carry nothing extra).
- **Weather on the parts** (with wear on): rain wets them through in about a minute, darker and shinier, and they dry in about three; snow settles on what faces up, in snowfall and above the snow line (daylight.gd, `part_weather`).
- **Hit marks (scripts/hit_marks.gd).** Bullet holes, scorch where shells and blasts go off, and scrapes where a knock lands, as decals on the body that was hit, so they ride with it. Low effects keeps 32, Medium 128, High 512, oldest first. Their pictures are drawn in code when first needed.
- **Damage you can see:** badly hurt parts darken and roughen, and painted metal shows through, on top of the scorch and smoke from before (damage_fx.gd).
- **Glass and acrylic bend the view behind them a little** (Medium effects and up, `shaders/part_refract.gdshader`), on top of the Fresnel and sky reflections they already had. Low keeps the plain tint.
- **Light panels and lamps glow into the bloom** by their brightness, the Wolf's eyes too, wherever glow is on. With glow off they are flat colour as before.
- **Old settings move on.** A Build 61 file on Medium, High or Ultra that you hadn't changed gets light wear; anything you changed keeps what it had (settings.gd, `BEFORE`).

What it costs (the brief's budget, on a 3070 Ti): wear and weather almost nothing (a few sums per pixel on parts), the detailed set about 110 MB of video memory, hit marks next to nothing up to their cap, glass one copy of the screen a frame while glass is in view. **Not measured on your PC**: the cloud computer has no graphics card.

### New in Build 61

The graphics overhaul's second package: lighting, sky and air. Built on Build 60 (PR #72): merge that one first. Low looks and runs exactly as before; Medium, High and Ultra change.

- **Volumetric clouds (scripts/clouds.gd, shaders/sky.gdshader, shaders/clouds.gdshaderinc).** A layer of cloud from about 2.2 km above sea level, ray-marched through 3D noise at a quarter of the screen's resolution, lit by the sun from inside (darker bases, bright tops) and by the sky. You can fly up through it and look down on it from above, where it lies over the land (a second pass, `shaders/clouds_over.gdshader`, draws it in front of the ground and mountains; it skips every pixel whose view never reaches the cloud layer, so on the ground under a clear patch it costs next to nothing). The weather drives it: cloud cover is how much sky it fills, the wind drifts it, and thunderstorms build it up to 9 km, dark. Inside a cloud the haze closes right in. High draws it with 24 steps, Ultra with 44. Flat clouds (Low and Medium) are the old ones.
- **Cloud shadows.** The ground and every part darken under a cloud, worked out along the sun from the same noise the sky draws (`cloud_shadow` and its friends in project.godot's shader globals). Off with flat clouds; a part's own colour never changes.
- **AgX tonemap (Medium and up), with Godot 4.6's white point and contrast** set so painted parts keep their colour in the noon sun, with a touch more saturation, as AgX alone greys bright greens and paint a little. Low keeps Filmic.
- **Auto exposure (Medium and up):** caves, tunnels and night open up a little (night about a third brighter than before), and stepping out into the sun dazzles for a moment. Full daylight is held where it was.
- **Reflections:** High has half-size SSR, Ultra full size (Godot 4.6's rewritten SSR). With SSR on, the sky's reflection map is 256 instead of 64, so shiny parts reflect a sharper sky. Reflection probes (Medium and up) in the hangar, the town centres and under the bridges.
- **Lamp shadows (High and Ultra):** the nearest four headlights, street lamps and lit parts cast shadows (`daylight.gd`, `lamp_shadow` group).
- **Mist and dust (High atmosphere):** morning mist lies on the lake and the valley floors from before dawn to mid-morning, and in rain; dust hangs in the caves.
- **SDFGI is there to pick, but no preset uses it.** Settings > Display > Bounce light has SDFGI and SDFGI at half resolution: light bounced off the ground, towns, roads and the hangar into the shade. The one-day spike (`tools/shots/sdfgi_spike.gd`) found that SDFGI sees the hills properly, but every time the world shifts back toward the origin (every 1.5 km you travel) it builds its light again, and for a few frames trees and builds go dark. Trees are also left out of it, as solid crowns made them almost black. So, as the brief says for that case, Ultra keeps SSIL and High has no bounce light.
- **Not done:** flying through a cloud doesn't wet the canopy, and Sunshine Clouds 2 was tried first but left out: in the cloud computer's software renderer it blacked out everything behind the clouds, so it couldn't be checked.
- **Old settings move on.** If you were on Medium, High or Ultra and hadn't changed a setting by hand, Build 61 gives you the new preset; anything you changed yourself stays (settings.gd, `BEFORE`).

What it costs (the brief's budget, on a 3070 Ti): volumetric clouds about 1 to 1.5 ms, SSR 0.5 ms half size and 1 ms full, AgX and auto exposure almost nothing, lamp shadows a little each, SDFGI about 2 ms if you pick it. **Not measured on your PC**: the cloud computer has no graphics card.

### New in Build 60

The first of the graphics overhaul's seven packages: a switch for every effect still to come, so each can be turned off and Low stays fast. **At the default settings nothing looks different.**

- **New settings (scripts/settings.gd), each in all four presets.** Bounce light (`gi`: off, SSIL, SDFGI half, SDFGI), reflections (off, probes only, SSR half, SSR), clouds (flat, volumetric low, volumetric), grass (off, to 40 m, 80 m or 150 m), wear on parts (off, light, heavy), effects (low, medium, high), depth of field, motion blur, and the tonemap (Filmic or AgX). Every preset keeps the look it had: Low, Medium and High have all the new ones off, Ultra has SSIL and full-size SSR as before. Each package that builds an effect raises the presets for it.
- **What works today:** bounce light (off or SSIL; the SDFGI choices draw SSIL until SDFGI is built), reflections (SSR at full or half size; probes only is the same as off until there are probes) and the tonemap (AgX is untuned until the lighting package). Clouds, grass, wear, effects, depth of field and motion blur are switches with nothing behind them yet, and their rows say so.
- **SMAA edge smoothing**, built into Godot since 4.5: about as cheap as FXAA and sharper. Medium now uses it in place of 2x MSAA; Low keeps FXAA.
- **Ultra extras split up.** SSIL and SSR are now the bounce light and reflections settings. The box, now called **Sharpest shadows and haze**, keeps the rest: the 8K sun shadow map, soft shadow edges, best ambient occlusion and finer volumetric haze. A settings file from before Build 60 with Ultra extras on loads with SSIL and full-size SSR, so it looks as it did. Files now carry a `settings_version`, so a later build can move old settings on.
- **Auto quality (scripts/auto_quality.gd)** gives up the new effects first, cheapest first: motion blur, depth of field, clouds to low, grass to 40 m, SDFGI to half resolution, reflections to probes, bounce light to SSIL, then the old steps (the first now "resolution 90%, no SSIL, plainer shadows"). Steps that change nothing with your settings are skipped as before, and now also left out of the status line.
- **Settings > Display** has the new rows grouped under Lighting, Sky, Ground and Effects, each with a one-line note on what it costs (SDFGI and volumetric clouds cost the most frames).
- **Frame-time readout** beside the fps, bottom right: `FPS 62  Frame 16.1 ms  GPU 9.8 ms`. The GPU time is how long the graphics card spends drawing each frame, so you can see what each setting costs.
- **tools/benchmark.gd** has the overhaul's three profiling scenes, `town_traffic`, `jet_forest` and `pad_battle` (the Wolf firing its guns and salvoes at ten target cars, the Apache parked beside it), and reports `gpu_ms` when drawn.
- **tools/shots/overhaul.gd** takes the overhaul's five views (the pad at noon, a sunset over the lake, the forest edge, Polson at night, the Wolf firing) on Ultra and Low with the HUD hidden, the same for every package; **tools/shots/graphics_settings.gd** pictures the new settings rows. Both need the Forward+ renderer (`--rendering-driver vulkan`).
- **Tests:** tools/graphics_test.gd checks the new settings, SMAA, old files with Ultra extras, and the new auto steps; tools/atmosphere_test.gd now expects Ultra's High atmosphere (Build 59).

What each new setting costs on a 3070 Ti, once it draws something (the brief's budget at 1440p; your screen is 1080p, so expect less): SDFGI about 2 ms, volumetric clouds 1.5 ms, grass 1.5 ms on Long, SSR 1 ms (half resolution about half that), depth of field and motion blur 0.7 ms together, effects up to 0.8 ms. Today only SSIL and SSR draw anything; check their real cost with the GPU readout.

**Not measured on your PC:** the cloud computer has no graphics card, so its frame times come from Mesa's software renderer and only compare settings with each other. For real numbers: `godot --path . -s tools/benchmark.gd -- pad_battle 30 ultra` (and `town_traffic`, `jet_forest`; presets `low`, `medium`, `high`).

### New in Build 59

Faster logic gates, a first use of more cores, and a heavier Ultra. Built on Build 58 (town traffic, PR #68): merge that one first.

- **Logic gates run from flat registers (scripts/logic.gd, `_run_gates_fast`).** When a build spawns, its gates are turned into a short program over one big list of numbers: each gate knows which slots it reads and writes, gates fed only by constants are worked out once, and outputs go back to the gates' dictionaries only when they change. The sums are exactly the ones the gates did before, in the same order, with the same passes for loops. The F-35's 674 gates went from about 1.7 ms a physics step to about 0.3 ms (the whole logic step from 2.1 ms to 1.0 ms).
- **The old way is kept as the yardstick.** `Logic.reference_gates` runs the gates the Build 58 way. `Logic.cross_check` runs both every step, puts back what the first changed, and compares every output and every latch, timer, PID and PWM memory to the last bit.
- **tools/logic_match_test.gd** flies the F-35, B-2 Mark 2, Apache, F-14 Mark 3, SR-72 and Dart for 6 s each with scripted stick, triggers and button presses (missiles, gear, modes), destroys a sixth of the gates halfway, and fails on any difference. All six: 1448 steps each, 0 differences. A deliberate one-in-a-trillion error in the Add gate was caught, so the test does see small differences.
- **Logic gates on their own thread (Settings > Game, off unless you tick it).** The gates' sums go to another core while the rest of the physics step runs, and what they give is put out at the start of the next step. Everything the gates drive (fins, motors, guns) then reacts 1/240 s later than now, which changes timing a little, so it is a switch for you to try, not on by default. About 7% faster here on top of the registers.
- **Ultra uses more of the graphics card (settings.gd, daylight.gd).** Ultra now picks High atmosphere (the volumetric haze), shadows out to 800 m, trees to 5 km, and a new **Ultra extras** box (Settings > Display > Lighting): light bouncing off the ground and walls into shade (SSIL), reflections in water and shiny metal (SSR, full size), an 8K sun shadow map with the softest filtering and soft shadow edges, full-size ambient occlusion at its best quality, and finer volumetric haze. Auto quality drops the extras with its first step (now "resolution 90%, no Ultra extras"). Low, Medium and High are unchanged, so the HP laptop on Low gets exactly what it had. If you were already on Ultra, pick it again to get the new one: your saved settings stay as you left them.
- **tools/benchmark.gd** also prints the median frame and every profiled part per frame, and takes `logic_thread` to time the gates on their own thread.

Measured on the cloud computer (4 cores, no graphics card, so the processor's side only; headless, 20 s per run, runs taken in turn with Build 58 because this computer is noisy), median frame time:

| Scene | Build 58 | Build 59 | Build 59, gates on their own thread |
|---|---|---|---|
| F-35 over the lake (8 physics steps a frame) | 47.4, 49.0, 47.4 ms (about 21 fps) | 38.9, 38.9, 40.0 ms (about 25 fps) | 36.5, 32.0, 39.2 ms |
| Viper in busy traffic | 9.8, 8.7 ms | 8.1, 8.2 ms | |
| Standing on the build pad | 7.0, 7.0 ms | 7.0, 7.0 ms | |

Tried and not kept (no change to the game):
- **Physics > Run On Separate Thread with Jolt:** about 30% slower here (median 51 ms against 38 ms), so it stays off.
- **Wing forces (spawner.gd, `_run_aero`) split across cores** with WorkerThreadPool, each panel's force worked out exactly as before and added up in the same order. It matched to the last bit on all six builds, but was slower (0.74 ms a step against 0.55 ms): 142 panels is too little work to be worth handing out, and the gathering and adding up stay on the main thread. Taken out.
- **Timing each node on its own** (a `nodes` mode in the benchmark) gave numbers that didn't add up, so it isn't used.

Where the rest of the time goes (F-35 over the lake, per physics step): the logic step 1.0 ms (missile seekers 0.3, sensors 0.1, the gates 0.3, outputs 0.15), wing forces and drag 0.6 ms, structural stress 0.4 to 0.5 ms (every 4th step), traffic 0.4 ms, drivetrain 0.4 ms; Jolt itself is about 3.5 ms a frame. Most of that is scripts touching nodes, which have to stay on the main thread.

**Not measured on your PC:** real fps on the 3700X and 3070 Ti, what the new Ultra costs the graphics card (none of it can be drawn here), whether the gates' own thread feels any different to fly, and the HP laptop on Low (unchanged, but worth a look).

### New in Build 58

Real traffic in the towns, with traffic lights, stop signs and police sirens.

- **Town traffic (scripts/town_traffic.gd).** The old stand-ins on the town roads are gone. Every paved street within about 1 km of you is read into a street map (on a worker thread, again each time you move 450 m, and not while you are high up), and up to 16 cars drive it, the same five kinds of car as the highway's. Near you, as many as the Real cars setting allows are real builds (scripts/town_driver.gd): they crash and break like yours, and a wreck stays until you are 500 m away. Further off they are stand-ins built from the same parts.
- **Traffic lights and stop signs.** Where bigger streets cross there are traffic lights on posts (14 s green, 3.5 s yellow, 1.5 s all red); where small streets meet, red stop signs: all-way at a crossroads, the side street at a T, the small street where it meets a bigger one. Each has a white stop line. Cars stop at red and, if they can, at yellow; at a stop sign they stop at the line, take turns (first to stop goes first) and go when the junction is clear. Turning left they wait for oncoming cars, they keep their distance, and they stop for you and your builds. Streets cut off at a bridge or a steep bank, or running on a highway, are left out of their routes, so a village like Rollins, where every street is a spur off US 93, has the highway's traffic and no town cars.
- **Turning at junctions.** At each junction a car picks a way on (straight most often), signals, and follows a curve round the corner into the next street.
- **Sirens (scripts/siren.gd).** A police car chasing someone has flashing red and blue lights and a wailing siren (sounds/siren_loop.wav, made by tools/make_sounds.py). Town cars it comes close to signal, pull over to the kerb and wait until it has gone by.
- **Car lights (scripts/car_lights.gd)** on every traffic car, the highway's too: headlights, tail lights that brighten when braking, and turn signals (also when highway cars change lanes). At night the nearest 6 cars' headlights light the road (only when Real cars is above 2, so the Low preset skips them).
- Ramming or wrecking a town car counts toward your wanted level like a highway car.
- traffic.gd, traffic_cars.gd and traffic_driver.gd are unchanged: the old town stand-ins are switched off by handing traffic.gd an empty town road list. Races and cargo runs still use the same roads.
- **tools/town_traffic_test.gd**: `streets polson|bigfork|rollins` drives a town for a few minutes and checks turns of every kind, no red lights or stop signs run, no crashes, brake lights and signals working and no town car on a highway; `siren` checks cars pull over and drive on; `night` checks headlights and road beams; `off` checks switching it off brings the old roads back.
- **tools/shots/town_traffic.gd**: a set of lights by day and night, and a stop sign.

**Not measured on your PC:** on the cloud computer (no graphics card) town traffic costs about 0.5 to 0.6 ms a physics step on average and 0.8 ms at the 95th percentile, with an occasional single step of up to about 14 ms when a real car is built near you. The busy-road highway test still fails now and then (1 of 5 runs here, 2 of 5 on Build 57): two highway cars side by side clip each other while cruising, inside traffic_driver.gd, which I left alone as you asked. The highway test's "never two in the same place" check where the Wild Horse link joins the loop also fails now and then, on main without town traffic too (1 of 3 runs there, 2 of 5 here); that is the highway stand-ins in traffic.gd, also left alone.

### New in Build 57

Clearer air and a new look for the player.

- **The haze (scripts/daylight.gd).** Distance now fades into the colour of the sky behind it, the way real air does, but only far off: the near and middle ground stay crisp and keep their colour, where Build 56 washed everything in a flat milky fog. The haze builds later the higher you climb, so at 12 km you see the valleys and lakes below instead of a pale sheet. It is always complete by the edge of the world, so the wall and the end of the land never show. Fog, rain, snow, volcanic ash and caves still close it in, and fog now starts close by like real fog. Morning mist over the lake is unchanged.
- **The sky (shaders/sky.gdshader).** A bright halo round the sun, a glowing band along the horizon, and as you climb the horizon drops and the sky above deepens toward dark blue. The sky's blue is a little richer at noon.
- **Settings > Display > Atmosphere**, taking effect at once:
  - **Low:** the haze alone (the Low preset picks this, for the HP laptop).
  - **Medium:** adds the sky's scattering (Medium, High and Ultra presets). Costs about nothing: it is the same sky shader and the same fog, with different numbers.
  - **High:** adds thin volumetric haze within 1.5 km that the sun shines through in shafts. This is the only level that costs the graphics card more, so no preset picks it; turn it on yourself. Auto quality drops it to Medium as its fourth step ("no volumetric haze", after resolution 80%) and never saves that.
- **The player character (scripts/player_look.gd)**, modelled on you: 5 ft 11 in, dirty-blonde hair swept up at the front, green eyes, a black T-shirt under an open tan canvas work jacket (short and boxy, dark brown corduroy collar, chest pocket, ribbed cuffs), blue jeans stacked over tan work boots with thick dark lug soles. No brand logos. Cartoon shading in hard bands with a rim of light (shaders/toon.gdshader) and an ink outline that keeps its width as you zoom out (shaders/toon_outline.gdshader). The joints are where the old figure's were, so walking, running, swimming, climbing ladders, sitting in seats, ejecting and the parachute all use the same poses, and the replay's ghost is the new figure too. It is still drawn at the game's body scale (0.85), so builds' seats and doors still fit and nothing about the physics or the collider changed.
- **tools/atmosphere_test.gd**: each Atmosphere level takes effect at once, saves and loads back; the presets pick it; auto mode drops High to Medium without saving; the haze reaches farther from 12 km up than from the ground, is complete by the world's edge, and is much nearer in fog and rain; physics stays at 240 steps.
- **tools/player_look_test.gd**: the figure is 1.8 m as built, feet on the ground, the joints where the poses expect them, the clothes and eyes the right colours, green eyes facing forward, 10 meshes, and the collider unchanged.
- **tools/shots/atmosphere.gd** (the same five views at each level; set ATMO_LEVELS) and **tools/shots/character.gd** (front, three-quarter, side, back, face, mid-stride and seated; set CHARACTER_VIEWS to take only some).

**Not measured:** the cloud computer has no graphics card, so how much High costs in fps on your PC and the laptop is still to be found. This time the screenshots were drawn with the game's own Vulkan renderer (on the processor, through Mesa's lavapipe), so they should match your screen more closely than Build 56's.

### New in Build 56

Graphics settings you can tune yourself, an auto mode that holds a frame rate, and sharper ground. Every setting takes effect at once, mid-flight included, and is saved for next time. None of them touches the physics, which still runs 240 steps a second.

- **Settings > Display, one control for each thing.** Quality presets at the top, then:
  - **Auto quality:** tick Hold and pick a frame rate (30 to 165 fps). See below.
  - **Resolution** 50 to 100%, and **Upscaling**: Bilinear (as before), FSR 1 (sharper, almost free) or FSR 2 (sharpest, does its own edge smoothing, costs more).
  - **Edge smoothing:** Off, FXAA (cheap, a little soft), MSAA 2x, 4x or 8x, or TAA.
  - **Textures:** Low, Medium or High (below).
  - **Shadow reach** 50 to 1000 m, with the Shadows box beside it.
  - **Lighting:** Ambient occlusion and Glow, each on its own (ambient occlusion no longer needs shadows).
  - **Tree distance**, as before.
  - **View distance** 50 to 150%: how far buildings, towns, roads, far lakes and rivers, signs and runway lights are drawn. The ground always reaches the horizon. It works on anything drawn with a range, whichever script made it (scripts/view_distance.gd).
  - **Real cars** 0 to 8 and **Birds** 0 to 170, which the presets set before but you couldn't.
- **Auto quality (scripts/auto_quality.gd).** It measures the frame rate each second. Two slow seconds in a row (under 90% of your target) lower one step; five seconds with room to spare raise one step back. The steps, in order: resolution 90%, ambient occlusion off, resolution 80%, shadows to 150 m, MSAA 2x, resolution 70%, trees to 1.5 km, view distance 75%, 4 real cars and fewer birds, FXAA, resolution 60%, shadows off, low textures and no glow, 2 real cars and trees to 1 km, resolution 50%. A step that changes nothing with your settings is skipped. Your own settings are the ceiling: it never goes above them and never saves what it lowered, so turning it off puts back exactly what you chose. When VSync or a frame limit holds the game at your target, it judges the room to spare from how long each frame's work takes. A step it raises that has to come straight back down waits 30 s, then 60 s and so on, before it is tried again. What it has lowered shows under the box in Settings and at the bottom of the F3 overlay.
- **Texture quality.** The ground is drawn by a shader (shaders/terrain.gdshader), not from pictures, so "textures" here are how much detail that shader draws, plus how sharp all textures stay at a slant:

  | | Low | Medium | High |
  |---|---|---|---|
  | Ground | plainer: no fine mottling or spring flowers | the ground as before Build 56 | close-up tufts and grit, bumps that catch the light, worn earth in patches, layered rock on cliffs, speckled tarmac and gravel, greener and straw-coloured stretches across the far country |
  | Runways, aprons and highways | plain | plain, as before | asphalt grain (scripts/surface_detail.gd) |
  | Anisotropic filtering | 2x | 4x | 16x |
  | Mipmap bias | +0.5 (softer, less memory traffic) | 0 | -0.25 (sharper) |

  The level reaches the shader through a global shader uniform, `texture_detail` (project.godot [shader_globals]). Runways, aprons and highways are their own meshes, so they get their grain from a small noise picture laid over them from above, switched on and off with the setting.
- **Presets** now also set upscaling, textures and view distance: Low is FSR 1, FXAA, low textures, 75% view; Medium is FSR 1, medium textures; High and Ultra are high textures, with Ultra at 150% view. So High looks sharper on the ground than Build 55's High; pick Medium textures for the old ground.
- **tools/graphics_test.gd**: every setting changed through the settings window takes effect at once, saves and loads back; view distance scales ranges set before and after it; auto mode steps down, back up, skips steps that change nothing, waits after a failed step, holds when VSync caps it, never goes above your settings and never saves; physics stays at 240 steps.
- **tools/shots/textures.gd**: the ground at Low, Medium and High from the same three spots (grass, the Wild Horse Island runway, the steepest cliff near the Swan Range).

**Not measured:** the cloud computer has no graphics card, so how many fps each setting buys you on your PC and the HP laptop is still to be found. The screenshots were drawn with the OpenGL renderer, not the Vulkan one the game uses, so High may look a little different on your screen.

### New in Build 55

A performance pass, and Low / Medium / High / Ultra quality presets.

- **Quality presets.** Settings > Display has Low, Medium, High and Ultra buttons in place of the old Laptop and Desktop quick-set buttons, with a "now:" label that shows which preset the settings match (or Custom once you change one by hand). High is the old defaults, so nothing changes until you pick another.

  | | Low | Medium | High | Ultra |
  |---|---|---|---|---|
  | Render scale | 70% | 85% | 100% | 100% |
  | Edge smoothing | off | 2x | 2x | 4x |
  | Shadows | off | 150 m | 250 m | 500 m, 4 cascades |
  | Ambient occlusion | off | off | on | on |
  | Glow | off | on | on | on |
  | Trees drawn to | 1.2 km | 2 km | 2.6 km | 4 km |
  | Events within | 5 km | 15 km | 15 km | 30 km |
  | Real highway cars near you | 2 | 4 | 8 | 8 |
  | Birds about | 60 | 110 | 170 | 170 |

- **The biggest cost found: real highway cars.** Within 190 m of you, traffic.gd swaps highway cars for real builds (up to 8), each with 6 turning joints, 4 sliding joints, about 80 parts and its own stress check. On the cloud computer each costs about 0.2 ms of drivetrain script every physics tick, before Jolt's share, and the pad sits next to US 93, so after about 20 s standing on the pad the frame time climbed from 6.9 ms to about 20 ms. The new scripts/quality.gd keeps traffic.gd's own limit at or under the preset's (traffic.gd still lowers it by itself when the frame rate drops). traffic.gd itself is untouched.
- **Fewer birds on Low and Medium** (birds.gd `max_birds`). Birds cost 0.15 to 0.26 ms a tick on the pad.
- **Shadows, ambient occlusion and glow** now each have their own setting (daylight.gd `set_shadow_distance`, `set_ssao`, `set_glow`). Ambient occlusion used to come and go with shadows.
- **tools/benchmark.gd**: `godot --headless --path . -s tools/benchmark.gd -- <scene> [seconds] [preset]`, scenes `pad`, `f35_lake`, `viper_traffic`, `far_mountains`. It prints the frame time every 600 frames with the biggest costs and how many highway cars are real, then a JSON line (mean, 95th and 99th percentile, fps, physics ticks a frame). Run it on your PC and the HP laptop without `--headless` for numbers that include drawing.

**Before and after (cloud computer, 4-core CPU, headless, so scripts and physics only, nothing drawn).** Mean ms a frame (fps):

| Scene | Before (Build 54) | Low | Medium | High |
|---|---|---|---|---|
| Pad, 60 s | 11.2 (90) | **7.2 (140)** | 9.4 (106) | 14.5 (69) |
| F-35 low over the lake, 15 s | 55.7 (18) | 78.5 (13) | 67.6 (15) | 61.9 (16) |
| Viper in busy traffic, 30 s | 26.2 (38) | 18.5 (54) | 18.9 (53) | 18.9 (53) |
| Far mountains, 20 s | 6.9 (145) | 6.9 (145) | 6.9 (145) | 6.9 (145) |

How to read it: 6.9 ms is the fastest a frame ever shows headless here, so the far mountains are "as fast as it measures". High has the same settings as before, so Before against High shows the run-to-run noise: about 3 ms on the pad and up to 10 ms with the Viper (an earlier High run of the Viper scene gave 29.6 ms). The pad on Low is the one clear win, 11.2 to 7.2 ms. The F-35 can't keep up with real time on this CPU in any preset (8 physics ticks a frame, the most Godot runs), so its numbers only say "too slow here" and wander by 20 ms between runs.

**Not measured:** your 3700X with the 3070 Ti and the HP laptop with Iris graphics. The cloud computer has no GPU, so nothing here times drawing, and the 40 fps (laptop, Low) and 120 fps (PC, High) targets are untested. The render settings in the presets (resolution, smoothing, shadows, ambient occlusion, glow, tree distance) only save GPU time, so their effect will only show on your machines.

**What didn't help, or wasn't tried:**
- **The F-35's tick is mostly its logic gates**: 2.3 to 3.4 ms a tick for 524 number gates, 128 switches and 21 PIDs (logic.gd), against 0.7 ms for aero and 0.75 for stress. logic.gd was already compiled into flat arrays in Build 39. Running gates less often than every tick would change how it flies, so it stays as it is. The next real step is moving logic.gd and the turning-joint loop into a C++ GDExtension; that's a project of its own.
- **Inside the real cars**, the time goes on six turning joints: reading two bodies' transforms and spins, the motor maths and setting the joint's motor each tick, about 15 to 20 µs a joint in GDScript here. I looked for a free win (only waking a body when it's asleep) but it changes when bodies fall asleep, so I left it.
- **Tick rate, solver steps, physics on its own thread, physics interpolation**: not tried. Each changes how things move, and your earlier rule puts those behind a switch for you to test first.
- **GPU offload**: Jolt has no GPU solver, and no Godot plugin moves rigid-body physics onto the graphics card. The GPU can take drawing work off the CPU (the presets do that), and some fire and smoke effects (fire_fx.gd, blimps, disasters) already run on it as GPU particles. CPU work can only move to other cores (WorkerThreadPool) or into C++.
- **Plugins**: none added. The ones worth a look later are a C++ GDExtension of our own for the hot loops, and Godot's built-in FSR 2.2 upscaler for High (a settings change, but it needs your screen to judge).

### New in Build 54

Sound that tells you what's happening.

- **Jets whine and roar.** Every thruster (all the jets in the hangar are built from them) and every jet engine's turbine now carries a turbine whine that climbs in pitch with the throttle. Past 85% of full thrust an afterburner roar comes in under it. Enemy jets get the roar too when their own afterburner is lit (throttle past 0.8).
- **Sonic booms.** Anything flying faster than sound trails a shock cone. When that cone sweeps over you, you hear the double crack and the rumble. Your own build, your fleet and enemy jets all count, up to 6 km away. The build you're riding in can't boom at you.
- **Doppler.** Engines, motors and enemy jets rise in pitch coming toward you and drop going away. When the world re-centres (origin.gd), the Doppler trackers are reset so the jump isn't heard.
- **Hub-motor whine and tyre squeal.** Electric motors carry a high whine that rises with their speed, under the existing motor hum. Tyres squeal when they slide sideways over the ground, or when a free-spinning tyre's spin doesn't match its speed.
- **Wind, muffled.** Seated with a canopy over your head and a windscreen in front, the wind drops to about a third, and the Effects and Ambience groups are low-passed. Wind still rises with airspeed as before.
- **Gunfire echoes.** A gunshot or cannon is heard again off the nearest one or two hillsides that rise 45 m or more above you within 1.8 km. The echo comes later by the extra distance the sound travels, and quieter. Hillsides are looked for again once you move 120 m.
- **Nearest sounds first.** At most 24 one-shot sounds play at once. A new sound takes the voice of the farthest one playing, or is dropped if it's farther than all of them. Machine loops are held to the 24 nearest as well.
- **New sounds**, made in tools/make_sounds.py like the rest: jet_whine_loop, afterburner_loop, sonic_boom, tyre_squeal_loop and hub_whine_loop. They use their own random seed, so re-running the script leaves every older sound byte for byte the same.

Tested: `tools/sound_test.gd -- all`, 0 failures. It covers every sound loading, voice stealing and dropping, the boom arriving the moment the Mach cone reaches you (8.20 s against 8.20 s worked out), no boom when subsonic or far away, echoes off the hills round a valley (1.06 s later, about 20 dB down), the cockpit check and the low-pass switching on and off, the F-35's whine climbing with the throttle and the afterburner only at full, the Viper's motor whine, and tyre squeal when the car is thrown sideways.

#### Known limits

- There's no separate afterburner part, so the roar comes in at the top of the throttle.
- Tyre squeal along the direction of travel (wheelspin or a locked brake) only shows on free-spinning tyres, since a solid wheel on a motor reports no speed of its own.
- Traffic cars, boats and the blimps keep their old sounds with no Doppler (traffic.gd is left alone).
- The no-echo check on open ground found no flat enough spot on this map, so only the valley echo is tested.
- Nothing here can be heard in the cloud build. Everything was checked by numbers, not by ear, so how loud each part sits in the mix may want a tweak after your first flight.
- No screenshot for this build, since nothing on screen changed.

### New in Build 53

Smarter police (on top of the wanted system from Build 44):

- **Road chases.** Police cars coming after you from more than about 160 m away drive along the roads (the town and country roads from the map) instead of straight across fields and through houses. Each car plans its route along the road network, follows it point by point, and plans again every few seconds or when you have moved on. Close in, they come straight at you as before.
- **Roadblocks from wanted level 2.** While you drive, two police cars park across a road 450 to 1300 m ahead of where you are heading, with red and white barriers at the road's edges. The barriers are solid, so ramming through means going between the cars or round them. Up to two at a time, a new one every 20 s or so; they go when you are 3 km past them or nobody is after you.
- **Police helicopter from wanted level 3.** It comes in from about 3 km off, circles over you at about 110 m and watches (it sees much farther than a car: 2.5 km to a vehicle, 4 km to a plane). At night a spotlight follows you, with a faint beam. It leaves when the level drops below 3. You can shoot it down, which is a crime against the police; another comes if you are still wanted at level 3.
- **Cover.** Buildings now block the police's and the military's view of you, as hills always did, and so does thick forest: about 50 m of dense woods between you and them, low under the crowns, hides you. Under the very thickest forest you are hidden from above too, even from the helicopter.

Tested: `tools/wanted_test.gd` has four new scenarios, `roads`, `roadblock`, `heli` and `sight`, and all ten older ones still pass.

Known limits: road chases use the town and country roads, not the highways (police coming from far off drive straight until they reach a road). Roadblocks don't turn back into a chase; the cars stay put and shoot when you come near. Only one helicopter at a time. In town, buildings hide you from police cars in the streets round you more often than before, so ducking down a side street can shake them.

### New in Build 52

Building, faster. Search parts, Undo / Redo, copy / cut / paste with links, G to grab and move a group, and Sub-assemblies (7, saved in saves/modules for every build) were already there. This build adds:

- **Symmetry (X, or the purple Symmetry button beside Undo).** While it's on, Place, Delete and Paint act on both sides of the mirror plane: put down a wing on the left and its twin appears on the right, turned the mirror way, with the twin shown in the placement ghost. A part sitting across the plane is placed once. The plane starts on the grid's centre line (where the F-35, F-14 and J-27 are built) and shows as a small purple sheet round the cursor; **Shift+X** moves it through the middle of the part you point at. Each part and its twin are one step for Undo.
- **Mirror copy (N, or the Mirror copy button in Transform).** Puts a mirror copy of the selection on the other side of the plane. Links between the selected parts are linked between their copies (a copied gate drives the copied solenoid); links from parts outside the selection stay on that outside part. The copies become the selection, so you can move them at once.
- **Box select (Transform: Alt+click two corners).** Selects every part whose middle is inside the box, shown in yellow while you pick the second corner. With Shift it adds to the selection. Esc cancels. Then copy, cut, grab, mirror or delete the group.
- Undo and Redo now have a test for every tool: Place, Delete, Config, Transform (move and turn), Paint, Scale and links.

#### Known limits

- A mirrored part keeps its settings as they are: a propeller's or motor's spin direction, or a part whose two sides differ (a triangle panel), isn't flipped. Check those after mirroring.
- The mirror plane only runs front to back (left to right symmetry).
- No full Mechanica-style restyle of the menus: this build adds the Symmetry button, the Mirror copy button and the new key hints only. I'd want your eye on what that look should be before changing the whole interface.

#### Tested

- New tools/build_qol_test.gd: twins are placed, painted, deleted and undone together; a wedge's twin is the exact mirror shape; a part on the plane is placed once; Mirror copy re-links inside the selection and keeps outside links; box select picks 4 of 16 blocks, adds with Shift and works through two Alt+clicks; the group pastes; every tool's change is undone by one Ctrl+Z and redone by Ctrl+Y.
- build_tools_test, plus the usual suite (load_all, smoke_test, viper_test launch, traffic_test models, armed_test tank_drive and viper_weapons, wanted_test ground).

### New in Build 51

- **Service pads.** A blue pad with a SERVICE sign at every airport's apron, by the road just outside the military base's south gate (inside the fence you are always wanted) and beside four highway gas stations spread across the map. Bring your build to a stop on one (under 1 m/s) while nobody is after you, and after an 8 s countdown on the sign it is serviced where it stands: every destroyed part is rebuilt, every fuel tank filled, every reload gate loaded and every ammo generator full. It's free.
- No service while you are wanted: the sign says so, and the countdown starts once the police have lost you. One service per visit: drive off the pad and back for another.
- The pads are on the mini map (a blue ring with an S) and on the full map (M), with a card that says what they do.

#### Known limits

- The service rebuilds by taking your build down and putting a fresh copy up at exactly the same place and facing, at rest, and putting you back in your seat. So everything starts as after a spawn: logic latches, counters, gear and wing positions go back to how they start. Unlike Build on the pad, it doesn't put the world back (target sites stay as they are).
- Your own build only: a fleet vehicle standing on a pad is not serviced.
- The carrier has no pad yet.

#### Tested

- New tools/service_test.gd: the pads exist where they should and are on both maps; a test build with three blocks shot off and its tank at 20 % is fully rebuilt on an airport pad without moving, with you still seated and the tank and ammo generator full; no second service while it stays; none on the base's pad at wanted level 2, then one once the level clears; none while rolling slowly across a highway pad.
- The usual suite (load_all, smoke_test, viper_test launch, traffic_test models, armed_test tank_drive and viper_weapons, wanted_test ground) and fuel_test.

### New in Build 50

- **The carrier is under way.** It steams slowly (about 6 m/s, 12 knots) round the biggest circle of open water it fits, up to 3 km across, starting from its random spot. The deck carries what stands on it, and a plane left on the deck while you are far away moves with the ship. Its spot on the maps and the photo mission follow it.
- **Catapult** on the bow. A plane with the new **Launch bar** part (Misc) that sits on the catapult's start, slowly, is hooked on: the screen says "Launch bar on the catapult: press U to launch" and the bar's Hooked output comes on. Its launch key (U by default) or its Launch input throws the plane from rest to 75 m/s in about 2.5 s. Run the engines up first.
- **Arresting wires.** Four wires across the angled landing deck. A plane with the new **Tailhook** part (Misc) that rolls or flies in toward the bow along the angled deck, faster than 15 m/s, with the hook within its reach of the deck (4 m by default), catches the first wire it crosses and stops in about 100 m. Miss them all and it is a bolter: go round. The hook's Down input raises it when off (unlinked, it is always down) and its Caught output is on while a wire holds you.
- **Deck lights and the meatball.** At night the angled deck's edges and centre line, a red drop line down the stern and blue catapult lights come on. On the port side by the third wire, the IFLOLS "meatball" shows the 3.5° glide slope day and night: an amber ball between two green bars, above them when you are high, below when low, and red at the bottom when you are much too low.
- The **F-14** (all three marks), **F-35** and **J-27** (both) now carry a tailhook and a launch bar, from their generators (build_kit.fit_carrier_gear). The F-35's hook reaches 5 m, the others 4 m. Nothing else on them changed.

#### Known limits

- The ship doesn't pitch or roll, makes no wake, and has no ILS (fly the meatball).
- The tests put the F-35 on the deck already rolling at 65 m/s for the traps and 80 m/s above the wires for the bolter. Nothing flies a whole approach by itself, so the approach is untested.
- A plane parked on the deck far from you rides with the ship frozen. When you come back it wakes at rest rather than at the ship's 6 m/s, so it may slide a little before the deck's grip takes it.

#### Tested in Godot

- `tools/carrier_test.gd`: circle (a 2.5 to 3 km circle, 6.0 m/s, still on open water after 16 s; a parked F-35 drifts 0.4 m and a seated one 1.2 m), launch (hooked, 75.0 m/s after 2.56 s and 99 m), trap1 to trap4 (each catches its own wire at 65 m/s and stops in 96 m, no parts lost), bolter (hook 11 to 17 m above the deck: all four wires missed).
- The usual suite, plus eject_test, crash_test and the F-14, F-35 and J-27 tests for the planes that got a hook and a bar.

### New in Build 49

- **Ejection seat** (new part, Misc). It works like a seat, plus an eject key (O by default, set in its settings) and an Eject input you can link a button or logic to.
  - On eject, the canopy over the seat blows off. That is whatever lies straight above the pilot's head, the rest of that bubble (nearby pieces of the same colour and material, unless that is the plane's main paint), and any glass or acrylic close over the seat.
  - The rocket throws the pilot clear: up by the seat's "throws you clear by" setting (20 m by default) on top of the plane's own speed. The seat goes with the pilot.
  - The parachute opens once the climb tops out, slows the fall to about 5 m/s and steers with WASD at a gentle glide. You land on your feet and the chute goes. The ride out is never counted as a crash.
  - The F-14 (all three marks), F-35, J-27 (both), SR-71 and B-1B (both) now carry ejection seats, from their generators. Their g-proof setting is as before.
- **Fire and wreckage.**
  - A damaged engine smokes, and below 30% health it catches fire and slowly burns itself down. Thrusters count as engines.
  - A burning fuel tank now blows up after 3 to 6 seconds if it still holds more than a tenth of its fuel, as well as the old rule (badly hurt with over half its fuel).
  - An engine or fuel tank that is destroyed leaves the spot smouldering for about 45 seconds (at most 10 at once).
  - Destroyed parts fling a few dark bits of debris (3 for engines and tanks, 1 for others, none for logic). They land on the ground and buildings only, so they never knock a machine, and go after 20 seconds (at most 48 at once). With nothing burning or lying about, none of this costs anything.

#### Known limits

- The canopy finder works by position and colour. A build whose canopy is the same paint as its whole body loses only the pieces straight above the seat.
- No build in saves/ carries a fuel tank yet (the jets use thrusters), so the tank fuse shows only on your own builds.
- There is no pilot model in the seat while flying, and none hangs from the chute in first person: zoom out to see the chute.

#### Tested in Godot

- `tools/eject_test.gd`: eject (F-35 at 300 m, 120 m/s: canopy and seat go, 24 m up, chute in 2 s, down in 57 s unhurt), steer (holding W under the chute carries you 648 m forward, against 346 m hands-off), key (O ejects), fire (a hit tank catches fire and blows up after about 4 s, the wreck smoulders, debris flies, a burning thruster burns itself down).
- The usual suite, plus crash_test (all four), f35_test takeoff and the F-14, J-27, SR-71 and B-1B tests for the planes whose seat changed.

### New in Build 48

- **Crash damage where you hit.** A knock from outside (another car, a tree, a wall, the ground) now harms the parts near where it landed instead of every part in the body alike. The harm is biggest at the contact and fades with distance. It grows with the square of the g over the safe 20 g, and so does how far it reaches.
  - Lights, nose cones, aero panels and cameras break first. Glass and plastic still break before metal, because each part's health is still its mass times its material's strength.
  - Logic, sensors, inputs, seekers and the seat sit inside the machine and are shielded (they take 15%).
  - A wheel yanked by its axle when the car is hit isn't counted as hitting the road: only a change of speed that the push from outside accounts for is a knock.
  - Wheels meet the ground hard all the time, so they keep the old wear (a little each tick of a hard knock) instead of being smashed at once.
  - Hard flying without a g-proof seat still wears the whole body as before, since nothing outside touched it.
  - Tuned so that a 25 m/s rear-end breaks the striker's front lights and bumper and the parked car's back ones, a gentle bump does nothing, a wingtip that clips a tree loses the tip, and the Heavy Tank shrugs off a sedan at 25 m/s. `tools/crash_test.gd` checks all four.

### New in Build 47

- **Flight HUD.** Sit in anything that flies (thrusters, jets, propellers or wings) and a green fighter-style head-up display comes up. **H** hides or shows it (unless your build uses H). (Made lighter later, with Shift+H for a simple one: see "The flight HUD, lighter" under The Super Mustang.)
  - A pitch ladder every 5°, labelled every 10°, that turns with the bank (dashed below the horizon), round a boresight cross for the nose.
  - A flight path marker where you're actually going, set off from the nose by the angle of attack and the sideslip.
  - A heading tape across the top, a speed tape on the left (m/s, with Mach under it) and an altitude tape on the right (metres above sea level, with the vertical speed under it).
  - G, angle of attack (α), throttle, gear (DOWN, UP or TRANSIT) and flaps at the bottom left. G turns amber past 7.5 g and α past 20°.
  - When the seeker locks something, a small box on the HUD toward it and its range.
  - Throttle is the highest throttle among the thrusters that are switched on (or the jets' fuel rate). Gear is read from the wheels: DOWN while they're where they were when you sat down, UP once they've drawn up into the plane. Flaps show from a HUD indicator part labelled FLAPS, if the build has one.
- **ILS.** Within 15 km of a runway you're heading down, a localizer bar (left and right of the centreline) and a glideslope bar (above and below a 3° slope) cross the HUD, with the runway's name and number and the distance to its threshold. Fly toward the bars to centre them. Every runway has one, the far land's included.
- **Airport lights.** Every paved runway now has approach lights at both ends (a bar of lights every 30 m out to 900 m along the centreline, and a crossbar at 300 m), lit at night with the edge lights, and a **PAPI** on the left of each end, lit day and night: four lights that show two white and two red on the 3° glide path, more white when you're high and more red when you're low.

#### Known limits

- None of the current planes has a flaps control, so FLAPS doesn't show on them yet. Add a HUD indicator labelled FLAPS to show it.
- The HUD is drawn on the screen, centred, not projected into the world: the ladder and the flight path marker line up with the real horizon when you look straight ahead from the cockpit, not in the chase view.
- Bush strips have no PAPI or approach lights, as at real gravel strips.

#### Tested in Godot

`tools/flight_hud_test.gd` (F-35): off on foot, on when seated; on the runway it reads the runway's heading within 1°, level, gear DOWN; at full throttle the throttle reads 100 % and the speed climbs; H hides and shows it. The ILS checks on Glacier Park International: both bars centred on the 3° slope 5 km out, the localizer bar to the left 300 m right of the centreline, the glideslope bar low when high and high when low, none at 16 km or flying away, and an ILS at every one of the 29 runways. Every one of the 19 paved runways has a PAPI and approach lights.

### New in Build 46

- **The Dart,** a small, acrobatic air racer in the saves folder (`saves/Dart.json`). It is a twin-engine, forward-swept-wing jet shaped after the Su-47, about 16 m long and 13 m across and about 7.8 t: under a third of the F-35's length and a fortieth of its weight. Cobalt-titanium alloy, a g-proof seat, made only from existing part types, with no engine changes.
  - **Top speed:** 1,000 m/s in level flight 12 s after lighting the afterburner at 300 m/s, at about 1,330 m above sea level (map height 432, about 290 m over the ground), and it tops out at about 1,048 m/s there. Higher up, at about 2,660 m above sea level, where the air is thinner, it reaches about 1,130 m/s.
  - **Slow flight:** it held level at 102 m/s for 30 s in the test, at about 3° angle of attack and a quarter throttle.
  - **Air brake** (B, D-pad down or Q, held): the throttle drops to idle and the afterburner goes out. Four brake panels on servos, set round the centre of mass, open, and the flaperons, canards and fins split in opposing pairs so the drag doesn't pitch, roll or yaw the jet. The panels open less the faster you go (their drag grows with v²), so from 500 m/s it pulls 10 to 20 g instead of tearing itself up; below about 170 m/s reverse thrust adds the rest. 498 to 100 m/s took 3.7 s, peaking at 21.5 g, with nothing broken.
  - **Thrust vectoring and two engines:** both nozzles swivel in pitch and yaw, and the engines' throttles split for yaw. In normal mode the vectoring helps the control surfaces and the jet flies where the nose points. In the turn test it held about 42 to 46°/s at 110 to 150 m/s (11 to 17 g), and rolled at about 185 to 190°/s.
  - **Decoupled mode** (L3 or V): the nose points on its own while the jet keeps sliding along its path. Swing it round to aim at the next ring, then switch back and the path follows. In the test at about 147 m/s the nose pitched 166° at up to 183°/s while the path turned 31°, and yawed 142° at about 150°/s while the path turned 6°.
  - **Hyper mode** (LB or H, or full throttle with full afterburner) raises the limits to 17 g and 200°/s when slow.
  - **The flight controller is built in the game** from the existing PID, logic and sensor blocks (speed, height, pitch, roll and yaw and their rates), so you can open it in Build mode and tune it. Stability is relaxed: the centre of lift sits about 0.1 m ahead of the centre of mass, and the controller holds it steady.
  - **Controller:** RT throttle, LT afterburner (with RT all the way in), left stick pitch and roll, D-pad left and right yaw, B / D-pad down air brake, L3 decoupled, LB hyper, RB reverse on the ground, D-pad up gear. Keyboard: W/S pitch, A/D roll, Z/X yaw, K full throttle, M cruise, Shift afterburner, Q air brake, V decoupled, H hyper, N reverse, G gear.
- `tools/make_racer.py` writes the Dart (`python3 tools/make_racer.py /tmp/racer.json`, then copy it to `saves/Dart.json`; it also writes `racer.json.names.json`, the part list the test reads, which shouldn't go in `saves/`), `tools/racer_test.gd` flies it (takeoff, top speed, slow flight, the brake, turns, rates, decoupled flight and the game's five air races with an autopilot), and `tools/speed_check.gd` checks the engine at 1,000 m/s.

#### Tested in Godot

**At 1,000 m/s** (about 4.2 m per physics step at 240 steps a second): lift and drag stay steady, the ground squares are built well ahead of the jet, render quality keeps up, and a 20° dive into the ground at 1,000 m/s hits it instead of going through. No engine changes were needed.

**The five air races** (the game's own races, rings and rivals), flown by the test autopilot from the runway through every ring. The runs in the table lost no parts:

| Race | Dart | Rivals | Place |
|---|---|---|---|
| Rookie | 132.4 s | 204.5 to 229.0 s | 1st |
| Islands | 95.4 s | 152.5 to 169.5 s | 1st |
| Circuit | 251.4 s (249.4 and 248.7 s in earlier runs) | 307.8 to 340.9 s | 1st |
| Demon | 167.6 s | 172.2 to 189.2 s | 1st |
| Gauntlet | 252.6 s | 227.8 to 250.4 s | 4th |

The gauntlet is lost in the mountain turns and the last ring, where the autopilot flies a wider, slower line than the rivals' spline; a human who cuts the corners should do better. In one circuit run the autopilot pulled up into a wizard tower (they move each game) and broke up; the other three circuit runs won. Rings don't take the towers into account.

The races start every build with its back end down the runway, so a jet whose nose is its +Z (the Dart, the F-35, the J-27) starts facing backwards off the near end of the runway, and to one side of the centreline. The Dart's turning circle on the ground is wider than the 30 m mountain runways. The test turns the jet round onto the centreline before the start, the way a fixed spawn would; the spawn itself is unchanged for now.

### New in Build 45

- **A much bigger world to fly in.** The invisible wall used to sit about 29 x 50 km round the lake. It now stands 128 x 128 km, about ten times the area, with real terrain all the way out: the Mission Mountains, the Swan Range, the Flathead Valley up past Kalispell and Whitefish, and the hills west towards Hot Springs.
  - The new ground comes from the same satellite elevation tiles (USGS 3DEP and SRTM, through the AWS Terrarium tiles) as the lake map, at the same place and scale, so everything that was already there (the lake, highways, towns, the military base) is exactly where it was.
  - It is a third, coarser layer of terrain, one height every 32 m, round the lake map's 16 m and the islands' 4 m. Where the two meet, the lake map's outer kilometre is blended so there's no step (the largest is about 0.2 m).
  - The mini map and the full map show the new land.
  - **Height map only for now.** Out there you'll find hills and valleys, but no water, trees, roads or towns yet, so other lakes (Hungry Horse, Swan, Whitefish) show as flat ground at their surface height. Enemy jets, blimps and ground targets still keep to the old area round the lake.
- `tools/fetch_terrain.py region` fetches the wide elevation area, and `tools/bake_far.py` (also run at the end of `tools/bake_map.py`) bakes it into `map_data/terrain_far.png`.

#### Tested in Godot

`tools/far_map_test.gd` checks the seams on all four sides, real heights at McDonald Peak, Kalispell, Whitefish Lake and Hot Springs (all within 20 m), the new wall, and drops the character on foot 50 to 55 km out in each direction, where it lands on solid ground. The SR-71 test flies the diagonal from the south-west corner at Mach 3.

### New in Build 44

- **A wanted system.** The world is now peaceful until you give it a reason. Tanks, SAM sites, enemy jets, warships, police and soldiers see you and keep watch, but nobody shoots until you commit a crime. Crimes add heat, and heat sets a **wanted level from 0 to 5**, shown as five stars at the top right under the mini map.
  - **Who comes depends on the crime.** A fight on the ground brings the ground forces first and the jets from level 3. A fight in the air brings jets, and the SAM sites join in only when you attack the ground from the air (or at level 4). A fight on the lake brings warships first and aircraft from level 3, and never ground forces. Crashing into cars, sinking boats or wrecking buildings brings the police, and the army only from level 4.
  - **Plane crimes are serious.** Any crime while you're flying, and shooting down a blimp, puts you at level 2 at least.
  - **Seeing you isn't the same as chasing you.** Each unit looks for you with its own eyes or radar. Hills block the view, and stealth and jamming cut radar. While anyone after you can see you, they all share where you are by radio. Once nobody can, they only know where you were last seen, and they spread out and search there.
  - **Escaping:** stay out of sight and the level drops one star at a time: 12 s out of sight at level 1, then 20, 32, 45 and 60 s at levels 2 to 5. The stars blink while you're out of sight, and the line under them counts down.
  - **Reinforcements** come from out of sight, never beside you: more police cars, convoys from the military base, jets scrambled from its runway and more warships, each capped by level.
  - Units have clear states: patrol, observe, pursue, attack, search and return to patrol.
- **Police cars** patrol near the towns in black and white with a red and blue light bar, and fire pistols once you're wanted.
- **A navy on the lake:** patrol boats with 30 mm guns and, now and then, a frigate with a 76 mm gun that switches to SAMs when you fly above 150 m.
- **The military base,** about 5 km east of Polson on cleared, levelled ground (it is on the full map as "Military base"). It is 1.36 km by 860 m inside a perimeter fence, with two gates and seven watchtowers. Inside are a 1,150 m runway and apron, three hangars, a control tower, HQ, four barracks, a mess hall, a workshop, three fuel tanks, a radar, a motor pool and four parked MiG-29s.
  - **The garrison** of 28 turns out when you come within 12 km: gate, tower and apron guards, two patrol pairs on the fence, three tanks, three armoured carriers, two SAM launchers and a truck.
  - **Crossing the fence** (or flying over it below 600 m) puts you at level 3 at once. Coming back while you're still wanted doesn't raise it again, and the level holds after you leave.
  - **Its protected airspace,** 3 km round the base and up to 2,500 m, puts you at level 2 when you fly in.
  - **Attacking the base** takes you to level 4, and destroying its buildings to 5. Crimes inside the fence count 1.5 times over, and the level never drops while you're inside. The fence, buildings and fuel tanks can all be shot or blown down, and the fuel tanks go up in a big fireball.
- Everything that tunes the system (heat per crime, levels, who joins at which level, sensor ranges, escape times, reinforcement caps) is in one place at the top of `scripts/wanted.gd`.

#### Tested in Godot

`tools/wanted_test.gd` runs each scenario headless in the real game: `peaceful`, `ground`, `aircraft`, `naval`, `civilian`, `trespass`, `escalate`, `airspace`, `escape` and `blimp`. All ten pass.

| Scenario | What happened |
| --- | --- |
| Peaceful | Units saw you and only watched; level stayed 0, nobody fired |
| Ground | Level 1, the site's units attacked (28 rounds); jets joined at level 3; a convoy came |
| Aircraft | Level 2 at once; jets attacked; ground units and SAMs stayed out until you hit the ground, then the SAM joined |
| Naval | Three warships attacked (175 rounds); no ground forces |
| Civilian | Level 2; police after you; military joined at level 4; 6 more police cars sent |
| Trespass | Level 3 at the gate; no second raise on re-entry; held after leaving; the garrison fired 178 rounds |
| Escalate | Level 4, then 5; buildings came down; 4 jets scrambled; tanks attacked; no drop inside the fence |
| Airspace | Level 2 in the airspace, 3 low over the fence; SAMs and jets after you |
| Escape | Units searched the last-known spot; 2 to 1 after 21 s out of sight, 1 to 0 after 33 s |
| Blimp | Shooting one down: level 2 |

- The older enemy tests (`tools/enemy_test.gd`) switch the wanted system off, so they still check the old fire-on-sight behaviour; set `WANTED=1` to run them with it on. They, the ground target, traffic, boat and blimp tests still pass, and every save loads.
- **Known limits:** line of sight is blocked by hills only, not by buildings or trees. Police drive straight at you with simple detours rather than following roads. A crime counts as a plane crime when you're airborne, so a crime while taxiing counts as a ground one. Boats stay on the water by looking ahead, so one may beach in a narrow channel. In the civilian test the car crimes are reported directly rather than by driving into a car.

### New in Build 43

- **Five new planes** in the saves folder: the **J-27 Mark 2**, **F-14 Tomcat Mark 3**, **B-1B Lancer Mark 2**, **B-2 Spirit Mark 2** and the **SR-72**. All are cobalt-titanium alloy, and all share:
  - every weapon rack reloading in 0.8 s (measured 0.79 to 0.82 s);
  - an all-round radar that puts targets on the screen and the map;
  - seeker missiles set to **Air, then ground**, and guided bombs;
  - flares, chaff and a jammer on one button;
  - a HUD that shows the weapon modes and what is loaded;
  - the F-35's weapon buttons.

  None of them has VTOL.
  - **J-27 Mark 2**: the J-27 in midnight blue with a gold canopy, about 63 t. It carries four seeker missiles under the wings, four guided bombs (300 m blast) in the bay and the two machine guns. It has stealth at 0.4, living skin on the wings, canards and fins, and a g-proof seat; hyper mode stays. In the test it reached 1,223 m/s and got from a standing start to 600 m/s in 5.7 s. At speed it turned 54° in 4 s (78° in hyper mode) and rolled at 116°/s. A SAM site locked it from 2.4 km.
  - **F-14 Tomcat Mark 3**: built on the Mark 2, in the same black and red, about 59 t. It has a 9 km radar and ten seeker missiles: long-range ones under the gloves, and short-range ones under the nacelles that also see all round them close in. It also carries two guided bombs under the tunnel, the nose guns and cannons, living skin on the swing wings and the tail, and a g-proof seat. It has no stealth: a SAM locked it from about 6 km. In the test it pulled 6.4 g.
  - **B-1B Lancer Mark 2**: the B-1B in night charcoal, about 134 t. It carries four guided bombs (500 m blast) that also see all round them close in, and four missiles that look for jets, then for ground targets. Its radar cues the seekers, and it has a strong jammer but no stealth (SAM lock at about 6 km). The wings still swing on LB.
  - **B-2 Spirit Mark 2**: the B-2 in obsidian black, about 134 t. Every bomb is guided by a ground seeker: the 43 small ones and the 500 m one. It also has four seeker missiles, a targeting pod and stealth at 0.2, which switches off while bombs fall from the open bays. In the test no SAM site ever locked it. **Triangle** (2) drops the 500 m bomb, and holding **LB** (1) drops every small bay. Its gear goes up and down by itself (up above 50 m, down below 35 m).
  - **SR-72**: a hypersonic successor to the SR-71 at the same 1.5x scale, about 112 t. It is gunmetal with a heat-tinted ceramic tip and inlet lips. The pencil nose has the pilot hidden inside, flying from a nose camera, and the fins sit on the body. Turbines with afterburners push it to about 1,000 m/s, and then scramjets take over. 10 to 11 km up, it went from 500 to 1,350 m/s in about 24 s and was still speeding up at about 1,800 m/s (Mach 6) when it reached the wall at the edge of the map. The game's limit is 2,000 m/s. Low down (400 m), the thick air holds it to about 860 m/s. It carries four seeker missiles and two guided bombs in the bays, with stealth at 0.6 (SAM lock at 3.6 km).
- **Nose gear that folds back** into the nose on every plane, behind doors that close over it.
- **Nose-wheel steering the right way round**: with the folding nose leg, steering was backwards on the F-35, J-27, SR-71 and B-2 (stick right turned left). Every plane now turns right on right stick and right rudder.
- **Bombers that stay on the runway**: past 40 m/s the B-1B's and B-2's nose wheels used to stop steering. The heading wandered and a wingtip caught the ground beside the 45 m runway. Now they keep up to 6° of steering at speed: from the rudder on the B-1B, and from the stick on the B-2, which has no rudder on the controller. The B-2 Mark 2's main wheels stand a little further forward so its nose lifts in time.
- **Lock boxes for bombs** on every bomber: the ground target shows in a box 0.5 to 1 s before each guided bomb goes. Each of the new planes, the B-2 and the F-35 knocked out 5 of 5 vehicles at a site in the test.
- **A looks pass and redesign**, from reference models:
  - B-2: tapered outer wing, a domed body over the bays, a rounded cockpit with a pointed nose, and lower intake humps with dark mouths and exhaust hoods. Its engines are 305 kN each to carry the extra weight.
  - F-14: rounded shoulders, raked intakes, a longer radome with a red tip and pitot, and glove strakes.
  - B-1B: a longer pointed nose, raked intakes and rounded nacelle edges.
  - SR-71: rounded wingtips.
- **HUD indicators** are hidden controls now, like the logic parts. They used to fall off a plane as loose blocks and take their HUD line with them.
- **A missile's proximity fuse** only arms once its rack lets it go, so an enemy jet passing close can't set off what is still on the rail.
- Guided bombs have a steel warhead. All alloy, they were so light that their fins slowed them to 45 m/s, and they glided past their targets.

#### J-27 Mark 2 controls

| Controller | Keyboard / mouse | |
| --- | --- | --- |
| Left stick | W S A D | Pitch and roll (and nose-wheel steering on the ground) |
| D-pad left / right | Z X | Yaw |
| RT | K (full), M (cruise) | Throttle |
| LT | Shift | Afterburners, once the right trigger is fully in. Both all the way in: hyper mode |
| LB | H | Hyper mode on or off |
| B / Circle | R | One seeker missile |
| X / Square | T | One guided bomb |
| Y / Triangle | Left mouse button | Both machine guns |
| A / Cross | Y | Flares, chaff and the jammer |
| D-pad down | Q | Air brake |
| D-pad up | G | Gear up or down |
| RB | N | Reverse thrust, on the ground |

#### F-14 Tomcat Mark 3 controls

| Controller | Keyboard / mouse | |
| --- | --- | --- |
| Left stick | W S A D | Pitch and roll (and nose-wheel steering on the ground) |
| D-pad left / right | Z X | Yaw |
| RT | K (full), M (cruise) | Throttle |
| LT | Shift | Afterburners |
| LB | V | Wings back or forward |
| B / Circle | R | One seeker missile |
| X / Square | T | One guided bomb |
| Y / Triangle | Left mouse button | Nose guns and cannons (F: the cannons alone) |
| A / Cross | Y | Flares, chaff and the jammer |
| D-pad down | Q | Air brake |
| D-pad up | G | Gear up or down |
| RB | N | Reverse thrust, on the ground |

#### B-1B Lancer Mark 2 controls

| Controller | Keyboard | |
| --- | --- | --- |
| Left stick | W S A D | Pitch and roll (and nose-wheel steering on the ground) |
| D-pad left / right | Z X | Yaw (and up to 6° of nose-wheel steering on the takeoff roll) |
| RT | K (full), M (cruise) | Throttle |
| LT | Shift | Afterburners, once the right trigger is all the way in |
| LB | V | Wings back or forward (they stay back past 320 m/s) |
| B / Circle | R | One missile |
| X / Square | T | One guided bomb (800 m or more above the ground) |
| A / Cross | Y | Flares, chaff and the strong jammer |
| D-pad down | Q | Air brake |
| D-pad up | G | Gear up or down by hand (it also goes by itself) |
| RB | N | Reverse thrust, on the ground |

#### B-2 Spirit Mark 2 controls

| Controller | Keyboard | |
| --- | --- | --- |
| Left stick | W S A D | Pitch and roll (and nose-wheel steering on the ground) |
| | Z X | Yaw |
| RT | K (full), M (cruise) | Throttle |
| | Q | Air brake |
| B / Circle | R | One seeker missile |
| X / Square | T | One guided bomb (160 m or more above the ground) |
| Y / Triangle | 2 | The 500 m bomb (800 m or more above the ground) |
| LB (hold) | 1 | Every small bay: the carpet |
| A / Cross | Y | Flares, chaff and the jammer |

The gear goes up by itself above 50 m and comes down below 35 m.

#### SR-72 controls

| Controller | Keyboard | |
| --- | --- | --- |
| Left stick | W S A D | Pitch and roll (and nose-wheel steering on the ground) |
| D-pad left / right | Z X | Yaw |
| RT | K (full), M (cruise) | Throttle |
| LT | Shift | Afterburners, then the scramjets past about 1,000 m/s |
| B / Circle | R | One seeker missile |
| X / Square | T | One guided bomb |
| A / Cross | Y | Flares, chaff and the jammer |
| D-pad down | Q | Air brake |
| D-pad up | G | Gear up or down |
| RB | N | Reverse thrust, on the ground |

#### Colour schemes

Each generator keeps its colours as named constants at the top, so a new scheme is a few lines.

| Plane | Main colour | Trim |
| --- | --- | --- |
| F-35 Lightning II | Blue #1d4f9c, navy #163b78 | White #eef1f4, gold canopy #3a2f14 |
| Shrike | Pale grey #8a929b, belly #3b4047 | Slate edges #50575f, gold canopy #6b4a12 |
| F-35 Mini | The F-35's | The F-35's |
| Stealth Drone | Near-black #1d2127, belly #101216 | Slate edges #3a424c, blue tips #2d66bd |
| J-27 | Low-vis blue-grey #4f5764 | Gold canopy #3a2f14 |
| J-27 Mark 2 | Midnight blue #1c2333 | Gold canopy #3a2f14 |
| F-14 Tomcat, Mark 2, Mark 3 | Black #17171a | Red #a1111b, white #e9e9e6, canopy #15283f |
| B-1B Lancer | Gunship grey #4b4e51 | Olive bombs #4b5233 |
| B-1B Lancer Mark 2 | Night charcoal #26292e | Olive bombs #4b5233 |
| B-2 Spirit | Spirit grey #3a3d42 | Olive bombs #4b5233 |
| B-2 Spirit Mark 2 | Obsidian #1d1f24 | Olive bombs #4b5233 |
| SR-71 Blackbird | Blue-black #11131a | White #e9e9e6, red #a1111b |
| SR-72 | Gunmetal #2c3037, belly #1f2227 | Heat-tinted ceramic #6b5443, stripe #d9dcdf |

#### Tested in Godot

Every scripted test starts with the enemy jets off.

| | J-27 Mk2 | F-14 Mk3 | B-1B Mk2 | B-2 Mk2 | SR-72 |
| --- | --- | --- | --- | --- | --- |
| Reload, s | 0.80 | 0.80 | 0.79 | 0.80 | 0.82 |
| Radar contacts | 7 (6 km) | 8 (9 km) | 8 (10 km) | 7 to 8 (8 km) | 7 to 8 (8 km) |
| SAM lock range | 2.4 km | 6.0 km | 6.0 km | never | 3.6 km |
| Guided bomb run | 5 of 5 | 5 of 5 | 5 of 5 | 5 of 5 | 5 of 5 |

For comparison, a SAM locked the F-35 at 2.1 km with its stealth on and 6.0 km with it off.

- The ground, takeoff, flight, landing and gear tests ran on every plane, old and new, with no parts lost. Every taxi turn now goes the right way.
- Flares beat every missile. Chaff and the jammer work by chance: in a straight run at the F-14 Mark 3, a missile still hit it 2 times in 3.
- Every older test still passes, and every save in the saves folder loads.
- New tools:
  - tools/make_sr72.py writes the SR-72, and tools/weapons_kit.py is the shared racks, seekers, countermeasures and HUD.
  - tools/reload_test.gd times each rack's reload.
  - tools/gear_test.gd checks the gear on the ground, in the air and on landing.

### New in Build 42

- **F-35 Lightning II** in the saves folder: a single-engine stealth fighter at 3.5 times the real size, about 55 m long and 37.5 m across, about 308 t, in blue cobalt-titanium alloy with white trim. Faceted chines, caret inlets, a gold-tinted bubble canopy, all-moving tailplanes, twin canted fins and one swivelling nozzle. It spawns on the 512-block pad.
  - **Flight**: full thrust vectoring through the nozzle and hidden reaction jets, so it points its nose well past the stall. Its parts skip the 20 g wear rule. In the test it reached about 1,430 to 1,465 m/s level, 100 / 200 / 300 m/s from a standing start in 1.6 / 3.2 / 4.7 s, and turned 58° in 4 s at 250 m/s (the J-27: 1,233 m/s, 1.7 / 3.5 / 5.2 s).
  - **High-maneuverability mode**: **LB** (or H) on and off, or on by itself at full throttle and full afterburner.
  - **VTOL**: hold **RB** (or V) below 80 m/s and it lifts straight up; let go and it holds its height; **D-pad down** (or Q) brings it down. It ends by itself once it's flying forward fast enough or has sat on the ground for a moment.
  - **Living skin**: the wing, tailplane and fin panels keep part of their lift past the stall (up to 60°), so it keeps turning in a hard pull instead of mushing.
  - **Decoupled flight**: tap **L3** (or N). The stick then turns the jet wherever you point it while it keeps flying the way it was going, with the real air forces on it: pull it sideways to the airflow at speed and it brakes hard (600 to about 160 m/s in a few seconds in the test, no parts lost). DECOUPLED shows on the screen.
  - **Morphing wings**: the outer wings swing on a new **Sweep actuator** part under the gloves. On Auto they sweep back as it speeds up (to 35° more by about 450 m/s), ease back to the built sweep in a hard pull, and go forward for landing and VTOL. Hold **L3** (or N) for a second to step Auto, Forward and Back. The outer leading edges droop at a high angle of attack below 400 m/s. SWEEP shows the mode and angle.
  - **Sensors and defence**: an all-round radar that puts jets and ground sites on the map and the screen; **A / Cross** (or Y) fires flares and chaff and switches on the jammer, each with a cooldown; stealth lets a SAM site lock it only from about 2 km instead of 6.
  - **Weapons**: missiles under the wings (**B / Circle** or R), bombs in the bay (**X / Square** or T), two guns (**Y / Triangle** or the left mouse button). The weapons have only had a first test.
  - **Getting in**: a boarding ladder and walkway up the left side to an open cockpit; the ladder folds away once it moves.
  - Pitch and roll on the left stick (W / S, A / D), yaw on the D-pad (Z / X), throttle on RT (K, or M for cruise), afterburner on LT (Shift), gear on D-pad up (G).
- **A wider build pad**: 128 x 128 m (512 x 512 cells), up from 64 x 128 m. Older builds load in its middle; the test stand moves west of it.
- **Sweep actuator** (Mechanical): a servo for wings and other heavy swinging parts, strong up to 1,000 MN m where the plain servo stops at 1 MN m.
- **Living skin panels**: look-alikes of the aero panel and triangle that keep lift past the stall.
- tools/make_f35.py writes the build; tools/f35_test.gd flies it (takeoff, VTOL, turns, the flip, the sweep, the ladder, radar and countermeasures, and a benchmark against the J-27).

### New in Build 41

- **Enemy jets**: MiG-29s and Su-47s, scaled up to about the J-27's size (24 m and 28 m long), in flights of one to three: mostly one or two, now and then three, for a 3v1. A new flight comes every so often 9 to 13 km off and patrols round you, the wingmen in formation behind the leader. A red arrowhead marks each on the mini map.
  - **Who they fight**: you, whenever you fly (a build 25 m or more over the ground or the water) within 12 km; they give up past 20 km. On the ground (on foot, or in a car, a boat or a tank of yours) they leave you alone, **until you wipe out a ground site**: then every jet within 12 km of it comes for you wherever you are, for four minutes, making gun runs at you on the ground (with none near, a pair of MiG-29s is scrambled). Shoot at a jet and its flight comes for you for a minute as well.
  - **Flight model**: thrust with an afterburner (1.2 g for the MiG-29, 1.3 g for the Su-47), drag growing with the square of the speed, more drag the harder they pull; to turn they roll first and then pull, up to 9 g (MiG-29) or 10 g (Su-47), less below their corner speed. Top speed about 520 and 560 m/s.
  - **Weapons**: a 30 mm cannon, 25 rounds a second in bursts, 150 rounds; two R-73s and an R-77 (MiG-29) or two of each (Su-47). They lead you with the cannon from 1.5 km; an R-73 goes from 0.4 to 3.5 km within 35° of the nose after a 1.5 s lock, an R-77 from 3 to 9 km within 30° after 2.5 s. No more than two missiles are after you at once, and none within 6 s of the last.
  - **Tactics**: wingmen fan out to come at you from the sides; a jet with you on its tail jinks; one your homing missiles are after breaks hard across their path; they turn away from a collision; they keep clear of the ground and the world's walls.
  - **Health**: 500 HP (MiG-29) and 750 (Su-47). Guns, cannons, blasts and homing missiles bring them down; past half they trail smoke and lose some thrust and g; shot down they blow up and fall burning. Air seekers lock them as they do the blimps, so the J-27's and B-1B's missiles go for them too.
- **Missiles with real limits, so you can dodge them**: a motor that burns a few seconds and then coasts, slowing with drag and more as it turns; a g limit (28 g R-73, 25 g R-77, 22 g SAM) that falls with the square of its speed as it slows; proportional navigation through an autopilot that takes about half a second to answer; a seeker that sees only 55 to 60° off its nose and can follow the line to you turning only 30 to 50° a second; a proximity fuse of 5 to 9 m. Radar missiles (R-77s and SAMs) also lose you in the notch: square across their path with them above you, for over a second. In the test, against a stand-in flying at 250 m/s:
  - Flying straight: 18 of 21 hit (the misses: an R-73 from 1 km off the side, an R-77 chasing from 10 km behind and out of speed, a SAM crossing 3 km off).
  - Breaking at 8 g across its path as it came within 800 to 1,200 m, head on or from the side: 28 of 30 missed, by 5 to 316 m. Breaking at 400 m was mostly too late. A big build takes a moment to roll and pull, so in the J-27 break 2 to 3 s out (the warning counts down).
  - From behind, a steady break never shook it off; a break and then a reversal as it came within 500 m did, every time.
- **Ground sites fight back**: a missile launcher's radar locks you flying within 6 km (40 m or more up, with no hill between) and after 3 s fires a surface-to-air missile, then another every 14 s while you stay in reach, four before a minute's reload. Tanks fire their main gun (a shell every 7 s, 2 km) and armoured carriers their 30 mm cannon (bursts of eight, 1.5 km) at you on the ground, on foot or in a vehicle, after 2 s to aim; the carriers' cannon also go up at you flying low (under 1.2 km) within 2 km. Fly low or behind a hill and they can't see you.
- **Warnings on the screen**: LOCK in amber while a jet's or a SAM site's radar holds you; MISSILE flashing red with the missile, its distance and the seconds to reach you; an arrow round the middle of the screen toward each; a beeping tone, fast for a missile. Enemy jets get a red diamond with their name, distance and health, or a mark at the edge of the screen. Seated in a build with fixed machine guns, a green gun sight shows where they point, 800 m out.
- **J-27: two machine guns** on the chines either side of the nose, firing straight ahead past the radome, 25 rounds a second each out to 1.5 km: **B** (or the left mouse button).
- **What enemy fire does**: rounds and blasts damage your build's parts (a 30 mm round does 250 HP to the part it hits, with a 1.5 m splash; a missile's blast reaches 10 m (R-73), 12 m (R-77) or 14 m (SAM)), and hurt you near your seat or on foot. The bombs and missiles you carry are not set off by enemy fire, and logic parts and sensors, inside the build, take a fifth of it. On the ground within 500 m of the build pad nothing shoots at you.
- **Settings → World**: Enemy jets, and Enemies fire back (jets, SAM sites, tanks and carriers), each can be turned off.
- Dying puts the enemies back to patrolling and clears what they had fired. Shot or blown up, you no longer get the big-crash replay.
- The tests and screenshot plans in tools/ start with the enemies off (tools/enemy_test.gd turns them on).
- **Tests** (tools/enemy_test.gd):
  - Three Su-47s after a stand-in flying circles at 4 g came within 57 m and held a gun solution for 14 s of 70; 96 rounds passed within 10 m of it and 6 of 7 missiles hit. None flew into the ground.
  - The J-27 flown straight and level at three MiG-29s for 90 s: all 7 missiles and 157 of 450 cannon rounds hit. It lost 116 of its 875 parts (panels, wedges, lights, two thrusters) but kept flying, and the pilot lived.
  - The same, the test pilot breaking into each missile 2.5 s out and reversing as one from behind closed: it shook off one of three, but a hit took out the J-27's flight sensors and it went down. Fighting back instead, its four homing missiles, let go 5.3 km out, brought down two of the three.
  - SAM site: flown straight past 3 km off at 1 km up, three of four SAMs hit (101 parts gone, still flying); breaking into each, two of three missed, but the damaged J-27, that low, flew into the ground.
  - On foot 1.2 km from a site, the tanks and carriers fired 180 rounds in 40 s, landing round you (once, an earlier run, a hit for 34 HP).
  - Jets left you alone on foot, and a stand-in car, for 20 s; once the site was wiped out they made gun runs at you, and once the car was 300 m up they came for it within 10 s.
  - The J-27's guns: a MiG-29 put 500 m ahead on their line went from 500 HP to 8 in 10 s.

### New in Build 40

- **B-1B Lancer** in the saves folder: a full-size swing-wing bomber, about 45 m long and 42 m across with its wings spread (26 m swept), about 126 t loaded, in grey cobalt-titanium alloy. A long pointed nose with the cockpit hump, a slim body blended into the fixed wing gloves, four engines in two pairs under the gloves, a tall swept fin with the all-moving tailplanes low on it, and three weapons bays in a row under the body.
  - **Swing wings**: **LB** (or V) swings them from about 15° back to about 67° and forward again, in about 5 s. Past 320 m/s they stay swept whatever LB says, as the real one's would. Swept, the inner flaps tuck in under the gloves.
  - **Thrust vectoring**: all four nozzles swivel up and down for pitch, and the left pair against the right for roll, 18° either way. With the afterburners lit they also tip a little so the push goes through the centre of mass, so cutting them at twice the speed of sound doesn't drop the nose.
  - **Afterburners on the left trigger** (or Shift), once the right trigger is all the way in: up to 4 MN an engine on top of 300 kN dry, never pushing it along harder than 3 g. About **745 m/s** (Mach 2.2) 1 km up, where the drag holds it; about 11 km up, where the air is thin, it reaches **1,200 m/s**, where the afterburners ease off.
  - **Four guided bombs** (500 m blast, about 7.5 t each) in the two forward bays. Each has its own seeker looking for ground targets and steers itself down onto a vehicle once it is let go; bombs let go together split the vehicles between them. **Y** (or 1) drops the next one, **X** (or 2) all that are loaded. The bay doors open first and close behind them, and fresh bombs hang 4 s later. Only from 800 m or more above the ground, where the blast can't reach the bomber. In the test, one bomb let go 1.5 km up and 6 km short of a site wiped out its four vehicles (a 500 m blast needn't land close: it came down 130 m from the middle); the next four, let go together, split over a second site and wiped that out too.
  - **Four air-to-air missiles** in the aft bay, homing on air targets as the J-27's do: **RB** (or R) lets all four go at once, split over the blimps ahead, and they reload 3 s later. In the test, one salvo brought down four blimps 0.7 to 2.1 km away.
  - **Two radars** in the nose, drawing both lock boxes on the screen: one for air targets (red, 6 km, 30° either way) and one for ground targets (orange, 12 km, 60°).
  - Gear up by itself past 50 m and down below 35 m (D-pad up or G by hand), flaps that droop with the gear down below 150 m/s, an air brake, and a boarding ladder on the left beside the pilot, who sits front left as in the real one. Hold the right trigger on the runway and pull back from about 85 m/s: it lifts off at about 95 m/s.
- **Ground targets**: armoured vehicles at up to three sites round you, 2 to 5 km away, on open dry ground clear of the towns and airfields. Tanks (3,000 HP), armoured carriers (1,800), missile launchers (1,500) and supply trucks (900), four to six at a site, drive slowly about it. Guns and blasts wear them down; at nothing one blows up and burns out as a blackened wreck. A wiped-out site is cleared away a minute and a half later and a new one comes a minute after it was wiped out. A red cross in a ring marks each site on the mini map and the full map. Switch them off in Settings (World).
- **Seeker: Looks for** air targets or ground targets. Set to ground targets, it locks the armoured vehicles, and steers a bomb (or anything) onto them as it does a missile onto a blimp.
- **Both lock boxes at once**: a build with seekers for both kinds of target shows both, the ground radar's in orange with its own status line (GROUND SEEKER) and a count of the bombs homing.
- New blimps are put straight where they appear, instead of joining the world at its middle for a moment and sweeping through whatever is there.

#### B-1B controls

| Controller | Keyboard | |
| --- | --- | --- |
| Left stick | W S A D | Pitch and roll (and nose-wheel steering, slowly, on the ground) |
| D-pad left / right | Z X | Yaw |
| RT | K (full), M (cruise) | Throttle, 300 kN an engine |
| LT | Shift | Afterburners, once the right trigger is all the way in (up to 4 MN an engine) |
| LB | V | Wings back or forward (they stay back past 320 m/s) |
| Y | 1 | One guided bomb, the front bay first (800 m or more above the ground) |
| X | 2 | Every loaded bomb at once |
| RB | R | In the air: all four air-to-air missiles at once. On the ground: reverse thrust (also N) |
| D-pad down | Q | Air brake |
| D-pad up | G | Gear up or down by hand (it also goes by itself) |

### New in Build 39

- **Faster with big builds.** The work done every physics step (240 a second) is about half what it was, so the J-27, SR-71 and F-14 no longer hold the frame rate down as they did. Measured per physics step, flying, on the same machine:

  | Build | Before | After |
  | --- | --- | --- |
  | J-27 (870 parts, 452 logic gates) | 8.7 ms | 4.4 ms |
  | SR-71 (566 parts) | 5.2 ms | 3.0 ms |
  | F-14 (536 parts) | 5.4 ms | 3.3 ms |

  - **Logic**: a gate that isn't in a loop now runs once a step instead of up to four times (a PID reading its own output no longer counts as a loop), gates read each other's outputs straight from where they are kept, and the commonest operations are picked first. Gates in loops (a latch whose output feeds back into it) still run until they settle, and stop as soon as a pass changes nothing. Light panels and instruments follow along once a drawn frame instead of every step, and only touch the renderer when they change. Every build behaves as before.
  - **Stress**: the load tree is kept as flat arrays, so the check every 4 steps runs about three times faster, with the same results.
  - **Air**: each body's motion, wind and air density are worked out once per body rather than per panel, and its panels' forces are added up and put on in one go.
  - **Traffic** more than 600 m away moves every fourth step, four steps' worth at a time.
- **VSync is adaptive**: in step with the screen while the game keeps up, but a frame that runs a little late goes out straight away instead of waiting for the next refresh (which halved the frame rate).
- **Sun shadows in two cascades** instead of four (the sharp one out to 50 m): every part of a big build was being drawn into each cascade.
- `tools/perf_bench.gd` times a build in flight, subsystem by subsystem; `tools/perf_nodes.gd` times the rest of the world's nodes.

### New in Build 38

- **Blimps** cruise about the sky: a few at a time (up to 5) within about 4 km of you, 300 to 1,500 m above the ground, climbing over hills. Three kinds, each with its own health: the **small blimp** (36 m, 1,500 HP), the **blimp** (60 m, 3,000 HP) and the big **airship** (110 m, 6,000 HP). Guns and blasts wear them down; at nothing one catches fire, loses its lift and comes down burning, nose first, going up in a fireball where it lands. Another takes its place a minute later. Switch them off in Settings (World).
- **Seeker** part (Combat): a homing head for air-to-air missiles. It locks the air target nearest to where it points, within its cone and range, and puts out Locked, Bearing, Elevation, Distance, Closing speed, the target's Health and Near (a proximity fuse). Set to steer **When let go**, it turns the payload it is on toward the target once a reload gate lets go of it, leading a moving target, up to its turn limit in g. Seekers let go together split the targets between them where there are enough. Set to **Never**, it only looks: a radar.
- **Lock box on the screen**: sitting in a build with a seeker, a red box marks what it has locked, with the target's name, distance and a health bar; light brackets mark anything else it could lock, and yellow diamonds what your missiles are chasing.
- **J-27: homing missiles.** A radar in the spine locks the blimp nearest the nose (6 km, 30° either way), and each of the four missiles has its own seeker: one press of **RB** lets all four go at once, and they split over up to four blimps, home in at up to 30 g and go off on contact or within 15 m. In the test, one salvo brought down four blimps 1.6 to 3.4 km away.

### New in Build 37

- **J-27** in the saves folder: a twin-engine fighter with forward-swept wings, small flat canards beside the cockpit, a long pointed nose, two big round engines set wide apart, and two small delta fins canted 45 degrees inward on top of the engines at the back, which turn as rudders. Built from the new **cobalt-titanium alloy** throughout (the landing gear is steel).
  - **The fastest plane in the game**: about 1,080 m/s down low, where the air is thick, and the game's new top speed of **2,000 m/s** from about 11 km up. The afterburners give it no more than 6 g of push along its path (and less if it is already pulling hard), so it never crushes itself getting there: from 150 m/s to 2,000 m/s takes about 35 s.
  - **Thrust vectoring**: both nozzles swivel up and down for pitch, and each against the other for roll (there is hidden sideways push for yaw too). The engines' thrust is turned in the physics as the nozzles show.
  - **Normal and hyper mode.** It flies like an ordinary fighter (nozzles 15°, canards 20°, flaperons 25°, tail fins 20°, 9 g, eased off past 22° angle of attack) until the **throttle and the afterburner are both all the way in**, or **LB** (or H) switches hyper mode on: then the nozzles open out to 45°, the canards to 55°, the flaperons to 50° and the tail fins to 40°, it pulls up to 13 g, and below about 150 m/s it pitches as fast as you ask, right past the stall: cobras, flips end over end and very tight turns. A cyan light on the glare shield shows it. LB again switches it off. Far past the stall the afterburners hold back to 2.5 times its weight.
  - **Four hidden missiles** in a bay under the body: **RB** (or R) in the air opens the doors and lets all four go at once, as the SR-71's do, lighting them once they drop clear. They reload behind closed doors 3 s later. Only 20 m or more above the ground. On the ground RB is reverse thrust.
  - **Flaperons** in four steps along each forward-swept trailing edge, split top and bottom so they open as air brakes (D-pad down or Q) and drag rudders, and droop as flaps on the runway and with the gear down below 130 m/s.
  - Gear up by itself past 40 m and down below 30 m (D-pad up or G by hand), a boarding ladder on the left, a camera at the pilot's eyes, and the same throttle and stick as the F-14 and SR-71. Pull back from about 70 m/s; it lifts off at about 95 m/s on the right trigger alone, much sooner with the afterburner.
- **Cobalt-titanium alloy** material: an aerospace alloy with a yield strength of 6,000 MPa (Kevlar, the next strongest, is 1,500) and 300 HP per kg, so it is also by far the toughest in a crash. Its density is 220 kg/m³: a game part is solid all through, so a real metal's density would make a fighter weigh hundreds of tonnes; this light figure stands for the alloy's hollow structure and gives a J-27 weighing about 62 t.
- **Top speed raised to 2,000 m/s** (from 750), and the test stand's wind tunnel to match. The F-14 and F-14 Mark 2 still ease their afterburners off at 750 m/s, as they were built for.
- **SR-71: a bit faster.** It now eases off at 1,760 m/s rather than the old limit, which it reaches high up (about 15 km), where the air is thin; down low the drag still holds it to about 830 m/s. Its afterburners no longer push it along harder than 3 g, so thin air can't let them crush it.

#### J-27 controls

| Controller | Keyboard | |
| --- | --- | --- |
| Left stick | W S A D | Pitch and roll (and nose-wheel steering, slowly, on the ground) |
| D-pad left / right | Z X | Yaw |
| RT | K (full), M (cruise) | Throttle, 400 kN an engine |
| LT | Shift | Afterburners, once the right trigger is fully in (up to 14 MN an engine). Both all the way in: hyper mode |
| LB | H | Hyper mode on or off |
| RB | R | In the air: all four homing missiles at once, split over the targets the radar can see. On the ground: reverse thrust (also N) |
| B | Left mouse button | Both machine guns (Build 41) |
| D-pad down | Q | Air brake |
| D-pad up | G | Gear up or down by hand (it also goes by itself) |

### New in Build 36

- **SR-71 Blackbird** in the saves folder: a 1.5x scale Blackbird, 49 m long, built to the published drawings. Its chines run from the nose out into the wing; the nacelles have their inlet spikes, swivelling nozzles and the fins canted 15 degrees in. Everything above the chine line is smooth curved shapes.
  - **Engines like the F-14's**: the right trigger is the main thrust (700 kN a side), the left trigger adds the afterburners on top (up to 9 MN a side). From 120 m/s it reaches the game's top speed (about 748 m/s) in about 25 s, even low down, and holds it there.
  - **Pitch and roll thrust vectoring**: the nozzles swivel 8 degrees with the stick. On the runway the stick swivels them too, which lifts the heavy nose. Rotate from about 70 m/s; it lifts off at about 110 m/s. Past 6 degrees nose up on the runway the stick eases off, so the nozzles don't scrape.
  - **Hidden missiles**: four, in two bays under the body behind doors. One press of **Y** (or R) opens every bay, lets all four go at once, lights them as they drop clear, and closes the doors. A bay reloads behind closed doors 3 s later. Only 20 m or more above the ground.
  - **The gear**: the nose leg slides up into its well and the main legs swing forward into theirs. Up by itself past 50 m, down below 35 m, and D-pad up (or G) by hand, like the F-14.
  - **Boarding ladder** on the left by the cockpit; it folds away once the engines run or the gear is up.
  - **Yaw** comes from differential thrust and the stability system turning the nose into the airflow, as the B-2's does. On the takeoff roll it holds the heading.
  - The same buttons as the F-14, less the wing sweep (see below).
- **Camera** part (Misc): link a seat's Occupied output to it, and seated in first person the view comes from the camera and turns with the build. It weighs nothing, is hidden once spawned, and can sit inside anything, so put it at the pilot's eyes inside the canopy and the view looks out through the glass. Its field of view is a setting. **The F-14, F-14 Mark 2, B-2 and SR-71 all have one**, so first person now works properly in all of them.
- **New shapes** (Advanced): **curved wedge** (a wedge whose slope is a curve, level at its tall end), **rounded wedge** (the same, rounded across as well, matching a half cylinder behind it: one smooth canopy), **half cone** and **tapered half cylinder** (smooth tapering halves, for noses, tails, fairings and chines).
- **The F-14's canopy** is now one smooth shape: a rounded windscreen, the bubble and a rounded fairing behind, in place of the flat triangle.
- **Reverse thrust**: RB (or N) on the ground pushes the F-14, F-14 Mark 2, B-2 and SR-71 gently backwards, for the taxiway.
- **Wild Horse Island**: the runway is half as wide again (45 m, from 30), and the trees are cleared to 100 m either side of its centreline (from 60) and 250 m past each end (from 120). A **taxiway**, 20 m of asphalt, now runs about 780 m from the build pad to the runway's apron, graded no steeper than 8 %, so small planes can taxi all the way.

#### SR-71 controls

| Controller | Keyboard | |
| --- | --- | --- |
| Left stick | W S A D | Pitch and roll (and nose-wheel steering, slowly, on the ground) |
| D-pad left / right | Z X | Yaw |
| RT | K (full), M (cruise) | Throttle, 700 kN an engine |
| LT | Shift | Afterburners, once the right trigger is fully in |
| Y | R | All four missiles at once |
| D-pad down | Q | Air brake |
| D-pad up | G | Gear up or down by hand (it also goes by itself) |
| RB | N | Reverse thrust, on the ground |

### New in Build 35

- **The B-2 flies properly now.**
  - **Thrust vectoring.** Each of its four engines now swivels up and down 20° on its own servo, just behind the wing root. All four swing together for pitch, and left against right for roll.
  - **Differential thrust.** Each side's pair of engines has its own throttle, and the stability system opens one side up and the other down to yaw. The drag rudders still help.
  - **Yaw stability.** A flying wing has no fin, so it used to swing its nose about and slide sideways through the air: by full throttle it was flying nearly 40° sideways. Now the stability system reads the sideslip and swings the nose into the airflow, as a fin would. Hands off, it holds its heading with the slip within half a degree, and turns are coordinated.
  - **Roll** is nearly twice as fast: 17 to 20° a second at full stick, up from 11. The elevons move faster, and the inner pair now take the full roll command. **Pitch** answers the stick properly, up to its 1.5 g limit.
  - **Let go in a turn** and it holds the bank, its height and the turn. Let go wings-level and it stays wings-level on its heading.
  - The engines only swivel once it's flying: on the runway the stick moves the elevons alone, so the nose doesn't snatch up on rotation and drag the missiles. Pull back from about 80 m/s; it lifts off at about 88 m/s.
- **F-14 and F-14 Mark 2: the gear goes up by itself** as the jet climbs past 50 m above the ground, and comes down by itself as it sinks below 35 m. **D-pad up** (or G) still raises or lowers it by hand any time off the ground. Your choice holds until the next time the jet climbs or sinks past those heights.
- **Speed sensor**: three new outputs, its speed through the air (the wind taken off) along its own axes: forward, sideways (right +) and upward. Sideways over forward is how far a build is slipping sideways (what the B-2's yaw stability flies on); upward over forward, its angle of attack.

### New in Build 34

- **F-14 Tomcat Mark 2** in the saves folder: the F-14 armed to the teeth.
  - **Ten missiles**, five a side: the two under each glove and three more under each nacelle. Each reloads every half second, as fast as the B-2's. A tap of Y (or R) fires one; hold it and they keep coming, eight a second, the sides taking turns
  - **Two bombs** in tandem under the tunnel between the engines, about a tonne each, dropping with normal physics. X (or B) drops one, the back one first; hold it to keep dropping as they reload (every 2 s). They drop only 160 m or more above the ground
  - **Four nose guns** (twice the F-14's), on B or the left mouse button. The cannons are as before, on A
  - **Every warhead a 100 m blast**, missiles and bombs alike. A missile's warhead arms 2 s after launch, by when it is about 200 m ahead (a 100 m blast reaches the pilot out to 151 m). Anything it hits before that, it hits as a dud
  - About 59 t to the F-14's 48 t: pull back from about 80 m/s on the runway and it lifts off at about 100 m/s; flat out it reaches about 685 m/s
- **Missiles and bombs are duds until armed**: a payload a reload gate has let go is not armed until its safe time is up, so one that smashes into something close by no longer explodes when it breaks up. Ordnance still on the rail goes off as before if the plane is wrecked

#### F-14 Mark 2 controls

As the F-14, plus:

| Controller | Keyboard / mouse | |
| --- | --- | --- |
| Y | R | Missiles: tap for one, hold for eight a second |
| X | B | Bombs: tap for one, hold to keep dropping (160 m up or more) |
| B | Left mouse | The four nose guns |
| A | F | The cannons |

Don't fire at anything much closer than 200 m: it will be a dud.

### New in Build 33

- **B-2 Spirit** in the saves folder: a full-size flying wing, 52 m across, in dark grey, with a hatch and ladder underneath, landing gear that goes up by itself above 50 m (and comes down below 35 m), and a centre body full of bomb bays:
  - **43 small bombs** (about 750 kg each, 100 m blast) in a grid of bays, each a reload gate that hangs a fresh bomb 2 s after it drops one
  - **One huge bomb** (6.5 t, 500 m blast) in the middle, reloading in 3 s
  - **Four missiles** under the wings that fly straight ahead, reloading every half second
  - Every controller button drops part of the array (see below). Bombs drop only high enough that their blast can't reach the plane: small ones from 160 m above the ground, the big one from 800 m
- **To runway**: a new button beside Spawn (and in the pause menu) takes the whole build to the start of the nearest runway, level and facing down it; press again for the next runway. See [To runway](#to-runway)
- **Reload gate**: a Reload time input to change how fast it reloads as you go, a push-off speed that throws the payload clear of the rail, and a dropped payload is no longer hurt by its own build's blasts (so a stream of bombs can't set itself off back up to the bomber)
- **The stress model counted thrust and lift four times over** (they were added up over the four ticks between checks): fixed. Builds are now as strong against their own engines and wings as they should be
- **Faster logic and bombs**: gates are worked out once at spawn and in the order signals flow, so logic takes about a third of the time it did; dropped bombs skip the stress model and have lighter drag, impact detectors and explosives, so hundreds can fall at once
- Distance sensors with a long range no longer cost more to run
- **Ladders work everywhere**: they could only be climbed once a build was spawned, and did nothing on the build pad. Now they can be climbed on the pad while building, on a spawned build, and on fleet vehicles. **Climbing down** is new: pull back (S, or the left stick back) to climb down at 2 m/s and step off at the bottom, or jump while pulling back to push off

#### B-2 controls

| Controller | Keyboard | |
| --- | --- | --- |
| Left stick | W S A D | Pitch and roll (and nose-wheel steering, slowly, on the ground) |
| | Z X | Yaw (differential thrust and the drag rudders; also steers on the ground) |
| RT | K (full), M (cruise) | Throttle, 250 kN an engine |
| | Q | Air brake |
| A | 1 | Every small bay: the carpet |
| Y | 2 | The 500 m bomb |
| X | 3 | Middle row |
| B | 4 | The three middle columns |
| LB / RB | 5 / 6 | Left / right half |
| D-pad up / down | 7 / 8 | Front / back row |
| D-pad left / right | 9 / 0 | The two outermost columns on the left / right |
| LT | R | Missiles |

Hold a bomb button and those bays keep dropping as fast as they reload. Fly at least 160 m above the ground for the small bombs and 800 m for the big one. To take off, press To runway, run the throttle up, and pull back at about 80 m/s.

### New in Build 32

- **Reload gate** part (Combat): whatever is built on its rail (its top face) rides along welded to it until Release lets it go, then an identical copy is rebuilt on the rail after the reload time (3 s by default), wired to the same controls. Set how many reloads it has (0 for no limit) and how long explosives on it stay safe after letting go, so a missile can't blow up the plane that fired it. Outputs Loaded and Reloads used
- **Ladder** part (Structural): walk into it, or hold jump against it, to climb at 2 m/s; pull back to climb down, and push on at the top to step off. Its Stowed input folds it away (hidden and not solid)
- **Pulse** mode for key input blocks: on for one physics tick each press, for stepping through things
- **F-14 Tomcat, faster and easier to board:**
  - The wings now sweep back the right way.
  - A boarding ladder on the left by the cockpit. It folds away once the engines run or the gear is up.
  - **Right trigger** (or K for full power, M for cruise): 500 kN a side.
  - **Left trigger** (or Shift): afterburners, only once the right trigger is fully in. Up to 5 MN a side. They spool over about 4 s and ease off at speed so the airframe isn't crushed, and it reaches the game's top speed of about 740 m/s (best high up).
  - **D-pad up** (or G): gear up once airborne, and again to lower it. (From Build 35 it also goes up by itself past 50 m and comes down below 35 m.)
  - The four missiles sit on reload gates and the trigger fires the next loaded one. They are now heavier aluminium so they outrun the jet.

### New in Build 31

- **Xbox and PlayStation controllers** (USB or Bluetooth): left stick walks, right stick looks, A jumps, Y sits, View stands up (or spawns), Menu pauses. See [Controller](#controller)
- **Controller input** part (Logic): binds any button, stick, trigger or D-pad direction to a build. Sticks and triggers give smooth numbers with a dead zone, a response curve and a scale, and two controls can make one number (D-pad left and right, say); buttons can hold, toggle or pulse
- **F-14 Tomcat** in the saves folder: black balsa with red trim, swing wings, split door-hinge flaperons, elevators and rudders under one PID stability system, twin vectoring nozzles with hidden thrusters and engine glow, retracting gear with sliding doors, depleted-uranium cannons, nose guns and four missiles
- **Depleted uranium**: a new material, 19,050 kg/m³, for dense cannon shells
- **Stronger load paths in the stress model**: each part now hangs on the widest weld it has to the rest of the body, from the heaviest part near the centre of mass, so a wall welded along its whole edge no longer hangs from a corner it happens to touch
- **Seated, a build's keys are its own**: if one of its input blocks uses M, M no longer opens the map as well (Space and Esc keep their jobs)
- Fixed a spawned build sometimes flying apart when it landed on its pistons, and an error when a damaged part's smoke was cleared

### New in Build 30

- **The real trees of Flathead Lake**, fifteen kinds placed by where they grow: black cottonwood, quaking aspen, paper birch, Douglas hawthorn and serviceberry on the shore; ponderosa pine, Douglas-fir and Rocky Mountain juniper on low, dry, south-facing slopes; Douglas-fir, western redcedar, western larch and Rocky Mountain maple where it's low and shaded; lodgepole pine and larch higher up; Engelmann spruce and subalpine fir, then mountain hemlock near the tree line. Larches and the broadleaf trees turn their own autumn colours and stand bare in winter
- **Light and air**: ambient light from the sky (blue from above, darker from below), soft contact shadows (with the Shadows setting), a little glow round bright lights, haze that glows toward the sun, and morning mist over the lake, thickest at sunrise in spring and autumn and after rain

### New in Build 29

- **Merged drawing**: each spawned body's plain parts are drawn as one mesh per material (a 38-part build went from 38 draw calls to 1); parts that need their own look (scorch marks, the stress view) come back on their own
- **Town buildings** have windows on every storey, a door, gabled roofs on houses and parapets on flat roofs
- **Cottonwoods** along the lakeshore: broad leafy crowns that turn gold in autumn and go bare in winter
- **Water**: clearer, greener shallows and foam lapping at the shore
- **Instrument** part (Logic): a dashboard dial showing airspeed, altitude, an artificial horizon, fuel, or any linked value

### New in Build 28

- **Collision follows each part's real shape**: triangle panels are solid only where the triangle is; rings, pipes, arches and curves keep their holes when spawned; parts weld only where their shapes really meet
- **Glass, acrylic and diamond cast no shadow**
- **Faster birds**: far flocks update less often and birds past 1.5 km aren't drawn (about 1.6 ms down to 0.7 ms a frame)
- **Traffic looks like traffic**: cars with a bonnet, cabin, glass, wheels and bumpers; light planes with a round fuselage, tapered wings, tail, propeller and wheels

### New in Build 27

- **Three save slots** after Play, each keeping its money, races won, missions, bird guide and clock; switch slots from the pause menu
- **Missions board** (J): races not yet won, cargo runs and photo jobs, with markers on the full map (M) you can click for details and a waypoint
- **Birds of Flathead Lake**: 23 real species, as common or rare in the game as they are in life, with nests where each kind really nests (eggs in spring, chicks in summer). The **camera** (C) takes photos into a photos folder; photographing a bird ticks it off in the **bird guide** (B), which keeps in-game facts and real-world facts apart
- **Fuel stations** at the airports, by the town roads and at the docks: park in the green circle, get out and press F at the pump to fill up or spend a set amount
- **Damage effects**: smoke and scorch on hurt parts, burning fuel tanks that can explode, coughing engines, sparks on metal
- **Ghost racing**: race a see-through copy of your best run, in the build you used, on races you have won
- **Seasons you can see**: the lake freezes in winter (thick enough to drive on near the shore), wildflowers in spring, sailing, speed and fishing boats in summer, and **boat races** from Skeeko Bay, Melita, Cromwell and Shelter Islands and Polson
- **Bigger disasters**: an eruption column 15 km tall seen from anywhere, molten rocks lobbed kilometres, tornadoes 3 km tall, a tsunami wall 2,500 m high, a hurricane eye wall over the lake; an event distance setting for how far away they happen. A crater that burns anything that goes in
- **Build tools**: Scale (6) with handles to pull, Sub-assemblies (7) with a menu of little turning models to drag into a build, G to grab the selection; input, logic and PID parts go weightless and invisible once spawned
- **Inspector** (8, while spawned): logic links lit by their signals, shafts and gears ringed by load with rpm and torque, jammed gear trains in red, fluid pressure and flow, and a live card for the part under the pointer
- **Performance overlay** (F3): milliseconds per frame by subsystem, the heaviest picked out with what in your build is behind it
- **Test stand** beside the pad: a dyno (torque and power against rpm) and a wind tunnel up to 2,000 m/s (lift, drag, side force and pitching moment through an angle-of-attack sweep), with CSV files in a logs folder
- **Failure log** (L): every break, crash and jam explained, for example "Steel shaft (part 12) broke: 412 MPa at its joint, past steel's 400 MPa limit, turning at 4,200 rpm"
- **Looks**: a jointed character that runs, swims and sits; drawn textures for every material (wood grain, weaves, brushed metal, brick...); see-through glass, acrylic and diamond tinted by their colour; a moon with seas, craters and phases
- **Fixes**: ring gates in races count reliably; caves are sealed so you can't fall through; spinning parts were capped at 450 rpm by the physics engine, now about 4,800 rpm

Working now:

- **The map: Flathead Lake, Montana, at true size**, built from real elevation data. You start on Wild Horse Island, with the build pad and hangar on the flat bench above Skeeko Bay. See [The map](#the-map).
- A 64 m × 64 m build pad with a 0.25 m grid (256 × 256 cells, 128 cells high)
- A jointed low-poly character who walks, runs, swims and sits, and steps up ledges two blocks high, with a camera that scrolls from first person out to a wide third-person view
- A steel hangar behind the start point (56 × 40 m, 15 m to the eaves), with exposed I-beam frames, roof trusses and cross-bracing inside and a 44 m roller door facing the build pad. The **Open hangar** button at the top of the screen rolls the door up and back down.
- Sitting: walk up to a seat and press E to sit in it, Space to stand up
- **Respawn** (button at the top, or P) puts you back in front of the hangar from anywhere, at full health
- **Health and the replay.** You can be hurt by crashes, falls, blasts, lava and turns past 20 g, and you heal slowly. Key **0** (once something is spawned) replays the last 30 seconds from a camera that follows what you were riding; a big crash plays it on its own, and so does dying, after which you come back at the hangar. See [Health and the replay](#health-and-the-replay).
- **Weather, seasons and disasters** (the **Weather** button): rain, thunderstorms with lightning, snow, fog, gusty wind that every wing and body feels, waves on the lake that boats ride, a year of seasons every 10 game days, and tornadoes, hurricanes, tsunamis, earthquakes and a volcano. See [Weather and disasters](#weather-and-disasters).
- **Races and cargo runs for cash**: air races from 100 to 500 m/s at five airports and car races on the highway at three towns, against rivals who boast when you get close; cargo to fly between any two airports. See [Races, cargo and cash](#races-cargo-and-cash).
- **Traffic**: cars on the highways near you and light planes flying between the airports
- **Six caves** with tunnels wide enough to drive down into huge caverns and deeper crystal caverns below them
- **The Polson bridge rebuilt big**: a cable-stayed bridge over the Flathead River with two 72 m towers and a deck that humps 16 m over the water
- **The stress view** (key 9): every part coloured by its load, blue to red at breaking point; overloaded parts break off
- **Sub-assemblies** (7): save a selection (a wing, an engine pod) and drag it into any build
- **New parts**: graph screen (plots up to four signals, on the part and on your screen), electromagnet, winch and hook, and coupler (with fuel transfer for mid-air refuelling)
- Top speed for bodies raised to 750 m/s (it was the physics engine's 500 m/s)
- **A title screen** when the game starts (Play, Parts guide, Settings, Quit), and a **pause menu**: Esc (once the cursor is free; in first person the first Esc frees it) pauses the game with Resume, Parts guide, Settings, Back to the build pad, Title screen and Quit.
- **Settings** (button at the top, or from the menus), in four tabs, saved between runs. *Display:* frame rate (VSync, a limit from 1 to 240, or unlimited), resolution (50 to 100%), edge smoothing (off, 2×, 4×), shadows, tree distance, frames per second on screen, and quick presets for a laptop or a desktop. *Sound:* master, effects, machines, wind and nature, and clicks. *World:* day and night, always day or always night, and jump to a time. *Controls:* every key.
- **The parts guide** (F1, or the Guide button): a page for every one of the 78 parts saying what it does, how to use it and where its limits are, with its default size, every setting (units, default and range) and every input and output, plus pages on how welding, signals, fluids, flying, water, damage, the map and performance work. Search finds parts by name or by anything on their page.
- **Sound.** Guns, cannons, explosions and buildings coming down; motors, propellers, jets, rockets and thrusters that rise in pitch and volume as they work harder, heard from where they are; a pop for every firing of a combustion cylinder; wind that rises with your speed; birds by day and crickets at night; clicks and knocks for the interface and for placing and removing parts. Every sound is made from scratch by `tools/make_sounds.py`, so nothing was downloaded.
- A mini map in the top-right corner, north up, drawn over the real lake, with the islands, airports and buildings labelled. It zooms out as you speed up, from 600 m across standing still to 12 km across in a fast plane.
- Grass round the pad, and about 600,000 pines across the islands and the land inside the wall, built near the camera as you go
- All five tools: Place, Delete, Config, Transform and Paint
- A parts menu that stays out of the way: category tabs up the left edge, with the parts list opening beside them only while a tab is open
- A placement ghost that shows the part's own X, Y and Z axes in red, green and blue, so you can see which way it faces as you turn it
- **Basic Spawn:** the build is welded into rigid bodies that fall under gravity, collide, and can be pushed around by the character. Hinges turn.
- Twenty-two shapes in three groups. Basic: block, wedge, triangle wedge, cylinder, sphere. Structural: half block, plate, post, rod. Advanced: corner wedge, inverse corner, pyramid, cone, tapered cylinder, hemisphere, half cylinder, convex curve, concave curve, arch, ring, pipe, torus.
- All eighteen mechanical parts work once spawned: motor, servo, door hinge servo, hinge, ball joint, bearing block, piston, solenoid, spring, gear, bevel gear, rack, belt pulley, crankshaft, wheel, linkage bar, clutch and brake
- All four combat parts work once spawned: machine gun, large cannon, ammo generator and explosive block. Parts have health, and a body that loses parts breaks into separate chunks.
- **All twelve logic parts work once spawned** (see [Logic and sensors](#logic-and-sensors)): input, boolean gate, number logic, PID controller, PWM generator, speed, altitude, attitude and distance sensors, impact detector, light panel and vanish block
- **The propeller and lift-gas tank work.** A propeller on a motor pulls along its spin axis according to its speed, blade count and pitch, and loads the motor in return. A lift-gas tank lifts straight up by its setting per block, scaled by its Amount input, and weakens as the air thins.
- **The fluid and engine parts work** (see [Fluids and engines](#fluids-and-engines)): fuel tanks, pumps, valves, pipes, hydraulic and gas cylinders, pressure tanks, combustion cylinders for engines you build yourself, jet engines from a compressor, combustor, turbine and nozzle, fuel-fed thrusters and solid rockets
- Thirty materials with real densities, from foam to gold, plus free choice of color, and two special ones: **Frictionless surface** (nothing grips it, and once spawned it cannot be moved or damaged) and **Cobalt-titanium alloy**, an aerospace alloy four times as strong as anything else, light because a part is solid all through and it stands for hollow structure
- Resizing any part in steps of 0.005 block (1.25 mm), with live volume, mass and health
- Total mass and a center-of-mass marker for the whole build
- Saving and loading builds as shareable text files
- Undo and redo for every change, up to 100 steps back
- Signal linking in the Config tool: connect any part's input to another part's output, with lines showing the links. Links are stored and saved now and carry signals once Spawn and Logic are built.
- Settings for every functional part in the Config tool: motor torque and speed, piston lengths, speed and easing, gear teeth, light color, blast radius and so on. They are stored and saved now and take effect once Spawn is built.

### Health and the replay

You have 100 health, shown low in the middle of the screen. Hard knocks hurt: a change of speed faster than 20 g averaged over 50 ms drains it at 40 health a second per g over, so a fall of about 20 m or a crash at about 25 m/s hurts badly, and a fall of 60 m or a crash at 35 m/s kills. A long turn past 20 g hurts too. Blasts hurt out to half again their radius, and lava and lava bombs burn. Health comes back at 4 a second once you have gone 6 seconds unhurt. The wind pushes on you on foot: you stagger in a gale and a tornado picks you up. Settings → World can turn hurting off.

The last 30 seconds of every spawned body and of you are always being recorded, 30 times a second. Press 0 once something is spawned to play them back with the game paused: drag to turn the camera, wheel to zoom, Restart, Speed (1x, 2x, 0.25x, 0.5x) and Skip (or Space or Esc). Parts that broke off show whole until the moment they broke. A crash that costs 35 health in a moment while you ride plays the replay on its own; dying plays it and then puts you back at the hangar, and loses any race.

### The stress view and structural failure

Key 9 while spawned colours every part by its load: blue easy, through green and yellow, to red at its breaking point; the left of the screen shows the most loaded part. Each part carries its weight and its share of the body's acceleration and turning, plus the thrust, lift and contact forces put straight on it; the parts form a tree out from the heaviest part near the centre of mass, each joining by the widest weld it has to the tree so far, and each passes its load through the face it shares with the next, as stress = force ÷ area + bending moment ÷ section modulus. Strengths are real: balsa 10 MPa, wood 40, aluminium 270, steel 400, titanium 880, carbon fibre 600, Kevlar 1,500 (and the game's cobalt-titanium alloy 6,000). With structural failure on (Settings → World), a part past its strength for two checks in a row breaks off.

### Weather and disasters

Open the Weather window with the Weather button. On Auto the weather changes every few minutes, by season: clear, cloudy, rain, thunderstorm (lightning, and thunder heard at the speed of sound), snow or fog. You can set it, set the season, or set the wind's speed and direction yourself.

- **Wind** blows everywhere with gusts and grows with height (the 1/7 power law). Wings, propellers and every body's outline feel the air's speed relative to them.
- **Waves** grow with the wind: four swells travelling with it, the same in the water you see and in the buoyancy, about 1 m high at 10 m/s and up to 3.5 m.
- **Seasons:** a year lasts 10 game days. The snow line comes down from about 2,350 m in summer to the lake in midwinter, the grass goes gold in autumn and brown in winter, and some trees turn yellow.
- **Tornado:** forms a few kilometres away and wanders your way for about three minutes; 95 m/s winds round its core, air drawn in along the ground and a strong updraft, so it drags cars in and lifts them, and smashes the buildings and towers in its path.
- **Hurricane:** four minutes of 46 m/s winds, driving rain and the biggest waves.
- **Tsunami:** an earthquake under the lake far out, then a 14 m wave spreading at 55 m/s that lifts and carries boats and runs up the shore.
- **Earthquake:** the ground shakes; loose things hop about.
- **Volcano:** the tallest mountain inside the wall (2,063 m, west of Lakeside), its summit hollowed into a glowing crater. When it erupts it rumbles, blows, throws glowing lava bombs that burst where they land, sends six rivers of lava down the steepest ground, and its ash darkens the sky for kilometres.

With random disasters on (Settings → World), one strikes on its own every 20 to 40 minutes, announced with where it is.

### Races, cargo and cash

People stand under signs at every airport, and beside the highway in Polson, Bigfork and Lakeside. Walk up and press E.

- **Air races:** Rookie Loop at Wild Horse Island (rivals at 100 m/s), Island Hopper at Polson airport (200), Lake Circuit at Bigfork airport (300), Mountain Gauntlet at Somers Mountain airport (400) and Speed Demon at Lakeside Ridge airport (500). Pick one of your saved builds: it is put on the runway, you are sat in it, and after a countdown you race three rivals through a loop of rings in order and back over the airport. The next ring is yellow with a beam of light over it; the last is green.
- **Car races:** the same on the highway, through gates every 600 m: Polson (34 m/s), Bigfork (48) and Lakeside (65).
- **Rivals** fly or drive a smooth line at their own top speed, slowing for turns tighter than they can take. Get close and one boasts in a big bubble and speeds up by up to 20 m/s for a few seconds.
- **Prizes:** first wins the race's prize, second half, third a quarter; best times are kept. F2 gives up; dying loses.
- **Cargo runs:** from any airport to any other, a light, medium or heavy crate. Carry it however you like (a cargo bay, a magnet, a winch hook) and set it down gently in the green ring at the other end. Pay by distance and weight, half again if quick; a hard knock smashes the crate.

Cash and best times are kept in the user folder (`profile.json`).

### Fluids and engines

Fluid parts that touch face to face join into a **network**: tanks, pipes, pumps, valves, cylinders and engine parts. A valve that is closed splits the network there (Open input, Amount over 0, or "Open with no input"). A pump runs at its max flow × Rate (−1 to 1; full if Rate is not linked) while On is on (always, if On is not linked). What a network does depends on what is in it:

- **Fuel.** A fuel tank holds its volume in fuel (34 MJ/L and 0.75 kg/L, like petrol, unless you change them), starting at its fill. It weighs its shell (15% of a solid block) plus its fuel, so it gets lighter as fuel burns and the center of mass moves. Level is out in %. Combustors, combustion cylinders (through a pump) and thrusters with "Runs without fuel" off take their fuel from the tanks in their network, and stop when it runs out.
- **Hydraulics.** A fluid cylinder set to hydraulic oil is moved by the pumps in its network: the rod goes out at the pumps' flow over the cylinders' area (back in with a negative Rate), pushing with up to the pumps' max pressure × its area. With the pumps stopped, the oil is locked and the rod holds where it is (up to 20 MPa). Two cylinders on one pump share the flow.
- **Gas.** Pressure tanks and fluid cylinders set to gas share one pressure, by the ideal gas law. A gas cylinder pushes its rod out with (pressure − outside air) × area, so it is an air spring: push the rod in and the pressure rises. A pump in a gas network pumps outside air in, up to its max pressure (or lets it out, run backward).
- **Combustion cylinders** are the heart of a piston engine you build yourself: link the rod to a crankshaft with a linkage bar (ball joints), put a pump and a fuel tank touching the cylinder (or joined to it by pipes), and turn the crank to start it (a motor makes a good starter). The pump sends fuel in, at most what one cylinder of air can burn. With "Fires by itself at the top" on, it fires just past the top of its stroke; or link Spark to your own timing (number logic's Modulo turns the crank's angle into 0 to 360°, and Between makes a firing window). The fuel burns at once and the pressure jumps; the gas expands as the rod goes out, pushing the crank round, then the cylinder breathes out and in near the bottom and squeezes the fresh air (9 to 1) on the way back up. The pump's Rate is the throttle. A cylinder 0.6 blocks across and 0.6 long burns about 0.3 mL a firing, so a pump max flow of about 0.02 L/s per cylinder gives full throttle at a few thousand rpm. Pressure out is in kPa.
- **Jet engines.** A compressor, a combustor, a turbine and a nozzle in one network (with a fuel tank) make a jet. The combustor burns its max fuel flow × Fuel rate (full if not linked). The spool winds up over a few seconds as fuel flows; air flow is air density × the compressor's face area × 100 m/s at full spool; the heat speeds that air up at the ideal efficiency for the compressor's pressure ratio, and the thrust (air flow × the speed the jet gains) comes out of the back of the nozzle, pushing along its −Z like a thruster. Thrust falls as you fly faster. Compressor and turbine put out the spool speed in rpm, the nozzle its thrust. A compressor 4 blocks across with 0.1 L/s of fuel makes about 16 kN standing still; give it 1 L/s for about 50 kN.
- **Solid rockets** light when Ignite switches on and push along −Z with their thrust for their burn time, getting lighter as the propellant burns, then go out. "Never burns out" keeps them going forever.
- **Fuel-fed thrusters** (Runs without fuel off) burn fuel from their network in proportion to thrust, about 0.5 L/s for each 1,000 N.

### Logic and sensors

Link outputs to inputs with the Config tool. On/off signals are 1 and 0; any number other than 0 counts as on. Signals pass through a chain of up to four gates in the same physics tick.

- **Boolean gate:** AND, OR, NOT (of A), XOR, NAND and NOR. **Latch:** A switches it on, B switches it off. **Timer:** when A switches on, the result stays on for the timer length.
- **Number logic:** an unlinked B uses the Constant setting, so "Add" with only A linked adds the constant. Add, Subtract (A − B), Multiply, Divide (A ÷ B, 0 if B is 0), Absolute value (of A), Min, Max, Clamp (A between B and C), Compare (on if A > B), Select (B if A is on, else C), Map range (A from B…C onto 0…1), Modulo (A wrapped into 0 up to B), Between (on while A is between B and C). "Comparison is true" is on whenever the result is not 0.
- **PID controller:** output = Kp × error + Ki × its running total + Kd × its rate of change, where error = setpoint − measurement, held between the lowest and highest output. The running total stops growing while the output is held at a limit, and the rate is taken from the measurement, so a sudden change of setpoint does not jolt it.
- **PWM generator:** a square wave. Output is on for the duty cycle's share of every cycle and off for the rest, at its frequency (up to 120 Hz; the physics runs at 240 steps a second, so higher would be meaningless). Duty (0 to 1) and Frequency (Hz) inputs override the settings while linked, and Enable (on if not linked) stops it with the output off. Phase puts out where it is in the cycle, 0 to 1, as a sawtooth. Link Output to a thruster's On, a motor's direction or a light to pulse them; link a number (a PID's output, say) to Duty to vary the share of time on.
- **Speed sensor:** m/s; also its speed through the air along its own axes: forward (−Z), sideways (right +) and upward. **Altitude sensor:** metres above sea level (the lake is at 881 m). **Attitude sensor:** pitch (nose up positive), roll (right side down positive) and yaw (compass heading, 0 north, 90 east) in degrees, plus each rate in degrees per second, all of the sensor's own forward (−Z) and up (+Y).
- **Distance sensor:** metres from the sensor straight ahead along its −Z to the first part, building, ground or water, up to its range; it reads the range if nothing is there.
- **Impact detector:** puts out its acceleration in g (0 at rest or in steady flight) and switches on for its signal length whenever that passes its trigger level.
- **Light panel:** glows in its color, or in the Red, Green and Blue inputs (0 to 255) if linked, while On is on (always, if On is not linked), and lights up what is around it.
- **Vanish block:** disappears and stops being solid while Vanish is on. With "Comes back when the signal ends" off it stays gone.
- **Propeller:** Speed out is in rpm. Link **Blade pitch** to set its pitch in degrees as it goes (−89 to 89, in place of the setting): a helicopter's collective or a tail rotor's pedals. At 0 it makes no thrust and takes no torque; below 0 it pushes the other way. It collides as the disc its blades sweep, not as its square box.

**Example: an autopilot that holds the nose level.** Put an attitude sensor anywhere on the plane with its blue Z arrow pointing back toward the tail and its green Y arrow up. Add a number logic block set to Constant 0 (the pitch to hold, in degrees) and a PID controller. Link the PID's Setpoint to the number block's Result, its Measurement to the sensor's Pitch, and the elevator servo's Angle to the PID's Output. Set the PID's lowest and highest output to the elevator's travel, say −20 and 20, and the servo's speed to about 300°/s. Start with Kp 1, Ki 0, Kd 0. If the nose runs away instead of coming back, make all three gains negative. Raise Kp until it holds but bobs, add Kd (about a third of Kp) to calm the bobbing, then a little Ki (about a tenth of Kp) to take out any steady offset. Keys linked to the servo's "Go to positive/negative target" still override it, so you can fly by hand and let go. **To hold an altitude,** add an altitude sensor and a second PID in front of the first: Setpoint from a number block (the height above sea level to hold), Measurement from the altitude sensor, output limits −10 to 10 (degrees of climb or dive), Kp about 0.05, Kd about 0.1, and link its Output to the first PID's Setpoint in place of the constant.

## How to run it

1. Download the latest stable **Godot 4** (standard version, 4.6 or newer) from [godotengine.org](https://godotengine.org/download).
2. Download this repository: click the green **Code** button, then **Download ZIP**, and unzip it. If you use Git, clone it instead.
3. Open Godot. In the project manager click **Import**, select the `project.godot` file in the unzipped folder, and open the project.
4. Press **F5** to play.

## Controls

| Input | Action |
| --- | --- |
| W A S D | Walk |
| Shift | Run |
| Space | Jump, or stand up from a seat |
| E | Sit in the nearest seat within reach |
| Enter | Spawn the build, or go back to building |
| Scroll wheel | Zoom between first person and third person |
| Hold right mouse | Turn the camera (third person) |
| Esc | Free the cursor (first person); with the cursor free, pause. Closes the map, guide and settings. |
| F1 | Parts guide |
| M | Open or close the full map. Scroll to zoom, drag to move it, click to set a waypoint, right-click to clear it. |
| P | Back to the build pad |
| 1 to 5 | Place, Delete, Config, Transform, Paint. Press the same key again to put the tool away. |
| 6 | Scale: pull the handles to resize the selection (Shift for whole blocks, Alt for both sides) |
| 7 | Sub-assemblies menu |
| G | Grab the selection and move it with the mouse; Esc puts it back |
| 8 | Inspector (while spawned) |
| 9 | Stress view (while spawned) |
| 0 | Replay the last 30 seconds |
| F3 | Performance overlay |
| L | Failure log |
| J | Missions board |
| B | Bird guide |
| C | Camera (wheel zooms, F changes the filter, click takes the photo) |
| F | Refuel, standing at a pump |
| Ctrl+Z / Ctrl+Y | Undo / redo (also the Undo and Redo buttons, bottom right) |
| Left click | Use the current tool |
| R / T / Y | Turn 90° about X / Y / Z: the part you are about to place, or the Transform selection. The red, green and blue buttons at the bottom left do the same. |

### Controller

An Xbox or PlayStation controller works alongside the keyboard and mouse.

| Controller | Action |
| --- | --- |
| Left stick | Walk |
| Right stick | Look around |
| L3 (press the left stick) | Run |
| R3 (press the right stick) | First or third person |
| A / Cross | Jump |
| Y / Triangle | Sit in the nearest seat |
| View / Create | Stand up from a seat; on foot, spawn the build or go back to building |
| Menu / Options | Pause; the D-pad and A move through the menus, B goes back |
| D-pad up / down | Zoom, on foot |

Seated, every other button, stick and trigger is free for the build's **Controller input** blocks (Logic): pick the control, then Hold, Toggle or Pulse for buttons; sticks and triggers give a number from −1 to 1 (0 to 1 for triggers) times "Value at full push", after the dead zone and the response curve.

### Tools

The game starts with no tool in hand and nothing but the tabs and the tool bar on screen. Pick a tool with its number key or its button; pick the same one again to put it away and close its menu.

- **Place.** Pick a part from the menu and click to place it against whatever you point at. Category tabs run up the left edge of the screen. Picking the Place tool opens the narrow list of parts for the category you last used. Click another tab to switch category, or the open tab to fold the list away. The search box at the bottom left finds a part by name across every category. The ghost part under the cursor shows its X, Y and Z axes as red, green and blue lines. Aero panels are placed in the middle of the cell, with their thickness even either side of its center line. Picking a new part resets its rotation. New parts use the Paint tool's current material and color.
- **Delete.** Click a part to remove it.
- **Config.** Click a part to see its volume, mass and health, to change its dimensions, and to edit its settings if it has any. Red, green and blue lines on the selected part show its own X, Y and Z, in the same colors as the three size boxes. Shift+C (or Copy config) remembers the part's size and settings, and Shift+V (or Paste config) gives them to whichever part you select next, as many times as you like; the copy is kept until you copy another or press Spawn. To link a signal, press Link beside one of the part's inputs, then click the part the signal should come from; if that part has several outputs, pick one from the list that appears. Clear removes a link. Green lines show where the selected part's inputs come from and blue lines show where its outputs go. A part keeps its low corner in place when resized. While the Config or Transform tool is out, a labeled yellow ball marks the build's center of mass, and a labeled blue ball marks its center of lift if it has aero panels. Both show through the build. The center of lift is worked out for level flight at a 5° angle of attack, facing the way the first seat faces.
- **Transform.** Click to select a part; Shift+click adds to the selection. Arrow keys move the selection along the ground and Page Up / Page Down move it vertically, by the step chosen in the panel. Ctrl+C copies and Ctrl+X cuts. To paste, press the Paste button and click where the copy should go (a preview follows the cursor), or point and press Ctrl+V. However large the copy is, it rests on the surface you point at instead of sinking into it. **Paste in place** (Ctrl+Shift+V) puts the copy exactly where it was copied from and selects it, so you can step it along X, Y or Z with the arrow keys, Page Up / Page Down or the Move buttons. Ctrl+A selects everything, and Delete removes the selection.
- **Paint.** Choose a material and a color, then click parts to paint them. Hover a material to see its density, friction and strength. The two Pick buttons copy the material or the color from a part you click.

Parts of the same material may overlap. Parts of different materials may not.

## Spawn

Press the green **Spawn** button at the bottom left, or the Enter key, to set the build loose. Press the same button, now labeled **Build**, or Enter again, to put everything back on the pad exactly as it was.

The bottom-right corner shows which build of the game is running (for example "Build 23"). While building it also shows how many parts the build has, and while you sit in a moving vehicle how fast it is turning (°/s). Beside the speed it shows the g-force the character feels: 1 g standing still, 0 g in free fall, more in a hard turn or pull-up, which helps to check that the newest copy is the one open.

This is the basic version. What it does so far:

- **Welding.** Parts whose bounding boxes share a face (or part of one) or overlap are welded into one rigid body. Parts that only meet along an edge or at a corner are not. Separate groups become separate bodies.
- **Mass.** Each body has the combined mass and center of mass of its parts, from their real volumes and densities. Its friction is the mass-weighted average of its materials.
- **Gravity and collisions.** Bodies fall, collide, stack and tip over. Each body's inertia comes from the real mass and place of every part in it, so a heavy engine in the nose makes a plane slow to turn.
- **Friction** against the ground is the geometric mean of the two coefficients, √(μ × 1): every body is given √μ of its materials, and the world's surfaces more than any body has, so the physics engine (which takes the lower) picks the body's. Between two bodies it takes the lower √μ.
- **Overlaps count once.** Parts of one material that overlap share their overlap: the later part gives up its share of the volume, so mass and center of mass count it once.
- **Crash damage.** A body whose speed changes by more than 20 g, averaged over 50 ms (which irons out engine shake), damages every part in it by 0.05 HP per kg of that part per g over, per tick: heavy, weak parts break first. Off in Settings → World.
- **Far-away builds park.** A fleet vehicle or the pad's build more than 3 km from you freezes where it is, keeping its speed, and carries on when you come within 2.5 km.
- **Air drag on every body.** For each of its own three axes, a body's outline seen along that axis (in quarter-block cells, overlaps counted once) catches the air: force = ½ × air density × 1.0 × area × speed², acting at the middle of that outline, so a body with more outline behind its centre of mass turns into the wind like a dart. Aero panels and propellers are left out of the outline because they work out their own drag.
- **The fleet.** The **Fleet** button at the top spawns any saved build out into the world, a few metres in front of you and facing your way, as a vehicle of its own with its own logic, engines and guns. It stays, working, while you build something else on the pad; sit in its seats like any other. Despawn them one by one or all at once. Up to 8; they show as green squares on the mini map and full map.
- **Pushing.** The character has a mass of 70 kg. Walking into a body pushes it with a force equal to the character's momentum toward it (mass × closing speed) handed over across a quarter of a second, but never harder than the feet can grip: grip × weight, about 687 N on the ground and next to nothing on ice. Friction with the ground decides the rest. A light body slides away, a heavier one moves slowly and holds you back to its speed, and one whose friction is greater than the push does not move at all. Every push is a force in newtons from the game's own code; the physics engine itself never shoves a body out of the character's way.
- **Weight and grip.** A body you stand on carries your weight, and feels the reaction of your feet: speed up, slow down or push on something while standing on a loose body and it is pushed the other way. The character changes speed only as fast as its grip allows (grip × g), so it takes a moment to get going on the ground, is slippery on ice, and cannot change speed at all on a frictionless surface.
- **Seats** work the same as on the pad: E to sit, Space to stand up.
- **Ladders** can be climbed, on the pad while building as well as spawned: walk into one (or hold Space against it) to go up at 2 m/s, stand still to hang on, pull back (S) to climb down and step off at the bottom, or jump while pulling back to push off. Walk sideways to shuffle across, and off its edge. At the top, keep pushing to step onto whatever it leads to. While its Stowed input is on it is hidden and not solid.
- **Reload gate:** the parts built on its rail (its own +Y face, found the way an offsetter finds its load) are welded to it. Release lets them go as a body of their own, moving as they were (plus the push-off speed, straight out from the rail, with the build pushed back by as much); after the reload time (or what its Reload time input says, while linked) an identical copy appears on the rail, linked to the same controls as the first, unless the last one hasn't cleared the rail by the whole payload's length yet (it waits) or the reloads are used up. Explosives on the rail can't go off, and stay safe for the set time after letting go. A payload once let go is passed by its own build's blasts, so dropped bombs don't set each other off, and it passes through other let-go payloads (any build's), so a salvo leaving its rails side by side doesn't tangle.
- **Hinges** work. A hinge splits across its middle into a base half and a top half, joined by the pin along its own X axis. Each side welds to whatever touches it, so what is attached to the top swings relative to what is attached to the base. Something that touches both sides, such as a block standing beside the hinge, welds to the side it shares more area with, and to the base if they are even. The hinge's settings apply: angle limits (off by default, so it turns freely) and friction torque. The two bodies a joint connects do not collide with each other, so use the angle limits to stop it where it should stop. If both sides of a joint end up welded to the same body through other parts, it cannot turn, and the spawn message says how many joints are locked that way.
- **Motors and servos** work the same way: the housing is the base and the output on top is the side that turns. Whatever touches the top face turns with it. A **motor** turns about its own +Y at up to its max speed, with up to its max torque; link Clockwise or Counterclockwise to input blocks, or link Speed to a number from −1 to 1. Set **Speed input sets** to **Torque (a throttle)** and Speed is a share of the max torque instead, pushing toward max speed however fast it is turning: a gas pedal. Link **Brake** (0 to 1) to hold the shaft still with that share of the max torque, whatever else it is told: a hub motor's brake. A **servo** also turns about its own +Y, and a **door hinge servo** swings its upright leaf about the edge it shares with its base plate. Link Go to positive target and Go to negative target to input blocks, and the servo moves to those angles at its set speed and returns to its default angle, or holds, when neither is on; or link Angle to a number of degrees. Angles are zero as built, and positive is counterclockwise seen from the top looking back at the base. Each drive works through its joint: the physics engine holds the turning speed the drive asks for as part of solving the joint, with at most the drive's max torque, so a servo holds its angle rigidly however light or heavy the thing it turns, and the base feels the opposite torque. Joints are solved with 20 velocity and 5 position steps a tick (twice and more Jolt's defaults), so a chain of joints, like a car's steering and suspension, keeps its shape under big loads.
- **Thrusters** push along their own −Z with the thrust set in Config. With nothing linked a thruster runs flat out from the moment of spawning. Link its On input to an **input block** (Config tool, Signals) to run it from a key, or link Throttle to an input block set to "Number from two keys" to drive it forward and back. Key binds work only while you are sitting in a seat. A running thruster shows a glow.
- **Aero panels** make lift and drag. Each panel takes the air's speed at its own center, finds its angle of attack, and applies lift = ½ × air density × speed² × area × lift coefficient at right angles to the airflow, and drag along it. The lift coefficient is 4.0 per radian up to the 15° stall and follows a flat plate (sin 2α) beyond it; the drag coefficient is 0.01 + 2 sin²α. A panel is flat, so it makes no lift at zero angle of attack. The **dragless** panels make the same lift with no drag at all. Air density is 1.225 kg/m³ at the ground and thins with height.
- **Every other mechanical part** comes apart into pieces held by a real joint, and each piece welds to whatever touches it:
  - **Ball joint:** the top swivels on the base. Settings: an angle limit, and "carries rotation", which stops it twisting so it passes turning through.
  - **Bearing block:** the housing welds by its four sides and the shaft through it by its two ends (along its own Y). The shaft turns freely, against its friction torque.
  - **Piston:** the rod end on top slides out along its own +Y. Link Extend to run out to the target length, or link Length to a number of blocks; it moves at its set speed and easing with up to its max force. Outputs its length. In sensor mode it is a load cell instead: it holds its length with a very stiff spring and puts out the pressure on it in kPa.
  - **Solenoid:** link On and the top snaps out by its stroke with its set force, and back when off.
  - **Spring:** the two plates are pushed apart below the rest length and pulled together above it, by stiffness × stretch, less damping × speed. The coils stretch to match.
  - **Crankshaft:** the journals weld by the two ends (along its own X) and the webs turn between them. For a working engine linkage, join a linkage bar to the webs. Its throw radius and rod length give two more outputs: the rod end's distance from the axis, r cos θ + √(L² − r² sin² θ), and "Near the top" (within 15° of top dead centre), handy for spark timing.
  - **Wheel:** set to spin freely (the default), the hub welds by the ends of its axle (along its own X) and the round tyre turns on it, against its friction torque. Turn spin freely off to bolt a solid wheel to a motor. Spawned, a round tyre collides as a true cylinder, so it rolls smoothly however fast it turns.
  - **Linkage bar:** a bar with a joint at each end (ball joints, or hinges about Y or Z, as set). Each end welds to what touches it.
  - **Clutch:** the two plates turn together with up to the max torque and slip past it. Link Engage, or Amount (0 to 1) to grip part way.
  - **Brake:** the caliper welds by its +X face and the disc by its two ends (along its own Y). Link Brake, or Amount (0 to 1), to hold the disc still with up to the max torque.
  - **Gears, bevel gears, pulleys and racks** are fixed to what they touch, like any block. Spur gears whose shafts are parallel, level and whose rims touch turn together in the ratio of their teeth; bevel gears do the same with shafts at right angles. Pulleys with the same belt number, parallel shafts and level with each other turn together in the ratio of their sizes, with the belt drawn between them (belt 0 means no belt). A gear train whose ratios disagree round a loop jams, and the spawn message warns about it. A gear sitting on a rack's teeth with its shaft across the rack drives the rack along. Mount gears on a motor, bearing or wheel axle so they have something to turn on.
- **Health and damage.** Every part has health = mass × material strength (the Config tool shows it). A part whose health runs out disappears, and if what is left of its body is in separate pieces, each piece becomes a body of its own and flies off with the speed it had.
- **Machine gun:** fires along its own −Z while its Fire input is on, at its fire rate. Each round is an instant line out to its range and does 4 HP to the first part it hits, with a small push, and the gun feels the recoil. Set **Explosive rounds** to a blast radius and each round (of a machine gun or a hit-scan gun) also goes off where it hits, as an explosive block of that radius would: a 30 mm cannon's high-explosive shells.
- **Large cannon:** fires along its own −Z. Its size sets the shot: the bore is a fifth of its smaller cross size, the shell is three bores long and made of the projectile material, and the propellant pushes it down the barrel at 100 MPa, so muzzle energy = 100 MPa × bore area × barrel length (the Config tool shows the numbers). Shells fly under gravity and do 1 HP per kJ they carry on impact. A shell goes through any part it destroys, slowed by the energy that took. One shot per 0.5 s per metre of barrel, with recoil.
- **Ammo generator:** makes its set rate per second up to its storage, starting empty, and gets heavier as it fills (25 g per machine gun round; a cannon shell weighs what the heaviest cannon linked to it fires). Turn off a gun's Unlimited ammo and link its Ammo supply input to a generator of the right type, and each shot takes one.
- **Explosive block:** goes off when its Detonate input is on, or when it is destroyed. Every part within the blast radius takes 1000 HP per metre of radius at the centre, falling to nothing at the edge, and is pushed away by 1 N·s per HP. An explosive caught in a blast goes off one tick later, so chains of them ripple.
- A body that contains an **anchor block**, or any part made of the **Frictionless surface** material, is fixed in place. A **dynamic offsetter** moves and turns everything built on its top face (its own +Y), by its shift and turn settings along its own axes, at spawn, and holds it welded there; then it is invisible and has no collision.

Not yet: engines, fluid parts and logic blocks are welded solid and do nothing. Belts are not drawn. A piston's Pressure output reads 0, and the crankshaft's throw and rod length settings are not used yet (build the linkage from linkage bars). There is no drag on anything but aero panels yet. Hollow shapes (arch, ring, pipe, torus, concave curve) collide as their filled-in outline while spawned.

## To runway

The blue **To runway** button beside Spawn (or **Take the build to a runway** in the pause menu, for the controller) takes the whole build to the start of the nearest asphalt runway, spawning it first if it isn't already. It is put down level, the way it was built, facing down the runway the way its first seat faces (or its thrusters push, with no seat), with its lowest point just above the ground and everything stopped: no crash damage, stress or impact detectors go off from the sudden stop. Press again while still parked at the start for the next runway, in order of distance from the hangar. Seated, you come along; on foot, you are put on the runway in front of the build.

## The Dodge Viper

`saves/Dodge Viper.json` is a souped-up Viper at real size, 4.5 m long and 1.9 m wide, so it fits one highway lane: Viper blue with twin white stripes, the double-bubble roof, side gills, a splitter and a big rear wing. It sits on the pad facing the bridge road; load it from Saves and press Spawn. It is made by `tools/make_viper.py` and tested by `tools/viper_test.gd`.

- **No engine:** a hub motor in each wheel (1,400 N·m at the front, 2,400 N·m at the rear) on the motor's Torque setting, held by its logic to 1.9 MW. The game's air drag counts a car's whole outline as a flat plate, several times a real Viper's drag, so that much power is what it takes to reach about 315 km/h. Traction control cuts an axle's torque when its tyres start to spin, the front motors hand over to the rear above about 110 km/h (the front gets light at speed), and the brakes are anti-lock.
- **Suspension:** a coil spring over each wheel, firm like a sports car's; the steering servos, bolted to the front fenders, turn the front springs and wheels together. Full stick asks for about as tight a turn as the tyres can hold at that speed, so it is easy to drive flat out; in a slide it gives as much opposite lock as the slide needs.
- **Aero:** the splitter and the wing are aero panels on servos, set for downforce. Braking hard above 90 km/h, the wing stands up to 38° as an air brake.
- **Controls** (controller): **RT** gas, **LT** brake (hold it at a stop to back up, up to about 32 km/h), **RB** parking brake (it locks the rear wheels: pull it with some lock to kick the tail out, then steer into the slide and feed in gas), **left stick** steer. Keyboard: **W** gas, **S** brake and reverse, **A**/**D** steer, **Shift** parking brake. The HUD shows km/h, **R** when backing up and **PARKING BRAKE**.
- **In the tests:** 0 to 100 km/h in 3.3 s, 0 to 200 in 7.3 s, 315 km/h flat out, 260 km/h to a stop in about 250 m, lane changes at 150 km/h without a slide, and the whole bridge road from the pad to the lake loop.

## The Viper Interceptor

`saves/Viper Interceptor.json` is the Dodge Viper modded for a fight, made by `tools/make_viper_interceptor.py` on top of `tools/make_viper.py`, so it drives exactly like the Viper. Its stripes are gunmetal.

- **Guns:** two hit-scan machine guns hidden in the front bumper, either side of the grille. They fire where you aim (the crosshair), within 15° of straight ahead, 20 rounds a second each.
- **Pop-up missiles:** a pod under the hood whose lid is a piece of the hood, sitting flush with it. Armed, a piston lifts it 0.3 m in about half a second and two missiles look out over the nose; disarmed, it sinks back flush. Each missile has a seeker (air targets first, then the ground target sites, within 25° and 3 km), a contact and proximity fuse, a 12 m warhead and a rocket. With nothing to lock on, its flat back holds it up in a long straight shot (565 m in the test). A fresh one is made 5 s after each goes.
- **Also:** a targeting seeker on the dash that shows its lock on the screen, and flare dispensers beside the exhausts.
- **Controls** (on top of the Viper's): **X** (Square), the left mouse button or **F** for the guns; **LB** (L1) or **G** to arm or disarm the pod; **B** (Circle) or **R** for a missile (pod up); **A** (Cross) or **Y** for flares. The HUD shows MISSILES ARMED, MSL (missiles ready), LOCK, MISSILE AWAY and FLARES.

## The Heavy Tank

`saves/Heavy Tank.json` is a main battle tank about the size of an M1: 7.9 m long, 3.8 m wide over the skirts, 62 t. It is made by `tools/make_tank.py` and tested by `tools/armed_test.gd` (with the Interceptor).

- **Armour:** cobalt-titanium plate, the game's strongest material, so it shrugs off knocks that would wreck a car. The plate is light, so the weight is steel ballast low in the hull and on the turret floor.
- **Running gear:** there is no track part, so seven steel road wheels a side, each on its own motor and coil spring, do the tracks' work. It steers by running the two sides at different speeds and turns on the spot. A gyro holds it straight with the stick centred. Top speed is 65 km/h, and it backs up at about 35 km/h.
- **Turret and gun:** the turret turns all the way round on a motor in its ring, and the gun lifts from −3° to +15° on a servo. Both follow where you aim: the seat's new Aim outputs give the way to the middle of the screen (or the mouse cursor), and the turret comes round to it at up to 54°/s. With the hull turning under it, the turret holds its aim to within about 5°.
- **Main gun:** a large cannon 6.5 m long with a 0.1 m bore and explosive shells: 5 MJ at the muzzle and an 8 m blast where a shell lands, one shot every 3.25 s. One shell took a car 60 m away apart in the test, and the tank rocks back as it fires.
- **Also:** a machine gun beside the main gun, and one on a pintle in front of the hatch that fires where you aim. Four anti-tank missiles sit in a box on the turret's left; they seek ground targets, or with no lock fly straight out (1.5 km in the test), and each tube makes a fresh one in 8 s. Smoke (flare) launchers sit on the turret's back corners.
- **Controls:** **left stick** (W A S D) drives; aim with the right stick or the mouse; **RT** or the left mouse button fires the main gun (one shot a press); **LT** or the right mouse button fires the machine guns; **RB** or **R** fires a missile; **LB** or **Y** fires smoke. The HUD shows GUN READY, RELOADING with the seconds left, RANGE to what you aim at, MSL, LOCK, MISSILE AWAY and SMOKE.

New for both:
- A seat has **Aim** outputs (degrees right, degrees up, distance).
- A large cannon can fire **explosive shells**, and has Ready and Reload left outputs.
- Rounds, shells and blasts now hurt **other builds** too: fleet vehicles, and the real cars in the traffic.
- With a controller connected and the mouse left alone, guns and Aim aim through the middle of the screen, and the crosshair cursor sits there.

## The Apache

`saves/Apache.json` is an AH-64-style attack helicopter at real size: 15.6 m long, a 14.5 m four-bladed rotor, 9.9 t with its missiles. It flies on its rotor and nothing else, and it is made by `tools/make_apache.py` and tested by `tools/apache_test.gd`.

- **How it flies.** The main rotor is a propeller on a motor held at 600 rpm (it winds up over 8 s after you spawn). Its new Blade pitch input is the collective. The motor sits on two servos, one on the other, that tilt the whole rotor up to 10° fore and aft and 14° to the sides: the cyclic. The tail rotor, low on the left of the fin, is a small propeller spun at 1,900 rpm, and its pitch (the pedals) holds the nose against the main rotor's torque. The fin carries a T-tail.
- **A flight computer** of PID controllers does the flying you ask for. The **left stick asks for a speed**: forward up to 270 km/h, back and sideways up to 20 m/s. Let go and it stops and hovers in place. The **triggers ask for a climb or a descent** at up to 10 m/s. Let go and it holds its height. Near the ground the descent slows to a gentle touchdown, and on the ground with nothing pressed the rotor turns at flat pitch. **The nose turns to where you aim**, at up to 50°/s, so you fly it with the left stick and point it with the right. The bumpers turn it by hand.
- **The chin turret:** four 30 mm cannons (hit-scan guns with explosive rounds, a 2 m blast each, 10 rounds a second apiece) on a turret that turns ±110° and lifts +10° to −60° to follow your aim.
- **Sixteen more guns:** a six-barrel pod on each wing tip and two guns in each cheek, 25 explosive rounds a second each (a 0.5 m blast), all firing where you aim within 25° of the nose. In the test, two seconds of all twenty took 40 to 51 of a car's 75 parts and threw what was left 20 m.
- **Sixteen missiles,** four under each of the four pylons. Each sits on its own reload gate with a reload time of 0: the next missile is made the moment the last has cleared its rail, about a tenth of a second. Each has a seeker that looks around your crosshair (the new **Your aim** setting) for a blimp, then a ground vehicle; with nothing there it flies to your crosshair, following it as you move, and goes in there. Each has a 10 m warhead with a contact and a 4 m proximity fuse, and a 25 g rocket lit as it leaves the rail (Mach 1 in about a second). In the test one missile took 58 of a car's 75 parts, 110 m away and 40 m below. **Hold X** to ripple them, ten a second round all sixteen rails, for as long as you hold it. **Press Y** for a salvo of all sixteen at once; the rails are full again within a second, so you can do it again and again.
- **Also:** a targeting sight in the nose that shows its lock on the screen, flares, navigation lights, and a heads-up readout of speed, height above the ground, climb rate, missiles ready, LOCK, GUNS, NOSE TO AIM and flares left.
- **Controls** (controller; keys in brackets): **left stick** speed (W S A D); **RT / LT** climb and descend (Shift / Ctrl); **LB / RB** turn (Q / E); aim with the right stick or the mouse; **D-pad down** turns nose-to-aim off and on (V); **A** guns (left mouse button); **X** missiles, held (R); **Y** salvo (G); **B** flares (F).
- **In the tests:** it lifts off, climbs to 30 m and holds within a couple of metres; it reaches 271 km/h holding its height and slows back to a hover; it turns 90° to the aim in a few seconds; it flies sideways at 25 m/s and backward at 20; it lands at 1.3 m/s; and nothing of it is hurt by its own guns or missiles.
- **How it is built:** a cobalt-titanium fuselage (the tail boom is hollow, to keep the weight off the tail) with acrylic canopies, a tungsten length of keel that puts the centre of mass right under the rotor, steel gimbal brackets (heavy enough that the joints between the servos stay stiff), and a rotor only 2.5 mm thick, so it is light and spins with little angular momentum. A heavy rotor is a gyroscope: tilting it one way pushes the helicopter the other way, and that coupling is what makes a helicopter hard to hold.

New for every build:
- A **propeller** has a **Blade pitch** input, and collides as a disc.
- A **seeker** can **look and steer by your aim**: it locks what is near your crosshair, and with nothing there it flies to the crosshair. It points its nose a little past the line it wants, so a burning rocket helps turn it, and a missile fired steeply down at something close turns in time.
- **Explosive rounds** for machine guns and hit-scan guns.
- A **reload gate** waits for the whole payload to clear its rail before making the next one, not just its longest part. A missile of several parts was made again inside the tail of the one before, which knocked it off course.
- Let-go **bombs and missiles pass through each other**, so a salvo leaving its rails side by side doesn't tangle.
- Where you aim is worked out once a tick for the guns, the seat's Aim outputs and the seekers together.

## The Wolf

`saves/Wolf.json` is a four-legged war machine shaped like a wolf: about 9 m from snout to tail, 5 m wide over its paws, 5.5 m to the top of its turret, 13.6 t. It walks on its legs and nothing else. It is made by `tools/make_wolf.py` and tested by `tools/wolf_test.gd`. No new parts: it is servos and logic gates.

- **Legs.** Each leg is a thigh on a hip servo and a shin on a knee servo, with a round paw. The front knees bend back like elbows and the hind ones forward. It spawns with its legs straight and crouches to stand.
- **How it walks.** It trots: the diagonal pairs of legs take turns, 1.4 strides a second, timed by a PWM generator's phase. A foot on the ground sweeps back at a steady rate. In the air it swings forward on a curve that lands it moving at that same rate, so it doesn't stamp, and it lifts and sets down gently. The leg lengthens as it swings away from the vertical, so the body rides level instead of bobbing. All of it is worked out in logic gates; there is no feedback from sensors.
- **Moving it.** The **left stick** (W A S D) sets the stride: up to about 4 m/s (14 km/h) at full stick, slower at half, and backward. The stride lengthens and shortens gently, and when it has died away the wolf stops with every foot down. Turning lengthens the stride on one side and shortens it on the other. At a standstill the two sides step opposite ways and it turns on the spot at about 30°/s.
- **The turret** on its back turns all the way round and lifts from −8° to +35° to follow your aim. It carries two heavy cannons (hit-scan, a 5 m blast, four rounds a second each) and four guns.
- **Fourteen more guns:** two cannons in the jaws, four guns under the chin and four along the top of each missile pod (25 explosive rounds a second each). All twenty fire where you aim when it is inside their cone. Every gun has a clear line to the front: rounds stop at the first thing they hit, its own legs included.
- **Thirty missiles,** fifteen in a pod on each shoulder, each on its own reload gate that makes a fresh one as soon as the last has cleared its rail. They are the Apache's: a seeker that goes for something near your crosshair or flies to the crosshair, a 10 m warhead and a 25 g rocket. **Hold X** to ripple them, ten a second. **Press Y** for a salvo of all thirty; the pods are full again within a second.
- **Also:** you sit in the head under an acrylic brow, with red eyes either side. There is a targeting sight on the nose that shows its lock, flares off the tail, and a heads-up readout of speed, missiles ready, LOCK and GUNS.
- **Controls** (controller; keys in brackets): **left stick** walk and turn (W S A D); aim with the right stick or the mouse; **A** guns (left mouse button); **X** missiles, held (R); **Y** salvo (G); **B** flares (F).
- **In the tests:** it trots 39 m in 10 s at full stick, rolling and pitching about 3° at most, and drifts less than 5° off straight. It turns round on the spot and turns at speed, and stops and stands each time. It shoots up a car 60 m ahead and one 60° to its right with the turret's guns, and a missile takes apart a car 150 m off. Every rail is full again 0.4 s after firing, and the salvo of thirty is ready again within a second. It trots on firing everything with the aim swinging side to side, and none of it is hurt by its own guns or missiles.
- **How it was tuned, and what didn't work.** The servos are stiff and each leg weighs about a ton, so higher steps, quicker strides and feedback from the attitude sensor all made it less steady, not more. It would not bound or gallop: both pitched it over. So it trots, and the trot is open loop. `tools/wolf_test.gd` takes any of the walking numbers from the environment (`WOLF_A_MAX=25`, say, through `make_wolf.py`) for trying others.

## The Super Mustang

`saves/Super Mustang.json` is a souped-up P-51D Mustang at real size: 9.85 m long, 11.3 m across, about 2.4 t, in polished metal with a red nose and tail, an olive anti-glare panel and yellow wingtips. It sits on its tail wheel 10° nose up, as the real one does. It is made by `tools/make_mustang.py` and tested by `tools/mustang_test.gd`. No new parts: motors, propellers, servos and logic gates.

- **Contra-rotating variable-pitch propellers.** Two three-bladed propellers 3.5 m across, one behind the other, turning opposite ways (like the Griffon-engined RB-51 racer). The rear one sits on a motor on the nose that holds it at 1700 rpm; the front one sits on a second motor on the rear propeller's hub, turning twice as fast the other way. The front motor does all the work and the rear one only balances the two, so the plane feels no torque from the engine at any throttle. They wind up when you sit in the seat.
- **The pitch is the throttle.** The throttle asks for a push. The flight computer works out the blade pitch that gives it at this speed, height and rpm, from the propeller's own formula (a few steps of Newton's method in logic gates, and an arctangent made of gates). The push it can give is 60 kN standing still and 250 N more for every m/s (the supercharger's ram air), up to 55 MW of push times speed, all the way to 6 km above sea level (the supercharger's critical height); past that it falls off with the air. So it is faster where the air is thinner, fastest about 6 km up.
- **Top speed.** About 1050 km/h on full throttle (291 m/s, Mach 0.87) low over the lake, and about **1340 km/h with the boost** (372 m/s, **Mach 1.11**): it goes supersonic, sonic boom and all. Faster still higher up. It climbs nearly straight up from 150 m/s to 7.8 km in 25 s, accelerating all the way.
- **The propeller brake** (RB or Q, held): the blades go into reverse pitch. It slows from 145 to 62 m/s in 4 s; in the air it eases off below 90 m/s so it can't stall the plane, and on the ground it stops you.
- **Flying it.** A flight computer flies the surfaces (an all-moving tailplane, ailerons, flaps and a rudder, each on a servo): the stick asks for a pitch rate and a roll rate and it holds them, with a feed-forward of the surface a rate takes, so it answers at once. Up to 12 g, about 200°/s of roll, an angle-of-attack limit, and let go it holds the attitude. The flaps droop with the gear down when slow. The main gear folds inward into the wing roots by itself past 25 m and comes down below 18 m (D-pad up or G any time). On the ground the elevator keeps the tail down so the propellers can't touch the runway, and the push comes in as the speed builds.
- **Guns that lock on.** Six 20 mm hit-scan guns in the wings (three a side, outside the propellers' disc), 20 explosive rounds a second each, 3 km. Each one locks the enemy jet, blimp or armoured vehicle nearest your crosshair, if it is within 12° of it, and puts every round into it: get it near the middle and it's gone. A ring on the HUD marks the gun lock, with its range.
- **Radar missiles.** Six missiles under the wings, each on a reload gate that hangs a fresh one a moment after the last goes. The radar reaches 14 km and cues the seekers; they look 30° either side of the nose out to 14 km, and all round within 3 km. The motor burns for 25 s, so they run down a jet that's running away. Flares and chaff from the tail.
- **Controls** (controller; keys in brackets): **RT** throttle (K full, M cruise); **LT** boost (Shift); **left stick** pitch and roll (W S A D); **D-pad left and right** rudder (Z X); **RB** propeller brake (Q); **D-pad up** gear (G); **Triangle** guns (left mouse button); **Circle** missile, one a press, alternating sides (R); **Cross** flares and chaff (Y).
- **In the tests** (`godot --headless --path . -s tools/mustang_test.gd -- "$PWD/saves/Super Mustang.json" <mode>`, modes ground, takeoff, air, turn, top, climb, guns, blimp, missile): the propellers hold 1700 and −3400 rpm and the plane sits level on its wheels while they turn; it lifts off at about 96 m/s 6 s after full throttle (98 before ground effect, Build 67) and the gear comes up by itself; it rolls at 194°/s, pulls 6.7 g at 110 m/s and 12 g at 200 m/s; it reaches 291 m/s on full throttle and Mach 1.11 with the boost; the guns lock a MiG-29 1.8 km ahead and a blimp 2.2 km ahead and shoot each down within 3 s of opening fire; one missile runs down a MiG-29 8 km off and 17° to the side. Nothing breaks in any of them.
- **Known limits.** The tail wheel stays down. The cockpit shows the propeller blades as they turn, not a blur. Supersonic flight has no compressibility effects in the game's air.

### The flight HUD, lighter

The head-up display that comes up whenever you sit in something that flies was too heavy to see through. Now:
- **Thinner and fainter.** Lines are thinner and the green is more see-through; text is smaller. The pitch ladder is shorter, and fades out past a few rungs from the middle; the tapes are shorter and their boxes smaller; the status lines at the bottom left are smaller and dimmer. Warnings (amber) stay bright.
- **Shift+H** switches between the full HUD and a **simple** one: just the nose cross, the flight path marker, heading, speed and altitude, and any lock. Your choice is remembered. **H** still hides it.
- **The ILS only with the gear down.** Flying about near an airfield, the landing bars stay out of the way.
- **Gear** reads UP once the wheels that retract have come up, even if the plane has a fixed tail wheel.
- **The targeting readout** (SEEKER LOCK, range, cone) is smaller and half see-through, and the lock box thinner.
- **Gun lock ring:** guns set to lock on (below) show a ring on what they've locked, and its range.

### Hit-scan guns that lock on

The hit-scan gun has a new setting, **Aims at: A target near your aim (locks on)**. Set it and the gun takes the enemy jet, blimp or armoured vehicle nearest your crosshair, within 12° of it and inside the gun's range and aiming cone, and holds it while it stays there; every round goes to the target's middle. With nothing to lock it fires at your aim as before. New outputs: **Locked on** and **Distance to the locked target**. The default is still **Your aim**, so every build made before fires as it did.

## The XQ-92

`saves/XQ-92.json` is an experimental stealth drone that hovers on lift fans and goes past Mach 2 on a detonation engine. It is our own take on a War Frontier 3D render that went round as a reel; there is no real XQ-92. It is 13 m long, 10 m across and about 6.4 t, dark gunmetal with copper coils, a cyan engine glow and green and red tip lights. It is made by `tools/make_xq92.py` and tested by `tools/xq92_test.gd`. No new parts: motors, propellers, servos, thrusters and logic gates.

- **The shape.** A chined body: a flat-topped six-sided middle with the chines along its sides, narrowing ahead of the wing to a diamond and a pointed pyramid nose. A **closed-diamond box wing**: a lower wing swept back from the chines and an upper wing swept forward from the tops of two fins at the tail, the two joined at the tips by upright plates, so from above each side is a diamond. The drone's eye is a small dark blister on the nose; the pilot sits hidden in the body and sees through the eye.
- **Lift fans.** Two six-bladed fans 1.7 m across, one above the other in a well through the middle of the body at the centre of mass, turning opposite ways (the lower one on a motor on a beam across the bottom of the well, the upper one on a motor on the lower fan's hub), so their torque cancels. Four louvres over the well **snap open** when they run, and the well glows cyan. The flight computer sets their blade pitch for the lift it wants, the Super Mustang's way (Newton's method and an arctangent in gates).
- **The hover** (hold **RB** or V): it lifts off and climbs while you hold it; let go and it holds its height and its spot. **D-pad down** (Q) brings it down, slowing to a gentle touch near the ground. The stick moves it about: forward and back on the engine (up to 25 m/s), sideways by banking. The **D-pad turns it**. Hidden jets in the wing tips and the tail keep it level. Sat on the ground with nothing held, the fans stop after 2 s.
- **From Mach 2 to a dead hover.** Hold **RB** flying fast and the engine reverses to slow it at 6 g, and the louvres open as air brakes below 250 m/s. Below 100 m/s the fans take over and it stops dead where it is. Throttle up out of a hover and it flies off: the nose comes up as it speeds up so the wing takes the weight, and past 140 m/s the fans stop and the louvres close.
- **The engine.** A detonation engine (a hidden thruster) in a dark duct at the tail with a ring of cyan lights that brighten with the push and go white-hot with the boost. It pushes up to 400 kN, but no harder than 3 g along the path, so you aren't flattened off the line. Top speed is where the push meets the drag, so the thinner the air the faster.
- **Top speed.** Mach 1.4 low down (467 m/s), Mach 1.6 with the boost; 11 km up, **Mach 2.7** (792 m/s), **past Mach 3** with the boost (903 m/s and still climbing).
- **Flying it.** The Super Mustang's flight computer, retuned: the stick asks for a pitch rate and a roll rate and it holds them, up to 9 g, about 180°/s of roll, an angle-of-attack limit, and let go it holds the attitude. The upper wing's inboard trailing edges are the elevators, the lower wing's middle sections the elevons. There is no rudder: the D-pad turns it with the yaw jet. Where the air is thin or slow the jets help the surfaces (the box wing is stiff to roll). The gear folds into the belly by itself past 25 m and comes down below 18 m (D-pad up or G any time): the nose leg folds back, the main legs fold inward, the left one ahead of the right so the folded wheels don't meet.
- **Coilguns that lock on.** Two hit-scan coilguns in pods under the nose, twelve copper coils along each barrel, 8 rounds a second, 4 km. Like the Super Mustang's guns they lock the target nearest your crosshair (within 12°) and every round goes into it; the HUD's ring marks the lock.
- **Missiles, radar, stealth.** Four radar-guided missiles under the lower wings on reload gates; a 16 km radar; stealth that has radars see it at 15% of their range; flares and chaff.
- **Controls** (controller; keys in brackets): **RT** throttle (K full, M cruise); **LT** boost (Shift); **left stick** pitch and roll (W S A D), or in the hover forward, back and sideways; **D-pad left and right** turn (Z X); **RB** hover, climb, and the brake when fast (V); **D-pad down** come down in the hover (Q); **D-pad up** gear (G); **Triangle** coilguns (left mouse button); **Circle** missile, one a press, alternating sides (R); **Cross** flares and chaff (Y).
- **In the tests** (`godot --headless --path . -s tools/xq92_test.gd -- "$PWD/saves/XQ-92.json" <mode>`, modes ground, hover, go, brake, air, turn, top, high, guns, missile): it sits level on its wheels with the fans still; from the pad RB lifts it off, let go it holds its height within half a metre and its spot within 20 cm, it turns 85° in 3 s, goes 24 m/s forward and 7 m/s sideways on the stick and stops again when let go, and D-pad down lands it at under 1 m/s and the fans stop; from a hover full throttle flies it off, the fans stop and the gear folds, 306 m/s 15 s later; from Mach 2 at 9 km, RB has it hovering after 8.4 s and stopped dead, holding its height; it rolls at 180°/s and pulls 9.5 g; the coilguns lock a MiG-29 2 km ahead and shoot it down within 3 s; one missile downs a MiG-29 9 km off and to the side. Nothing breaks in any of them.
- **Known limits.** The fans push only straight up through the body, so in the hover it moves by leaning or on the engine. The hidden jets are a game enhancement, as on the F-35. Its seat is set to no wear from hard flying, so the 6 g brake and 9 g turns don't wear the airframe.

## The Spéirling Strike

`saves/Speirling Strike.json` is a fan car after the McMurtry Spéirling: a low single-seater with a smoked bubble canopy, 4.4 m long and 1.9 m wide, white with red and carbon, that sucks itself to the road with two fans and can flip them to hover. It is armed like the Viper Interceptor and more. It is made by `tools/make_fancar.py` and tested by `tools/fancar_test.gd`. No new parts.

- **Double wishbones at every corner.** Each wheel hangs on a wide lower and upper A-arm, each arm on two pins at the tub and two at the upright, so the upright can rise and fall but never turn on the arms. The lower arm's back pin is a motor that the logic makes into the spring and damper: it pushes with the corner's share of the weight and the downforce, plus a spring on the travel and a damper split into heave, pitch, roll and twist. So the car holds its ride height whether the fans are pressing it down with 2 t or lifting it. The upper arm's hinge reads the travel and its limits are the bump and droop stops.
- **Steering.** Each front wheel turns on a servo mounted straight over the middle of the tyre, on a neck from the top of the upright. The wheel turns about its own centre, so neither the drive nor the brakes try to steer it, and it holds its line. The knuckle's plate over the tyre is a small cycle fender. Full stick asks for as tight a turn as the tyres can hold at that speed, up to 28°.
- **Fans.** A twelve-bladed fan 0.54 m across in each sidepod, the left and right turning opposite ways, set by the logic for 2 t of downforce at any speed, standing still included. That is 3 g of grip. The fans' blade pitch is set the Super Mustang's way (Newton's method and an arctangent in gates), corrected for the thinner air up high.
- **Drive.** A hub motor in each wheel, held to 1 MW (about 1,340 hp), with the Viper's traction control and anti-lock brakes, and limited to 320 km/h. It holds itself on its brakes when stopped with neither pedal pressed.
- **Hover.** **Y** (Triangle) flips the fans' pitch: it lifts off and holds 2 m over the ground, wherever the ground goes. The **left stick** up and down climbs and sinks it at up to 5 m/s; let go, it stops and holds that height. Hidden cold-gas jets (in the nose, the tail and the sidepods' tips) keep it level, **turn** it on the stick at up to 70°/s, and push it along on **RT** (about 75 km/h flat out), **LT** slowing it, and they slow any drift sideways. **Y** again lets it down gently onto its wheels and the fans flip back to downforce. Leave the ground for more than a jump and the fans catch it and let it down the same way.
- **Weapons pods.** **LB** (L1) raises a pod out of each sidepod on a piston, 0.5 m up: enough for its weapons to clear the front wheels' steering, with its lid still below the driver's eyes. Each pod has two lock-on hit-scan guns (20 rounds a second, 1.5 km) and two missiles. **X** fires the four guns at the target nearest your crosshair. **B** fires one missile a press. The missiles are the Interceptor's: a seeker, a 12 m warhead, a 40 g rocket. A fresh one is made 5 s after each goes.
- **The barrage.** Eight missiles stand in cells in the spine behind the canopy, noses up. With something locked by the dash seeker (**LOCK** on the HUD), **D-pad up** fires all eight, 0.12 s apart: straight up off their racks, then each comes over the top and dives on the target. They reload 8 s later.
- **Also:** flares (**A**), and on the HUD km/h, R, PARKING BRAKE, HOVER, PODS UP, MSL, BARRAGE, LOCK, MISSILE AWAY and FLARES.
- **Controls** (controller; keys in brackets): **RT** gas (W); **LT** brake, and held at a stop it backs up (S); **RB** parking brake (Shift); **left stick** steer, or in the air turn (A D); **Y** hover on and off (V); **left stick up and down** climb and sink in the hover (E Q); **LB** pods up and down (G); **X** guns (F, left mouse button); **B** missile (R); **D-pad up** barrage (T); **A** flares (Y).
- **In the tests** (`godot --headless --path . -s tools/fancar_test.gd -- "$PWD/saves/Speirling Strike.json" <mode>`; modes pad, launch, top, corner, brake, reverse, bridge, hover, fly, guns, missile, barrage): 0 to 100 km/h in 1.4 s and 0 to 200 in 3.5 s; 320 km/h flat out; lane changes at 180 km/h at 1.65 g without a slide; 255 km/h to a stop in 116 m (2.2 g on average); it backs up at 9 m/s; it drives the whole bridge road. On the pad Y lifts it to 1.97 m, level, within 0.1 m of where it took off; a second and a half of stick takes it to 11 m, and let go it holds there; Y lets it down onto its wheels in one piece. In the air it goes 21 m/s after 5 s on RT, turns at 72°/s and stops on LT. The guns shoot down a blimp 350 m off; two missiles down a blimp 1.2 km off in 2.7 s; the barrage downs one 1.4 km off about 4 s after the press.
- **Known limits.** It weighs 1.32 t, more than the real car's 1 t: the game's tyres are solid rubber, about 55 kg each at the front and 80 kg at the back. The game's physics engine keeps the arms' pins a little springy under big loads, so flat out it moves about more than the Viper does; a stiffer steering servo only makes the arms fight it. Unlimited it would reach about 335 km/h, but past 330 it gets twitchy enough to knock a wheel off, so the hub motors stop pushing at 320. In the hover the fans push only straight up through the car, so it moves on the jets, not by leaning. The cold-gas jets run on nothing, a game enhancement like the F-35's and the XQ-92's.

## Highway traffic cars

The cars on the highways near you are real machines, built of the game's parts like anything you build, so they drive, handle and crash the same way your own cars do. Five kinds, each in one of nine colours: a hatchback, a sedan, an SUV, a pickup and a box truck (the lorry).

- **Built of parts:** a body of cobalt-titanium (about a real car's overall density) with an aluminium hood and trunk, plastic bumpers, grille and mirrors, glass windscreen, windows and lamps, and a hub motor, a coil spring and a rubber tyre at each wheel; the front springs sit on steering servos. They sit level on their springs at their built height.
- **Driven:** a driver works each car's gas, brakes and steering through number gates: it keeps its lane and its speed, follows the car ahead, changes lanes, and brakes hard when it must (about 0.8 g), with traction control and anti-lock brakes. Its engine is a share of its motors' torque (a sedan 150 kW, the box truck 260 kW); its brakes are all of it.
- **Crashes:** they take the same crash damage and stress failures as your builds: glass shatters, bumpers, mirrors and wheels come off, they smoke, and a hard hit can tear a car apart. A car that has rolled over, spun round, left the road or lost a wheel is a wreck: its driver lets go and it stays where it ended up until you are 500 m away (the six newest wrecks are kept).
- **Near and far:** within about 190 m of you, up to 8 at a time are real (fewer if the game is slowing down, more again once it isn't), the nearest first, one at a time as they come. Further off they are stand-ins drawn from the same parts that run in their lanes like before, solid but as hard to move as a wall; they swap back once 270 m away.
- **Turns:** at the island end of the bridge road they turn round on a proper U-turn across the end of the road, one after another, waiting their turn at the line; at the Wild Horse junction they turn off and come out onto the loop on curves, one at a time, crossing the other carriageway only when it is clear. Stand-ins drive the same curves.
- **The builds** are written by `tools/make_traffic.py` into `traffic/` (a JSON build per kind and `models.json` with their sizes, engines and brakes). `tools/traffic_test.gd` tests them: `models` (each kind level on its springs, holding together, driving off and stopping), `near` (real cars beside you on the loop for 80 s: lanes, speeds, no crashes, and the time they take), `uturn` (the island end for 150 s) and `crash` (the Dodge Viper into the back of one).

## The map

Since Build 97 the world is all of Montana, with Helena in the most detail (see [New in Build 97](#new-in-build-97)). What follows is the lake country round Flathead Lake, in the state's north-west corner, where the world began.

The world is Flathead Lake in northwest Montana, at true size: 44 km long and 25 km wide. Its real shoreline and every island come from USGS elevation data. The edge of the world is a straight-sided rectangle, 29 km east to west and 50 km north to south, square to north and 2 km beyond the lake's furthest reach on every side, so it takes in a stretch of the rivers too. It is a stone wall with an unseen barrier above it up to 12 km, so nothing can fly out, and its corners are all right angles, so nothing snags on it. The land beyond the wall is still drawn, out to the mountains.

- **Wild Horse Island** is where you start. The pad and hangar sit on the flat bench above Skeeko Bay, near the north centre of the island, 901 m above sea level and 20 m above the lake. The island is Palouse grassland with pine on the north-facing slopes.
- **Wild Horse Island airport:** a 1,200 m × 30 m asphalt runway running north and south, west of the pad, with a 2 % slope, a parking apron, a hangar and a tower. Its runway is at 90° to Melita's.
- **Melita Island:** a bush-plane strip as long as the real island allows (803 m of gravel, east and west), starting at a timber landing on the west shore. The island is thick with trees except along the strip and in the open middle, where the Camp Melita lodge serves as the terminal. The camp's big main dock is where the real one is, on the sheltered south face: a wide walkway on rock-filled cribbing with finger piers, a T-head and the camp's fleet of pontoon arks, sailboats, fishing boats and canoes.
- **Polson airport**, on its real runway: 1,278 m of asphalt at the south end of the lake, 896 m above sea level.
- **Six mountain airports**, 900 m asphalt runways high in the hills inside the wall (1,400 to 1,530 m above sea level), on the flattest long stretches of ground the bake could find, each with an apron, hangar and tower.
- **Cromwell Island:** the estate as the sale listing describes it, built much larger than life. The unfinished villa stands at the centre of the island: a 16th-century French château of battered travertine with terracotta tile roofs, four round towers with conical roofs, mahogany windows and twin staircases curving up to the entrance, facing east toward Wild Horse, with a tower crane still behind it. A gravel road runs from the five-slip dock on the west shore (a 70 ft yacht and the estate's 60 ft barge moored there) past the guest villa to the house. A 1.3 km gravel airstrip crosses the gentler south half of the island.
- **Airstrips on the other islands**, gravel, each as long as the island's gentle ground allows and graded no steeper than 6 %: Bird (683 m), Bull (609 m), Cedar (425 m), Shelter (366 m) and Little Bull (295 m). **Helipads** on the islands too small for a strip: Dream, Rock, Mary B, Douglas, Goose and Invitation.
- **Shelter Island mansion:** a modern lake house of stone, timber and glass beside the island's strip.
- **The aircraft carrier**, three times the size of a real one: a kilometre-long flight deck, 230 m wide and 54 m above the water. It is moored at a random spot on open water each time the game starts. Check the mini map to find it.
- Every other island is at its real place: Dream, Shelter, Cedar, Rock, Mary B, Douglas, Goose, Bird, Bull, Little Bull and Invitation.
- **Small airports by the towns:** every town without one has a 700 m × 20 m paved runway on the flattest open ground near it, clear of its buildings and roads, with an apron, hangar and tower: Bigfork, Lakeside, Somers, Rollins, Dayton, Elmo, Big Arm, Woods Bay, Yellow Bay and Finley Point.
- **Wizard towers:** six enormous round stone towers with pointed purple roofs and gold finials, at random places on dry land each time the game starts (find them on the mini map). Each is 190 to 240 m across (wider than the Cromwell château) and 430 to 580 m tall to the top of its wall, with the roof 250 to 310 m more. They can be destroyed: see [Destruction](#destruction).
- **The real towns**, from OpenStreetMap: Polson, Bigfork, Lakeside, Somers, Rollins, Woods Bay, Big Arm, Elmo, Dayton, Finley Point and Yellow Bay, with every mapped road and building inside the wall (about 4,000 buildings and thousands of kilometres of road). Roads are drawn on the ground: asphalt highways with a yellow centre line, side streets, and brown gravel tracks. Buildings stand on their real outlines at their real or estimated height and are solid, so you have to fly over them or drive round them. Bridges over water are solid decks you can drive across. The town names show on the mini map. Map data © OpenStreetMap contributors, ODbL.
- **The lake loop**, an eight-lane divided highway all the way round the lake (137 km): four lanes each way with a concrete barrier down the middle, on the real route of US 93 up the west shore from Polson to Somers, MT 82 across the north end to Bigfork and MT 35 down the east shore and back into Polson. It follows the real road, smoothed into curves no tighter than 250 m and levelled to grades of 6 % at most with long crests and dips, so you can drive it flat out without being thrown off a hill: the ground is cut and filled along it, it crosses deep hollows on viaducts and the river at Polson on a red cable-stayed bridge with 16 m of clearance. The two-lane roads it replaced and the buildings in its way are gone; side roads run up to its edge, and there is a gap in the barrier at each town. Overhead green signs name the towns and the Wild Horse turn-off. Its edges slope down to the ground, so you can drive on and off it anywhere. It is drawn in full (lanes, lines, barrier, signs) within about 2.5 km of the camera and as a plain grey ribbon out to 16 km, so it shows from the air, and on the maps as a pale line.
- **The Wild Horse bridge:** a four-lane road from beside the build pad (it starts at the pad's east edge, level with the pad and with no barrier for its first 40 m, so you can drive straight off the pad onto either side) north off the island and 2.2 km across the water on a white cable-stayed bridge, its A-shaped towers 110 m above the deck and the deck 54 m above the lake between them, so boats and small planes fit underneath, to a junction with the lake loop on the north shore between Dayton and Rollins. Red beacons on the towers and lamps along the deck light up at night.
- **Highway traffic:** cars and lorries on the loop and the bridge road near you, four lanes each way, each at its own speed (quicker in the inside lanes). They follow the one ahead at a safe gap, pull out to pass, keep right when they can, and brake or change lanes for you. Settings, World: **High traffic** puts three times as many on the highway (about 90 within 1.5 km). See [Highway traffic cars](#highway-traffic-cars).
- **Day and night:** a whole day takes 20 minutes, 10 of daylight and 10 of night. The sun rises in the east, crosses the southern sky and sets in the west in an orange glow; at night the moon follows it across, the stars come out, and the runway lights come on at every airport. The time is shown at the bottom right. Settings can hold it at day or at night, or jump to dawn, noon, dusk or night.
- **The full map** (M) shows the whole lake and the land round it with the towns, islands, airports and wizard towers. Click it to set a **waypoint**: it shows on the mini map (at the edge, with a line, when it is out of sight) and its distance and compass bearing appear at the bottom right.
- **Altitude** on screen is real, in metres above sea level, and the air thins with real altitude, so wings lose a little lift at the lake's 881 m.

### Destruction

Every building in the towns and every wizard tower can be shot or blown down. All of it is put back when you press Build.

- **Buildings** have health for the space they enclose: 2 HP per cubic metre for wooden houses, sheds and barns, 4 for brick (schools, churches, apartments, hotels), 6 for concrete (shops, warehouses, industry), up to 150,000. A typical house has about 1,000 to 3,000 HP. Brought to zero, a building falls to a low heap of rubble in a cloud of dust.
- **Wizard towers** are built of stone blocks, 24 round and 18 high, each with about 4,000 to 6,000 HP (0.6 HP per cubic metre of stone). A destroyed block leaves a hole. When a ring of the tower loses half its blocks it can no longer carry the weight above it: that ring and everything over it break loose, a piece per ring and one for the roof, and come crashing down, tipping toward the side that was shot away. Fallen pieces turn to fixed rubble once they stop moving.
- Bullets do 4 HP, cannon shells 1 HP per kJ they carry (a shell goes on through anything it destroys), and blasts their usual damage falling off with distance.

**Water.** Spawned builds float. Each part pushes aside water equal to its own solid volume (its mass over its material's density), so wood floats and steel sinks; and air sealed inside a build (empty grid cells that cannot be reached from outside without passing through a part) floats it too, so a closed steel hull floats as a real one does. If any part of a hull is destroyed, its sealed air floods. Water also drags on whatever moves through it. The character swims, with head and shoulders out of the water; Space swims up. The lake bed is shaped from the distance to shore, down to the real 113 m deepest point.

**Re-centring.** Whenever the character gets 1.5 km from the middle of the world, everything is moved back by whole kilometres so that positions stay small and physics stays precise anywhere on the lake. Nothing changes that you can see or feel.

**Solid ground and trees.** The ground and tree trunks are solid around the character and every spawned body (out to 200 to 320 m, and further ahead of anything moving fast). Bullets and cannon shells also stop at the ground however far away they land.

**How it is built.** `tools/fetch_terrain.py` downloads the elevation data on your own computer into `map/`. `tools/bake_map.py` turns it into the game's map in `map_data/` and writes `scripts/map_info.gd`. It resamples the data to a metre grid, levels the pad, runways, lodge and villa sites, shapes the lake bed, traces the wall and places every tree. Both scripts only need running again to change the map; their output is already in the repository. Elevation data: Mapzen Terrain Tiles on AWS Open Data, from USGS 3DEP and others.

## Saves

Press the **Saves** button in the bottom-right corner. Type a name and press Save, or pick a build from the list and press Load. Loading replaces the current build and deleting is permanent, so both ask for a second click.

Every build is one `.json` file in the `saves` folder, next to `project.godot`. In an exported game the folder sits beside the program.

- **Share a build:** send someone its `.json` file.
- **Add a build:** drop its `.json` file into `saves` and press Refresh.
- **Make one outside the game:** the files are plain text. [`saves/README.txt`](saves/README.txt) describes the format, and `saves/example-gate.json` is a small build written by hand.

## Units

One grid cell is a 0.25 meter cube. Sizes and positions are stored as whole multiples of 0.005 block (1.25 mm). The scale is one number, `CELL`, in `scripts/units.gd`. The simulation works in SI units at true size: meters, kilograms, newtons. Y is up; X and Z are the ground plane.

## Project layout

| Path | Contents |
| --- | --- |
| `project.godot` | Project settings: Jolt physics, 240 physics steps per second |
| `scenes/main.tscn` | The one scene. Everything else is built in code. |
| `scripts/main.gd` | Sets up the sky, ground, build pad, player, tools and interface |
| `scripts/units.gd` | The grid scale and the smallest size increment |
| `scripts/player.gd` | Character movement, step-up, pushing and camera |
| `scripts/build_grid.gd` | Stores every part; overlap rules, mass and center of mass |
| `scripts/build_controller.gd` | The five build tools, sitting, and switching between building and spawned |
| `scripts/gamepad.gd` | Reading Xbox and PlayStation controllers: names of every control, dead zones and curves |
| `scripts/spawner.gd` | Spawn: welds the build into rigid bodies, runs the machines, and handles part health |
| `scripts/montana_blocks.gd` | Build 97: the far look of Montana's towns, every building a block, out to 24 km |
| `scripts/native.gd` | The native sim kernel's switch: whether its library loaded, Settings > Game "Native physics kernel", the cross-check |
| `native/` | The native sim kernel (C++ GDExtension): `src/gate_vm.cpp` (logic gates), `src/aero_kernel.cpp` (wings, ground effect, body drag), `src/drive_kernel.cpp` (turning and sliding joints, waiting reload gates and rockets), `src/seek_kernel.cpp` (seekers' target search), `src/stress_kernel.cpp` (stress model loads), `bin/` (built for Linux and Windows), `BRIEF.md` (the plan, phase by phase) |
| `tools/build_native.sh`, `tools/native_match_test.gd` | Builds the kernel for Linux and Windows; checks it gives exactly what the GDScript gives on every save |
| `scripts/combat.gd` | Guns, cannon shells, ammo generators and explosives |
| `scripts/part_library.gd` | Part shapes: meshes, collision, volume |
| `scripts/mech_models.gd` | Display models for the mechanical parts |
| `scripts/mesh_kit.gd` | Helpers that build meshes from boxes, cylinders and gear discs |
| `scripts/material_library.gd` | Materials: density, friction, strength, look |
| `scripts/part_settings.gd` | The settings each kind of part has, with defaults and limits |
| `scripts/part_ports.gd` | The signal inputs and outputs each kind of part has |
| `scripts/save_manager.gd` | Saving and loading builds |
| `scripts/hud.gd` | The on-screen interface |
| `scripts/minimap.gd` | The mini map |
| `scripts/scenery.gd` | Grass round the pad |
| `scripts/terrain.gd` | The map: ground drawn round the camera, solid ground near the character and spawned bodies, the lake and the wall |
| `scripts/forest.gd` | Every tree, drawn in 1 km squares, solid near the character |
| `scripts/landmarks.gd` | The airports, the Melita dock and lodge, the Cromwell villa and the carrier |
| `scripts/logic.gd` | Logic blocks, sensors, light panels, vanish blocks, propellers and lift-gas tanks |
| `scripts/sound.gd` | Sound: effects, machine loops, wind and nature, volumes |
| `scripts/menus.gd` | Title screen, pause menu, and the windows they open |
| `scripts/parts_guide.gd`, `parts_guide_text.gd` | The parts guide window and its pages |
| `tools/make_sounds.py` | Makes every sound in `sounds/` from scratch |
| `scripts/engines.gd` | Fluid networks, fuel, pumps, cylinders, jet engines and rockets |
| `scripts/daylight.gd` | Day and night: sun, moon, sky, stars and runway lights |
| `scripts/world_map.gd` | The full map (M) and waypoints |
| `scripts/towers.gd` | The wizard towers: placing, building, damage and collapse |
| `scripts/towns.gd` | The real towns: roads, buildings and bridges, built in 1 km squares near the camera, and buildings being destroyed |
| `scripts/origin.gd` | Re-centring the world on the player |
| `scripts/settings.gd` | Loading, saving and applying the settings |
| `scripts/settings_panel.gd` | The settings window |
| `scripts/map_info.gd` | Where the baked map data sits; written by `tools/bake_map.py` |
| `scripts/replay.gd` | Records the last 30 seconds and plays them back |
| `scripts/game_hud.gd`, `graph_view.gd` | Health, cash, announcements, windows, and graph screens drawn on screen |
| `scripts/profile.gd` | The three save slots: cash, races won, best times, missions, birds, ghosts and the clock |
| `scripts/stress.gd` | The stress view and structural failure |
| `scripts/rigging.gd` | Electromagnets, winches and hooks, couplers and fuel transfer |
| `scripts/weather.gd`, `weather_panel.gd` | Weather, wind, waves and seasons, and the Weather window |
| `scripts/disasters.gd`, `tornado.gd` | Tornadoes, hurricanes, tsunamis, earthquakes and the volcano |
| `scripts/caves.gd` | The caves: tunnels, caverns, crystals and the headlamp |
| `scripts/highways.gd` | The eight-lane lake loop and the Wild Horse bridge: lanes, lines, barrier, signs, bridges, solid surface |
| `scripts/roads.gd` | The highway network for traffic and car races |
| `scripts/traffic.gd` | Cars on the town roads, cars and lorries in the highway lanes (real near you, stand-ins further off; their turns), and planes between the airports |
| `scripts/traffic_cars.gd`, `traffic_driver.gd` | The highway cars' builds and stand-in meshes; the driver of a real one |
| `tools/make_traffic.py`, `traffic/` | Writes the five highway car builds |
| `tools/make_viper_interceptor.py`, `tools/make_tank.py` | Write the Viper Interceptor and the Heavy Tank |
| `tools/armed_test.gd` | Headless test of both: `tank_pad`, `tank_drive`, `tank_turret`, `tank_fire`, `viper_weapons` |
| `tools/make_apache.py` | Writes the Apache attack helicopter (its flight computer, turret, guns and missiles) |
| `tools/ground_effect_test.gd` | Headless test of ground effect (Build 67): `tunnel` reads an 8 m wing's lift and drag at heights from 0.25 m to 40 m over the lake and the pad; `fly <build.json> lake\|runway [height] [speed] [pitch] [hold=<m>]` flies a build low with K held (and W / S worked to hold a height) and prints its height, speed and pitch |
| `tools/make_skimmer.py` | Writes the Skimmer, the ground-effect test craft (`python3 tools/make_skimmer.py saves/Skimmer.json [thrust N each] [tail trim deg]`) |
| `tools/apache_test.gd` | Headless test of the Apache: `hover`, `fly`, `turns`, `land`, `weapons` |
| `tools/make_wolf.py` | Writes the Wolf, the four-legged walker (its legs and trot, turret, guns and missiles) |
| `tools/wolf_test.gd` | Headless test of the Wolf: `stand`, `walk`, `turns`, `weapons` |
| `tools/make_mustang.py` | Writes the Super Mustang (its contra-rotating propellers, flight computer, guns and missiles) |
| `tools/mustang_test.gd` | Headless test of the Super Mustang: `ground`, `takeoff`, `air`, `turn`, `top`, `climb`, `guns`, `blimp`, `missile` |
| `tools/make_xq92.py` | Writes the XQ-92 drone (its box wing, lift fans and louvres, hover and flight computers, coilguns and missiles) |
| `tools/xq92_test.gd` | Headless test of the XQ-92: `ground`, `hover`, `go`, `brake`, `air`, `turn`, `top`, `high`, `guns`, `missile` |
| `tools/make_fancar.py` | Writes the Spéirling Strike fan car (its double wishbones and logic springs, fans and hover, cold-gas jets, weapons pods and missile barrage) |
| `tools/fancar_test.gd` | Headless test of the Spéirling Strike: `pad`, `launch`, `top`, `corner`, `brake`, `reverse`, `bridge`, `hover`, `fly`, `guns`, `missile`, `barrage` |
| `tools/traffic_test.gd` | Headless test of the real highway cars: `models`, `near`, `uturn`, `crash` |
| `scripts/races.gd` | Air, car and boat races, rivals, cargo runs and the people who offer them |
| `scripts/ghosts.gd` | Recording your best run and racing it as a ghost |
| `scripts/missions.gd` | The missions board, photo jobs and the map's markers |
| `scripts/bird_data.gd`, `birds.gd`, `bird_guide.gd` | The 23 birds and their facts; flying, nesting and spotting them; the bird guide |
| `scripts/photo_camera.gd` | The camera, its filters and the photos window |
| `scripts/fuel.gd` | Fuel stations, pumps and prices |
| `scripts/damage_fx.gd` | Smoke, scorch, fuel-tank fires and coughing engines; badly hurt parts darken |
| `scripts/hit_marks.gd` | Bullet holes, blast scorch and scrapes as decals on the body hit, capped by the effects level |
| `scripts/failure_log.gd` | Notes of every break, crash and jam, and the log window (L) |
| `scripts/blimps.gd`, `ground_targets.gd`, `targeting_hud.gd` | Blimps, and the armoured vehicles at the ground target sites (and their guns and SAMs), the police cars and the warships on the lake; the lock boxes on the screen |
| `scripts/enemy_jets.gd`, `enemy_fire.gd`, `threat_hud.gd` | The enemy jets (MiG-29s and Su-47s: their flight model, who they fight, dogfighting and gun runs); the rounds and missiles the enemies fire and who they fire at; the missile and lock warnings, the enemy jet marks and the gun sight |
| `scripts/wanted.gd`, `wanted_hud.gd` | The wanted system: crimes, wanted levels, who joins in, sight and radio, escaping and reinforcements; the stars on the screen |
| `scripts/military_base.gd` | The military base: fence, gates, towers, buildings, runway, garrison and restricted zones |
| `tools/wanted_test.gd` | Headless test of the wanted system: `peaceful`, `ground`, `aircraft`, `naval`, `civilian`, `trespass`, `escalate`, `airspace`, `escape`, `blimp` |
| `scripts/boats.gd`, `ice.gd`, `flowers.gd` | Docks and summer boats, winter ice, spring flowers |
| `scripts/volcano.gd` | The volcano's cone, crater and lava lake |
| `scripts/assembly_menu.gd` | The sub-assemblies menu (7) |
| `scripts/inspector.gd` | The Inspector (8): links, shafts, gears and fluids drawn live |
| `scripts/perf_overlay.gd`, `profiler.gd` | The performance overlay (F3) and the timers behind it |
| `scripts/test_stand.gd` | The test stand: dyno and wind tunnel |
| `scripts/material_textures.gd` | Each material's texture scale and bumps; written by `tools/make_textures.py` |
| `tools/make_textures.py` | Draws every material texture in `textures/materials/` from scratch; `--detailed` the 1024 px set in `textures/materials/detailed/` |
| `scripts/camera_fx.gd`, `scripts/motion_blur.gd` | What the camera does: colour grade, depth of field, motion blur, heat haze, sun glare and shake |
| `shaders/motion_blur.glsl`, `shaders/heat_haze.gdshader`, `shaders/sun_glare.gdshader` | Motion blur's compute pass, the heat haze shimmer and the sun's glare |
| `tools/camera_test.gd`, `tools/shots/camera.gd`, `tools/shots/camera_movie.gd`, `tools/motion_blur_check.gd` | Tests for the camera's effects; pictures of each; 10 s clips of a jet run and the Wolf trotting; a small scene that shows motion blur works on the renderer (CAM_SPIN=1: the camera alone moving blurs nothing) |
| `tools/performance_test.gd`, `tools/wear_cost.gd` | Checks for the occluders in towns and caves, the draw ranges and the effects warm-up; the cost of the part shader's wear on a 2,000-part wall (off, light, heavy) |
| `scripts/vfx.gd` | Every effect: fire, smoke, fireballs, trails, tracers, muzzle flashes, hits, explosions, dust, tyre marks, contrails and weather splashes, pooled and capped per effects level |
| `tools/vfx_test.gd`, `tools/shots/effects.gd` | Tests for the effects' caps and budget; pictures of each effect |
| `scripts/plants.gd`, `shaders/plant.gdshader` | The native plants: where each grows, in squares round the camera, and their seasons |
| `tools/plants/catalog.json`, `tools/make_plants.py`, `tools/save_plants.gd` | The 45 species, and the maker of their meshes (`plants/meshes/`) and atlas (`textures/plants/atlas.png`) |
| `tools/plants_test.gd`, `tools/shots/plants.gd` | Tests for the plants; pictures of every species and each community in four seasons |
| `scripts/grass.gd`, `shaders/grass.gdshader`, `shaders/clutter.gdshader` | Grass and ground clutter in squares round the camera |
| `shaders/terrain_lookup.gdshaderinc`, `textures/ground/` | The ground's height lookups, shared by the ground and the grass; the close-up ground set |
| `shaders/water_detail.gdshader`, `shaders/water.gdshaderinc` | The lake in detail (Medium effects and up) and the lake's shared body |
| `tools/ground_test.gd` | Tests for the grass squares, the lake and tree sway |
| `shaders/part.gdshader`, `part_tint.gdshader`, `part_refract.gdshader`, `part_shine.gdshader` | Building parts: textures laid on in metres, wear, weather and damage, and see-through glass |
| `tools/materials_test.gd`, `tools/shots/materials.gd` | Tests for wear, hit marks, glass and the detailed set; pictures of every material in a row |
| `tools/smoke_test.gd`, `disaster_test.gd`, `race_test.gd`, `stand_test.gd`, ... | Headless tests: `godot --headless --path . -s tools/smoke_test.gd`; `tools/load_all.gd` loads every script to catch errors |
| `tools/shot.gd`, `model_shot.gd`, `material_shot.gd`, `moon_shot.gd` | Screenshots with a real renderer, for checking looks |
| `tools/shots/overhaul.gd` | The graphics overhaul's five before-and-after views on Ultra and Low (set SHOT_TAG, SHOT_PRESETS, SHOT_VIEWS); needs `--rendering-driver vulkan` |
| `tools/shots/graphics_settings.gd` | The settings window's graphics rows and the frame-time readout |
| `scripts/clouds.gd`, `shaders/clouds.gdshaderinc`, `shaders/clouds_over.gdshader` | The volumetric clouds: driven by the weather, their shadows, the fog inside them, and the pass that draws them over the land |
| `tools/shots/clouds.gd`, `tools/shots/sdfgi_spike.gd` | Pictures of the clouds in each weather and from the air; the SDFGI spike (hills, world shifts) |
| `CREDITS.md` | Where anything not made by the game's own code comes from, and its licence |
| `tools/benchmark.gd` | Frame times over fixed scenes: `pad`, `f35_lake`, `viper_traffic`, `far_mountains`, and the overhaul's `town_traffic`, `jet_forest`, `pad_battle`; `BENCH_SET="key=value,..."` changes settings on top of the preset (Build 67) |
| `tools/graphics_test.gd`, `atmosphere_test.gd`, `quality_test.gd` | Headless tests of the graphics settings, presets, auto quality and the haze |
| `tools/build_kit.py`, `make_f14.py`, `make_b2.py`, `make_sr71.py`, `make_j27.py`, `make_b1.py`, `make_plane.py` | Write builds from code: the F-14 (`python3 tools/make_f14.py "saves/F-14 Tomcat.json"`), its Mark 2 (`python3 tools/make_f14.py "saves/F-14 Tomcat Mark 2.json" --mk2`), the B-2 (`python3 tools/make_b2.py "saves/B-2 Spirit.json"`), the SR-71 (`python3 tools/make_sr71.py "saves/SR-71 Blackbird.json"`), the J-27 (`python3 tools/make_j27.py "saves/J-27.json"`), the B-1B (`python3 tools/make_b1.py "saves/B-1B Lancer.json"`) and the big delta plane |
| `tools/make_shrike.py`, `finish_shrike.py`, `shrike.names.json` | Write the Shrike (the commands are at the top of `make_shrike.py`), and its part names for the tests |
| `tools/shrike_test.gd` | Flight test of the Shrike: every mode of `f35_test.gd`, and weigh, slow, swing (decoupled past 90° off the path) and doors |
| `scripts/drones.gd`, `drone_hud.gd` | Drone bays: the stored drones, their orders, flight model and little missiles; their panel and marks on the screen |
| `tools/make_f35_mini.py`, `make_stealth_drone.py`, `f35_mini.names.json` | Write the F-35 Mini (the commands are at the top; the last step is the Shrike's `finish_shrike.py`) and the Stealth Drone, and the Mini's part names for the tests |
| `tools/f35_mini_test.gd` | Flight test of the F-35 Mini: every mode of `shrike_test.gd` and `f35_test.gd`, and its drones: form, hunt, strike, guard, parked, rebuild, gone |
| `tools/build_look.gd` | Quick pictures of a build file on its own, against a plain sky, from any of ten sides |
| `tools/build_shot.gd` | Pictures of a build file from six sides (add `lit` for its lights on) |
| `tools/shape_shot.gd` | Checks each curved shape's volume against the part table and pictures them |
| `tools/ladder_test.gd` | Climbs ladders on the pad, spawned and on a fleet vehicle: up with the stick and with A, hanging, climbing down and pushing off |
| `tools/sr71_test.gd` | Flight test of the SR-71 (ground, takeoff, air, missile, fast, reload, ladder, gear, and camera: the first-person view from the camera part) |
| `tools/b1_load.gd` | Loads the B-1B save the way the game does and reports any part skipped or link dropped |
| `tools/b1_test.gd` | Flight test of the B-1B (ground, takeoff, air, fast: flat out with the afterburners; bomb: guided bombs on a ground target site; homing: missiles on four blimps; gear, ladder) |
| `tools/enemy_test.gd` | The enemies: each missile against a stand-in flying straight or breaking at 8 g (from the tail, the beam and head on); three Su-47s after a stand-in flying circles; a flight of MiG-29s against the J-27 (flying straight, dodging, and fighting back); a SAM site, flown past and dodged; tanks and carriers shooting at you on foot; jets leaving you alone on the ground until a site is wiped out; the J-27's guns |
| `tools/ground_target_test.gd` | The ground target sites: where they come up, the vehicles driving about, seekers locking them, guns and a blast wearing them down, a new site after one is wiped out |
| `tools/j27_test.gd` | Flight test of the J-27 (ground, takeoff, air, hyper: cobra, flip, tight loop and rolls; fast: to the top speed along the longest run in the world; missile, gear, ladder, camera) |
| `tools/f14_test.gd`, `b2_test.gd`, `plane_test.gd`, `pad_test.gd` | Flight tests of the F-14 and its Mark 2 (ground, takeoff, air, missile, fast, reload, ladder; barrage and dud for the Mark 2's weapons and arming; gear, the gear going up and down by itself over the lake), the B-2 (ground, takeoff, air, bomb, low, ladder, and handling: hands off between stick inputs, with the sideslip and rates; prints tick times) and the delta plane, and the controller test |
| `tools/runway_test.gd` | To runway: from build mode, seated, again for the next runway, and rolling down it |
| `tools/check_shaders.gd` | Compiles every shader and reports failures |
| `tools/find_caves.py` | Searches the heights for cave sites |
| `shaders/terrain.gdshader` | Lifts the ground to the baked heights and colours it |
| `shaders/water.gdshader` | The lake surface, its waves and a tsunami |
| `shaders/tree_crown.gdshader` | The pines through the seasons |
| `shaders/swirl.gdshader` | A tornado's funnel and its skirt of dust |
| `map/` | The downloaded elevation data |
| `map_data/` | The baked map: heights, trees, buildings, wall, mini map picture |
| `tools/fetch_terrain.py` | Downloads the elevation data (run on your own computer) |
| `tools/fetch_osm.py` | Downloads the real roads and buildings (run on your own computer) |
| `tools/fetch_montana.py` | Build 97: downloads Montana's open map data (Overture Maps) into `tools/osm_cache/montana/` |
| `tools/montana_common.py` | Build 97: where a longitude and latitude go on the map (with the true-to-scale bend round Helena), and the elevation tiles |
| `tools/bake_montana.py` | Build 97: bakes the state's ground layers, lakes, woods and airports (`map_data/terrain_state/helena/city.png`, `montana_water.json`) |
| `tools/bake_montana_places.py` | Build 97: bakes the state's roads, buildings, rivers, far blocks and maps (`map_data/montana/`, `montana_blocks.bin`, `montana_places.json`, `minimap_state/helena.png`) |
| `tools/montana_test.gd` | Build 97: checks the Montana map: seams, heights, scale, C++ heights, the wall, streets, buildings, drops round the state |
| `tools/shots/montana.gd` | Build 97: pictures of Helena, East Helena, Great Falls and the mountains round Bozeman |
| `tools/bake_map.py` | Turns the elevation data into the game's map |
| `tools/towns.py` | Lays the OpenStreetMap roads, buildings and bridges on the baked ground (called by `bake_map.py`) |
| `tools/highways.py` | Plans, levels and grades the lake loop and the Wild Horse link, and writes `map_data/highways.json` (called by `bake_map.py`) |
| `tools/highway_test.gd` | Headless test of the highways: the baked road, a fast drive along it, and the traffic |
| `saves/` | Saved builds, the format guide and an example |
| `shaders/pad_grid.gdshader` | Draws the grid lines on the build pad |

## Roadmap

1. Build mode: grid, five tools, materials, character, camera, saves
2. Spawn: welding, collisions, friction, wheels, hinges, motors, seats
3. Drivetrain and actuators: gears, belts, cranks, pistons, servos, springs
4. Aerodynamics, drag, thrusters, lift gas
5. Logic, sensors, PID control
6. Fluids and engines
7. Water and buoyancy
8. The open world
9. Combat and health

## License

MIT. See [LICENSE](LICENSE).
