extends RefCounted
## v0.2.2 personal storage, lane v022-storage (storage-plan.md defaults 1-6). Pure tests on the host stub with jobs on:
## a family's finished store joins the registry and is listed with room free; a family with goods and no room rents the
## cheapest space in reach and pays its owner daily (claims move, stock unchanged, ledger balanced); two missed days
## bring a notice, then the lease ends (goods stay the renter's); Owen lists a public store and its rent reaches the
## public stockpile; a rich family with no cheaper rent builds its own; the charter ends leases; two runs hash equal
## and a save round trip keeps the hash; jobs off: no registry, save key or canonical row. Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")
const PrivStore = preload("res://sim/citizens/storage.gd")

const LOGS := Defs.Res.LOGS
const STONE := Defs.Res.STONE
const FAMILIES := 8

func _colony(seed: int, jobs: bool) -> Array:
	var fams: Array = []
	for i in FAMILIES:
		fams.append([2, 1 if i % 2 == 0 else 0, 0])
	var host = HostStub.new(seed, 1, {"families": fams})
	var cit = Citizens.new()
	cit.setup(host, seed, 1)
	host.attach(cit)
	if jobs:
		cit.jobs_switch_on(false)
	cit.form_landing(host.landing_groups())
	return [host, cit]

func _hash(cit) -> String:
	return JSON.stringify(cit.canonical()).sha256_text()

func _give(host, cit, h: int, r: int, n: int) -> void:
	host.stock[r] += n
	cit.redeposit(h, r, n)

func _strip(cit, h: int) -> void:
	for r in DC.RES:
		cit.transfer(h, 0, r, cit.held(h, r))

func _housed(host, cit, h: int) -> void:
	if cit.hh.home[h] <= 0:
		var q: Vector2i = host.free_spot("shelter", host.cit_center())
		host.place_done("shelter", q.x, q.y, h)

func _store(host, cit, owner: int) -> int:
	var p: Vector2i = host.free_spot("storage", host.cit_center())
	return host.place_done("storage", p.x, p.y, owner)

func _snap(cit, h: int):
	cit.ch._c = cit
	cit.ch._snapshot(h)
	return cit.ch

func _done(cit) -> void:
	cit.ch._c = null

func _stock(host) -> int:
	var n := 0
	for r in Defs.RES_COUNT:
		n += int(host.stock[r])
	return n

func _pubsum(cit) -> int:
	var n := 0
	for r in DC.RES:
		n += int(cit.pub[r])
	return n

## The fixture: family A owns a finished, listed store and holds nothing; family B (housed, no logs: it cannot build)
## holds 300 stone with no room. Returns [A, B, store id].
func _market(host, cit) -> Array:
	var ids: PackedInt32Array = cit.hh.ids()
	var a: int = ids[0]
	var b: int = ids[1]
	_housed(host, cit, a)
	_housed(host, cit, b)
	_strip(cit, a)
	var sb := _store(host, cit, a)
	var st = cit.hh.st()
	var ch = _snap(cit, a)
	st._register(cit, ch, a)
	st._owner_listing(cit, a)
	_done(cit)
	cit.transfer(b, 0, LOGS, cit.held(b, LOGS))
	_give(host, cit, b, STONE, 300)
	return [a, b, sb]

func test_storage_family_store_registered_and_listed(t) -> void:
	var col := _colony(41, true)
	var host = col[0]
	var cit = col[1]
	var m := _market(host, cit)
	var st = cit.hh.stores
	var sb: int = m[2]
	t.check(sb > 0 and st != null and st.has_store(sb), "the family's finished store is on the registry")
	if st == null or not st.has_store(sb):
		return
	t.check(st.owner_of(sb) == m[0] and st.cap_of(sb) == 300 and st.n_built == 1, "owner, room 300, counted once")
	t.check(st.listed(sb) and st.for_rent(cit, sb), "an empty owner's store is listed For rent")
	var r0: int = st.rate_of(sb)
	t.check(r0 > 0 and r0 == PrivStore.build_rate(cit), "default rent = build price / room / 30 (%d milli-vp)" % r0)

