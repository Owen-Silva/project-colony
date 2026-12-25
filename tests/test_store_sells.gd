extends RefCounted
## Lane store-sells (12-24): before the charter the town store sells a building family what its site still lacks, on
## market day, for goods the family offered, and lends a workshop what its family cannot pay. Auto-discovered by run_tests.gd. Each test makes one market day by hand on
## the host stub: the store and every claim are set, then only the market runs.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")
const PeopleScreen = preload("res://ui/people_screen.gd")

const LOGS := Defs.Res.LOGS
const STONE := Defs.Res.STONE
const FOOD := Defs.Res.FOOD
const PLANKS := Defs.Res.PLANKS
const COAL := Defs.Res.COAL

## A landed colony with nothing in any family's hands, every family housed as far as grants go, and `logs` in the store.
func _town(logs: int) -> Array:
	var host = HostStub.new(3, 1, {})
	var cit = Citizens.new()
	cit.setup(host, 3, 1)
	host.attach(cit)
	cit.form_landing(host.landing_groups())
	for h in cit.household_ids():
		cit.hh.granted[h] = 1
		for r in Defs.RES_COUNT:
			_put(host, cit, h, r, 0)
		cit.ch.value_snapshot(cit, h)
		_put(host, cit, h, FOOD, cit.ch.need_day * DC.RESERVE_FOOD_DAYS)    # fed: it neither offers nor wants food
	_put(host, cit, 0, LOGS, logs)
	# The first woodcutter stands: nothing is kept for it unless a test asks.
	var p: Vector2i = host.free_spot("woodcutter", HostStub.CENTER)
	host.place_done("woodcutter", p.x, p.y, 0)
	return [host, cit]

func _put(host, cit, owner: int, r: int, n: int) -> void:
	var d: int = n - int(cit.held(owner, r))
	if owner == 0:
		cit.pub[r] += d
	else:
		cit.hh.add_claim(owner, r, d)       # straight in: a deposit would pay the levy
	host.stock[r] += d

## Family hid gets an unfinished `kind` site it is supplying.
func _site(host, cit, hid: int, kind: String) -> int:
	var p: Vector2i = host.free_spot(kind, HostStub.CENTER)
	var bid: int = host.cit_place(kind, p.x, p.y, hid)
	cit.hh.plan_kind[hid] = kind
	cit.hh.plan_site[hid] = bid
	cit.hh.plan_state[hid] = DC.Plan.SUPPLYING
	return bid

## One market day: every family offers what it holds beyond its site's needs. Returns the ledger's words.
func _market(cit) -> String:
	cit._mk_day = 0
	cit._mk_state = 1
	cit._mk_i = 0
	cit._mk_ids = cit.hh.ids().duplicate()
	var n: int = cit._mk_ids.size() * Defs.RES_COUNT
	for a in ["_mk_offer", "_mk_want", "_mk_value", "_mk_escrow"]:
		var z := PackedInt64Array()
		z.resize(n)
		cit.set(a, z)
	var guard := 0
	while cit._mk_state != 0 and guard < 5000:
		cit._market_step(DC.MARKET_FROM_DAY, false)
		guard += 1
	return cit.check_ledger() if guard < 5000 else "the market never ended"

func _vp(cit, owner: int) -> int:
	var v := 0
	for r in Defs.RES_COUNT:
		v += int(cit.held(owner, r)) * int(DC.BASE_VP[r])
	return v

