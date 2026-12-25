extends RefCounted
## Lane play-1222: two late steps for the full playthrough (tools/qa/play_driver.gd owns this as `v3`).
##  --levels=<game min>  from then on: unlock the level techs (ASSIST), top the public store up to each upgrade's cost
##                       (ASSIST), then press the building panel's REAL "LevelUpgrade" button, one building kind at a time,
##                       up to level 5 or the kind's top. Shots of the panel before, during and after, and of the map.
##  --anger=<game min>   one civilization on our land is met, fed and given a deep grudge (ASSIST: the test hooks of
##                       tests/test_civ_war.gd), then only the sim runs: shots at the warning, the demand, the march, the
##                       army at the town and the walk home; then peace is offered on the Diplomacy desk by real clicks.
## Log lines: "V3 CHECK PASS|FAIL <item> | expected .. | got ..", "V3 NOTE ..", "ASSIST ..", "V3 SUMMARY ..".

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Trade = preload("res://sim/trade.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const LEVEL_TECHS := ["brickmaking", "reinforced_concrete", "glassmaking", "high_rise"]
const LEVEL_KINDS := ["house", "storage", "warehouse", "farm", "sawmill", "woodcutter", "research_hut", "town_hall"]
const TOP := 5
const TRY_GAP := 1800          # ticks between two looks at the same step

var d
var qa
var results: Array = []
var lv_on := false
var lv_id := {}                # kind -> building id
var lv_fail := {}              # kind -> refusals so far
var lv_next := 0
var lv_shot := {}
var civ := -1
var an_state := -2
var an_peace := ""             # "", "sent", "done"
var an_next := 0
var an_warn := false

func _init(driver) -> void:
	d = driver
	qa = driver.qa

func _main():
	return d.main

func check(item: String, ok: bool, want: String, got: String, sev := "MED") -> bool:
	results.append({"item": item, "ok": ok, "want": want, "got": got, "game_min": snappedf(qa.game_min(), 0.1)})
	qa.say("V3 CHECK", "%s %s | expected %s | got %s" % ["PASS" if ok else "FAIL", item, want, got])
	if not ok:
		d._anomaly("v3_" + item, "%s: expected %s, got %s" % [item, want, got], sev)
	return ok

func note(t: String) -> void:
	qa.say("V3 NOTE", t)

func summary() -> Dictionary:
	var f := 0
	for r in results:
		f += 0 if bool(r.ok) else 1
	return {"checks": results.size(), "fail": f, "results": results}

func tick() -> void:
	if float(d.cfg.levels) >= 0.0 and qa.game_min() >= float(d.cfg.levels):
		await _levels()
	if float(d.cfg.anger) >= 0.0 and qa.game_min() >= float(d.cfg.anger):
		await _war()

# --- Levels ---------------------------------------------------------------------------------------------------------

func _levels() -> void:
	var s = _main().sim
	var c = s.colony
	if s.tick < lv_next:
		return
	lv_next = s.tick + TRY_GAP
	if not lv_on:
		lv_on = true
		var gave := []
		for t in LEVEL_TECHS:
			if not c.tech.unlocked(t):
				c.tech.unlock(t)
				gave.append(t)
		qa.say("ASSIST", "levels at %.1f: unlocked %s" % [qa.game_min(), gave])
	for kind in LEVEL_KINDS:
		if int(lv_fail.get(kind, 0)) >= 3:
			continue
		var b = c.building(int(lv_id[kind])) if lv_id.has(kind) else _pick(kind)
		if b == null:
			continue
		lv_id[kind] = int(b.id)
		var at: int = Levels.lv(b)
		if not b.has("up") and at > 1 and not lv_shot.has("%s_%d" % [kind, at]):
			lv_shot["%s_%d" % [kind, at]] = true
			note("%s %d reached level %d at %.1f" % [kind, int(b.id), at, qa.game_min()])
			await _panel_shot(b, "lv_%s_%d_done" % [kind, at])
		if b.has("up") or at >= mini(TOP, Levels.max_level(kind)):
			continue
		await _raise(b, kind, at)
		return

## The first public building of that kind that has levels (after the charter families own homes and shops).
func _pick(kind: String):
	var owned = 0
	for b in _main().sim.colony.buildings:
		if b.kind == kind and bool(b.done) and Levels.has_levels(kind):
			if int(b.get("own", 0)) == 0:
				return b
			owned += 1
	if owned > 0:
		note("%s: all %d are owned by families" % [kind, owned])
		lv_fail[kind] = 3
	return null

func _raise(b: Dictionary, kind: String, at: int) -> void:
	var c = _main().sim.colony
	var why: String = Levels.can_upgrade(c, b, at + 1, 0)
	_top_up(Levels.upgrade_cost(kind, at, at + 1), "%s level %d" % [kind, at + 1])
	if not await _open(b, "level_" + kind):
		lv_fail[kind] = int(lv_fail.get(kind, 0)) + 1
		return
	var up = _in_panel("LevelUpgrade")
	var warn = _in_panel("LevelWarn")
	note("%s %d level %d: sim says '%s', button '%s' %s, warn '%s'" % [kind, int(b.id), at, why,
		up.text if up != null else "none", "off" if up != null and up.disabled else "on", warn.text if warn != null else ""])
	await qa.shot("lv_%s_%d_before" % [kind, at])
	if up == null or up.disabled:
		check("level_button_%s_%d" % [kind, at + 1], why != "", "the button is on when the sim allows it", "off, sim '%s'" % why)
		lv_fail[kind] = int(lv_fail.get(kind, 0)) + 1
		await qa.esc_clear()
		return
	check("level_button_%s_%d" % [kind, at + 1], why == "", "the button is off when the sim refuses", "on, sim '%s'" % why)
	await qa.click(up)
	var ok: bool = await qa.until(func(): return b.has("up") or Levels.lv(b) > at, 3.0)
	check("level_start_%s_%d" % [kind, at + 1], ok, "one press starts the works", "up %s" % str(b.get("up", "none")))
	if not ok:
		lv_fail[kind] = int(lv_fail.get(kind, 0)) + 1
	await qa.wait(0.6)
	await qa.shot("lv_%s_%d_works" % [kind, at + 1])
	await qa.esc_clear()

func _panel_shot(b: Dictionary, name: String) -> void:
	await qa.shot(name + "_town")
	if await _open(b, name):
		await qa.shot(name)
	await qa.esc_clear()

func _open(b: Dictionary, what: String) -> bool:
	var m = _main()
	var id := int(b.id)
	if not await d._use(id, func(): return int(m.selected_id) == id and m.hud_colony.panel.is_visible_in_tree(), what):
		return false
	var up = _in_panel("LevelUpgrade")
	var badge = _in_panel("LevelBadge")
	if up != null and not up.is_visible_in_tree() and badge != null and badge.is_visible_in_tree():
		await qa.click(badge)
		await qa.frames(4)
	return true

func _in_panel(name: String):
	return _main().hud_colony.panel.find_child(name, true, false)

func _top_up(cost: Array, what: String) -> void:
	var c = _main().sim.colony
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
	qa.say("ASSIST", "goods at %.1f for %s: gave %s" % [qa.game_min(), what, gave])

# --- An angry civilization ------------------------------------------------------------------------------------------

func _war() -> void:
	var s = _main().sim
	if s.civs == null or s.civ_war == null or an_peace == "done" or s.tick < an_next:
		return
	an_next = s.tick + 150
	if civ < 0:
		_provoke()
		return
	var st: int = int(s.civ_war.rows[civ].state) if s.civ_war.rows.has(civ) else -1
	if st == CivWar.St.WAIT:
		_feed()
	if not an_warn and s.diplo.war(0, 3 + civ):
		an_warn = true
		note("war with civ %d at %.1f" % [civ, qa.game_min()])
		await qa.shot("war_declared")
	if st != an_state:
		note("civ %d army state %d -> %d at %.1f" % [civ, an_state, st, qa.game_min()])
		an_state = st
		match st:
			CivWar.St.MUSTER:
				await qa.shot("war_1_arming")
				await _raids_tab("arming")
				await _desk("war_1_demand")
			CivWar.St.MARCH:
				await qa.shot("war_2_marching")
				await _raids_tab("marching")
			CivWar.St.HERE:
				await qa.shot("war_3_here")
				await _raids_tab("here")
				await _desk("war_3_desk")
				d.cfg.snap = minf(float(d.cfg.snap), 1.0) if float(d.cfg.snap) > 0.0 else 1.0
			CivWar.St.LEAVE, CivWar.St.HOME:
				await qa.shot("war_4_leaving")
				await _raids_tab("leaving")
				await _peace()
	if an_peace == "" and st == CivWar.St.REST:
		await _peace()
	if an_peace == "sent" and not s.diplo.war(0, 3 + civ):
		an_peace = "done"
		check("peace_signed", true, "no war after the paper is signed", "peace at %.1f" % qa.game_min())
		await qa.shot("war_6_peace")
		await _desk("war_6_peace_desk")

func _provoke() -> void:
	var s = _main().sim
	var best := -1
	var far := 1 << 30
	for cid in s.civs.life.ids:
		if not s.civs.life.alive(cid) or not s.civ_war._reachable(s, cid, 0) or s.civ_war._edge(s, cid, 0).x < 0:
			continue
		var c = s.civ_war._cs(cid)
		var dist: int = CivWar._dist(c.x, c.y, s.colony.home.x, s.colony.home.y)
		if dist < far:
			far = dist
			best = cid
	if best < 0:
		note("no civilization can walk to this town: --anger is off")
		an_peace = "done"
		return
	civ = best
	s.players[0].trade.meet(s, civ, "test")
	_feed()
	if s.diplo == null:
		s.diplo = Diplo.new()
	s.diplo.opened |= 1
	var w: Array = s.diplo._row(s, civ, 0)
	w[Diplo.ST] = -80
	w[Diplo.GRUDGE] = 100
	s.diplo._after(s, s.tick)
	qa.say("ASSIST", "anger at %.1f: civ %d (%s), %d tiles away, difficulty %d" % [qa.game_min(), civ, Trade.civ_name(s, civ), far, int(s.difficulty)])

func _feed() -> void:
	var c = _main().sim.civs.life.civ[civ]
	c.ad = maxi(c.ad, 200000)
	c.goods = maxi(c.goods, 900000)
	c.food = maxi(c.food, 60000000)
	c.short = 0

func _raids_tab(name: String) -> void:
	var scr = _main().army_screen
	await qa.esc_clear()
	await qa.tap(KEY_8)
	if not await qa.until(func(): return scr != null and scr.is_open(), 2.0):
		note("the Army screen did not open for %s" % name)
		return
	await qa.click(scr.tab_buttons[ArmyScreen.T_RAIDS])
	await qa.frames(6)
	await qa.shot("war_raids_" + name)
	await qa.esc_clear()

## L, then the civilization's row: true with its page open.
func _desk(name: String) -> bool:
	var m = _main()
	await qa.esc_clear()
	await qa.tap(KEY_L)
	if not await qa.until(func(): return m.civ_desk != null and m.civ_desk.is_open(), 2.0):
		check("desk_opens", false, "L opens the Diplomacy desk", "it did not")
		return false
	await qa.frames(6)
	if m.civ_desk.tab != "civs" and m.civ_desk.get("tab_civs") != null:
		await qa.click(m.civ_desk.tab_civs)
		await qa.frames(4)
	var row = m.civ_desk.civs.rows.get(civ)
	if row == null or not row.is_visible_in_tree():
		check("desk_row", false, "a row for civ %d" % civ, "none")
		await qa.shot(name + "_no_row")
		return false
	await qa.click(row)
	await qa.wait(0.6)
	await qa.shot(name)
	return true

func _on_desk(nm: String):
	return _main().civ_desk.root.find_child(nm, true, false)

func _peace() -> void:
	var s = _main().sim
	if an_peace != "" or not await _desk("war_5_before_peace"):
		return
	var b = _on_desk("OfferSurrender")
	if not check("surrender_button", b != null and b.is_visible_in_tree() and not b.disabled, "Offer surrender is on at war",
			"none" if b == null else "shown %s off %s" % [b.is_visible_in_tree(), b.disabled]):
		return
	await qa.click(b)
	await qa.wait(0.6)
	note("surrender form: '%s' / '%s'" % [_txt("CivSays"), _txt("CivHint")])
	await qa.shot("war_5_form")
	var send = _on_desk("SendAgreement")
	if send != null and send.is_visible_in_tree() and not send.disabled:
		await qa.click(send)
		await qa.wait(1.0)
		await qa.shot("war_5_sent")
	var last: Array = s.diplo.papers_of(0, "", civ)
	var ok: bool = not last.is_empty() and String(last.back().state) in ["waiting", "signed"]
	check("surrender_sent", ok, "a paper waiting for an answer", "none" if last.is_empty() else String(last.back().state))
	if ok:
		an_peace = "sent"
	await qa.esc_clear()

func _txt(nm: String) -> String:
	var l = _on_desk(nm)
	return String(l.text) if l != null else ""