## A store that grew has the bigger room for rent from the next day on, at the same price for a unit.
func test_storage_grown_store_rents_its_new_room(t) -> void:
	var col := _colony(43, true)
	var host = col[0]
	var cit = col[1]
	var sb: int = _market(host, cit)[2]
	var st = cit.hh.stores
	var base0: int = st.base[st._find(sb)]
	host._b[sb]["store"] = 900
	st._daily(cit, int(host.cit_day()) + 1)
	t.check(st.cap_of(sb) == 900, "the grown store's room is 900 (%d)" % st.cap_of(sb))
	t.check(st.free_of(cit, sb) == 900 - st.used_of(cit, sb), "all of it can be rented (%d)" % st.free_of(cit, sb))
	t.check(st.base[st._find(sb)] == base0, "a unit costs what it did")
	var q: Vector2i = host.free_spot("storage", host.cit_center())
	var big: int = host.place_done("storage", q.x, q.y, 0)
	host._b[big]["store"] = 1200
	t.check(st.list_public(cit, big, true) == "" and st.cap_of(big) == 1200, "a grown store is listed with its own room (%d)" % st.cap_of(big))
	t.check(st.rate_of(big) == PrivStore.build_rate(cit), "at the kind's rent for a unit")

func test_storage_rent_pays_owner_daily(t) -> void:
	var col := _colony(42, true)
	var host = col[0]
	var cit = col[1]
	var m := _market(host, cit)
	var a: int = m[0]
	var b: int = m[1]
	var sb: int = m[2]
	var st = cit.hh.stores
	var day: int = int(host.cit_day())
	var out0: int = st.outside_of(cit, b)
	t.check(out0 >= PrivStore.RENT_MIN, "B's goods have no room (%d outside)" % out0)
	var stock0 := _stock(host)
	var ch = _snap(cit, b)
	st._rent(cit, ch, b, day, 0)
	_done(cit)
	t.check(st.leased_by(b) > 0 and st.leases_of(sb).size() == 1, "B rents room in A's store (%d units)" % st.leased_by(b))
	t.check(st.outside_of(cit, b) < PrivStore.RENT_STEP, "B's goods now have room (%d outside)" % st.outside_of(cit, b))
	var a1: int = PrivStore.load_of(cit, a)
	t.check(a1 > 0, "the first day's rent reached A in goods (%d)" % a1)
	ch = _snap(cit, b)
	st._settle(cit, ch, b, day + 1)
	_done(cit)
	t.check(PrivStore.load_of(cit, a) > a1 and st.l_missed[0] == 0, "the next day's rent paid A again")
	t.check(_stock(host) == stock0, "rent moves claims only: stock unchanged")
	t.check(cit.check_ledger() == "", "ledger balanced: %s" % cit.check_ledger())
	t.check(st.used_of(cit, sb) == st.let_of(sb) and st.free_of(cit, sb) == 300 - st.let_of(sb), "space used / free add up")
	cit.transfer(b, 0, STONE, cit.held(b, STONE))        # B's goods leave: it gives its space back
	ch = _snap(cit, b)
	st._rent(cit, ch, b, day + 1, 0)
	_done(cit)
	t.check(st.leased_by(b) == 0, "unused space is given back (%d still leased)" % st.leased_by(b))

func test_storage_notice_then_lease_ends(t) -> void:
	var col := _colony(43, true)
	var host = col[0]
	var cit = col[1]
	var m := _market(host, cit)
	var b: int = m[1]
	var sb: int = m[2]
	var st = cit.hh.stores
	var day: int = int(host.cit_day())
	var k: int = st._ladd(sb, b, day - 1)
	st.l_units[k] = 200
	_strip(cit, b)                                       # holds nothing: cannot pay
	st._settle(cit, null, b, day + 1)                     # two days missed: a day's notice
	k = st._lfind(sb, b)
	t.check(k >= 0 and st.l_notice[k] == day + 1, "a day's notice after %d missed days" % PrivStore.MISS_NOTICE)
	st._settle(cit, null, b, day + 2)
	t.check(st._lfind(sb, b) < 0 and st.n_ended == 1, "the lease ended after the notice day")
	t.check(st.has_store(sb), "the store stays its owner's")

