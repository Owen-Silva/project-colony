extends RefCounted
## Lane v021-edminister. Owen: "there needs to be a job were you can hire someone to run the schools and build them
## adn stuff for the government" and "do things that people manage without fireing them". Auto-discovered.
## Part 1, the Education minister (role 16, appended last), on a real chartered citizens town with jobs on:
##   hired, it orders a public school when school-age children wait for seats, paid from the treasury (a
##   CONSTRUCTION payment out of ACC_GOV in the journal) and placed as an unfinished town site the builders take up;
##   finished (debug_complete here: the crew's real build is timed by tools/qa/edminister_before_after.gd on cloud),
##   it gets teachers and seats children; an empty treasury orders nothing; the same seed gives the same decisions
##   and hash; save/load keeps the hash; firing hands the school levers back; a 16-role save loads with it vacant.
## Part 2, overrule without firing (econ stub): the player's tax change and contract post go through over the
##   finance / works ministers, who stay on; the tax is held across days until Hand back; changing a held setting is
##   not a new overrule; save/load keeps the hold; quit_at overrules inside ANNOY_DAYS make the official resign
##   (news, role vacant, settings stay as the player left them); the same command script replays to the same hash.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const Commands = preload("res://sim/commands.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const OF = preload("res://sim/econ/officials.gd")
const Econ = preload("res://sim/econ/econ.gd")
const EHost = preload("res://sim/econ/host_stub.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Schools = preload("res://sim/citizens/schools.gd")

const SEED := 43
const FAMILIES := 12
const KIDS := 9
const EDU := 16
const FINANCE := 1
const WORKS := 2

var _a: Dictionary = {}

# --- Part 1: the town ----------------------------------------------------------------------------------------------

static func _send(s, cmd: Dictionary) -> void:
	cmd["tick"] = s.tick
	s.enqueue(cmd)
	s.step()

## A Chill citizens town with jobs on: the sandbox start town plus migrant couples to FAMILIES households, KIDS
## school-age children spread over the households, real building, then a Town Hall and the charter signed.
static func _town(seed: int):
	var was_c: bool = Sim.citizens_new_worlds
	var was_j: bool = HostColony.jobs_new_worlds
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = true
	var s = Sim.new()
	s.new_game(seed)
	Sim.citizens_new_worlds = was_c
	HostColony.jobs_new_worlds = was_j
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	s.step()
	var c = s.colony
	if not c.cit.jobs_on:
		HostColony.jobs_after_load(s, true)
	var founder := 0
	var in_group := 0
	for off: Vector2i in c._rings(12):
		if c.cit.household_ids().size() >= FAMILIES:
			break
		var p := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		if not c.world.passable(p.x, p.y):
			continue
		var a: Dictionary = c._new_agent(p)
		c.agents.append(a)
		c.cit_host.added(a, founder if in_group > 0 else 0, true)
		if in_group == 0:
			founder = int(a.id)
		in_group = (in_group + 1) % 2
	var hids: Array = c.cit.household_ids()
	for k in KIDS:
		var hid: int = int(hids[k % hids.size()])
		var pid: int = int(c.cit.hh.members[hid][0])
		var parent = c.agent(pid)
		var kid: Dictionary = c._new_agent(c._agent_tile(parent))
		kid.born = int(s.tick) - (Schools.SCHOOL_AGE_DAYS + 1) * Defs.DAY_TICKS
		kid.ls = 1
		c.agents.append(kid)
		c.cit_host.added(kid, pid)
	Sandbox.enable(s, false)
	c.instant_build = false
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hall: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hall != 0:
			c.debug_complete(hall)
	while s.tick < 1500 or s.tick % 750 != 5:
		s.step()
	_send(s, CE.charter(s.tick))
	if not Charter.chartered(c):
		Sandbox.charter(s)
	return s

static func _schools(c) -> Array:
	var out: Array = []
	for b in c.buildings:
		if String(b.kind) == "school" and int(b.get("own", 0)) == 0:
			out.append(int(b.id))
	return out

static func _orders(e) -> Array:
	var out: Array = []
	for x in e.officials.record[EDU]:
		if int(x[1]) == OF.EDU_BUILD or int(x[1]) == OF.EDU_BUILD_UNI:
			out.append(x)
	return out

static func _cost(e) -> int:
	return maxi(int(e.construction.cost_estimate("school", 1)), DE.WAGE_LAB_START * OF.EDU_COST_MIN_DAYS)

## Tops the treasury up to six schools' price from the households' money (moved, so money is conserved).
static func _fund(e) -> void:
	var want: int = _cost(e) * 6
	for k in DE.CLS_COUNT:
		var have: int = e.ledger.bal(DE.ACC_GOV)
		if have >= want:
			break
		var take: int = mini(want - have, maxi(0, e.ledger.bal(DE.ACC_HH + k)))
		if take > 0:
			e.ledger.transfer(DE.ACC_HH + k, DE.ACC_GOV, take, DE.Tag.MISC, DE.Cause.PLAYER)

## The run: charter, fund the treasury (households' money moved in, conserved), hire the first candidate, step until
## the minister orders a school (at most 1.3 days), check its payment, overrule the post bonus, finish the school,
## step past the next sunrise and read its staff and the seats.
static func _edu_world(seed: int) -> Dictionary:
	var s = _town(seed)
	var c = s.colony
	var e = c.econ
	var r := {"s": s, "chartered": Charter.chartered(c), "jobs": bool(c.cit.jobs_on)}
	if e == null or not r.chartered:
		return r
	r["holder_n0"] = (e.officials.to_dict().get("holder", []) as Array).size()
	r["ch0"] = bool(c.cit.schools.charter_on)
	_fund(e)
	r["gov0"] = e.ledger.bal(DE.ACC_GOV)
	r["seats0"] = c.cit.schools.seat_report(c.cit)
	r["schools0"] = _schools(c).size()
	var cands: Array = e.officials.candidates(EDU)
	r["cands"] = cands.size()
	if cands.is_empty():
		return r
	_send(s, CE.hire_official(s.tick, "education", int(cands[0].cand)))
	r["hired"] = e.officials.filled(EDU)
	r["style"] = e.officials.style_name(EDU, int(e.officials.traits(EDU, int(cands[0].cand)).style))
	var stop: int = s.tick + Defs.DAY_TICKS * 13 / 10
	while s.tick < stop and _orders(e).is_empty():
		s.step()
	var ord: Array = _orders(e)
	r["orders"] = ord.duplicate(true)
	r["order_tick"] = s.tick
	r["paid"] = false
	if not ord.is_empty():
		var o: Array = ord[0]
		for j in e.ledger.journal_tail(400):
			if int(j.from) == DE.ACC_GOV and String(j.tag) == "construction" and int(j.amt) == int(o[5]):
				r.paid = true
				break
		var bid: int = int(o[6])
		var b = c.building(bid)
		r["bid"] = bid
		r["site_town"] = b != null and int(b.get("own", 0)) == 0 and String(b.kind) == "school"
		r["site_open"] = b != null and not bool(b.done)
	var kinds: Array = []
	for n in e.news.headlines(40):
		kinds.append(int(n.kind))
	r["news_ordered"] = kinds.has(DE.NewsKind.SCHOOL_ORDERED)
	# The player overrules the minister's post bonus: it goes through, the minister stays, the setting is held.
	var pb: int = int(c.cit.gov.post_bonus)
	_send(s, CE.set_school(s.tick, "post_bonus", 2 if pb != 2 else 3))
	r["pb_set"] = int(c.cit.gov.post_bonus)
	r["pb_held"] = e.officials.is_held(EDU, "school:post_bonus")
	r["still_hired"] = e.officials.filled(EDU)
	if r.has("bid"):
		c.debug_complete(int(r.bid))
		var d0: int = int(c.cit_host.cit_day())
		var guard := 0
		while int(c.cit_host.cit_day()) == d0 and guard < Defs.DAY_TICKS + 10:
			s.step()
			guard += 1
		for _i in 1200:
			s.step()
		r["staff"] = int(c.cit.schools.staff_of(int(r.bid)))
	r["seats1"] = c.cit.schools.seat_report(c.cit)
	r["orders_n"] = _orders(e).size()
	r["hash"] = s.state_hash()
	r["rec"] = JSON.stringify(e.officials.record[EDU])
	return r

func _world_a() -> Dictionary:
	if _a.is_empty():
		_a = _edu_world(SEED)
	return _a

func test_edminister_orders_pays_staffs(t) -> void:
	var r := _world_a()
	print("EDMIN a: chartered=%s jobs=%s cands=%s style=%s gov0=%s seats0=%s orders=%s paid=%s staff=%s seats1=%s" % [
		r.get("chartered"), r.get("jobs"), r.get("cands"), r.get("style"), r.get("gov0"), r.get("seats0"),
		r.get("orders"), r.get("paid"), r.get("staff"), r.get("seats1")])
	t.check(bool(r.get("chartered", false)) and bool(r.get("jobs", false)), "a chartered town with jobs on")
	if not r.has("hired"):
		t.check(false, "the education minister could be hired (candidates %s)" % r.get("cands"))
		return
	t.check(int(r.holder_n0) == 16 and not bool(r.ch0), "before the hire: 16-role save, schools not run by the minister")
	var s0: PackedInt64Array = r.seats0
	t.check(int(s0[0]) - int(s0[2]) >= KIDS / 2, "children wait for seats before the hire (%s)" % [s0])
	t.check(bool(r.hired), "education minister hired")
	t.check((r.orders as Array).size() == 1, "one school ordered within 1.3 days: %s" % [r.orders])
	if (r.orders as Array).is_empty():
		return
	t.check(bool(r.paid), "paid from the treasury (CONSTRUCTION out of ACC_GOV, %d)" % int(r.orders[0][5]))
	t.check(int(r.orders[0][5]) >= DE.WAGE_LAB_START * OF.EDU_COST_MIN_DAYS, "the price is at least the floor")
	t.check(bool(r.site_town) and bool(r.site_open), "a town school site the builders take up")
	t.check(bool(r.news_ordered), "news: a new school ordered")
	t.check(bool(r.pb_held) and bool(r.still_hired), "the player's post bonus overrules the minister, who stays on")
	t.check(int(r.orders_n) == 1, "no second order while the first school is open or seating children (%d)" % int(r.orders_n))
	t.check(int(r.get("staff", 0)) > 0, "the finished school has teachers (%d)" % int(r.get("staff", 0)))
	var s1: PackedInt64Array = r.seats1
	t.check(int(s1[1]) > 0 and int(s1[0]) < int(s0[0]), "children seated (%s -> %s)" % [s0, s1])

func test_edminister_deterministic(t) -> void:
	var r := _world_a()
	var b := _edu_world(SEED)
	t.check(int(b.get("hash", 0)) == int(r.get("hash", 1)), "same seed, same hash (%s vs %s)" % [b.get("hash"), r.get("hash")])
	t.check(String(b.get("rec", "x")) == String(r.get("rec", "y")), "same decisions")

func test_edminister_save_load_no_treasury_fire(t) -> void:
	var r := _world_a()
	if not r.has("hash"):
		t.check(false, "world A ran")
		return
	var s = r.s
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	var s2 = Sim.new()
	s2.from_dict(d)
	t.check(s2.state_hash() == s.state_hash(), "hash after load (%d vs %d)" % [s2.state_hash(), s.state_hash()])
	var e2 = s2.colony.econ
	t.check(e2.officials.filled(EDU) and e2.officials.is_held(EDU, "school:post_bonus") and s2.colony.cit.schools.charter_on,
		"the minister, the held post bonus and the minister's schools survive the load")
	for _i in 900:
		s.step()
		s2.step()
	t.check(s2.state_hash() == s.state_hash(), "lockstep after load: 900 ticks on (%d vs %d)" % [s2.state_hash(), s.state_hash()])
	# No treasury, no school: drain ACC_GOV on the loaded copy and ask for one directly.
	var c2 = s2.colony
	var gb: int = e2.ledger.bal(DE.ACC_GOV)
	if gb > 0:
		e2.ledger.transfer(DE.ACC_GOV, DE.ACC_HH + DE.Cls.LAB, gb, DE.Tag.MISC, DE.Cause.PLAYER)
	var n0: int = _orders(e2).size()
	var sc0: int = _schools(c2).size()
	e2.officials._edu_build(e2, c2.cit, "school", c2.cit_host.cit_center(), 20, 0)
	t.check(_orders(e2).size() == n0 and _schools(c2).size() == sc0, "an empty treasury orders no school")
	# Fire: the school levers come back to the player at once.
	var e = s.colony.econ
	_send(s, CE.fire_official(s.tick, "education"))
	t.check(not e.officials.filled(EDU) and e.lever_owner(CE.set_school(0, "post_bonus", 1)).is_empty(), "fired: levers back")
	t.check(not e.officials.is_held(EDU, "school:post_bonus"), "no holds left on a vacant office")
	var ov0: int = e.officials.overrules.size()
	_send(s, CE.set_school(s.tick, "post_bonus", 1))
	t.check(int(s.colony.cit.gov.post_bonus) == 1 and e.officials.overrules.size() == ov0, "player sets it; nobody overruled")

## An old save (officials arrays 16 long, no education keys) loads with the Education minister vacant and hireable.
func test_edminister_old_save_loads(t) -> void:
	var host = EHost.new(9, 1500)
	var e = Econ.new()
	e.charter(host.colony.econ_charter_input(), 0)
	var d: Dictionary = JSON.parse_string(JSON.stringify(e.to_dict()))
	var od: Dictionary = d.get("officials", {})
	t.check((od.get("holder", []) as Array).size() == 16 and not od.has("holds") and not od.has("edu_set"),
		"a world that never hired the minister saves 16 roles and no new keys")
	var e2 = Econ.new()
	e2.from_dict(d)
	t.check(e2.state_hash() == e.state_hash(), "loads to the same hash")
	t.check(not e2.officials.filled(EDU) and e2.officials.candidates(EDU).size() > 0, "role 16 vacant with a shortlist")
	t.check(e2.apply_command(CE.hire_official(0, "education", int(e2.officials.candidates(EDU)[0].cand)), host) == ""
		and e2.officials.filled(EDU), "and can be hired")

# --- Part 2: overrule without firing (econ stub) ----------------------------------------------------------------

func _econ(seed: int) -> Array:
	var host = EHost.new(seed, 2000)
	var e = Econ.new()
	e.debug_checks = true
	e.charter(host.colony.econ_charter_input(), 0)
	return [e, host]

func _hire(e, host, role_id: String) -> bool:
	var list: Array = e.officials.candidates(DE.ROLE_IDS.find(role_id))
	return not list.is_empty() and e.apply_command(CE.hire_official(0, role_id, int(list[0].cand)), host) == ""

func _days(e, d0: int, n: int) -> void:
	for d in range(d0, d0 + n):
		e.officials.day(d)
		e.officials.flush()

func _kinds(e, seq0: int) -> Array:
	var out: Array = []
	for n in e.news.since(seq0):
		out.append(int(n.kind))
	return out

## The scripted session both replays run: hire, overrule a tax and a contract post, change the held tax again,
## days pass, hand back, overrule again.
func _script(e, host) -> void:
	_hire(e, host, "finance")
	_hire(e, host, "works")
	e.apply_command(CE.set_tax(0, "income", 0, 1700), host)
	e.apply_command(CE.post_contract(0, {"kind": "supply", "budget": e.ledger.bal(DE.ACC_GOV) / 20, "good": "planks",
		"qty": 500, "days": 6}), host)
	e.apply_command(CE.set_tax(0, "income", 0, 1900), host)
	_days(e, 1, 3)
	e.apply_command(CE.hand_back(0, "finance", "tax:income:0"), host)
	e.apply_command(CE.auto_award(0, true), host)
	_days(e, 4, 2)

func test_edminister_overrule_tax_and_contract(t) -> void:
	var r := _econ(17)
	var e = r[0]
	var host = r[1]
	t.check(_hire(e, host, "finance") and _hire(e, host, "works"), "finance and works ministers hired")
	var seq0: int = e.news.seq()
	t.check(e.apply_command(CE.set_tax(0, "income", 0, 1700), host) == "" and e.gov.tax_bp("income", 0) == 1700,
		"the player's income tax goes through")
	t.check(e.officials.filled(FINANCE) and e.refusals.is_empty(), "the finance minister stays on")
	t.check(e.officials.is_held(FINANCE, "tax:income:0"), "the tax is now set by the player")
	var ov: Array = e.officials.overrules
	t.check(ov.size() == 1 and String(ov[0].text).begins_with("You overruled ") and String(ov[0].text).find("stays on.") > 0,
		"the toast text: %s" % [ov])
	t.check(_kinds(e, seq0).has(DE.NewsKind.OFFICIAL_OVERRULED), "news: official overruled")
	var spec := {"kind": "supply", "budget": e.ledger.bal(DE.ACC_GOV) / 20, "good": "planks", "qty": 500, "days": 6}
	var why: String = e.apply_command(CE.post_contract(0, spec), host)
	t.check(why == "" and e.officials.filled(WORKS), "the player's contract goes through, the works minister stays (%s)" % why)
	t.check((e.officials.holds[WORKS] as Array).is_empty() and (e.officials.ovr[WORKS] as Array).size() == 1,
		"a one-off action holds nothing but counts as an overrule")
	t.check(e.apply_command(CE.set_tax(0, "income", 0, 1900), host) == "" and (e.officials.ovr[FINANCE] as Array).size() == 1,
		"changing a held setting is not a new overrule")
	_days(e, 1, 3)
	t.check(e.gov.tax_bp("income", 0) == 1900 and e.officials.is_held(FINANCE, "tax:income:0") and e.officials.filled(FINANCE),
		"three days on: still the player's 19%% (%d), still held, minister still on" % e.gov.tax_bp("income", 0))
	var snap: Dictionary = e.officials.snapshot_part()
	var row: Dictionary = {}
	for x in snap.get("roles", []):
		if String(x.get("id", "")) == "finance":
			row = x
	t.check((row.get("held", []) as Array).size() == 1 and String(row.held[0].label) == "Tax (income, class 0)",
		"the officials row lists the held setting: %s" % [row.get("held")])
	# Save and load keep the hold.
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(e.to_dict())))
	t.check(e2.officials.is_held(FINANCE, "tax:income:0") and e2.state_hash() == e.state_hash(), "save/load keeps the hold and the hash")
	# Hand back: no longer held, one overrule forgotten.
	t.check(e.apply_command(CE.hand_back(0, "finance", "tax:income:0"), host) == "", "hand back accepted")
	t.check(not e.officials.is_held(FINANCE, "tax:income:0") and (e.officials.ovr[FINANCE] as Array).is_empty(),
		"handed back: the minister runs it again and calms down")

