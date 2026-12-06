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
## Anything else (automation targets / restock / priority / auto-assign) is passed to the sim unchanged and logged
## as "ASSIST <type>" (counted in the summary): those panels are not driven yet.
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
## first_machine (a machine shop built), first_parts, save_reload_ok.

const QALib = preload("res://tools/qa/qa_lib.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const S3P = preload("res://tests/test_stage3_pacing.gd")
const TB = preload("res://tests/test_balance.gd")
const R = Defs.Res
const TPM := 1800                       # ticks per game minute
const STAGE2_KINDS := ["house", "farm", "mill", "ranch", "mason", "bakery", "weaver", "research_hut"]

var qa
var main
var p                                    # S3Player (brain)
var cfg := {"seed": 7, "diff": "chill", "name": "", "minutes": 60.0, "real": 50.0, "stop": "none", "speed": 2,
	"zoom": 1.0, "ff": 1, "tour": -2.0, "stuck": 6.0, "out": "user://qa_play"}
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
var end_reason := ""
var start_tick := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			var k: String = kv[0]
			if cfg.has(k):
				cfg[k] = type_convert(kv[1], typeof(cfg[k])) if typeof(cfg[k]) != TYPE_STRING else kv[1]
	if String(cfg.name) == "":
		cfg.name = "QA s%d %s" % [cfg.seed, cfg.diff]
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QALib.new(self, String(cfg.out))
	qa.main = main
	_run.call_deferred()

# --- Flow ----------------------------------------------------------------------------------

func _run() -> void:
	qa.say("STATE", "config %s window %s display %s" % [cfg, root.get_visible_rect().size, DisplayServer.get_name()])
	await qa.wait(2.0)
	if not await _title_new_world():
		await _end("title flow failed")
		return
	start_tick = main.sim.tick
	_mile("world_created")
	await _setup_view()
	p = S3P.S3Player.new(int(cfg.seed), _diff_index())
	_bind()
	await _play()

func _end(why: String) -> void:
	end_reason = why
	await qa.release_all_keys()
	await qa.shot("end")
	var c = main.sim.colony if main.get("sim") != null else null
	var es := ""
	if p != null and c != null:
		es = p.end_state()
	var played: int = (main.sim.tick - start_tick) if c != null else 0
	var summary := {"config": cfg, "end_reason": why, "game_min": qa.game_min(), "real_s": qa.real_s(),
		"milestones": milestones, "anomalies": anomalies, "assists": assists, "actions": acts,
		"ff_ticks": ff_ticks, "played_ticks": played, "ff_share": (float(ff_ticks) / played) if played > 0 else 0.0,
		"ff_uses": ff_uses.slice(0, 200), "cursor_fallbacks": qa.cursor_fallbacks, "end_state": es,
		"pop": c.population() if c != null else 0, "shots": qa.shots}
	qa.save_json("play.json", summary)
	var ms: Array = []
	for m in milestones:
		ms.append("%s@%.1f" % [m.id, m.game_min])
	qa.say("PLAY END", "reason=%s game_min=%.1f real_s=%.0f milestones=[%s] anomalies=%d assists=%s ff_share=%.2f cursor_fallbacks=%d" % [
		why, qa.game_min(), qa.real_s(), " ".join(ms), anomalies.size(), assists, summary.ff_share, qa.cursor_fallbacks])
	qa.say("STATE", "end_state %s" % es)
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
	await qa.fill(qa.node("Seed", t), str(cfg.seed))
	await qa.click(qa.node("Diff_" + Defs.DIFFICULTY_NAMES[_diff_index()], t))
	await qa.shot("create_form")
	var name_ok: bool = (qa.node("WorldName", t) as LineEdit).text == String(cfg.name)
	var seed_ok: bool = (qa.node("Seed", t) as LineEdit).text == str(cfg.seed)
	if not name_ok or not seed_ok:
		_anomaly("title", "typing into the form failed: name '%s' seed '%s'" % [
			(qa.node("WorldName", t) as LineEdit).text, (qa.node("Seed", t) as LineEdit).text], "HIGH")
	await qa.click(qa.node("Create", t))
	if not await qa.until(func(): return main.playing and not t.visible and main.get("sim") != null, 20.0):
		_anomaly("title", "Create did not start a game", "HIGH")
		return false
	await qa.wait(1.0)
	var ws: Array = main.world_store.list_worlds()
	world_id = String(ws[0].id) if not ws.is_empty() else ""
	qa.say("STATE", "world %s seed %d difficulty %d planet %s" % [world_id, int(main.sim.get("seed")) if main.sim.get("seed") != null else int(cfg.seed),
		main.sim.difficulty if main.sim.get("difficulty") != null else -1, main.planet_name])
	return true

## The home design's Singleplayer button (by text, any case; else by node name), or null.
func _singleplayer_button() -> Control:
	var b = qa.button("Singleplayer")
	if b == null:
		b = qa.button("singleplayer", null, true)
	if b == null:
		b = qa.node("Singleplayer")
	return b as Control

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
		if String(cfg.stop) != "none" and got.has(String(cfg.stop)):
			await _end("reached " + String(cfg.stop))
			return
		if await _stuck_check():
			await _end("STUCK")
			return
		if not tour_done and _tour_due():
			tour_done = true
			await _tour()
			continue
		if qa.modal():
			_anomaly("modal", "a modal screen is open between actions; Esc", "MED")
			await qa.esc_clear()
		if s.tick - last_think >= TB.THINK_TICKS:
			last_think = s.tick - (s.tick % TB.THINK_TICKS)
			await _brain(p._think)
		await _brain(p._hero)
		await _steer()
		await _hold_upkeep()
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
		"research": await _act("research", await _research(String(c.get("id", "")), false), c)
		"research_queue":
			if String(c.get("op", "add")) == "add":
				await _act("research_queue", await _research(String(c.get("id", "")), true), c)
			else:
				_assist(c)
		"cancel": await _act("cancel", await _cancel(int(c.id)), c)
		"deconstruct": await _act("deconstruct", await _deconstruct(int(c.id)), c)
		"attack": await _attack(bool(c.on), int(c.get("id", 0)))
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
	var use_e: bool = int(acts.get("place", [0, 0])[0]) % 2 == 1   # alternate 1 and E
	await qa.tap(KEY_E if use_e else KEY_1)
	if not await qa.until(func(): return main.inventory.is_open(), 1.5):
		_anomaly("build", "%s did not open the Build picker" % ("E" if use_e else "1"), "HIGH")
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
	if not await qa.until(func(): return main.build_kind == kind and not main.inventory.is_open(), 1.5):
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
	await qa.click(pos, MOUSE_BUTTON_RIGHT)
	var ok: bool = await qa.until(func(): return _building_at_xy(kind, x, y) != null, 2.0)
	if not ok:
		await _shot_anomaly("place", "right click%s placed nothing: %s at %s ghost_ok=%s err='%s' buildings %d->%d" % [
			" on the map" if via_map else "", kind, target, main.ghost_ok, s.placement_error(kind, x, y), n0, s.colony.buildings.size()], "HIGH")
	elif via_map:
		_count("place_from_map", true)
	await _close_map()
	await qa.tap(KEY_Q)
	if main.build_kind != "":
		_anomaly("hand", "Q did not empty the hand (%s)" % main.build_kind, "MED")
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
	if not await _approach(Vector2i(int(b.x), int(b.y)), main.PLACE_REACH - 3, what):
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
	var panel: Control = main.hud_colony.panel
	if not await _use(id, func(): return panel.visible and main.selected_id == id, "workers"):
		return false
	var tries := 0
	while int(b.workers) != n and tries < 12:
		tries += 1
		var want_plus: bool = n > int(b.workers)
		var btn: Button = qa.button("+" if want_plus else "-", panel)
		if btn == null:
			_anomaly("workers", "no %s button in the %s panel" % ["+" if want_plus else "-", b.kind], "HIGH")
			break
		var w0: int = int(b.workers)
		await qa.click(btn)
		if not await qa.until(func(): return int(b.workers) != w0, 1.0):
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
	if card == null:
		_anomaly("research", "no tech card Card_%s" % id, "MED")
	else:
		await qa.click(card, MOUSE_BUTTON_LEFT, queue)
		ok = await qa.until(func(): return tech.current == id or tech.queue.has(id) or tech.unlocked(id), 1.5)
		if not ok:
			await _shot_anomaly("research", "%sclick on %s: current '%s' queue %s" % ["shift+" if queue else "", id, tech.current, tech.queue], "MED")
	if not got.has("tech_screen_shot"):
		got["tech_screen_shot"] = true
		await qa.shot("tech_screen")
	await qa.tap(KEY_R)
	if not await qa.until(func(): return not ts.is_open(), 1.0):
		_anomaly("modal", "R did not close the tech screen", "HIGH")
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
	var m := {"id": id, "game_min": snappedf(qa.game_min(), 0.01), "real_s": snappedf(qa.real_s(), 0.1), "shot": ""}
	milestones.append(m)
	qa.say("MILESTONE", "%s game_min=%.2f real_s=%.1f" % [id, qa.game_min(), qa.real_s()])
	m.shot = "m_%02d_%s.png" % [milestones.size(), id]
	_shot_later.append(m.shot.get_basename())

var _shot_later: Array = []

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
	var a := {"kind": kind, "msg": msg, "severity": sev, "game_min": snappedf(qa.game_min(), 0.01), "real_s": snappedf(qa.real_s(), 0.1), "shot": ""}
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
		if unlocked and not open and reg.entry(i).get("id") != "more":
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
		if not reg.is_unlocked(i) or reg.entry(i).id == "command":
			continue
		await qa.click_menu_slot(i + 1)
		await qa.frames(3)
		if not reg.is_open(i) and reg.entry(i).id != "more":
			_anomaly("menubar", "click on slot %d (%s) did not open" % [i + 1, reg.entry(i).id], "HIGH")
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
	# Waypoints (B, lane mapfog) and command mode (V, lane command): only if this build has them.
	var nodes0: int = root.get_child_count(true) + main.get_child_count(true)
	await qa.tap(KEY_B)
	await qa.frames(4)
	var le: LineEdit = null
	for n in root.find_children("*", "LineEdit", true, false):
		if (n as LineEdit).is_visible_in_tree() and (n as LineEdit).has_focus():
			le = n
	if le != null:
		await qa.type_text("QA camp")
		await qa.tap(KEY_ENTER)
		await qa.shot("tour_waypoint")
		qa.say("TOUR", "waypoint dialog typed + Enter")
	else:
		qa.say("TOUR", "SKIP waypoints: B opened no dialog on this build (lane mapfog not merged?)")
	await qa.esc_clear()
	if main.get("command") != null and main.command != null:
		await qa.tap(KEY_V)
		await qa.frames(4)
		await qa.tap(KEY_Z)
		var c2 := Vector2(root.get_visible_rect().size) * 0.5
		await qa.drag(c2 - Vector2(60, 40), c2 + Vector2(60, 40))
		await qa.shot("tour_command")
		await qa.tap(KEY_V)
		qa.say("TOUR", "command mode V + Z drag done")
	else:
		qa.say("TOUR", "SKIP command mode: main has no 'command' (lane command not merged into this build)")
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
