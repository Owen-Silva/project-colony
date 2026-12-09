# tools/qa

Full-game QA tools. Shared helpers: `qa_lib.gd` (real input through `Input.parse_input_event` at real UI node
centres, cursor warp with a `mouse_override` fallback, screenshots, log lines, `esc_clear()`, `click_menu_slot(i)`;
lane qa1-tools block: `world_point(tile)`, `scroll_into_view(c)`, command mode `cmd_on() cmd_set(on) cmd_tool()
cmd_arm(kind) tool_key(kind)`, work areas `area_spot(kind, from, w, h, need) area_drag(a, b) area_ids()
open_area_menu(id) area_menu_open(id) area_menu_button(text)`, waypoints `wp_open() wp_find(name) wp_create(name)
wp_map_point(id)`). Command mode is not a modal (`main._modal()`), so `esc_clear()` leaves it on: use `cmd_set(false)`.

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
- command mode (`main.command`): V enters (zoom <= 0.5, slot 2 open, COMMAND card fits), Z X F K arm chop / mine /
  gather / clear (`command.tool` + the card button held down), K again / Esc put the tool away, a card button click
  arms; Z + left drag over trees = a 4x3 open chop area in `sim.orders.areas` (rect checked), the tool stays armed,
  right click with a tool puts it away (no menu); right click the area = its menu (title, fits), Priority High / Low
  (sim prio 2 / 0, menu stays open), Change type Clear all, Assign off with nobody selected, Pause (sim paused, menu
  closes) / Resume, Esc closes the menu first, Remove (area gone); K + drag = a clear area, removed by its menu;
  D pans the command camera (hero stays); V leaves (camera back on the hero, zoom restored); click Menu2 enters,
  Esc leaves
- B waypoints (`main.wp_dialog`): B opens "New waypoint" with the name box focused at the hero's tile, fits, Esc
  cancels (nothing added); B + typed name + Enter = a waypoint in `sim.explore.waypoints` at the hero's tile; its
  pin on the map (M, H; `map_view.waypoint_at`); map right click = "Edit waypoint" with Hide + Delete; a new name +
  Enter renames it (sim); Delete asks ("Delete?" + Yes), Yes removes it (sim)
- Trade slot 7: unlocked exactly when `sim.trade.any_met()`; before contact the key leaves it closed with the
  MenuHint "Meet another civilization to trade"; after contact it opens, fits, Esc closes. Economy slot 6 and G:
  state recorded as a SKIP (the Economy window lands separately)
- sandbox (once, after the last size, res label `sandbox_<WxH>`; `--sandbox=0` skips it): pause > Save & Quit to
  Title (title shown, the QA Checklist world in the list), Create New World by clicks: name, seed, World type
  Sandbox (sandbox rows shown), Start Developed town, Instant build toggled off and on, Create; then
  `colony.sandbox` + `instant_build`, >= 27 finished buildings (`Sandbox.TOWN_PLAN`), >= 36 colonists, chartered
  (`colony.econ`); every slot 1-9 is unlocked and opens + closes by its key, or (no screen yet) stays closed with
  "This screen is being built"; the Trade screen fits; the Build picker has no locked tile; a campfire picked by
  click + ghost + right click is finished at once (instant build); Q empties the hand

