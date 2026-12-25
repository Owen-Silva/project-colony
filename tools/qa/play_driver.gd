extends SceneTree
## Windowed full-game playthrough driver (QA night, lane qadriver). Plays the REAL game through REAL input events.
##
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/play_driver.gd -- \
##       --seed=7 --diff=chill --minutes=20 --stop=planks --out=qa_out/play_s7
##
## Args: --seed=N (7) --diff=peaceful|chill|hard (chill) --name=<world> --minutes=<game min cap> (60)
##       --real=<real min cap> (50) --stop=<milestone id or none> (none) --speed=1..3 (2, set with the = key)
##       --zoom=<1|2> (1, set with Ctrl+wheel) --ff=0|1 (1) --tour=<game min, -1 off> (after first planks)
##       --stuck=<game min> (6) --out=<dir> (user://qa_play)
##
## THE BRAIN is the stage 3 pacing lane's scripted player (tests/test_stage3_pacing.gd S3Player, which extends the
## balance lane's tests/test_balance.gd Player: PLAN build order, staffing, parking, research, stage 3 PLAN3). Its
## `s` is pointed at the live game's sim. Every command it enqueues is taken back off sim._queue before the sim sees
## it and carried out as input instead:
##   move        -> hold W/A/S/D                          gather  -> hold left click on the tile
##   place       -> Build (1 or E), click the picker tile, point the ghost at the tile, right click, Q
##   workers     -> right click the building, click + / - in its panel, Esc
##   pack_deposit-> right click the storage, click "Deposit all", Esc
##   research    -> R (or 5), click the card (shift+click = queue), R
##   cancel      -> right click the site, "Cancel construction (refund)"      deconstruct -> hold left 2 s on it
##   attack      -> hold left on the creature
##   set_target / set_restock -> right click the building, click + / - on its automation row until the rule matches
##   set_priority -> the Low / Normal / High button     auto_assign -> the "Auto-assign" button (nearest panel with rules)
## Anything else (research_queue remove/clear, ...) is passed to the sim unchanged and logged as "ASSIST <type>".
## When an input action fails (no effect), it is an ANOMALY with a screenshot, then the original command is passed
## through as ASSIST so the run can go on and find the next problem.
##
## FAST-FORWARD (--ff=1, the only non-input time skip): `_ff()` steps the sim directly, with no keys held, ONLY
## between actions: while the player rests after a deposit (mode "rest") and while the hero stands at a fire at night
## (mode "night", already at a warm spot). It stops at the next think boundary, the end of the rest / the night, or
## any milestone. Every use is logged "FF from..to (why)"; the summary has ff_ticks vs played ticks.
##
## OUTPUT (in --out): play.json (milestones with game + real time, anomalies, assists, ff share, end state),
## play.log (every line), PNG shots at each milestone and anomaly. Log lines: "MILESTONE", "ANOMALY", "ASSIST",
## "FF", "ACT", "TOUR", "STATE"; final "PLAY END ..." line.
## Milestones: world_created, first_planks, settler_1, house (first house built), stage2 (first stage 2 building built:
## house/farm/mill/ranch/mason/bakery/weaver/research_hut), research (first research points), bread, cloth, stage3
## (first tech node researched: the game's own "stage 3 started"), first_iron, power (a network with supply > 0),
## first_machine (a machine shop built), first_parts, save_reload_ok; stage 2/3 markers (read from sim state, whoever
## caused them): first_road (colony.roads), first_rule (a building's target / restock / prio or colony auto_assign),
## tech_<id> (one per researched node), trade_contact (sim.trade.met), first_caravan, first_trade (a swap done),
## charter (colony.econ set).
## --world=survival|sandbox (survival): sandbox clicks "Type_Sandbox" in the create form (developed town, all tech).
## TOUR (once, --tour): every step prints "TOUR PASS|FAIL|SKIP <step>: expected .. got .." + a tour_<step> shot (FAIL =
## anomaly). Road and Trade wait ("TOUR WAIT") until the game allows them, then run once; never = SKIP at the end.