func test_store_sells_a_building_family_its_logs(t) -> void:
	var w := _town(400)
	var host = w[0]
	var cit = w[1]
	var h: int = cit.household_ids()[0]
	var bid := _site(host, cit, h, "forager")
	t.check(bid > 0, "the family's site stands")
	_put(host, cit, h, STONE, 60)
	var lack: int = int(Defs.bdef("forager").cost[LOGS])
	var was := _vp(cit, h)
	var err := _market(cit)
	print("STORESELLS family holds %d logs of %d, %d stone; store %d logs, %d stone | %s" % [cit.held(h, LOGS), lack,
		cit.held(h, STONE), cit.pub[LOGS], cit.pub[STONE], host.news])
	t.check(err == "", "the ledger holds: %s" % err)
	t.check(cit.held(h, LOGS) == lack, "the family has the %d logs its site lacks (%d)" % [lack, cit.held(h, LOGS)])
	t.check(int(cit.pub[LOGS]) == 400 - lack, "they came from the store (%d left)" % int(cit.pub[LOGS]))
	t.check(cit.held(h, STONE) == 60 - lack, "it paid a stone for a log, the same value (%d left)" % cit.held(h, STONE))
	t.check(_vp(cit, h) == was, "nothing was given away (%d value before, %d after)" % [was, _vp(cit, h)])
	t.check(cit.site_lacks(bid).is_empty(), "the site waits for nothing")
	t.check(int(cit.stats().get("store_sold", 0)) == lack, "the count of goods sold is kept")

func test_store_gives_nothing_away(t) -> void:
	var w := _town(400)
	var host = w[0]
	var cit = w[1]
	var ids: PackedInt32Array = cit.household_ids()
	_site(host, cit, ids[0], "shelter")                 # holds nothing: buys nothing (homes: a workshop may borrow)
	_site(host, cit, ids[1], "shelter")                 # 7 stone: 7 logs
	_put(host, cit, ids[1], STONE, 7)
	_site(host, cit, ids[2], "shelter")                 # 1 coal (40) pays 2 logs (20 each)
	_put(host, cit, ids[2], COAL, 1)
	_put(host, cit, ids[3], STONE, 50)                  # no site: never buys to hoard
	var was := _vp(cit, 0)
	var err := _market(cit)
	t.check(err == "", "the ledger holds: %s" % err)
	t.check(cit.held(ids[0], LOGS) == 0, "a family with nothing to give gets nothing (%d)" % cit.held(ids[0], LOGS))
	t.check(cit.held(ids[1], LOGS) == 7 and cit.held(ids[1], STONE) == 0, "7 stone buy 7 logs (%d)" % cit.held(ids[1], LOGS))
	t.check(cit.held(ids[2], LOGS) == 2 and cit.held(ids[2], COAL) == 0, "a coal buys 2 logs (%d)" % cit.held(ids[2], LOGS))
	t.check(cit.held(ids[3], LOGS) == 0 and cit.held(ids[3], STONE) == 50, "a family without a site buys nothing")
	t.check(_vp(cit, 0) >= was, "the store is no poorer (%d before, %d after)" % [was, _vp(cit, 0)])

