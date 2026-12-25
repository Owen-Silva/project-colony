extends RefCounted
## Lane v021-crewwage. Owen: "shouldnt they get paid in money now that the charter isgined", "make sure when you sign
## the charter the transition to currency works properly", "just pressed fire all and now it says this" (the crew
## never left after the charter). Auto-discovered. On a real Chill citizens town with jobs on:
##   before the charter the crew is paid meals from the public stock exactly as before (pay_crew unchanged);
##   the signing day: the crew is paid by the economy (crew_money), pay_crew moves no food for it;
##   each sunrise after: the state's public posts = the live crew x ECON_SCALE, the crew is trimmed to its places
##   (paid one last day) or the state hires idle grown-ups up to them (the crew still hires after the charter);
##   Fire all keeps the building staff's places; firing every building's staff too ends the next sunrise with 0 on
##   the crew and nobody stuck on it (posts 0);
##   the public wage with a full treasury (nothing owed), a short one (part owed) and an empty one with no credit
##   (all owed, arrears), and the crew stays on through arrears;
##   save/load keeps the hash and the lockstep across a sunrise.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const Commands = preload("res://sim/commands.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Levels = preload("res://sim/levels.gd")

const SEED := 43
const FAMILIES := 16

var _w: Dictionary = {}

static func _send(s, cmd: Dictionary) -> void:
	cmd["tick"] = s.tick
	s.enqueue(cmd)
	s.step()

## A Chill citizens town with jobs on: the sandbox start town plus migrant couples to FAMILIES households, a Town Hall,
## then (charter) the charter signed at a fixed tick. Same build as tests/test_edminister.gd without the children.
static func _town(seed: int, charter: bool):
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
	if charter:
		_send(s, CE.charter(s.tick))
		if not Charter.chartered(c):
			Sandbox.charter(s)
	return s

## Steps until the citizens' day turns (the sunrise ran in the last step), at most a day and a bit.
static func _sunrise(s) -> void:
	var c = s.colony
	var d0: int = int(c.cit_host.cit_day())
	var guard := 0
	while int(c.cit_host.cit_day()) == d0 and guard < Defs.DAY_TICKS + 10:
		s.step()
		guard += 1

static func _posts(e) -> int:
	var n := 0
	for row in e.gov.pub_jobs:
		n += int(e.gov._row_jobs(row))
	return n

static func _food(cit) -> int:
	var n := 0
	for r in Defs.FOOD_EAT_ORDER:
		n += int(cit.pub[r])
	return n

static func _copy(s):
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	return s2

static func _snap(s) -> Dictionary:
	var c = s.colony
	return {"crew": c.cit.crew_ids().size(), "places": c.cit.crew_places(), "idle": c.cit_host.cit_idle_adults().size(),
		"posts": _posts(c.econ), "pub": int(c.cit_host.pub_staff_jobs()), "tick": int(s.tick)}

## The run: charter, first sunrise, more places (hire), Fire all (places 0), every building's staff fired.
static func _run(seed: int) -> Dictionary:
	var s = _town(seed, true)
	var c = s.colony
	var e = c.econ
	var r := {"s": s, "chartered": Charter.chartered(c) and e != null and e.chartered(), "jobs": bool(c.cit.jobs_on)}
	if not bool(r.chartered):
		return r
	r["money0"] = c.cit.crew_money()
	r["posts0"] = _posts(e)
	r["crew0"] = c.cit.crew_ids().size()
	# The signing day: pay_crew on a copy moves no public food for the crew.
	var sc = _copy(s)
	var cc = sc.colony.cit
	cc.gov.study_grant = 0
	cc.gov.post_bonus = 0
	if int(cc.gov.crew_pay) <= 0:
		cc.gov.crew_pay = 2
	var f0 := _food(cc)
	cc.gov.pay_crew(cc, int(cc.gov.pay_day) + 1000)
	r["food_moved"] = f0 - _food(cc)
	_sunrise(s)
	r["d1"] = _snap(s)
	# More places: the state hires idle grown-ups at the next sunrise.
	var want: int = mini(int(r.d1.crew) + 4, DC.CREW_SLOTS_MAX)
	_send(s, {"type": "cit_crew", "slots": want, "pay": int(c.cit.gov.crew_pay)})
	r["slots2"] = want
	_sunrise(s)
	r["d2"] = _snap(s)
	r["s2"] = _copy(s)
	# Fire all: places 0; the building staff's places stay.
	_send(s, {"type": "cit_crew", "slots": 0, "pay": int(c.cit.gov.crew_pay)})
	_sunrise(s)
	r["d3"] = _snap(s)
	# Fire every building's staff (count 0): the next sunrise ends with nobody on the crew.
	var was: PackedInt32Array = c.cit.crew_ids().duplicate()
	for row in c.cit_host.pub_staff_rows():
		if int(row.want) > 0:
			_send(s, {"type": "cit_staff", "id": int(row.id), "n": 0})
	_sunrise(s)
	r["d4"] = _snap(s)
	var stuck := 0
	for aid in was:
		if int(c.cit_host.cit_agent(int(aid)).get("gov", 0)) != 0:
			stuck += 1
	r["stuck"] = stuck
	r["was"] = was.size()
	r["hash"] = s.state_hash()
	return r

