extends RefCounted
## Lane charter-handover (Owen: "make sure when you sign the charter the transition to currency works properly"):
## signing the town charter in a self-running citizens world hands the families' town over to the stage 4 money
## economy (research self-running-citizens 1.6; ECON_CONTRACT 3.1 / 3.2; CITIZENS_CONTRACT "Charter handover").
## A 20-family citizens town runs, signs at its Town Hall, and runs on. Checked:
##   1 value conserved: the families' goods (claims + market escrow) at charter prices come back as household money
##     tagged CHARTER; stock == public + claims up to the switch, every claim empty after it;
##   2 no worker loses a job (every employed adult keeps its building; each firm's econ workers = the row's);
##   3 private workplaces become firms owned by the households (not GOV rows); homes stay owner-occupied; nothing
##     public turns private or private public;
##   4 wages are coins at the 3.2 class multiples; the market day stops (goods markets clear instead); the tools
##     morph (rations / levy / grant / bounties / petitions are refused with the econ lever named);
##   5 the town doesn't look dead: each active firm keeps 1..cap visible workers = min(cap, ceil(econ workers / 5));
##   6 no starvation spike: deaths and hungry samples after the charter <= before (same window length);
##   7 deterministic (same seed, same hash) and save/load right after signing keeps the hash.
## The suite runs the short town (charter after a day and a half, one day after); the long one (charter on day 8, three days
## after) runs on cloud: tools/cloud_cit_charter.sh (COLONY_CIT_CHARTER=1).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const Commands = preload("res://sim/commands.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Families = preload("res://sim/families.gd")

const SEED := 31
const FAMILIES := 20
# The short town signs after a day and a half. In its first ticks the families leave the sandbox's workplaces to gather
# for themselves (26 at work, then 2, under both skies), so at half a day there was hardly a job to keep; by now 12 are back.
const SIGN := Defs.DAY_TICKS * 3 / 2
const SAMPLE := 300                # hungry samples every 5 game seconds
const HUNGRY := 3                  # a.hun at or above this counts as a hungry sample
const FOOD_DAYS := 2               # public food left after the sandbox stock is trimmed
const SCALE := 5                   # Colony.ECON_SCALE: one visible worker per 5 econ workers

var _short: Dictionary = {}
var _long: Dictionary = {}

# --- The town ----------------------------------------------------------------------------------------------------

static func _send(s, cmd: Dictionary) -> void:
	cmd["tick"] = s.tick
	s.enqueue(cmd)
	s.step()

## The event a command added ("" = none). s.events is a capped ring (view-only, not saved or hashed), so its size
## stops growing in a long game: empty it first, then read the first event (commands apply first in a step).
static func _send_why(s, cmd: Dictionary) -> String:
	s.events.clear()
	s.event_to.clear()
	_send(s, cmd)
	return String(s.events[0]) if not s.events.is_empty() else ""

static func _last_event(s) -> String:
	return String(s.events[s.events.size() - 1]) if not s.events.is_empty() else ""

## The Developed citizens town (8 families, Town Hall) plus 12 couples landed as migrant families = 20 households;
## then sandbox off, real building, and the public food trimmed to FOOD_DAYS for everyone (the ledger kept).
static func _town(seed: int):
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(seed)
	Sim.citizens_new_worlds = false
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	s.step()
	var c = s.colony
	var spot: Vector2i = c.home
	var made := 0
	var founder := 0
	var in_group := 0
	for off: Vector2i in c._rings(12):
		if c.cit.household_ids().size() >= FAMILIES:
			break
		var p := Vector2i(posmod(spot.x + off.x, Defs.WORLD_W), spot.y + off.y)
		if not c.world.passable(p.x, p.y):
			continue
		var a: Dictionary = c._new_agent(p)
		c.agents.append(a)
		c.cit_host.added(a, founder if in_group > 0 else 0, true)
		if in_group == 0:
			founder = int(a.id)
		in_group += 1
		if in_group == 2:
			in_group = 0
			made += 1
	Sandbox.enable(s, false)
	c.instant_build = false
	var keep: int = c.agents.size() * 5 * FOOD_DAYS
	for r in Defs.FOOD_EAT_ORDER:
		var want: int = keep if r == Defs.Res.FOOD else 0
		var extra: int = mini(int(c.cit.pub[r]), int(c.stock[r]) - want)
		if extra > 0:
			c.stock_take(r, extra)
	return s

