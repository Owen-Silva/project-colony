# Look-pass bench, shots and frozen names

Every look lane (art, lighting, UI skin) runs these before merging. The rule is Owen's: max FPS, so a look change
passes only if the lane stays within 3% of base. All runs are on the cloud (public repo: `cloudtest --committed`, free).
Commit and push the lane first. `<SGL>` is the usual Godot setup string (apt libgl1 libgl1-mesa-dri unzip xvfb +
Godot 4.7.2 linux zip, as in tools/cloud_title_shot.sh).

## 1. FPS gate (A/B, ABBA x2)

    cloudtest --committed --display --fetch-depth 0 --timeout 90 --artifacts "look_bench_out/**" --setup "<SGL>" -- "bash tools/cloud_look_bench.sh <base-ref> ."

- `.` = this commit. Both sides run this checkout's tools/look_bench.gd. Order per scenario: base lane lane base, twice.
- Scenarios (seed 77): `town` (game/bench.gd as written: dusk, night, storm), `s3` (stage 3 industry block, noon,
  2x), `bigtown` (150 colonists at noon, 1x then 0.5x), `map` (world map, every zoom, panning).
- Env: `LB_SCEN` (scenario subset), `LB_SECONDS` (30), `LB_REPS` (2), `LB_RES` (1280x720),
  `LOOK_LANE_PATCH_B64` (a base64 diff applied to the lane side only, for smoke tests that are never pushed).
- Lane look-lk6, one living layer at a time: `amb` (seed 77's coast via a coastal outpost, 3 campfires by the water,
  sunrise, sim paused, a flock kept crossing; 1x then 0.5x) takes a layer set in LB_SCEN as `amb:<set>`, e.g.
  `LB_SCEN="amb:birds amb:smoke amb:mist amb:all"`. The lane runs with `--amb=<set>` (game/art/ambient.gd: birds,
  smoke, mist, all, none); base has no layers and ignores it. Each entry is its own scenario in the lines and the
  gate. `LOOKBENCH RUN .. amb setup-1x / setup-0.5x / setup-end` lines count what each layer drew (in view proof).

Lines:
- `LOOKBENCH RUN <scen> <base1|lane2..> <scen> fps_avg= low1_fps= worst_ms= frames=` is one run.
- `LOOKBENCH RUN .. art build_ms= atlas_bytes=` is the art build time and atlas size (CPU image incl. mipmaps).
- `LOOKBENCH DELTA <scen> <metric> base=<mean> lane=<mean> pct=<+-x>`: + means the lane is higher.
- `LOOKBENCH SPREAD <scen> <metric> base=min..max lane=min..max` is the run-to-run noise on each side.
- `LOOK BENCH GATE OK` or `LOOK BENCH GATE BAD <scen:metric ...>`.

**The 3% rule:** `fps_avg` pct must be >= -3.00 in every scenario; `low1_fps` too, unless the lane mean is still inside
the base runs (A/A low1 noise reached 11%): then a `LOOKBENCH NOISY` line, not BAD. The lane may be faster.
- `worst_ms`, `art_build_ms` and `art_atlas_bytes` are reported, not gated. Explain big jumps anyway.
- Missing numbers (a crash or hang) are BAD, and so are more engine or script errors in the lane than in base.
- Software GL on a shared runner: read only base-vs-lane pct, never absolute FPS. A/A noise: fps_avg 0.9%, low1 11%.
- Graphics settings (Owen 12-11): add one only if the look change lowers FPS and makes the game harder to run.

## 2. Shots (base vs lane, pixel diff)

    cloudtest --committed --display --fetch-depth 0 --timeout 40 --artifacts "artifacts/look_shots/**" --setup "<SGL>" -- "bash tools/cloud_look_shots.sh <base-ref> ."

- Views: `town_noon`, `town_night`, `industry`, `map`, `title`.
- Sizes: 1280x720, 1920x1080, 393x852, 320x568.
- Env: `LS_VIEWS`, `LS_SIZES` and `LOOK_LANE_PATCH_B64`.
- Shots land in `artifacts/look_shots/base/`, `.../lane/` and `.../diff/`, named `<view>_<WxH>.png`. The diff is the
  lane shot greyed out, with every changed pixel in magenta. Per-process logs are in `.../logs/`.

Lines:
- `LOOKSHOT <view> <WxH> changed=<pct>% px=<n>`: a pixel counts if any RGB channel differs at all.
- Then `LOOKSHOT DIFF END shots=20 changed_shots=<n> missing=<n>`.

Base against itself gives changed=0% everywhere. The pins: `--fixed-fps 30`, seed 77, the sim paused after setup,
chunks built on the main thread, a fixed frame count before each shot, a fresh user data dir per process.

Any change you did not make is a bug in your lane. Look at every diff PNG, not just the numbers.

## 3. Frozen names (army and navy code call these)

    bash tools/look_frozen_names.sh [<ref>]

- Local and static (no Godot). With a ref it reads through `git show`.
- Prints `FROZEN NAMES OK`, or `FROZEN NAMES MISSING <file>:<name> ...` and exits 1.
- A file that does not exist on that ref gives a `SKIP` line.
- Run it on your lane and on every open navy/army lane branch before you rename anything in
  game/art/army_art.gd or game/art/vessel_art.gd.