func _world() -> Dictionary:
	if _w.is_empty():
		_w = _run(SEED)
	return _w

func test_crew_wage_pre_charter_meals_unchanged(t) -> void:
	var s = _town(SEED, false)
	var c = s.colony
	var cit = c.cit
	t.check(not Charter.chartered(c) and bool(cit.jobs_on) and not cit.crew_money(), "before the charter: meals, not money")
	cit.gov.study_grant = 0
	cit.gov.post_bonus = 0
	if int(cit.gov.crew_pay) <= 0:
		cit.gov.crew_pay = 2
	cit.pub[Defs.FOOD_EAT_ORDER[0]] += 500
	var n: int = 0
	for aid in cit.crew_ids():
		if cit.household_of(int(aid)) > 0:
			n += 1
	var f0 := _food(cit)
	cit.gov.pay_crew(cit, int(cit.gov.pay_day) + 1000)
	var moved: int = f0 - _food(cit)
	print("CREWWAGE pre: crew=%d pay=%d moved=%d" % [n, int(cit.gov.crew_pay), moved])
	t.check(n > 0, "the start town has a works crew (%d)" % n)
	t.check(moved == n * int(cit.gov.crew_pay), "each crew member's meals leave the public stock (%d = %d x %d)" % [
		moved, n, int(cit.gov.crew_pay)])

func test_crew_wage_signing_day_and_sunrise(t) -> void:
	var r := _world()
	print("CREWWAGE run: chartered=%s jobs=%s posts0=%s crew0=%s food_moved=%s d1=%s d2=%s d3=%s d4=%s stuck=%s/%s" % [
		r.get("chartered"), r.get("jobs"), r.get("posts0"), r.get("crew0"), r.get("food_moved"), r.get("d1"),
		r.get("d2"), r.get("d3"), r.get("d4"), r.get("stuck"), r.get("was")])
	t.check(bool(r.get("chartered", false)) and bool(r.get("jobs", false)), "a chartered town with jobs on")
	if not r.has("d1"):
		return
	t.check(bool(r.money0), "signed: the crew is paid in money by the economy")
	t.check(int(r.posts0) > 0, "the charter booked the crew as public posts (%d)" % int(r.posts0))
	t.check(int(r.food_moved) == 0, "signed: pay_crew moves no meals for the crew (%d)" % int(r.food_moved))
	var d1: Dictionary = r.d1
	t.check(int(d1.posts) == int(d1.crew) * HostColony.ECON_SCALE, "first sunrise: posts = crew x %d (%d, %d)" % [
		HostColony.ECON_SCALE, int(d1.posts), int(d1.crew)])
	t.check(int(d1.crew) <= int(d1.places) and (int(d1.crew) == int(d1.places) or int(d1.idle) == 0),
		"first sunrise: the crew is its places, or nobody idle is left to hire (%s)" % [d1])

