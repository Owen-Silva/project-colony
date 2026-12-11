extends SceneTree
## Lane v020-qa: the v0.2.0 release QA playthrough in the real game (main.tscn), real input wherever a player has it.
## One part per run (--part=city|world); tools/qa/cloud_v020_play.sh runs both at 1920x1080 into qa_out/v020/<part>/.
##
## city: a citizens world made on the title Create form -> while the landing laws card holds the sim, the Developed
##   city's steps 1-6 build an UNSIGNED town (ASSIST: sim/dev_city.gd helpers; 120 families) -> laws tile clicked ->
##   the Town Hall right-clicked, Sign + Sign it clicked (money appears) -> the economy run hour by hour (ASSIST:
##   Econ.hour, the code the game runs) -> G, Government Economy tab, "Open the Economy window", Businesses tab
##   (wages / payroll / profit) -> Exchange tab BEFORE (closed) -> econ days until the exchange opens -> Exchange
##   AFTER (listings, P/E, dividends, government stakes, price charts) -> army by input (key 8: Recruit, a squad,
##   Form line, Select + right-click move, Defences Place palisade drag) -> a bandit raid (ASSIST: raids.add_camp +
##   _launch) -> clean marketing frames (F1 hides the HUD): the town, the squad in line by the walls.
## world: title (version label) -> a new world -> goal cards (strip, Choose, checklist) -> biomes near home, fog at
##   several zooms + the map -> the hero walks into water (swimming, breath bar) -> a clean coast frame.
##
## Output lines: "V020 PASS|FAIL|INFO <item>: <detail>", "BUG <sev> <what> | shot <png>", last "V020 END part=..
## pass=N fail=N bugs=N". ASSIST lines name every state set directly. Judge by V020 END plus SCRIPT ERROR count.

