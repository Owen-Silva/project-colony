extends RefCounted
## Lane gov-laws: the Government laws that act, sim side. The work-day law scales a citizen's output (short 85 /
## normal 100 / long 115 %); night work "fires" keeps a lit worker at it through the dusk call (never in a storm, never
## the downed, children or someone already sheltering); cit_petition grant (a public site, approval +5, met +10, not
## met in DC.PROMISE_DAYS = -15 once and reopened) and decline (-10, quiet 3 days); cit_bounty post / take / deliver /
## pay exact / short pay paid later / cancel / filled / at most 3 / bad values, and families taking one in play; the
## default canonical untouched; a lockstep pair with JSON copies; save / load; an old save without the new keys; the
## host stub taking the new commands. Pure tests on the real Sim with citizens on (and the stub).

const Skies = preload("res://tests/sky.gd")
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Families = preload("res://sim/families.gd")
const Gov = preload("res://sim/citizens/gov.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")

const SEED := 41
const FOOD := Defs.Res.FOOD
const LOGS := Defs.Res.LOGS
const STONE := Defs.Res.STONE
const NEW_KEYS := ["bounties", "bounty_next_id", "pet_granted", "pet_quiet"]
var _keep: Array = []

## A citizens world (difficulty `diff` when >= 0, set before the landing), three ticks in.
func _world(seed := SEED, diff := -1):
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	_keep.append(s)
	s.new_game(seed)
	Sim.citizens_new_worlds = false
	if diff >= 0:
		s.enqueue({"type": "difficulty", "tick": 0, "value": diff})
	for i in 3:
		s.step()
	return s

func _cmd(s, d: Dictionary) -> String:
	d["tick"] = s.tick
	return String(s.colony.cit.apply_command(d))

func _law(s, name: String, value) -> String:
	return _cmd(s, {"type": "cit_law", "name": name, "value": value})

func _post(s, res, units, reward) -> String:
	return _cmd(s, {"type": "cit_bounty", "op": "post", "res": res, "units": units, "reward": reward})

func _answer(s, hid: int, ans: String) -> String:
	return _cmd(s, {"type": "cit_petition", "hid": hid, "answer": ans})

## Landed working adults (not elders, not down), ascending id.
func _workers(s) -> Array:
	var out: Array = []
	for a in s.colony.agents:
		if int(a.get("hh", 0)) != 0 and int(a.get("ls", 0)) == Families.ADULT and not a.down:
			out.append(int(a.id))
	out.sort()
	return out

