# Native sim kernel: implementation brief

For Duet. The why, with all the measurements, is in Daniel's doc "Ideal World performance symposium". This file is the how.

## The goal

Get Daniel's PC (Ryzen 7 3700X, 8 cores / 16 threads, RTX 3070 Ti, 1080p) to a stable 60+ fps in the heavy scenes by taking the work off the one thread that is maxed out.

Physics runs 240 times a second, and every tick runs the machine systems in GDScript on the main thread. Each second that thread must fit `240 × tick + 60 × frame ≤ 1000 ms`. On the cloud computer (Xeon 2.1 GHz, headless, High) scripts are 70 to 81% of every frame and 81 to 94% of that runs inside the ticks:

| Scene (tools/benchmark.gd) | Frame | Machine systems | Traffic and enemy AI | Once-a-frame scripts | Jolt and engine |
| --- | --- | --- | --- | --- | --- |
| f35_lake | 80.7 ms | 44.2 | 10.6 | 10.5 | 15.4 |
| viper_traffic | 52.9 ms | 14.0 | 15.9 | 7.2 | 15.8 |
| pad_battle | 169.6 ms | 102.8 | 13.7 | 7.6 | 45.5 |

(ms a frame, 8 physics ticks a frame.) The kernel moves the "machine systems" column to C++ and spreads machines over the cores.

## What the prototype in this branch proves

`native/` is a GDExtension (C++, godot-cpp, built for the Godot 4.6 API) with two classes. Both match the GDScript bit for bit:

| Class | Ports | GDScript | Native | Same answer |
| --- | --- | --- | --- | --- |
| `GateVM` | logic.gd `_gate_passes` / `_vm_pass` (the Build 59 registers) | F-35 0.300 ms a tick, Wolf 0.226, Rampart 0.461 | 0.0042, 0.0033, 0.0063 (69 to 73× faster) | Every register and gate memory identical over 3,000 ticks of random inputs |
| `AeroKernel` | spawner.gd `_run_aero`'s panel loop, reading each body from the physics server and applying the forces there | F-35 0.421 ms a tick, B-2 Mark 2 0.174 | 0.0099, 0.0045 (39 to 43×) | Every push and twist identical to the bit |

`GateVM.run_many` shares 16 machines over `WorkerThreadPool::add_native_group_task`: 1.4 to 2.2× on the cloud computer's 2 cores.

Run them yourself:

    tools/build_native.sh                       # Linux .so and Windows .dll into native/bin
    godot --headless --path . --import          # once, so Godot registers native/iw_native.gdextension
    godot --headless --path . -s tools/native_gate_bench.gd -- "saves/F-35 Lightning II.json"
    godot --headless --path . -s tools/native_aero_bench.gd -- "saves/F-35 Lightning II.json"

`tools/xform_cost.gd` times the node upkeep of 1,268 part meshes under moving bodies (see phase F).

## Ground rules