Keys of screens not on the build (G economy, the map's power overlay) print SKIP with the reason when their member
is missing, never FAIL. Also SKIP: the storage screen, a building panel and Esc on a selection (need a storage /
own building / colonists; the play driver covers those).

Output: one line per item `CHECK PASS|FAIL|SKIP <res> <item>: expected <x> got <y>` (a FAIL adds the focus owner and
the open screens), `CHECKLIST <res>: N pass, M fail, K skip` per resolution, `CHECKLIST TOTAL: ...`, and in the
out folder `checklist.json` (items: res, key, item, expected, got, result, shot), `checklist.log` and the PNGs.
Every wait has a timeout, each section has a 150 s timeout (a hung section is a FAIL, then Esc-clear and carry
on), and `--cap` (default 720 s) hard-stops the run. Exit code 0 = no FAIL.

Run (windowed: it needs a real renderer for the screenshots; on the laptop only when Owen's game isn't running):

    <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/checklist.gd -- \
        --out=qa_out/checklist --res=1280x720,1366x768,1920x1080 --seed=7 [--cap=720] [--sandbox=0]

Cloud (Linux + xvfb + llvmpipe; `RES` default all three, `SEED` default 7, `SANDBOX` default 1, `CAP` default
360 + 360 per size, max 1800):

    cloudtest --display --timeout 25 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "qa_out/**" -- "RES=1280x720 bash tools/qa/cloud_checklist.sh"

Results land in `.cloudtest/<id>/artifacts/qa_out/checklist/`.

## play_driver.gd

Windowed playthrough from the TITLE screen through real input (Singleplayer, Create New World, typed name and seed,
difficulty button, optional `Type_Sandbox`, Create), then the whole game played by keys and mouse. The brain is the
stage 3 pacing player (`tests/test_stage3_pacing.gd` S3Player on top of `tests/test_balance.gd` Player: PLAN order,
staffing, parking, research, PLAN3 mines / smelter / generator / pole / machine shop, rules). Its `s` is the live sim;
each command it enqueues is taken back off `sim._queue` and carried out as input: move = W/A/S/D held, gather = left
held on the tile, place = Build (1 or E, alternating) + click the picker tile + ghost on the tile + right click + Q,
workers = right click the building + `+`/`-` + Esc, deposit = right click the storage + "Deposit all" + Esc,
research = R or 5 + click the card (shift = queue) + R, cancel = panel button, deconstruct = hold left 2 s.
Automation rules go through the building panel's automation rows (`ui/automation_panel.gd`): set_target /
set_restock = right click the building + click `+`/`-` on its "Stop at" / "Keep" row until the sim holds the value,
set_priority = the Low / Normal / High button, auto_assign = the "Auto-assign" button in the panel of the nearest
building with rules; Esc closes (action counts `rule_<type>`, first panel shot `panel_rules_<kind>`). When the hero
can't walk to a building (no path / 60 game s), it places or opens the panel FROM THE MAP (M, C, wheel to a placing
zoom, right / left click). Only research_queue remove/clear (and unknown types) go to the sim unchanged as
`ASSIST <type>`; a failed input action is an ANOMALY (+ shot) and then also an ASSIST.

- Local: `<godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/play_driver.gd -- --seed=7 --diff=chill --minutes=60 --real=50 --stop=none --out=qa_out/play`
  (args: `--seed --diff peaceful|chill|hard --name --world survival|sandbox --minutes` game cap `--real` real cap
  `--stop <milestone>|none --speed 1-3` (set with `=`) `--zoom` (Ctrl+wheel) `--ff 0|1 --tour <game min>` (-2 = after
  first planks, -1 off, 0 = at once) `--stuck <game min>`). Never run it locally while Owen plays: it shares `user://`
  (creates a world in his list).
- Cloud (one job per seed; run several in parallel):
  `cloudtest --display --timeout 70 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "qa_out/**" -- "SEED=7 DIFF=chill MINUTES=150 REAL=60 SPEED=3 bash tools/qa/cloud_play.sh"`
  (env: SEED DIFF WORLD TOUR MINUTES REAL STOP SPEED RES FF EXTRA). Set `--timeout` to REAL + ~10 min (setup + import).
  Tour proofs: `SEED=7 STOP=save_reload_ok MINUTES=30 REAL=16 SPEED=3` (survival, tour after first planks) and
  `WORLD=sandbox TOUR=0 STOP=save_reload_ok MINUTES=10 REAL=10` (every step at once: roads, unlocked automation rows,
  the Trade slot).