func test_edminister_resigns_when_overruled_too_often(t) -> void:
	var r := _econ(23)
	var e = r[0]
	var host = r[1]
	t.check(_hire(e, host, "finance"), "finance minister hired")
	var lim: int = e.officials.quit_at(FINANCE)
	t.check(lim >= 4 and lim <= 5, "quit_at %d" % lim)
	var seq0: int = e.news.seq()
	var keys: Array = [["income", 0], ["income", 1], ["income", 2], ["income", 3], ["sales", -1]]
	var sales0: int = e.gov.tax_bp("sales", -1)
	for i in lim:
		var k: Array = keys[i]
		e.apply_command(CE.set_tax(0, String(k[0]), int(k[1]), 400 + 100 * i), host)
		if i == OF.ANNOY_SHOW - 1:
			t.check(e.officials.annoyance_text(FINANCE).begins_with("Annoyed"), "annoyed shown at %d overrules" % OF.ANNOY_SHOW)
		if i == lim - 2:
			t.check(e.officials.annoyance_text(FINANCE).find("Will quit") >= 0, "warned one short of quitting")
			t.check(e.officials.filled(FINANCE), "still on at %d" % (i + 1))
	t.check(not e.officials.filled(FINANCE), "resigned at %d overrules" % lim)
	t.check(_kinds(e, seq0).has(DE.NewsKind.OFFICIAL_RESIGNED), "news: official resigned")
	t.check(e.gov.tax_bp("income", 0) == 400 and e.lever_owner(CE.set_tax(0, "income", 0, 1)).is_empty(),
		"the settings stay as the player left them, the lever is the player's")
	t.check(e.officials.overrules.size() > 0 and bool(e.officials.overrules[-1].resigned), "the toast says so")
	var last: Array = keys[lim - 1]
	t.check(e.gov.tax_bp(String(last[0]), int(last[1])) == 400 + 100 * (lim - 1), "the overrule that made them quit went through too")
	t.check(sales0 >= 0, "sales tax read")

