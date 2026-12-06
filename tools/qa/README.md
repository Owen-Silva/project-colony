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

## play_driver.gd

Windowed playthrough from the TITLE screen through real input (Singleplayer, Create New World, typed name and seed,
difficulty button, Create), then the whole game played by keys and mouse. The brain is the stage 3 pacing player
(`tests/test_stage3_pacing.gd` S3Player on top of `tests/test_balance.gd` Player: PLAN order, staffing, parking,
research, PLAN3 mines / smelter / generator / pole / machine shop). Its `s` is the live sim; each command it enqueues
is taken back off `sim._queue` and carried out as input: move = W/A/S/D held, gather = left held on the tile,
place = Build (1 or E, alternating) + click the picker tile + ghost on the tile + right click + Q, workers = right
click the building + `+`/`-` + Esc, deposit = right click the storage + "Deposit all" + Esc, research = R or 5 +
click the card (shift = queue) + R, cancel = panel button, deconstruct = hold left 2 s. When the hero can't walk to a
building (no path / 60 game s), it places or opens the panel FROM THE MAP (M, C, wheel to a placing zoom, right /
left click). Automation commands (targets, restock, priority, auto-assign) are not driven: they go to the sim
unchanged and are counted as `ASSIST <type>`; a failed input action is an ANOMALY (+ shot) and then also an ASSIST.

- Local: `<godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/play_driver.gd -- --seed=7 --diff=chill --minutes=60 --real=50 --stop=none --out=qa_out/play`
  (args: `--seed --diff peaceful|chill|hard --name --minutes` game cap `--real` real cap `--stop <milestone>|none
  --speed 1-3` (set with `=`) `--zoom` (Ctrl+wheel) `--ff 0|1 --tour <game min>` (-2 = after first planks, -1 off)
  `--stuck <game min>`). Never run it locally while Owen plays: it shares `user://` (creates a world in his list).
- Cloud (one job per seed; run several in parallel):
  `cloudtest --display --timeout 70 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "qa_out/**" -- "SEED=7 DIFF=chill MINUTES=150 REAL=60 SPEED=3 bash tools/qa/cloud_play.sh"`
  (env: SEED DIFF MINUTES REAL STOP SPEED RES FF EXTRA). Set `--timeout` to REAL + ~10 min (setup + import).
- Output `qa_out/play_s<SEED>_<DIFF>/`: `play.json` (milestones with game min + real s, anomalies with severity and
  shot, assists, action ok/fail counts, ff share, end state), `play.log`, `godot.log`, PNGs: `m_NN_<milestone>`,
  `a_NN_<kind>` (anomalies), `panel_<kind>`, `tour_*`, `title`, `create_form`, `end`.
- Judge by the `PLAY END` line: `reason=` (cap, `reached <stop>`, `STUCK`, `game over`), `milestones=[id@game_min]`,
  `anomalies=N`, `assists={}`, `ff_share`, `cursor_fallbacks` (must be 0 for real cursor input).
- Milestones: world_created, first_planks, settler_1, house, stage2 (first of house/farm/mill/ranch/mason/bakery/
  weaver/research_hut built), research (first points), bread, cloth, stage3 (first tech node done = the game's own
  stage 3 start), first_iron, power (a network with supply > 0), first_machine (machine shop built), first_parts,
  save_reload_ok.
- STUCK: no new milestone, production, stock high, finished building or colonist for `--stuck` game min (default 6)
  = a HIGH anomaly with a shot and the brain's end state; 3 windows in a row end the run.
- Fast-forward (`--ff 1`, `_ff()`): steps the sim directly, no keys held, only while the brain rests after a deposit
  and while the hero stands at a fire at night; never past the next think (10 game s) or a milestone. Every use is
  in `ff_uses` (from, to, why); `ff_share` = ff ticks / played ticks.
- Tour (once, after first planks, by day): keys 1-9 (open, same key closes, locked = hint), clicks on each slot,
  map (M, drag, wheel, C, Esc), B waypoint dialog and V command mode if the build has them (else `TOUR SKIP`),
  orders (Shift+click a colonist, right click a gatherable tile, Esc), Esc -> Save & Quit to Title -> Singleplayer ->
  the world row -> Play Selected World, then checks the loaded tick and that time runs (QA-2's frozen-load bug).