1. **Physics results must not change.** Native code must give exactly what the GDScript gives, to the last bit: the same sums in the same order. Vector3 maths is float32 (`real_t`) where GDScript uses Vector3 methods and operators; scalars are double; a double multiplying a Vector3 is cast to `real_t` first, as GDScript's Variant operators do. Use Godot's own min/max/clamp/fposmod/smoothstep formulas (see the helpers at the top of `gate_vm.cpp` and `aero_kernel.cpp`). No `-ffast-math`, no `-march=native`, no FMA: keep godot-cpp's default flags.
2. **The GDScript stays as the yardstick.** Keep every GDScript path. Add a switch `Native.enabled` (Settings > Game, "Native physics kernel", on by default when the library is loaded) and a cross-check mode that runs both and compares, the way `Logic.cross_check` and `tools/logic_match_test.gd` do for the gates.
3. **The game must run without the library.** Never name a native class in GDScript where the parser sees it; use `ClassDB.class_exists`, `ClassDB.instantiate` and `ClassDB.class_call_static`, as the bench tools do. No library, or a load failure: the GDScript path, exactly as today.
4. **Compare inside a physics tick.** In `_process` the nodes are one tick behind the physics server (their state is synced at the next tick's start), so a native read and a node read only agree in `_physics_process`.
5. **One phase per PR**, built on main, with before/after `tools/benchmark.gd` numbers (`f35_lake`, `viper_traffic`, `pad_battle`, 12 s, High) and a README build entry like the others, including what didn't help. Every existing test passes. Daniel merges.
6. **Commit the built libraries** in `native/bin` (Linux .so and Windows .dll), so Daniel needs no compiler. Rebuild both with `tools/build_native.sh` whenever `native/src` changes. The Windows DLL imports only KERNEL32 and msvcrt. It has not been run on Windows yet: say so in the first PR so Daniel tries it.
7. **Ask Daniel before changing traffic.gd or traffic_driver.gd**: an earlier build left them alone at his request.

## Phases

### A. Quick wins in GDScript (no native code, its own PR)

- **Step cap switch.** `physics/common/max_physics_steps_per_frame` is 8. When a frame runs long the next runs more ticks and runs longer still, so the frame rate falls off a cliff. A Settings > Game switch "Hold the frame rate under load" sets it to 5 (the world slows a little instead). Off by default until Daniel tries it.
- **Flight HUD** (`flight_hud.gd`): 3.1 ms a frame in f35_lake. Redraw it at most 30 times a second.
- **Plants** (`plants.gd` `_process`): 2.3 ms a frame. It rebuilds the wanted-tiles dictionary every frame; re-pick only after the camera has moved a few metres, or the level or season changes.
- **Background AI rates** (traffic, town traffic, enemies: 1.3 to 2.0 ms of every tick): decisions 30 to 60 times a second, forces every tick. Ask Daniel first (rule 7).

### B. Kernel foundations

1. Turn the prototype into the real extension: `scripts/native.gd` as the one place that checks for the library and holds `enabled`.
2. **Gates.** `logic.gd` hands its compiled program (`_build_program`'s arrays) to a `GateVM` and runs `tick` instead of `_gate_passes`. The gate memories (latch, timer, PWM, PID) live in `_state` dictionaries today: everything that reads or resets them (cross-check, `_on_teleported`, `_clear`, parts destroyed or added) must go through the VM (`get_memory` / `set_memory`). Port subtleties already handled: register index -1 means the last register (GDScript's negative indexing), a PID that isn't on its last pass skips the changed-check.
3. **Wings.** Replace `_run_aero` with `AeroKernel`, adding what the prototype left out: ground effect (`_ground_effect`), the wind per body (`Weather.wind_at`, passed in each tick), the held body (no `limit_length`, plus `_note_air`), and the stress `applied` dictionary when `Stress.view or Stress.failure`.
4. **Body drag** (`_run_body_drag`).
5. **`tools/native_match_test.gd`**: every saved build flown or driven with scripted inputs, both ways, every output and every body force compared. Zero differences on every save.

Check: zero differences, f35_lake faster, README entry.

### C. Drivetrain and engines

`_run_turners`, `_run_sliders`, `_run_gears` (motors, servos, clutches, brakes, gears, belts), `_run_thrusters`, `_run_gyros`, `_run_reload_gates`, fluids and engines, `_run_buoyancy`. Today these are dictionary lookups per joint per tick (`props.get(...)`, `str(...)`): compile each machine's joints into flat arrays at spawn, as the gates are. Joint motor targets are written back on the main thread in one batch. Check: zero differences; the car, tank and plane tests pass both ways.

### D. Damage and sensors

`_run_crash_damage`, `stress.run`, the seekers (`logic.gd` `_run_seekers`: 2.4 ms a tick in pad_battle), sensors and impact detectors. Check: zero differences; the combat tests pass.

### E. Machines side by side

One native object per tick that holds every machine (your build, each real traffic car, missiles): read all bodies on the main thread, work every machine out over `WorkerThreadPool::add_native_group_task`, write all forces back on the main thread in a fixed order. Each machine writes only its own buffers. Check: results identical with 1 worker thread and with 16.

### F. The next floor (measure each, keep only what helps)

- **Nodeless parts:** each part is a MeshInstance3D plus a CollisionShape3D; moving 1,268 hidden part meshes costs 0.15 ms a tick in node upkeep (0.29 ms shown). Build shapes with `PhysicsServer3D.body_add_shape` and draw merged meshes as RenderingServer instances.
- **Jolt:** merge welded collision boxes; try fewer solver steps for traffic cars (halving them saved about 10 of 45 ms a frame in pad_battle, noisy).
- **Drawing thread:** `rendering/driver/threads/thread_model = Separate` on Daniel's PC only (Godot's docs warn of known bugs).

## Not to repeat (README, Build 59)

Physics "Run On Separate Thread" was about 30% slower; GDScript WorkerThreadPool for wing forces was slower than doing them in one go. Both lost to hand-off costs; the kernel avoids them with one batched read and one batched write a tick.
