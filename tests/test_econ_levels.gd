extends RefCounted
## v0.2.4 LV-C: building levels in the economy after the charter. Tenants fill the housing firms' beds, an empty let is
## given up (abandoned on the map), re-let or pulled down (no refund); growth is gated by research, roads and land
## value; an expansion is a real upgrade (scaffolding on the lot) that a save carries mid-way; old econ saves pad
## their goods; the real charter works with homes above L1 and a home mid-upgrade. Auto-discovered by run_tests.gd.

const DE = preload("res://sim/econ/defs_econ.gd")
const Defs = preload("res://sim/defs.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Levels = preload("res://sim/levels.gd")
const LevelsGrowth = preload("res://sim/levels_growth.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const TC = preload("res://tests/test_charter.gd")

const H := DE.HOURS_PER_DAY
const OWN := DE.ACC_HH + DE.Cls.OWN

# --- Helpers ---------------------------------------------------------------------------------------------------------

func _new_econ(seed: int = 7, pop: int = 2000) -> Array:
	var host = Host.new(seed, pop)
	var e = Econ.new()
	e.debug_checks = true
	var why: String = e.charter(host.colony.econ_charter_input(), 0)
	e.sim = host
	return [e, host, why]

func _reload(e):
	var e2 = Econ.new()
	e2.debug_checks = true
	e2.from_dict(JSON.parse_string(JSON.stringify(e.to_dict())))
	return e2

## An active housing firm at level lvl on stub cell `cell` (claimed in zoning, placed on the stub map).
func _house(e, host, cell: int, lvl: int) -> int:
	var fm = e.firms
	var fid: int = fm.create("housing", cell, OWN)
	fm.activate(fid, lvl)
	e.zoning.claim(cell)
	host.colony.econ_place("house", cell, DE.ACC_FIRM + fid, lvl)
	return fid

func _fund(e, fid: int, amt: int) -> void:
	var paid: int = e.ledger.pay_upto(OWN, DE.ACC_FIRM + fid, amt, DE.Tag.EQUITY_IN, DE.Cause.CHARTER)
	e.firms.note_capital(fid, paid)

func _vacant_at(fm, cell: int) -> Array:
	for a in fm.vacant:
		if int(a[1]) == cell:
			return a
	return []

## Active housing beds already let by firms (before the test adds its own).
func _house_beds(fm) -> int:
	var hs := DE.sector("housing")
	var n := 0
	for fid in fm.n:
		if fm.kind[fid] == hs and fm.status[fid] == DE.FS_ACTIVE:
			n += fm.beds_at(int(fm.level[fid]))
	return n

## Houses on road cells (cell % 4 == 0) until the town's people fill all but the last: that one stands empty.
func _empty_lets(e, host) -> Array:
	var fm = e.firms
	var cap: int = fm.beds_at(1)
	var need: int = maxi(0, e.households.pop_total() - _house_beds(fm))
	var nf: int = (need + cap - 1) / cap + 1
	var fids: Array = []
	for i in nf:
		fids.append(_house(e, host, 8 + 4 * i, 1))
	return fids

func _has_news(e, s0: int, kind: int, subject: int) -> bool:
	for r in e.news.since(s0):
		if int(r.kind) == kind and int(r.subject) == subject:
			return true
	return false

# --- Tenants, abandonment, demolition ----------------------------------------------------------------------------------

func test_econ_levels_tenants_abandon_demolish(t) -> void:
	var r := _new_econ(5, 2000)
	t.check(String(r[2]) == "", "chartered: '%s'" % r[2])
	var e = r[0]
	var host = r[1]
	var fm = e.firms
	t.check(fm.beds_at(1) == Levels.beds("house", 1) * DE.BED_SCALE and fm.beds_at(2) > fm.beds_at(1), "beds by level")
	var fids := _empty_lets(e, host)
	fm.levels_day(0)
	t.check(fm.crowded(int(fids[0])), "the first let is full (crowded): %s" % str(fm.occ.get(int(fids[0]))))
	var tgt := -1
	for fid in fids:
		var o = fm.occ.get(int(fid))
		if o != null and int(o[0]) == 0:
			tgt = int(fid)
	t.check(tgt == int(fids[fids.size() - 1]), "the last let has no tenants (fid %d of %d)" % [tgt, fids.size()])
	t.check(e.households.beds_x == 0, "lets on the map add no off-map beds (beds_x %d)" % e.households.beds_x)
	if tgt < 0:
		return
	var tc: int = fm.cell[tgt]
	for d in fm.EMPTY_D - 1:
		fm.levels_day(0)
	t.check(fm.status_of(tgt) != DE.FS_ACTIVE, "an empty let is given up after %d days" % fm.EMPTY_D)
	t.check(fm.status_of(int(fids[0])) == DE.FS_ACTIVE, "a full let stays")
	t.check(host.colony.lots.has(tc) and host.colony.lots[tc].has("ab") and host.colony.abandoned >= 1,
		"the building stands abandoned on the map")
	var a := _vacant_at(fm, tc)
	t.check(a.size() == 4 and int(a[2]) == 1, "listed as an empty asset at its level: %s" % str(a))
	t.check(e.zoning.is_claimed(tc), "its lot stays claimed")
	t.check(e.check_invariants().is_empty(), "invariants after the abandonment: %s" % str(e.check_invariants()))
	# Nobody re-lets it: DECAY_D days later it is pulled down. No money moves (written off at the bankruptcy).
	var led := JSON.stringify(e.ledger.to_dict())
	var s0: int = e.news.seq()
	e.h += fm.DECAY_D * H
	fm.levels_day(0)
	t.check(not host.colony.lots.has(tc) and host.colony.demolished >= 1, "demolished on the map")
	t.check(_vacant_at(fm, tc).is_empty() and not e.zoning.is_claimed(tc), "the asset is gone and the lot free")
	t.check(JSON.stringify(e.ledger.to_dict()) == led, "no refund: the ledger is unchanged by the demolition")
	t.check(_has_news(e, s0, DE.NewsKind.DEMOLISHED, tc), "the news says so")
	t.check(e.check_invariants().is_empty(), "invariants after the demolition: %s" % str(e.check_invariants()))

func test_econ_levels_relet(t) -> void:
	var r := _new_econ(6, 2000)
	var e = r[0]
	var host = r[1]
	var fm = e.firms
	var fids := _empty_lets(e, host)
	for d in fm.EMPTY_D:
		fm.levels_day(0)
	var tgt := int(fids[fids.size() - 1])
	var tc: int = 8 + 4 * (fids.size() - 1)
	t.check(fm.status_of(tgt) != DE.FS_ACTIVE and not _vacant_at(fm, tc).is_empty(), "the empty let was given up")
	var hs := DE.sector("housing")
	var got: int = e.entry._enter(e, hs, PackedInt64Array([0, 1, 0, 0, 0, DE.Cause.SHORTAGE]), -1, e.ledger.bal(OWN))
	t.check(got > 0, "a buyer takes the empty building (equity %d)" % got)
	var nf := -1
	for fid in fm.n:
		if fm.status[fid] == DE.FS_ACTIVE and fm.kind[fid] == hs and fm.cell[fid] == tc:
			nf = fid
	t.check(nf >= 0 and int(fm.level[nf]) == 1, "a new let on the same lot at its level (fid %d)" % nf)
	t.check(_vacant_at(fm, tc).is_empty(), "off the empty list")
	var lot: Dictionary = host.colony.lots.get(tc, {})
	t.check(not lot.has("ab") and int(lot.get("eo", -1)) == DE.ACC_FIRM + nf, "re-let on the map: %s" % str(lot))
	t.check(e.check_invariants().is_empty(), "invariants after the re-let: %s" % str(e.check_invariants()))

# --- Growth gates and the research cap ------------------------------------------------------------------------------

func test_econ_levels_grow_gate(t) -> void:
	var r := _new_econ(8, 2000)
	var e = r[0]
	var host = r[1]
	var fm = e.firms
	var en = e.entry
	var hs := DE.sector("housing")
	var a := _house(e, host, 20, 1)
	t.check(en._grow_gate(e, a, hs, 1) == 0, "a road lot at L1 may grow")
	var b := _house(e, host, 11, 2)
	t.check(en._grow_gate(e, b, hs, 2) == DE.Cause.NO_ROAD, "no road: held back at L2 with a cause")
	var c := _house(e, host, 24, 2)
	host.colony.max_cap = 2
	t.check(en._host_lv_max(e, hs) == 2, "research caps the level (%d)" % en._host_lv_max(e, hs))
	t.check(en._grow_gate(e, c, hs, 2) == -1, "past the research cap: quietly no")
	host.colony.max_cap = -1
	t.check(en._host_lv_max(e, hs) == fm.s_lvmax[hs], "uncapped: the ladder's top")
	var lv := 1
	while lv + 1 <= fm.s_lvmax[hs] and LevelsGrowth.need(lv + 1) <= 50:
		lv += 1
	if lv + 1 <= fm.s_lvmax[hs]:
		var d := _house(e, host, 28, lv)
		t.check(en._grow_gate(e, d, hs, lv) == DE.Cause.LOW_LAND_VALUE, "L%d -> L%d needs land value %d > 50" % [lv, lv + 1, LevelsGrowth.need(lv + 1)])
	# No level above the cap: activate clamps to the sector's ladder.
	var top := _house(e, host, 32, 99)
	t.check(int(fm.level[top]) == fm.s_lvmax[hs], "a firm never stands above its ladder (%d)" % fm.level[top])

## The news of a home held back for services names the kinds it misses; other causes keep their words.
func test_econ_levels_held_news_names_services(t) -> void:
	var r := _new_econ(8, 2000)
	var e = r[0]
	var a := _house(e, r[1], 20, 1)
	var s0: int = e.news.seq()
	e.news.log(DE.NewsKind.FIRM_EXPAND, a, DE.Cause.FEW_SERVICES, 0, -LevelsGrowth.services_mask(["clinic"]), 6)
	e.news.log(DE.NewsKind.FIRM_EXPAND, a, DE.Cause.NO_ROAD, 0, 2, 2)
	var got: Array = e.news.since(s0)
	t.check(got.size() == 2 and String(got[0].text).ends_with(" cannot grow past level 6: it needs a clinic nearby."), "names the clinic: %s" % str(got))
	t.check(got.size() == 2 and String(got[1].text).ends_with(" cannot grow past level 2: no road."), "no road as before")

# --- Expansion = a real upgrade --------------------------------------------------------------------------------------

## A crowded, funded L1 let on road cell 40 with its expansion started (stage 4 run on an injected candidate).
func _expanding(seed: int) -> Array:
	var r := _new_econ(seed, 2000)
	var e = r[0]
	var host = r[1]
	var fm = e.firms
	var fid := _house(e, host, 40, 1)
	fm.occ[fid] = [fm.beds_at(1), 0]
	_fund(e, fid, e.construction.expansion_cost("housing", 1, 2) * 2 + fm.reserve(fid))
	e.entry._left = PackedInt64Array()
	e.entry._left.resize(DE.SECTORS.size())
	e.entry._cand = PackedInt64Array([fid, fm.serial_of(fid)])
	e.entry._ci = 0
	e.entry._done = 0
	e.entry._exp_run(e)
	return [e, host, fid]

func test_econ_levels_expansion_scaffold(t) -> void:
	var r := _expanding(9)
	var e = r[0]
	var host = r[1]
	var fid: int = r[2]
	var fm = e.firms
	var pid: int = fm.proj[fid]
	t.check(pid >= 0, "the expansion started")
	if pid < 0:
		return
	var p = e.construction._find(pid)
	t.check(p != null and p.has("x") and int(p.get("lv", 0)) == 2, "an upgrade project to L2: %s" % str(p))
	t.check(int(host.colony.lots[40].get("eup", 0)) == 2 and int(host.colony.lots[40].lv) == 1, "scaffolding on the lot")
	t.check(e.check_invariants().is_empty(), "invariants mid-expansion: %s" % str(e.check_invariants()))
	var done := false
	for d in 90:
		for i in H:
			e.hour(host)
		e.sim = host
		if fm.proj[fid] < 0:
			done = true
			break
		t.check(int(host.colony.lots[40].get("eup", 0)) == 2 or not host.colony.lots.has(40), "scaffolding stays while it builds")
	t.check(done, "the expansion finishes within 90 days")
	if done and fm.status_of(fid) == DE.FS_ACTIVE:
		t.check(int(fm.level[fid]) == 2 and int(host.colony.lots[40].lv) == 2 and not host.colony.lots[40].has("eup"),
			"firm and lot at L2 (firm %d, lot %s)" % [fm.level[fid], str(host.colony.lots[40])])
	t.check(e.check_invariants().is_empty(), "invariants after: %s" % str(e.check_invariants()))
	# Cancelled mid-way: the scaffolding comes down, the level stays.
	var r2 := _expanding(10)
	var e2 = r2[0]
	var h2 = r2[1]
	var f2: int = r2[2]
	var p2: int = e2.firms.proj[f2]
	e2.construction.cancel(p2, DE.Cause.BANKRUPTCY)
	t.check(e2.firms.proj[f2] < 0 and int(e2.firms.level[f2]) == 1, "cancelled: still L1")
	t.check(not h2.colony.lots[40].has("eup") and int(h2.colony.lots[40].lv) == 1, "cancelled: no scaffolding, still L1")
	t.check(e2.check_invariants().is_empty(), "invariants after the cancel: %s" % str(e2.check_invariants()))

func test_econ_levels_save_mid_expansion(t) -> void:
	var ra := _expanding(12)
	var rb := _expanding(12)
	var ea = ra[0]
	var eb = rb[0]
	t.check(ea.state_hash() == eb.state_hash(), "same setup, same hash")
	var canon: String = eb.canonical()
	eb = _reload(eb)
	t.check(eb.canonical() == canon, "a save mid-expansion reloads to the same state")
	var pid: int = eb.firms.proj[int(rb[2])]
	var p = eb.construction._find(pid) if pid >= 0 else null
	t.check(p != null and p.has("x"), "the upgrade project survives the save")
	for i in 3 * H:
		ea.hour(ra[1])
		eb.hour(rb[1])
	t.check(ea.state_hash() == eb.state_hash(), "same hash 3 days on (%d / %d)" % [ea.state_hash(), eb.state_hash()])
	t.check(eb.check_invariants().is_empty(), "invariants: %s" % str(eb.check_invariants()))

# --- Old saves pad their goods -----------------------------------------------------------------------------------------

func _to_n(d: Dictionary, n: int) -> Dictionary:
	var o: Dictionary = d.duplicate(true)
	var mk: Dictionary = o.market
	for k in mk.keys():
		var v = mk[k]
		if v is Array and (v as Array).size() == DE.G:
			mk[k] = (v as Array).slice(0, n)
	mk.dem_cat = (mk.dem_cat as Array).slice(0, n * DE.CAT_COUNT)
	mk.dcat_d = (mk.dcat_d as Array).slice(0, n * DE.CAT_COUNT)
	mk.terms = (mk.terms as Array).slice(0, n * 4)
	var ph: Array = mk.ph
	var old: Array = []
	for slot in DE.PH_DAYS:
		old.append_array(ph.slice(slot * DE.G, slot * DE.G + n))
	mk.ph = old
	if n <= DE.G_V1:
		mk.erase("fc")
	for key in ["stats", "gov", "entry", "contracts"]:
		o[key] = _drop_g(o.get(key, {}), n)
	return o

func _drop_g(v, n: int):
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = _drop_g(v[k], n)
		return out
	if v is Array and (v as Array).size() == DE.G:
		return (v as Array).slice(0, n)
	return v

func test_econ_levels_old_save_pad(t) -> void:
	var r := _new_econ(11, 2000)
	var e = r[0]
	var host = r[1]
	for i in 5 * H:
		e.hour(host)
	var cur: Dictionary = JSON.parse_string(JSON.stringify(e.to_dict()))
	for n in [DE.G_V2, DE.G_V1]:
		var old := _to_n(cur, n)
		t.check((old.market.price as Array).size() == n, "fixture has %d goods" % n)
		var e2 = Econ.new()
		e2.debug_checks = true
		e2.from_dict(old)
		t.check(e2.chartered() and (e2.market.prices as PackedInt64Array).size() == DE.G, "%d-good save loads padded to %d" % [n, DE.G])
		var same := ""
		for g in n:
			if e2.market.price(g) != e.market.price(g) and same == "":
				same = "%s %d/%d" % [DE.GOOD_IDS[g], e2.market.price(g), e.market.price(g)]
		t.check(same == "", "old goods keep their prices: %s" % same)
		t.check(e2.check_invariants().is_empty(), "invariants after the %d-good load: %s" % [n, str(e2.check_invariants())])
		var h2 = Host.new(11, 2000)
		for i in 2 * H:
			e2.hour(h2)
		t.check(e2.check_invariants().is_empty(), "runs on (%d goods): %s" % [n, str(e2.check_invariants())])

# --- The real charter with levels (Owen: "the transition to currency works properly") ---------------------------------

func _place_done(s, kind: String) -> int:
	var c = s.colony
	var p: Vector2i = Sandbox._spot(s, kind, c.home)
	if p.x < 0:
		return 0
	var id: int = c.place(kind, p.x, p.y)
	if id != 0:
		c.debug_complete(id)
	return id

func test_econ_levels_real_charter(t) -> void:
	var s = TC._sim()
	var c = s.colony
	t.check(TC._hall(s) != 0, "hall built")
	for k in ["house", "stone_house"]:
		for lv in [2, 3]:
			for g in Levels.gate_techs(k, lv):
				c.tech.unlock(g)
	for nd in c.tech.NODES:
		if (nd.kinds as Array).has("stone_house"):
			c.tech.unlock(String(nd.id))
	# A stone house raised to L3 (sandbox instant upgrade: real footprint and level), a wood house mid-upgrade to L2.
	var ida := _place_done(s, "stone_house")
	t.check(ida != 0, "stone house built")
	var ba = c.building(ida)
	c.sandbox = true
	var ea: String = Levels.apply_upgrade(c, {"id": ida, "to": 3, "by": 0}) if ba != null else "none"
	c.sandbox = false
	t.check(ea == "" and Levels.lv(c.building(ida)) == 3, "stone house at L3 before the charter ('%s')" % ea)
	var idb := _place_done(s, "house")
	t.check(idb != 0, "wood house built")
	var bb = c.building(idb)
	var eb: String = Levels.apply_upgrade(c, {"id": idb, "to": 2, "by": 0}) if bb != null else "none"
	if eb != "" and bb != null:
		print("  (real upgrade refused: '%s'; mid-upgrade keys set by hand)" % eb)
		var u: int = Levels.lv(bb) + 1
		bb.up = u
		bb.up_dl = Defs.zeros()
		bb.up_inc = Defs.zeros()
		bb.up_prog = 0
		bb.up_by = 0
		var list: Array = c._upg
		var i := 0
		while i < list.size() and int(list[i]) < idb:
			i += 1
		list.insert(i, idb)
	t.check(bb != null and bb.has("up"), "wood house mid-upgrade at the charter")
	var beds0: int = c.housing_capacity()
	TC._send(s, CE.charter(s.tick))
	t.check(Charter.chartered(c) and c.econ != null, "chartered with levelled homes")
	if c.econ == null:
		return
	t.check(c.econ.check_invariants().is_empty(), "invariants at the charter: %s" % str(c.econ.check_invariants()))
	t.check(Levels.lv(c.building(ida)) == 3 and c.building(idb).has("up"), "levels and the upgrade survive the charter")
	t.check(c.econ_beds() == beds0 * DE.BED_SCALE and beds0 >= Levels.beds("stone_house", 3),
		"the economy counts the levelled beds (%d map beds)" % beds0)
	# The live sim finishes the hour it is in (an econ hour is DE.HOUR_TICKS ticks), then two whole days run hour by hour.
	var steps := 0
	while c.econ.phase_next != 0 and steps < DE.HOUR_TICKS + 20:
		s.step()
		steps += 1
	var h0: int = c.econ.h
	if c.econ.phase_next == 0:
		for i in 2 * H:
			c.econ.hour(s)
	t.check(c.econ.h >= h0 + 2 * H, "two econ days run (%d steps to the hour, then %d hours)" % [steps, c.econ.h - h0])
	t.check(c.econ.check_invariants().is_empty(), "invariants two days on: %s" % str(c.econ.check_invariants()))
	t.check(Levels.lv(c.building(ida)) == 3, "the L3 home keeps its level")