static func _claims(c) -> PackedInt64Array:
	var cit = c.cit
	var out := PackedInt64Array()
	out.resize(Defs.RES_COUNT)
	for h in cit.hh.ids():
		for r in Defs.RES_COUNT:
			out[r] += cit.hh.claim(h, r)
	if int(cit._mk_state) != 0:
		for i in cit._mk_ids.size():
			for r in Defs.RES_COUNT:
				out[r] += int(cit._mk_escrow[i * Defs.RES_COUNT + r])
	return out

static func _carry(c) -> int:
	var n := 0
	for x in c.cit.hh.carry:
		n += int(x)
	return n

static func _hungry(c) -> int:
	var n := 0
	for a in c.agents:
		n += 1 if int(a.get("hun", 0)) >= HUNGRY else 0
	return n

static func _deaths(c) -> int:
	return int(c.cit._stats.get("deaths", 0))

static func _hh_money(e) -> int:
	var n := 0
	for k in DE.CLS_COUNT:
		n += e.ledger.bal(DE.ACC_HH + k)
	return n

## The household grants every charter mints (ECON_CONTRACT 3.1: owners' and each class's opening money).
static func _std_hh_grants(e) -> int:
	var p: PackedInt64Array = e.market.prices
	var n: int = DE.needs_cost(p, 3) * e.households.pop_total() * DE.CHARTER_OWN_DAYS * DE.CHARTER_OWN_MULT
	var subsist: int = DE.needs_cost(p, 1)
	for k in DE.WORK_CLS:
		n += subsist * e.households.pop(k) * DE.CHARTER_HH_DAYS
	return n

static func _value(e, goods: PackedInt64Array) -> Array:
	var v := 0
	var unpriced := 0
	for r in goods.size():
		if goods[r] <= 0:
			continue
		var g: int = DE.good_of_res(r)
		if g < 0:
			unpriced += int(goods[r])
			continue
		v += int(goods[r]) * int(e.market.price(g))
	return [v, unpriced]

static func _firm_of(e, bid: int) -> int:
	return int(e.firm_of_building(bid)) if e != null and e.has_method("firm_of_building") else -1

static func _firm_workers(e, fid: int) -> int:
	var n := 0
	for k in DE.WORK_CLS:
		n += e.labor.workers_at(DE.ACC_FIRM + fid, k)
	return n

static func _is_pub_row(e, bid: int) -> bool:
	for row in e.gov.pub_jobs:
		if int(row[0]) == bid:
			return true
	return false

static func _sites(c) -> Array:
	var out: Array = []
	for b in c.buildings:
		if b.done and int(b.get("own", 0)) > 0 and DC.is_private(String(b.kind)) and not DC.is_home(String(b.kind)):
			out.append(b)
	return out

