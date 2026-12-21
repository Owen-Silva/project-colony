extends RefCounted
## Lane trade: the Trade screen (ui/trade_screen.gd). Lists every met civ and the latest deals (newest first);
## its buttons emit exactly the right command (it never writes the sim); the menu unlocks at first contact;
## the no-contact state; refresh keeps its nodes until something changed and rebuilds the deal rows on a new deal.
## Buttons are pressed through their own `pressed` signal (what a click emits), only when visible and enabled.
## COLONY_TRADE_SCREEN=res://<path>.gd loads another screen script (used to prove these tests fail against
## deliberately broken copies); unset = the real screen.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Trade = preload("res://sim/trade.gd")
const Contract = preload("res://ui/contract.gd")
const CivMarks = preload("res://game/civ_marks.gd")
const Player = preload("res://sim/player.gd")
const R = Defs.Res
const DAY := Defs.DAY_TICKS
const SEED := 4242

static func _screen_script() -> Script:
	var p := OS.get_environment("COLONY_TRADE_SCREEN")
	return load(p if p != "" else "res://ui/trade_screen.gd")

static func _game():
	var s = Sim.new()
	s.new_game(SEED)
	return s

## Alive civs with a road to your crate, nearest first.
static func _by_dist(s) -> Array:
	var ids: Array = []
	for cid in s.civs.civ_ids():
		if s.trade.dist_of(cid) >= 0 and s.civs.life.civ[cid].alive:
			ids.append(cid)
	ids.sort_custom(func(a, b): return s.trade.dist_of(a) < s.trade.dist_of(b))
	return ids

## Run the trade system alone from event to event until `until` (as tests/test_trade.gd).
static func _run_trade(s, until: int) -> void:
	var guard := 0
	while guard < 100000:
		guard += 1
		var due: int = s.trade.next_due
		if due > until:
			break
		s.tick = maxi(s.tick, due)
		s.trade.step(s)
	s.tick = maxi(s.tick, until)

## One real barter deal with `cid`: the civ has food to spare, you have spare logs and lack food.
static func _deal(s, cid: int) -> bool:
	var c = s.civs.life.civ[cid]
	c.food = maxi(int(c.need), 1000) * 20
	c.goods = 0
	c.wealth = 1000000
	s.colony.stock[R.LOGS] = 150
	s.colony.stock[R.FOOD] = 20
	var tr = s.trade
	var p: Dictionary = tr.plan(s, cid, s.tick)
	if not bool(p.ok):
		return false
	var n0: int = tr.deals.size()
	tr._dispatch(s, cid, p, s.tick)
	tr.far_ticks = 1
	tr.caravans[tr.caravans.size() - 1].t1 = s.tick + 1     # skip the long road
	_run_trade(s, s.tick + 4000)
	return tr.deals.size() > n0

## The day clock in step with the ticks the trade run skipped.
static func _sync_clock(s) -> void:
	var a: int = Defs.START_DAY_TIME + int(s.tick)
	s.day = a / Defs.DAY_TICKS + 1
	s.day_time = a % Defs.DAY_TICKS

func _screen(t, s):
	var scr = _screen_script().new()
	scr.sim = s
	t.root.add_child(scr)
	return scr

func _drop(t, scr) -> void:
	t.root.remove_child(scr)
	scr.queue_free()

## Every Label text under `n`, joined (what the player reads in that card or row).
static func _texts(n: Node) -> String:
	var out := ""
	if n is Label:
		out += (n as Label).text + " | "
	for ch in n.get_children():
		out += _texts(ch)
	return out

static func _count(n: Node) -> int:
	var k := 1
	for ch in n.get_children():
		k += _count(ch)
	return k

func _click(t, b: Button, what: String) -> void:
	t.check(b != null and b.is_visible_in_tree() and not b.disabled, "%s can be clicked" % what)
	if b == null:
		return
	if b.toggle_mode:
		b.button_pressed = not b.button_pressed
	b.pressed.emit()