func test_crew_wage_hires_after_charter(t) -> void:
	var r := _world()
	if not r.has("d2"):
		t.check(false, "the run reached the hire")
		return
	var d1: Dictionary = r.d1
	var d2: Dictionary = r.d2
	t.check(int(d2.places) >= int(r.slots2), "the places follow Owen's set places (%d >= %d)" % [int(d2.places), int(r.slots2)])
	t.check(int(d2.crew) == int(d2.places) or int(d2.idle) == 0, "the state hires up to the places while anyone is idle (%s)" % [d2])
	t.check(int(d2.crew) > int(d1.crew) or int(d1.idle) == 0, "the crew grew after the charter (%d -> %d)" % [int(d1.crew), int(d2.crew)])
	t.check(int(d2.posts) == int(d2.crew) * HostColony.ECON_SCALE, "posts follow the hires (%d, %d)" % [int(d2.posts), int(d2.crew)])

## Item 11: Fire all keeps the building staff; firing them too ends the next sunrise with 0 on the crew.
func test_crew_wage_fire_all_then_sunrise(t) -> void:
	var r := _world()
	if not r.has("d4"):
		t.check(false, "the run reached Fire all")
		return
	var d3: Dictionary = r.d3
	var d4: Dictionary = r.d4
	t.check(int(d3.places) == int(d3.pub), "Fire all: the places are the building staff's (%d = %d)" % [int(d3.places), int(d3.pub)])
	t.check(int(d3.crew) <= int(d3.places), "Fire all: the next sunrise trims the crew to them (%d <= %d)" % [int(d3.crew), int(d3.places)])
	t.check(int(d3.crew) < int(r.d2.crew) or int(r.d2.crew) <= int(d3.places), "Fire all: the extra left (%d -> %d)" % [int(r.d2.crew), int(d3.crew)])
	t.check(int(d4.pub) == 0 and int(d4.places) == 0, "every building's staff fired: 0 places (%s)" % [d4])
	t.check(int(d4.crew) == 0, "the next sunrise ends with 0 on the crew (%d)" % int(d4.crew))
	t.check(int(r.stuck) == 0, "nobody stuck on the crew (%d of %d)" % [int(r.stuck), int(r.was)])
	t.check(int(d4.posts) == 0, "no public posts left for the crew (%d)" % int(d4.posts))

## Pays the next day's public wage on a copy with the treasury at cash and, when no_credit, the bank buying no bonds.
static func _payday(s, cash: int, no_credit: bool) -> Dictionary:
	var s2 = _copy(s)
	var e = s2.colony.econ
	var led = e.ledger
	var lab = e.labor
	if no_credit:
		var room: int = int(e.bank.credit_limit(DE.ACC_GOV))
		if room > 0:
			led.lend(DE.ACC_GOV, room, DE.Cause.PLAYER)
	var gb: int = led.bal(DE.ACC_GOV)
	if gb > cash:
		led.transfer(DE.ACC_GOV, DE.ACC_HH + DE.Cls.LAB, gb - cash, DE.Tag.MISC, DE.Cause.PLAYER)
	elif gb < cash:
		led.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_GOV, mini(cash - gb, maxi(0, led.bal(DE.ACC_HH + DE.Cls.OWN))), DE.Tag.MISC, DE.Cause.PLAYER)
	for c in DE.WORK_CLS:
		e.gov._pub_posts(lab, c)
	var wb := 0
	var heads := 0
	for c in DE.WORK_CLS:
		heads += int(lab.workers_at(DE.ACC_GOV, c))
		wb += int(lab.workers_at(DE.ACC_GOV, c)) * int(e.gov.pub_wage[c]) + int(e.gov.owed_w[c])
	var crew0: int = s2.colony.cit.crew_ids().size()
	e.gov.day_payroll_tax(0)
	var owed := 0
	for c in DE.WORK_CLS:
		owed += int(e.gov.owed_w[c])
	_sunrise(s2)
	return {"bill": wb, "heads": heads, "owed": owed, "arrears": e.gov.in_arrears(), "crew0": crew0,
		"crew1": s2.colony.cit.crew_ids().size(), "places1": s2.colony.cit.crew_places(), "posts1": _posts(e)}

