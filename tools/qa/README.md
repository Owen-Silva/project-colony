# tools/qa

Full-game QA tools. Shared helpers: `qa_lib.gd` (real input through `Input.parse_input_event` at real UI node
centres, cursor warp with a `mouse_override` fallback, screenshots, log lines, `esc_clear()`, `click_menu_slot(i)`).

## checklist.gd

Controls / menus / screens checklist, driven by real input. It starts at the title (Singleplayer, Create New
World, name + seed typed, Chill, Create), then for each resolution checks:

- HUD shot, window size, the menu bar and every slot inside the viewport
- WASD moves the hero; Ctrl+move = sprint, Shift = sneak, double-tap W = sprint (the `gait` sent with the move)
- menu bar keys 1-9 and clicks on `Menu1`..`Menu9`: each unlocked slot opens and the same key/click closes it;
  locked slots stay closed and show `MenuHint` with the registry hint; one menu at a time
- E / R / M / Tab open and close their screens; P on the map toggles the power overlay (not pause)
- the hand: two Build picker clicks, wheel cycles the recent strip (both ways, no reorder), Q empties the hand,
  wheel with an empty hand does nothing, Ctrl+wheel zooms
- P pause, = and - speed (caps 3x / floors 1x), F1 hide HUD, F2 screenshot file appears, F3 debug, F5 zoom
  presets (5 distinct, wraps), N minimap
- console: T opens, `/help` typed + Enter answers and closes, `/` opens with "/", keys type instead of acting,
  Esc closes
- every screen (Build, Map, People, Tech, More, Console, pause): opens, screenshot, its panel's rect inside
  `get_viewport_rect()` (printed), Esc closes it
- More rows: Options, Save (toast), Controls (help card), Console, Overview
- Esc order: console over the map, then map, then the pause menu opens (sim paused), then it closes; 9 replaces
  the Build picker with More and Esc closes More
- pause menu: menu keys ignored, Resume, Options + Done, Esc closes

Keys of lanes not on the base (V command mode + Z/X/F/K, G economy, B waypoints, the map's power overlay) print
SKIP with the reason when their member is missing on main, never FAIL. Also SKIP: the storage screen, a building
panel and Esc on a selection (need a storage / own building / colonists; the play driver covers those) and
Save & Quit to Title.

Output: one line per item `CHECK PASS|FAIL|SKIP <res> <item>: expected <x> got <y>` (a FAIL adds the focus owner and
the open screens), `CHECKLIST <res>: N pass, M fail, K skip` per resolution, `CHECKLIST TOTAL: ...`, and in the
out folder `checklist.json` (items: res, key, item, expected, got, result, shot), `checklist.log` and the PNGs.
Every wait has a timeout, each section has a 150 s timeout (a hung section is a FAIL, then Esc-clear and carry
on), and `--cap` (default 720 s) hard-stops the run. Exit code 0 = no FAIL.

Run (windowed: it needs a real renderer for the screenshots; on the laptop only when Owen's game isn't running):

    <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/checklist.gd -- \
        --out=qa_out/checklist --res=1280x720,1366x768,1920x1080 --seed=7 [--cap=720]

Cloud (Linux + xvfb + llvmpipe; `RES` default all three, `SEED` default 7, `CAP` default 240 + 300 per size):

    cloudtest --display --timeout 25 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "qa_out/**" -- "RES=1280x720 bash tools/qa/cloud_checklist.sh"

Results land in `.cloudtest/<id>/artifacts/qa_out/checklist/`.