# --- Pure helpers ------------------------------------------------------------------------------

func test_trade_screen_text_helpers(t) -> void:
	var S = _screen_script()
	t.check(S.coins_text(8400) == "8.40" and S.coins_text(4500) == "4.50" and S.coins_text(0) == "0.00",
		"coin amounts in mills -> 2 decimals (%s, %s)" % [S.coins_text(8400), S.coins_text(4500)])
	t.check(S.where_text({"state": "no caravan on the road", "dist": 412}) == "412 tiles away. No caravan on the road.",
		"distance + caravan state: %s" % S.where_text({"state": "no caravan on the road", "dist": 412}))
	t.check(S.where_text({"state": "too far for caravans (3500 tiles)", "dist": 3500}) == "Too far for caravans (3500 tiles).",
		"too far: the state already says the distance")
	var s = _game()
	s.tick = 2 * Defs.DAY_TICKS
	_sync_clock(s)
	var now: String = S.when_text(s, s.tick)
	t.check(now == "Day %d  %s" % [int(s.day), now.right(5)] and now.begins_with("Day 3"), "deal time now: %s" % now)
	t.check(S.when_text(s, s.tick - Defs.DAY_TICKS).begins_with("Day 2"), "a deal a day ago: %s" % S.when_text(s, s.tick - Defs.DAY_TICKS))

# --- Scene tests (screen in the tree) ----------------------------------------------------------

func scene_test_trade_screen_lists_met_civs_and_deals(t) -> void:
	var s = _game()
	s.tick = Defs.DAY_TICKS
	var ids := _by_dist(s)
	t.check(ids.size() >= 2, "two civs to meet (%d)" % ids.size())
	if ids.size() < 2:
		return
	s.trade.meet(s, ids[0], "explored")
	s.trade.meet(s, ids[1], "caravan")
	t.check(_deal(s, ids[0]), "a real barter deal landed")
	s.trade.deals.append({"tick": s.tick, "civ": ids[1], "got": {R.IRON: 6}, "gave": {R.LOGS: 30},
		"coin_in": 4500, "coin_out": 8400, "how": "coin", "prices": {}})
	s.trade.version += 1
	_sync_clock(s)
	var scr = _screen(t, s)
	scr.open(s)
	var met: Array = s.trade.met_ids()
	t.check(scr.civ_cards.size() == met.size() and met.size() == 2, "one card per met civ (%d cards)" % scr.civ_cards.size())
	for i in mini(met.size(), scr.civ_cards.size()):
		var txt := _texts(scr.civ_cards[i])
		var nm := Trade.civ_name(s, int(met[i]))
		t.check(txt.contains(nm) and txt.contains("tiles away"), "card %d (met_ids order) shows %s: %s" % [i, nm, txt])
		t.check(txt.contains("Offers") and txt.contains("Wants") and (txt.contains("barter") or txt.contains("coin")),
			"card %d: offers, wants, coin or barter" % i)
	t.check(scr.deal_rows.size() == 2, "two deal rows (%d)" % scr.deal_rows.size())
	if scr.deal_rows.size() == 2:
		var newest := _texts(scr.deal_rows[0])
		var older := _texts(scr.deal_rows[1])
		t.check(newest.contains(Trade.civ_name(s, ids[1])) and newest.contains("for 8.40 coins") and newest.contains("for 4.50 coins")
			and newest.contains("6 Iron") and newest.contains("30 Logs"), "newest first: the coin deal: %s" % newest)
		var d: Dictionary = s.trade.deals[0]
		var ok := older.contains(Trade.civ_name(s, ids[0])) and older.contains("gave") and older.contains("got")
		for r in d.got:
			ok = ok and older.contains("%d %s" % [int(d.got[r]), String(Defs.RES_NAMES[r]).capitalize()])
		for r in d.gave:
			ok = ok and older.contains("%d %s" % [int(d.gave[r]), String(Defs.RES_NAMES[r]).capitalize()])
		t.check(ok, "the barter deal: who, gave and got with counts (%s; %s)" % [older, Trade.deal_text(d)])
	t.check(not scr.empty_label.is_visible_in_tree(), "no empty state once a civ is met")
	# a civ that died says so plainly
	s.civs.life.civ[ids[0]].alive = false
	s.trade.version += 1
	scr.refresh(s)
	var dead := _texts(scr.civ_cards[met.find(ids[0])]) if met.has(ids[0]) else ""
	t.check(dead.contains("Gone"), "dead civ: %s" % dead)
	_drop(t, scr)