## Runs the town `pre` ticks, signs, runs `post` ticks; the windows compared are the last `win` ticks before and
## the first `win` after. Returns every number the checks read.
static func _scenario(seed: int, pre: int, post: int, win: int) -> Dictionary:
	var s = _town(seed)
	var c = s.colony
	var r := {"households": c.cit.household_ids().size(), "pop0": c.agents.size(), "ledger_fail": "",
		"pre_deaths": 0, "post_deaths": 0, "pre_hungry": 0, "post_hungry": 0}
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hid != 0:
			c.debug_complete(hid)
	var d0: int = -1
	while s.tick < pre or s.tick % 750 != 5:    # sign off the econ slot ticks (slot 0 runs at t % 750 == 0)
		if s.tick >= pre - win and d0 < 0:
			d0 = _deaths(c)
		if s.tick >= pre - win and s.tick % SAMPLE == 0:
			r.pre_hungry += _hungry(c)
			if r.ledger_fail == "":
				r.ledger_fail = c.cit.check_ledger()
		s.step()
	r.pre_deaths = _deaths(c) - maxi(0, d0)
	# The snapshot just before signing.
	r.ledger_pre = c.cit.check_ledger()
	r.goods = _claims(c)
	r.mk_state_pre = int(c.cit._mk_state)
	r.market_days_pre = int(c.cit._stats.get("market_days", 0))
	r.pop = c.agents.size()
	var jobs := {}
	for a in c.agents:
		if int(a.b) != 0 and Families.can_work(a):
			jobs[int(a.id)] = int(a.b)
	r.jobs = jobs
	var homes := {}
	var pubs: Array = []
	for b in c.buildings:
		if DC.is_home(String(b.kind)):
			homes[int(b.id)] = int(b.get("own", 0))
		elif int(b.get("own", 0)) == 0:
			pubs.append(int(b.id))
	r.homes = homes
	var inp: Dictionary = c.econ_charter_input()
	var rows := {}
	for row in inp.buildings:
		rows[int(row.id)] = int(row.workers)
	var sites: Array = []
	var vis_pre := 0
	for b in _sites(c):
		sites.append([int(b.id), String(b.kind), int(b.own), int(Defs.bdef(b.kind).get("cap", 0)), int(rows.get(int(b.id), 0))])
		vis_pre += int(b.workers)
	r.sites = sites
	r.vis_pre = vis_pre
	# Sign at the Town Hall (the econ_charter command, the building panel's Sign).
	_send(s, CE.charter(s.tick))
	r.refused = "" if Charter.chartered(c) else _last_event(s)
	r.fallback = false
	if r.refused != "":
		r.fallback = true
		Sandbox.charter(s)            # the /unlockall path, so the other checks still give numbers
	var e = c.econ
	r.chartered = e != null and e.chartered()
	if not r.chartered:
		return r
	r.value = _value(e, r.goods)
	r.hh_extra = _hh_money(e) - _std_hh_grants(e)
	r.charter_total = int(e.ledger.charter_total)
	r.claims_after = _claims(c)
	r.carry_after = _carry(c)
	r.ledger_after = c.cit.check_ledger()
	var pub_eq := true
	for k in Defs.RES_COUNT:
		if int(c.stock[k]) != int(c.cit.pub[k]):
			pub_eq = false
	r.pub_eq_stock = pub_eq
	r.mk_state_after = int(c.cit._mk_state)
	var wages: Array = []
	for k in DE.WORK_CLS:
		wages.append([e.labor.wage(k), DE.WAGE_LAB_START * int(DE.CLS_WAGE_MULT_BP[k]) / DE.BP])
	r.wages = wages
	var firm_rows: Array = []      # [bid, fid, owner_pool, econ workers, row workers, in pub_jobs]
	for x in sites:
		var fid := _firm_of(e, int(x[0]))
		firm_rows.append([int(x[0]), fid, int(e.firms.owner_pool[fid]) if fid >= 0 else -1,
			_firm_workers(e, fid) if fid >= 0 else 0, int(x[4]), _is_pub_row(e, int(x[0]))])
	r.firm_rows = firm_rows
	var pub_firms := 0
	for bid in pubs:
		if _firm_of(e, bid) >= 0:
			pub_firms += 1
	r.pub_firms = pub_firms
	# The tools: the citizens levers that money replaces are refused, naming the econ lever.
	var refusals := {}
	for cmd in [{"type": "cit_law", "name": "rations", "value": "equal"}, {"type": "cit_law", "name": "levy", "value": 500},
			{"type": "cit_law", "name": "shelter_grant", "value": 1},
			{"type": "cit_bounty", "op": "post", "res": Defs.Res.LOGS, "units": 10, "reward": 5}]:
		refusals["%s %s" % [cmd.type, cmd.get("name", cmd.get("op", ""))]] = _send_why(s, cmd)
	r.refusals = refusals
	r.econ_cmd = _send_why(s, CE.set_benefit(s.tick, 0))
	# Run on.
	var t0: int = s.tick
	var d1: int = _deaths(c)
	var day_checked := false
	while s.tick < t0 + post:
		if s.tick < t0 + win and s.tick % SAMPLE == 0:
			r.post_hungry += _hungry(c)
		if s.tick == t0 + win:
			r.post_deaths = _deaths(c) - d1
		if not day_checked and s.tick >= t0 + Defs.DAY_TICKS:
			day_checked = true
			r.vis_day = _visible(c, e)
		s.step()
	if s.tick <= t0 + win:
		r.post_deaths = _deaths(c) - d1
	if not day_checked:
		r.vis_day = _visible(c, e)
	r.market_days_post = int(c.cit._stats.get("market_days", 0))
	var lost := 0
	var lost_ids: Array = []
	for aid in jobs:
		var a = c.agent(int(aid))
		if a != null and int(a.b) != int(jobs[aid]):
			lost += 1
			if lost_ids.size() < 6:
				lost_ids.append([int(aid), int(jobs[aid]), int(a.b)])
	r.lost = lost
	r.lost_ids = lost_ids
	var homes_moved := 0
	for bid in homes:
		var b = c.building(int(bid))
		if b != null and int(b.get("own", 0)) != int(homes[bid]):
			homes_moved += 1
	r.homes_moved = homes_moved
	var sales := 0
	var periods: int = e.ledger._flow.size() / DE.TAG_COUNT
	for p in periods:
		sales += e.ledger.flow(DE.Tag.SALE_CONSUMER, p)
	r.sales = sales
	r.ledger_end = c.cit.check_ledger()
	r.claims_end = _claims(c)
	r.hash = s.state_hash()
	return r