func test_crew_wage_treasury_full_short_zero(t) -> void:
	var r := _world()
	if not r.has("s2"):
		t.check(false, "the run reached the hire")
		return
	var s = r.s2
	var full := _payday(s, 1 << 40, false)
	var short := _payday(s, int(full.bill) / 3, true)
	var zero := _payday(s, 0, true)
	print("CREWWAGE pay: full=%s short=%s zero=%s" % [full, short, zero])
	t.check(int(full.heads) > 0 and int(full.bill) > 0, "the crew are public staff with a wage bill (%s)" % [full])
	t.check(int(full.owed) == 0, "full treasury: the crew's public wage is paid in full (owed %d)" % int(full.owed))
	t.check(int(short.owed) > 0 and int(short.owed) < int(short.bill), "short treasury: part paid, the rest owed (%d of %d)" % [
		int(short.owed), int(short.bill)])
	t.check(bool(short.arrears) and bool(zero.arrears), "short or empty treasury with no credit: the state is in arrears")
	t.check(int(zero.owed) > 0, "empty treasury: the wage is owed (%d of %d)" % [int(zero.owed), int(zero.bill)])
	for x: Dictionary in [full, short, zero]:
		t.check(int(x.crew1) == mini(int(x.crew0), int(x.places1)) or int(x.crew1) == int(x.places1),
			"arrears fire nobody: the crew follows its places only (%s)" % [x])
		t.check(int(x.posts1) == int(x.crew1) * HostColony.ECON_SCALE, "posts = crew x %d after the payday (%s)" % [HostColony.ECON_SCALE, x])

func test_crew_wage_save_load(t) -> void:
	var r := _world()
	if not r.has("s2"):
		t.check(false, "the run reached the hire")
		return
	var s = _copy(r.s2)
	var s2 = _copy(s)
	t.check(s2.state_hash() == s.state_hash(), "hash after load (%d vs %d)" % [s2.state_hash(), s.state_hash()])
	_send(s, {"type": "cit_crew", "slots": 0, "pay": int(s.colony.cit.gov.crew_pay)})
	_send(s2, {"type": "cit_crew", "slots": 0, "pay": int(s2.colony.cit.gov.crew_pay)})
	_sunrise(s)
	_sunrise(s2)
	for _i in 300:
		s.step()
		s2.step()
	t.check(s2.state_hash() == s.state_hash(), "lockstep after load across a sunrise trim (%d vs %d)" % [s2.state_hash(), s.state_hash()])
	t.check(s2.colony.cit.crew_ids() == s.colony.cit.crew_ids(), "same crew on both")
	t.check(_posts(s2.colony.econ) == _posts(s.colony.econ), "same public posts on both")

## Lane left-fix: a worked-out quarry of a chartered town counts no places until it works again, so the treasury pays
## nobody for it. Its count (his + / -, else its cap) stays.
func test_crew_wage_worked_out_quarry_has_no_places(t) -> void:
	var dry = preload("res://tests/test_stone_dry.gd")
	var s = _town(SEED, true)
	var c = s.colony
	var h = c.cit_host
	t.check(Charter.chartered(c) and c.cit.crew_money(), "a chartered town, its crew paid in money")
	var p: Vector2i = preload("res://tests/test_simfix2.gd").new()._spot(s, "quarry", c.home)
	t.check(p.x != -1, "a spot for a quarry")
	if p.x == -1:
		return
	h.recount_places()
	var before: int = h.pub_staff_jobs()
	var id: int = c.place("quarry", p.x, p.y)
	c.debug_complete(id)
	var b = c.building(id)
	b.erase("dry")
	h.recount_places()
	var works: int = h.pub_staff_jobs()
	t.check(works > before, "a quarry that works has places (%d, then %d)" % [before, works])
	for v in [1, 2]:
		b["dry"] = v
		h.recount_places()
		t.check(h.pub_staff_jobs() == before, "worked out (%d): no places (%d = %d)" % [v, h.pub_staff_jobs(), before])
		t.check(h.pub_staff_want(id) == works - before, "its count stays (%d)" % h.pub_staff_want(id))
	b.erase("dry")
	h.recount_places()
	t.check(h.pub_staff_jobs() == works, "it works again: its places are back (%d = %d)" % [h.pub_staff_jobs(), works])
	# The same by itself: no rock left near home, the colony marks the quarry, the next sunrises pay nobody for it.
	_send(s, {"type": "cit_crew", "slots": 0, "pay": int(c.cit.gov.crew_pay)})
	dry._clear(s, c.home, dry.NEAR + 16)
	_sunrise(s)
	_sunrise(s)
	t.check(int(b.get("dry", 0)) != 0, "the town marked the quarry as worked out")
	var want := 0
	for row in h.pub_staff_rows():
		if int(row.id) != id:
			want += int(row.want)
	var crew: int = c.cit.crew_ids().size()
	print("CREWWAGE quarry: before=%d works=%d want=%d crew=%d idle=%d posts=%d" % [before, works, want, crew,
		h.cit_idle_adults().size(), _posts(c.econ)])
	t.check(crew <= want, "the crew is the other buildings' staff at most (%d <= %d)" % [crew, want])
	t.check(_posts(c.econ) == crew * HostColony.ECON_SCALE, "and the treasury pays just those (%d, %d)" % [_posts(c.econ), crew])