## Everything the floor is made of, one after the other: the store sells down to it and not a log further.
func test_store_keeps_its_floor(t) -> void:
	var base: int = DC.store_base(LOGS)
	var early := 0
	for kind in ["shelter", "house", "storage", "quarry", "forager", "farm", "sawmill", "woodcutter", "town_hall"]:
		var cost: Array = Defs.bdef(kind).cost
		early = maxi(early, int(cost[LOGS]))
		for r in cost.size():
			t.check(r == FOOD or int(cost[r]) <= DC.store_base(r), "the base stock pays a %s (%s)" % [kind, Defs.RES_NAMES[r]])
	t.check(base == early, "the base stock of logs is the dearest early building (%d, %d)" % [base, early])
	for part in ["base", "public", "woodcutter", "grant"]:
		var w := _town(0)
		var host = w[0]
		var cit = w[1]
		var ids: PackedInt32Array = cit.household_ids()
		var keep := base
		match part:
			"public":
				var p: Vector2i = host.free_spot("storage", HostStub.CENTER)
				host.place_public("storage", p.x, p.y)
				keep += int(Defs.bdef("storage").cost[LOGS])
			"woodcutter":
				for b in host.cit_building_ids():
					if String(host.cit_building(b).kind) == "woodcutter":
						host.cit_building(b)["kind"] = "campfire"
				keep += int(Defs.bdef("woodcutter").cost[LOGS])
			"grant":
				cit.hh.granted[ids[4]] = 0
				cit.hh.home[ids[4]] = 0
				keep += int(Defs.bdef("shelter").cost[LOGS])
		_site(host, cit, ids[0], "forager")
		_put(host, cit, ids[0], STONE, 60)
		_put(host, cit, 0, LOGS, keep)
		var err := _market(cit)
		t.check(err == "" and cit.held(ids[0], LOGS) == 0, "%s: at the floor of %d nothing is sold (%d) %s" % [part, keep, cit.held(ids[0], LOGS), err])
		_put(host, cit, 0, LOGS, keep + 5)
		err = _market(cit)
		t.check(err == "" and cit.held(ids[0], LOGS) == 5, "%s: 5 logs over the floor of %d, 5 sold (%d) %s" % [part, keep, cit.held(ids[0], LOGS), err])
	var f := _town(400)
	_put(f[0], f[1], 0, FOOD, 5000)
	t.check(int(f[1]._store_spare()[FOOD]) == 0 and int(f[1]._store_spare()[LOGS]) == 400 - base, "food is never for sale (%d)" % int(f[1]._store_spare()[FOOD]))

## The news and the town's log say what was sold, and the charter's line stays where the store sold nothing.
func test_store_sale_is_told(t) -> void:
	var w := _town(400)
	var host = w[0]
	var cit = w[1]
	var h: int = cit.household_ids()[0]
	_site(host, cit, h, "shelter")      # a home: nothing is lent for it
	var lack: int = int(Defs.bdef("shelter").cost[LOGS])
	_market(cit)
	var said: String = String(host.news[-1]) if not host.news.is_empty() else ""
	t.check(said.contains("A town charter opens the town store") and not said.contains("sold"), "nothing sold, the charter's line: %s" % said)
	_put(host, cit, h, STONE, 60)
	_market(cit)
	said = String(host.news[-1]) if not host.news.is_empty() else ""
	print("STORESELLS news: %s" % said)
	t.check(said.contains("sold") and said.contains("%d logs" % lack), "the news says what the store sold: %s" % said)
	t.check(not said.contains("A town charter opens"), "and does not say the store is shut: %s" % said)
	t.check(said.length() <= 140, "short words (%d)" % said.length())
	t.check(str(cit.to_save().get("log", [])).contains("The town store sold"), "the town's log has it too")

## Lane rel-032: the store has the good the families lack, but holds all of it back. The news and both site cards say how
## much it keeps, the number is the sale's own floor, and one log more brings the old words back.
func _held_back(kind: String, more: int) -> Array:
	var w := _town(0)
	var host = w[0]
	var cit = w[1]
	var h: int = cit.household_ids()[0]
	var p: Vector2i = host.free_spot("storage", HostStub.CENTER)
	host.place_public("storage", p.x, p.y)                 # a public site and a grant still owed: the floor is over the base
	cit.hh.granted[cit.household_ids()[4]] = 0
	cit.hh.home[cit.household_ids()[4]] = 0
	var keep: int = DC.store_base(LOGS) + int(Defs.bdef("storage").cost[LOGS]) + int(Defs.bdef("shelter").cost[LOGS])
	var bid := _site(host, cit, h, kind)
	_put(host, cit, 0, LOGS, keep + more)
	return [host, cit, bid, keep, h]