func scene_test_trade_screen_buttons_emit_commands(t) -> void:
	var s = _game()
	var ids := _by_dist(s)
	s.trade.meet(s, ids[0], "explored")
	var scr = _screen(t, s)
	scr.open(s)
	var got: Array = []
	scr.command.connect(func(c): got.append(c))
	var tr = s.trade
	var k_logs: int = tr.keep_of(s.colony, R.LOGS)
	var k_stone: int = tr.keep_of(s.colony, R.STONE)
	t.check(scr.levers.size() == Defs.RES_COUNT, "one lever row per good (%d)" % scr.levers.size())
	t.check(scr.levers[R.LOGS].keep.text == "auto (%d)" % k_logs, "auto shows its level: %s" % scr.levers[R.LOGS].keep.text)
	t.check(not scr.levers[R.LOGS].auto.is_visible_in_tree(), "no 'auto' button while already on auto")
	t.check(scr.defaults_button.disabled, "Defaults greyed while everything is default")

	_click(t, scr.levers[R.LOGS].plus, "Logs +")
	t.check(got.size() == 1 and got[0] == Trade.cmd_policy(R.LOGS, k_logs + scr.STEP), "+ from auto: keep %d + %d (%s)" % [k_logs, scr.STEP, got])
	_click(t, scr.levers[R.STONE].minus, "Stone -")
	t.check(got.size() == 2 and got[1] == Trade.cmd_policy(R.STONE, k_stone - scr.STEP), "- from auto (%s)" % [got.back()])
	_click(t, scr.levers[R.STONE].sell, "Stone Sell")
	t.check(got.size() == 3 and got[2] == Trade.cmd_policy(R.STONE, null, false), "Sell yes -> no (%s)" % [got.back()])
	_click(t, scr.levers[R.MEAT].buy, "Meat Buy")
	t.check(got.size() == 4 and got[3] == Trade.cmd_policy(R.MEAT, null, null, false), "Buy yes -> no (%s)" % [got.back()])
	t.check(tr.keep[R.LOGS] == -1 and tr.sell[R.STONE] and tr.buy[R.MEAT], "the screen never wrote the sim itself")
	t.check(scr.levers[R.STONE].sell.button_pressed, "the toggle shows the sim's state until the sim has the change")

	for c in got:                      # what main does: the sim applies them
		tr.apply_cmd(s, c)
	scr.refresh(s)
	t.check(scr.levers[R.LOGS].keep.text == str(k_logs + scr.STEP), "keep shows the set level: %s" % scr.levers[R.LOGS].keep.text)
	t.check(not scr.levers[R.STONE].sell.button_pressed and not scr.levers[R.MEAT].buy.button_pressed, "toggles follow the sim")
	_click(t, scr.levers[R.LOGS].plus, "Logs + again")
	t.check(got.size() == 5 and got[4] == Trade.cmd_policy(R.LOGS, k_logs + 2 * scr.STEP), "+ from a set level (%s)" % [got.back()])
	_click(t, scr.levers[R.LOGS].auto, "Logs auto")
	t.check(got.size() == 6 and got[5] == Trade.cmd_policy(R.LOGS, -1), "auto -> keep -1 (%s)" % [got.back()])
	_click(t, scr.levers[R.STONE].sell, "Stone Sell again")
	t.check(got.size() == 7 and got[6] == Trade.cmd_policy(R.STONE, null, true), "Sell no -> yes (%s)" % [got.back()])
	_click(t, scr.defaults_button, "Defaults")
	t.check(got.size() == 8 and got[7] == Trade.cmd_reset(), "Defaults -> reset (%s)" % [got.back()])
	tr.apply_cmd(s, got[7])
	scr.refresh(s)
	t.check(scr.levers[R.LOGS].keep.text.begins_with("auto") and scr.levers[R.STONE].sell.button_pressed and scr.defaults_button.disabled,
		"after reset: auto, Sell yes, Defaults greyed")
	_drop(t, scr)

