extends RefCounted
## Lane rel-fix (the sim half): faults the last readings before the release found. 1: a grown lot and the power
## network. 3: the economy only touches its own buildings. 4: a company whose building is gone. 5: a "Keep" rule below
## one batch. 2: a family's own level up while everybody works.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Automation = preload("res://sim/automation.gd")
const AutoPanel = preload("res://ui/automation_panel.gd")
const LevelNums = preload("res://tests/test_level_nums.gd")
const Stage3 = preload("res://tests/test_stage3_sim.gd")
const Power = preload("res://sim/power.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const LevelsSim = preload("res://tests/test_levels_sim.gd")
const Fix1222 = preload("res://tests/test_fix_1222.gd")
const Charter = preload("res://tests/test_charter.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Siege = preload("res://sim/civs/civ_siege.gd")
const Growth = preload("res://sim/levels_growth.gd")
const BuildDock = preload("res://ui/build_dock.gd")
const CivMoneyTest = preload("res://tests/test_civ_money.gd")
const EconScreen = preload("res://ui/econ/econ_screen.gd")
const Exchange = preload("res://sim/econ/exchange.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const R = Defs.Res

const FIRM := 48 + 1            # a company's account (DE.ACC_FIRM + its number)

# --- 1: a power building's lot grows ----------------------------------------------------------------------------------

## The networks as text: ids, members, poles.
func _nets(c) -> String:
	var out := []
	for n in c.power.networks:
		out.append([int(n.id), n.members, n.poles])
	return str(out)

## `s` saved and loaded: what somebody who joins now runs.
func _joined(t, s):
	var z = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), z)
	t.check(err == "", "the save loads: '%s'" % err)
	return z

## Both run on for `n` ticks; they must agree on the networks and on the hash.
func _same(t, s, what: String, n := 60) -> void:
	var z = _joined(t, s)
	for i in n:
		s.step()
		z.step()
	t.check(_nets(s.colony) == _nets(z.colony), "%s: networks %s, for a joiner %s" % [what, _nets(s.colony), _nets(z.colony)])
	t.check(s.state_hash() == z.state_hash(), "%s: same hash as a joiner at tick %d" % [what, int(s.tick)])

## A pole one tile out of reach of a coal generator, in reach once the generator's lot has grown to 3x3.
func test_rel_fix_power_follows_a_grown_lot(t) -> void:
	var r: Array = LevelsSim._arena(1212)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	c.tech.unlock_all(true)
	var g = LevelsSim._built(c, h, "coal_generator", 11, 12)
	if g == null:
		t.check(false, "setup: no generator")
		return
	var to: Vector2i = Levels.grow_anchor(c, g, 2)
	t.check(to == Vector2i(int(g.x), int(g.y)), "it grows to the south-east: %s from (%d, %d)" % [to, int(g.x), int(g.y)])
	var reach: int = Power.reach_range(c)
	var pole = LevelsSim._built(c, h, "power_pole", 11 + 2 + reach, 12)
	if pole == null:
		t.check(false, "setup: no pole")
		return
	t.check(Power.dist_to_foot(Vector2i(int(pole.x), int(pole.y)), g) == reach + 1, "the pole is one tile too far")
	g.fuel = 500
	for i in 40:
		s.step()
	t.check(c.power.net_of(int(g.id)) == 0, "not connected yet")
	LevelsSim._fill(c, g, 2)
	var e: String = Levels.apply_upgrade(c, {"id": int(g.id), "to": 2})
	t.check(e == "" and int(g.w) == 3, "the lot grows at once: '%s', %d wide" % [e, int(g.w)])
	_same(t, s, "grown")
	t.check(c.power.net_of(int(g.id)) != 0, "the grown lot is connected")
	if not g.has("up"):
		t.check(false, "still being raised")
		return
	Levels.cancel_upgrade(c, g)
	t.check(int(g.w) == 2, "cancelled: the old lot")
	_same(t, s, "cancelled")
	t.check(c.power.net_of(int(g.id)) == 0, "the old lot is out of reach again")

# --- 3: only the economy's own buildings ------------------------------------------------------------------------------

## A public building on the cell a company thinks is its own: closing the company or its growing leaves it alone.
func test_rel_fix_economy_leaves_a_public_building_alone(t) -> void:
	var fx = Fix1222.new()
	var s = fx._sim()
	var c = s.colony
	var id: int = fx._econ(s, "farm", FIRM)
	if id == 0:
		t.check(false, "setup: no farm")
		return
	var b = c.building(id)
	b.erase("eo")                    # the same lot, but a public farm
	var cell: int = fx._cell(b)
	c.econ_abandon(cell, 0)
	t.check(not b.has("ab") and not b.has("abandoned"), "a public farm does not go dark")
	c.econ_upgrade_begin(cell, FIRM, 2)
	t.check(not b.has("eup") and not b.has("eo"), "no company scaffolding on it, and it stays public")
	b.own = 7                        # a family's farm, run by a charter company: it grows, and stays the family's
	c.econ_upgrade_begin(cell, FIRM, 2)
	t.check(int(b.get("eup", 0)) == 2 and not b.has("eo"), "a family's farm still grows")
	b.erase("own")
	b.erase("eup")
	b.eo = FIRM
	c.econ_upgrade_begin(cell, FIRM, 2)
	t.check(int(b.get("eup", 0)) == 2, "the company's own farm still grows")
	c.econ_abandon(cell, 0)
	t.check(b.has("ab") and not b.has("eup"), "the company's own farm still goes dark")

# --- 5: a Keep rule below one batch -----------------------------------------------------------------------------------

## Keep 1 on a machine shop (two iron a part): the haulers bring a batch, also when the iron comes one at a time.
func test_rel_fix_keep_rule_never_below_a_batch(t) -> void:
	var f = Stage3.new()
	var s = f._sim(0, ["logistics", "machining"])
	var c = s.colony
	var id: int = f._build(t, s, "machine_shop")
	var b = c.building(id)
	if b == null:
		t.check(false, "setup: no machine shop")
		return
	t.check(Automation.batch_need(b) == 2, "a part takes two iron (%d)" % Automation.batch_need(b))
	t.check(Automation.set_rule(c, id, "restock", 1) == "", "the rule is set")
	t.check(Automation.in_cap(b) == 2, "one batch is kept, not %d" % Automation.in_cap(b))
	b.erase("restock")
	t.check(Automation.in_cap(b) == Automation.auto_cap(b), "without a rule nothing changes")
	b.restock = 7
	t.check(Automation.in_cap(b) == 7, "a rule above a batch is kept as it is")
	b.restock = 1
	b.inp[R.IRON] = 1
	b.inp_inc[R.IRON] = 0
	c.stock[R.IRON] = maxi(int(c.stock[R.IRON]), 5)
	c.stock_reserved[R.IRON] = 0
	var a = c.agents[0]
	c._release(a)
	t.check(c._haul_in(a, b, R.IRON) and int(b.inp_inc[R.IRON]) == 1, "the second iron is fetched")
	t.check(not c._haul_in(a, b, R.IRON), "and then no more")

## The real buttons on a level 6 sawmill: minus never shows less than one batch, then auto; what it shows is kept.
func scene_test_rel_fix_keep_buttons(t) -> void:
	var s = LevelNums.new()._town()[0]
	var c = s.colony
	c.tech.unlock_all()
	var b = LevelNums.new()._grown(s, "sawmill", 6)
	if b == null:
		t.check(false, "setup: no level 6 sawmill")
		return
	var least: int = Automation.batch_need(b)
	t.check(least > AutoPanel.RESTOCK_STEP, "a batch is more than one press (%d)" % least)
	var ap = AutoPanel.new()
	t.root.add_child(ap)
	ap.show_building(s, int(b.id))
	var value: Label = ap.values.restock
	b.restock = 1                    # an older rule
	ap.refresh(s)
	t.check(value.text == str(Automation.in_cap(b)) and value.text == str(least), "an older rule of 1 reads %s" % value.text)
	ap.minus.restock.pressed.emit()
	t.check(value.text.begins_with("auto"), "minus from there is auto: %s" % value.text)
	var low := 1 << 30
	for i in 300:
		ap.minus.restock.pressed.emit()
		if value.text.begins_with("auto"):
			break
		t.check(Automation.set_rule(c, int(b.id), "restock", int(value.text)) == "" and str(Automation.in_cap(b)) == value.text,
			"shown %s, kept %d" % [value.text, Automation.in_cap(b)])
		low = mini(low, int(value.text))
	t.check(low == least, "the lowest it shows is one batch: %d of %d" % [low, least])
	ap.queue_free()

# --- 4: a company whose building is gone ------------------------------------------------------------------------------

## A chartered town. Returns its sim, or null.
func _town(t):
	var s = Charter._sim()
	if Charter._hall(s) == 0:
		t.check(false, "setup: no Town Hall")
		return null
	Charter._send(s, CE.charter(s.tick))
	t.check(s.colony.econ != null and s.colony.econ.chartered(), "chartered")
	return s

## A company's farm on the map with 500 coins in the till. Returns [its number, its building] or [].
func _company(t, s) -> Array:
	var fx = Fix1222.new()
	var c = s.colony
	var e = c.econ
	var id: int = fx._econ(s, "farm", FIRM)
	if id == 0:
		t.check(false, "setup: no spot for a farm")
		return []
	var b = c.building(id)
	var own: int = DE.ACC_HH + DE.Cls.OWN
	var fid: int = e.firms.create("farm", fx._cell(b), own)
	b.eo = DE.ACC_FIRM + fid
	e.firms.activate(fid, 1)
	e.zoning.claim(fx._cell(b))
	e.firms.note_capital(fid, e.ledger.pay_upto(own, DE.ACC_FIRM + fid, 500 * DE.MILLS, DE.Tag.EQUITY_IN, DE.Cause.CHARTER))
	return [fid, b]

## Runs s (and z beside it) until the economy has begun its next hour.
func _next_hour(s, z = null) -> void:
	for i in DE.HOUR_TICKS + 1:
		s.step()
		if z != null:
			z.step()
		if s.colony.econ.shocks.is_empty():
			return

func _company_loses_its_building(t, fire: bool) -> void:
	var what := "burned" if fire else "besieged"
	var s = _town(t)
	if s == null:
		return
	var two := [_company(t, s), _company(t, s)]
	if two[0].is_empty() or two[1].is_empty():
		return
	var c = s.colony
	var e = c.econ
	var fid: int = two[0][0]
	var b: Dictionary = two[0][1]
	var cell: int = e.firms.cell[fid]
	t.check(e.check_invariants().is_empty(), "%s: the books are right before: %s" % [what, e.check_invariants()])
	var news0: int = e.news.seq()
	if fire:
		b.fire = 1
		c._release_all_for(int(b.id))
		c._remove_building(b)
	else:
		Siege._fall(s, c, 0, b)
	t.check(c.econ_building_at(cell) == null, "%s: the farm is gone" % what)
	# Somebody joins while the company has not heard yet.
	var z = _joined(t, s)
	t.check(s.state_hash() == z.state_hash(), "%s: same hash as a joiner before the hour" % what)
	_next_hour(s, z)
	t.check(e.firms.status[fid] != DE.FS_ACTIVE and e.firms.cell[fid] == -1, "%s: the company closed (status %d, lot %d)" % [what, e.firms.status[fid], e.firms.cell[fid]])
	t.check(not e.zoning.is_claimed(cell), "%s: its lot is free" % what)
	for a in e.firms.vacant:
		t.check(int(a[1]) != cell, "%s: no empty building is listed there" % what)
	var other: int = two[1][0]
	t.check(e.firms.status[other] == DE.FS_ACTIVE and e.firms.cell[other] >= 0, "%s: the company beside it goes on" % what)
	var said := ""
	for r in e.news.since(news0):
		if int(r.kind) == DE.NewsKind.FIRM_BANKRUPT and int(r.subject) == fid:
			said = e.news.text_of(r)
	t.check(said.contains("closed: its building %s" % ("burned down" if fire else "was destroyed")), "%s: the news says why: '%s'" % [what, said])
	for i in DE.SLOTS + 2:
		s.step()
		z.step()
	t.check(e.check_invariants().is_empty(), "%s: no money or goods made or lost: %s" % [what, e.check_invariants()])
	t.check(s.state_hash() == z.state_hash(), "%s: same hash as the joiner after it" % what)

func test_rel_fix_company_closes_when_its_building_burns(t) -> void:
	_company_loses_its_building(t, true)

func test_rel_fix_company_closes_when_a_siege_breaks_its_building(t) -> void:
	_company_loses_its_building(t, false)

## An empty company building that burns comes off the list too: nobody can take over a building that is not there.
func test_rel_fix_empty_company_building_burns(t) -> void:
	var s = _town(t)
	if s == null:
		return
	var a := _company(t, s)
	if a.is_empty():
		return
	var c = s.colony
	var e = c.econ
	var cell: int = e.firms.cell[a[0]]
	e.firms._bankrupt(e, a[0], DE.Cause.BANKRUPTCY)
	c.econ_abandon(cell, DE.Cause.BANKRUPTCY)      # (_bankrupt reaches the map only inside an hour)
	t.check(a[1].has("ab") and e.firms.vacant.any(func(v): return int(v[1]) == cell), "setup: it stands empty")
	a[1].fire = 1
	c._remove_building(a[1])
	_next_hour(s)
	t.check(not e.firms.vacant.any(func(v): return int(v[1]) == cell), "off the list")
	t.check(not e.zoning.is_claimed(cell), "the lot is free")
	t.check(e.check_invariants().is_empty(), "the books are right: %s" % [e.check_invariants()])

# --- 1 again: a panel read on one machine -----------------------------------------------------------------------------

## Machines that load the same save. On some of them a player has the Levels panel open (it asks for the spare power)
## before a generator grows, while it grows, or both. A company's check whether a home may grow must say the same on all.
func test_rel_fix_a_panel_never_decides_what_the_sim_sees(t) -> void:
	var r: Array = LevelsSim._arena(1212)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	c.tech.unlock_all(true)
	var g = LevelsSim._built(c, h, "coal_generator", 11, 12)
	var px: int = 11 + 2 + Power.reach_range(c)
	var pole = LevelsSim._built(c, h, "power_pole", px, 12)
	var home = LevelsSim._built(c, h, "stone_house", px - 2, 14)   # west of the arena's river
	if g == null or pole == null or home == null:
		t.check(false, "setup: generator %s, pole %s, home %s" % [g != null, pole != null, home != null])
		return
	home.lv = 3
	g.fuel = 500
	for i in 40:
		s.step()
	var asks := [[false, false], [true, false], [false, true], [true, true]]
	var sims: Array = asks.map(func(_a): return _joined(t, s))
	for i in sims.size():
		var k = sims[i].colony
		if asks[i][0]:
			Growth.power_look(k, k.building(int(home.id)), 4)
		var kg = k.building(int(g.id))
		LevelsSim._fill(k, kg, 2)
		var e: String = Levels.apply_upgrade(k, {"id": int(g.id), "to": 2})
		t.check(e == "" and int(kg.w) == 3, "%s: the generator's lot grows: '%s'" % [asks[i], e])
		if asks[i][1]:
			Growth.power_look(k, k.building(int(home.id)), 4)
	for part in ["at once", "a minute on"]:
		var want := []
		for i in sims.size():
			var k = sims[i].colony
			var kh = k.building(int(home.id))
			var got := [Growth.power_look(k, kh, 4), k.econ_desirability(Defs.tkey(int(kh.x), int(kh.y))), _nets(k), sims[i].state_hash()]
			if i == 0:
				want = got
				t.check(bool(got[0].grid) and int(got[0].add) > 0, "%s: the home is on the generator's grid: %s" % [part, got[0]])
			for j in got.size():
				t.check(str(got[j]) == str(want[j]), "%s, panel read %s: answer %d is %s, without a panel %s" % [part, asks[i], j, got[j], want[j]])
		if part == "at once":
			for z in sims:
				for n in 60:
					z.step()

# --- 6: the build list hears of the charter ---------------------------------------------------------------------------

## The build list is open while the charter is signed: no node was researched, yet every reason on it is the sim's own.
func scene_test_rel_fix_build_list_follows_the_charter(t) -> void:
	var s = Charter._sim()
	var c = s.colony
	for n in c.tech.nodes():
		if c.tech.node_stage(String(n.id)) <= 3:
			c.tech.unlock(String(n.id))
	if Charter._hall(s) == 0:
		t.check(false, "setup: no Town Hall")
		return
	var dock = BuildDock.new()
	t.root.add_child(dock)
	dock.refresh(s)
	var before := str(dock._chip_lock)
	var done: int = c.tech.done.size()
	_dock_is_true(t, dock, c, "before the charter")
	Charter._send(s, CE.charter(s.tick))
	t.check(c.tech.chartered and c.tech.done.size() == done, "signed, nothing researched")
	dock.refresh(s)
	t.check(str(dock._chip_lock) != before, "the reasons changed with the charter")
	_dock_is_true(t, dock, c, "after the charter")
	dock.queue_free()

func _dock_is_true(t, dock, c, what: String) -> void:
	var seen := 0
	for fam in dock._fam_kinds:
		for pr in dock._fam_kinds[fam]:
			if int(pr[1]) == Levels.base_level(String(pr[0])):
				continue
			var why: String = Levels.place_level_error(c, String(pr[0]), int(pr[1]))
			var shown := String(dock._chip_lock.get("%s:%d" % [pr[0], int(pr[1])], ""))
			t.check(shown.to_lower() == why.to_lower(), "%s, %s level %d: '%s', the sim says '%s'" % [what, pr[0], int(pr[1]), shown, why])
			seen += 1
	t.check(seen > 0, "%s: levels to look at" % what)

# --- 7, 8: the exchange page, companies and money of others -----------------------------------------------------------

## The page over an economy that has met two civilizations. Returns [screen, page, econ, world, the money test's helpers].
func _abroad(t) -> Array:
	var m = CivMoneyTest.new()
	var r: Array = m._world()
	r[1].trade.ids = [0, 1]
	m._days(r[0], r[1], 0, 8)
	var live = CivMoneyTest.LiveSim.new()
	live.colony.econ = r[0]
	var scr = EconScreen.new()
	t.root.add_child(scr)
	scr.open(live)
	scr.show_page("exchange")
	scr._poll()
	return [scr, scr.pages.exchange, r[0], r[1], m]

## 50 shares are left to buy, then 50 are left to sell: less than one press of the stepper, and both can be traded.
func scene_test_rel_fix_last_part_lot_abroad(t) -> void:
	var a := _abroad(t)
	var scr = a[0]
	var pg = a[1]
	var e = a[2]
	var row: Dictionary = a[4]._row(e, 1)
	(pg.tab_btns.abroad as Button).pressed.emit()
	(pg.abroad_rows[int(row.fid)].btn as Button).pressed.emit()
	for buy in [true, false]:
		row["gov_shares"] = (Exchange.foreign_left(row) + int(row.gov_shares) - 50) if buy else 50
		e.exchange._snap_ok = false        # as a trade does: the exchange lists the shares anew
		e._snap_dirty = true
		scr._poll()
		pg.share_step.set_value(100)
		pg._trade_state()
		var btn: Button = pg.buy_btn if buy else pg.sell_btn
		var what := "buy" if buy else "sell"
		var money: String = pg.money(50 * int(row.ask if buy else row.bid))
		t.check(not btn.disabled, "%s: the last 50 can go" % what)
		t.check(btn.tooltip_text.contains(" 50 shares") and btn.tooltip_text.contains(money), "%s: it names 50 shares for %s: %s" % [what, money, btn.tooltip_text])
		t.check(pg.d_hint.text.contains("%s 50 for " % what) or pg.d_hint.text.contains("%s 50 for " % what.capitalize()), "%s: the line says 50: %s" % [what, pg.d_hint.text])
		scr.sent.clear()
		var had: int = e.ledger.bal(DE.ACC_GOV)
		btn.pressed.emit()
		t.check(scr.sent.size() == 1 and int(scr.sent[0].n) == 50, "%s: one command for 50: %s" % [what, scr.sent])
		if scr.sent.size() == 1:
			t.check(e.apply_command(scr.sent[0], a[3]) == "", "%s: the sim takes it" % what)
		t.check(absi(e.ledger.bal(DE.ACC_GOV) - had) == 50 * int(row.ask if buy else row.bid), "%s: for that money" % what)
		scr._poll()
		pg._trade_state()
		t.check((Exchange.foreign_left(row) if buy else int(row.gov_shares)) == 0 and btn.disabled, "%s: none left, the button rests" % what)
	t.root.remove_child(scr)
	scr.free()

## A currency without a listed company shows nothing in the card, so its row cannot be pressed; the others still can.
func scene_test_rel_fix_currency_without_a_company(t) -> void:
	var a := _abroad(t)
	var pg = a[1]
	(pg.tab_btns.money as Button).pressed.emit()
	var gone: Button = pg.money_rows["civ:1"].btn
	t.check(not gone.disabled and not (pg.money_rows["civ:0"].btn as Button).disabled, "both have companies: both rows work")
	gone.pressed.emit()
	t.check(pg.d_name.text == a[4]._row(a[2], 1).name and gone.button_pressed, "the row shows its first company: %s" % pg.d_name.text)
	(pg.money_rows["civ:0"].btn as Button).pressed.emit()
	var first: String = pg.d_name.text
	a[3].civs.civs[1].alive = false
	a[4]._days(a[2], a[3], 8, 9)
	a[0]._poll()
	gone = pg.money_rows["civ:1"].btn
	t.check(a[4]._row(a[2], 1).is_empty() or int(a[4]._row(a[2], 1).get("gone", 0)) == 1, "its companies are gone")
	t.check(gone.disabled and not (pg.money_rows["civ:0"].btn as Button).disabled, "only the row without a company rests")
	pg._pick_money("civ:1")
	t.check(not gone.button_pressed and pg.d_name.text == first and (pg.money_rows["civ:0"].btn as Button).button_pressed,
		"the marked row and the card (%s) still belong together" % pg.d_name.text)
	t.root.remove_child(a[0])
	a[0].free()

# --- 9: stage 4 is the town charter -----------------------------------------------------------------------------------

## The two places that say why a stage 4 thing waits name what the player must do.
func test_rel_fix_stage_four_names_the_charter(t) -> void:
	var s = Charter._sim()
	var c = s.colony
	for n in c.tech.nodes():
		if c.tech.node_stage(String(n.id)) <= 3:
			c.tech.unlock(String(n.id))
	var said := "needs the town charter (Town Hall)"
	t.check(Levels.level_unlocked(c, "woodcutter", 4) == said, "a level 4 building: '%s'" % Levels.level_unlocked(c, "woodcutter", 4))
	t.check(c.tech.set_current("cement") == said, "research: '%s'" % c.tech.set_current("cement"))
	t.check(Levels.level_unlocked(c, "house", 6) == "needs stage 6", "later stages: '%s'" % Levels.level_unlocked(c, "house", 6))
	c.tech.chartered = true
	t.check(Levels.level_unlocked(c, "woodcutter", 4) != said and c.tech.set_current("cement") == "", "signed: no longer the reason")

# --- 2: a family's own level up ---------------------------------------------------------------------------------------

## A town of families before the charter: one with its own finished shelter and no open site starts its step to a house,
## with the goods in its claim. [sim, the family, the shelter]
func _family_step(t) -> Array:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(2)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	var c = s.colony
	for n in c.tech.nodes():
		if c.tech.node_stage(String(n.id)) <= 3:
			c.tech.unlock(String(n.id))
	c.stock[R.FOOD] = int(c.stock[R.FOOD]) + 400
	c.cit.pub[R.FOOD] += 400
	var last := "no family has a finished shelter"
	while int(s.tick) < 3 * Defs.DAY_TICKS:
		s.step()
		if int(s.tick) % 30 != 0:
			continue
		for b in c.buildings:
			var hid := int(b.get("own", 0))
			if hid <= 0 or not b.done or String(b.kind) != "shelter" or c.cit.hh.hungry[hid] > 0:
				continue
			if c.buildings.any(func(o): return not o.done and int(o.get("own", 0)) == hid):
				continue
			_goods(c, hid, 1)
			last = c.cit_host.cit_upgrade(int(b.id), hid, int(s.tick))
			if last == "":
				return [s, hid, b]
			_goods(c, hid, -1)
	t.check(false, "setup: no family could start a level up: %s" % last)
	return []

## The step's goods into the family's claim and the storage (dir 1), or out of both (-1).
func _goods(c, hid: int, dir: int) -> void:
	var need: Array = Levels.step_cost("shelter", 1)
	for r in need.size():
		var n: int = int(need[r]) * dir
		if n < 0:
			n = -mini(-n, c.cit.hh.claim(hid, r))
		c.stock[r] = int(c.stock[r]) + n
		c.cit.hh.add_claim(hid, r, n)

## `n` ticks with every grown member of the family kept at `job`. The tick its level up ended, or -1.
func _at_work(s, hid: int, b: Dictionary, job: int, target: int, n: int) -> int:
	var c = s.colony
	for i in n:
		for a in c.agents:
			if int(a.get("hh", 0)) == hid and int(a.get("ls", 0)) != 1 and (int(a.get("job", 0)) != job or int(a.get("jt", 0)) != target):
				c.cit_host.cit_set_job(int(a.id), job, target)
		s.step()
		if not b.has("up"):
			return int(s.tick)
	return -1

## Everybody in the family has work, by hand for the family or in the crew: its level up still ends.
func test_rel_fix_a_working_family_ends_its_level_up(t) -> void:
	for job in [DC.Job.COMMONS, DC.Job.CREW]:
		var w := _family_step(t)
		if w.is_empty():
			return
		var b: Dictionary = w[2]
		var end := _at_work(w[0], w[1], b, job, R.LOGS if job == DC.Job.COMMONS else 0, Defs.DAY_TICKS)
		t.check(end > 0 and String(b.kind) == "house", "job %d: the shelter is a house within a day: ended %d, now %s, delivered %s, work %s" % [
			job, end, b.kind, b.get("up_dl", []), b.get("up_prog", "-")])
		t.check(w[0].colony.cit.check_ledger() == "", "job %d: the books are right: '%s'" % [job, w[0].colony.cit.check_ledger()])

## The goods are gone from the claim before anybody carried them: it waits, takes nobody else's, and ends once they are
## back. Somebody who joins in the middle sees the same.
func test_rel_fix_a_level_up_waits_for_its_goods(t) -> void:
	var w := _family_step(t)
	if w.is_empty():
		return
	var s = w[0]
	var b: Dictionary = w[2]
	var need: Array = Levels.step_cost("shelter", 1)
	for r in need.size():
		if int(need[r]) > 0:
			var x: int = s.colony.cit.hh.claim(w[1], r)
			s.colony.stock[r] = int(s.colony.stock[r]) - x
			s.colony.cit.hh.add_claim(w[1], r, -x)
	t.check(_at_work(s, w[1], b, DC.Job.COMMONS, R.FOOD, 1200) == -1 and int(b.get("up_prog", -1)) == 0, "without its goods it waits")
	_goods(s.colony, w[1], 1)
	_same(t, s, "a family's level up under way", 300)
	var end := _at_work(s, w[1], b, DC.Job.COMMONS, R.FOOD, Defs.DAY_TICKS) if b.has("up") else int(s.tick)
	t.check(end > 0 and String(b.kind) == "house", "the goods are back: it ends (%d), now %s" % [end, b.kind])