func test_news_says_what_the_store_keeps(t) -> void:
	var w := _held_back("shelter", 0)
	var cit = w[1]
	t.check(cit.store_keeps(LOGS) == w[3], "the words' number is the whole floor (%d, %d)" % [cit.store_keeps(LOGS), w[3]])
	_market(cit)
	var said: String = String(w[0].news[-1])
	print("STORESELLS news kept: %s" % said)
	t.check(cit.held(w[4], LOGS) == 0, "nothing was sold")
	t.check(said.begins_with("Families are short of logs") and said.contains("only what it has above %d: make more, or sign the town charter" % w[3]), "it says from where on the store sells: %s" % said)
	t.check(said.length() <= 140, "short words (%d)" % said.length())
	_put(w[0], cit, 0, LOGS, 20)       # less than the families lack: the market's own line said nothing of the store
	_market(cit)
	said = String(w[0].news[-1])
	t.check(said.contains("above %d:" % w[3]), "also with few logs in the store: %s" % said)
	_put(w[0], cit, 0, LOGS, 0)
	_market(cit)
	said = String(w[0].news[-1])
	t.check(not said.contains("town store") and not said.contains("charter"), "an empty store: the market's own line: %s" % said)
	w = _held_back("shelter", 300)
	_market(w[1])
	said = String(w[0].news[-1])
	t.check(said.contains("A town charter opens the town store") and not said.contains("above"), "with logs to spare the old line stays: %s" % said)

func test_home_card_says_what_the_store_keeps(t) -> void:
	var w := _held_back("shelter", 0)
	var said: String = ViewApi.site_wait(_seen(w[1]), w[2])
	print("STORESELLS home kept: %s" % said)
	t.check(said.contains("keeps its first %d logs for the town and sells the rest" % w[3]) and said.contains("make more, or sign the town charter") and not said.contains("lend"), "a home: %s" % said)
	w = _held_back("shelter", 1)
	said = ViewApi.site_wait(_seen(w[1]), w[2])
	t.check(said.contains("sells what it can spare") and not said.contains("keeps"), "one log over it, the old words: %s" % said)

func test_workshop_card_says_what_the_store_keeps(t) -> void:
	var w := _held_back("forager", 0)
	var said: String = ViewApi.site_wait(_seen(w[1]), w[2])
	print("STORESELLS workshop kept: %s" % said)
	t.check(said.contains("keeps its first %d logs for the town." % w[3]) and said.contains("lends what the family cannot pay") and said.contains("make more, or sign the town charter"), "a workshop: %s" % said)
	w = _held_back("forager", 1)
	said = ViewApi.site_wait(_seen(w[1]), w[2])
	t.check(said.contains("sells what it can spare and lends") and not said.contains("keeps"), "one log over it, the old words: %s" % said)

## The same day twice gives the same state, and a save in the middle of the market day carries on to the same end.
func test_store_sale_is_the_same_from_a_save(t) -> void:
	var out: Array = []
	for mode in 3:
		var w := _town(300)
		var host = w[0]
		var cit = w[1]
		var ids: PackedInt32Array = cit.household_ids()
		for i in 3:
			_site(host, cit, ids[i], ["forager", "farm", "quarry"][i])
			_put(host, cit, ids[i], [STONE, COAL, PLANKS][i], 30)
		if mode == 2:
			cit._mk_ids = cit.hh.ids().duplicate()
			var n: int = cit._mk_ids.size() * Defs.RES_COUNT
			for a in ["_mk_offer", "_mk_want", "_mk_value", "_mk_escrow"]:
				var z := PackedInt64Array()
				z.resize(n)
				cit.set(a, z)
			cit._mk_day = 0
			cit._mk_state = 1
			cit._mk_i = 0
			while cit._mk_state == 1:
				cit._market_step(DC.MARKET_FROM_DAY, false)
			var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
			cit = Citizens.new()
			cit.setup(host, 3, 1, d)
			host.cit = cit                  # rebind only: attach() would deposit the host stock a second time
			while cit._mk_state != 0:
				cit._market_step(DC.MARKET_FROM_DAY, false)
		else:
			_market(cit)
		t.check(cit.check_ledger() == "", "mode %d: the ledger holds: %s" % [mode, cit.check_ledger()])
		t.check(int(cit.stats().get("store_sold", 0)) > 0, "mode %d: the store sold (%d)" % [mode, int(cit.stats().get("store_sold", 0))])
		out.append(JSON.stringify([cit.hh.canonical(), Array(cit.pub), Array(cit.hh.debt)]).sha256_text())
	t.check(out[0] == out[1], "the same day twice, the same state")
	t.check(out[0] == out[2], "through a save in the middle of the day, the same state")