func scene_test_trade_screen_menu_unlock_and_empty_state(t) -> void:
	var bare = _screen_script().new()
	t.check(not bare.menu_unlocked(), "no sim: locked")
	bare.free()
	var s = _game()
	var scr = _screen(t, s)
	t.check(not scr.menu_unlocked(), "locked before contact")
	t.check(scr.menu_hint() == "Meet another civilization to trade", "hint: %s" % scr.menu_hint())
	scr.open(s)
	t.check(scr.is_open() and scr.empty_label.is_visible_in_tree() and scr.empty_label.text.contains("not met"),
		"empty state shown with no civ met")
	t.check(scr.civ_cards.is_empty() and scr.deal_rows.is_empty(), "no cards, no deal rows")
	t.check(_texts(scr.panel).contains("No deals yet"), "no deals yet line")
	s.trade.meet(s, _by_dist(s)[0], "migrants")
	t.check(scr.menu_unlocked(), "unlocked after first contact")
	scr.refresh(s)
	t.check(not scr.empty_label.is_visible_in_tree() and scr.civ_cards.size() == 1, "the card replaces the empty state")
	scr.close()
	t.check(not scr.is_open() and not scr.root.visible, "closed")
	_drop(t, scr)

func scene_test_trade_screen_refresh_keeps_nodes_rebuilds_on_deal(t) -> void:
	var s = _game()
	s.tick = Defs.DAY_TICKS
	var ids := _by_dist(s)
	s.trade.meet(s, ids[0], "explored")
	t.check(_deal(s, ids[0]), "a real barter deal landed")
	_sync_clock(s)
	var scr = _screen(t, s)
	scr.open(s)
	var card = scr.civ_cards[0]
	var row = scr.deal_rows[0] if not scr.deal_rows.is_empty() else null
	var plus = scr.levers[R.LOGS].plus
	var n0 := _count(scr)
	scr.refresh(s)
	scr.refresh(s)
	t.check(is_same(scr.civ_cards[0], card) and row != null and is_same(scr.deal_rows[0], row) and is_same(scr.levers[R.LOGS].plus, plus),
		"refresh without changes keeps the same card, deal row and buttons")
	t.check(_count(scr) == n0, "no nodes added or removed (%d -> %d)" % [n0, _count(scr)])
	s.colony.stock[R.STONE] = 77
	scr.refresh(s)
	t.check(scr.levers[R.STONE].have.text == "77" and is_same(scr.civ_cards[0], card) and _count(scr) == n0,
		"a stock change updates the number in place")
	# a new deal: rows rebuilt, newest on top
	s.tick += 300
	s.trade.deals.append({"tick": s.tick, "civ": ids[0], "got": {R.MEAT: 7}, "gave": {R.STONE: 12},
		"coin_in": 0, "coin_out": 0, "how": "barter", "prices": {}})
	s.trade.version += 1
	scr.refresh(s)
	t.check(scr.deal_rows.size() == 2, "two deal rows after the new deal (%d)" % scr.deal_rows.size())
	var top := _texts(scr.deal_rows[0]) if not scr.deal_rows.is_empty() else ""
	t.check(top.contains("7 Meat") and top.contains("12 Stone"), "the new deal is on top: %s" % top)
	t.check(row != null and not is_same(scr.deal_rows[0], row) and row.is_queued_for_deletion(), "old rows replaced")
	t.check(is_same(scr.civ_cards[0], card), "civ card kept (met set unchanged)")
	# a new world: everything follows the new sim
	var s2 = _game()
	scr.sim = s2
	scr.refresh(s2)
	t.check(scr.civ_cards.is_empty() and scr.deal_rows.is_empty() and scr.empty_label.is_visible_in_tree(),
		"new world: cards and deals of the old one gone")
	_drop(t, scr)

