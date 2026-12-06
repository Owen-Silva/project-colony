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
const R = Defs.Res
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