# === The credit (12-24): what a family cannot pay for its workshop site the store lends ===========================

const VP := DC.BASE_VP

## What the view reads: a sim with a colony with citizens.
class Col:
	var cit = null
class SimView:
	var colony := Col.new()

func _seen(cit) -> SimView:
	var s := SimView.new()
	s.colony.cit = cit
	return s

## A load the family brought home, as the colony books it. Returns the family's part after the levy.
func _load(host, cit, h: int, r: int, n: int) -> int:
	var part: int = n - (n * int(cit.gov.levy_bp()) + int(cit.hh.carry[h * Defs.RES_COUNT + r])) / DC.BP
	host.stock[r] += n
	cit.deposit(h, r, n)
	return part

func _debt_sum(cit) -> int:
	var v := 0
	for h in cit.household_ids():
		v += int(cit.hh.debt[h])
	return v

func test_store_lends_a_workshop_what_it_cannot_pay(t) -> void:
	var w := _town(400)
	var host = w[0]
	var cit = w[1]
	var ids: PackedInt32Array = cit.household_ids()
	var lack: int = int(Defs.bdef("forager").cost[LOGS])
	var bid := _site(host, cit, ids[0], "forager")      # holds nothing: all of it is lent
	_site(host, cit, ids[1], "forager")                 # 7 stone pay 7 logs, the rest is lent
	_put(host, cit, ids[1], STONE, 7)
	_site(host, cit, ids[2], "shelter")                 # a home: sold, never lent
	var err := _market(cit)                             # ids[3] has no site: nothing
	t.check(err == "", "the ledger holds: %s" % err)
	t.check(cit.held(ids[0], LOGS) == lack and cit.site_lacks(bid).is_empty(), "the site has the %d logs it lacks (%d)" % [lack, cit.held(ids[0], LOGS)])
	t.check(int(cit.hh.debt[ids[0]]) == lack * VP[LOGS], "the family owes their base value (%d)" % int(cit.hh.debt[ids[0]]))
	t.check(cit.held(ids[1], LOGS) == lack and cit.held(ids[1], STONE) == 0, "the second paid its stone first (%d logs, %d stone)" % [cit.held(ids[1], LOGS), cit.held(ids[1], STONE)])
	t.check(int(cit.hh.debt[ids[1]]) == (lack - 7) * VP[LOGS], "and owes only the rest (%d)" % int(cit.hh.debt[ids[1]]))
	t.check(cit.held(ids[2], LOGS) == 0 and int(cit.hh.debt[ids[2]]) == 0, "nothing is lent for a home (%d)" % cit.held(ids[2], LOGS))
	t.check(cit.held(ids[3], LOGS) == 0 and int(cit.hh.debt[ids[3]]) == 0, "nor to a family without a site")
	t.check(int(cit.pub[LOGS]) == 400 - 2 * lack, "all of it came from the store (%d left)" % int(cit.pub[LOGS]))
	t.check(int(cit.stats().get("store_lent", 0)) == _debt_sum(cit), "the count of value lent is kept")
	var said: String = String(host.news[-1])
	print("STORESELLS loan news: %s" % said)
	t.check(said.contains("sold families 7 logs") and said.contains("lent families %d logs" % (2 * lack - 7)) and said.length() <= 140, "the news tells both (%d): %s" % [said.length(), said])
	# The logs are gone into something else and the site waits again: no second loan while anything is owed.
	_put(host, cit, ids[0], LOGS, 0)
	cit.hh.debt[ids[0]] = 1
	_market(cit)
	t.check(cit.held(ids[0], LOGS) == 0 and int(cit.hh.debt[ids[0]]) == 1, "no second loan while something is owed (%d logs, owes %d)" % [cit.held(ids[0], LOGS), int(cit.hh.debt[ids[0]])])
	cit.hh.debt[ids[0]] = 0
	_market(cit)
	t.check(cit.held(ids[0], LOGS) == lack, "paid back, it may borrow again (%d)" % cit.held(ids[0], LOGS))