# --- Civ news in the News tab (lane civ-news) ------------------------------------------------------

## A world on day 21 with an empty news log and nobody met: [sim, a, b, c] (three civ ids).
static func _news_world() -> Array:
	var s = _game()
	s.tick = 20 * DAY
	_sync_clock(s)
	s.civs.life.news.clear()
	s.trade.news.clear()
	s.trade.met.clear()
	var ids: Array = s.civs.civ_ids()
	return [s, ids[0], ids[1], ids[2]]

## Put one event in the civs' log as civ_life._event writes it.
static func _ev(s, days_ago: float, cid: int, kind: String, text: String) -> void:
	s.civs.life.news.append([int(s.tick - days_ago * DAY), cid, kind, text])

static func _nm(s, cid: int) -> String:
	return String(s.civs.civs[cid].name)

static func _meet(s, cid: int) -> void:
	s.trade.met[cid] = {"tick": s.tick, "how": "explored"}

func _line(t, s, want: String, what: String) -> void:
	var ls: Array = _screen_script().civ_lines(s, Contract.trade(s))
	var got: String = ls[0].text if not ls.is_empty() else "(no line)"
	t.check(got == want, "%s: '%s' (want '%s')" % [what, got, want])

func test_trade_screen_civ_news_met_only_newest_first(t) -> void:
	var w := _news_world()
	var s = w[0]
	var S = _screen_script()
	t.check(S.news_lines(s).is_empty() and S.news_lines(null).is_empty(), "no news, nobody met: an empty list")
	_ev(s, 5, w[1], "famine", "Famine in %s: the winter stores ran out" % _nm(s, w[1]))
	_ev(s, 4, w[2], "growth", "%s grew into a village (120 people)" % _nm(s, w[2]))
	_ev(s, 2, w[1], "decline", "%s shrank to a camp (30 people): hard times" % _nm(s, w[1]))
	t.check(S.news_lines(s).is_empty(), "nobody met: civ events are not shown")
	_meet(s, w[1])
	s.trade.news.append({"tick": s.tick - 3 * DAY, "civ": w[1], "text": "A caravan left"})
	var ls: Array = S.news_lines(s)
	t.check(ls.size() == 3, "met one civ: its two events and the caravan (%d)" % ls.size())
	if ls.size() == 3:
		t.check(ls[0].text == "%s shrank to a camp (30 people): hard times." % _nm(s, w[1]) and ls[1].text == "A caravan left"
			and ls[2].text == "Famine in %s: the winter stores ran out." % _nm(s, w[1]), "newest first, trade and civ news mixed: %s" % [ls])
	_meet(s, w[2])
	ls = S.news_lines(s)
	t.check(ls.size() == 4 and ls[2].text.contains("grew into a village"), "meeting the other civ adds its line in its place")
	s.civs.life = null
	t.check(S.news_lines(s).size() == 1, "a world without civ life: trade news only")