## A building of `kind` in Chebyshev rings rmin..rmax round `at` (first free spot), more than `far` tiles from every
## tile in `away`; finished unless `site`. 0 = no room.
func _place(s, kind: String, at: Vector2i, rmin: int, rmax: int, away: Array = [], far := 0, site := false) -> int:
	var c = s.colony
	for r in range(rmin, rmax + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var p := Vector2i(posmod(at.x + dx, Defs.WORLD_W), at.y + dy)
				var ok := true
				for f in away:
					if Defs.tile_dist(p, f) <= far:
						ok = false
						break
				if not ok or c.placement_error(kind, p.x, p.y) != "":
					continue
				var id: int = c.place(kind, p.x, p.y)
				if id > 0:
					if not site:
						c.debug_complete(id)
					return id
	return 0

func _at(s, bid: int) -> Vector2i:
	var b = s.colony.building(bid)
	return Vector2i(int(b.x), int(b.y))

## Unfinished public buildings of `kind`, ascending id.
func _sites(s, kind: String) -> Array:
	var out: Array = []
	for b in s.colony.buildings:
		if b.kind == kind and not b.done and int(b.get("own", 0)) == 0:
			out.append(int(b.id))
	out.sort()
	return out

func _has_gl(canon: Array) -> bool:
	for x in canon:
		if x is Array and not x.is_empty() and str(x[0]) == "gl":
			return true
	return false

## A household (not in `skip`) whose petition is the campfire one, after update_petition on each in order; 0 = none.
func _open_petition(s, skip: Array = []) -> int:
	var cit = s.colony.cit
	for h in cit.hh.ids():
		if skip.has(int(h)):
			continue
		cit.gov.update_petition(cit, int(h))
		if String(cit.hh.petition[h]) == Gov.PET_CAMPFIRE:
			return int(h)
	return 0

## Goods into storage, public (the colony stock and the ledger together, as a delivery does).
func _give(s, r: int, n: int) -> void:
	s.colony.stock[r] += n
	s.colony.cit.deposit(0, r, n)

## A load reaching storage under ledger owner `co` (a bounty load when negative), the colony stock alongside.
func _deliver(s, co: int, r: int, n: int) -> void:
	s.colony.stock[r] += n
	s.colony.cit.deposit(co, r, n)

func _food(cit, owner: int) -> int:
	var n := 0
	for r in Defs.FOOD_EAT_ORDER:
		n += int(cit.held(owner, r))
	return n

func _strip(v, keys: Array) -> void:
	if typeof(v) == TYPE_DICTIONARY:
		for k in keys:
			v.erase(k)
		for k in v:
			_strip(v[k], keys)
	elif typeof(v) == TYPE_ARRAY:
		for x in v:
			_strip(x, keys)

# --- Work day ---------------------------------------------------------------------------------------------------

func test_work_day_scales_citizens_output(t) -> void:
	var s = _world()
	var c = s.colony
	var site := _place(s, "farm", c.home, 4, 30, [], 0, true)
	var ws := _workers(s)
	if site == 0 or ws.is_empty():
		t.check(false, "setup: site %d, workers %d" % [site, ws.size()])
		return
	t.check(c.cit_host.work_pct() == 100 and int(c.cit.gov.wpct) == 100, "the default work day is 100 %")
	var a = c.agent(ws[0])
	var got := {}
	for wd in ["normal", "long", "short"]:
		t.check(_law(s, "work_day", wd) == "", "work day %s accepted" % wd)
		got[wd + "_pct"] = int(c.cit_host.work_pct())
		t.check(int(c.cit_wpct) == int(c.cit_host.work_pct()), "the colony's copy of the work day follows the law (%s)" % wd)
		var b = c.building(site)
		var p0: int = int(b.progress)
		a.task = {"k": "build", "s": "work", "b": site}
		a.work = 1 << 30
		c._work(a)
		got[wd] = int(b.progress) - p0
	print("CITLAWS work day: ", got)
	t.check(int(got.normal) > 0, "a citizen builds (%d a tick)" % int(got.normal))
	t.check(int(got.long) == int(got.normal) * 115 / 100, "long = normal x 115 %% (%d vs %d)" % [got.long, got.normal])
	t.check(int(got.short) == int(got.normal) * 85 / 100, "short = normal x 85 %% (%d vs %d)" % [got.short, got.normal])
	t.check(int(got.normal_pct) == 100 and int(got.long_pct) == 115 and int(got.short_pct) == 85,
		"work_pct reads 100 / 115 / 85")
	t.check(_law(s, "work_day", "double") == "Work day is short, normal or long", "a bad work day is refused in words")
	var o = Sim.new()
	_keep.append(o)
	o.new_game(SEED)
	o.step()
	t.check(o.colony.cit_host == null, "a citizens-off world has no work-day hook (old colonies unchanged)")

# --- Night work: fires ------------------------------------------------------------------------------------------

## wave-b: with live weather the law asks for THIS colony's storm (here or due within the storm call), not the old
## world-wide storm clock.
func test_fires_with_live_weather(t) -> void:
	var s = _world(SEED, Defs.Difficulty.CHILL)
	var c = s.colony
	var host = c.cit_host
	var fire := _place(s, "campfire", c.home, 3, 20)
	var lit: int = _place(s, "farm", _at(s, fire), 2, Defs.WARM_RADIUS) if fire > 0 else 0
	var ws := _workers(s)
	if lit == 0 or ws.is_empty():
		t.check(false, "setup: fire %d, lit farm %d, workers %d" % [fire, lit, ws.size()])
		return
	var a = c.agent(ws[0])
	a.b = lit
	a.task = {"k": "build", "s": "go", "b": lit}
	t.check(_law(s, "night_work", "fires") == "", "night work fires accepted")
	s._wx_start(false)
	c.storm_now = false
	var seen := {"none": 0, "due": 0, "far": 0, "here": 0}
	var bad := 0
	var t0: int = s.tick - posmod(s.tick, WD.REFRESH)
	for i in 4000:
		s.tick = t0 + i * 300
		Weather.refresh(s)
		var e := Weather.storm_eta(s, c.home.x, c.home.y)
		var k := "none" if e < 0 else ("here" if e == 0 else ("due" if e <= Defs.STORM_CALL else "far"))
		if int(seen[k]) >= 3:
			continue
		seen[k] += 1
		if host.works_late(a) != (k == "none" or k == "far"):
			bad += 1
		if int(seen.none) >= 3 and int(seen.due) >= 3 and int(seen.far) >= 3 and int(seen.here) >= 3:
			break
	t.check(bad == 0 and int(seen.none) > 0 and int(seen.due) > 0 and int(seen.far) > 0 and int(seen.here) > 0,
		"live weather: works on under a clear sky, not in this colony's storm or its warning (%d wrong, seen %s)" % [bad, seen])

func test_fires_lit_worker_works_unlit_shelters(t) -> void:
	Skies.both(func(_live): _fires_lit_worker_works_unlit_shelters(t))

func _fires_lit_worker_works_unlit_shelters(t) -> void:
	var s = _world(SEED, Defs.Difficulty.HARD)
	var c = s.colony
	var host = c.cit_host
	var fire := _place(s, "campfire", c.home, 3, 20)
	var fat: Vector2i = _at(s, fire) if fire > 0 else Vector2i.ZERO
	var lit: int = _place(s, "farm", fat, 2, Defs.WARM_RADIUS) if fire > 0 else 0
	var dark: int = _place(s, "farm", fat, Defs.WARM_RADIUS + 4, 40, c.campfire_tiles(), Defs.WARM_RADIUS) if fire > 0 else 0
	var ws := _workers(s)
	if fire == 0 or lit == 0 or dark == 0 or ws.size() < 2:
		t.check(false, "setup: fire %d, lit farm %d, dark farm %d, workers %d" % [fire, lit, dark, ws.size()])
		return
	Skies.calm(s, 100000)
	var a1 = c.agent(ws[0])
	var a2 = c.agent(ws[1])
	a1.b = lit
	a2.b = dark
	a1.task = {"k": "build", "s": "go", "b": lit}
	a2.task = {"k": "build", "s": "go", "b": dark}
	t.check(not host.works_late(a1) and not host.works_late(a2), "night work home (the default): nobody works late")
	t.check(_law(s, "night_work", "fires") == "", "night work fires accepted")
	t.check(host.works_late(a1), "fires: a worker at a farm by a lit campfire keeps working")
	t.check(not host.works_late(a2), "fires: a worker out of the light goes in")
	var ch: Dictionary = a1.duplicate()
	ch["ls"] = Families.CHILD
	var dn: Dictionary = a1.duplicate()
	dn["down"] = true
	var sh: Dictionary = a1.duplicate()
	sh["task"] = {"k": "shelter", "s": "go"}
	var nb: Dictionary = a1.duplicate()
	nb["b"] = 0
	t.check(not host.works_late(ch) and not host.works_late(dn) and not host.works_late(sh) and not host.works_late(nb),
		"never a child, the downed, someone already sheltering or someone with no workplace")
	Skies.storm(s, 50)
	var in_storm: bool = host.works_late(a1)
	Skies.storm_due(s, Defs.STORM_CALL)
	var warned: bool = host.works_late(a1)
	Skies.storm_due(s, Defs.STORM_CALL + 1)
	var before_warn: bool = host.works_late(a1)
	t.check(not in_storm and not warned and before_warn, "never in a storm or its warning (storm %s, warned %s, before %s)"
		% [in_storm, warned, before_warn])
	Skies.calm(s, 100000)
	# the dusk call itself (Colony._tick_agent)
	c.night_call = true
	a1.wait = 5
	a2.wait = 5
	c._tick_agent(a1)
	c._tick_agent(a2)
	t.check(String(a1.task.get("k", "")) == "build" and String(a2.task.get("k", "")) == "shelter",
		"at the dusk call the lit worker works on (%s), the unlit one shelters (%s)" % [a1.task.get("k", ""),
		a2.task.get("k", "")])
	Skies.storm(s, 50)
	a1.wait = 5
	c._tick_agent(a1)
	t.check(String(a1.task.get("k", "")) == "shelter", "a storm sends the lit worker in too")
	Skies.calm(s, 100000)
	t.check(_law(s, "night_work", "home") == "", "night work back home")
	a1.task = {"k": "build", "s": "go", "b": lit}
	a1.wait = 5
	c._tick_agent(a1)
	t.check(String(a1.task.get("k", "")) == "shelter", "home: the lit worker goes in as before")
	c.night_call = false
	t.check(_law(s, "night_work", "always") == "Night work is home or fires", "a bad night-work law is refused in words")

# --- Petitions --------------------------------------------------------------------------------------------------

func test_petition_grant_promise_met(t) -> void:
	var s = _world(SEED, Defs.Difficulty.HARD)
	var cit = s.colony.cit
	var hh = cit.hh
	t.check(not cit.has_campfire(), "setup: Hard lands with no campfire")
	var h := _open_petition(s)
	if h == 0:
		t.check(false, "setup: a family petitions for a campfire")
		return
	t.check(_answer(s, h, "maybe") == "A petition is answered grant or decline", "a bad answer is refused in words")
	t.check(_answer(s, 999, "grant") == "There is no such family", "no such family")
	hh.approval[h] = 50
	var n0 := _sites(s, "campfire").size()
	t.check(_answer(s, h, "grant") == "", "grant accepted")
	var sites := _sites(s, "campfire")
	t.check(sites.size() == n0 + 1, "a grant places a public campfire site (%d -> %d)" % [n0, sites.size()])
	t.check(int(hh.pet_granted[h]) == maxi(1, int(s.day)) and int(hh.approval[h]) == 55,
		"granted on day %d, approval 50 -> %d" % [hh.pet_granted[h], hh.approval[h]])
	var fam := "Family %d" % hh.crest[h]
	t.check(_answer(s, h, "grant") == "%s's petition is already granted" % fam
		and _answer(s, h, "decline") == "%s's petition is already granted" % fam, "a granted petition is not answered twice")
	t.check(_has_gl(cit.canonical()), "a grant on record is in canonical() (the lockstep hash)")
	cit.gov.update_petition(cit, h)
	t.check(String(hh.petition[h]) == Gov.PET_CAMPFIRE and int(hh.approval[h]) == 55, "still waiting the same day")
	if sites.size() > 0:
		s.colony.debug_complete(int(sites[-1]))
	cit.gov.update_petition(cit, h)
	t.check(String(hh.petition[h]) == "" and int(hh.pet_granted[h]) == 0 and int(hh.approval[h]) == 65,
		"the campfire built: the petition is met, approval +10 (%d)" % hh.approval[h])

func test_petition_broken_promise_reopens(t) -> void:
	var s = _world(SEED + 1, Defs.Difficulty.HARD)
	var cit = s.colony.cit
	var hh = cit.hh
	var h := _open_petition(s)
	if h == 0:
		t.check(false, "setup: a family petitions for a campfire")
		return
	hh.approval[h] = 50
	t.check(_answer(s, h, "grant") == "", "grant accepted")
	var d0: int = int(hh.pet_granted[h])
	s.day = d0 + DC.PROMISE_DAYS - 1
	cit.gov.update_petition(cit, h)
	t.check(int(hh.pet_granted[h]) == d0 and int(hh.approval[h]) == 55, "within the promise: no hit")
	s.day = d0 + DC.PROMISE_DAYS
	cit.gov.update_petition(cit, h)
	t.check(int(hh.pet_granted[h]) == 0 and int(hh.approval[h]) == 40 and String(hh.petition[h]) == Gov.PET_CAMPFIRE,
		"not met in %d days: approval -15 (%d), the petition open again" % [DC.PROMISE_DAYS, hh.approval[h]])
	cit.gov.update_petition(cit, h)
	t.check(int(hh.approval[h]) == 40, "the broken promise costs once")
	var n := _sites(s, "campfire").size()
	t.check(_answer(s, h, "grant") == "", "it can be granted again")
	t.check(_sites(s, "campfire").size() == n and int(hh.approval[h]) == 45 and int(hh.pet_granted[h]) == int(s.day),
		"the open site is the promise again (no second site), approval +5")

func test_petition_decline_and_quiet(t) -> void:
	var s = _world(SEED + 2, Defs.Difficulty.HARD)
	var cit = s.colony.cit
	var hh = cit.hh
	var h := _open_petition(s)
	if h == 0:
		t.check(false, "setup: a family petitions for a campfire")
		return
	t.check(not _has_gl(cit.canonical()), "no petition answered: canonical() as before")
	hh.approval[h] = 50
	var n0 := _sites(s, "campfire").size()
	t.check(_answer(s, h, "decline") == "", "decline accepted")
	var q: int = int(hh.pet_quiet[h])
	t.check(String(hh.petition[h]) == "" and int(hh.approval[h]) == 40 and q == maxi(1, int(s.day)) + 3
		and _sites(s, "campfire").size() == n0, "declined: approval -10, quiet to day %d, nothing built" % q)
	t.check(_answer(s, h, "decline") == "Family %d has no open petition" % hh.crest[h], "nothing left to answer")
	t.check(_has_gl(cit.canonical()), "a decline on record is in canonical()")
	s.day = q - 1
	cit.gov.update_petition(cit, h)
	t.check(String(hh.petition[h]) == "" and int(hh.pet_quiet[h]) == q, "quiet until day %d" % q)
	s.day = q
	cit.gov.update_petition(cit, h)
	t.check(String(hh.petition[h]) == Gov.PET_CAMPFIRE and int(hh.pet_quiet[h]) == 0, "the quiet over: they ask again")
	t.check(not _has_gl(cit.canonical()), "nothing on record any more: canonical() as before")

func test_petition_depot_grant_places_storage(t) -> void:
	var s = _world(SEED + 3)
	var cit = s.colony.cit
	var hh = cit.hh
	var h: int = int(hh.ids()[0])
	hh.petition[h] = Gov.PET_DEPOT
	hh.approval[h] = 50
	var n0 := _sites(s, Gov.PET_DEPOT_KIND).size()
	var why := _answer(s, h, "grant")
	var sites := _sites(s, Gov.PET_DEPOT_KIND)
	t.check(why == "" and sites.size() == n0 + 1 and int(hh.approval[h]) == 55,
		"a depot grant places a public %s site ('%s')" % [Gov.PET_DEPOT_KIND, why])
	if sites.size() > 0:
		s.colony.debug_complete(int(sites[-1]))
	cit.gov.update_petition(cit, h)
	t.check(String(hh.petition[h]) == "" and int(hh.approval[h]) == 65, "a depot standing: met, +10")

# --- Bounties ---------------------------------------------------------------------------------------------------

func test_bounty_refusals_and_max(t) -> void:
	var s = _world(SEED + 4)
	var gov = s.colony.cit.gov
	var bad := [
		[{"op": "x"}, "A bounty is posted or cancelled"],
		[{"op": "cancel", "id": 9}, "There is no open bounty 9"],
		[{"op": "post", "res": 99, "units": 10, "reward": 1}, "Bounties are for food, logs or stone"],
		[{"op": "post", "res": Defs.Res.PLANKS, "units": 10, "reward": 1}, "Bounties are for food, logs or stone"],
		[{"op": "post", "res": "logs", "units": 10, "reward": 1}, "Bounties are for food, logs or stone"],
		[{"op": "post", "res": LOGS, "units": 15, "reward": 1}, "A bounty asks 10 to 500 units, in tens"],
		[{"op": "post", "res": LOGS, "units": 0, "reward": 1}, "A bounty asks 10 to 500 units, in tens"],
		[{"op": "post", "res": LOGS, "units": 510, "reward": 1}, "A bounty asks 10 to 500 units, in tens"],
		[{"op": "post", "res": LOGS, "units": 20.5, "reward": 1}, "A bounty asks 10 to 500 units, in tens"],
		[{"op": "post", "res": LOGS, "units": 20, "reward": 0}, "A bounty pays 1 to 50 meals per 10 delivered"],
		[{"op": "post", "res": LOGS, "units": 20, "reward": 51}, "A bounty pays 1 to 50 meals per 10 delivered"],
	]
	for row in bad:
		var d: Dictionary = row[0].duplicate()
		d["type"] = "cit_bounty"
		var why := _cmd(s, d)
		t.check(why == String(row[1]), "%s refused: '%s'" % [row[0], why])
	t.check(gov.bounties.is_empty() and int(gov.bounty_next_id) == 1, "refusals change nothing")
	t.check(_post(s, LOGS, 20, 3) == "" and _post(s, STONE, 10.0, 1.0) == "" and _post(s, FOOD, 500, 50) == "",
		"three posts accepted (whole floats too, as off the wire)")
	t.check(_post(s, LOGS, 10, 1) == "At most 3 bounties are open at once", "a fourth is refused")
	var rows: Array = s.colony.cit.bounty_rows()
	t.check(rows.size() == 3 and int(rows[0].id) == 1 and int(rows[1].id) == 2 and int(rows[2].id) == 3
		and int(rows[1].res) == STONE and int(rows[1].units) == 10 and int(rows[1].reward) == 1
		and int(rows[0].done) == 0 and int(rows[0].paid) == 0 and int(rows[0].takers) == 0, "bounty_rows: %s" % [rows])
	t.check(_cmd(s, {"type": "cit_bounty", "op": "cancel", "id": 2.0}) == "", "cancel accepted")
	rows = s.colony.cit.bounty_rows()
	t.check(rows.size() == 2 and int(rows[0].id) == 1 and int(rows[1].id) == 3, "the cancelled one is gone")
	t.check(_cmd(s, {"type": "cit_bounty", "op": "cancel", "id": 2}) == "There is no open bounty 2", "cancelled once")
	t.check(_post(s, LOGS, 10, 1) == "" and int(gov.bounty(4).get("id", 0)) == 4, "ids never reused: the next is 4")

func test_bounty_take_deliver_pay_exact(t) -> void:
	var s = _world(SEED + 5)
	var c = s.colony
	var cit = c.cit
	_give(s, FOOD, 300)
	t.check(_post(s, LOGS, 20, 3) == "", "post 20 logs at 3 meals per 10")
	var ws := _workers(s)
	if ws.is_empty():
		t.check(false, "setup: workers")
		return
	var aid: int = ws[0]
	var hid: int = cit.household_of(aid)
	cit.set_job(aid, DC.Job.BOUNTY, 1)
	t.check(cit.bounty_takers(1) == 1 and int(cit.bounty_rows()[0].takers) == 1 and int(c.agent(aid).job) == DC.Job.BOUNTY,
		"a taker on bounty 1")
	var co: int = -(1 * DC.BOUNTY_CO + hid)
	var logs0: int = cit.held(0, LOGS)
	var pf0 := _food(cit, 0)
	var hf0 := _food(cit, hid)
	_deliver(s, co, LOGS, 10)
	t.check(cit.held(0, LOGS) == logs0 + 10 and _food(cit, hid) == hf0 + 3 and _food(cit, 0) == pf0 - 3,
		"10 delivered: the logs are public, the family is paid 3 meals from the public food")
	_deliver(s, co, LOGS, 7)
	var row: Dictionary = cit.gov.bounty(1)
	t.check(int(row.get("done", 0)) == 17 and int(row.get("paid", 0)) == 5 and _food(cit, hid) == hf0 + 5,
		"17 delivered: 5 paid (3 x 17 / 10 rounded down)")
	_deliver(s, co, STONE, 10)
	t.check(int(cit.gov.bounty(1).get("done", 0)) == 17 and _food(cit, hid) == hf0 + 5, "the wrong good counts for nothing")
	_deliver(s, co, LOGS, 10)
	t.check(cit.gov.bounty(1).is_empty() and cit.gov.bounty_res(1) == -1 and cit.bounty_rows().is_empty(),
		"filled at 20: closed")
	t.check(_food(cit, hid) == hf0 + 6 and _food(cit, 0) == pf0 - 6 and cit.held(0, LOGS) == logs0 + 27,
		"paid exactly 3 x 20 / 10 = 6 meals in all; every log delivered is public (%d)" % (cit.held(0, LOGS) - logs0))
	t.check(int(c.agent(aid).job) == DC.Job.NONE and cit.bounty_takers(1) == 0, "the taker is let go when it fills")
	_deliver(s, co, LOGS, 10)
	t.check(_food(cit, hid) == hf0 + 6 and cit.held(0, LOGS) == logs0 + 37, "a closed bounty: public goods, no pay")
	# cancel lets the takers go
	t.check(_post(s, STONE, 50, 2) == "", "post 2")
	cit.set_job(aid, DC.Job.BOUNTY, 2)
	t.check(_cmd(s, {"type": "cit_bounty", "op": "cancel", "id": 2}) == "" and int(c.agent(aid).job) == DC.Job.NONE
		and cit.bounty_rows().is_empty(), "cancelled: closed, its taker let go")

func test_bounty_short_food_pays_later(t) -> void:
	var s = _world(SEED + 6)
	var cit = s.colony.cit
	var ids: Array = Array(cit.hh.ids())
	if ids.size() < 2:
		t.check(false, "setup: two families")
		return
	var hid: int = int(ids[0])
	var other: int = int(ids[1])
	t.check(_post(s, STONE, 30, 5) == "", "post 30 stone at 5 per 10")
	for r in Defs.FOOD_EAT_ORDER:
		cit.transfer(0, other, r, cit.held(0, r))
	var hf0 := _food(cit, hid)
	var co: int = -(1 * DC.BOUNTY_CO + hid)
	t.check(_food(cit, 0) == 0, "setup: no public food")
	_deliver(s, co, STONE, 10)
	t.check(_food(cit, hid) == hf0 and int(cit.gov.bounty(1).paid) == 0 and int(cit.gov.bounty(1).done) == 10,
		"no public food: counted, not paid yet")
	_give(s, FOOD, 100)
	_deliver(s, co, STONE, 10)
	t.check(_food(cit, hid) == hf0 + 10 and int(cit.gov.bounty(1).paid) == 10,
		"food back: the arrears are paid with the next load (5 + 5)")
	t.check(cit.check_ledger() == "", "the ledger holds: %s" % cit.check_ledger())

func test_bounty_taken_and_delivered_in_play(t) -> void:
	var s = _world(SEED + 7)
	var cit = s.colony.cit
	_give(s, FOOD, mini(100, maxi(0, s.colony.storage_free() - 60)))   # the pay (20 logs x 50 / 10), room left for the logs
	t.check(_post(s, LOGS, 20, 50) == "", "post 20 logs at 50 meals per 10")
	var took := 0
	var done := 0
	var ticks := 0
	for i in 6000:
		s.step()
		ticks += 1
		took = maxi(took, cit.bounty_takers(1))
		var b: Dictionary = cit.gov.bounty(1)
		if b.is_empty():
			done = 20
			break
		done = int(b.done)
		if done > 0 and took > 0:
			break
	print("CITLAWS bounty in play: most takers %d, done %d after %d ticks (storage free %d)" % [took, done, ticks,
		s.colony.storage_free()])
	t.check(took > 0, "families take a well-paid bounty")
	t.check(done > 0, "and deliver on it (%d after %d ticks)" % [done, ticks])
	t.check(cit.check_ledger() == "", "the ledger holds: %s" % cit.check_ledger())

# --- Hash, lockstep, saves --------------------------------------------------------------------------------------

func test_default_canonical_has_no_new_block(t) -> void:
	var s = _world(SEED + 8)
	var cit = s.colony.cit
	t.check(not _has_gl(cit.canonical()), "a default game: canonical() as before")
	_law(s, "work_day", "long")
	_law(s, "night_work", "fires")
	t.check(not _has_gl(cit.canonical()), "the two laws alone add no block (the laws were hashed already)")
	_post(s, LOGS, 10, 1)
	t.check(_has_gl(cit.canonical()), "a bounty adds the block")
	_cmd(s, {"type": "cit_bounty", "op": "cancel", "id": 1})
	t.check(_has_gl(cit.canonical()), "and it stays after (the next id moved on)")

func test_laws_lockstep_json(t) -> void:
	var a = _world(SEED + 9, Defs.Difficulty.HARD)
	var b = _world(SEED + 9, Defs.Difficulty.HARD)
	var ha := _open_petition(a)
	var hb := _open_petition(b)
	var ha2 := _open_petition(a, [ha])
	var hb2 := _open_petition(b, [hb])
	t.check(ha == hb and ha2 == hb2 and ha > 0 and ha2 > 0 and a.state_hash() == b.state_hash(),
		"the pair set up alike (%d %d / %d %d)" % [ha, hb, ha2, hb2])
	if ha == 0 or ha2 == 0:
		return
	var cmds: Array = [
		{"type": "cit_law", "tick": a.tick, "name": "work_day", "value": "long"},
		{"type": "cit_law", "tick": a.tick, "name": "night_work", "value": "fires"},
		{"type": "cit_bounty", "tick": a.tick, "op": "post", "res": LOGS, "units": 100, "reward": 5},
		{"type": "cit_bounty", "tick": a.tick, "op": "post", "res": STONE, "units": 50, "reward": 2},
		{"type": "cit_petition", "tick": a.tick, "hid": ha, "answer": "grant"},
		{"type": "cit_petition", "tick": a.tick, "hid": ha2, "answer": "decline"},
		{"type": "cit_bounty", "tick": a.tick + 300, "op": "cancel", "id": 2},
	]
	for cmd in cmds:
		a.enqueue(cmd.duplicate())
		b.enqueue(JSON.parse_string(JSON.stringify(cmd)))     # numbers back as floats, as off the wire
	a.step()
	b.step()
	var ga = a.colony.cit.gov
	var gb = b.colony.cit.gov
	var hha = a.colony.cit.hh
	t.check(int(ga.wpct) == 115 and bool(ga.fires) and int(gb.wpct) == 115 and bool(gb.fires), "both: the laws took")
	t.check(ga.bounties.size() == 2 and gb.bounties.size() == 2, "both: two bounties")
	t.check(int(hha.pet_granted[ha]) > 0 and int(hha.pet_quiet[ha2]) > 0
		and int(b.colony.cit.hh.pet_granted[ha]) > 0 and int(b.colony.cit.hh.pet_quiet[ha2]) > 0,
		"both: one granted, one declined")
	var ok: bool = a.state_hash() == b.state_hash()
	var saves: Array = []
	for i in 900:
		a.step()
		b.step()
		if i % 150 == 0:
			if i > 300:
				saves.append(SaveSystem.to_json(a, 1))
			if a.state_hash() != b.state_hash():
				ok = false
				t.check(false, "state_hash differs at tick %d" % a.tick)
				break
	t.check(ok and a.state_hash() == b.state_hash(), "lockstep pair: same state (JSON copies on one)")
	t.check(ga.bounty(2).is_empty() and int(ga.bounty_next_id) == 3, "the late cancel ran on both")
	var bad := 0
	for j in saves:
		var c = Sim.new()
		_keep.append(c)
		SaveSystem.from_json(j, c)
		while c.tick < a.tick:
			c.step()
		if c.state_hash() != a.state_hash():
			bad += 1
	t.check(bad == 0, "%d of %d saves taken with the laws on play on differently" % [bad, saves.size()])

func test_laws_save_load_same_canonical(t) -> void:
	var s = _world(SEED + 10, Defs.Difficulty.HARD)
	var h := _open_petition(s)
	var h2 := _open_petition(s, [h])
	t.check(h > 0 and h2 > 0, "setup: two petitions")
	_law(s, "work_day", "long")
	_law(s, "night_work", "fires")
	t.check(_post(s, LOGS, 50, 4) == "", "a bounty")
	if h > 0:
		_answer(s, h, "grant")
	if h2 > 0:
		_answer(s, h2, "decline")
	for i in 30:
		s.step()
	var j := SaveSystem.to_json(s, 1)
	var b = Sim.new()
	_keep.append(b)
	var err := SaveSystem.from_json(j, b)
	t.check(int(b.colony.cit_wpct) == 115 and bool(b.colony.cit_fires), "load: the colony's copies of the laws come back (long, fires)")
	var cs := JSON.stringify(s.colony.cit.canonical())
	var cb := JSON.stringify(b.colony.cit.canonical())
	t.check(err == "" and cb == cs and _has_gl(b.colony.cit.canonical()) and b.state_hash() == s.state_hash(),
		"save / load: the same canonical() and hash (err '%s')" % err)
	var gb = b.colony.cit.gov
	t.check(int(gb.wpct) == 115 and bool(gb.fires) and gb.bounties.size() == 1, "the laws and the bounty come back")
	for i in 300:
		s.step()
		b.step()
	t.check(b.state_hash() == s.state_hash(), "the loaded game plays on the same 300 ticks")

func test_old_save_loads_with_defaults(t) -> void:
	var s = _world(SEED + 11)
	var j := SaveSystem.to_json(s, 1)
	var none := true
	for k in NEW_KEYS:
		if j.contains("\"%s\"" % k):
			none = false
	t.check(none, "a default game's save has none of the new keys (saves unchanged)")
	var o = Sim.new()
	_keep.append(o)
	var err := SaveSystem.from_json(j, o)
	t.check(err == "" and o.state_hash() == s.state_hash() and not _has_gl(o.colony.cit.canonical()),
		"it loads with the same hash (err '%s')" % err)
	# a laws game saved, then its new keys taken out (a save from before this lane)
	var w = _world(SEED + 12, Defs.Difficulty.HARD)
	var h := _open_petition(w)
	_law(w, "work_day", "long")
	_law(w, "night_work", "fires")
	_post(w, LOGS, 20, 2)
	if h > 0:
		_answer(w, h, "decline")
	var d = JSON.parse_string(SaveSystem.to_json(w, 1))
	_strip(d, NEW_KEYS)
	var o2 = Sim.new()
	_keep.append(o2)
	var err2 := SaveSystem.from_json(JSON.stringify(d), o2)
	var g2 = o2.colony.cit.gov if o2.colony.cit != null else null
	t.check(err2 == "" and g2 != null and g2.bounties.is_empty() and int(g2.bounty_next_id) == 1
		and not o2.colony.cit.hh.pet_answered() and not _has_gl(o2.colony.cit.canonical()),
		"a save without the new keys loads with no bounties and no answers (err '%s')" % err2)
	t.check(g2 != null and int(g2.wpct) == 115 and bool(g2.fires), "the laws it had still act after loading")

# --- The host stub ----------------------------------------------------------------------------------------------

func test_host_stub_takes_the_new_commands(t) -> void:
	var host = HostStub.new(1, 1, {})
	var cit = Citizens.new()
	cit.setup(host, 1, 1)
	host.attach(cit)
	cit.form_landing(host.landing_groups())
	for tk in 60:
		host.step(tk)
		cit.step(tk)
	var h: int = int(cit.hh.ids()[0])
	cit.hh.petition[h] = Gov.PET_CAMPFIRE
	var got: Array = []
	for cmd in [
		{"type": "cit_law", "name": "work_day", "value": "short"},
		{"type": "cit_law", "name": "night_work", "value": "fires"},
		{"type": "cit_bounty", "op": "post", "res": LOGS, "units": 30, "reward": 4},
		{"type": "cit_petition", "hid": h, "answer": "grant"},
		{"type": "cit_petition", "hid": h, "answer": "decline"},
		{"type": "cit_bounty", "op": "post", "res": STONE, "units": 10, "reward": 1},
		{"type": "cit_bounty", "op": "cancel", "id": 2},
	]:
		cmd["tick"] = 60
		got.append(String(cit.apply_command(cmd)))
	print("CITLAWS stub answers: ", got)
	t.check(got[0] == "" and got[1] == "" and got[2] == "" and got[5] == "" and got[6] == "",
		"the stub takes the laws and bounties: %s" % [got])
	var aid := 0
	for id in host.cit_agent_ids():
		var a: Dictionary = host.cit_agent(id)
		if int(a.get("ls", 0)) == Families.ADULT:
			aid = int(id)
			break
	if aid > 0:
		cit.set_job(aid, DC.Job.BOUNTY, 1)
	var err := ""
	for tk in range(60, 1260):
		host.step(tk)
		cit.step(tk)
		if tk % 60 == 0 and err == "":
			err = cit.check_ledger()
	t.check(err == "", "the stub runs on with a bounty open, ledger whole ('%s')" % err)