func test_store_lends_only_its_spare_and_only_before_the_charter(t) -> void:
	for over in [0, 5]:
		var w := _town(DC.store_base(LOGS) + over)
		var h: int = w[1].household_ids()[0]
		_site(w[0], w[1], h, "forager")
		var err := _market(w[1])
		t.check(err == "" and w[1].held(h, LOGS) == over and int(w[1].hh.debt[h]) == over * VP[LOGS],
			"%d logs over the floor, %d lent, owes %d %s" % [over, w[1].held(h, LOGS), int(w[1].hh.debt[h]), err])
	# A family that can pay is served before anybody borrows.
	var q := _town(DC.store_base(LOGS) + 25)
	var ids: PackedInt32Array = q[1].household_ids()
	_site(q[0], q[1], ids[0], "forager")
	_site(q[0], q[1], ids[1], "forager")
	_put(q[0], q[1], ids[1], STONE, 60)
	_market(q[1])
	t.check(q[1].held(ids[1], LOGS) == 25 and q[1].held(ids[0], LOGS) == 0, "the buyer gets the spare, not the borrower (%d, %d)" % [q[1].held(ids[1], LOGS), q[1].held(ids[0], LOGS)])
	var w2 := _town(400)
	var h2: int = w2[1].household_ids()[0]
	# The site needs more than the whole store holds: after the charter a site counts the store as its own, so a smaller
	# one would lack nothing and prove nothing.
	var big: int = _site(w2[0], w2[1], h2, "forager")
	w2[0].cit_building(big)["need_res"][LOGS] = 500
	w2[1].handover()
	t.check(not w2[1].site_lacks(big).is_empty(), "the site still lacks logs after the charter")
	_market(w2[1])
	t.check(int(w2[1].hh.debt[h2]) == 0 and int(w2[1].stats().get("store_lent", 0)) == 0, "after the charter nothing is lent")

func test_a_load_pays_the_debt(t) -> void:
	var w := _town(400)
	var host = w[0]
	var cit = w[1]
	var h: int = cit.household_ids()[0]
	var hh = cit.hh
	hh.debt[h] = 100000
	# A good nobody needs pays in full.
	var was: int = cit.pub[STONE]
	var part := _load(host, cit, h, STONE, 20)
	t.check(cit.held(h, STONE) == 0 and int(cit.pub[STONE]) == was + 20, "20 stone go to the store (%d kept)" % cit.held(h, STONE))
	t.check(int(hh.debt[h]) == 100000 - part * VP[STONE], "and the family owes their value less, the levy not counted (%d)" % int(hh.debt[h]))
	t.check(int(cit.stats().get("store_repaid", 0)) == part * VP[STONE], "the count of value paid back is kept")
	# Its own site first.
	_site(host, cit, h, "forager")
	var lack: int = int(Defs.bdef("forager").cost[LOGS])
	_put(host, cit, h, LOGS, lack - 4)
	part = _load(host, cit, h, LOGS, 10)
	t.check(cit.held(h, LOGS) == lack, "the 4 logs its site lacks stay, the other %d pay (%d held)" % [part - 4, cit.held(h, LOGS)])
	# Its food for the day first.
	cit.ch.value_snapshot(cit, h)
	var day: int = cit.ch.need_day
	_put(host, cit, h, FOOD, 0)
	part = _load(host, cit, h, FOOD, day - 2)
	t.check(day > 2 and cit.held(h, FOOD) == part, "a hungry family keeps every meal (%d of %d a day)" % [cit.held(h, FOOD), day])
	_load(host, cit, h, FOOD, day)
	t.check(cit.held(h, FOOD) == day, "over the day's %d meals the food pays (%d held)" % [day, cit.held(h, FOOD)])
	# Never more than it owes (rounded up by less than one unit), and goods that only come back pay nothing.
	hh.debt[h] = 30
	part = _load(host, cit, h, STONE, 20)
	t.check(int(hh.debt[h]) == 0 and cit.held(h, STONE) == part - 2, "30 owed: 2 stone pay it, the rest stays (%d)" % cit.held(h, STONE))
	hh.debt[h] = 1000
	was = cit.held(h, STONE)
	host.stock[STONE] += 5
	cit.redeposit(h, STONE, 5)
	cit.transfer(0, h, STONE, 5)
	t.check(int(hh.debt[h]) == 1000 and cit.held(h, STONE) == was + 10, "goods back from an errand and goods given are no loads (owes %d)" % int(hh.debt[h]))
	t.check(cit.check_ledger() == "", "the ledger holds: %s" % cit.check_ledger())