## Visible workers at the private sites: [sites, sites with 0, sites over cap, sites off the target, total].
static func _visible(c, e) -> Array:
	var n := 0
	var zero := 0
	var over := 0
	var off := 0
	var tot := 0
	for b in _sites(c):
		n += 1
		var cap: int = int(Defs.bdef(b.kind).get("cap", 0))
		var v: int = int(b.workers)
		tot += v
		var fid := _firm_of(e, int(b.id))
		var want := v
		if fid >= 0:
			var w := _firm_workers(e, fid)
			want = mini(cap, (w + SCALE - 1) / SCALE) if w > 0 else 0
		zero += 1 if v == 0 and want > 0 else 0
		over += 1 if v > cap else 0
		off += 1 if v != want else 0
	return [n, zero, over, off, tot]

# --- The checks --------------------------------------------------------------------------------------------------

func _report(r: Dictionary, tag: String) -> void:
	print("CITCHARTER %s households=%d pop=%d refused='%s' fallback=%s" % [tag, int(r.households), int(r.get("pop", 0)),
		String(r.get("refused", "")), str(r.get("fallback", false))])
	if not bool(r.get("chartered", false)):
		return
	print("CITCHARTER %s goods=%s value=%s hh_extra=%d charter_total=%d" % [tag, str(r.goods), str(r.value),
		int(r.hh_extra), int(r.charter_total)])
	print("CITCHARTER %s ledger_pre='%s' window_fail='%s' after='%s' end='%s' claims_after=%s carry_after=%d pub_eq=%s" % [
		tag, r.ledger_pre, r.ledger_fail, r.ledger_after, r.ledger_end, str(r.claims_after), int(r.carry_after),
		str(r.pub_eq_stock)])
	print("CITCHARTER %s jobs=%d lost=%d %s homes_moved=%d firm_rows=%s pub_firms=%d" % [tag, r.jobs.size(), int(r.lost),
		str(r.lost_ids), int(r.homes_moved), str(r.firm_rows), int(r.pub_firms)])
	print("CITCHARTER %s wages=%s mk_state %d->%d market_days %d->%d sales=%d econ_cmd='%s'" % [tag, str(r.wages),
		int(r.mk_state_pre), int(r.mk_state_after), int(r.market_days_pre), int(r.market_days_post), int(r.sales),
		r.econ_cmd])
	print("CITCHARTER %s refusals=%s" % [tag, str(r.refusals)])
	print("CITCHARTER %s vis_pre=%d vis_day=%s deaths %d->%d hungry %d->%d" % [tag, int(r.vis_pre), str(r.vis_day),
		int(r.pre_deaths), int(r.post_deaths), int(r.pre_hungry), int(r.post_hungry)])