func test_trade_screen_civ_news_never_names_unmet_civs(t) -> void:
	var w := _news_world()
	var s = w[0]
	var a: int = w[1]
	var b: int = w[2]
	var an := _nm(s, a)
	var bn := _nm(s, b)
	_meet(s, a)
	var cases := [
		["emigrants", "12 people left %s for %s: overcrowding" % [an, bn], "12 people left %s for %%s: home was too crowded." % an],
		["emigrants", "9 people left %s for %s: food from %s stopped coming" % [an, bn, bn], "9 people left %s for %%s: food from %%s stopped coming." % an],
		["immigrants", "7 people from %s settled in %s (famine)" % [bn, an], "7 people from %%s settled in %s, fleeing famine." % an],
		["crash", "Crash in %s: its imports stopped (%s has fallen)" % [an, bn], "%s stopped getting its imports: %%s has fallen." % an],
		["famine", "Famine in %s: food from %s stopped coming" % [an, bn], "Famine in %s: food from %%s stopped coming." % an],
		["collapse", "%s has fallen (trade with %s stopped); its settlements lie in ruins" % [an, bn], "%s has fallen (trade with %%s stopped); its settlements lie in ruins." % an],
	]
	for met in [false, true]:
		if met:
			_meet(s, b)
		for c in cases:
			s.civs.life.news.clear()
			_ev(s, 1, a, c[0], c[1])
			_line(t, s, String(c[2]).replace("%s", bn if met else "another land"), "%s, other civ %s" % [c[0], "met" if met else "not met"])
	s.trade.met.erase(b)
	s.civs.life.news.clear()
	_ev(s, 1, a, "emigrants", "4 people left %s for Nowhere Known: unrest" % an)
	_line(t, s, "4 people left %s for another land: unrest at home." % an, "a destination nobody has now is not named")

func test_trade_screen_civ_news_groups_and_caps(t) -> void:
	var w := _news_world()
	var s = w[0]
	var a: int = w[1]
	var an := _nm(s, a)
	var S = _screen_script()
	_meet(s, a)
	for d in [12, 4, 3, 1]:
		_ev(s, d, a, "harvest", "Bad harvest in %s: the spring rains failed (40%% of a normal crop)" % an)
	var ls: Array = S.civ_lines(s, s.trade)
	t.check(ls.size() == 2 and ls[0].text == "%s had 3 bad harvests over 4 days." % an, "3 of 4 bad harvests in one line: %s" % [ls])
	t.check(ls.size() == 2 and ls[1].text.begins_with("Bad harvest in") and String(ls[0].tip).split("\n").size() == 3
		and String(ls[0].tip).begins_with(S.when_text(s, s.tick - DAY)), "the old one stays its own line; the tooltip lists the three")
	s.civs.life.news.clear()
	_ev(s, 3, a, "emigrants", "10 people left %s for your colony: famine" % an)
	_ev(s, 2, a, "emigrants", "5 people left %s for your colony: unrest" % an)
	_line(t, s, "15 people left %s for your colony in 2 groups over 2 days." % an, "people counted together")
	s.civs.life.news.clear()
	_ev(s, 6, a, "famine", "Famine in %s: the winter stores ran out" % an)
	_ev(s, 5, a, "famine_end", "The famine in %s is over after 1 days" % an)
	_line(t, s, "The famine in %s is over after 1 day." % an, "a famine and its end are one line")
	_ev(s, 4, a, "famine", "Famine in %s: the winter stores ran out" % an)
	_line(t, s, "Famine struck %s 2 times over 3 days." % an, "a second famine is counted")
	s.civs.life.news.clear()
	_ev(s, 1, a, "scattered", "1 people walked home to fallen %s and scattered" % an)
	_line(t, s, "1 person walked home to fallen %s and scattered." % an, "one person")
	# 9 kinds of civ news against plenty of trade news: trade keeps half
	s.civs.life.news.clear()
	for cid in s.civs.civ_ids():
		_meet(s, cid)
		for k in ["growth", "harvest", "crash"]:
			_ev(s, 1, cid, k, "%s x" % _nm(s, cid))
	t.check(S.news_lines(s).size() == mini(S.NEWS_ROWS, 3 * s.civs.civ_ids().size()), "no trade news: civ news may fill the tab")
	for i in 20:
		s.trade.news.append({"tick": s.tick - 3 * DAY + i, "civ": a, "text": "T%d" % i})
	ls = S.news_lines(s)
	var tn := 0
	for e in ls:
		tn += 1 if String(e.text).begins_with("T") else 0
	t.check(ls.size() == S.NEWS_ROWS and tn == S.NEWS_ROWS / 2, "older trade news keeps %d of %d rows" % [tn, ls.size()])