func test_debts_when_a_family_ends(t) -> void:
	var w := _town(400)
	var host = w[0]
	var cit = w[1]
	var hh = cit.hh
	var ids: PackedInt32Array = cit.household_ids().duplicate()
	# A wedding adds the two debts.
	hh.debt[ids[0]] = 100
	hh.debt[ids[3]] = 60
	cit._dissolve(ids[3], ids[0])
	t.check(int(hh.debt[ids[0]]) == 160 and int(cit.stats().get("store_written_off", 0)) == 0, "a wedding adds the debts (%d)" % int(hh.debt[ids[0]]))
	# A family dies: its goods pay as far as they go, the rest is written off, and who shares its home owes nothing.
	var p: Vector2i = host.free_spot("shelter", HostStub.CENTER)
	var home: int = host.place_done("shelter", p.x, p.y, 0)
	hh.home[ids[1]] = home
	host.cit_set_home(hh.members[ids[2]][0], home)
	_put(host, cit, ids[1], FOOD, 0)
	_put(host, cit, ids[1], STONE, 10)
	hh.debt[ids[1]] = 500
	var was: int = cit.pub[STONE]
	cit._dissolve(ids[1], -1)
	t.check(int(cit.pub[STONE]) == was + 10, "its 10 stone went to the store (%d)" % (int(cit.pub[STONE]) - was))
	t.check(int(cit.stats().get("store_repaid", 0)) == 200 and int(cit.stats().get("store_written_off", 0)) == 300, "200 paid, 300 written off (%s)" % str(cit.stats()))
	t.check(int(hh.debt[ids[2]]) == 0 and int(hh.debt[ids[1]]) == 0, "the family in the same home does not inherit the debt")
	t.check(int(hh.debt[hh.create(0)]) == 0, "a new family in the same place starts without one")
	# A site given up: the family keeps the goods and the debt.
	var w2 := _town(400)
	var h: int = w2[1].household_ids()[0]
	_site(w2[0], w2[1], h, "forager")
	_market(w2[1])
	var owed: int = w2[1].hh.debt[h]
	var logs: int = w2[1].held(h, LOGS)
	w2[1]._end_plan(h, "a test")
	t.check(owed > 0 and int(w2[1].hh.debt[h]) == owed and w2[1].held(h, LOGS) == logs, "a site given up: it keeps %d logs and owes %d" % [logs, owed])
	t.check(cit.check_ledger() == "" and w2[1].check_ledger() == "", "the ledgers hold")