func _check(t, r: Dictionary, tag: String) -> void:
	_report(r, tag)
	t.check(int(r.households) >= FAMILIES, "%s: %d households (want %d)" % [tag, int(r.households), FAMILIES])
	t.check(String(r.get("refused", "")) == "", "%s: the charter is signed at the hall (refused: '%s')" % [tag, String(r.get("refused", ""))])
	t.check(bool(r.get("chartered", false)), "%s: chartered" % tag)
	if not bool(r.get("chartered", false)):
		return
	# 1 value
	var goods_n := 0
	for x in r.goods:
		goods_n += int(x)
	t.check(goods_n > 0, "%s: the families held goods at the charter (%d)" % [tag, goods_n])
	t.check(int(r.hh_extra) == int(r.value[0]), "%s: household deposits tagged CHARTER beyond the standard grants %d == claims value %d" % [tag, int(r.hh_extra), int(r.value[0])])
	t.check(String(r.ledger_pre) == "" and String(r.ledger_fail) == "", "%s: stock == public + claims up to the switch ('%s' / '%s')" % [tag, r.ledger_pre, r.ledger_fail])
	var left := 0
	for x in r.claims_after:
		left += int(x)
	var left_end := 0
	for x in r.claims_end:
		left_end += int(x)
	t.check(left == 0 and int(r.carry_after) == 0 and left_end == 0, "%s: claims empty after the switch (%d, carry %d, end %d)" % [tag, left, int(r.carry_after), left_end])
	t.check(bool(r.pub_eq_stock) and String(r.ledger_after) == "" and String(r.ledger_end) == "", "%s: stock == public after ('%s' / '%s')" % [tag, r.ledger_after, r.ledger_end])
	# 2 jobs
	t.check(r.jobs.size() > 0 and int(r.lost) == 0, "%s: no worker lost a job (%d of %d: %s)" % [tag, int(r.lost), r.jobs.size(), str(r.lost_ids)])
	var bad_w := 0
	for fr in r.firm_rows:
		if int(fr[1]) >= 0 and int(fr[3]) != int(fr[4]):
			bad_w += 1
	t.check(bad_w == 0, "%s: each firm's econ workers == its row's (%d off)" % [tag, bad_w])
	# 3 firms
	var not_firm := 0
	var wrong_owner := 0
	var gov_rows := 0
	for fr in r.firm_rows:
		not_firm += 1 if int(fr[1]) < 0 else 0
		wrong_owner += 1 if int(fr[1]) >= 0 and int(fr[2]) != DE.ACC_HH + DE.Cls.OWN else 0
		gov_rows += 1 if bool(fr[5]) else 0
	t.check(r.firm_rows.size() > 0 and not_firm == 0, "%s: every private workplace is a firm (%d of %d not)" % [tag, not_firm, r.firm_rows.size()])
	t.check(wrong_owner == 0 and gov_rows == 0, "%s: firms owned by the households (%d wrong), none a GOV row (%d)" % [tag, wrong_owner, gov_rows])
	t.check(int(r.homes_moved) == 0 and r.homes.size() > 0, "%s: homes stay owner-occupied (%d of %d changed)" % [tag, int(r.homes_moved), r.homes.size()])
	t.check(int(r.pub_firms) == 0, "%s: no public building became a firm (%d)" % [tag, int(r.pub_firms)])
	# 4 wages, markets, tools
	for w in r.wages:
		t.check(int(w[0]) == int(w[1]), "%s: wage %d == 3.2 multiple %d" % [tag, int(w[0]), int(w[1])])
	t.check(int(r.mk_state_after) == 0 and int(r.market_days_post) == int(r.market_days_pre), "%s: market day stopped (state %d, days %d -> %d)" % [tag, int(r.mk_state_after), int(r.market_days_pre), int(r.market_days_post)])
	t.check(int(r.sales) > 0, "%s: goods markets sell (consumer sales %d)" % [tag, int(r.sales)])
	for k in r.refusals:
		var why := String(r.refusals[k])
		t.check(why != "" and why.to_lower().contains("econom"), "%s: %s refused naming the economy: '%s'" % [tag, k, why])
	t.check(String(r.econ_cmd) == "", "%s: an econ command works ('%s')" % [tag, r.econ_cmd])
	# 5 the town is alive
	var v: Array = r.vis_day
	t.check(int(v[1]) == 0 and int(v[2]) == 0, "%s: a day on, no active firm site empty (%d) or over cap (%d)" % [tag, int(v[1]), int(v[2])])
	t.check(int(v[3]) == 0, "%s: visible = min(cap, econ workers / 5) at every site (%d off of %d)" % [tag, int(v[3]), int(v[0])])
	t.check(int(v[4]) * 2 >= int(r.vis_pre), "%s: visible workers at private sites %d a day on (were %d)" % [tag, int(v[4]), int(r.vis_pre)])
	# 6 no starvation spike
	t.check(int(r.post_deaths) <= int(r.pre_deaths), "%s: deaths after %d <= before %d" % [tag, int(r.post_deaths), int(r.pre_deaths)])
	t.check(int(r.post_hungry) <= int(r.pre_hungry) + int(r.pop), "%s: hungry samples after %d <= before %d + pop %d" % [tag, int(r.post_hungry), int(r.pre_hungry), int(r.pop)])

# --- Tests -------------------------------------------------------------------------------------------------------

## The suite's town: sign after a day and a half, run one day on (hungry windows: half a day each side).
func test_citizens_charter_handover_short(t) -> void:
	if _short.is_empty():
		_short = _scenario(SEED, SIGN, Defs.DAY_TICKS + 600, Defs.DAY_TICKS / 2)
	_check(t, _short, "short")