const BldgCrewScript = preload("res://ui/bldg_crew.gd")
const QALib = preload("res://tools/qa/qa_lib.gd")
const TitleMore = preload("res://tools/qa/title_more.gd")   # v021-fixup: press "More options" first
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const S3P = preload("res://tests/test_stage3_pacing.gd")
const TB = preload("res://tests/test_balance.gd")
const Automation = preload("res://sim/automation.gd")
const AutoPanel = preload("res://ui/automation_panel.gd")
const TechDefs = preload("res://sim/tech.gd")
const ContractScript = preload("res://ui/contract.gd")
const R = Defs.Res
const Charter = preload("res://sim/charter.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const MenuRegistry = preload("res://ui/menu_registry.gd")
const GovScreen = preload("res://ui/gov_screen.gd")      # lane econ-tab-fix: TABS for the stage 4 citizens tour
const EconScreen = preload("res://ui/econ/econ_screen.gd")
const Prewarm = preload("res://game/prewarm.gd")     # fs-fix-ui 14: the load cover the landing shot waits out
const V2 = preload("res://tools/qa/play_v02x.gd")      # lane play-1216: v0.2.x systems + the charter's money checks
const V3 = preload("res://tools/qa/play_v1222.gd")    # lane play-1222: building levels, an angry civilization
var v2
var v3
const FrameWatch = preload("res://tools/qa/frame_watch.gd")   # lane play-1224
var fw
var s4_force := false                    # lane play-1216: charter_assist fired (stage 4 skips the PLAN3 gate)
const TPM := 1800                       # ticks per game minute
const STAGE2_KINDS := ["house", "farm", "mill", "ranch", "mason", "bakery", "weaver", "research_hut"]

var qa
var main
var p                                    # S3Player (brain)
var cfg := {"seed": 7, "diff": "chill", "name": "", "minutes": 60.0, "real": 50.0, "stop": "none", "speed": 2,
	"zoom": 1.0, "ff": 1, "tour": -2.0, "stuck": 6.0, "out": "user://qa_play", "world": "survival",
	"continue": "", "prev": "", "save": 1,
	"citizens": "default", "sbstart": "town", "laws": "", "status": 5.0, "stage4": 1,
	"v2tour": -1.0, "charter_assist": -1.0, "build_assist": -1.0, "tech_assist": -1.0,
	"snap": 0.0, "levels": -1.0, "anger": -1.0}
# Lane play-1222: --levels / --anger=<game min>: the late steps of tools/qa/play_v1222.gd (building levels 3 to 5; a
# civilization at war until peace is signed). -1 = off.
# Lane play-1221: --snap=N takes a plain shot of whatever is on screen every N game minutes (snap_<game min>.png), to
# read the game as a new player sees it between milestones. 0 = off.
# Lane play-1216: --v2tour=<game min> runs tools/qa/play_v02x.gd's late tour (army, outpost, dock, letters) at that
# minute when no charter came first (after a charter it runs on econ day 1 anyway); --charter_assist=<game min>: if no
# Town Hall stands by then, ASSIST unlocks Civics and tops the store (and the public share) up to the hall's cost, so
# the Town Hall is placed and the charter signed by real input in an organically grown town. -1 = off.
# Lane qa-play-1210: --citizens=default|on|off (survival create form's Citizens toggle; default = leave the pref,
# which is ON for new worlds), --sbstart=town|empty (sandbox start), --laws=<preset id> (landing laws card tile;
# "" = the lit default), --status=N (a STATUS line every N game min, play.json "status"), --stage4=1 (build the
# Town Hall once civics is in, open its panel and sign the charter by clicks; a citizens world signs too since
# charter-handover, then tours every Government tab and every Economy-window tab, lane econ-tab-fix).
# Chunking (lane qanight-play): a run is played in chunks of <= ~20 real min. At the end of a chunk the world is saved
# by real input (Esc, Save & Quit to Title); the next chunk (--continue=<world name> --prev=<previous chunk's
# play.json>) loads it from the title (Singleplayer, the world's row, Play Selected World), re-derives the brain's
# memory from the loaded sim (_restore_brain) and carries the earlier chunks' milestones, anomalies, assists, actions,
# tour results and fast-forward totals, so the last chunk's play.json and PLAY END line span the whole run.
var chunk := 1
var real_base := 0.0                     # real seconds of the earlier chunks
var fb_base := 0                         # cursor fallbacks of the earlier chunks
var focus_resends := 0                   # held keys / left button re-sent after the game dropped them (focus loss)
var saved_tick := -1
var prev: Dictionary = {}
var focus_outs := 0                      # window focus-out notifications seen
var _left_dropped := false               # a focus-out since the last guard pass (the game let go of left)
var milestones: Array = []               # {id, game_min, real_s, shot}
var got := {}
var anomalies: Array = []                # {kind, msg, game_min, real_s, shot, severity}
var assists := {}                        # type -> count
var acts := {}                           # action type -> [ok, fail]
var ff_ticks := 0
var ff_uses: Array = []
var last_think := -100000
var held_dir := Vector2i.ZERO
var gather_key := -1
var attack_id := 0
var world_id := ""
var progress_sig := -1
var progress_tick := 0
var stuck_count := 0
var tour_done := false
var tour_res: Array = []                 # {step, result PASS|FAIL|SKIP, expected, got, shot, game_min}
var road_state := ""                     # tour road step: "" not tried, "wait" (not possible yet), "done"
var trade_state := ""                    # tour trade step: same
var road_retry := 0                      # tick of the next try when no free road tiles were near the hero
var end_reason := ""
var start_tick := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			var k: String = kv[0]
			if cfg.has(k):
				cfg[k] = type_convert(kv[1], typeof(cfg[k])) if typeof(cfg[k]) != TYPE_STRING else kv[1]
	# Lane qanight-play: a queued job can be cut short or skipped after it was queued: k=v lines in the worktree's
	# .qa_override (read at start) override the args; "skip=1" quits at once (no world is made).
	var ov: String = ProjectSettings.globalize_path("res://").path_join(".qa_override")
	if FileAccess.file_exists(ov):
		for line: String in FileAccess.get_file_as_string(ov).split(String.chr(10), false):
			var kv: PackedStringArray = line.strip_edges().split("=", true, 1)
			if kv.size() != 2:
				continue
			if kv[0] == "skip" and kv[1] == "1":
				print("PLAY SKIP (.qa_override skip=1)")
				quit(0)
				return
			if cfg.has(kv[0]):
				cfg[kv[0]] = type_convert(kv[1], typeof(cfg[kv[0]])) if typeof(cfg[kv[0]]) != TYPE_STRING else kv[1]
				print("PLAY OVERRIDE %s=%s" % [kv[0], kv[1]])
	if String(cfg.name) == "":
		cfg.name = "QA s%d %s" % [cfg.seed, cfg.diff]
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QALib.new(self, String(cfg.out))
	qa.clip_scan = true
	qa.main = main
	v2 = V2.new(self)
	v3 = V3.new(self)
	fw = FrameWatch.new(qa)
	process_frame.connect(fw.frame)
	_run.call_deferred()

# --- Flow ----------------------------------------------------------------------------------

func _run() -> void:
	qa.say("STATE", "config %s window %s display %s" % [cfg, root.get_visible_rect().size, DisplayServer.get_name()])
	await qa.wait(2.0)
	qa.say("STATE", "window focused %s" % DisplayServer.window_is_focused())
	root.focus_exited.connect(func():
		focus_outs += 1
		_left_dropped = true
		if focus_outs <= 5 or focus_outs % 50 == 0:
			qa.say("FOCUS", "window lost focus [%d]" % focus_outs))
	if String(cfg.continue) != "":
		if not _load_prev():
			await _end("continue: no previous chunk (--prev)")
			return
		if not await _title_continue():
			await _end("continue flow failed")
			return
	elif not await _title_new_world():
		await _end("title flow failed")
		return
	else:
		start_tick = main.sim.tick
	_mile("world_created")
	await _setup_view()
	p = S3P.S3Player.new(int(cfg.seed), _diff_index())
	_bind()
	if String(cfg.continue) != "":
		_restore_brain()
	await _play()

func _end(why: String) -> void:
	end_reason = why
	fw.finish()
	await qa.release_all_keys()
	await qa.shot("end")
	var to_continue := why.begins_with("real-time cap")
	if int(cfg.save) == 1 and main.playing and main.get("sim") != null and not main.sim.game_over:
		await _save_quit()
	if to_continue:
		pass                  # the next chunk reports road / trade SKIPs if they never ran
	elif road_state == "wait":
		await _tres("road", "SKIP", "a road laid with the Build picker's road item", "never possible this run: %s" % (
			_road_block() if _road_block() != "" else "no 4 free road tiles in reach (see the TOUR WAIT road lines)"), "LOW", false)
	if trade_state == "wait" and not to_continue:
		await _tres("trade", "SKIP", "the Trade screen (7) after a contact", "no civilization met this run (sim.trade.met empty)", "LOW", false)
	var tc := {"PASS": 0, "FAIL": 0, "SKIP": 0}
	for r in tour_res:
		tc[String(r.result)] = int(tc.get(String(r.result), 0)) + 1
	var c = main.sim.colony if main.get("sim") != null else null
	var es := ""
	if p != null and c != null:
		es = p.end_state()
	var played: int = (int(saved_tick if saved_tick >= 0 else main.sim.tick) - start_tick) if c != null else 0
	var fb: int = fb_base + qa.cursor_fallbacks
	var summary := {"config": cfg, "end_reason": why, "game_min": qa.game_min(), "real_s": qa.real_s(),
		"milestones": milestones, "anomalies": anomalies, "assists": assists, "actions": acts,
		"ff_ticks": ff_ticks, "played_ticks": played, "ff_share": (float(ff_ticks) / played) if played > 0 else 0.0,
		"ff_uses": ff_uses.slice(0, 400), "cursor_fallbacks": fb, "end_state": es,
		"pop": c.population() if c != null else 0, "shots": qa.shots, "tour": tour_res, "tour_counts": tc,
		"chunk": chunk, "real_s_total": real_base + qa.real_s(), "saved_tick": saved_tick, "focus_resends": focus_resends, "focus_outs": focus_outs, "extras": extras,
		"status": status_rows, "deaths": deaths, "stage4": s4, "v2": v2.summary() if v2 != null else {},
		"world_id": world_id, "world_name": String(cfg.name),
		"carry": {"got": got, "tech_seen": _tech_seen, "tour_done": tour_done, "road_state": road_state,
			"trade_state": trade_state, "start_tick": start_tick, "stuck_count": stuck_count,
			"progress_tick": progress_tick, "stock_hi": _stock_hi, "focus_resends": focus_resends}}
	qa.save_json("play.json", summary)
	var ms: Array = []
	for m in milestones:
		ms.append("%s@%.1f" % [m.id, m.game_min])
	qa.say("PLAY END", "reason=%s chunk=%d game_min=%.1f real_s=%.0f real_total=%.0f saved_tick=%d milestones=[%s] anomalies=%d assists=%s ff_share=%.2f cursor_fallbacks=%d focus_resends=%d tour=%dP/%dF/%dS" % [
		why, chunk, qa.game_min(), qa.real_s(), real_base + qa.real_s(), saved_tick, " ".join(ms), anomalies.size(), assists,
		summary.ff_share, fb, focus_resends, int(tc.PASS), int(tc.FAIL), int(tc.SKIP)])
	qa.say("STATE", "end_state %s" % es)
	if v2 != null:
		var v3s: Dictionary = v3.summary()
		qa.say("V3 SUMMARY", "checks=%d fail=%d" % [int(v3s.checks), int(v3s.fail)])
		var v2s: Dictionary = v2.summary()
		qa.say("V2 SUMMARY", "checks=%d fail=%d econ_days=%d tour=%s" % [int(v2s.checks), int(v2s.fail), (v2s.days as Array).size(), v2.tour_state])
	qa.save_text("play.log", "\n".join(qa.log_lines))
	quit(0)

func _diff_index() -> int:
	var i := Defs.DIFFICULTY_NAMES.find(String(cfg.diff).capitalize())
	return i if i >= 0 else Defs.Difficulty.CHILL

## Title -> Singleplayer -> Create New World -> name / seed / difficulty -> Create, all by clicks and typing.
func _title_new_world() -> bool:
	var t = main.title
	if not await qa.until(func(): return t.visible, 10.0):
		_anomaly("title", "title screen not visible after start", "HIGH")
		return false
	await qa.shot("title")
	await qa.until(func(): return _singleplayer_button() != null, 8.0)
	var sp := _singleplayer_button()
	if sp == null:
		_anomaly("title", "no Singleplayer button on the home screen (design %s)" % t.design_id(), "HIGH")
		return false
	await qa.click(sp)
	if not await qa.until(func(): return t.current_page() == "worlds", 3.0):
		_anomaly("title", "Singleplayer click did not open the world list (page %s)" % t.current_page(), "HIGH")
		return false
	await qa.click(qa.node("CreateNewWorld", t))
	if not await qa.until(func(): return t.current_page() == "create", 3.0):
		_anomaly("title", "Create New World did not open the form", "HIGH")
		return false
	await qa.fill(qa.node("WorldName", t), String(cfg.name))
	if not await TitleMore.open(qa, t):        # v021-fixup: Seed, Difficulty, Citizens, World type sit behind it
		_anomaly("title", "More options did not unfold the create form", "HIGH")
	await qa.fill(await TitleMore.find(qa, "Seed", t), str(cfg.seed))
	await qa.click(await TitleMore.find(qa, "Diff_" + Defs.DIFFICULTY_NAMES[_diff_index()], t))
	if String(cfg.world) != "sandbox" and String(cfg.citizens) != "default":
		var want_cit: bool = String(cfg.citizens) == "on"
		var cb := (await TitleMore.find(qa, "Citizens", t)) as Button
		if cb == null:
			_anomaly("title", "--citizens=%s: no Citizens toggle on the create form" % cfg.citizens, "HIGH")
		else:
			if bool(t.citizens_on()) != want_cit:
				await qa.click(cb)
			await qa.wait(0.3)
			if bool(t.citizens_on()) != want_cit:
				_anomaly("title", "Citizens toggle click: citizens_on %s, wanted %s" % [t.citizens_on(), want_cit], "HIGH")
	qa.say("STATE", "create form citizens_on %s (asked %s)" % [t.citizens_on() if t.has_method("citizens_on") else "?", cfg.citizens])
	if String(cfg.world) == "sandbox":
		var tb := await TitleMore.find(qa, "Type_Sandbox", t)
		if tb == null:
			_anomaly("title", "--world=sandbox: no Type_Sandbox button on the create form", "HIGH")
			return false
		await qa.click(tb)
		if not await qa.until(func(): return qa.node("SandboxOptions", t) != null and str(t.get("world_type")) == "sandbox", 2.0):
			_anomaly("title", "Type_Sandbox click: world_type '%s', sandbox options shown %s" % [t.get("world_type"), qa.node("SandboxOptions", t) != null], "HIGH")
			return false
		if String(cfg.sbstart) == "empty":
			var eb := await TitleMore.find(qa, "Start_Emptyland", t)
			if eb == null:
				_anomaly("title", "--sbstart=empty: no Start_Emptyland button", "HIGH")
			else:
				await qa.click(eb)
				await qa.wait(0.3)
				qa.say("STATE", "sandbox start %s" % t.get("sandbox_start"))
	await qa.shot("create_form")
	var name_ok: bool = (qa.node("WorldName", t) as LineEdit).text == String(cfg.name)
	var seed_ok: bool = (qa.node("Seed", t, false) as LineEdit).text == str(cfg.seed)
	if not name_ok or not seed_ok:
		_anomaly("title", "typing into the form failed: name '%s' seed '%s'" % [
			(qa.node("WorldName", t) as LineEdit).text, (qa.node("Seed", t, false) as LineEdit).text], "HIGH")
	await qa.click(qa.node("Create", t))
	if not await qa.until(func(): return main.playing and not t.visible and main.get("sim") != null, 20.0):
		_anomaly("title", "Create did not start a game", "HIGH")
		return false
	await qa.wait(1.0)
	var ws: Array = main.world_store.list_worlds()
	world_id = String(ws[0].id) if not ws.is_empty() else ""
	qa.say("STATE", "world %s seed %d difficulty %d planet %s" % [world_id, int(main.sim.get("seed")) if main.sim.get("seed") != null else int(cfg.seed),
		main.sim.difficulty if main.sim.get("difficulty") != null else -1, main.planet_name])
	if String(cfg.world) == "sandbox" and not bool(main.sim.colony.get("sandbox")):
		_anomaly("title", "created a Sandbox world but colony.sandbox is false", "HIGH")
	await _landing_card()
	return true

## Lane qa-play-1210: a new citizens world opens the landing laws card (sim frozen). Shot it, check the sim holds,
## click a tile (cfg.laws or the lit default), check it closes, shot what follows (the controls card).
func _landing_card() -> void:
	var ll = main.get("landing_laws")
	var cw: bool = Charter.citizens_world(main.sim.colony)
	qa.say("STATE", "citizens world %s" % cw)
	if ll == null:
		return
	if not await qa.until(func(): return ll.is_open(), 3.0):
		if cw:
			_anomaly("landing", "citizens world but the landing laws card did not open within 3 s", "MED")
		return
	# fs-fix-ui 14: the prewarm cover (game/prewarm.gd: a still of the Create form, "Loading world...", layer 100, eats
	# clicks) sits over the card for its first frames: the shot showed the form and the tile click never landed.
	if not await qa.until(func(): return not _cover_up(), 20.0):
		_anomaly("landing", "the Loading world cover stayed up 20 s over the landing laws card", "MED")
	var t0: int = main.sim.tick
	await qa.shot("landing_laws")
	await qa.wait(1.0)
	if main.sim.tick != t0:
		_anomaly("landing", "the sim ran %d ticks while the landing laws card was open" % (main.sim.tick - t0), "MED")
	var want: String = String(cfg.laws) if String(cfg.laws) != "" else String(ll.selected)
	var tile = ll.tiles.get(want)
	if tile == null:
		_anomaly("landing", "no landing laws tile '%s' (have %s); Esc" % [want, ll.tiles.keys()], "MED")
		await qa.tap(KEY_ESCAPE)
	else:
		await qa.click(tile)
	if not await qa.until(func(): return not ll.is_open(), 2.0):
		await _shot_anomaly("landing", "clicking the %s tile did not close the landing laws card" % want, "HIGH")
		await qa.tap(KEY_ESCAPE)
	qa.say("STATE", "landing laws picked %s result '%s' commands sent %d" % [want, ll.get("result"), (ll.get("sent") as Array).size() if ll.get("sent") != null else -1])
	await qa.wait(1.0)
	await qa.shot("after_landing")

## The shipped prewarm cover is up (a child of main running game/prewarm.gd with its cover layer alive).
func _cover_up() -> bool:
	for ch in main.get_children():
		if ch.get_script() == Prewarm and ch.cover != null and is_instance_valid(ch.cover):
			return true
	return false

## The home design's Singleplayer button (by text, any case; else by node name), or null.
func _singleplayer_button() -> Control:
	var b = qa.button("Singleplayer")
	if b == null:
		b = qa.button("singleplayer", null, true)
	if b == null:
		b = qa.node("Singleplayer")
	return b as Control

# --- Chunks: save at the end of a chunk, continue from the title (lane qanight-play) ----------------------------

## Reads the previous chunk's play.json (--prev) into the carried state. False if it is missing.
func _load_prev() -> bool:
	var path := String(cfg.prev)
	if path == "" or not FileAccess.file_exists(path):
		_anomaly("continue", "--prev play.json not found: '%s'" % path, "HIGH")
		return false
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not d is Dictionary or not d.has("carry"):
		_anomaly("continue", "--prev %s has no carry block" % path, "HIGH")
		return false
	prev = d
	var cy: Dictionary = d.carry
	chunk = int(d.get("chunk", 1)) + 1
	real_base = float(d.get("real_s_total", d.get("real_s", 0.0)))
	fb_base = int(d.get("cursor_fallbacks", 0))
	saved_tick = -1
	milestones = d.get("milestones", [])
	anomalies = d.get("anomalies", [])
	assists = d.get("assists", {})
	for k in assists:
		assists[k] = int(assists[k])
	acts = d.get("actions", {})
	for k in acts:
		acts[k] = [int(acts[k][0]), int(acts[k][1])]
	ff_ticks = int(d.get("ff_ticks", 0))
	ff_uses = d.get("ff_uses", [])
	tour_res = []
	for r in d.get("tour", []):          # road / trade SKIPs written at the end of a chunk: the steps may still run now
		if not (String(r.result) == "SKIP" and ["road", "trade"].has(String(r.step))):
			tour_res.append(r)
	got = cy.get("got", {})
	_tech_seen = int(cy.get("tech_seen", 0))
	tour_done = bool(cy.get("tour_done", false))
	road_state = String(cy.get("road_state", ""))
	trade_state = String(cy.get("trade_state", ""))
	start_tick = int(cy.get("start_tick", 0))
	stuck_count = int(cy.get("stuck_count", 0))
	progress_tick = int(cy.get("progress_tick", 0))
	_stock_hi = int(cy.get("stock_hi", 0))
	focus_resends = int(cy.get("focus_resends", 0))
	extras = d.get("extras", {})
	var pc: Dictionary = d.get("config", {})
	if pc.has("seed") and int(pc.seed) != int(cfg.seed):
		qa.say("STATE", "continue: seed %s from the previous chunk (arg %s)" % [pc.seed, cfg.seed])
		cfg.seed = int(pc.seed)
	if pc.has("diff"):
		cfg.diff = String(pc.diff)
	if pc.has("world"):
		cfg.world = String(pc.world)
	cfg.name = String(cfg.continue)
	qa.say("STATE", "continue: chunk %d from %s (saved at tick %s, %d milestones, real %.0f s so far)" % [
		chunk, path, d.get("saved_tick", -1), milestones.size(), real_base])
	return true

## Title -> Singleplayer -> the world's row -> Play Selected World, by clicks. Checks the loaded tick against the
## previous chunk's save tick (the chunk's own save/reload proof).
func _title_continue() -> bool:
	var t = main.title
	if not await qa.until(func(): return t.visible, 10.0):
		_anomaly("title", "title screen not visible after start", "HIGH")
		return false
	await qa.until(func(): return _singleplayer_button() != null, 8.0)
	var sp := _singleplayer_button()
	if sp == null:
		_anomaly("title", "no Singleplayer button on the home screen", "HIGH")
		return false
	await qa.click(sp)
	if not await qa.until(func(): return t.current_page() == "worlds", 3.0):
		_anomaly("title", "Singleplayer click did not open the world list (page %s)" % t.current_page(), "HIGH")
		return false
	for w in main.world_store.list_worlds():
		if String(w.get("name", "")) == String(cfg.continue):
			world_id = String(w.id)
	if world_id == "":
		_anomaly("continue", "no world named '%s' in the list" % cfg.continue, "HIGH")
		return false
	var row := qa.node("World_" + world_id, t) as Control
	if row == null:
		_anomaly("continue", "world row World_%s not shown in the list" % world_id, "HIGH")
		return false
	await qa.scroll_into_view(row)
	await qa.click(row)
	await qa.shot("c%d_worlds" % chunk)
	await qa.click(qa.node("PlaySelectedWorld", t))
	if not await qa.until(func(): return main.playing and not t.visible and main.get("sim") != null, 30.0):
		_anomaly("continue", "Play Selected World did not load '%s'" % cfg.continue, "HIGH")
		return false
	await qa.wait(1.0)
	var want := int(prev.get("saved_tick", -1))
	var tick1: int = main.sim.tick
	qa.say("STATE", "continue: loaded '%s' (%s) at tick %d (%.2f game min); previous chunk saved at %d; paused=%s" % [
		cfg.continue, world_id, tick1, tick1 / 1800.0, want, main.sim.paused])
	if want >= 0 and (tick1 < want - 5 or tick1 > want + 120):
		_anomaly("continue", "loaded tick %d differs from the previous chunk's save tick %d" % [tick1, want], "HIGH")
	return true

## Saves by real input: clear any open screen, Esc (pause menu), "Save & Quit to Title". Checks the world file was
## written and the title is back. Sets saved_tick.
func _save_quit() -> void:
	var t = main.title
	await qa.esc_clear()
	var f: String = main.world_store.world_dir(world_id).path_join("world.json") if world_id != "" else ""
	var mt0: int = FileAccess.get_modified_time(f) if f != "" and FileAccess.file_exists(f) else 0
	var t_req := int(Time.get_unix_time_from_system())
	await qa.tap(KEY_ESCAPE)
	if not await qa.until(func(): return main.hud.menu_open(), 2.0):
		_anomaly("chunk_save", "Esc did not open the pause menu at the end of the chunk", "HIGH")
		return
	var tick0: int = main.sim.tick
	var sq: Button = qa.button("Save & Quit to Title")
	if sq == null:
		_anomaly("chunk_save", "no Save & Quit to Title button", "HIGH")
		return
	await qa.click(sq)
	if not await qa.until(func(): return t.visible and not main.playing, 10.0):
		_anomaly("chunk_save", "Save & Quit did not reach the title", "HIGH")
		return
	await qa.wait(0.5)
	var mt1: int = FileAccess.get_modified_time(f) if f != "" and FileAccess.file_exists(f) else 0
	saved_tick = main.sim.tick
	var ok := mt1 > 0 and (mt1 >= t_req - 1 or mt1 > mt0)
	qa.say("STATE", "chunk save: Save & Quit at tick %d (%.2f game min), sim tick after %d, world.json mtime %d -> %d (%s)" % [
		tick0, tick0 / 1800.0, saved_tick, mt0, mt1, "written" if ok else "NOT written"])
	if not ok:
		_anomaly("chunk_save", "world.json not rewritten by Save & Quit (%s)" % f, "CRITICAL")
	await qa.shot("chunk_saved")

## Rebuilds the S3Player's memory from the loaded sim, so a continued chunk neither redoes nor skips work: PLAN and
## PLAN3 items -> building ids (by kind in id order; mines by ore), staffed / parked from workers, rules sent from
## the buildings' rule fields, hand-parked mines, research queued, dry gatherers already looked at.
func _restore_brain() -> void:
	var c = main.sim.colony
	var bs: Array = c.buildings.duplicate()
	bs.sort_custom(func(a, b): return int(a.id) < int(b.id))
	var used := {}
	for i in TB.PLAN.size():
		for b in bs:
			if b.kind == String(TB.PLAN[i][0]) and not used.has(b.id):
				used[b.id] = true
				p.ids[i] = b.id
				break
	for e in S3P.PLAN3:
		var name: String = e[0]
		for b in bs:
			if used.has(b.id) or b.kind != String(e[1]):
				continue
			if name == "mine_iron" and int(b.get("ore", -1)) != R.IRON_ORE:
				continue
			if name == "mine_coal" and int(b.get("ore", -1)) != R.COAL:
				continue
			used[b.id] = true
			p.ids3[name] = b.id
			break
	var cloth: bool = int(c.produced[R.CLOTH]) > 0
	for i in p.ids:
		var b = c.building(p.ids[i])
		if b == null or not b.done:
			continue
		if int(b.workers) > 0:
			p.staffed[i] = true
		elif not cloth and int(TB.PLAN[i][2]) > 0 and (TB.PARK.has(b.kind) or b.kind == "research_hut"):
			p.parked[i] = true
	for b in c.buildings:
		if int(b.get("dry", 0)) == 1:
			p.gave_up[b.id] = true
	for name in S3P.TARGETS:
		var b = c.building(p.ids3.get(name, 0))
		if b != null and int(b.get("target", 0)) > 0:
			p.rules["t_" + name] = true
	for name in ["mine_iron", "mine_coal", "smelter", "shop", "gen"]:
		var b = c.building(p.ids3.get(name, 0))
		if b != null and int(b.get("prio", 1)) == 2:
			p.rules["p_" + name] = true
	var g = c.building(p.ids3.get("gen", 0))
	if g != null and int(g.get("restock", 0)) > 0:
		p.rules["r_gen"] = true
	for name in ["mine_iron", "mine_coal", "smelter"]:
		var b = c.building(p.ids3.get(name, 0))
		if b != null and b.done and int(b.workers) == 0 and not p.rules.has("t_" + name):
			p.hand_parked[name] = true
	p.queued = p.ids3.has("hut")
	var hut = c.building(p.ids3.get("hut", 0))
	if hut != null and hut.done and int(hut.workers) == 0 and c.tech.current == "" and c.tech.queue.is_empty():
		p.staffed3["hut_done"] = true
	p._note()
	qa.say("STATE", "brain restored: ids %s ids3 %s staffed %s parked %s rules %s hand_parked %s queued %s staffed3 %s first %s" % [
		p.ids, p.ids3, p.staffed.keys(), p.parked, p.rules.keys(), p.hand_parked.keys(), p.queued, p.staffed3.keys(), p.first.keys()])

## Lane qanight-play: two things a human does that the S3Player doesn't, both by real input (log "EXTRA", counts in
## play.json "extras"): 1) the next stage 3 building is short of a good whose maker the player parked: staff the
## maker (seed 7 Chill sat at 8 of 10 cut stone for the machine shop with the mason parked, run 1 and run 2);
## 2) once its own research list is done, queue the rest of the tech tree (shift+click each card) and staff the hut.
const MAKER := {R.STONE: "quarry", R.CUT_STONE: "mason", R.PLANKS: "sawmill", R.LOGS: "woodcutter"}
const EXTRA_TECH := ["roads", "carts", "boatbuilding", "fire_safety", "better_tools", "big_storage", "long_wires", "wind_power",
	"blast_furnace", "deep_mining", "maintenance"]
var extras := {}

func _extra(k: String, msg: String) -> void:
	extras[k] = int(extras.get(k, 0)) + 1
	if int(extras[k]) <= 5:
		qa.say("EXTRA", msg)

## Goods the next unbuilt PLAN3 building is short of (res -> amount), {} if none is due or it is still locked.
func _plan3_short() -> Dictionary:
	var c = main.sim.colony
	for e in S3P.PLAN3:
		if p.ids3.has(e[0]):
			continue
		if not c.tech.kind_unlocked(String(e[1])):
			return {}
		var cost: Array = Defs.bdef(String(e[1])).cost
		var out := {}
		for r in Defs.RES_COUNT:
			if int(c.stock[r]) < int(cost[r]):
				out[r] = int(cost[r]) - int(c.stock[r])
		return out
	return {}

func _brain_extras() -> void:
	var c = main.sim.colony
	await _stage4()
	var short := _plan3_short()
	for r in short:
		if not MAKER.has(r) or c.idle_count() < 1:
			continue
		for i in p.ids:
			var b = c.building(p.ids[i])
			if b == null or not b.done or b.kind != String(MAKER[r]) or int(b.workers) > 0:
				continue
			_extra("staff_" + b.kind, "staff the parked %s: the next stage 3 building is %d %s short" % [b.kind, short[r], Defs.RES_NAMES[r]])
			p.parked.erase(i)
			p.staffed[i] = true
			await _act("workers", await _workers(int(b.id), 1), Commands.set_workers(main.sim.tick, int(b.id), 1))
			break
	var hut = c.building(p.ids3.get("hut", 0))
	if hut == null or not hut.done or c.tech.current != "" or not c.tech.queue.is_empty() or not p.staffed3.has("hut_done"):
		return
	var left: Array = []
	for id in EXTRA_TECH:
		if not c.tech.unlocked(id):
			left.append(id)
	for n in c.tech.nodes():   # NODES + JOBS_NODES (jobs on) + TRANSPORT_NODES (logistics: outposts, boatbuilding: docks)
		if not c.tech.unlocked(String(n.id)) and not left.has(String(n.id)):
			left.append(String(n.id))
	if left.is_empty():
		return
	_extra("research_rest", "the player's research list is done: queue the rest of the tree %s and staff the hut" % [left])
	for id in left:
		await _act("research_queue", await _research(id, true), Commands.research_queue(main.sim.tick, id, "add"))
	p.staffed3.erase("hut_done")

## The game drops held keys and the left button when its window loses focus (main.gd FOCUS_OUT). A real player
## presses again; the driver re-sends what it holds whenever the game's own held state disagrees.
func _focus_guard() -> void:
	if held_dir != Vector2i.ZERO:
		var want := {KEY_A: held_dir.x < 0, KEY_D: held_dir.x > 0, KEY_W: held_dir.y < 0, KEY_S: held_dir.y > 0}
		for k in want:
			if bool(want[k]) and not bool(main._held.get(k, false)):
				qa.key(k, true)
				focus_resends += 1
				if focus_resends <= 5 or focus_resends % 100 == 0:
					qa.say("FOCUS", "key %s re-sent (game dropped it; focused=%s) [%d]" % [OS.get_keycode_string(k), DisplayServer.window_is_focused(), focus_resends])
	if not _left_dropped:
		return
	_left_dropped = false
	var still: bool = (gather_key >= 0 and main.sim.can_hero_gather(Defs.key_tile(gather_key))) or (attack_id != 0 and main.sim.creatures.by_id(attack_id) != null)
	if still and not bool(main._left_held) and (qa._mask & 1) != 0 and not qa.modal():
		qa.button_event(MOUSE_BUTTON_LEFT, true, qa.last_pos)
		focus_resends += 1
		if focus_resends <= 5 or focus_resends % 100 == 0:
			qa.say("FOCUS", "left button re-pressed (game dropped it; focused=%s) [%d]" % [DisplayServer.window_is_focused(), focus_resends])

## Zoom (Ctrl+wheel) and speed (= key) by real input.
func _setup_view() -> void:
	var c := Vector2(root.get_visible_rect().size) * 0.5
	for i in 6:
		if float(main.zoom) <= float(cfg.zoom) + 0.01:
			break
		await qa.wheel(c, false, 1, true)
	for i in 6:
		if float(main.zoom) >= float(cfg.zoom) - 0.01:
			break
		await qa.wheel(c, true, 1, true)
	for i in 4:
		if int(main.sim.speed) == int(cfg.speed):
			break
		await qa.tap(KEY_EQUAL if int(main.sim.speed) < int(cfg.speed) else KEY_MINUS)
		await qa.frames(4)
	qa.say("STATE", "zoom %s speed %s" % [main.zoom, main.sim.speed])
	if int(main.sim.speed) != int(cfg.speed):
		_anomaly("speed", "= key: speed %d, wanted %d" % [main.sim.speed, cfg.speed], "MED")

func _bind() -> void:
	if p.s != main.sim:
		p.s = main.sim
		# fs-sim (QA 1216 Issue 1): families site up to COLONY_RADIUS from the crate, so the walk flood must cover
		# the whole build radius (+ a footprint and the approach ring); at the bots' 46 every site 47-64 out was "no path".
		p.reach_r = Defs.COLONY_RADIUS + 10
		p._pop = main.sim.colony.population()
		p.path = null
		p.dir = Vector2i.ZERO
		p.gathering = false
		p.target = Vector2i(-1, -1)
		p.reach_tick = -(1 << 40)
		held_dir = Vector2i.ZERO

func _play() -> void:
	var cap_ticks := int(float(cfg.minutes) * TPM)
	while true:
		await process_frame
		_bind()
		var s = main.sim
		if qa.real_s() > float(cfg.real) * 60.0:
			await _end("real-time cap %.0f min" % float(cfg.real))
			return
		if s.tick - start_tick >= cap_ticks:
			await _end("game-time cap %.0f min" % float(cfg.minutes))
			return
		if s.game_over:
			_anomaly("game_over", "game over screen", "HIGH")
			await _end("game over")
			return
		if not main.playing or main.title.visible:
			_anomaly("flow", "left the game unexpectedly (title visible)", "HIGH")
			await _end("left game")
			return
		if s.paused and not main.hud.menu_open():
			_anomaly("paused", "sim paused with no menu open; pressing P", "HIGH")
			await qa.tap(KEY_P)
		p._note()
		await _milestones()
		_status()
		if float(cfg.snap) > 0.0 and qa.game_min() >= _next_snap:
			_next_snap = qa.game_min() + float(cfg.snap)
			await qa.shot("snap_%03d" % int(qa.game_min()))
		if String(cfg.stop) == "complete":
			# first parts and the whole tech tree (lane qanight-play); v0.2.1: the v0.2.0 tree (BASE_NODE_COUNT), as
			# the modern military nodes are optional and a normal game may never research them
			var base_n: int = s.colony.tech.base_done()
			if got.has("first_parts") and base_n >= TechDefs.BASE_NODE_COUNT:
				await _end("reached complete (first_parts + %d/%d techs)" % [base_n, TechDefs.BASE_NODE_COUNT])
				return
		elif String(cfg.stop) != "none" and got.has(String(cfg.stop)):
			await _end("reached " + String(cfg.stop))
			return
		if await _stuck_check():
			await _end("STUCK")
			return
		if not tour_done and _tour_due():
			tour_done = true
			await _tour()
			continue
		if tour_done:
			if await _tour_later():
				continue
		if qa.modal():
			_anomaly("modal", "a modal screen is open between actions; Esc", "MED")
			await qa.esc_clear()
		if s.tick - last_think >= TB.THINK_TICKS:
			last_think = s.tick - (s.tick % TB.THINK_TICKS)
			fw.busy(2)
			await _brain(p._think)
			await _brain_extras()
			await _charter_assist()
			await v2.tick()
			await v2.army_wait()
			await v3.tick()
		await _brain(p._hero)
		await _ko_watch()
		await _steer()
		await _hold_upkeep()
		await _focus_guard()
		if int(cfg.ff) == 1:
			await _ff()

# --- Brain -> input --------------------------------------------------------------------------

## Calls a brain step, takes its commands back off the sim queue, and carries each out as input.
func _brain(f: Callable) -> void:
	var cmds := _intercept(f)
	for c in cmds:
		await _do(c)

func _intercept(f: Callable) -> Array:
	var q: Array = main.sim._queue
	var n0 := q.size()
	f.call()
	var cmds := q.slice(n0)
	q.resize(n0)
	return cmds

func _do(c: Dictionary) -> void:
	match String(c.type):
		"move": await _set_dir(Vector2i(int(c.dx), int(c.dy)))
		"gather": await _gather(int(c.x), int(c.y))
		"place": await _act("place", await _place(String(c.kind), int(c.x), int(c.y)), c)
		"workers": await _act("workers", await _workers(int(c.id), int(c.n)), c)
		"pack_deposit": await _act("deposit", await _deposit(int(c.storage_id)), c)
		# lane qanight-play: the sim's command is "research_set" and both carry the tech id in "node" (run 2 found
		# every research pick going through as ASSIST and every queue add failing on "Card_").
		"research", "research_set": await _act("research", await _research(String(c.get("node", c.get("id", ""))), false), c)
		"research_queue":
			if String(c.get("op", "add")) == "add":
				await _act("research_queue", await _research(String(c.get("node", c.get("id", ""))), true), c)
			else:
				_assist(c)
		"cancel": await _act("cancel", await _cancel(int(c.id)), c)
		"deconstruct": await _act("deconstruct", await _deconstruct(int(c.id)), c)
		"attack": await _attack(bool(c.on), int(c.get("id", 0)))
		"set_target", "set_restock", "set_priority", "auto_assign":
			await _act("rule_" + String(c.type), await _rule(c), c)
		"cit_crew": await _act("crew", await _crew(int(c.get("slots", 0)), int(c.get("pay", -1))), c)
		_: _assist(c)

## Records an action result; a failed one goes through as ASSIST so the run continues.
func _act(kind: String, ok: bool, c: Dictionary) -> void:
	if not acts.has(kind):
		acts[kind] = [0, 0]
	acts[kind][0 if ok else 1] += 1
	if not ok:
		_assist(c)
	await qa.frames(1)

func _assist(c: Dictionary) -> void:
	var t := String(c.type)
	assists[t] = int(assists.get(t, 0)) + 1
	c["tick"] = main.sim.tick
	main.sim.enqueue(c)
	if int(assists[t]) <= 3:
		qa.say("ASSIST", "%s %s" % [t, c])

func _set_dir(d: Vector2i) -> void:
	if d == held_dir:
		return
	var keys := {KEY_A: d.x < 0, KEY_D: d.x > 0, KEY_W: d.y < 0, KEY_S: d.y > 0}
	for k in keys:
		qa.key(k, keys[k])
	held_dir = d
	if p != null:
		p.dir = d          # the brain re-sends a move only when its own dir changes: keep it in sync
	await qa.frames(1)

## Frame-rate-aware steering of the brain's path. The brain steers per sim tick with a 40-sub window, but the
## driver sees it once per frame (2-3 ticks at 2-3x = 128-192 sub of travel), so it overshot waypoints and
## oscillated. Here waypoints within the per-frame travel count as reached and the keys aim at the next one.
var _tpf := 1.0
var _tick_seen := 0
func _steer() -> void:
	var s = main.sim
	_tpf = lerpf(_tpf, clampf(float(s.tick - _tick_seen), 0.0, 12.0), 0.2)
	_tick_seen = s.tick
	if held_dir == Vector2i.ZERO or not (p.path is Array) or (p.path as Array).is_empty():
		return
	var tol := maxf(40.0, 36.0 * _tpf + 8.0)
	var path: Array = p.path
	while not path.is_empty():
		var w := Defs.key_tile(path.back())
		var dx := Defs.wrap_delta_sub(w.x * Defs.SUB + Defs.SUB / 2, s.hero_x)
		var dy: int = w.y * Defs.SUB + Defs.SUB / 2 - s.hero_y
		if absf(dx) <= tol and absf(dy) <= tol:
			path.pop_back()
			continue
		await _set_dir(Vector2i(signi(dx) if absf(dx) > tol else 0, signi(dy) if absf(dy) > tol else 0))
		return
	await _set_dir(Vector2i.ZERO)

## Hold left on a tile until the sim's hero gathers it (the player watches s.hero_gather to know when it's done).
func _gather(x: int, y: int) -> void:
	if x < 0:
		gather_key = -1
		await qa.release(MOUSE_BUTTON_LEFT)
		return
	await _set_dir(Vector2i.ZERO)
	var t := Vector2i(x, y)
	if not main.sim.can_hero_gather(t):
		gather_key = -1        # gone since the brain picked it (a colonist took it): let the brain pick again
		p.skip[Defs.tkey(x, y)] = true
		return
	var pos: Vector2 = main.tile_to_screen(t)
	if qa.ui_at(pos) != null or not root.get_visible_rect().has_point(pos):
		_anomaly("gather", "tile %s is under the HUD / off screen at %s (%s)" % [t, pos, qa.ui_at(pos)], "LOW")
	gather_key = Defs.tkey(x, y)
	await qa.press(pos, MOUSE_BUTTON_LEFT)
	var ok: bool = await qa.until(func(): return main.sim.hero_gather == gather_key, 1.5)
	_count("gather", ok)
	if not ok:
		_anomaly("gather", "holding left on %s (%s) did not start gathering (hero %s, reach %d, left_mode %s)" % [
			t, main.sim.world.tile(x, y),
			main.sim.hero_tile(), main.break_reach(), main._left_mode], "MED")
		await qa.release(MOUSE_BUTTON_LEFT)
		gather_key = -1
		_assist(Commands.gather(main.sim.tick, x, y))

## Each frame: keep the cursor on the gathered tile / attacked creature; let go once the brain is done with it.
func _hold_upkeep() -> void:
	if gather_key >= 0:
		if not p.gathering:
			gather_key = -1
			await qa.release(MOUSE_BUTTON_LEFT)
			return
		await qa.point(main.tile_to_screen(Defs.key_tile(gather_key)))
	elif attack_id != 0:
		var cr = main.sim.creatures.by_id(attack_id)
		if cr == null:
			attack_id = 0
			await qa.release(MOUSE_BUTTON_LEFT)
		else:
			await qa.point(main.sub_to_screen(cr.x, cr.y))

func _attack(on: bool, id: int) -> void:
	if not on or id == 0:
		if attack_id != 0:
			attack_id = 0
			await qa.release(MOUSE_BUTTON_LEFT)
		return
	var cr = main.sim.creatures.by_id(id)
	if cr == null:
		return
	attack_id = id
	await qa.press(main.sub_to_screen(cr.x, cr.y), MOUSE_BUTTON_LEFT)

func _count(kind: String, ok: bool) -> void:
	if not acts.has(kind):
		acts[kind] = [0, 0]
	acts[kind][0 if ok else 1] += 1

# --- Actions ---------------------------------------------------------------------------------

## Walk (brain pathing, keys held) until the hero is within r tiles of tile t. False on timeout.
func _approach(t: Vector2i, r: int, why: String) -> bool:
	var s = main.sim
	if main._dist(t) <= r:
		return true
	var end_tick: int = s.tick + 60 * 30
	var goals: Dictionary = p._near_goals(t, maxi(1, r - 1))
	var no_path := 0
	var h0: Vector2i = s.hero_tile()
	p.path = null              # the brain's own path leads to its last aim, not here
	p.still = 0
	while s.tick < end_tick:
		if main._dist(t) <= r:
			await _set_dir(Vector2i.ZERO)
			p.path = null
			return true
		var ok := [true]
		for c in _intercept(func(): ok[0] = p._walk_to_goals(goals)):
			if String(c.type) == "move":
				await _set_dir(Vector2i(int(c.dx), int(c.dy)))
		await _steer()
		no_path = 0 if ok[0] else no_path + 1
		if no_path >= 3:
			break
		await process_frame
		if s.hero_down > 0:
			break
	await _set_dir(Vector2i.ZERO)
	_anomaly("approach", "could not walk within %d of %s for %s (%s; hero %s -> %s, %d goal tiles)" % [r, t, why,
		"no path" if no_path >= 3 else "60 game s timeout", h0, s.hero_tile(), goals.size()]
		+ " [diag: path %s, brain dir %s, keys %s, still %d, tpf %.1f, night %s]" % [
		(p.path as Array).size() if p.path is Array else -1, p.dir, held_dir, p.still, _tpf, s.shelter_call()], "LOW")
	p.path = null
	return false

## Map route (a human's way to reach far buildings): M opens the map, the camera map centres on the hero (C = home);
## returns the map screen point of tile position (fx, fy), zooming in (wheel) until the map allows placing. Or null.
func _map_point(fx: float, fy: float, need_place: bool):
	var mv = main.map_view
	if not mv.visible:
		await qa.tap(KEY_M)
		if not await qa.until(func(): return mv.visible, 1.0):
			_anomaly("map", "M did not open the map", "HIGH")
			return null
	var vr: Rect2 = root.get_visible_rect().grow(-40)
	for i in 8:
		var sp: Vector2 = mv.tile_pos_to_screen(fx, fy)
		if not vr.has_point(sp) or qa.ui_at(sp) != null:
			await qa.tap(KEY_C)
			await qa.frames(2)
			sp = mv.tile_pos_to_screen(fx, fy)
		if not vr.has_point(sp):
			await qa.drag(vr.get_center(), vr.get_center() - (sp - vr.get_center()).limit_length(300.0))
			continue
		if need_place and not mv.can_place():
			await qa.wheel(sp, true, 1)
			continue
		return sp
	_anomaly("map", "could not bring tile (%.0f, %.0f) on the map into view%s" % [fx, fy, " at a placing zoom" if need_place else ""], "MED")
	return null

func _close_map() -> void:
	if main.map_view.visible:
		await qa.tap(KEY_ESCAPE)
		if not await qa.until(func(): return not main.map_view.visible, 1.0):
			_anomaly("map", "Esc did not close the map", "HIGH")
			await qa.esc_clear()

## The footprint tile of building id nearest the hero that is clear of the HUD, as a screen point (or null).
func _building_point(id: int):
	var b = main.sim.colony.building(id)
	if b == null:
		return null
	var sz: Vector2i = Defs.bdef(b.kind).size
	var best = null
	var bd := 1 << 30
	for oy in sz.y:
		for ox in sz.x:
			var t := Vector2i(posmod(int(b.x) + ox, Defs.WORLD_W), int(b.y) + oy)
			var sp: Vector2 = main.tile_to_screen(t)
			if main.building_at(main.screen_to_tile(sp)) != id or qa.ui_at(sp) != null or not root.get_visible_rect().grow(-8).has_point(sp):
				continue
			var d: int = main._dist(t)
			if d < bd:
				bd = d
				best = sp
	return best

func _open_build() -> bool:
	await qa.tap(KEY_E)   # lane buildmode: E = the full picker (1 = Build mode, its own docked picker)
	if not await qa.until(func(): return main.inventory.is_open(), 1.5):
		_anomaly("build", "E did not open the Build picker", "HIGH")
		return false
	return true

## Scrolls the picker (wheel over it) until the tile is fully visible.
func _show_tile(tile: Control) -> bool:
	var sc := qa.node("CatalogScroll", main.inventory) as ScrollContainer
	if sc == null:
		return qa.visible_in_tree(tile)
	var sr: Rect2 = qa.rect_of(sc)
	for i in 40:
		var tr: Rect2 = qa.rect_of(tile)
		if sr.encloses(tr):
			return true
		await qa.wheel(qa.center_of(sc), tr.position.y < sr.position.y, 1)
		await qa.frames(1)
	_anomaly("build", "wheel did not bring Tile %s into view; ensure_control_visible" % tile.name, "LOW")
	sc.ensure_control_visible(tile)
	await qa.frames(2)
	return sr.encloses(qa.rect_of(tile))

func _place(kind: String, x: int, y: int) -> bool:
	var s = main.sim
	var target := Vector2i(x, y)
	var sz: Vector2i = Defs.bdef(kind).size
	var mid := target + sz / 2
	var via_map: bool = not await _approach(mid, maxi(2, main.PLACE_REACH - 3), "place " + kind)
	await _set_dir(Vector2i.ZERO)
	if not await _open_build():
		await qa.esc_clear()
		return false
	var tile := qa.node("Tile_" + kind, main.inventory) as Control
	if tile == null:
		_anomaly("build", "no picker tile Tile_%s" % kind, "HIGH")
		await qa.esc_clear()
		return false
	await _show_tile(tile)
	await qa.click(tile)
	# Army kinds (barracks) go to the army overlay's own tool, not the hand: build_kind stays "" and the overlay
	# places on a LEFT click (right-click cancels), unlike the hand's right-click-to-place.
	var army_tool := func(): return main.army_overlay != null and main.army_overlay.placing() == kind
	if not await qa.until(func(): return (main.build_kind == kind or army_tool.call()) and not main.inventory.is_open(), 1.5):
		await _shot_anomaly("build", "clicking Tile_%s: hand '%s', picker open %s (locked %s)" % [
			kind, main.build_kind, main.inventory.is_open(), main.inventory.is_locked(kind)], "HIGH")
		await qa.esc_clear()
		return false
	if not via_map:
		await _step_off(kind, target, sz)
	# Point the ghost (footprint centred on the cursor) at the target; nudge until main.ghost_tile matches.
	var px: float = Defs.TILE_PX * float(main.zoom)
	var pos: Vector2 = main.tile_to_screen(target) + Vector2(sz - Vector2i.ONE) * 0.5 * px
	if not via_map and qa.ui_at(pos) != null:
		# The spot is under a HUD panel (e.g. the hand / recent strip above the menu bar): note it, walk closer
		# so the spot comes near the screen centre, as a player would.
		_anomaly("place", "placement spot %s for %s is under the HUD (%s); walking closer" % [target, kind, qa.ui_at(pos).name], "LOW")
		await _approach(mid, 1, "place %s (spot under HUD)" % kind)
		await _set_dir(Vector2i.ZERO)
		await _step_off(kind, target, sz)
		pos = main.tile_to_screen(target) + Vector2(sz - Vector2i.ONE) * 0.5 * px
	if via_map:
		var mp = await _map_point(x + sz.x * 0.5, y + sz.y * 0.5, true)
		if mp == null:
			await _close_map()
			await qa.tap(KEY_Q)
			return false
		pos = mp
		px = float(main.map_view.tile_pos_to_screen(x + 1.0, y).x - main.map_view.tile_pos_to_screen(x, y).x)
		qa.say("ACT", "placing %s at %s from the map (hero too far / no path)" % [kind, target])
	if not via_map and await _ctl_step(kind, pos, x, y):
		return await _place(kind, x, y)   # lane play-1216b: one cancel check done (hand dropped), pick it again
	if army_tool.call():
		return await _place_army_tool(kind, target, pos, px, via_map)
	for i in 4:
		await qa.point(pos)
		await qa.frames(2)
		if main.ghost_tile == target:
			break
		pos += Vector2(Vector2i(Defs.wrap_dx(target.x, main.ghost_tile.x), target.y - main.ghost_tile.y)) * px
	if main.ghost_tile != target:
		_anomaly("place", "ghost at %s, wanted %s (%s)" % [main.ghost_tile, target, kind], "MED")
	if qa.ui_at(pos) != null:
		_anomaly("place", "placement point %s for %s is still under the HUD (%s)" % [pos, kind, qa.ui_at(pos).name], "MED")
	var n0: int = s.colony.buildings.size()
	var cr_at: int = 0 if via_map else main.creature_at(pos)
	var far: int = main._dist(main.screen_to_tile(pos)) if not via_map else 0
	await qa.click(pos)   # simp-a: one place rule, left click places (world view and map alike)
	var ok: bool = await qa.until(func(): return _building_at_xy(kind, x, y) != null, 2.0)
	if not ok:
		await _shot_anomaly("place", "left click%s placed nothing: %s at %s ghost_ok=%s err='%s' buildings %d->%d [diag: animal at the pointer %d, %d tiles from the hero, hand '%s', modal %s]" % [
			" on the map" if via_map else "", kind, target, main.ghost_ok, s.placement_error(kind, x, y), n0, s.colony.buildings.size(),
			cr_at, far, main.build_kind, main._modal()], "HIGH")
	elif via_map:
		_count("place_from_map", true)
	_ctl_left(kind, ok, "map" if via_map else "hand")
	await _close_map()
	await qa.tap(KEY_Q)
	if main.build_kind != "":
		_anomaly("hand", "Q did not empty the hand (%s)" % main.build_kind, "MED")
	return ok

## Lane play-1216b (round-1 finding: hero knocked out at night once per run on Chill): one "KO" line per knock-out
## with night / storm / cold seconds / hp before, a shot of the first three.
var ko_n := 0
var ko_was := false
var ko_hp := 0
var ko_cold := 0
func _ko_watch() -> void:
	var s = main.sim
	var down: bool = int(s.hero_down) > 0
	if down and not ko_was:
		ko_n += 1
		qa.say("KO", "hero knocked out #%d night %s storm %s cold_s %d hp_before %d day_t %s tile %s" % [ko_n, s.is_night(),
			int(s.storm_t) > 0, ko_cold, ko_hp, s.get("day_t"), s.hero_tile()])
		if ko_n <= 3:
			await qa.shot("ko_%d" % ko_n)
	ko_was = down
	if not down:
		ko_hp = int(s.hero_hp)
		ko_cold = int(s.hero_cold)

## Lane play-1216b: the one place rule by real input, once per kind. Step 0: with `kind` armed (hand, army tool or
## Build mode), a RIGHT click on the spot must drop it; step 1 (the next pick): Esc must drop it. Neither may place
## anything or open the game menu. Returns true when it ran a step (the caller picks the building again).
## Log: "CTL PASS|FAIL <kind> <how> ...". The left click that then places is logged by _ctl_left.
var ctl_done := {}         # kind -> steps done (0, 1, 2)
var ctl_left := {}         # kind -> true once its left-click placement was logged

func _armed(kind: String) -> bool:
	return main.build_kind == kind or (main.army_overlay != null and main.army_overlay.placing() == kind)

func _ctl_step(kind: String, pos: Vector2, x: int, y: int) -> bool:
	var st: int = int(ctl_done.get(kind, 0))
	if st >= 2 or main.map_view.visible or qa.ui_at(pos) != null or not _armed(kind):
		return false
	var bm0: bool = main.build_mode != null and main.build_mode.is_active()
	# placed = a <kind> at the spot that was not there before (play-1216c: the old buildings.size() rise also counted
	# families' own sites, and a site already at the spot failed both right click and Esc: smk10b woodcutter/storage)
	var had: bool = _building_at_xy(kind, x, y) != null
	await qa.point(pos)
	await qa.frames(2)
	var how := "right_click" if st == 0 else "esc"
	if st == 0:
		await qa.click(pos, MOUSE_BUTTON_RIGHT)
	else:
		await qa.tap(KEY_ESCAPE)
	await qa.frames(4)
	var dropped: bool = not _armed(kind)
	var placed: bool = not had and _building_at_xy(kind, x, y) != null
	var menu: bool = main.hud.menu_open()
	var bm1: bool = main.build_mode != null and main.build_mode.is_active()
	var ok: bool = dropped and not placed and not menu
	qa.say("CTL", "%s %s %s | expected drops the building, places nothing, no menu | got dropped %s placed %s menu %s hand '%s' tool '%s' build_mode %s->%s g=%.2f" % [
		"PASS" if ok else "FAIL", kind, how, dropped, placed, menu, main.build_kind,
		main.army_overlay.placing() if main.army_overlay != null else "", bm0, bm1, qa.game_min()])
	if not ok or (st == 0 and kind in ["outpost", "dock", "barracks"]):
		await qa.shot("ctl_%s_%s" % [kind, how])
	ctl_done[kind] = st + 1
	if not dropped:   # recover so the playthrough goes on (not real input; the FAIL above is the finding)
		if main.army_overlay != null:
			main.army_overlay.cancel_place()
		main.set_hand("")
	await qa.esc_clear()
	return true

func _ctl_left(kind: String, ok: bool, how: String) -> void:
	if ctl_left.has(kind):
		return
	ctl_left[kind] = true
	qa.say("CTL", "%s %s left_click_places (%s) g=%.2f" % ["PASS" if ok else "FAIL", kind, how, qa.game_min()])

## Lane play-1216b: defence kinds the playthrough never places (walls, landmine, bridges): pick each from the E picker
## (real clicks), then right click and Esc must each drop it. Kinds still locked or hidden are noted, not failed.
func ctl_defences() -> void:
	var vr: Rect2 = root.get_visible_rect()
	var spot: Vector2 = vr.get_center() + Vector2(0, -vr.size.y * 0.18)
	for kind in ["palisade", "landmine", "bridge_wood", "stone_wall"]:
		for step in 2:
			await qa.esc_clear()
			if not await _open_build():
				return
			var tile := qa.node("Tile_" + kind, main.inventory, false) as Control
			if tile == null or not tile.is_visible_in_tree() or main.inventory.is_locked(kind):
				qa.say("CTL", "NOTE %s not pickable (tile %s, locked %s) g=%.2f" % [kind, tile != null,
					main.inventory.is_locked(kind) if tile != null else "-", qa.game_min()])
				await qa.esc_clear()
				break
			await _show_tile(tile)
			await qa.click(tile)
			if not await qa.until(func(): return _armed(kind) and not main.inventory.is_open(), 1.5):
				await _shot_anomaly("ctl", "clicking Tile_%s did not arm it (hand '%s', tool '%s')" % [kind, main.build_kind,
					main.army_overlay.placing() if main.army_overlay != null else ""], "MED")
				await qa.esc_clear()
				break
			if qa.ui_at(spot) != null:
				spot = vr.get_center() + Vector2(vr.size.x * 0.15, 0)
			await _ctl_step(kind, spot, -999, -999)
	await qa.esc_clear()

## The army overlay's placement tool (barracks): point until its hover tile is the target, LEFT click, check.
func _place_army_tool(kind: String, target: Vector2i, pos: Vector2, px: float, via_map: bool) -> bool:
	var ov = main.army_overlay
	qa.say("ACT", "%s goes to the army placement tool (left click places, right click cancels)" % kind)
	for i in 4:
		await qa.point(pos)
		await qa.frames(2)
		if ov._hover == target:
			break
		pos += Vector2(Vector2i(Defs.wrap_dx(target.x, ov._hover.x), target.y - ov._hover.y)) * px
	if ov._hover != target:
		_anomaly("place", "army tool hover at %s, wanted %s (%s)" % [ov._hover, target, kind], "MED")
	var n0: int = main.sim.colony.buildings.size()
	await qa.click(pos)
	var ok: bool = await qa.until(func(): return _building_at_xy(kind, target.x, target.y) != null, 2.0)
	if not ok:
		await _shot_anomaly("place", "left click with the army tool placed nothing: %s at %s why='%s' err='%s' buildings %d->%d" % [
			kind, target, ov._why, main.sim.placement_error(kind, target.x, target.y), n0, main.sim.colony.buildings.size()], "HIGH")
	elif via_map:
		_count("place_from_map", true)
	_ctl_left(kind, ok, "army tool, map" if via_map else "army tool")
	if ov.placing() != "":
		await qa.click(pos, MOUSE_BUTTON_RIGHT)   # stop the tool, as its hint says
	await _close_map()
	return ok

## If the hero stands on the footprint, walk out of it (keys) before placing, as a player would.
func _step_off(kind: String, target: Vector2i, sz: Vector2i) -> void:
	var s = main.sim
	for i in 4:
		if s.placement_error(kind, target.x, target.y) != "the hero is standing there":
			break
		var h: Vector2i = s.hero_tile()
		var dx: int = Defs.wrap_dx(h.x, target.x)
		var away := Vector2i(1 if dx >= sz.x / 2 else -1, 1 if h.y - target.y >= sz.y / 2 else -1)
		await _set_dir(away)
		await qa.wait(0.35)
		await _set_dir(Vector2i.ZERO)
		await qa.frames(2)

func _building_at_xy(kind: String, x: int, y: int):
	for b in main.sim.colony.buildings:
		if b.kind == kind and int(b.x) == x and int(b.y) == y:
			return b
	return null

## Right click building id (approach first); waits for `opened`. False (+ anomaly) if it does not open.
func _use(id: int, opened: Callable, what: String) -> bool:
	var b = main.sim.colony.building(id)
	if b == null:
		return false
	if main.build_kind != "":   # simp-a: with a building in hand a left click places and a right click drops it
		await qa.tap(KEY_Q)
	# fs-sim (QA play-1216 Issue 5): right click on a finished storage/crate opens its storage screen by design
	# (main.use_building), never its panel; the panel (workers, rules) is the map's left click, so go there.
	var panel_of_storage: bool = what != "deposit" and ContractScript.is_storage(main.sim, id)
	if panel_of_storage or not await _approach(Vector2i(int(b.x), int(b.y)), main.PLACE_REACH - 3, what):
		if what == "deposit":
			return false
		var sz: Vector2i = Defs.bdef(b.kind).size
		var mp = await _map_point(int(b.x) + sz.x * 0.5, int(b.y) + sz.y * 0.5, false)
		if mp == null:
			await _close_map()
			return false
		await qa.click(mp)            # map: left click a building = its panel
		if not await qa.until(opened, 1.5):
			await _shot_anomaly(what, "left click on %s %d on the map did not open its panel" % [b.kind, id], "HIGH")
			await qa.esc_clear()
			return false
		_count(what + "_from_map", true)
		return true
	await _set_dir(Vector2i.ZERO)
	var pos = _building_point(id)
	if pos == null:
		if not await _approach(Vector2i(int(b.x), int(b.y)), 2, what + " (closer)"):
			return false
		pos = _building_point(id)
	if pos == null:
		_anomaly(what, "no clickable tile of building %d (%s) on screen" % [id, b.kind], "MED")
		return false
	await qa.click(pos, MOUSE_BUTTON_RIGHT)
	if not await qa.until(opened, 1.5):
		await _shot_anomaly(what, "right click on %s %d did not open its screen" % [b.kind, id], "HIGH")
		await qa.esc_clear()
		return false
	return true

func _close_with_esc(is_open: Callable, what: String) -> void:
	await qa.tap(KEY_ESCAPE)
	if not await qa.until(func(): return not is_open.call(), 1.0):
		await _shot_anomaly("modal", "Esc did not close %s" % what, "HIGH")
		await qa.esc_clear()
	await _close_map()

func _workers(id: int, n: int) -> bool:
	var b = main.sim.colony.building(id)
	if b == null:
		return false
	# fs-fix-ui 14: a family's building ("run by Family N") has no staff control for the player: nothing to press.
	if Charter.citizens_world(main.sim.colony) and int(b.get("own", 0)) != 0:
		if not got.has("private_" + b.kind):
			got["private_" + b.kind] = true
			qa.say("NOTE", "workers: %s %d is run by a family (own %d): skipped" % [b.kind, id, int(b.get("own", 0))])
		return true
	var panel: Control = main.hud_colony.panel
	if not await _use(id, func(): return panel.visible and main.selected_id == id, "workers"):
		return false
	var tries := 0
	while int(b.workers) != n and tries < 12:
		tries += 1
		var want_plus: bool = n > int(b.workers)
		# fs-fix-ui 14: only the staff row's - / + (colony_hud _workers_row): the Automation "Keep - N +" row has the
		# same labels, and a bare panel search pressed Keep "-" ("- on woodcutter stayed 1").
		var wrow = main.hud_colony.get("_workers_row")
		var btn: Button = qa.button("+" if want_plus else "-", wrow) if wrow != null and qa.visible_in_tree(wrow) else null
		# play-1216c: with Automation unlocked the panel also shows "Keep - N +" (a stock target, not staff); a public
		# building's real staffing control is Add crew, so it wins whenever it is shown (smk10b clicked Keep +).
		var crew_add := qa.node("CrewAdd", panel) as Button
		if want_plus and crew_add != null and qa.visible_in_tree(crew_add):
			btn = null
		if btn == null:
			# Citizens world: public buildings staff through "Add crew" / "Fire staff" (ui/bldg_crew.gd), not +/-.
			var add := qa.node("CrewAdd", panel) as Button
			if want_plus and add != null and qa.visible_in_tree(add):
				if add.disabled:
					if not got.has("crewadd_off_" + b.kind):
						got["crewadd_off_" + b.kind] = true
						_anomaly("workers", "Add crew disabled on %s: '%s'" % [b.kind, add.tooltip_text], "LOW")
					break
				btn = add
			elif not want_plus and add != null and qa.visible_in_tree(add):
				# fs-fix-ui 14: a crew-staffed public building steps down only through Fire staff (all of them): no "-".
				if not got.has("nominus_" + b.kind):
					got["nominus_" + b.kind] = true
					qa.say("NOTE", "workers: %s has no - (crew staffed: Fire staff only): skipped" % b.kind)
				break
			else:
				if not got.has("noplus_" + b.kind):
					got["noplus_" + b.kind] = true
					_anomaly("workers", "no %s button in the %s panel (Add crew %s)" % [
						"+" if want_plus else "-", b.kind, add != null], "LOW" if add != null else "HIGH")
				break
		var w0: int = int(b.workers)
		var crew_why := ""
		if btn.name == "CrewAdd":
			crew_why = String(BldgCrewScript.add_pick(main.sim, id).get("why", ""))
		await qa.click(btn)
		if not await qa.until(func(): return int(b.workers) != w0, 1.0):
			if btn.name == "CrewAdd" and crew_why == "":
				# Add crew accepted (a crew member was picked) but the count did not move in 1 s: once per kind.
				if not got.has("crewslow_" + b.kind):
					got["crewslow_" + b.kind] = true
					await _shot_anomaly("workers", "Add crew on %s accepted but workers stayed %d after 1 s (want %d, idle %d)" % [
						b.kind, w0, n, main.sim.colony.idle_count()], "LOW")
				break
			if crew_why != "":
				# Add crew refused with a toast (e.g. no free works crew): log once per kind + reason, not every visit.
				if not got.has("crewwhy_%s_%s" % [b.kind, crew_why]):
					got["crewwhy_%s_%s" % [b.kind, crew_why]] = true
					await _shot_anomaly("workers", "Add crew on %s refused: '%s' (workers %d, want %d, idle %d)" % [
						b.kind, crew_why, w0, n, main.sim.colony.idle_count()], "LOW")
				break
			await _shot_anomaly("workers", "%s on %s: workers stayed %d (want %d; idle %d)" % [
				"+" if want_plus else "-", b.kind, w0, n, main.sim.colony.idle_count()], "MED")
			break
	var ok: bool = int(b.workers) == n
	if not got.has("panelshot_" + b.kind):
		got["panelshot_" + b.kind] = true
		await qa.shot("panel_%s" % b.kind)
	await _close_with_esc(func(): return panel.visible, "the %s panel" % b.kind)
	return ok

func _deposit(sid: int) -> bool:
	var ss = main.storage_screen
	var before: int = main.sim.pack_total()
	if not await _use(sid, func(): return ss.is_open(), "deposit"):
		return false
	var btn := qa.node("DepositAll", ss) as Button
	var ok := false
	if btn == null:
		_anomaly("deposit", "no DepositAll button", "HIGH")
	elif btn.disabled:
		ok = before == 0
		if not ok:
			await _shot_anomaly("deposit", "Deposit all disabled with %d in the pack" % before, "MED")
	else:
		await qa.click(btn)
		ok = await qa.until(func(): return main.sim.pack_total() < before, 1.5)
		if not ok:
			await _shot_anomaly("deposit", "Deposit all: pack stayed %d (storage room %d)" % [
				main.sim.pack_total(), main.sim.colony.room_for(R.LOGS)], "MED")
	await _close_with_esc(func(): return ss.is_open(), "the storage screen")
	return ok

func _research(id: String, queue: bool) -> bool:
	var ts = main.tech_screen
	var tech = main.sim.colony.tech
	await qa.tap(KEY_R if int(acts.get("research", [0, 0])[0]) % 2 == 0 else KEY_5)
	if not await qa.until(func(): return ts.is_open(), 1.5):
		_anomaly("research", "R / 5 did not open the tech screen", "HIGH")
		return false
	var card := qa.node("Card_" + id, ts) as Control
	var ok := false
	var diag := ""   # fs-fix-ui 14: scroll + hover state when a card click is lost
	if card == null:
		_anomaly("research", "no tech card Card_%s" % id, "MED")
	else:
		# The card reads Shift from the keyboard (Input.is_key_pressed), as a player holds it: press the key around the
		# click (lane qanight-play: a shift flag on the mouse event alone was a plain click = research_set).
		# fs-fix-ui 14: the tree scrolls sideways (12+ columns); a card past the edge is scrolled to first, as a player
		# drags the bar (play gate 97f3b45e: every later-column shift+click missed and went through as ASSIST).
		# Play gate 5bd2b303: ensure_control_visible fixed the off-screen rows (fire_safety, boatbuilding, seafaring)
		# but every card past column 5 still missed, so the scroll is also set by hand from the two rects.
		var sc = ts.get("tree_scroll")
		if sc is ScrollContainer and not (sc as ScrollContainer).get_global_rect().encloses(card.get_global_rect()):
			var scc := sc as ScrollContainer
			scc.ensure_control_visible(card)
			await qa.frames(2)
			var vr := scc.get_global_rect()
			var cr := card.get_global_rect()
			if not vr.encloses(cr):
				scc.scroll_horizontal += int(cr.get_center().x - vr.get_center().x)
				scc.scroll_vertical += int(cr.get_center().y - vr.get_center().y)
				await qa.frames(2)
			diag = "scroll h %d/%d v %d/%d view %s card %s" % [scc.scroll_horizontal, int(scc.get_h_scroll_bar().max_value),
				scc.scroll_vertical, int(scc.get_v_scroll_bar().max_value), scc.get_global_rect(), card.get_global_rect()]
		# Play gate 6d24ae31: the scroll branch never ran for the column 5+ cards (their rect sat inside the scroll's rect)
		# and the click still missed, so the screen-space spot is logged too: card centre, window, scroll view, bar.
		var at := QALib.center_of(card)
		var win: Rect2 = (main as Node).get_viewport().get_visible_rect()
		if sc is ScrollContainer:
			var scv := sc as ScrollContainer
			diag += " at %s win %s view %s h %d/%d" % [at, win.size, QALib.rect_of(scv), scv.scroll_horizontal,
				int(scv.get_h_scroll_bar().max_value)]
		if not win.has_point(at):
			diag += " OFF-WINDOW"
		await qa.point(at)
		var hov: Control = (main as Node).get_viewport().gui_get_hovered_control()
		if hov == null:
			diag += " hovered none"
		elif hov != card and not card.is_ancestor_of(hov):
			diag += " hovered %s" % String(hov.get_path())
		if queue:
			qa.key(KEY_SHIFT, true)
			await qa.frames(1)
		await qa.click(card, MOUSE_BUTTON_LEFT, queue)
		if queue:
			qa.key(KEY_SHIFT, false)
			await qa.frames(1)
		ok = await qa.until(func(): return tech.current == id or tech.queue.has(id) or tech.unlocked(id), 1.5)
		if not ok:
			# fs-fix-ui 14: the order lands at the sim's next step (a busy or slow sim, x17 in play-1216b, showed it
			# in the queue at the next check): judged again after the screen closes, below, before calling it lost.
			await qa.shot("research_wait_%s" % id)
	if not got.has("tech_screen_shot"):
		got["tech_screen_shot"] = true
		await qa.shot("tech_screen")
	await qa.tap(KEY_R)
	if not await qa.until(func(): return not ts.is_open(), 1.0):
		_anomaly("modal", "R did not close the tech screen", "HIGH")
		await qa.esc_clear()
	if card != null and not ok:
		ok = await qa.until(func(): return tech.current == id or tech.queue.has(id) or tech.unlocked(id), 4.0)
		if not ok:
			_anomaly("research", "%sclick on %s: current '%s' queue %s (5.5 s, screen closed) %s" % ["shift+" if queue else "",
				id, tech.current, tech.queue, diag], "MED")
	return ok

## Lane cit-progress: the brain's works crew order as a player gives it: 6 opens the Government screen, the Works crew
## tab, Hire crew (no places yet) or + / +5 until the places read the brain's number (UiApi.crew, after the sim took
## each order), then 6 closes it. False (the order then goes through as ASSIST) if a step did not answer.
## Works crew order: places up to `slots`, then the pay to `pay` (-1 = leave it) with the screen's pay buttons.
func _crew(slots: int, pay: int = -1) -> bool:
	var ui = main.get("cit_ui")
	var g = ui.gov if ui != null else null
	if g == null or not UiApi.on(main.sim):
		_anomaly("crew", "no Government screen (main.cit_ui.gov) in a citizens world", "MED")
		return false
	await qa.tap(KEY_6)
	if not await qa.until(func(): return g.is_open(), 1.5):
		_anomaly("crew", "6 did not open the Government screen", "HIGH")
		await qa.esc_clear()
		return false
	var tab := qa.node("Tab_crew", g.root) as Control
	if tab == null:
		_anomaly("crew", "no Works crew tab (Tab_crew)", "MED")
	else:
		await qa.click(tab)
		await qa.frames(2)
	var ok := false
	for i in 8:
		var cur := int(UiApi.crew(main.sim).get("slots", 0))
		if cur == slots:
			ok = true
			break
		# Lane cit-progress-2: the brain also cuts a place when the public food can't pay the crew (CrewDown).
		var bname := "CrewDown" if cur > slots else ("HireCrew" if cur == 0 else ("CrewUp5" if slots - cur >= 5 else "CrewUp"))
		var btn := qa.node(bname, g.root) as Control
		if btn == null:
			_anomaly("crew", "no %s button on the Works crew tab (places %d, want %d)" % [bname, cur, slots], "MED")
			break
		await qa.click(btn)
		if not await qa.until(func(): return int(UiApi.crew(main.sim).get("slots", 0)) != cur, 2.0):
			await _shot_anomaly("crew", "%s did not change the places (%d, want %d)" % [bname, cur, slots], "MED")
			break
	if ok and pay >= 0:
		for i in 22:
			var cp := int(UiApi.crew(main.sim).get("pay", 0))
			if cp == pay:
				break
			var pname := "PayUp" if cp < pay else "PayDown"
			var pbtn := qa.node(pname, g.root) as Control
			if pbtn == null:
				_anomaly("crew", "no %s button on the Works crew tab (pay %d, want %d)" % [pname, cp, pay], "MED")
				ok = false
				break
			await qa.click(pbtn)
			if not await qa.until(func(): return int(UiApi.crew(main.sim).get("pay", 0)) != cp, 2.0):
				await _shot_anomaly("crew", "%s did not change the pay (%d, want %d)" % [pname, cp, pay], "MED")
				ok = false
				break
		if ok and int(UiApi.crew(main.sim).get("pay", 0)) != pay:
			ok = false
	if not got.has("crew_screen_shot"):
		got["crew_screen_shot"] = true
		await qa.shot("gov_crew")
	await qa.tap(KEY_6)
	if not await qa.until(func(): return not g.is_open(), 1.0):
		await qa.esc_clear()
	return ok

func _cancel(id: int) -> bool:
	var b = main.sim.colony.building(id)
	if b == null or b.done:
		return false
	var panel: Control = main.hud_colony.panel
	if not await _use(id, func(): return panel.visible and main.selected_id == id, "cancel"):
		return false
	var btn: Button = qa.button("Cancel construction", panel, true)
	if btn == null:
		_anomaly("cancel", "no Cancel construction button for site %s" % b.kind, "MED")
		await qa.esc_clear()
		return false
	await qa.click(btn)
	var ok: bool = await qa.until(func(): return main.sim.colony.building(id) == null, 1.5)
	await qa.esc_clear()
	return ok

func _deconstruct(id: int) -> bool:
	var b = main.sim.colony.building(id)
	if b == null:
		return false
	if not await _approach(Vector2i(int(b.x), int(b.y)), main.break_reach() - 2, "deconstruct"):
		return false
	var pos = _building_point(id)
	if pos == null:
		return false
	await qa.hold(pos, main.DECON_HOLD_S + 0.6, MOUSE_BUTTON_LEFT)
	return await qa.until(func(): return main.sim.colony.building(id) == null or bool(main.sim.colony.building(id).get("decon", false)), 2.0)

# --- Fast-forward (between actions only) -------------------------------------------------------

func _ff() -> void:
	var s = main.sim
	var why := ""
	var until_tick := 0
	if p.mode == "rest" and p.rest_until > s.tick and gather_key < 0 and attack_id == 0:
		why = "rest"
		until_tick = p.rest_until
	elif p.mode == "night" and held_dir == Vector2i.ZERO and s.shelter_call() and p._warm_goals().has(Defs.tkey(s.hero_tile().x, s.hero_tile().y)):
		why = "night at a fire"
		until_tick = s.tick + 30 * 60 * 5
	else:
		return
	until_tick = mini(until_tick, last_think + TB.THINK_TICKS)
	if until_tick - s.tick < 30 or qa.modal() or s.paused:
		return
	await qa.release_all_keys()
	held_dir = Vector2i.ZERO
	var t0: int = s.tick
	var n_got := got.size()
	while s.tick < until_tick:
		fw.busy(3)
		for i in 120:
			s.step()
			if s.tick >= until_tick or (why != "rest" and not s.shelter_call()):
				break
		p._note()
		await _milestones()
		if got.size() != n_got or (why != "rest" and not s.shelter_call()) or s.hero_down > 0 or s.game_over:
			break
		await process_frame
	ff_ticks += s.tick - t0
	ff_uses.append([snappedf(t0 / 1800.0, 0.01), snappedf(s.tick / 1800.0, 0.01), why])
	if ff_uses.size() <= 5 or ff_uses.size() % 25 == 0:
		qa.say("FF", "%.2f..%.2f game min (%s) [use %d]" % [t0 / 1800.0, s.tick / 1800.0, why, ff_uses.size()])

# --- Milestones, stuck, anomalies ----------------------------------------------------------------

func _mile(id: String) -> void:
	if got.has(id):
		return
	got[id] = true
	var m := {"id": id, "game_min": snappedf(qa.game_min(), 0.01), "real_s": snappedf(real_base + qa.real_s(), 0.1), "shot": "", "chunk": chunk}
	milestones.append(m)
	qa.say("MILESTONE", "%s game_min=%.2f real_s=%.1f" % [id, qa.game_min(), qa.real_s()])
	m.shot = "m_%02d_%s.png" % [milestones.size(), id]
	_shot_later.append(m.shot.get_basename())

var _shot_later: Array = []
var _tech_seen := 0

func _milestones() -> void:
	var c = main.sim.colony
	if c.produced[R.PLANKS] > 0: _mile("first_planks")
	if c.population() > Defs.START_COLONISTS: _mile("settler_1")
	if c.produced[R.BREAD] > 0: _mile("bread")
	if c.produced[R.CLOTH] > 0: _mile("cloth")
	if c.produced[R.IRON] > 0: _mile("first_iron")
	if c.produced[R.PARTS] > 0: _mile("first_parts")
	if not got.has("research"):
		for k in c.tech.points:
			if int(c.tech.points[k]) > 0:
				_mile("research")
				break
	if not got.has("stage3") and not c.tech.done.is_empty():
		_mile("stage3")
	if not got.has("power"):
		for n in c.power.networks:
			if int(n.get("supply", 0)) > 0:
				_mile("power")
				break
	for b in c.buildings:
		if not b.done:
			continue
		if b.kind == "house": _mile("house")
		if STAGE2_KINDS.has(b.kind): _mile("stage2")
		if b.kind == "machine_shop": _mile("first_machine")
	# Stage 2/3 markers (lane qa1-play): sim state, whoever caused it.
	if not got.has("first_road") and not c.roads.is_empty():
		_mile("first_road")
	if not got.has("first_rule"):
		if bool(c.auto_assign):
			_mile("first_rule")
		else:
			for b in c.buildings:
				if b.has("target") or b.has("restock") or b.has("prio"):
					_mile("first_rule")
					break
	if c.tech.done.size() > _tech_seen:
		_tech_seen = c.tech.done.size()
		for k in c.tech.done:
			_mile("tech_" + str(k))
	var tr = main.sim.get("trade")
	if tr != null:
		if not got.has("trade_contact") and not tr.met.is_empty(): _mile("trade_contact")
		if not got.has("first_caravan") and not tr.caravans.is_empty(): _mile("first_caravan")
		if not got.has("first_trade") and int(tr.trades) > 0: _mile("first_trade")
	if not got.has("charter") and c.get("econ") != null:
		_mile("charter")
	if not got.has("town_hall") and Charter.hall_done(c):
		_mile("town_hall")
	if not got.has("chartered") and Charter.chartered(c):
		_mile("chartered")
	while not _shot_later.is_empty():
		await qa.shot(_shot_later.pop_front())

## STUCK: no new milestone, no new production, no stock high, no new building or colonist for cfg.stuck game minutes.
## Returns true after 3 stuck windows in a row (the run ends).
var _stock_hi := 0
func _stuck_check() -> bool:
	var s = main.sim
	var c = s.colony
	var prod := 0
	for r in Defs.RES_COUNT:
		prod += int(c.produced[r])
	var tot: int = c.stock_total()
	var done := 0
	for b in c.buildings:
		done += int(b.done)
	var grew := tot > _stock_hi
	_stock_hi = maxi(_stock_hi, tot)
	var sig: int = prod + done * 100000 + c.population() * 10000000 + got.size() * 1000000000
	if sig != progress_sig or grew:
		progress_sig = sig
		progress_tick = s.tick
		if stuck_count > 0:
			qa.say("STATE", "progress again after %d stuck window(s)" % stuck_count)
		stuck_count = 0
		return false
	if s.tick - progress_tick >= int(float(cfg.stuck) * TPM):
		stuck_count += 1
		progress_tick = s.tick
		await _shot_anomaly("STUCK", "no milestone, production, stock high, building or colonist for %.0f game min (window %d): %s" % [
			float(cfg.stuck), stuck_count, p.end_state()], "HIGH")
		return stuck_count >= 3
	return false

func _anomaly(kind: String, msg: String, sev: String) -> Dictionary:
	var a := {"kind": kind, "msg": msg, "severity": sev, "game_min": snappedf(qa.game_min(), 0.01), "real_s": snappedf(real_base + qa.real_s(), 0.1), "shot": "", "chunk": chunk}
	anomalies.append(a)
	qa.say("ANOMALY", "[%s] %s: %s" % [sev, kind, msg])
	return a

func _shot_anomaly(kind: String, msg: String, sev: String) -> void:
	var a := _anomaly(kind, msg, sev)
	if anomalies.size() <= 60:
		a.shot = await qa.shot("a_%02d_%s" % [anomalies.size(), kind])

# --- Feature tour (once): menu bar, map, waypoints, command mode, orders, save & quit + reload -----------

func _tour_due() -> bool:
	var at := float(cfg.tour)
	if at == -1.0:
		return false
	if at < 0.0:
		return got.has("first_planks") and p.mode != "night" and not main.sim.shelter_call()
	return qa.game_min() >= at

func _tour() -> void:
	qa.say("TOUR", "start")
	await qa.release_all_keys()
	held_dir = Vector2i.ZERO
	gather_key = -1
	attack_id = 0
	await qa.esc_clear()
	var reg = main.menus
	# Menu bar: keys 1-9 (same key closes), then clicks on each slot.
	for i in 9:
		var unlocked: bool = reg.is_unlocked(i)
		await qa.tap(KEY_1 + i)
		await qa.frames(3)
		var open: bool = reg.is_open(i)
		var hint = qa.node("MenuHint")
		var building: bool = String(reg.hint(i)) == MenuRegistry.HINT_BUILDING   # sandbox: unlocked, no screen yet
		if building:
			qa.say("TOUR", "slot %d (%s): no screen in this build, hint '%s' shown %s" % [i + 1, reg.entry(i).id, reg.hint(i), hint != null])
		elif unlocked and not open and reg.entry(i).get("id") != "more":
			await _shot_anomaly("menubar", "key %d (%s) did not open" % [i + 1, reg.entry(i).id], "HIGH")
		elif not unlocked and open:
			_anomaly("menubar", "locked slot %d opened" % (i + 1), "HIGH")
		elif not unlocked and hint == null:
			_anomaly("menubar", "locked slot %d showed no hint" % (i + 1), "MED")
		await qa.shot("tour_menu%d_%s" % [i + 1, reg.entry(i).id])
		if open:
			await qa.tap(KEY_1 + i)
			if not await qa.until(func(): return not reg.is_open(i), 1.0):
				_anomaly("menubar", "key %d again did not close %s" % [i + 1, reg.entry(i).id], "HIGH")
		await qa.esc_clear()
	for i in 9:
		if not reg.is_unlocked(i) or reg.entry(i).id == "command" or String(reg.hint(i)) == MenuRegistry.HINT_BUILDING:
			continue
		var slot := qa.node("Menu%d" % (i + 1)) as Control
		var under: Control = qa.ui_at(qa.center_of(slot)) if slot != null else null
		await qa.click_menu_slot(i + 1)
		await qa.until(func(): return reg.is_open(i), 1.0)
		if not reg.is_open(i) and reg.entry(i).id != "more":
			await _shot_anomaly("menubar", "click on slot %d (%s) did not open (slot node %s at %s, control under its centre before the click: %s, modal %s)" % [
				i + 1, reg.entry(i).id, slot != null, qa.center_of(slot) if slot != null else Vector2(-1, -1),
				under.get_path() if under != null else "none", qa.modal()], "HIGH")
		if not await qa.esc_clear():
			_anomaly("modal", "Esc did not clear after slot %d" % (i + 1), "HIGH")
	# Map: M, drag pan, wheel zoom, C centre, Esc.
	await qa.tap(KEY_M)
	if await qa.until(func(): return main.map_view.visible, 1.0):
		var c := Vector2(root.get_visible_rect().size) * 0.5
		await qa.drag(c, c + Vector2(160, 90))
		await qa.wheel(c, true, 2)
		await qa.tap(KEY_C)
		await qa.shot("tour_map")
		await qa.tap(KEY_ESCAPE)
		if not await qa.until(func(): return not main.map_view.visible, 1.0):
			_anomaly("map", "Esc did not close the map", "HIGH")
	else:
		_anomaly("map", "M did not open the map", "HIGH")
	await qa.esc_clear()
	# Waypoints (B, lane mapfog): one at the hero, then deleted from the map (right click the pin, Delete, Yes).
	await _tour_waypoint()
	await qa.esc_clear()
	# Command mode (V, lane command): chop area (Z + drag), who takes it, its menu (High, Remove), K, V back.
	await _tour_command()
	await _tour_prep()
	# The hand (Q), a road from the Build picker, a building's automation rows, the Trade screen (7). Road and
	# Trade wait until the game allows them (roads researched + stone; a civ met), then run once (_tour_later).
	await _tour_hand_q()
	await _tour_road()
	await _tour_automation()
	await _tour_trade()
	await qa.esc_clear()
	# Orders: click a colonist, right-click a gatherable tile near it, Esc (Stop + clear).
	await _tour_orders()
	# Save & Quit to Title, then Play the same world again.
	await _tour_save_reload()
	qa.say("TOUR", "end")

func _tour_orders() -> void:
	var sel = main.selection
	if sel == null:
		qa.say("TOUR", "SKIP orders: no selection layer")
		return
	var s = main.sim
	var vr: Rect2 = root.get_visible_rect().grow(-40)
	for a in s.colony.agents:
		var sp: Vector2 = main.sub_to_screen(int(a.x), int(a.y)) if a.has("x") else Vector2(-1, -1)
		if not vr.has_point(sp) or qa.ui_at(sp) != null:
			continue
		await qa.click(sp, MOUSE_BUTTON_LEFT, true)   # Shift+click: selects even on a tree in reach
		await qa.frames(3)
		if sel.selected.is_empty():
			continue
		qa.say("TOUR", "selected colonist %s by click" % a.get("id"))
		await qa.shot("tour_selected")
		var ht: Vector2i = s.hero_tile()
		for r in range(2, 8):
			var done := false
			for oy in range(-r, r + 1):
				for ox in range(-r, r + 1):
					var t := Vector2i(posmod(ht.x + ox, Defs.WORLD_W), ht.y + oy)
					var tp: Vector2 = main.tile_to_screen(t)
					if Defs.GATHER.has(s.world.tile(t.x, t.y)) and vr.has_point(tp) and qa.ui_at(tp) == null and main.building_at(t) == 0:
						await qa.click(tp, MOUSE_BUTTON_RIGHT)
						qa.say("TOUR", "ordered the selection to gather %s" % t)
						done = true
						break
				if done:
					break
			if done:
				break
		await qa.wait(1.0)
		await qa.shot("tour_ordered")
		await qa.tap(KEY_ESCAPE)
		if not sel.selected.is_empty():
			_anomaly("orders", "Esc did not clear the selection", "MED")
		return
	qa.say("TOUR", "SKIP orders: no colonist clickable on screen (agents lack x/y or all under HUD)")

func _tour_save_reload() -> void:
	var t = main.title
	await qa.tap(KEY_ESCAPE)
	if not await qa.until(func(): return main.hud.menu_open(), 1.0):
		_anomaly("pause", "Esc did not open the pause menu", "HIGH")
		return
	await qa.shot("tour_pause")
	var ta: int = main.sim.tick
	await qa.wait(1.0)
	var tick0: int = main.sim.tick
	qa.say("TOUR", "pause menu open: %d ticks in 1 s (paused=%s)" % [tick0 - ta, main.sim.paused])
	if tick0 - ta > 3:
		await _shot_anomaly("pause", "the sim kept running for %d ticks with the pause menu open" % (tick0 - ta), "MED")
	var sq: Button = qa.button("Save & Quit to Title")
	if sq == null:
		_anomaly("pause", "no Save & Quit to Title button", "HIGH")
		await qa.esc_clear()
		return
	await qa.click(sq)
	if not await qa.until(func(): return t.visible, 5.0):
		_anomaly("save", "Save & Quit did not reach the title", "HIGH")
		return
	if not await qa.until(func(): return _singleplayer_button() != null, 5.0):
		_anomaly("save", "no Singleplayer button after Save & Quit", "HIGH")
		return
	await qa.click(_singleplayer_button())
	await qa.until(func(): return t.current_page() == "worlds", 3.0)
	var row := qa.node("World_" + world_id, t) as Control
	if row == null:
		_anomaly("save", "world row World_%s missing from the list" % world_id, "HIGH")
		return
	await qa.click(row)
	await qa.shot("tour_worlds")
	await qa.click(qa.node("PlaySelectedWorld", t))
	if not await qa.until(func(): return main.playing and not t.visible, 20.0):
		_anomaly("save", "Play Selected World did not load the world", "HIGH")
		return
	await qa.wait(0.5)
	_bind()
	var tick1: int = main.sim.tick
	await qa.wait(2.0)
	var moving: bool = main.sim.tick > tick1
	qa.say("TOUR", "reloaded: saved at tick %d, loaded at %d, %d ticks in 2 s, paused=%s" % [tick0, tick1, main.sim.tick - tick1, main.sim.paused])
	await qa.shot("tour_reloaded")
	if tick1 < tick0 - 5 or tick1 > tick0 + 90:
		_anomaly("save", "loaded tick %d differs from the save tick %d" % [tick1, tick0], "HIGH")
	if not moving:
		await _shot_anomaly("save", "the reloaded world is frozen (paused=%s); pressing P" % main.sim.paused, "HIGH")
		await qa.tap(KEY_P)
	else:
		_mile("save_reload_ok")
	await qa.esc_clear()
	await _setup_view()

# --- Automation rules through the building panel (ui/automation_panel.gd), lane qa1-play ---------------------

## A brain rule command carried out in the building panel: right click the building (or the map route), click
## +/- (target, restock), Low/Normal/High (priority) or the Auto-assign button until the sim holds the value.
func _rule(cmd: Dictionary) -> bool:
	var t := String(cmd.type)
	var b = _rules_building(false) if t == "auto_assign" else main.sim.colony.building(int(cmd.get("id", 0)))
	if b == null or not bool(b.done):
		return false
	var id: int = int(b.id)
	var panel: Control = main.hud_colony.panel
	if not await _use(id, func(): return panel.visible and main.selected_id == id, "rules"):
		return false
	await qa.wait(0.3)                 # the panel refreshes its rows 4x a second
	var ok := false
	if not _auto_shown():
		await _shot_anomaly("rules", "the %s panel shows no automation rows (for %s)" % [b.kind, t], "MED")
	else:
		match t:
			"set_priority": ok = await _ui_prio(b, int(cmd.get("value", 1)))
			"set_target": ok = await _ui_step(b, "target", int(cmd.get("n", 0)))
			"set_restock": ok = await _ui_step(b, "restock", int(cmd.get("n", 0)))
			"auto_assign": ok = await _ui_assign(bool(cmd.get("on", false)))
	if not got.has("panelshot_rules"):
		got["panelshot_rules"] = true
		await qa.shot("panel_rules_%s" % b.kind)
	await _close_with_esc(func(): return panel.visible, "the %s panel" % b.kind)
	return ok

func _auto_shown() -> bool:
	var auto = main.hud_colony.get("auto")
	return auto != null and (auto as Control).is_visible_in_tree()

## The done building nearest the hero whose panel shows automation rows (with an output when need_output).
func _rules_building(need_output: bool):
	var c = main.sim.colony
	var best = null
	var bd := 1 << 30
	for b in c.buildings:
		if not bool(b.done):
			continue
		if int(b.get("own", 0)) != 0:      # a family's own building: the automation panel is hidden there (polish-1210)
			continue
		var has_out: bool = Automation.output_res(c, b) >= 0
		if need_output and not has_out:
			continue
		if not has_out and int(Defs.bdef(b.kind).get("cap", 0)) <= 0 and Automation.inputs(b).is_empty():
			continue
		var d: int = main._dist(Vector2i(int(b.x), int(b.y)))
		if d < bd:
			bd = d
			best = b
	return best

func _ui_prio(b: Dictionary, v: int) -> bool:
	if Automation.prio(b) == v:
		return true
	var btn: Button = main.hud_colony.auto.prio_btns[v]
	if not btn.is_visible_in_tree() or btn.disabled:
		await _shot_anomaly("rules", "Priority %s on the %s panel is hidden or disabled (work_orders %s)" % [
			AutoPanel.PRIO_NAMES[v], b.kind, main.sim.colony.tech.rule_unlocked("work_orders")], "MED")
		return false
	await qa.click(btn)
	var ok: bool = await qa.until(func(): return Automation.prio(b) == v, 1.5)
	if not ok:
		await _shot_anomaly("rules", "click Priority %s on %s: prio stayed %d" % [AutoPanel.PRIO_NAMES[v], b.kind, Automation.prio(b)], "MED")
	return ok

## Clicks + / - on the target or restock row until the building's rule is n (restock 0 = auto counts from the
## recipe's default cap, as the panel does).
func _ui_step(b: Dictionary, rule: String, n: int) -> bool:
	var auto = main.hud_colony.auto
	for i in 16:
		var cur: int = int(b.get(rule, 0))
		if cur == n:
			return true
		var base: int = int(auto._default_cap(b)) if rule == "restock" and cur <= 0 else cur
		var up: bool = n > base or (n == base and cur <= 0)
		var btn: Button = auto.plus[rule] if up else auto.minus[rule]
		if not btn.is_visible_in_tree() or btn.disabled:
			await _shot_anomaly("rules", "%s on the %s row of %s is hidden or disabled (at %d, want %d)" % [
				"+" if up else "-", rule, b.kind, cur, n], "MED")
			return false
		await qa.click(btn)
		if not await qa.until(func(): return int(b.get(rule, 0)) != cur, 1.5):
			await _shot_anomaly("rules", "%s on the %s row of %s: stayed %d (want %d)" % ["+" if up else "-", rule, b.kind, cur, n], "MED")
			return false
	return int(b.get(rule, 0)) == n

func _ui_assign(on: bool) -> bool:
	var c = main.sim.colony
	if bool(c.auto_assign) == on:
		return true
	var btn: Button = main.hud_colony.auto.assign_btn
	if btn == null or not btn.is_visible_in_tree() or btn.disabled:
		await _shot_anomaly("rules", "the Auto-assign button is hidden or disabled (logistics %s)" % c.tech.rule_unlocked("logistics"), "MED")
		return false
	var hov: String = await _hovered_at(btn)
	await qa.click(btn)
	var ok: bool = await qa.until(func(): return bool(c.auto_assign) == on, 1.5)
	if not ok:
		# Diagnose, then one more click after moving away (a click eaten by something over it vs ignored by the game).
		var after1: bool = bool(c.auto_assign)
		var subs: int = root.get_embedded_subwindows().size()
		await qa.point(qa.center_of(btn) + Vector2(0, -120))
		await qa.wait(0.4)
		var hov2: String = await _hovered_at(btn)
		await qa.click(btn)
		var ok2: bool = await qa.until(func(): return bool(c.auto_assign) == on, 1.5)
		await _shot_anomaly("rules", "Auto-assign click: auto_assign stayed %s (button '%s' rect %s, hovered before the click %s, embedded subwindows %d); a second click (hovered %s) %s" % [
			after1, btn.text, qa.rect_of(btn), hov, subs, hov2, "worked" if ok2 else "did nothing either"], "MED")
		ok = ok2
	return ok

## Points at a control and returns the GUI-hovered control's path then (what a press there would hit).
func _hovered_at(ctl: Control) -> String:
	await qa.point(qa.center_of(ctl))
	await qa.frames(2)
	var h = root.call("gui_get_hovered_control") if root.has_method("gui_get_hovered_control") else null
	return str((h as Node).get_path()) if h is Node else "none"

# --- Tour steps added by lane qa1-play ----------------------------------------------------------------

## One tour step result: "TOUR PASS|FAIL|SKIP <step>: expected <x> got <y>", a tour_<step> shot, and on FAIL an
## anomaly (kind tour_<step>, severity sev) pointing at that shot.
func _tres(step: String, result: String, expected: String, got_s: String, sev := "MED", with_shot := true) -> void:
	var sh := ""
	if with_shot:
		sh = await qa.shot("tour_" + step)
	tour_res.append({"step": step, "result": result, "expected": expected, "got": got_s, "shot": sh,
		"game_min": snappedf(qa.game_min(), 0.01)})
	qa.say("TOUR", "%s %s: expected %s got %s" % [result, step, expected, got_s])
	if result == "FAIL":
		var a := _anomaly("tour_" + step, "expected %s got %s" % [expected, got_s], sev)
		a.shot = sh

func _pf(ok: bool) -> String:
	return "PASS" if ok else "FAIL"

## Before a tour step: nothing held, no screen open, command mode off.
func _tour_prep() -> void:
	await qa.release_all_keys()
	held_dir = Vector2i.ZERO
	gather_key = -1
	attack_id = 0
	if qa.cmd_on():
		await qa.cmd_set(false)
	await qa.esc_clear()

func _daytime() -> bool:
	return p.mode != "night" and not main.sim.shelter_call()

## The tour's late steps (road, trade): each once, when the game first allows it, by day. True when one ran.
func _tour_later() -> bool:
	var s = main.sim
	if road_state == "wait" and s.tick >= road_retry and _road_block() == "" and _daytime():
		qa.say("TOUR", "late step: road")
		await _tour_road()
		return true
	if trade_state == "wait" and s.get("trade") != null and s.trade.any_met() and _daytime():
		qa.say("TOUR", "late step: trade")
		await _tour_trade()
		return true
	return false

func _hero_screen() -> Vector2:
	return main.sub_to_screen(int(main.sim.hero_x), int(main.sim.hero_y))

## B at the hero -> a waypoint; then M, its pin, right click -> edit dialog -> Delete (asks: Yes) -> Yes.
func _tour_waypoint() -> void:
	if main.get("wp_dialog") == null or main.wp_dialog == null:
		await _tres("waypoint", "SKIP", "the B waypoint dialog", "main has no wp_dialog (lane mapfog not on this build)")
		return
	var s = main.sim
	var h: Vector2i = s.hero_tile()
	h.x = posmod(h.x, Defs.WORLD_W)
	var w: Dictionary = await qa.wp_create("QA camp")
	var at := Vector2i(int(w.get("x", -1)), int(w.get("y", -1)))
	await _tres("waypoint_new", _pf(not w.is_empty() and at == h and not qa.wp_open()),
		"B, 'QA camp' typed, Enter: a waypoint at the hero %s, dialog closed" % h,
		"waypoint %s at %s, dialog open %s" % [w.get("id", "none"), at, qa.wp_open()], "HIGH")
	if w.is_empty():
		await qa.esc_clear()
		return
	var id: int = int(w.get("id", 0))
	var sp = await qa.wp_map_point(id)
	if sp == null:
		await _tres("waypoint_delete", "FAIL", "the pin of waypoint %d on the map (M, C)" % id, "map hit test found no pin near its tile", "MED")
		await _close_map()
		return
	await qa.click(sp, MOUSE_BUTTON_RIGHT)
	var dlg = main.wp_dialog
	var edit: bool = await qa.until(func(): return dlg.is_open() and int(dlg.wp_id) == id, 1.5)
	if not edit:
		await _tres("waypoint_delete", "FAIL", "right click on the pin opens its edit dialog", "dialog open %s for id %s" % [dlg.is_open(), dlg.wp_id], "HIGH")
		await qa.esc_clear()
		return
	var del: Button = dlg.delete_btn
	var del_ok: bool = del != null and del.is_visible_in_tree()
	var asked := false
	var gone := false
	if del_ok:
		await qa.click(del)
		await qa.frames(3)
		asked = del.text.strip_edges() == "Yes" and dlg.is_open() and not s.explore.waypoint(id).is_empty()
		await qa.shot("tour_waypoint_confirm")
		await qa.click(del)
		gone = await qa.until(func(): return s.explore.waypoint(id).is_empty() and not dlg.is_open(), 2.0)
	await _tres("waypoint_delete", _pf(del_ok and asked and gone),
		"map right click on the pin: edit dialog; Delete asks (button 'Yes'), Yes deletes it and closes",
		"Delete button %s, asked %s, waypoint gone %s, dialog open %s" % [del_ok, asked, s.explore.waypoint(id).is_empty(), dlg.is_open()], "HIGH")
	await _close_map()

## V; Z + left drag over trees (qa.area_spot / area_drag); who takes the job; right click -> menu -> High (prio 2)
## -> Remove; K arms clear-all; V leaves and the camera glides back to the hero at the old zoom.
func _tour_command() -> void:
	if main.get("command") == null or main.command == null:
		await _tres("command", "SKIP", "command mode (V)", "main has no 'command' (lane command not on this build)")
		return
	var s = main.sim
	var vc: Vector2 = root.get_visible_rect().get_center()
	await qa.point(vc)                          # cursor off the screen edges: command mode pans at the edge
	await qa.frames(2)
	var z0: float = float(main.zoom)
	var off0: Vector2 = _hero_screen() - vc
	var on: bool = await qa.cmd_set(true)
	await _tres("cmd_enter", _pf(on and float(main.zoom) <= 0.51), "V: command mode on, zoomed out to <= 0.5",
		"active %s zoom %.2f (was %.2f)" % [qa.cmd_on(), float(main.zoom), z0], "HIGH")
	if not on:
		return
	var armed: bool = await qa.cmd_arm("chop")
	var spot: Array = qa.area_spot("chop", s.hero_tile(), 4, 4, 3, 28)
	if not armed or spot.is_empty():
		if not armed:
			await _tres("cmd_area", "FAIL", "Z arms the chop tool", "tool '%s'" % qa.cmd_tool(), "HIGH")
		else:
			await _tres("cmd_area", "SKIP", "a 4x4 rect with >= 3 trees, on screen, near the hero", "none within 28 tiles")
		await qa.cmd_set(false)
		return
	var a: Vector2i = spot[0]
	var b: Vector2i = spot[1]
	var aid: int = await qa.area_drag(a, b)
	var ar = s.orders.areas.get(aid)
	var rect_ok: bool = ar != null and int(ar.x) == a.x and int(ar.y) == a.y and int(ar.w) == 4 and int(ar.h) == 4 \
		and str(ar.get("kind", "")) == "chop" and int(ar.get("open", 0)) == 1
	await _tres("cmd_area", _pf(rect_ok), "Z + left drag %s..%s: an open chop area 4x4 at %s" % [a, b, a], _area_text(aid), "HIGH")
	if ar == null:
		await qa.cmd_set(false)
		return
	var w1: Dictionary = await _area_watch(aid, 15.0)
	if not s.orders.areas.has(aid):
		# Cleared and ended during the watch (many free workers): a fresh, bigger area for the menu steps.
		var old_id := aid
		aid = 0
		var re_armed: bool = await qa.cmd_arm("chop")
		var spot2: Array = qa.area_spot("chop", s.hero_tile(), 6, 6, 4, 28) if re_armed else []
		if not spot2.is_empty():
			aid = await qa.area_drag(spot2[0], spot2[1])
		qa.say("TOUR", "area %d was cleared during the watch; for the menu steps: %s" % [old_id, _area_text(aid)])
	await qa.cmd_arm("")                        # tool away: a right click on an area then opens its menu
	var mo := false
	if aid != 0:
		mo = await qa.open_area_menu(aid)
	if mo:
		await qa.shot("tour_cmd_area_menu")
	if aid == 0:
		await _tres("cmd_area_menu", "SKIP", "right click on the area: its menu opens", "the area was cleared during the watch and no second one could be marked")
	else:
		await _tres("cmd_area_menu", _pf(mo), "right click on the area: its menu opens", "menu open %s (area %d, tool '%s')" % [
			qa.area_menu_open(), aid, qa.cmd_tool()], "HIGH")
	var w2 := {}
	if mo:
		var hb: Button = qa.area_menu_button("High")
		var hi := false
		if hb != null:
			await qa.click(hb)
			hi = await qa.until(func(): return int(s.orders.areas.get(aid, {}).get("prio", 1)) == 2, 1.5)
		await _tres("cmd_area_high", _pf(hi and qa.area_menu_open(aid)), "High on the area menu: area prio 2, menu stays open",
			"High button %s, prio %s, menu open %s" % [hb != null, s.orders.areas.get(aid, {}).get("prio", "?"), qa.area_menu_open(aid)])
		if int(w1.people) == 0:
			w2 = await _area_watch(aid, 15.0)
	# Who took the job (open areas are picked by free workers: idle colonists, workers with nothing to do).
	var took: bool = int(w1.people) > 0 or int(w2.get("people", 0)) > 0
	# "Free" = no building job, can work, and no task at all or only wandering (hauling / building sites come first
	# in Colony._think_idle); a chop area also needs storage room for logs (Orders._room).
	var free_seen: int = maxi(int(w1.free_idle_max), int(w2.get("free_idle_max", 0)))
	var room_seen: bool = bool(w1.room) or bool(w2.get("room", false))
	var seen := "normal prio: %s | high prio: %s" % [_watch_text(w1), _watch_text(w2) if not w2.is_empty() else "not watched"]
	if took:
		await _tres("cmd_area_taken", "PASS", "colonists take the open chop area (members / free pickers / tasks on it)", seen)
	elif free_seen > 0 and room_seen:
		await _tres("cmd_area_taken", "FAIL", "free colonists (no job, no task or wandering) take the open chop area while storage has room for logs", seen, "MED")
	else:
		await _tres("cmd_area_taken", "SKIP", "colonists take the open chop area", "no free colonist with storage room for logs during the watch (free max %d, log room seen %s): %s" % [
			free_seen, room_seen, seen])
	var rb: Button = qa.area_menu_button("Remove") if aid != 0 and qa.area_menu_open(aid) else null
	if rb == null and aid != 0 and s.orders.areas.has(aid):
		if await qa.open_area_menu(aid):
			rb = qa.area_menu_button("Remove")
	var removed := false
	if rb != null:
		await qa.click(rb)
		removed = await qa.until(func(): return not s.orders.areas.has(aid), 1.5)
	await qa.frames(2)
	if aid == 0:
		await _tres("cmd_area_remove", "SKIP", "Remove on the area menu", "no area left to remove")
	else:
		await _tres("cmd_area_remove", _pf(removed and not qa.area_menu_open()), "Remove on the area menu: the area is gone, the menu closes",
		"Remove button %s, area still there %s, menu open %s" % [rb != null, s.orders.areas.has(aid), qa.area_menu_open()], "HIGH")
	var k_ok: bool = await qa.cmd_arm("clear")
	await _tres("cmd_tool_k", _pf(k_ok), "K arms the clear-all tool", "tool '%s'" % qa.cmd_tool())
	var off: bool = await qa.cmd_set(false)
	var off1: Vector2 = _hero_screen() - vc
	var tol: float = Defs.TILE_PX * float(main.zoom)
	var back: bool = off and absf(float(main.zoom) - z0) < 0.01 and off1.distance_to(off0) <= tol
	await _tres("cmd_leave", _pf(back), "V leaves; zoom back to %.2f, hero at its old screen offset %s (+-%.0f px)" % [z0, off0.round(), tol],
		"active %s zoom %.2f hero offset %s" % [qa.cmd_on(), float(main.zoom), off1.round()], "HIGH")
	# Run-1 T-2 recheck (lane qanight-play): command mode entered by CLICKING menu slot 2 leaves on ONE Esc.
	if not qa.cmd_on() and await qa.click_menu_slot(2) and await qa.until(func(): return qa.cmd_on(), 2.0):
		await qa.wait(0.4)
		await qa.hold_key(KEY_A, 0.5)
		await qa.tap(KEY_ESCAPE)
		var one: bool = await qa.until(func(): return not qa.cmd_on(), 1.5)
		var two := one
		if not one:
			await qa.shot("tour_cmd_slot2_after_esc1")
			await qa.tap(KEY_ESCAPE)
			two = await qa.until(func(): return not qa.cmd_on(), 1.5)
		await qa.wait(0.6)
		await _tres("cmd_slot2_esc", _pf(one), "menu slot 2 click enters command mode; ONE Esc leaves it (run-1 T-2)",
			"still on after 1 Esc: %s; after 2 Esc: %s" % [not one, not two], "MED", not one)
		if qa.cmd_on():
			await qa.cmd_set(false)
	else:
		await _tres("cmd_slot2_esc", "SKIP", "menu slot 2 click enters command mode", "slot 2 click did not turn command mode on (on=%s)" % qa.cmd_on(), "LOW", false)
	await qa.esc_clear()

## Watches area aid for game_s game seconds (real cap game_s + 5 s): the most people seen on it (members, free
## pickers heading there, colonists whose task is on it), tiles left, idle colonists.
func _area_watch(aid: int, game_s: float) -> Dictionary:
	var s = main.sim
	var o = s.orders
	var t0: int = s.tick
	var end_tick: int = t0 + int(game_s * 30.0)
	var real_end: float = qa.real_s() + game_s + 5.0
	var w := {"people": 0, "members": 0, "free": 0, "tasks": 0, "first_s": -1.0, "left0": -1, "left1": -1, "idle_max": 0,
		"free_idle_max": 0, "room": false, "jobless_tasks": {}, "game_s": 0.0, "gone": false}
	while s.tick < end_tick and qa.real_s() < real_end:
		var ar = o.areas.get(aid)
		if ar == null:
			w.gone = true
			break
		var m: int = ar.get("members", []).size()
		var f := 0
		for k in o.free:
			var fe = o.free[k]
			if fe is Dictionary and int(fe.get("area", 0)) == aid:
				f += 1
		var tk := 0
		for ag in s.colony.agents:
			var task = ag.get("task")
			if task is Dictionary and int(task.get("ar", 0)) == aid:
				tk += 1
		var left: int = ar.get("left", []).size()
		if int(w.left0) < 0:
			w.left0 = left
		w.left1 = left
		w.members = maxi(int(w.members), m)
		w.free = maxi(int(w.free), f)
		w.tasks = maxi(int(w.tasks), tk)
		var ppl: int = maxi(m, maxi(f, tk))
		w.people = maxi(int(w.people), ppl)
		if ppl > 0 and float(w.first_s) < 0.0:
			w.first_s = snappedf((s.tick - t0) / 30.0, 0.1)
		w.idle_max = maxi(int(w.idle_max), int(s.colony.idle_count()))
		if float(w.first_s) >= 0.0 and (s.tick - t0) / 30.0 >= float(w.first_s) + 2.0:
			break                               # seen; leave the area for the menu steps
		var fi := 0
		for ag in s.colony.agents:
			if int(ag.get("b", 0)) != 0 or not o.can_work(ag, s.colony):
				continue
			var task = ag.get("task")
			var kk: String = str(task.get("k", "")) if task is Dictionary else ""
			w.jobless_tasks[kk if kk != "" else "none"] = true
			if kk == "" or kk == "wander":
				fi += 1
		w.free_idle_max = maxi(int(w.free_idle_max), fi)
		if int(s.colony.room_for(R.LOGS)) > 0:
			w.room = true
		await qa.wait(0.2)
	w.game_s = snappedf((s.tick - t0) / 30.0, 0.1)
	return w

func _watch_text(w: Dictionary) -> String:
	return "%d on it (members %d, free %d, tasks %d) first after %.1f game s, tiles left %d -> %d, idle max %d (free %d, jobless tasks %s), log room %s, %.1f game s%s" % [
		int(w.people), int(w.members), int(w.free), int(w.tasks), float(w.first_s), int(w.left0), int(w.left1),
		int(w.idle_max), int(w.free_idle_max), (w.jobless_tasks as Dictionary).keys(), bool(w.room), float(w.game_s),
		" (area gone)" if bool(w.gone) else ""]

func _area_text(aid: int) -> String:
	var ar = main.sim.orders.areas.get(aid)
	if ar == null:
		return "no new area (areas now %s)" % [qa.area_ids()]
	return "area %d at (%s, %s) %sx%s kind %s open %s prio %s tiles %d" % [aid, ar.get("x"), ar.get("y"), ar.get("w"), ar.get("h"),
		ar.get("kind", "?"), ar.get("open", "?"), ar.get("prio", "?"), ar.get("left", []).size()]

## Build picker: pick an unlocked building (hand holds it), Q: hand empty, nothing placed, the recent strip keeps it.
func _tour_hand_q() -> void:
	if not await _open_build():
		await _tres("hand_q", "FAIL", "1 / E opens the Build picker", "it did not open", "HIGH")
		return
	var kind := ""
	for n in main.inventory.find_children("Tile_*", "", true, false):
		var k := String(n.name).substr(5)
		if k != "road" and (n as Control).is_visible_in_tree() and not main.inventory.is_locked(k):
			kind = k
			break
	if kind == "":
		await _tres("hand_q", "SKIP", "an unlocked building tile in the Build picker", "none found")
		await qa.esc_clear()
		return
	var tile := qa.node("Tile_" + kind, main.inventory) as Control
	await _show_tile(tile)
	await qa.click(tile)
	var held: bool = await qa.until(func(): return main.build_kind == kind and not main.inventory.is_open(), 1.5)
	var n0: int = main.sim.colony.buildings.size()
	await qa.point(root.get_visible_rect().get_center() + Vector2(0, -60))   # the ghost over the world
	await qa.frames(3)
	await qa.shot("tour_hand_held")
	await qa.tap(KEY_Q)
	var emptied: bool = await qa.until(func(): return main.build_kind == "", 1.0)
	var placed: bool = main.sim.colony.buildings.size() != n0
	var kept: bool = main.recent.has(kind)
	await _tres("hand_q", _pf(held and emptied and not placed and kept),
		"picker click holds %s; Q empties the hand, places nothing, the recent strip keeps it" % kind,
		"held %s, hand after Q '%s', buildings %d -> %d, in recent %s" % [held, main.build_kind, n0, main.sim.colony.buildings.size(), kept], "MED")
	if main.build_kind != "":
		await qa.esc_clear()

## Why no road can be laid now ("" = it can): roads researched and >= 4 stone (or cut stone).
func _road_block() -> String:
	var c = main.sim.colony
	if not c.tech.rule_unlocked("roads"):
		return "Roads not researched (tech 'roads')"
	if int(c.stock[R.STONE]) < 4 * Defs.ROAD_COST and int(c.stock[R.CUT_STONE]) < 4 * Defs.ROAD_COST:
		return "stone %d / cut stone %d (< %d)" % [int(c.stock[R.STONE]), int(c.stock[R.CUT_STONE]), 4 * Defs.ROAD_COST]
	return ""

## n tiles in a row (left to right or top to bottom) the road tool accepts, nearest the hero first, within `radius`
## tiles of it: [] if none. The caller walks the hero there.
func _road_run(n: int, radius: int) -> Array:
	var h: Vector2i = main.sim.hero_tile()
	for r in range(0, radius + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				for dv in [Vector2i(1, 0), Vector2i(0, 1)]:
					var d: Vector2i = dv
					var run: Array = []
					for i in n:
						var t := Vector2i(posmod(h.x + dx + d.x * i, Defs.WORLD_W), h.y + dy + d.y * i)
						if main.road_error(t) != "" or int(main.building_at(t)) != 0:
							break
						run.append(t)
					if run.size() == n:
						return run
	return []

## Why the road tool refuses the tiles around the hero (reason -> count, radius r): for the WAIT line.
func _road_reasons(r: int) -> Dictionary:
	var h: Vector2i = main.sim.hero_tile()
	var why := {}
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var e: String = main.road_error(Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy))
			why[e if e != "" else "ok"] = int(why.get(e if e != "" else "ok", 0)) + 1
	return why

## Build picker -> the road item -> right drag across 4 tiles (all paved, roads +4) -> left click on the last one
## (taken up) -> Q. Not possible yet: road_state "wait" and _tour_later runs it once it is.
func _tour_road() -> void:
	var why := _road_block()
	if why != "":
		if road_state == "":
			qa.say("TOUR", "WAIT road: %s; runs once roads can be laid" % why)
		road_state = "wait"
		return
	await _tour_prep()
	var run := _road_run(4, 24)
	var near := false
	if not run.is_empty():
		var mid: Vector2i = run[1]
		await _approach(mid, main.PLACE_REACH - 4, "road")
		await _set_dir(Vector2i.ZERO)
		await qa.frames(4)
		near = true
		for t in run:
			if int(main._dist(t)) > main.PLACE_REACH or qa.world_point(t) == null:
				near = false
	if not near:
		qa.say("TOUR", "WAIT road: %s near the hero %s (home %s; tile reasons within 8: %s); retry in 2 game min" % [
			"no 4 free road tiles in a row within 24 tiles" if run.is_empty() else "could not stand within reach of %s..%s with them on screen" % [run[0], run[3]],
			main.sim.hero_tile(), main.sim.colony.home, _road_reasons(8)])
		road_state = "wait"
		road_retry = main.sim.tick + 2 * TPM
		return
	road_state = "done"
	var c = main.sim.colony
	if not await _open_build():
		await _tres("road", "FAIL", "1 / E opens the Build picker", "it did not open", "HIGH")
		return
	var tile := qa.node("Tile_road", main.inventory) as Control
	if tile == null:
		await _tres("road", "FAIL", "a Tile_road item in the Build picker (roads researched)", "none", "HIGH")
		await qa.esc_clear()
		return
	await _show_tile(tile)
	await qa.click(tile)
	if not await qa.until(func(): return main.build_kind == "road" and not main.inventory.is_open(), 1.5):
		await _tres("road", "FAIL", "clicking Tile_road holds the road tool", "hand '%s', picker open %s" % [main.build_kind, main.inventory.is_open()], "HIGH")
		await qa.esc_clear()
		return
	var first: Vector2i = run[0]
	var last: Vector2i = run[run.size() - 1]
	var n0: int = c.roads.size()
	var st0: int = int(c.stock[R.STONE]) + int(c.stock[R.CUT_STONE])
	var sa: Vector2 = main.tile_to_screen(first)
	await qa.point(sa)
	await qa.frames(3)
	var err0: String = main.road_error(first)
	await qa.drag(sa, main.tile_to_screen(last), MOUSE_BUTTON_LEFT, 12)
	await qa.until(func(): return c.roads.size() >= n0 + run.size(), 2.0)
	var laid := 0
	for t in run:
		if c.is_road(int(t.x), int(t.y)):
			laid += 1
	await _tres("road", _pf(laid == run.size()), "road tool + left drag %s..%s: all %d tiles paved" % [first, last, run.size()],
		"paved %d (roads %d -> %d, stone+cut %d -> %d, ghost %s, road_error at the start '%s')" % [laid, n0, c.roads.size(), st0,
		int(c.stock[R.STONE]) + int(c.stock[R.CUT_STONE]), main.ghost_tile, err0], "HIGH")
	if c.is_road(last.x, last.y):
		await qa.click(main.tile_to_screen(last), MOUSE_BUTTON_RIGHT)
		var gone: bool = await qa.until(func(): return not c.is_road(last.x, last.y), 1.5)
		await _tres("road_remove", _pf(gone), "right click on a road with the road tool takes it up", "road at %s still there: %s" % [last, c.is_road(last.x, last.y)])
	await qa.tap(KEY_Q)
	if not await qa.until(func(): return main.build_kind == "", 1.0):
		_anomaly("hand", "Q did not empty the hand after the road (%s)" % main.build_kind, "MED")
		await qa.esc_clear()

## The nearest done building with an output: right click -> its panel -> each automation row (Priority, Stop at,
## Auto-assign). Locked = row hidden and one shared "Locked: research ..." line; unlocked = one click changes the rule in
## the sim, a second puts it back.
func _tour_automation() -> void:
	var b = _rules_building(true)
	if b == null:
		await _tres("automation", "SKIP", "a finished building with an output", "none built yet")
		return
	var id: int = int(b.id)
	var panel: Control = main.hud_colony.panel
	if not await _use(id, func(): return panel.visible and main.selected_id == id, "automation"):
		await _tres("automation", "FAIL", "right click opens the %s panel" % b.kind, "it did not open (anomaly above)", "HIGH")
		return
	await qa.wait(0.3)
	if not _auto_shown():
		await _tres("automation", "FAIL", "automation rows in the %s panel" % b.kind, "no visible AutomationPanel", "HIGH")
		await _close_with_esc(func(): return panel.visible, "the %s panel" % b.kind)
		return
	await qa.shot("tour_automation_panel")
	var ok := true
	var parts: Array = []
	for rule in ["prio", "target", "auto_assign"]:
		var r: Array = await _tour_rule(b, rule)
		ok = ok and bool(r[0])
		parts.append("%s: %s" % [rule, r[1]])
	await _tres("automation", _pf(ok), "%s panel: locked rows = row hidden + one 'Locked: research ...' line; unlocked = a click sets the rule, a second restores it" % b.kind,
		"; ".join(parts))
	await _close_with_esc(func(): return panel.visible, "the %s panel" % b.kind)

func _tour_rule(b: Dictionary, rule: String) -> Array:
	var c = main.sim.colony
	var auto = main.hud_colony.auto
	var row: Control = auto.rows[rule]
	var note: Label = auto.lock_notes[rule]
	var ctl: Control = null
	if rule == "auto_assign":
		ctl = auto.assign_btn
	elif rule == "prio":
		ctl = auto.prio_btns[2]
	else:
		ctl = auto.plus[rule]
	if not c.tech.rule_unlocked(Automation.RULE_TECH[rule]):
		var hidden: bool = not ctl.is_visible_in_tree()
		var row_hidden: bool = not row.is_visible_in_tree()
		var summary: Label = auto.lock_summary
		var tech_name: String = note.text.trim_prefix("Research ")
		var says: bool = (summary.is_visible_in_tree() and summary.text.contains("Locked: research")
			and (tech_name.is_empty() or summary.text.contains(tech_name)))
		return [hidden and row_hidden and says, "locked, control hidden %s, row hidden %s, summary '%s'" % [hidden, row_hidden, summary.text]]
	if not row.is_visible_in_tree():
		return [false, "unlocked but the row is hidden"]
	if rule == "prio":
		var p0: int = Automation.prio(b)
		var to: int = 0 if p0 == 2 else 2
		var p1: bool = await _ui_prio(b, to)
		var p2: bool = await _ui_prio(b, p0)
		return [p1 and p2, "%d -> %d -> %d" % [p0, to, Automation.prio(b)]]
	if rule == "target":
		var t0: int = int(b.get("target", 0))
		var up: int = AutoPanel.stepped("target", t0, 1, false)
		var u1: bool = await _ui_step(b, "target", up)
		var shown: String = (auto.values.target as Label).text
		var u2: bool = await _ui_step(b, "target", t0)
		return [u1 and u2 and shown.contains(str(up)), "%d -> %d (label '%s') -> %d" % [t0, up, shown, int(b.get("target", 0))]]
	var on0: bool = bool(c.auto_assign)
	var a1: bool = await _ui_assign(not on0)
	var a2: bool = await _ui_assign(on0)
	return [a1 and a2, "%s -> %s -> %s" % [on0, not on0, c.auto_assign]]

## 7 opens the Trade screen (panel inside the window; a civ card per contact, else the "not met" card), 7 closes
## it. Before any contact (slot locked) trade_state "wait": _tour_later runs it once sim.trade.any_met().
func _tour_trade() -> void:
	var tr = main.sim.get("trade")
	var ts = main.get("trade_screen")
	if tr == null or ts == null:
		trade_state = "done"
		await _tres("trade", "SKIP", "the Trade screen (7)", "no sim.trade / main.trade_screen on this build")
		return
	var reg = main.menus
	var i: int = reg.slot_of("trade")
	var met: bool = tr.any_met()
	var unlocked: bool = reg.is_unlocked(i)
	if not met and not unlocked:
		if trade_state == "":
			qa.say("TOUR", "WAIT trade: no civ met yet (slot %d locked: '%s'); runs once sim.trade.any_met()" % [i + 1, reg.hint(i)])
		trade_state = "wait"
		return
	trade_state = "done"
	await _tour_prep()
	if met and not unlocked:
		await _tres("trade", "FAIL", "slot %d unlocks after a contact (met %s)" % [i + 1, tr.met.keys()], "locked, hint '%s'" % reg.hint(i), "HIGH")
		return
	await qa.tap(KEY_1 + i)
	if not await qa.until(func(): return ts.is_open(), 1.5):
		await _tres("trade", "FAIL", "key %d opens the Trade screen" % (i + 1), "not open (met %s, slot unlocked %s)" % [met, unlocked], "HIGH")
		await qa.esc_clear()
		return
	await qa.wait(0.4)
	var vr: Rect2 = root.get_visible_rect()
	var pr := Rect2()
	if ts.get("panel") != null:
		pr = qa.rect_of(ts.panel)
	var inside: bool = pr.size.x > 0.0 and vr.encloses(pr)
	var cards: int = ts.civ_box.get_child_count() if ts.get("civ_box") != null else -1
	var empty_vis: bool = ts.get("empty_label") != null and (ts.empty_label as Control).is_visible_in_tree()
	var content_ok: bool = cards > 0 if met else empty_vis
	await _tres("trade", _pf(inside and content_ok), "key %d: Trade screen open, panel inside the window, %s" % [i + 1,
		"a civ card per contact (%d met)" % tr.met.size() if met else "the 'not met anyone yet' card (slot unlocked without a contact: sandbox)"],
		"panel %s in %s, civ_box children %d, empty card %s, met %d" % [pr, vr.size, cards, empty_vis, tr.met.size()], "MED")
	await qa.tap(KEY_1 + i)
	if not await qa.until(func(): return not ts.is_open(), 1.0):
		_anomaly("trade", "key %d again did not close the Trade screen" % (i + 1), "HIGH")
		await qa.esc_clear()

# --- Lane qa-play-1210: status rows + stage 4 (Town Hall, charter) ---------------------------------

var status_rows: Array = []
var _next_status := 0.0
var _next_snap := 0.0
var _alive := {}
var deaths := 0
var s4 := ""                 # "" working, "done"
var _s4_retry := 0           # tick of the next try after a failed place / open
var _s4_fails := 0
const S4_MAKER := {R.STONE: "quarry", R.CUT_STONE: "mason", R.PLANKS: "sawmill", R.LOGS: "woodcutter", R.CLOTH: "weaver"}

var _mil_last := 0

## A STATUS line every cfg.status game minutes: time of day, storm, hero, people, food, deaths, creatures, citizens, econ.
func _status() -> void:
	var gm: float = qa.game_min()
	if gm < _next_status:
		return
	_next_status = gm + float(cfg.status)
	var s = main.sim
	var c = s.colony
	var now := {}
	for a in c.agents:
		now[int(a.id)] = true
	var gone := 0
	for id in _alive:
		if not now.has(id):
			gone += 1
	# Recruits leave c.agents for the army (ui/army_screen "soldiers still count"): not deaths.
	var mil_n: int = c.mil.count() if c.get("mil") != null else 0
	gone = maxi(0, gone - maxi(0, mil_n - _mil_last))
	_mil_last = mil_n
	deaths += gone
	_alive = now
	var taskless := 0
	for a in c.agents:
		if int(a.b) == 0:
			taskless += 1
	var row := {"game_min": snappedf(gm, 0.1), "night": s.is_night(), "storm": int(s.storm_t) > 0, "hero_hp": int(s.hero_hp),
		"pop": c.population(), "idle": c.idle_count(), "no_building": taskless, "hunger": int(c.hunger),
		"food": c.food_stored(), "prod": c.productivity(), "gone": gone, "deaths": deaths,
		"creatures": (s.creatures.list as Array).size() if s.get("creatures") != null else -1,
		"buildings": c.buildings.size(), "techs": c.tech.done.size(),
		"logs": int(c.stock[R.LOGS]), "planks": int(c.stock[R.PLANKS]), "stone": int(c.stock[R.STONE])}
	if UiApi.on(s):
		row["families"] = UiApi.family_ids(s).size()
		row["approval"] = UiApi.approval(s)
		row["petitions"] = UiApi.petitions(s).size()
		row["shortage"] = str(UiApi.shortage(s)).left(160)
		var cr := UiApi.crew(s)          # lane cit-progress: the works crew and the player's public side
		row["crew"] = "%d/%d@%d" % [int(cr.get("hired", 0)), int(cr.get("slots", 0)), int(cr.get("pay", 0))]
		row["pub_sites"] = UiApi.public_sites(s).size()
		var pw := 0
		var pcap := 0
		for b in c.buildings:
			if b.done and int(b.get("own", 0)) == 0:
				pw += int(b.workers)
				pcap += int(Defs.bdef(b.kind).get("cap", 0))
		row["pub_workers"] = "%d/%d" % [pw, pcap]
	row["chartered"] = Charter.chartered(c)
	if Charter.chartered(c):
		row["econ"] = str(c.econ.snapshot().get("ind", {})).left(300)
	status_rows.append(row)
	qa.say("STATUS", str(row))

## Lane play-1216: --charter_assist. Once, at that game minute, if no Town Hall stands: unlock Civics (the hall's
## node) and top the store up to the hall's cost (a citizens world: the public share too). Logged ASSIST.
func _charter_assist() -> void:
	var at := float(cfg.charter_assist)
	if at < 0.0 or s4_force or qa.game_min() < at:
		return
	var c = main.sim.colony
	s4_force = true
	if Charter.hall(c) != null:
		return
	var added := []
	for n in TechDefs.NODES:
		if (n.kinds as Array).has("town_hall") and not c.tech.unlocked(String(n.id)):
			c.tech.done[String(n.id)] = true
			added.append(String(n.id))
	var cost: Array = Defs.bdef("town_hall").cost
	var cz = c.get("cit")
	var gave := []
	for r in mini(cost.size(), Defs.RES_COUNT):
		var have: int = int(c.stock[r]) if cz == null else int(cz.public_stock(r))
		var need: int = int(cost[r]) + 5 - have
		if int(cost[r]) > 0 and need > 0:
			c.stock[r] = int(c.stock[r]) + need
			if cz != null:
				cz.pub[r] = int(cz.pub[r]) + need
			gave.append("%s +%d" % [Defs.RES_NAMES[r], need])
	assists["charter_assist"] = int(assists.get("charter_assist", 0)) + 1
	qa.say("ASSIST", "charter_assist at %.1f: unlocked %s, gave %s (no Town Hall yet; %d techs)" % [qa.game_min(), added, gave, c.tech.done.size()])

## Stage 4 by real input: once civics is in and the stage 3 plan is placed, staff makers for the Town Hall's cost,
## place it (Build picker), and when it is done open its panel and sign the charter (Sign, then Sign it). Then the
## economy window (G) gets a shot. Lane econ-tab-fix: a citizens world signs too (charter-handover); there G opens the
## Government screen and _s4_cit_tour() clicks every Government tab and every Economy-window tab with a check each.
func _stage4() -> void:
	if int(cfg.stage4) != 1 or s4 == "done" or main.sim.tick < _s4_retry:
		return
	var c = main.sim.colony
	var hall = Charter.hall(c)
	if hall == null:
		if not c.tech.kind_unlocked("town_hall"):
			return
		for e in S3P.PLAN3:
			if not p.ids3.has(e[0]) and not got.has("first_parts") and not s4_force:
				return
		var cost: Array = Defs.bdef("town_hall").cost
		var short := {}
		for r in Defs.RES_COUNT:
			if int(c.stock[r]) < int(cost[r]):
				short[r] = int(cost[r]) - int(c.stock[r])
		if not short.is_empty():
			for r in short:
				if not S4_MAKER.has(r) or c.idle_count() < 1:
					continue
				for b in c.buildings:
					if b.done and b.kind == String(S4_MAKER[r]) and int(b.workers) == 0:
						_extra("s4_staff_" + b.kind, "Town Hall is %d %s short: staff the %s %d" % [short[r], Defs.RES_NAMES[r], b.kind, b.id])
						await _act("workers", await _workers(int(b.id), 1), Commands.set_workers(main.sim.tick, int(b.id), 1))
						break
			_extra("s4_wait", "Town Hall waits for goods: short %s" % [short])
			_s4_retry = main.sim.tick + TPM
			return
		var spot: Vector2i = p._spot3("town_hall", c.home)
		if spot.x < 0:
			_anomaly("stage4", "no free 3x3 spot for the Town Hall near home", "MED")
			s4 = "done"
			return
		_extra("s4_place", "place the Town Hall at %s (civics in, %d techs)" % [spot, c.tech.done.size()])
		var ok: bool = await _place("town_hall", spot.x, spot.y)
		_count("place_town_hall", ok)
		if not ok:
			_s4_fails += 1
			_s4_retry = main.sim.tick + 2 * TPM
			if _s4_fails >= 4:
				_anomaly("stage4", "placing the Town Hall failed 4 times", "HIGH")
				s4 = "done"
		return
	if not bool(hall.done):
		return
	var panel: Control = main.hud_colony.panel
	var hid := int(hall.id)
	if not await _use(hid, func(): return panel.visible and main.selected_id == hid, "town_hall"):
		_s4_fails += 1
		_s4_retry = main.sim.tick + TPM
		if _s4_fails >= 6:
			_anomaly("stage4", "could not open the Town Hall panel", "HIGH")
			s4 = "done"
		return
	await qa.wait(0.5)
	await qa.shot("panel_town_hall")
	var info := qa.node("CharterInfo", panel) as Label
	var sign := qa.node("SignCharter", panel) as Button
	var info_t: String = info.text if info != null else "<no CharterInfo>"
	var can: bool = sign != null and sign.is_visible_in_tree() and not sign.disabled
	qa.say("STATE", "Town Hall panel: sign usable %s info '%s' refusal '%s'" % [can, info_t, Charter.refusal(c)])
	if not can:
		await _tres("charter", "FAIL", "a usable 'Sign the town charter' button on the done Town Hall", "sign usable %s, info '%s'" % [can, info_t], "HIGH")
	else:
		await qa.click(sign)
		await qa.wait(0.4)
		await qa.shot("charter_confirm")
		var yes := qa.node("ConfirmCharter", panel) as Button
		v2.charter_pre()
		if yes != null and yes.is_visible_in_tree():
			await qa.click(yes)
		var signed: bool = await qa.until(func(): return Charter.chartered(main.sim.colony), 8.0)
		if signed:
			await v2.charter_post()
		await qa.shot("charter_signed")
		await _tres("charter", "PASS" if signed else "FAIL", "Sign, then Sign it: the colony is chartered",
			"chartered %s, confirm shown %s" % [signed, yes != null and yes.is_visible_in_tree()], "HIGH")
	await qa.esc_clear()
	if Charter.citizens_world(main.sim.colony) and main.cit_ui != null:
		await _s4_cit_tour()
		s4 = "done"
		return
	await qa.tap(KEY_G)
	await qa.wait(0.8)
	await qa.shot("economy_window")
	qa.say("STATE", "G: econ_screen open %s modal %s" % [main.econ_screen.is_open(), qa.modal()])
	await qa.esc_clear()
	s4 = "done"

## Lane econ-tab-fix: a chartered citizens world. G opens Government; click each of its tabs (a shot + TOUR check
## each; Economy must show "Open the Economy window"), click that button, then each Economy-window tab likewise.
func _s4_cit_tour() -> void:
	var g = main.cit_ui.gov
	var chartered: bool = Charter.chartered(main.sim.colony)
	qa.say("STATUS", "s4 citizens tour: chartered %s econ_chartered %s" % [chartered, main.econ_chartered()])
	await qa.tap(KEY_G)
	await qa.wait(0.8)
	await _tres("s4_gov_open", _pf(g.is_open()), "G opens the Government screen in a citizens world",
		"gov open %s, econ_screen open %s" % [g.is_open(), main.econ_screen.is_open()], "HIGH")
	if not g.is_open():
		await qa.esc_clear()
		return
	for t in GovScreen.TABS:
		var id := String(t[0])
		await qa.click(g.tab_buttons[id])
		await qa.wait(0.6)
		var ok: bool = g.current == id and (g.pages[id] as Control).is_visible_in_tree()
		var got := "current '%s', page shown %s" % [g.current, (g.pages[id] as Control).is_visible_in_tree()]
		var want := "the %s tab shows" % t[1]
		var sev := "MED"
		if id == "economy":
			var btn: bool = g.econ_open_button.is_visible_in_tree()
			ok = ok and (btn or not chartered)
			got += ", note '%s', Open the Economy window visible %s" % [g.econ_note.text.replace("\n", " "), btn]
			want = "the Economy tab with a visible 'Open the Economy window' after the charter"
			sev = "HIGH"
		qa.say("STATUS", "s4 gov tab %s: %s" % [id, got])
		await _tres("s4_gov_" + id, _pf(ok), want, got, sev)
	if not g.econ_open_button.is_visible_in_tree():
		await qa.esc_clear()
		return
	await qa.click(g.econ_open_button)
	await qa.wait(0.8)
	var es = main.econ_screen
	await _tres("s4_econ_open", _pf(es.is_open() and not g.is_open()), "Open the Economy window opens it (Government closes)",
		"econ_screen open %s, gov open %s" % [es.is_open(), g.is_open()], "HIGH")
	if not es.is_open():
		await qa.esc_clear()
		return
	for pg in EconScreen.PAGES:
		var pid := String(pg[0])
		var b: Button = es.tab_buttons[pid]
		var off: bool = b.disabled
		# v0.2.1: Prices, Businesses, Exchange and Officials show only once they apply (econ_ui.gd tab_has_content).
		# A hidden tab passes only when the snapshot says it does not apply yet; it is never clicked.
		if pid in EconScreen.EUI.CONTENT_TABS:
			var applies: bool = bool(es._snap.get("chartered", false)) and es.source.layer_running(pid) \
				and EconScreen.EUI.tab_has_content(es._snap, pid)
			var shown: bool = b.is_visible_in_tree()
			await _tres("s4_econ_tab_" + pid, _pf(shown == applies), "the %s tab shows only when it applies" % pg[1],
				"shown %s, applies %s" % [shown, applies])
			if not shown:
				qa.say("STATUS", "s4 econ tab %s: hidden (applies %s)" % [pid, applies])
				continue
		await qa.click(b)
		await qa.wait(0.6)
		var ok2: bool = es.current == pid or off
		var got2 := "current '%s'%s" % [es.current, " (tab disabled: %s)" % b.tooltip_text if off else ""]
		qa.say("STATUS", "s4 econ tab %s: %s" % [pid, got2])
		await _tres("s4_econ_" + pid, _pf(ok2), "the %s page shows (or its tab is disabled)" % pg[1], got2)
	await qa.esc_clear()