## Lane small-5: the same for a public mine with nothing left in its deposit, and what five days of it cost the town.
func test_crew_wage_worked_out_mine_has_no_places(t) -> void:
	var s = _town(SEED, true)
	var c = s.colony
	var h = c.cit_host
	t.check(Charter.chartered(c) and c.cit.crew_money(), "a chartered town, its crew paid in money")
	h.recount_places()
	var before: int = h.pub_staff_jobs()
	var p: Vector2i = preload("res://tests/test_simfix2.gd").new()._spot(s, "sawmill", c.home)
	t.check(p.x != -1, "a spot for the mine")
	if p.x == -1:
		return
	# Built where the crew can walk to, over whatever is there; the deposit is the nearest one's (as tests/test_hauling.gd).
	var dep: Dictionary = {}
	for r in [40, 80, 160]:
		for d: Dictionary in c.world.deposits_in_rect(c.home.x - r, c.home.y - r, 2 * r + 1, 2 * r + 1):
			if dep.is_empty() and c.deposit_left(int(d.id)) > 0:
				dep = d
	t.check(not dep.is_empty(), "a deposit in this world")
	if dep.is_empty():
		return
	var id: int = c.place_checked("mine", p.x, p.y)
	t.check(id > 0, "the mine is placed")
	c.debug_complete(id)
	var b = c.building(id)
	b["dep"] = int(dep.id)
	h.recount_places()
	var works: int = h.pub_staff_jobs()
	t.check(works > before, "a mine with something left has places (%d, then %d)" % [before, works])
	# Five days each way from the same town: the mine with its deposit, and the mine with nothing left. No places set for
	# the works crew itself, so the crew is the buildings' staff.
	_send(s, {"type": "cit_crew", "slots": 0, "pay": int(c.cit.gov.crew_pay)})
	_sunrise(s)
	var left: Array = _five_days(_copy(s), "digs", id, int(dep.id), false)
	var dry: Array = _five_days(_copy(s), "empty", id, int(dep.id), true)
	t.check(int(left[-1].pub) == works, "five days on the working mine still has its places (%d = %d)" % [int(left[-1].pub), works])
	t.check(int(dry[-1].pub) == before, "the empty one has none (%d = %d)" % [int(dry[-1].pub), before])
	t.check(int(dry[-1].posts) == int(dry[-1].crew) * HostColony.ECON_SCALE and int(dry[-1].crew) <= before,
		"the treasury pays the other buildings' staff only (%d posts, crew %d of %d)" % [int(dry[-1].posts), int(dry[-1].crew), before])
	t.check(int(dry[-1].bill) < int(left[-1].bill), "the public wages of a day are smaller (%d < %d)" % [int(dry[-1].bill), int(left[-1].bill)])
	c.mined[int(dep.id)] = int(dep.amount)
	h.recount_places()
	t.check(h.pub_staff_jobs() == before, "nothing left: no places (%d = %d)" % [h.pub_staff_jobs(), before])
	t.check(h.pub_staff_want(id) == works - before, "its count stays (%d)" % h.pub_staff_want(id))
	for row in h.pub_staff_rows():
		if int(row.id) == id:
			t.check(int(row.places) == 0, "and its row says 0 places (%d)" % int(row.places))
	c.mined.erase(int(dep.id))
	h.recount_places()
	t.check(h.pub_staff_jobs() == works, "it can dig again: its places are back (%d = %d)" % [h.pub_staff_jobs(), works])