## The sim's own events, two years of them, with half of the civs met: every line is about a met civ, no text names an
## unmet one, and every number in a single-event line is in the event.
func test_trade_screen_civ_news_true_to_the_sim(t) -> void:
	var S = _screen_script()
	var kinds := {}
	var leaks := 0
	var wrong := 0
	var lines := 0
	var num := RegEx.create_from_string("[0-9]+")
	for sd in [SEED, 77]:
		var s = Sim.new()
		s.new_game(sd)
		var ids: Array = s.civs.civ_ids()
		var unmet: Array = []
		s.trade.met.clear()
		for i in ids.size():
			if i % 2 == 0:
				_meet(s, ids[i])
			else:
				unmet.append(_nm(s, ids[i]))
		for step in 12:
			s.tick += 2 * DAY
			_sync_clock(s)
			s.civs.advance_to(s.tick)
			for e in S.civ_lines(s, s.trade):
				lines += 1
				var all := "%s\n%s" % [e.text, e.tip]
				if not s.trade.is_met(int(e.civ)):
					leaks += 1
				for u in unmet:
					var inside := false              # an unmet name that is part of a met one is no leak
					for m in ids:
						inside = inside or (s.trade.is_met(m) and _nm(s, m).contains(u))
					if all.contains(u) and not inside:
						leaks += 1
						t.check(false, "names unmet %s: %s" % [u, all])
				if e.tip != e.text:
					continue
				var raw := ""
				for r in s.civs.life.news:
					if int(r[0]) == int(e.tick) and int(r[1]) == int(e.civ):
						kinds[r[2]] = true
						raw += String(r[3]) + "\n"
				for x in num.search_all(String(e.text)):
					if not raw.contains(x.get_string()):
						wrong += 1
				if raw == "" or not String(e.text).contains(_nm(s, int(e.civ))) or String(e.text).contains("%"+"s"):
					wrong += 1
	t.check(lines > 0 and leaks == 0 and wrong == 0, "%d lines from the sim, kinds %s: %d leaks, %d not true to the event" % [lines, kinds.keys(), leaks, wrong])

func test_trade_screen_civ_news_per_player_and_after_load(t) -> void:
	var w := _news_world()
	var s = w[0]
	var S = _screen_script()
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null, "a second player landed")
	if p == null:
		return
	var a: int = w[1]
	var b: int = w[2]
	s.players[0].trade.met.clear()
	s.players[1].trade.met.clear()
	s.players[0].trade.met[a] = {"tick": 0, "how": "explored"}
	s.players[1].trade.met[b] = {"tick": 0, "how": "explored"}
	_ev(s, 2, a, "emigrants", "8 people left %s for Free Folk: unrest" % _nm(s, a))
	_ev(s, 1, b, "emigrants", "6 people left %s for Free Folk: unrest" % _nm(s, b))
	Contract.me_override = 0
	var l0: Array = S.civ_lines(s, Contract.trade(s))
	Contract.me_override = 1
	var l1: Array = S.civ_lines(s, Contract.trade(s))
	Contract.me_override = -1
	t.check(l0.size() == 1 and l0[0].text == "8 people left %s for another land: unrest at home." % _nm(s, a),
		"player 0 sees only the civ they met, and not the player they have not met: %s" % [l0])
	t.check(l1.size() == 1 and l1[0].text == "6 people left %s for your colony: unrest at home." % _nm(s, b),
		"player 1 sees only theirs, and their own colony: %s" % [l1])
	s.players[0].trade.met[Player.civ_id_of(1)] = {"tick": 0, "how": "explored"}
	_line(t, s, "8 people left %s for Free Folk: unrest at home." % _nm(s, a), "a met player is named")
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(JSON.stringify(S.news_lines(s2)) == JSON.stringify(S.news_lines(s)) and not S.news_lines(s2).is_empty(),
		"a loaded save shows the same news: %s" % [S.news_lines(s2)])

