extends RefCounted
## Lane civs-d1 (sim/econ/civ_money.gd): every civilisation we have met has its own named currency and one to three
## companies on our exchange, both driven by its real days (civs.macro). Names, who shows up when, the unchanged
## digest without them, the rate and prices following the civ's economy, share trades and dividends to the mill, no
## gain from trading back and forth, the fall of a civ, saves, two machines, and the real buttons of the exchange page.

const DE = preload("res://sim/econ/defs_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Sim = preload("res://sim/sim.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const CivMoney = preload("res://sim/econ/civ_money.gd")
const Exch = preload("res://sim/econ/exchange.gd")
const LC = preload("res://sim/civs/life_constants.gd")
const EconScreen = preload("res://ui/econ/econ_screen.gd")
const Page = preload("res://ui/econ/page_exchange.gd")

const SEEDS := [424242, 7, 1234, 99001]
const DAYS := 60
const NORMAL := {"name": "Oakmoor", "alive": true, "tech": 4, "pop": 300, "stab": 70, "wealth": 200000, "need": 60000,
	"food_out": 66000, "goods_out": 9000, "food_price": 100, "goods_price": 300}

## The civilisations as the economy sees them: macro days the test writes by hand.
class Civs extends RefCounted:
	var seed := 31
	var civs := {}
	func macro(id: int) -> Dictionary:
		return civs.get(id, {})
	func civ_ids() -> Array:
		var a := civs.keys()
		a.sort()
		return a

class Trade extends RefCounted:
	var ids: Array = []
	func met_ids() -> Array:
		return ids

class World extends Host:
	var civs = Civs.new()
	var trade = Trade.new()

## A chartered economy with an open exchange in a world of civs 0, 1, 2 (none met). Returns [econ, world].
func _world(seed: int = 5, open := true) -> Array:
	var w := World.new(seed, 2000)
	for id in 3:
		var m: Dictionary = NORMAL.duplicate()
		m.name = ["Oakmoor", "Brindle", "Saltreach"][id]
		w.civs.civs[id] = m
	var e = Econ.new()
	e.charter(w.colony.econ_charter_input(), 0)
	e.exchange.is_open = open
	return [e, w]

## The day-end part of the economy that this lane runs, days d0..d1-1 (the same order as econ.gd slot 11).
func _days(e, w, d0: int, d1: int, each: Callable = Callable()) -> void:
	for d in range(d0, d1):
		if each.is_valid():
			each.call(d)
		e.sim = w
		CivMoney.day(e, d)
		e.fx.day(d)
		CivMoney.quotes(e)
		if (d + 1) % DE.QUARTER_DAYS == 0:
			CivMoney.quarter(e)
		e.sim = null
	e._snap_dirty = true

func _row(e, cid: int, slot: int = 0) -> Dictionary:
	return e.exchange.foreign_row(CivMoney.BASE + cid * 4 + slot)

# --- Names ----------------------------------------------------------------------------------------------------

func test_civ_money_names_fixed_unique_never_ours(t) -> void:
	var names := {}
	for seed in range(1, 60):
		var e = _named(seed)
		var ids := range(10)
		var used := {e.currency.name().to_lower(): true}
		var syms := {e.currency.symbol(): true}
		for id in ids:
			var a: Array = e.currency.civ_money(seed, ids, id)
			t.check(a == e.currency.civ_money(seed, ids, id) and a.size() == 2, "seed %d civ %d: the same name twice" % [seed, id])
			t.check(not used.has(String(a[0]).to_lower()) and not syms.has(a[1]), "seed %d civ %d: %s is new" % [seed, id, a])
			used[String(a[0]).to_lower()] = true
			syms[a[1]] = true
			names[a[0]] = true
	t.check(names.size() > 100, "the names vary between worlds (%d different)" % names.size())

func _named(seed: int):
	var e = Econ.new()
	e.charter(Host.new(seed, 200).colony.econ_charter_input(), 0)
	return e

# --- Who shows up, and what stays exactly as it was -----------------------------------------------------------------

func test_civ_money_only_met_civs(t) -> void:
	var r := _world()
	var e = r[0]
	var w = r[1]
	_days(e, w, 0, 3)
	t.check(e.fx.ids.is_empty() and e.exchange.foreign.is_empty(), "nobody met: nothing listed")
	w.trade.ids = [1]
	_days(e, w, 3, 6)
	t.check(e.fx.ids == ["civ:1"] and e.fx.owner == ["Brindle"], "met Brindle only: %s %s" % [e.fx.ids, e.fx.owner])
	t.check(e.exchange.foreign.all(func(x): return x.civ == "civ:1" and x.owner == "Brindle"), "companies of Brindle only")
	t.check(e.exchange.foreign.size() == 3, "an industrial civ has 3 companies: %d" % e.exchange.foreign.size())
	w.civs.civs[0].tech = 0
	w.trade.ids = [0, 1]
	_days(e, w, 6, 7)
	t.check(not _row(e, 0).is_empty() and _row(e, 0, 1).is_empty(), "a young civ has its farms only")
	w.civs.civs[0].tech = 2
	_days(e, w, 7, 8)
	t.check(not _row(e, 0, 1).is_empty() and _row(e, 0, 2).is_empty(), "its crafts list when it learns them")
	var syms := {}
	for x in e.exchange.foreign:
		t.check(not syms.has(x.sym), "symbol %s used once" % x.sym)
		syms[x.sym] = true

func test_civ_money_digest_unchanged_without_it(t) -> void:
	for met in [false, true]:
		# met but no exchange, or an exchange but nobody met: the same bytes as a world with no civs at all
		var r := _world(5, not met)
		r[1].trade.ids = [0, 1, 2] if met else []
		var bare = Host.new(5, 2000)
		var b = Econ.new()
		b.charter(bare.colony.econ_charter_input(), 0)
		b.exchange.is_open = not met
		for i in 24 * 4:
			r[0].hour(r[1])
			b.hour(bare)
		t.check(r[0].canonical() == b.canonical(), "the economy's bytes are unchanged (met %s)" % met)
		t.check(not (r[0].fx.to_dict() as Dictionary).has("civ"), "no new key in the save")

## The whole economy's hours, with the exchange open and civs met: the ledger balances every hour.
func test_civ_money_full_hours_keep_the_books(t) -> void:
	var r := _world()
	var e = r[0]
	e.debug_checks = true
	r[1].trade.ids = [0, 2]
	for i in 24 * 7:
		e.hour(r[1])
		if i == 24 * 2:
			t.check(e.apply_command(CE.buy_shares(0, CivMoney.BASE, 100), r[1]) == "", "bought in a running economy")
	t.check(e.fx.ids == ["civ:0", "civ:2"], "both joined at day end: %s" % [e.fx.ids])
	t.check(e.inv_fail == 0 and e.ledger.check().is_empty(), "books balance: %d %s" % [e.inv_fail, e.inv_first])

# --- The civ's economy drives both ----------------------------------------------------------------------------------

func test_civ_money_rate_and_price_follow_the_economy(t) -> void:
	var r := _world()
	var e = r[0]
	var w = r[1]
	w.trade.ids = [0, 1]
	_days(e, w, 0, 10)
	var rate0: int = e.fx.rate_bp("civ:0")
	var other0: int = e.fx.rate_bp("civ:1")
	var px0 := int(_row(e, 0).price)
	var oth_px := int(_row(e, 1).price)
	# Oakmoor's harvest halves and food triples in price; Brindle carries on as before
	w.civs.civs[0].food_out = 33000
	w.civs.civs[0].food_price = 300
	w.civs.civs[0].stab = 25
	_days(e, w, 10, 30)
	t.check(e.fx.rate_bp("civ:0") < rate0 * 95 / 100, "Oakmoor's money falls: %d -> %d" % [rate0, e.fx.rate_bp("civ:0")])
	t.check(e.fx.rate_bp("civ:1") == other0, "Brindle's stays: %d -> %d" % [other0, e.fx.rate_bp("civ:1")])
	t.check(int(_row(e, 0).price) < px0 * 90 / 100, "its farms fall: %d -> %d" % [px0, _row(e, 0).price])
	t.check(int(_row(e, 1).price) == oth_px, "Brindle's farms stay: %d -> %d" % [oth_px, _row(e, 1).price])
	t.check(int(_row(e, 0).lq) < int(_row(e, 1).lq), "its farms earn less: %d against %d" % [_row(e, 0).lq, _row(e, 1).lq])
	var low: int = e.fx.rate_bp("civ:0")
	w.civs.civs[0] = w.civs.civs[1].duplicate()
	w.civs.civs[0].name = "Oakmoor"
	_days(e, w, 30, 70)
	t.check(e.fx.rate_bp("civ:0") > low, "and rises again with the harvest: %d -> %d" % [low, e.fx.rate_bp("civ:0")])

func test_civ_money_a_bad_quarter_pays_no_dividend(t) -> void:
	var r := _world()
	var e = r[0]
	var w = r[1]
	w.trade.ids = [0]
	_days(e, w, 0, 4)
	t.check(e.apply_command(CE.buy_shares(0, CivMoney.BASE, 200), w) == "", "bought 200")
	var g0: int = e.ledger.bal(DE.ACC_GOV)
	var a0: int = e.ledger.bal(e.fx.account("civ:0"))
	_days(e, w, 4, 6)
	var pay: int = int(_row(e, 0).dv) * 200 * e.fx.rate_bp("civ:0") / DE.BP
	t.check(int(_row(e, 0).lq) > 0 and pay > 0, "a good quarter: profit %d, dividend %d" % [_row(e, 0).lq, pay])
	t.check(e.ledger.bal(DE.ACC_GOV) == g0 + pay and e.ledger.bal(e.fx.account("civ:0")) == a0 - pay, "the treasury got exactly that")
	w.civs.civs[0].food_out = 5000
	g0 = e.ledger.bal(DE.ACC_GOV)
	_days(e, w, 6, 9)
	t.check(int(_row(e, 0).lq) < 0 and int(_row(e, 0).dv) == 0 and e.ledger.bal(DE.ACC_GOV) == g0,
		"a lost harvest: a loss of %d and no dividend" % _row(e, 0).lq)

# --- Trades -----------------------------------------------------------------------------------------------------

func test_civ_money_trades_move_the_right_money(t) -> void:
	var r := _world()
	var e = r[0]
	var w = r[1]
	w.trade.ids = [0, 1]
	_days(e, w, 0, 5)
	var fid := CivMoney.BASE + 4
	var row := _row(e, 1)
	var acc: int = e.fx.account("civ:1")
	t.check(acc != e.fx.account("civ:0"), "each currency settles through its own account")
	var g: int = e.ledger.bal(DE.ACC_GOV)
	var a: int = e.ledger.bal(acc)
	t.check(e.apply_command(CE.buy_shares(0, fid, 100), w) == "", "buy 100")
	t.check(e.ledger.bal(DE.ACC_GOV) == g - 100 * int(row.ask) and e.ledger.bal(acc) == a + 100 * int(row.ask), "paid 100 x the buy price")
	t.check(int(row.gov_shares) == 100, "100 shares held")
	t.check(e.apply_command(CE.sell_shares(0, fid, 40), w) == "", "sell 40")
	t.check(e.ledger.bal(DE.ACC_GOV) == g - 100 * int(row.ask) + 40 * int(row.bid), "got 40 x the sell price")
	t.check(int(row.gov_shares) == 60, "60 left")
	g = e.ledger.bal(DE.ACC_GOV)
	e.apply_command(CE.sell_shares(0, fid, 1000), w)
	t.check(int(row.gov_shares) == 0 and e.ledger.bal(DE.ACC_GOV) == g + 60 * int(row.bid), "never sells more than we hold")
	t.check(e.apply_command(CE.sell_shares(0, fid, 1), w) != "", "nothing left to sell: refused")
	t.check(e.apply_command(CE.buy_shares(0, CivMoney.BASE + 8, 10), w) != "", "a civ we have not met: refused")
	e.ledger.charter_grant(DE.ACC_GOV, 1 << 40, DE.Cause.CHARTER)
	e.apply_command(CE.buy_shares(0, fid, 1 << 30), w)
	t.check(int(row.gov_shares) == int(row.shares) / 4, "a quarter at most: %d of %d" % [row.gov_shares, row.shares])
	t.check(e.apply_command(CE.buy_shares(0, fid, 1), w) != "", "and not one more")
	t.check(e.ledger.check().is_empty(), "the ledger balances: %s" % [e.ledger.check()])

## Any economy at all, even one that jumps every day: buy and sell the same day or the next one always loses,
## dividends included, whatever the day.
func test_civ_money_no_quick_round_trip_gains(t) -> void:
	for seed in SEEDS:
		var r := _world(5)
		var e = r[0]
		var w = r[1]
		w.trade.ids = [0, 1, 2]
		var rng := RandomNumberGenerator.new()
		rng.seed = seed
		var before := {}
		var worst: int = -(1 << 40)
		for d in DAYS:
			for id in 3:
				var m: Dictionary = w.civs.civs[id]
				m.food_out = rng.randi_range(0, 150000)
				m.goods_out = rng.randi_range(0, 30000)
				m.food_price = rng.randi_range(50, 400)
				m.goods_price = rng.randi_range(100, 900)
				m.stab = rng.randi_range(0, 100)
				m.wealth = rng.randi_range(0, 900000)
			_days(e, w, d, d + 1)
			for x in e.exchange.foreign:
				worst = maxi(worst, int(x.bid) - int(x.ask))
				if before.has(x.fid):
					var dv: int = int(x.dv) * e.fx.rate_bp(x.cur) / DE.BP if (d + 1) % DE.QUARTER_DAYS == 0 else 0
					worst = maxi(worst, int(x.bid) + dv - int(before[x.fid]))
				before[x.fid] = int(x.ask)
		t.check(worst < 0, "seed %d: the best quick round trip still loses (%d mills a share)" % [seed, worst])

## Real worlds, 60 days, through the real commands: a colony that moves its money between every civ's companies loses,
## whether it trades daily, every few days or by watching where price and rate are heading.
func test_civ_money_no_loop_in_real_worlds(t) -> void:
	for seed in SEEDS:
		for plan in ["daily", "third", "watch"]:
			var s = Sim.new()
			s.new_game(seed)
			var r := _world(5)
			var e = r[0]
			var rw := RealWorld.new(5, 2000)
			rw.civs = s.civs
			rw.trade.ids = s.civs.civ_ids()
			e.ledger.charter_grant(DE.ACC_GOV, 1 << 36, DE.Cause.CHARTER)
			var g0: int = e.ledger.bal(DE.ACC_GOV)
			var trades := 0
			var seen: Array = []
			for d in DAYS + 1:
				s.tick = (d + 1) * LC.DAY_TICKS
				s.civs.advance_to(s.tick)
				_days(e, rw, d, d + 1)
				seen.append(Array(e.fx.rate))
				for x in e.exchange.foreign:
					if int(x.get("gone", 0)) == 1:
						continue
					var i: int = e.fx.ids.find(x.cur)
					var up: bool = int(x.fair) > int(x.price) and e.fx.target_bp(i) > e.fx.rate[i]
					var sell: bool = int(x.gov_shares) > 0 and (d == DAYS or plan == "daily" or (plan == "third" and d % 3 == 0) \
						or (plan == "watch" and not up))
					if sell:
						e.apply_command(CE.sell_shares(0, x.fid, 1 << 30), rw)
						trades += 1
					var buy: bool = d < DAYS and int(x.gov_shares) == 0 and (plan == "daily" or (plan == "third" and d % 3 == 0) \
						or (plan == "watch" and up))
					if buy:
						e.apply_command(CE.buy_shares(0, x.fid, 200), rw)
			var gain: int = e.ledger.bal(DE.ACC_GOV) - g0
			if plan == "watch":
				for i in e.fx.ids.size():
					var rs: Array = seen.map(func(x): return x[i] if i < x.size() else DE.BP)
					print("CIVMONEY rate seed %d %s: day 20 %d, 40 %d, end %d, lowest %d, highest %d" % [seed, e.fx.ids[i], rs[20], rs[40], rs[-1], rs.min(), rs.max()])
			print("CIVMONEY loop seed %d %s: %d sales, result %d mills" % [seed, plan, trades, gain])
			t.check(gain < 0 or (trades == 0 and gain == 0), "seed %d, %s: %d sales, gained %d" % [seed, plan, trades, gain])

class RealWorld extends Host:
	var civs = null
	var trade = Trade.new()

# --- The fall ---------------------------------------------------------------------------------------------------

func test_civ_money_a_fallen_civ_takes_its_companies(t) -> void:
	var r := _world()
	var e = r[0]
	var w = r[1]
	w.trade.ids = [0, 1]
	_days(e, w, 0, 5)
	e.apply_command(CE.buy_shares(0, CivMoney.BASE, 100), w)
	var g: int = e.ledger.bal(DE.ACC_GOV)
	w.civs.civs[0].alive = false
	_days(e, w, 5, 9)
	t.check(e.ledger.bal(DE.ACC_GOV) == g, "no money comes back")
	t.check(int(_row(e, 0).gov_shares) == 0 and int(_row(e, 0).gone) == 1, "the shares are gone")
	t.check(e.apply_command(CE.buy_shares(0, CivMoney.BASE, 1), w) != "", "nobody can buy it any more")
	var snap: Dictionary = e.snapshot()
	t.check(snap.exch.foreign.all(func(x): return x.owner == "Brindle"), "only Brindle's companies are listed")
	var texts: Array = snap.news.items.map(func(x): return String(x.get("text", "")))
	t.check(texts.any(func(x): return x.contains("Oakmoor has fallen") and x.contains("100")), "News tells it: %s" % [texts])
	t.check(snap.fx.rates.any(func(x): return x.owner == "Oakmoor" and x.dead), "its money is marked as no longer used")
	var rate: int = e.fx.rate_bp("civ:0")
	_days(e, w, 9, 12)
	t.check(e.fx.rate_bp("civ:0") == rate, "and stands still")

# --- Saves and two machines ---------------------------------------------------------------------------------------

func test_civ_money_saves_and_machines_agree(t) -> void:
	var a := _world()
	var b := _world()
	for r in [a, b]:
		r[1].trade.ids = [0, 1, 2]
		_days(r[0], r[1], 0, 7)
		r[0].apply_command(CE.buy_shares(0, CivMoney.BASE + 1, 50), r[1])
	t.check(a[0].canonical() == b[0].canonical(), "two machines, the same bytes")
	var c = Econ.new()
	c.from_dict(JSON.parse_string(JSON.stringify(a[0].to_dict())))
	t.check(c.canonical() == a[0].canonical(), "a save through JSON comes back the same")
	_days(a[0], a[1], 7, 20)
	_days(c, b[1], 7, 20)
	t.check(c.canonical() == a[0].canonical(), "and runs on the same after loading")
	t.check(c.fx.rate == a[0].fx.rate and c.exchange.foreign == a[0].exchange.foreign, "same rates and prices")

func test_civ_money_older_save_picks_it_up(t) -> void:
	var r := _world()
	var d: Dictionary = r[0].to_dict()
	t.check(not d.fx.has("civ"), "an older save has no such key")
	var e = Econ.new()
	e.from_dict(JSON.parse_string(JSON.stringify(d)))
	r[1].trade.ids = [2]
	_days(e, r[1], 0, 1)
	t.check(e.fx.ids == ["civ:2"] and not _row(e, 2).is_empty(), "the next day it has the money and the companies")
	t.check(int(_row(e, 2).ask) > int(_row(e, 2).bid) and int(_row(e, 2).bid) > 0, "with prices")

# --- The real page ----------------------------------------------------------------------------------------------

class LiveColony extends RefCounted:
	var econ
class LiveSim extends RefCounted:
	var colony := LiveColony.new()
	var tick := 0
	var day := 5
	var day_time := 0

func scene_test_civ_money_page(t) -> void:
	var r := _world()
	var e = r[0]
	var w = r[1]
	var live := LiveSim.new()
	live.colony.econ = e
	var s = EconScreen.new()
	t.root.add_child(s)
	s.open(live)
	s.show_page("exchange")
	var pg = s.pages.exchange
	t.check(not pg.tab_row.visible and pg.home_box.visible, "nobody met: the page as it always was")
	w.trade.ids = [0, 1]
	_days(e, w, 0, 8)
	s._poll()
	t.check(pg.tab_row.visible, "the three buttons appear")
	(pg.tab_btns.money as Button).pressed.emit()
	t.check(pg.money_box.visible and not pg.home_box.visible and not pg.abroad_box.visible, "the currencies show")
	for i in e.fx.ids.size():
		var cells: Array = pg.money_rows[e.fx.ids[i]].cells
		t.check(cells[0].text == e.fx.syms[i] and cells[1].text == e.fx.names[i] and cells[2].text == e.fx.owner[i],
			"row says whose money: %s %s %s" % [cells[0].text, cells[1].text, cells[2].text])
		t.check(cells[3].text == Page.rate_text(e.fx.rate[i]), "rate %s is the sim's %d" % [cells[3].text, e.fx.rate[i]])
	(pg.tab_btns.abroad as Button).pressed.emit()
	t.check(pg.abroad_box.visible and pg.abroad_rows.size() == 6, "six companies abroad: %d" % pg.abroad_rows.size())
	var fid := CivMoney.BASE + 4
	(pg.abroad_rows[fid].btn as Button).pressed.emit()
	var row := _row(e, 1)
	t.check(pg.d_name.text == row.name and pg.d_whose.text.contains("Brindle") and pg.d_abroad.visible and not pg.badge_row.visible,
		"the card: %s / %s" % [pg.d_name.text, pg.d_whose.text])
	t.check(pg.abroad_rows[fid].cells[0].text == row.sym and pg.abroad_rows[fid].cells[1].text == row.name, "the row names it")
	for buy in [true, false]:
		var n: int = 200 if buy else 100
		pg.share_step.set_value(n)
		pg._trade_state()
		var each := int(row.ask if buy else row.bid)
		var btn: Button = pg.buy_btn if buy else pg.sell_btn
		t.check(not btn.disabled, "the %s button is live" % ("Buy" if buy else "Sell"))
		t.check(btn.tooltip_text.contains(pg.money(n * each)), "it names the price %s: %s" % [pg.money(n * each), btn.tooltip_text])
		s.sent.clear()
		var g: int = e.ledger.bal(DE.ACC_GOV)
		btn.pressed.emit()
		t.check(s.sent.size() == 1 and int(s.sent[0].fid) == fid and int(s.sent[0].n) == n, "one command: %s" % [s.sent])
		if s.sent.size() == 1:
			t.check(e.apply_command(s.sent[0], w) == "", "the sim takes it")
		t.check(absi(e.ledger.bal(DE.ACC_GOV) - g) == n * each, "for exactly that money")
		s._poll()
		t.check(pg.abroad_rows[fid].cells[5].text == pg.EUI.pct(int(row.gov_shares) * 10000 / int(row.shares)),
			"our part of it: %s" % pg.abroad_rows[fid].cells[5].text)
	w.civs.civs[1].alive = false
	_days(e, w, 8, 9)
	s._poll()
	t.check(pg.abroad_rows.size() == 3 and pg.money_rows["civ:1"].cells[4].text == "not used now", "Brindle fell: its companies left the list")
	s.get_parent().remove_child(s)
	s.free()