func test_the_charter_lets_debts_off(t) -> void:
	for owed in [0, 1, 510]:
		var w := _town(400)
		var host = w[0]
		var cit = w[1]
		cit.hh.debt[cit.household_ids()[1]] = owed
		var before: int = host.news.size()
		cit.handover()
		var said := ""
		for i in range(before, host.news.size()):
			said += String(host.news[i]) + "|"
		print("STORESELLS charter, %d owed: %s" % [owed, said])
		t.check(_debt_sum(cit) == 0, "nobody owes anything after the charter")
		t.check(int(said.count("let the families off")) == (1 if owed > 0 else 0), "one line where there was a debt, none where there was not (%d): %s" % [owed, said])
		if owed == 510:
			t.check(said.contains("26 logs"), "it says how much: %s" % said)

func test_debts_are_saved_and_hashed_only_when_there_are_any(t) -> void:
	var w := _town(400)
	var host = w[0]
	var cit = w[1]
	var h: int = cit.household_ids()[0]
	var clean := JSON.stringify(cit.canonical())
	t.check(not cit.hh.to_save().has("debt") and not clean.contains("\"debt\""), "no debt: neither the save nor the hash knows the word")
	cit.hh.debt[h] = 260
	var owing := JSON.stringify(cit.canonical())
	t.check(owing != clean and owing.contains("\"debt\""), "a debt is in the hash")
	t.check(String(cit.canonical()[-1][0]) == String(JSON.parse_string(clean)[-1][0]) if cit.jobs_on else true, "the jobs row stays last")
	var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
	var two = Citizens.new()
	two.setup(host, 3, 1, d)
	t.check(int(two.hh.debt[h]) == 260 and JSON.stringify(two.canonical()) == owing, "it comes back from a save (%d)" % int(two.hh.debt[h]))
	d["hh"].erase("debt")                        # a save from before the credit
	var old = Citizens.new()
	old.setup(host, 3, 1, d)
	t.check(int(old.hh.debt[h]) == 0 and JSON.stringify(old.canonical()) == clean, "an old save loads with no debt")
	cit.hh.debt[h] = 0
	t.check(JSON.stringify(cit.canonical()) == clean, "paid back, the hash is the old one again")

func test_the_player_reads_the_debt(t) -> void:
	var w := _town(400)
	var host = w[0]
	var cit = w[1]
	var s := _seen(cit)
	var ids: PackedInt32Array = cit.household_ids()
	var bid := _site(host, cit, ids[0], "forager")
	var home := _site(host, cit, ids[1], "shelter")
	var said: String = ViewApi.site_wait(s, bid)
	print("STORESELLS site before: %s" % said)
	t.check(said.contains("Waits for 25 logs") and said.contains("lends"), "a workshop's site: the store lends on market day: %s" % said)
	said = ViewApi.site_wait(s, home)
	print("STORESELLS home before: %s" % said)
	t.check(said.contains("sells") and not said.contains("lend") and said.contains("sign the town charter"), "a home's site: the store only sells: %s" % said)
	_market(cit)
	said = ViewApi.site_wait(s, bid)
	print("STORESELLS site lent: %s" % said)
	t.check(said.contains("The town store lent this family goods") and said.contains("goods worth 25 logs"), "the site says it was lent: %s" % said)
	var card: String = PeopleScreen.stock_text(cit.card(ids[0]))
	print("STORESELLS card: %s" % card)
	t.check(card.begins_with("owes the town store goods worth 25 logs") and card.contains("25"), "the card says what it owes: %s" % card)
	t.check(not PeopleScreen.stock_text(cit.card(ids[1])).contains("owes"), "and nothing on a card without a debt")
	_put(host, cit, ids[0], LOGS, 5)
	cit.hh.debt[ids[0]] = 30
	said = ViewApi.site_wait(s, bid)
	print("STORESELLS site owing: %s" % said)
	t.check(said.contains("Waits for 20 logs") and said.contains("still owes") and said.contains("goods worth about 2 logs") and not said.contains("lends"),
		"it waits again and owes: no new loan is promised: %s" % said)