## Stands in for game/main.gd: the map key's way in and the map's centre.
class FakeMap extends Node2D:
	var at := Vector2(-1, -1)
	func center_on(x: float, y: float) -> void:
		at = Vector2(x, y)

class FakeMenus:
	func slot_of(id: String) -> int:
		return 2 if id == "map" else -1

class FakeMain extends Node:
	var map_view := FakeMap.new()
	var menus := FakeMenus.new()
	var pressed: Array = []
	func _init() -> void:
		map_view.visible = false
		add_child(map_view)
	func press_menu(i: int) -> void:
		pressed.append(i)
		map_view.visible = true

func scene_test_trade_screen_civ_news_rows_and_map_jump(t) -> void:
	var w := _news_world()
	var s = w[0]
	var a: int = w[1]
	var b: int = w[2]
	_meet(s, a)
	_meet(s, b)
	_ev(s, 2, a, "growth", "%s grew into a town (300 people)" % _nm(s, a))
	_ev(s, 1, b, "growth", "%s grew into a town (310 people)" % _nm(s, b))
	var cap := -1
	for sid in s.civs.sets:
		if int(s.civs.sets[sid].civ) == a and (cap < 0 or int(s.civs.sets[sid].idx) == 0):
			cap = sid
	var st: Dictionary = s.civs.sets[cap]
	var main := FakeMain.new()
	t.root.add_child(main)
	var scr = _screen_script().new()
	scr.sim = s
	main.add_child(scr)
	scr.open(s)
	_click(t, scr.news_tab, "the News tab")
	scr.refresh(s)
	t.check(scr.news_rows.size() == 2, "two rows (%d)" % scr.news_rows.size())
	if scr.news_rows.size() != 2:
		t.root.remove_child(main)
		main.queue_free()
		return
	t.check(_texts(scr.news_rows[0]).contains(_nm(s, b)) and _texts(scr.news_rows[1]).contains("%s grew into a town (300 people)." % _nm(s, a)), "rows in order")
	var first = scr.news_rows[0]
	for i in 5:
		scr.refresh(s)
	t.check(is_same(scr.news_rows[0], first), "no change: the rows are kept")
	t.check(scr.news_rows[1].gui_input.get_connections().is_empty() and not String(scr.news_rows[1].tooltip_text).contains("map"),
		"not found yet: the line does not open the map")
	scr._show_on_map(a)
	t.check(main.pressed.is_empty(), "and nothing gives its place away")
	CivMarks.of(s).marks[cap] = {"sid": cap, "civ": a, "x": int(st.x), "y": int(st.y), "capital": true, "known": true}
	scr.refresh(s)
	t.check(not is_same(scr.news_rows[0], first), "a settlement found: rows rebuilt")
	var row = scr.news_rows[1]
	t.check(not row.gui_input.get_connections().is_empty() and scr.news_rows[0].gui_input.get_connections().is_empty(), "only the found civ's line can be clicked")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	row.gui_input.emit(click)
	scr._show_on_map(a)                     # the click's deferred call, now
	t.check(main.pressed == [2] and main.map_view.at == Vector2(int(st.x) + 0.5, int(st.y) + 0.5), "the map opens on the civ: %s" % main.map_view.at)
	_ev(s, 0, a, "harvest", "Bad harvest in %s: the spring rains failed (40%% of a normal crop)" % _nm(s, a))
	scr.refresh(s)
	t.check(scr.news_rows.size() == 3 and _texts(scr.news_rows[0]).contains("Bad harvest"), "a new event: a new row on top")
	t.root.remove_child(main)
	main.queue_free()