func test_storage_public_listing_command(t) -> void:
	var col := _colony(44, true)
	var host = col[0]
	var cit = col[1]
	var m := _market(host, cit)
	var b: int = m[1]
	var st = cit.hh.stores
	# A's store is gone from reach: B may rent only the town's
	st.mode[st._find(m[2])] = 0
	var pb := _store(host, cit, 0)
	var why: String = cit.apply_command({"type": "cit_store", "op": "list", "id": pb, "on": true})
	t.check(why == "" and st.listed(pb) and st.owner_of(pb) == 0, "Owen lists the town's store For rent (%s)" % why)
	var no: String = cit.apply_command({"type": "cit_store", "op": "list", "id": m[2], "on": true})
	t.check(no.contains("owns"), "a family's store is refused: %s" % no)
	var pub0 := _pubsum(cit)
	var ch = _snap(cit, b)
	st._rent(cit, ch, b, int(host.cit_day()), 0)
	_done(cit)
	t.check(st.leases_of(pb).size() == 1, "B rents the town's space")
	t.check(_pubsum(cit) > pub0, "the rent went to the public stockpile (%d -> %d)" % [pub0, _pubsum(cit)])
	why = cit.apply_command({"type": "cit_store", "op": "list", "id": pb, "on": false})
	t.check(why == "" and not st.listed(pb) and st.has_store(pb) and st.leases_of(pb).size() == 1,
		"unlisting keeps the running lease")
	var off := _colony(45, false)
	var q: Vector2i = off[0].free_spot("storage", off[0].cit_center())
	var ob: int = off[0].place_done("storage", q.x, q.y, 0)
	var no2: String = off[1].apply_command({"type": "cit_store", "op": "list", "id": ob, "on": true})
	t.check(no2 != "" and off[1].hh.stores == null, "jobs off: refused, no registry")

func test_storage_rich_family_builds_its_own(t) -> void:
	var col := _colony(46, true)
	var host = col[0]
	var cit = col[1]
	var h: int = cit.hh.ids()[2]
	_housed(host, cit, h)
	cit.hh.set_sat(h, DC.Tier.FOOD, 10000)
	_strip(cit, h)
	_give(host, cit, h, LOGS, 60)
	_give(host, cit, h, STONE, 200)                      # 260 goods, 250 over a shelter's pantry: no room for them
	var st = cit.hh.st()
	var ch = _snap(cit, h)
	var k: String = st.build_kind(cit, ch, h, 0)
	_done(cit)
	t.check(k == PrivStore.KIND, "a rich family with no room and no rent builds its own store (%s)" % k)
	var pb := _store(host, cit, 0)
	cit.apply_command({"type": "cit_store", "op": "list", "id": pb, "on": true})
	var pb2 := _store(host, cit, 0)
	cit.apply_command({"type": "cit_store", "op": "list", "id": pb2, "on": true})
	ch = _snap(cit, h)
	k = st.build_kind(cit, ch, h, 0)
	_done(cit)
	t.check(k == "", "a cheaper rent in reach with the room: it rents instead (%s)" % k)

func test_storage_charter_ends_leases(t) -> void:
	var col := _colony(47, true)
	var host = col[0]
	var cit = col[1]
	var m := _market(host, cit)
	var st = cit.hh.stores
	var ch = _snap(cit, m[1])
	st._rent(cit, ch, m[1], int(host.cit_day()), 0)
	_done(cit)
	t.check(st.l_bid.size() == 1, "a lease runs before the charter")
	cit.handover()
	t.check(st.l_bid.is_empty() and not st.listed(m[2]), "the charter ends every lease and listing")
	var why: String = cit.apply_command({"type": "cit_store", "op": "list", "id": m[2], "on": true})
	t.check(why != "", "no listing after the charter: %s" % why)

func test_storage_two_runs_equal_and_save_round_trip(t) -> void:
	var hashes: Array = []
	var last = null
	for run in 2:
		var col := _colony(48, true)
		_market(col[0], col[1])
		var tick := 0
		for d in 2:
			for k in Defs.DAY_TICKS:
				col[0].step(tick)
				col[1].step(tick)
				tick += 1
		hashes.append(_hash(col[1]))
		last = col
	t.check(hashes[0] == hashes[1], "two jobs-on runs hash equal")
	var host = last[0]
	var cit = last[1]
	t.check(cit.check_ledger() == "", "ledger balanced after 2 days: %s" % cit.check_ledger())
	var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
	t.check(JSON.stringify(d).contains("\"stores\""), "a jobs-on save with a family store has the stores key")
	t.check(JSON.stringify(cit.canonical()).contains("\"stores\""), "and the canonical stores row")
	var cit2 = Citizens.new()
	cit2.setup(host, 48, 1, d)
	t.check(_hash(cit2) == hashes[1], "the save round trip keeps the hash")

func test_storage_jobs_off_untouched(t) -> void:
	var col := _colony(49, false)
	var host = col[0]
	var cit = col[1]
	var tick := 0
	for k in Defs.DAY_TICKS:
		host.step(tick)
		cit.step(tick)
		tick += 1
	t.check(cit.hh.stores == null, "jobs off: no storage registry")
	var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
	t.check(not JSON.stringify(d).contains("\"stores\""), "jobs off: no stores save key")
	t.check(not JSON.stringify(cit.canonical()).contains("\"stores\""), "jobs off: no stores hash row")