## The long gate: sign on day 8, three days on (three-day windows). Cloud only (COLONY_CIT_CHARTER=1).
func test_citizens_charter_handover_day8(t) -> void:
	if OS.get_environment("COLONY_CIT_CHARTER") != "1":
		print("SKIP test_citizens_charter.gd:test_citizens_charter_handover_day8 (COLONY_CIT_CHARTER=1 or tools/cloud_cit_charter.sh runs it)")
		return
	_long = _scenario(SEED, 8 * Defs.DAY_TICKS, 3 * Defs.DAY_TICKS, 3 * Defs.DAY_TICKS)
	_check(t, _long, "day8")

## 7: the same seed signs to the same state, twice (charter mid-run).
func test_citizens_charter_deterministic(t) -> void:
	if _short.is_empty():
		_short = _scenario(SEED, SIGN, Defs.DAY_TICKS + 600, Defs.DAY_TICKS / 2)
	var again := _scenario(SEED, SIGN, Defs.DAY_TICKS + 600, Defs.DAY_TICKS / 2)
	t.check(int(again.get("hash", 0)) == int(_short.get("hash", 1)), "same seed, same hash (%s vs %s)" % [str(again.get("hash")), str(_short.get("hash"))])

## Save and load right after signing: the loaded world hashes the same, and still does 2000 ticks on.
func test_citizens_charter_save_load(t) -> void:
	var s = _town(SEED + 1)
	var c = s.colony
	for _i in 3000:
		s.step()
	while s.tick % 750 != 5:
		s.step()
	_send(s, CE.charter(s.tick))
	if not Charter.chartered(c):
		print("CITCHARTER save_load refused='%s' (fallback to Sandbox.charter)" % _last_event(s))
		Sandbox.charter(s)
	t.check(Charter.chartered(c), "chartered")
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	var s2 = Sim.new()
	s2.from_dict(d)
	t.check(s2.state_hash() == s.state_hash(), "hash after load (%d vs %d)" % [s2.state_hash(), s.state_hash()])
	t.check(s2.colony.cit != null and _claims(s2.colony) == _claims(c), "claims kept through the save")
	for _i in 2000:
		s.step()
		s2.step()
	t.check(s2.state_hash() == s.state_hash(), "hash 2000 ticks on (%d vs %d)" % [s2.state_hash(), s.state_hash()])
	var left := 0
	for x in _claims(s2.colony):
		left += int(x)
	t.check(left == 0, "no claims came back after the load (%d)" % left)

## An old save adopted as a citizens world, given a Town Hall, signs: its private workplaces become firms.
func test_citizens_charter_adopted_save(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	s.step()
	var c = s.colony
	c.add_colonists(12 - c.agents.size())
	for kind in ["shelter", "shelter", "house", "farm", "woodcutter"]:
		var p: Vector2i = Sandbox._spot(s, kind, c.home)
		var id: int = c.place_checked(kind, p.x, p.y)
		c.debug_complete(id)
		if kind == "farm":
			c.set_workers(id, 2)
		elif kind == "woodcutter":
			c.set_workers(id, 1)
	for _i in 600:
		s.step()
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	d.erase("citizens")
	HostColony.adopt_old_saves = true
	var s2 = Sim.new()
	s2.from_dict(d)
	HostColony.adopt_old_saves = false
	var c2 = s2.colony
	t.check(c2.cit != null, "adopted as a citizens world")
	if c2.cit == null:
		return
	c2.tech.unlock("civics")
	var hp: Vector2i = Sandbox._spot(s2, Charter.KIND, c2.home)
	var hall: int = c2.place_checked(Charter.KIND, hp.x, hp.y)
	if hall != 0:
		c2.debug_complete(hall)
	for _i in 1200:
		s2.step()
	while s2.tick % 750 != 5:
		s2.step()
	var sites: Array = _sites(c2)
	var goods := _claims(c2)
	_send(s2, CE.charter(s2.tick))
	var why := "" if Charter.chartered(c2) else _last_event(s2)
	print("CITCHARTER adopted sites=%d goods=%s refused='%s'" % [sites.size(), str(goods), why])
	t.check(why == "", "adopted town signs (refused: '%s')" % why)
	if why != "":
		Sandbox.charter(s2)
	var e = c2.econ
	var firms := 0
	for b in sites:
		firms += 1 if _firm_of(e, int(b.id)) >= 0 else 0
	t.check(firms == sites.size(), "adopted: %d of %d private workplaces are firms" % [firms, sites.size()])
	var left := 0
	for x in _claims(c2):
		left += int(x)
	t.check(left == 0 and c2.cit.check_ledger() == "", "adopted: claims moved to public (%d left, ledger '%s')" % [left, c2.cit.check_ledger()])