- Output `qa_out/play_s<SEED>_<DIFF>[_sandbox]/`: `play.json` (milestones with game min + real s, anomalies with
  severity and shot, assists, action ok/fail counts, ff share, end state, `tour` = every step's result, `tour_counts`),
  `play.log`, `godot.log`, PNGs: `m_NN_<milestone>`, `a_NN_<kind>` (anomalies), `panel_<kind>`, `panel_rules_<kind>`,
  `tour_*` (one per tour step, plus `tour_cmd_area_menu`, `tour_waypoint_confirm`, `tour_hand_held`,
  `tour_automation_panel`), `title`, `create_form`, `end`.
- Judge by the `PLAY END` line: `reason=` (cap, `reached <stop>`, `STUCK`, `game over`), `milestones=[id@game_min]`,
  `anomalies=N`, `assists={}`, `ff_share`, `cursor_fallbacks` (must be 0 for real cursor input), `tour=<P>P/<F>F/<S>S`.
- Milestones: world_created, first_planks, settler_1, house, stage2 (first of house/farm/mill/ranch/mason/bakery/
  weaver/research_hut built), research (first points), bread, cloth, stage3 (first tech node done = the game's own
  stage 3 start), first_iron, power (a network with supply > 0), first_machine (machine shop built), first_parts,
  save_reload_ok; stage 2/3 markers read from sim state (whoever caused them, the tour included): first_road
  (`colony.roads`), first_rule (a building's target / restock / prio, or `colony.auto_assign`), `tech_<id>` (one per
  researched node), trade_contact (`sim.trade.met`), first_caravan (`sim.trade.caravans`), first_trade
  (`sim.trade.trades` > 0), charter (`colony.econ` set). A sandbox world starts with every `tech_*` and charter at 0.
- STUCK: no new milestone, production, stock high, finished building or colonist for `--stuck` game min (default 6)
  = a HIGH anomaly with a shot and the brain's end state; 3 windows in a row end the run.
- Fast-forward (`--ff 1`, `_ff()`): steps the sim directly, no keys held, only while the brain rests after a deposit
  and while the hero stands at a fire at night; never past the next think (10 game s) or a milestone. Every use is
  in `ff_uses` (from, to, why); `ff_share` = ff ticks / played ticks.
- Tour (once, after first planks by day, or at `--tour` game min). Each new step prints
  `TOUR PASS|FAIL|SKIP <step>: expected <x> got <y>` with a `tour_<step>` shot; a FAIL is also an ANOMALY
  (`tour_<step>`, with severity). Steps:
  - keys 1-9 (open, same key closes, locked = hint; a sandbox slot with no screen yet = its "This screen is being
    built" hint, not an anomaly), clicks on each slot (a click that opens nothing names the control under it);
    map (M, drag, wheel, C, Esc);
  - `waypoint_new` (B, "QA camp" typed, Enter: a waypoint at the hero tile) and `waypoint_delete` (M, the pin via
    `qa.wp_map_point`, right click = edit dialog, Delete asks "Yes", Yes deletes it and closes);
  - command mode: `cmd_enter` (V, zoom <= 0.5), `cmd_area` (Z + left drag over a 4x4 rect with >= 3 trees from
    `qa.area_spot`: one open chop area of that rect), `cmd_area_taken` (15 game s at Normal, then 15 at High if nobody
    came: members, free pickers heading there, colonists whose task is on it; PASS = someone took it, FAIL = a free
    colonist (no building job, no task or only wandering) existed while storage had room for logs and nobody came,
    SKIP = no such colonist; the line lists the job-less colonists' task kinds), `cmd_area_menu` (tool away, right
    click on the area; if the area was already cleared during the watch, a fresh 6x6 one is marked first),
    `cmd_area_high` (prio 2, menu stays open), `cmd_area_remove` (area gone, menu closed), `cmd_tool_k` (K = clear-all
    tool), `cmd_leave` (V: zoom back, hero at its old screen offset +- 1 tile);
  - `hand_q` (Build picker: hold the first unlocked building, Q: hand empty, nothing placed, recent strip keeps it);
  - `road` (the nearest 4 free road tiles in a row within 24 tiles; the hero walks there; picker road item, right
    drag over them: all paved) + `road_remove` (left click on the last one takes it up), then Q. Needs the Roads tech and >= 4 stone: before that `TOUR WAIT road`, and it runs
    once (by day) as soon as roads can be laid; never possible = `TOUR SKIP road` at the end;
  - `automation` (nearest finished building with an output, right click: each row (Priority, Stop at, Auto-assign);
    locked = controls hidden + a "Research ..." note; unlocked = a click changes the rule in the sim, a second
    restores it; an Auto-assign click that changes nothing is retried once and the anomaly names the control the
    cursor hovered);
  - `trade` (7: Trade screen open, panel inside the window, a civ card per contact (or the "not met" card when the
    slot is open without one, e.g. sandbox), 7 closes). Before any contact `TOUR WAIT trade`, then once as soon as
    `sim.trade.any_met()`; never = `TOUR SKIP trade` at the end;
  - orders (Shift+click a colonist, right click a gatherable tile, Esc), Esc -> Save & Quit to Title ->
    Singleplayer -> the world row -> Play Selected World, then checks the loaded tick and that time runs (QA-2's
    frozen-load bug).

## progress.gd, soak.gd, screens.gd (QA run 1, 12-06)

Each script's header is its manual (args, output, judge line). Results of run 1: `~/.claude/engineering/project-colony/qa/QA-run-1.md`.

- `progress.gd` (headless, Q3): new world -> stages 1-3 with the S3Player, a milestone line per event, the whole tech tree,
  one road, stuck diagnosis, determinism (same seed twice) and a save/load round trip mid stage 3. Judge by `PROGRESS ...`.
  `<godot> --headless --path . -s tools/qa/progress.gd -- --seeds=1,7,11 --diff=chill --cap=180 --out=qa_out/progress`
  (cloud: `cloud_progress.sh`). Writes only to `--out`, never to `user://`.
- `soak.gd` (Q5): `--mode=sim` headless as fast as it steps, or `--mode=game` (main scene, views alive; xvfb + opengl3 or
  `--headless`) with `--tpf` extra ticks a frame; `--sandbox=1` = Developed town; `--prof=1` = slowest-tick breakdown.
  Per-day csv/json rows + an error tally of every ERROR / SCRIPT ERROR / WARNING. Judge by `SOAK END ...`
  (cloud: `cloud_soak.sh`). Game mode creates a world "QA soak s<seed>" in `user://` (delete it after a local run).
- `screens.gd` (windowed only, Q2-lite): every screen at 1280x720, 1366x768, 1920x1080 for `--world=s1|s3|sandbox`
  (cloud: `cloud_screens.sh`). Creates a world "QA Stage1" / "QA Stage3" / "QA Sandbox" in `user://`.

## perf.gd

Windowed frame times on the real GPU for what `game/bench.gd` does not cover (run it on an idle laptop, one Godot at
a time; through the local test queue, the job name must contain `perf` so it runs alone):
`<godot> --path . --position 3200,0 -s tools/qa/perf.gd -- --world=s3|sandbox --out=<dir> [--secs=12] [--settle=2]
[--cap=1080] [--s3real=600] [--pop=16] [--cases=play,cmd,map]`. `s3` = a new "QA perf S3" world played by the
S3Player (as `screens.gd`) to a powered machine shop, then direct top-ups (colonists to `--pop`, roads by
`Commands.road`, the hero onto the base); `sandbox` = "QA perf Sandbox", Developed town. At 3x speed (= key): play
view at 2x / 1x / 0.5x / 0.25x (Ctrl+wheel), command mode (V + wheel to 0.25x) still and panning (D held), the map (M)
at its default zoom and wheeled out. Per window: `PERF case=... avg_fps mean_ms p50 p99 worst low1_fps ge33/50/100
open_worst cpu gpu draws autosave`; `perf_<world>.json`; a PNG per case taken after its window. Delete the "QA perf"
worlds afterwards.