func test_edminister_annoyance_fades(t) -> void:
	var r := _econ(29)
	var e = r[0]
	var host = r[1]
	_hire(e, host, "finance")
	e.apply_command(CE.set_tax(0, "income", 0, 900), host)
	e.apply_command(CE.set_tax(0, "income", 1, 900), host)
	t.check((e.officials.ovr[FINANCE] as Array).size() == 2, "two overrules remembered")
	for _h in DE.HOURS_PER_DAY * (OF.ANNOY_DAYS + 1):
		e.hour(host)
	t.check((e.officials.ovr[FINANCE] as Array).is_empty() and e.officials.annoyance_text(FINANCE) == "",
		"forgotten after %d days" % OF.ANNOY_DAYS)

func test_edminister_overrule_replay_matches(t) -> void:
	var a := _econ(31)
	var b := _econ(31)
	_script(a[0], a[1])
	_script(b[0], b[1])
	t.check(a[0].canonical() == b[0].canonical(), "the same overrule script replays to the same state")
	t.check(a[0].officials.filled(FINANCE) and a[0].officials.filled(WORKS), "both ministers still on")
	t.check(a[0].officials.is_held(WORKS, "auto_award") and not a[0].officials.is_held(FINANCE, "tax:income:0"),
		"auto-award held, the tax handed back")