## small-5: the places are gone with the last of the deposit, and so are the workers, though the crew has room for them:
## they do other work, the count the player set stays, and neither he nor "Restart" puts anyone there.
func test_crew_wage_worked_out_mine_lets_its_workers_go(t) -> void:
	var s = _town(SEED, true)
	var c = s.colony
	var h = c.cit_host
	_send(s, {"type": "cit_crew", "slots": 12, "pay": int(c.cit.gov.crew_pay)})
	_sunrise(s)
	var p: Vector2i = preload("res://tests/test_simfix2.gd").new()._spot(s, "sawmill", c.home)
	var dep: Dictionary = {}
	for r in [40, 80, 160]:
		for d: Dictionary in c.world.deposits_in_rect(c.home.x - r, c.home.y - r, 2 * r + 1, 2 * r + 1):
			if dep.is_empty() and c.deposit_left(int(d.id)) > 0:
				dep = d
	t.check(p.x != -1 and not dep.is_empty(), "a spot for the mine and a deposit")
	if p.x == -1 or dep.is_empty():
		return
	var id: int = c.place_checked("mine", p.x, p.y)
	c.debug_complete(id)
	var b = c.building(id)
	b["dep"] = int(dep.id)
	var free := 0
	for aid in c.cit.crew_ids():                       # hands for it: two crew members with no job
		if free < 2 and int(c.agent(int(aid)).b) != 0:
			c._release(c.agent(int(aid)))
			c.building(int(c.agent(int(aid)).b)).workers -= 1
			c.agent(int(aid)).b = 0
		if int(c.agent(int(aid)).b) == 0:
			free += 1
	t.check(h.staff(id, 2) == "" and int(b.workers) == 2, "setup: two work in the mine (%d of the crew's %d)" % [int(b.workers), c.cit.crew_ids().size()])
	c.mined[int(dep.id)] = int(dep.amount)
	for i in HostColony.STAFF_TICKS + 1:
		s.step()
	t.check(int(b.workers) == 0, "nothing left: its workers are let go (%d)" % int(b.workers))
	t.check(h.pub_staff_want(id) == 2, "the count he set stays (%d)" % h.pub_staff_want(id))
	_sunrise(s)
	for row in c.econ.gov.pub_jobs:
		if int(row[0]) == id:
			t.check(int(c.econ.gov._row_jobs(row)) == 0, "the treasury pays no post there (%d)" % int(c.econ.gov._row_jobs(row)))
	t.check(c.cit.crew_places() >= c.cit.crew_ids().size() and not c.cit.crew_ids().is_empty(), "the crew has room for all of them (%d of %d)" % [c.cit.crew_ids().size(), c.cit.crew_places()])
	for aid in c.cit.crew_ids():                       # somebody is free to go there, if anyone were sent
		var a = c.agent(int(aid))
		if int(a.b) != 0:
			c._release(a)
			c.building(int(a.b)).workers -= 1
			a.b = 0
			break
	t.check(h.staff(id, Levels.crew_max(b)) == "" and int(b.workers) == 0, "Restart puts nobody there (%d)" % int(b.workers))
	t.check(h.pub_staff_want(id) == Levels.crew_max(b), "but the count is what he set (%d)" % h.pub_staff_want(id))
	c.mined.erase(int(dep.id))
	h.staff(id, 1)
	t.check(int(b.workers) == 1, "with something to dig it takes workers again (%d)" % int(b.workers))

## Five sunrises of town s with mine id on deposit dep (dry: nothing left in it); prints and returns each day.
static func _five_days(s, tag: String, id: int, dep: int, dry: bool) -> Array:
	var c = s.colony
	var out: Array = []
	for d in 5:
		if dry:
			c.mined[dep] = int(c.world.deposit(dep).amount)
		else:
			c.mined.erase(dep)
		_sunrise(s)
		var r := _snap(s)
		r["bill"] = int(c.econ.gov.crew_wage_day().bill)
		out.append(r)
		print("CREWWAGE mine %s day %d: places=%d crew=%d idle=%d posts=%d bill=%d staff=%d" % [tag, d + 1, int(r.pub), int(r.crew),
			int(r.idle), int(r.posts), int(r.bill), int(c.building(id).workers)])
	return out

func test_crew_wage_deterministic(t) -> void:
	var r := _world()
	var b := _run(SEED)
	t.check(int(b.get("hash", 0)) == int(r.get("hash", 1)), "same seed, same hash (%s vs %s)" % [b.get("hash"), r.get("hash")])
