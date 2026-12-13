# Overnight run, 12 to 13 December 2026: ten upgrades

All ten tasks are done, each as its own PR against `main`, stacked so each one builds on the one before. Nothing has been merged: merging is yours.

## Merge order

Each PR says "merge after #N". Merge them in this order:

1. **#53** Viper Interceptor and Heavy Tank (your armed-vehicles branch). The stack was built on it because it wasn't merged yet, so #54 carries its commits too.
2. **#54** Build 46: the far land filled in
3. **#56** Build 47: flight HUD, ILS, approach lights and PAPI
4. **#57** Build 48: crash damage where you hit
5. **#58** Build 49: ejection seats, fire and wreckage
6. **#59** Build 50: carrier ops
7. **#60** Build 51: service pads
8. **#61** Build 52: building QoL
9. **#62** Build 53: smarter police
10. **#63** Build 54: sound
11. **#64** Build 55: performance pass

**Clash with the Dart:** PR #55 ("Build 46: the Dart") also calls itself Build 46, and so does #54. I left the Dart alone and didn't renumber anything. Whichever you merge second will clash in the README's "New in Build 46" heading and in hud.gd's VERSION. Keeping both sections and the higher version fixes it.

## Each task

| # | Task | PR | State |
|---|---|---|---|
| 1 | Far land fill | [#54](https://github.com/kinglinklink/Ideal-world/pull/54) | Done |
| 2 | HUD and ILS | [#56](https://github.com/kinglinklink/Ideal-world/pull/56) | Done |
| 3 | Contact damage | [#57](https://github.com/kinglinklink/Ideal-world/pull/57) | Done |
| 4 | Ejection seats | [#58](https://github.com/kinglinklink/Ideal-world/pull/58) | Done |
| 5 | Carrier ops | [#59](https://github.com/kinglinklink/Ideal-world/pull/59) | Done |
| 6 | Service pads | [#60](https://github.com/kinglinklink/Ideal-world/pull/60) | Done |
| 7 | Build QoL | [#61](https://github.com/kinglinklink/Ideal-world/pull/61) | Done, no full UI restyle |
| 8 | Smarter police | [#62](https://github.com/kinglinklink/Ideal-world/pull/62) | Done |
| 9 | Sound | [#63](https://github.com/kinglinklink/Ideal-world/pull/63) | Done, checked by numbers only |
| 10 | Performance pass | [#64](https://github.com/kinglinklink/Ideal-world/pull/64) | Done, cloud CPU numbers only |

Before each PR I ran load_all, smoke_test, viper_test (launch), traffic_test (models), armed_test (tank_drive, viper_weapons), wanted_test (ground) and that build's own tests. All passed every time.

## What to try first

1. Merge the stack, then fly the F-35 out to the carrier with the new HUD and land on it (Builds 47 and 50), with the sound on (Build 54).
2. Get a wanted level near Polson and watch for the roadblocks and the helicopter (Build 53).
3. On the HP laptop, pick Settings > Display > Low, then run `godot --path . -s tools/benchmark.gd -- pad 60 low` on it and on your PC with `high`. Those are the first real numbers with drawing included.

## Broken or left out

- **Far lakes:** you can't float on the new far lakes and rivers yet. Buoyancy only knows Flathead Lake, so a seaplane on Whitefish Lake sinks (Build 46).
- **Far towns:** the new towns and rivers are generated, not real outlines, because OpenStreetMap couldn't be reached from the cloud. No US 2 yet (Build 46).
- **HUD:** it's drawn centred on the screen, so it's only roughly right in chase views. Bush strips have no PAPI (Build 47).
- **Carrier:** the ship doesn't pitch or roll and has no ILS. A whole approach was never flown by a test (Build 50).
- **Service pads:** a serviced build's logic restarts as after a spawn. Only your own build gets serviced. The base pad sits outside the base gate (Build 51).
- **Build QoL:** mirrored propellers and left/right parts aren't flipped. At 1600 px wide, the bottom bar's Search and X/Y/Z boxes cover "1 Place" and "2 Delete" (that overlap was there before) (Build 52).
- **Police:** route finding uses town and country roads, not the highways (Build 53).
- **Sound:** traffic, boats and blimps have no Doppler. Levels were set by numbers, not by ear (Build 54).
- **Performance:** nothing was measured on a real GPU, so the 40 fps (laptop, Low) and 120 fps (PC, High) targets are untested. The F-35 is slow mainly because of its 524 number gates (2.3 to 3.4 ms a physics tick on the cloud CPU). Changing that would change how it flies, so it was left as it is (Build 55).