const QALib = preload("res://tools/qa/qa_lib.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Charter = preload("res://sim/charter.gd")
const DevCity = preload("res://sim/dev_city.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Families = preload("res://sim/families.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Raids = preload("res://sim/army/raids.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")

var cfg := {"part": "city", "seed": 4242, "out": "qa_out/v020", "real": 40, "families": 120, "after": 12}
var main
var qa
var passes := 0
var fails := 0
var bugs: Array = []
var last_shot := ""
var want_stock: Array = []
var t_start := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			if cfg.has(kv[0]):
				cfg[kv[0]] = type_convert(kv[1], typeof(cfg[kv[0]])) if typeof(cfg[kv[0]]) != TYPE_STRING else kv[1]
	var out := String(cfg.out).path_join(String(cfg.part))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QALib.new(self, out)
	qa.main = main
	t_start = Time.get_ticks_msec()
	_run.call_deferred()

# --- Results ------------------------------------------------------------------------------------------------------

func _res(item: String, ok: bool, detail: String) -> void:
	if ok:
		passes += 1
	else:
		fails += 1
	print("V020 %s %s: %s" % ["PASS" if ok else "FAIL", item, detail])

func _info(item: String, detail: String) -> void:
	print("V020 INFO %s: %s" % [item, detail])

func _assist(what: String) -> void:
	print("ASSIST %s" % what)

func _bug(sev: String, what: String, shot := "") -> void:
	bugs.append({"sev": sev, "what": what, "shot": shot if shot != "" else last_shot})
	print("BUG %s %s | shot %s" % [sev, what, shot if shot != "" else last_shot])

func _shot(name: String) -> String:
	last_shot = await qa.shot(name)
	return last_shot

func _over_time() -> bool:
	return Time.get_ticks_msec() - t_start > int(cfg.real) * 60000

func _end() -> void:
	qa.save_json("bugs.json", bugs)
	print("V020 END part=%s pass=%d fail=%d bugs=%d shots=%d real=%.0fs" % [cfg.part, passes, fails, bugs.size(),
		qa.shots.size(), (Time.get_ticks_msec() - t_start) / 1000.0])
	quit(0)

func _run() -> void:
	await qa.wait(2.0)
	if String(cfg.part) == "world":
		await _part_world()
	else:
		await _part_city()
	await _end()

# --- Shared helpers -------------------------------------------------------------------------------------------------

## Title -> Singleplayer -> Create New World -> form (name, seed, Chill, Citizens) -> Create. True once playing.
func _new_world(wname: String, wseed: int, citizens: bool) -> bool:
	var t = main.title
	if not await qa.until(func(): return t.visible, 10.0):
		_res("title_visible", false, "title not visible")
		return false
	await qa.until(func(): return _sp_button() != null, 8.0)
	var sp := _sp_button()
	if sp == null:
		_res("title_singleplayer", false, "no Singleplayer button")
		return false
	await qa.click(sp)
	if not await qa.until(func(): return t.current_page() == "worlds", 3.0):
		_res("title_worlds", false, "page %s" % t.current_page())
		return false
	await qa.click(qa.node("CreateNewWorld", t))
	if not await qa.until(func(): return t.current_page() == "create", 3.0):
		_res("title_create", false, "page %s" % t.current_page())
		return false
	await qa.fill(qa.node("WorldName", t), wname)
	await qa.fill(qa.node("Seed", t), str(wseed))
	await qa.click(qa.node("Diff_" + Defs.DIFFICULTY_NAMES[1], t))
	var cb := qa.node("Citizens", t) as Button
	if cb != null and bool(t.citizens_on()) != citizens:
		await qa.click(cb)
		await qa.wait(0.3)
	_info("create_form", "citizens_on %s (want %s) difficulty %s" % [t.citizens_on(), citizens, Defs.DIFFICULTY_NAMES[1]])
	await _shot("create_form")
	await qa.click(qa.node("Create", t))
	if not await qa.until(func(): return main.playing and not t.visible and main.get("sim") != null, 25.0):
		_res("create_world", false, "Create did not start a game")
		return false
	await qa.wait(1.0)
	return true

func _sp_button() -> Control:
	var b = qa.button("Singleplayer")
	if b == null:
		b = qa.button("singleplayer", null, true)
	if b == null:
		b = qa.node("Singleplayer")
	return b as Control

func _hero_to(t: Vector2i) -> void:
	var s = main.sim
	s.hero_x = posmod(t.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

func _look_at(t: Vector2i, zoom: float) -> void:
	_hero_to(t)
	main._set_zoom(zoom)
	main._reset_view()

var _f1_checked := false

func _hud(hidden: bool) -> void:
	if bool(main.hud_hidden) != hidden:
		await qa.tap(KEY_F1)
		await qa.wait(0.3)
	if bool(main.hud_hidden) != hidden:
		_info("f1", "F1 did not set hud_hidden %s" % hidden)
	if hidden:
		await qa.wait(0.4)   # (goal cards refresh every 0.25 s)
		var gu = null
		for kid in main.get_children():
			if kid.get("goal_ui") != null:
				gu = kid.goal_ui
		var col = qa.node("GoalColumn")
		var wb = qa.node("GoalsWaiting")
		var clean: bool = col == null and wb == null
		if not _f1_checked:
			_f1_checked = true
			_res("f1_hides_goals", clean, "F1: goal cards shown '%s', column visible %s, Goals button visible %s" % [
				gu.shown if gu != null else "?", col != null, wb != null])

func _daylight() -> void:
	var s = main.sim
	if s.is_night() or int(s.day_time) > Defs.NIGHT_START - Defs.DAY_TICKS / 10:
		s.day_time = Defs.NIGHT_START / 3
		_assist("day_time -> %d (midday light for a clean frame)" % s.day_time)

## A screen point on building `id` (no UI over it), or null.
func _building_point(id: int):
	var b = main.sim.colony.building(id)
	if b == null:
		return null
	var sz: Vector2i = Defs.bdef(b.kind).size
	for oy in sz.y:
		for ox in sz.x:
			var t := Vector2i(posmod(int(b.x) + ox, Defs.WORLD_W), int(b.y) + oy)
			var sp: Vector2 = main.tile_to_screen(t)
			if main.building_at(main.screen_to_tile(sp)) == id and qa.ui_at(sp) == null and root.get_visible_rect().grow(-8).has_point(sp):
				return sp
	return null

func _first_building(kind: String):
	for b in main.sim.colony.buildings:
		if String(b.kind) == kind:
			return b
	return null

# --- Part city ------------------------------------------------------------------------------------------------------

func _part_city() -> void:
	if not await _new_world("QA v020 city", int(cfg.seed), true):
		return
	var s = main.sim
	var c = s.colony
	_res("citizens_world", Charter.citizens_world(c), "citizens world %s, cit_host %s" % [Charter.citizens_world(c), c.cit_host != null])
	var ll = main.get("landing_laws")
	var card_open: bool = ll != null and await qa.until(func(): return ll.is_open(), 4.0)
	_res("landing_card", card_open, "landing laws card open %s at tick %d" % [card_open, s.tick])
	if card_open:
		await _shot("c01_landing_laws")
	# Build the unsigned town while the card holds the sim (the Developed city's steps 1-6, no charter).
	var t0 := Time.get_ticks_msec()
	var built := _build_unsigned(s, int(cfg.families))
	_assist("unsigned developed town: %s in %d ms" % [built, Time.get_ticks_msec() - t0])
	_res("town_built", int(built.get("placed", 0)) > 100 and not Charter.chartered(c),
		"placed %d people %d missed %s chartered %s" % [built.get("placed", 0), built.get("people", 0), built.get("missed", []), Charter.chartered(c)])
	if card_open:
		var tile = ll.tiles.get(String(ll.selected))
		if tile != null:
			await qa.click(tile)
		if not await qa.until(func(): return not ll.is_open(), 2.0):
			await qa.tap(KEY_ESCAPE)
	await qa.wait(1.0)
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()
	await qa.esc_clear()
	var hall = Charter.hall(c)
	if hall == null:
		_res("town_hall", false, "no Town Hall in the built town")
		return
	_look_at(Vector2i(int(hall.x) + 1, int(hall.y) + 4), 2.0)
	_assist("hero beside the Town Hall %d at %s" % [hall.id, Vector2i(hall.x, hall.y)])
	await qa.wait(1.5)
	await _shot("c02_town_before_charter")
	await _sign_charter(hall)
	if not Charter.chartered(c) or c.econ == null:
		_info("economy", "not chartered: economy steps skipped")
		return
	# Early economy: 4 econ days, then the Businesses tab.
	_assist("econ: 4 days of Econ.hour")
	await _econ_days(4)
	await qa.wait(1.0)
	await _open_econ_window()
	await _econ_tab("business", "c05_businesses_day4")
	_firm_check("businesses_day4", false)
	await _econ_tab("exchange", "c06_exchange_BEFORE")
	var ex = c.econ.exchange
	_res("exchange_before_closed", not bool(ex.is_open), "exchange open %s listed %d" % [ex.is_open, ex.listed_ids().size()])
	await qa.esc_clear()
	# Run to the exchange opening (cap DevCity.OPEN_MAX_DAYS), shots on the open day, +1 and +after.
	var opened := -1
	var day := 4
	while day < DevCity.OPEN_MAX_DAYS and not _over_time():
		await _econ_days(1)
		day += 1
		if ex.is_open:
			opened = day
			break
	_res("exchange_opens", opened > 0, "exchange opened on econ day %d (cap %d)" % [opened, DevCity.OPEN_MAX_DAYS])
	if opened > 0:
		await _open_econ_window()
		await _econ_tab("exchange", "c07_exchange_open_day")
		await qa.esc_clear()
		await _econ_days(1)
		await _open_econ_window()
		await _econ_tab("exchange", "c08_exchange_open_plus1")
		await qa.esc_clear()
		await _econ_days(maxi(1, int(cfg.after) - 1))
		await _open_econ_window()
		await _econ_tab("exchange", "c09_exchange_AFTER")
		_exchange_check()
		var ids: PackedInt32Array = ex.listed_ids()
		if not ids.is_empty():
			var pg = main.econ_screen.pages.get("exchange")
			if pg != null and pg.has_method("_select"):
				pg._select(int(ids[0]))
				await qa.wait(0.6)
				await _shot("c10_exchange_AFTER_stock")
				await _buy_stake(pg, int(ids[0]))
		await _econ_tab("business", "c11_businesses_after")
		_firm_check("businesses_after", true)
		await qa.esc_clear()
	DevCity._restock(s, want_stock)
	_assist("DevCity._restock (the finite stock back after the econ years, as the Developed city start)")
	await _marketing_town(hall)
	await _army(hall)

## Steps 1-6 of sim/dev_city.gd setup_new (every building, the families, owners, jobs, defences, the stock) with no
## charter and no econ run. Kept in step with setup_new; the helpers are DevCity's own.
func _build_unsigned(sim, families: int) -> Dictionary:
	var c = sim.colony
	var out := {"missed": [], "placed": 0}
	if c.cit_host == null:
		out["missed"].append("not a citizens world")
		return out
	c.sandbox = false
	c.instant_build = false
	c.tech.unlock_all(true)   # in step with DevCity.setup_new (v0.2.1: the modern tree too)
	var sites: Array = []
	var cursor := {}
	for step in DevCity._plan(families):
		var kind: String = step[0]
		var near_key: String = step[2]
		var near: Vector2i = c.home
		if near_key in ["forest", "rock", "bush"]:
			near = Sandbox._nearest(sim, near_key, c.home)
		for _n in int(step[1]):
			var key := near_key + "/" + str(Defs.bdef(kind).size.x)
			var p: Vector3i = DevCity._spot(sim, kind, near, int(cursor.get(key, 2)), near_key == "deposit")
			if p.x < 0 and near != c.home:
				p = DevCity._spot(sim, kind, c.home, 2, false)
			if p.x < 0:
				out.missed.append(kind)
				continue
			cursor[key] = p.z
			var id: int = c.place_checked(kind, p.x, p.y)
			if id == 0:
				out.missed.append(kind)
				continue
			sites.append([id, kind])
	var first: int = c.agents.size()
	var people := 0
	for f in families:
		var fp: Array = DevCity.FAMILY_PATTERN[f % DevCity.FAMILY_PATTERN.size()]
		people += int(fp[0]) + int(fp[1]) + int(fp[2])
	DevCity._add_people(sim, people)
	var groups: Array = []
	var i := first
	for f in families:
		var fp: Array = DevCity.FAMILY_PATTERN[f % DevCity.FAMILY_PATTERN.size()]
		var g: Array = []
		for ls in 3:
			for _k in int(fp[ls]):
				if i >= c.agents.size():
					break
				var a: Dictionary = c.agents[i]
				i += 1
				if ls != Families.ADULT:
					a["ls"] = ls
					a["born"] = DC.arrival_born(int(c.tick), ls, int(a.id), int(sim.seed))
				g.append(int(a.id))
		if not g.is_empty():
			groups.append(g)
	c.cit_host.land_town(groups)
	var cit = c.cit
	var hids: Array = []
	var free: Array = []
	for g in groups:
		hids.append(int(cit.household_of(int(g[0]))))
		var n := 0
		for aid in g:
			if Families.can_work(c.agent(int(aid))):
				n += 1
		free.append(n)
	var home_i := 0
	var owner_of := {}
	for st in sites:
		var id: int = st[0]
		var kind: String = st[1]
		var fi := -1
		if DC.is_private(kind):
			if DC.is_home(kind):
				if home_i < hids.size():
					fi = home_i
					home_i += 1
			else:
				for k in free.size():
					if fi < 0 or int(free[k]) > int(free[fi]):
						fi = k
				free[fi] = maxi(0, int(free[fi]) - int(Defs.bdef(kind).get("cap", 0)))
				owner_of[id] = fi
		if fi >= 0:
			c.building(id)["own"] = int(hids[fi])
		c.debug_complete(id)
		out.placed = int(out.placed) + 1
	var busy := {}
	for b in c.buildings:
		if not owner_of.has(int(b.id)):
			continue
		var g: Array = groups[int(owner_of[int(b.id)])]
		var want := int(Defs.bdef(b.kind).get("cap", 0))
		for aid in g:
			if want <= 0:
				break
			if busy.has(int(aid)) or not Families.can_work(c.agent(int(aid))):
				continue
			cit.set_job(int(aid), DC.Job.BUILDING, int(b.id))
			busy[int(aid)] = true
			want -= 1
	var crew: Array = []
	for g in groups:
		for aid in g:
			if not busy.has(int(aid)) and Families.can_work(c.agent(int(aid))):
				crew.append(int(aid))
	cit.apply_command({"type": "cit_crew", "tick": int(sim.tick), "slots": mini(crew.size(), DC.CREW_SLOTS_MAX),
		"pay": DC.CREW_PAY_DEFAULT})
	for aid in crew:
		cit.set_job(int(aid), DC.Job.CREW, 0)
	for b in c.buildings:
		var cap := int(Defs.bdef(b.kind).get("cap", 0))
		if b.done and cap > 0:
			c.set_workers(int(b.id), cap)
	DevCity._stock_to(sim, DevCity._supply(sim, people, owner_of), true)
	out.missed.append_array(DevCity._defences(sim))
	want_stock = DevCity._supply(sim, people, owner_of)
	DevCity._fit(sim, want_stock)
	DevCity._stock_to(sim, want_stock, false)
	var meals_day: int = Defs.DAY_TICKS / Defs.EAT_INTERVAL
	for fi in groups.size():
		cit.transfer(0, int(hids[fi]), Defs.Res.FOOD, meals_day * Sandbox.TOWN_FOOD_DAYS * (groups[fi] as Array).size())
	out["people"] = people
	out["households"] = groups.size()
	return out

## Right-click the Town Hall (its panel), Sign the town charter, Sign it. Money appears after.
func _sign_charter(hall) -> void:
	var c = main.sim.colony
	var panel: Control = main.hud_colony.panel
	var hid := int(hall.id)
	var pos = _building_point(hid)
	if pos == null:
		_res("hall_panel", false, "no clickable Town Hall tile on screen")
		await _shot("c03_no_hall_point")
		_bug("should-fix", "QA could not find a clickable Town Hall tile on screen (QA camera?)")
		return
	await qa.click(pos, MOUSE_BUTTON_RIGHT)
	var opened: bool = await qa.until(func(): return panel.visible and int(main.selected_id) == hid, 2.0)
	_res("hall_panel", opened, "right click on the Town Hall opens its panel: %s" % opened)
	if not opened:
		await _shot("c03_hall_panel_missing")
		return
	await qa.wait(0.5)
	await _shot("c03_town_hall_panel")
	var sign := qa.node("SignCharter", panel) as Button
	var can: bool = sign != null and sign.is_visible_in_tree() and not sign.disabled
	_info("charter_refusal", "sign usable %s refusal '%s'" % [can, Charter.refusal(c)])
	if not can:
		_res("charter_signed", false, "no usable Sign button (refusal '%s')" % Charter.refusal(c))
		_bug("blocker", "Town Hall Sign the town charter not usable in a developed citizens town: '%s'" % Charter.refusal(c))
		return
	await qa.click(sign)
	await qa.wait(0.4)
	await _shot("c03b_charter_confirm")
	var yes := qa.node("ConfirmCharter", panel) as Button
	if yes != null and yes.is_visible_in_tree():
		await qa.click(yes)
	var signed: bool = await qa.until(func(): return Charter.chartered(main.sim.colony), 8.0)
	await qa.wait(1.5)
	await _shot("c04_charter_signed")
	_res("charter_signed", signed, "chartered %s, econ %s, econ_chartered %s" % [signed, c.econ != null, main.econ_chartered()])
	await qa.esc_clear()
	if signed and c.econ != null:
		var fs: Dictionary = c.econ.firms.snapshot_part()
		var cash := 0
		for v in fs.get("cash", []):
			cash += int(v)
		var fids = fs.get("fid", [])
		_res("money_appears", cash > 0, "currency %s (%s), %d firms, firm cash total %d mills" % [
			Charter.currency_name(c), Charter.currency_symbol(c), fids.size(), cash])
		await qa.wait(1.0)
		await _shot("c04b_money_hud")

func _econ_days(n: int) -> void:
	var s = main.sim
	var e = s.colony.econ
	for d in n:
		for _h in DE.HOURS_PER_DAY:
			e.hour(s)
		await qa.frames(1)

## G (the economy menu slot) opens the Economy window; else Government -> Economy tab -> "Open the Economy window".
func _open_econ_window() -> void:
	var es = main.econ_screen
	if es.is_open():
		return
	await qa.tap(KEY_G)
	await qa.wait(0.8)
	if es.is_open():
		return
	_info("econ_key_g", "G opens Government in a citizens world (ui/cit_ui.gd re-registers the economy slot); Government -> Economy")
	var g = main.cit_ui.gov if main.cit_ui != null else null
	if g == null or not g.is_open():
		_res("gov_open", false, "G did not open the Government screen")
		return
	if g.tab_buttons.has("economy"):
		await qa.click(g.tab_buttons["economy"])
		await qa.wait(0.6)
	if g.econ_open_button.is_visible_in_tree():
		await qa.click(g.econ_open_button)
		await qa.wait(0.8)
	if not es.is_open():
		_res("econ_window", false, "Open the Economy window did not open it (button visible %s)" % g.econ_open_button.is_visible_in_tree())
		await _shot("econ_window_missing")

func _econ_tab(id: String, shot: String) -> void:
	var es = main.econ_screen
	if not es.is_open():
		return
	var b: Button = es.tab_buttons.get(id)
	if b == null:
		_res("econ_tab_" + id, false, "no %s tab" % id)
		return
	if b.disabled:
		_info("econ_tab_" + id, "tab disabled (tooltip '%s'); shot of the window as it stands" % b.tooltip_text)
	else:
		await qa.click(b)
		await qa.wait(0.8)
		_res("econ_tab_" + id, es.current == id, "current %s" % es.current)
	await _shot(shot)

func _firm_check(item: String, want_profit: bool) -> void:
	var fs: Dictionary = main.sim.colony.econ.firms.snapshot_part()
	var wl = fs.get("wage", [])
	var n: int = wl.size()
	var wage_nz := 0
	var pay_nz := 0
	var prof_nz := 0
	var work := 0
	var rows: Array = []
	for i in n:
		if int(fs.wage[i]) > 0: wage_nz += 1
		if int(fs.payroll[i]) > 0: pay_nz += 1
		if int(fs.profit_q[i]) != 0: prof_nz += 1
		work += int(fs.workers[i])
		if i < 6:
			rows.append("%s w%d wage %d pay %d profit %d cash %d" % [fs.name[i], fs.workers[i], fs.wage[i], fs.payroll[i], fs.profit_q[i], fs.cash[i]])
	var ok: bool = n > 0 and wage_nz > 0 and pay_nz > 0 and (prof_nz > 0 or not want_profit)
	_res(item, ok, "%d firms, %d workers; non-zero wage %d, payroll %d, profit %d (quarter %d days) | %s" % [n, work, wage_nz, pay_nz, prof_nz, DE.QUARTER_DAYS, "; ".join(rows)])

func _exchange_check() -> void:
	var ex = main.sim.colony.econ.exchange
	var ids: PackedInt32Array = ex.listed_ids()
	var pe := 0
	var div := 0
	var gov := 0
	var hist := 0
	var rows: Array = []
	for fid in ids:
		var st: Dictionary = ex.stock(int(fid))
		if int(st.get("pe_x10", 0)) > 0: pe += 1
		if int(st.get("div_bp", -1)) >= 0: div += 1
		if int(st.get("gov_pct", 0)) > 0: gov += 1
		var hl = st.get("hist", [])
		hist = maxi(hist, hl.size())
		if rows.size() < 6:
			rows.append("%s px %d pe_x10 %d div_bp %d gov_bp %d hist %d" % [st.get("sym", "?"), st.get("price", 0), st.get("pe_x10", 0), st.get("div_bp", -1), st.get("gov_pct", 0), hl.size()])
	_res("exchange_after", ids.size() > 0 and hist >= 2, "%d listed; with P/E %d, dividend shown %d, gov stake %d, longest chart %d closes | %s" % [ids.size(), pe, div, gov, hist, "; ".join(rows)])

## Buy a treasury stake by input: the Shares stepper's + up to ~12 % of the company, then Buy (page_exchange.gd _trade).
func _buy_stake(pg, fid: int) -> void:
	var s = main.sim
	var ex = s.colony.econ.exchange
	var st: Dictionary = ex.stock(fid)
	var total := int(st.get("shares", 0))
	var want := clampi(int(ceil(total * 0.12 / 100.0)) * 100, 100, 10000)
	var step = qa.node("Shares", pg)
	var plus_found := false
	for i in 120:
		if step == null or int(step.value) >= want:
			break
		var plus = qa.node("Plus", step)
		if plus == null:
			break
		plus_found = true
		await qa.click(plus)
		await qa.wait(0.05)
	var buy = qa.node("Buy", pg) as Button
	var before := int(st.get("gov_pct", 0))
	_info("buy_ui", "%s: %d shares out, want %d; stepper %s at %s, Plus %s, Buy %s disabled %s, treasury %s" % [st.get("sym", "?"), total, want,
		step != null, step.value if step != null else "-", plus_found, buy != null, buy.disabled if buy != null else "-",
		s.colony.econ.get("treasury") if "treasury" in s.colony.econ else "?"])
	if buy != null and not buy.disabled:
		await qa.click(buy)
		await qa.wait(0.5)
		s.apply_due()
		await qa.wait(0.8)
	var after := int(ex.stock(fid).get("gov_pct", 0))
	_res("gov_stake_buy", after > before, "Buy %s: treasury stake %d -> %d bp" % [st.get("sym", "?"), before, after])
	await _shot("c10b_exchange_gov_stake")

func _marketing_town(hall) -> void:
	await qa.esc_clear()
	main.mouse_override = Vector2(-4000, -4000)
	_daylight()
	await _hud(true)
	for z in [1.5, 1.0]:
		_look_at(Vector2i(int(hall.x) + 1, int(hall.y) + 1), z)
		await qa.wait(2.0)
		await _shot("m_town_z%s" % str(z).replace(".", "_"))
	await _hud(false)
	main.mouse_override = null

# --- Army -----------------------------------------------------------------------------------------------------------

func _army(hall) -> void:
	var s = main.sim
	var c = s.colony
	await qa.esc_clear()
	_look_at(Vector2i(int(hall.x) + 1, int(hall.y) + 4), 2.0)
	await qa.wait(0.8)
	await qa.tap(KEY_8)
	var scr = main.army_screen
	var opened: bool = await qa.until(func(): return scr.is_open(), 2.0)
	_res("army_key8", opened, "key 8 opens the Army screen: %s (army menu slot %s)" % [opened, main.menus.slot_of("army")])
	if not opened:
		await _shot("a00_key8")
		_bug("should-fix", "key 8 does not open the Army screen in a developed citizens town (army slot %s)" % main.menus.slot_of("army"))
		main.press_menu(main.menus.slot_of("army"))
		opened = await qa.until(func(): return scr.is_open(), 2.0)
	if not opened:
		await _shot("a00_army_missing")
		return

	await qa.click(qa.node("Tab_Recruit", scr.root))
	await qa.wait(0.6)
	await _shot("a01_recruit_tab")
	var bar = _first_building("barracks")
	_info("barracks", "barracks %s labour %d" % [bar.id if bar != null else -1, load("res://sim/colony_army.gd").labour(c)])
	var before: int = c.mil.count() if c.mil != null else 0
	await _recruit(scr, bar, 8)
	var after: int = c.mil.count() if c.mil != null else 0
	if after <= before:
		c.add_colonists(12)
		_assist("add_colonists(12): the developed town has every adult in a job (recruiting needs free labour)")
		await _recruit(scr, bar, 8)
		after = c.mil.count() if c.mil != null else 0
	_assist("sim stepped 300 ticks for training")
	for i in 300:
		s.step()
	await qa.wait(0.5)
	after = c.mil.count() if c.mil != null else 0
	var sqs: Array = scr._my_squads()
	_res("recruit", after > before and not sqs.is_empty(), "soldiers %d -> %d, squads %s" % [before, after, sqs])
	if sqs.is_empty():
		await _shot("a02_no_squads")
		await qa.esc_clear()
		return
	var sq := int(sqs[0])
	await qa.click(qa.node("Tab_Squads", scr.root))
	await qa.wait(0.6)
	var fb = qa.node("Form_%d_%d" % [sq, AD.Form.LINE], scr.root)
	if fb != null:
		await qa.click(fb)
		await qa.wait(0.5)
	s.apply_due()
	_res("formation_line", int(s.army.squads.form[sq]) == AD.Form.LINE, "squad %d form %d (LINE %d), button found %s" % [sq, s.army.squads.form[sq], AD.Form.LINE, fb != null])
	await _shot("a03_squads_tab_line")
	# Defences tab, Place palisade, drag a run on open ground near the hall (the developed town packs houses round it).
	var strip := _open_strip(c, hall)
	_info("open_strip", "open 10x4 ground for the wall + squad at %s (hall %s)" % [strip, Vector2i(int(hall.x), int(hall.y))])
	if strip.x < 0:
		strip = Vector2i(int(hall.x) - 4, int(hall.y) + 6)
	await qa.click(qa.node("Tab_Defences", scr.root))
	await qa.wait(0.6)
	await _shot("a04_defences_tab")
	var pl = qa.node("Place_palisade", scr.root)
	var wall_a := strip
	var wall_b := strip + Vector2i(9, 0)
	var placed := false
	if pl != null and not (pl as Button).disabled:
		await qa.click(pl)
		await qa.wait(0.5)
		_look_at(strip + Vector2i(4, 1), 2.0)
		await qa.wait(0.8)
		var pa = qa.world_point(wall_a)
		var pb = qa.world_point(wall_b)
		if pa != null and pb != null:
			await qa.drag(pa, pb)
			await qa.wait(0.4)
			s.apply_due()
			for x in range(wall_a.x, wall_b.x + 1):
				if int(c.walls.kind_at(x, wall_a.y)) >= 0:
					placed = true
		await _shot("a05_palisade_placed")
		if main.army_overlay.placing() != "":
			await qa.click(root.get_visible_rect().get_center(), MOUSE_BUTTON_RIGHT)
	_res("defence_place", placed, "Place palisade + drag %s..%s: wall pieces placed %s (button %s)" % [wall_a, wall_b, placed, pl != null])
	await qa.esc_clear()
	# Select the squad and right-click beside the wall: a move order.
	await _army_open()
	await qa.click(qa.node("Tab_Squads", scr.root))
	await qa.wait(0.5)
	await qa.until(func(): return qa.node("Select_%d" % sq, scr.root) != null, 2.0)
	var selb = _army_btn(scr, "Select_%d" % sq, "Select")
	var sel_how := "Select"
	if selb != null:
		await qa.click(selb)
		await qa.wait(0.5)
	else:
		_info("select_btn", "no Select_%d on the Squads tab (tab %s, open %s); using the squad chip" % [sq, scr.tab, scr.is_open()])
		await qa.esc_clear()
		selb = qa.node("Chip0")
		sel_how = "Chip0"
		if selb != null:
			await qa.click(selb)
			await qa.wait(0.4)
	var dest := strip + Vector2i(4, 2)
	_look_at(strip + Vector2i(4, 1), 2.0)
	await qa.wait(0.8)
	var dp = qa.world_point(dest)
	if dp != null:
		await qa.click(dp, MOUSE_BUTTON_RIGHT)
		await qa.wait(0.4)
	s.apply_due()
	_res("squad_move", int(s.army.squads.op[sq]) == AD.Op.MOVE or _squad_near(sq, dest, 4), "select (%s) %s + right click %s: op %d" % [sel_how, selb != null, dest, s.army.squads.op[sq]])
	_assist("sim stepped 1600 ticks (squad walks to the wall; run 4 had stragglers at 900)")
	for i in 1600:
		s.step()
	await qa.wait(1.0)
	await _shot("a06_squad_at_wall")
	# Marketing: the squad in line beside the walls, HUD hidden.
	var lead := _squad_tile(sq)
	_info("squad_at", "squad %d leader at %s, dest %s, near %s" % [sq, lead, dest, _squad_near(sq, dest, 3)])
	if main.squad_chips != null:
		main.squad_chips.set_selection([])   # no selection rings / order line in the marketing frames
	main.mouse_override = Vector2(-4000, -4000)
	_daylight()
	await _hud(true)
	await qa.wait(0.3)
	if main.econ_screen != null and main.econ_screen.toast != null:
		_res("f1_econ_toast", not main.econ_screen.toast.visible, "economy news toast hidden under F1")
	_look_at(strip + Vector2i(4, 1), 2.5)
	await qa.wait(2.0)
	await _shot("m_army_z2_5")
	_look_at(strip + Vector2i(4, 1), 1.5)
	await qa.wait(1.5)
	await _shot("m_army_z1_5")
	await _hud(false)
	await _raid(c)

func _army_open() -> bool:
	var scr = main.army_screen
	await qa.tap(KEY_8)
	if not await qa.until(func(): return scr.is_open(), 1.5):
		main.press_menu(main.menus.slot_of("army"))
		await qa.until(func(): return scr.is_open(), 1.5)
	return scr.is_open()

## One army-screen button, looked up fresh (every click rebuilds the screen: ui/army_screen.gd _refresh(true)).
func _army_btn(scr, nm: String, txt := "") -> Button:
	var b = qa.node(nm, scr.root)
	if b == null and txt != "":
		b = qa.button(txt, scr.root)
	return b as Button

func _recruit(scr, bar, want: int) -> void:
	if bar != null:
		var bb := _army_btn(scr, "Bar_%d" % int(bar.id))
		if bb != null:
			await qa.click(bb)
			await qa.wait(0.4)
	var cl := _army_btn(scr, "Cls_militia", "Militia")
	var cl_found := cl != null
	if cl != null and not cl.button_pressed:
		await qa.click(cl)
		await qa.wait(0.4)
	var plus_found := false
	for i in 60:
		var cnt := qa.node("Count", scr.root) as Label
		if cnt == null or int(cnt.text) >= want:
			break
		var plus := _army_btn(scr, "Plus", "+")
		if plus == null:
			break
		plus_found = true
		await qa.click(plus)
		await qa.wait(0.2)
	var go := _army_btn(scr, "Recruit")
	var cnt2 := qa.node("Count", scr.root) as Label
	_info("recruit_ui", "Bar %s Cls_militia %s Plus %s Recruit %s disabled %s count '%s' (want %d)" % [bar != null, cl_found,
		plus_found, go != null, go.disabled if go != null else "-", cnt2.text if cnt2 != null else "-", want])
	if go != null and not go.disabled:
		await qa.click(go)
		await qa.wait(0.5)
		main.sim.apply_due()
		for i in 60:
			main.sim.step()
	await _shot("a02_recruited")

## The nearest 10x4 run of open ground (a wall may go on every tile: sim._wall_tile_why, no ocean) round the hall.
func _open_strip(c, hall) -> Vector2i:
	var s = main.sim
	var h := Vector2i(int(hall.x), int(hall.y))
	for r in range(6, 36):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var ok := true
				for dy in 4:
					for dx in 10:
						var x := h.x + ox + dx
						var y := h.y + oy + dy
						if s._wall_tile_why(c, x, y) != "" or s.world.gen.is_ocean(x, y):
							ok = false
							break
					if not ok:
						break
				if ok:
					return Vector2i(h.x + ox, h.y + oy)
	return Vector2i(-1, -1)

func _squad_tile(sq: int) -> Vector2i:
	var a = main.sim.army
	var u := int(a.squads.leader[sq])
	if u < 0:
		return Vector2i(-1, -1)
	return Vector2i(int(a.x[u]) / Defs.SUB, int(a.y[u]) / Defs.SUB)

func _squad_near(sq: int, t: Vector2i, r: int) -> bool:
	var p := _squad_tile(sq)
	return p.x >= 0 and absi(p.x - t.x) <= r and absi(p.y - t.y) <= r

func _raid(c) -> void:
	var s = main.sim
	var rd = s.raids
	if rd == null:
		_res("raid", false, "no raids system")
		return
	var camp: int = rd.add_camp(posmod(c.home.x + 40, Defs.WORLD_W), c.home.y - 30, int(main.me), s.tick)
	var pid := int(main.me)
	var prot_before: bool = rd.colony_protected(pid, s.tick)
	# A new colony is shielded for Raids.PROTECTION_DAYS (2 game days); this town is a few minutes old.
	rd.cols[pid * Raids.K_N + Raids.K_PROT_FROM] = s.tick - Raids.PROTECTION_TICKS - 1
	if camp >= 0:
		rd._launch(camp, pid, 9, s.tick, 0, 0, 0, 0, 0, 0)
	rd._next_event = mini(int(rd._next_event), s.tick + 1)   # (_launch from outside _process: wake the event clock)
	_assist("raid camp %d at home+(40,-30) launched (9 bandits); the 2-day new-colony shield lifted (was on: %s); mod_bp now %d" % [
		camp, prot_before, rd.colony_mod_bp(pid, s.tick)])
	var raids_n: int = rd.raid_count()
	var bt := Vector2i(-1, -1)
	var stepped := 0
	while stepped < 3000 and bt.x < 0:
		for i in 60:
			s.step()
		stepped += 60
		bt = _bandit_tile()
	_assist("sim stepped %d ticks for the raid" % stepped)
	_res("raid", raids_n > 0 and bt.x >= 0, "raids %d, a bandit at %s after %d ticks (raids now %d)" % [raids_n, bt, stepped,
		rd.raid_count()])
	var scr = main.army_screen
	if await _army_open():
		await qa.click(qa.node("Tab_Raids", scr.root))
		await qa.wait(0.6)
		await _shot("a07_raids_tab")
		await qa.esc_clear()
	if bt.x >= 0:
		_look_at(bt, 1.5)
		await qa.wait(1.5)
		await _shot("a08_bandits_world")

func _bandit_tile() -> Vector2i:
	var a = main.sim.army
	for u in int(a.n):
		if a.is_live(u) and int(a.faction[u]) == AD.Faction.BANDIT:
			return Vector2i(int(a.x[u]) / Defs.SUB, int(a.y[u]) / Defs.SUB)
	return Vector2i(-1, -1)

# --- Part world -----------------------------------------------------------------------------------------------------

func _part_world() -> void:
	var t = main.title
	await qa.until(func(): return t.visible, 10.0)
	await qa.wait(1.0)
	await _shot("w01_title")
	var vl = qa.node("Version", t)
	var vt: String = (vl as Label).text if vl is Label else "<no Version label>"
	_res("version_label", vt.contains("0.2.0"), "title version label '%s', application/config/version %s" % [vt, ProjectSettings.get_setting("application/config/version")])
	if not await _new_world("QA v020 world", int(cfg.seed), false):
		return
	var s = main.sim
	var ll = main.get("landing_laws")
	if ll != null and ll.is_open():
		await qa.click(ll.tiles.get(String(ll.selected)))
		await qa.wait(0.5)
	await qa.wait(2.0)
	await _shot("w02_landed")
	await _goals()
	await qa.esc_clear()
	await _biomes()
	await _fog()
	await _swim()
	await _coast()

func _goals() -> void:
	var col = null
	var ok: bool = await qa.until(func(): return qa.node("GoalColumn") != null or qa.node("GoalsWaiting") != null, 30.0)
	var wb = qa.node("GoalsWaiting")
	if wb != null:
		# The strip is held back under the Controls card: the small "Goals" button stands in (ui/goal_cards.gd "wait").
		_info("goal_wait", "the strip waits behind the Goals button (no room under the Controls card); pressing it")
		await _shot("w03a_goals_button")
		await qa.click(wb)
		ok = await qa.until(func(): return qa.node("GoalColumn") != null, 3.0)
	col = qa.node("GoalColumn")
	await _shot("w03_goal_cards")
	var cards: Array = []
	if col != null:
		for n in col.find_children("Card_*", "", true, false):
			cards.append(String(n.name))
	_res("goal_cards", ok and not cards.is_empty(), "goal column shown %s, cards %s" % [ok, cards])
	if cards.is_empty():
		_bug("should-fix", "no goal cards strip within 30 s of landing in a new world")
		return
	var card = col.find_child(cards[0], true, false)
	var ch = qa.button("Choose", card)
	if ch != null:
		await qa.click(ch)
		await qa.wait(1.0)
	var gu = null
	for kid in main.get_children():
		if kid.get("goal_ui") != null:
			gu = kid.goal_ui
	var shown: String = String(gu.shown) if gu != null else "?"
	_res("goal_choose", shown == "check" or qa.node("Checklist") != null, "Choose on %s: shown '%s', checklist %s" % [cards[0], shown, qa.node("Checklist") != null])
	await _shot("w04_goal_checklist")

func _biomes() -> void:
	var s = main.sim
	var w = s.world
	var home: Vector2i = s.colony.home
	var set_names: Array = []
	for b in w.biome_set():
		set_names.append(Biomes.NAMES[int(b)] if int(b) < Biomes.NAMES.size() else str(b))
	var home_b: int = w.biome(home.x, home.y)
	_info("biome_set", "planet biomes %s, home biome %s" % [set_names, Biomes.NAMES[home_b] if home_b < Biomes.NAMES.size() else str(home_b)])
	var seen := {home_b: home}
	for r in range(16, 700, 16):
		for k in range(0, 8 * r / 16):
			var p := _ring16(home, r, k)
			if not w.passable(p.x, p.y) or w.gen.is_ocean(p.x, p.y):
				continue
			var b: int = w.biome(p.x, p.y)
			if not seen.has(b):
				seen[b] = p
		if seen.size() >= 4:
			break
	var names: Array = []
	for b in seen:
		names.append("%s@%s" % [Biomes.NAMES[int(b)] if int(b) < Biomes.NAMES.size() else str(b), seen[b]])
	_res("biome_variety", seen.size() >= 2, "%d biomes found near home: %s" % [seen.size(), names])
	for b in seen:
		if int(b) == home_b:
			continue
		var p: Vector2i = seen[b]
		s.explore.reveal_disc(w, p.x, p.y, 24)
		_assist("reveal_disc r24 + hero at %s (biome %s)" % [p, Biomes.NAMES[int(b)] if int(b) < Biomes.NAMES.size() else str(b)])
		_look_at(p, 1.0)
		await qa.wait(2.0)
		await _shot("w05_biome_%s" % (Biomes.NAMES[int(b)] if int(b) < Biomes.NAMES.size() else str(b)))
	_hero_to(home)

func _ring16(c: Vector2i, r: int, k: int) -> Vector2i:
	var side := 2 * r / 16
	var e := k / side
	var o := (k % side) * 16 - r
	match e:
		0: return Vector2i(c.x + o, c.y - r)
		1: return Vector2i(c.x + r, c.y + o)
		2: return Vector2i(c.x - o, c.y + r)
		_: return Vector2i(c.x - r, c.y - o)

func _fog() -> void:
	var s = main.sim
	var home: Vector2i = s.colony.home
	for z in [2.0, 1.0, 0.5, 0.25]:
		_look_at(home, z)
		await qa.wait(1.5)
		await _shot("w06_fog_z%s" % str(z).replace(".", "_"))
	_info("fog", "fog shots at zoom 2 / 1 / 0.5 / 0.25 round home (look for fog over unexplored land)")
	await qa.tap(KEY_M)
	var mapped: bool = await qa.until(func(): return main.map_view.visible, 2.0)
	await qa.wait(1.5)
	await _shot("w07_map")
	_res("map_open", mapped, "M opens the map: %s" % mapped)
	if mapped:
		await qa.tap(KEY_M)
		await qa.until(func(): return not main.map_view.visible, 2.0)
		if main.map_view.visible:
			await qa.esc_clear()
	_look_at(home, 2.0)

## Land next to water (4-neighbour), the water direction. Rings out from home.
func _shore(from: Vector2i, rmax: int) -> Array:
	var w = main.sim.world
	for r in range(2, rmax):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var p := Vector2i(from.x + ox, from.y + oy)
				if not w.passable(p.x, p.y) or w.tile(p.x, p.y) == Defs.Terrain.WATER:
					continue
				for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var q: Vector2i = p + d
					var q2: Vector2i = p + d * 3
					if w.tile(q.x, q.y) == Defs.Terrain.WATER and w.tile(q2.x, q2.y) == Defs.Terrain.WATER:
						return [p, d]
	return []

func _swim() -> void:
	var s = main.sim
	var home: Vector2i = s.colony.home
	var sh: Array = _shore(home, 200)
	if sh.is_empty():
		_res("swim", false, "no water within 200 tiles of home")
		return
	var p: Vector2i = sh[0]
	var d: Vector2i = sh[1]
	s.explore.reveal_disc(s.world, p.x, p.y, 20)
	_assist("hero on the shore at %s (water to %s), reveal r20" % [p, d])
	_look_at(p, 2.0)
	await qa.wait(1.0)
	var k: Key = KEY_D if d.x > 0 else (KEY_A if d.x < 0 else (KEY_S if d.y > 0 else KEY_W))
	await qa.hold_key(k, 1.6)
	await qa.wait(0.5)
	var swimming: bool = s.hero_swimming()
	var hs = main.hud_survival
	await qa.wait(4.0)
	var br: int = s.hero_breath_pct()
	var bar_vis: bool = hs.breath_bar != null and hs.breath_bar.is_visible_in_tree()
	await _shot("w08_swim_breath")
	_res("swim", swimming, "walked into the water: swimming %s, hero tile %s" % [swimming, Vector2i(int(s.hero_x) / Defs.SUB, int(s.hero_y) / Defs.SUB)])
	_res("breath_meter", br >= 0 and br < 100 and bar_vis, "breath %d%%, bar visible %s, label '%s'" % [br, bar_vis, hs.breath_label.text if hs.breath_label != null else "-"])
	await qa.wait(8.0)
	await _shot("w09_swim_later")
	_info("swim_later", "breath %d%% hp %s swimming %s" % [s.hero_breath_pct(), s.get("hero_hp"), s.hero_swimming()])
	var back: Key = KEY_A if k == KEY_D else (KEY_D if k == KEY_A else (KEY_W if k == KEY_S else KEY_S))
	await qa.hold_key(back, 2.5)
	await qa.wait(0.5)

func _coast() -> void:
	var s = main.sim
	var g = s.world.gen
	var home: Vector2i = s.colony.home
	var home_b: int = s.world.biome(home.x, home.y)
	var best := Vector2i(-1, -1)
	var any := Vector2i(-1, -1)
	for r in range(8, 900, 8):
		for k in range(0, 8 * r / 8):
			var side := 2 * r / 8
			var e := k / side
			var o := (k % side) * 8 - r
			var p: Vector2i
			match e:
				0: p = Vector2i(home.x + o, home.y - r)
				1: p = Vector2i(home.x + r, home.y + o)
				2: p = Vector2i(home.x - o, home.y + r)
				_: p = Vector2i(home.x - r, home.y - o)
			if not g.is_ocean(p.x, p.y):
				continue
			var l := _land_near(p, 4)
			if l.x < 0:
				continue
			if any.x < 0:
				any = l
			if s.world.biome(l.x, l.y) != home_b and s.world.biome(l.x, l.y) != 0:
				best = l
				break
		if best.x >= 0:
			break
	var spot := best if best.x >= 0 else any
	_res("coast_found", spot.x >= 0, "ocean coast %s biome %s (non-home %s)" % [spot, Biomes.NAMES[s.world.biome(spot.x, spot.y)] if spot.x >= 0 else "-", best.x >= 0])
	if spot.x < 0:
		return
	s.explore.reveal_disc(s.world, spot.x, spot.y, 40)
	_assist("reveal r40 + hero at the coast %s" % spot)
	main.mouse_override = Vector2(-4000, -4000)
	_daylight()
	await _hud(true)
	for z in [1.5, 1.0]:
		_look_at(spot, z)
		await qa.wait(2.5)
		await _shot("m_coast_z%s" % str(z).replace(".", "_"))
	await _hud(false)

func _land_near(p: Vector2i, rad: int) -> Vector2i:
	var w = main.sim.world
	for oy in range(-rad, rad + 1):
		for ox in range(-rad, rad + 1):
			if w.passable(p.x + ox, p.y + oy) and not w.gen.is_ocean(p.x + ox, p.y + oy):
				return Vector2i(p.x + ox, p.y + oy)
	return Vector2i(-1, -1)
