extends RefCounted
## Lane store-sells (12-24): before the charter the town store sells a building family what its site still lacks, on
## market day, for goods the family offered. Auto-discovered by run_tests.gd. Each test makes one market day by hand on
## the host stub: the store and every claim are set, then only the market runs.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")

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
	_site(host, cit, ids[0], "forager")                 # holds nothing: buys nothing
	_site(host, cit, ids[1], "forager")                 # 7 stone: 7 logs
	_put(host, cit, ids[1], STONE, 7)
	_site(host, cit, ids[2], "forager")                 # 1 coal (40) pays 2 logs (20 each)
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
	_site(host, cit, h, "forager")
	var lack: int = int(Defs.bdef("forager").cost[LOGS])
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
		out.append(JSON.stringify([cit.hh.canonical(), Array(cit.pub)]).sha256_text())
	t.check(out[0] == out[1], "the same day twice, the same state")
	t.check(out[0] == out[2], "through a save in the middle of the day, the same state")
