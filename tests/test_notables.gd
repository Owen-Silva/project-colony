extends RefCounted
## Notable people (sim/econ/notables.gd): each way in, no way in for a small company, ties, falls, death, the caps,
## save and load, two machines, and that a news line and a story say what the sim did.
## The rules run against a small made-up town (FakeCit) so every number is set by hand; the last tests use a real
## citizens town.

const Econ = preload("res://sim/econ/econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const N = preload("res://sim/econ/notables.gd")
const Names = preload("res://sim/names.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const News = preload("res://ui/econ/page_news.gd")
const Town = preload("res://tests/test_citizens_charter.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")

# --- A made-up town --------------------------------------------------------------------------------------------------

class FakeHH extends RefCounted:
	var cap := 0
	var members: Array = [PackedInt32Array()]
	var crest := PackedInt32Array([0])
	func ids() -> PackedInt32Array:
		var out := PackedInt32Array()
		for h in range(1, cap + 1):
			if not members[h].is_empty():
				out.append(h)
		return out
	func is_alive(h: int) -> bool:
		return h > 0 and h <= cap and not members[h].is_empty()

class FakeSk extends RefCounted:
	var lv := {}                       # [aid, skill] -> level
	func level(aid: int, s: int) -> int:
		return int(lv.get([aid, s], 0))
	func days(_aid: int, _s: int) -> int:
		return 0

class FakeCit extends RefCounted:
	var host = null
	var hh := FakeHH.new()
	var jobs_on := true
	var sk := FakeSk.new()
	var hh_of := {}
	func household_of(aid: int) -> int:
		return int(hh_of.get(aid, 0))
	func owned(hid: int) -> PackedInt32Array:
		return host.owned_by(hid)

class FakeColony extends Host.StubColony:
	var cit = null
	var agents := {}
	var blds: Array = []               # building id n is blds[n - 1]
	var _own := {}                     # family -> ids, rebuilt by _day and when a building is added
	var _own_n := -1
	func owned_by(hid: int) -> PackedInt32Array:
		if _own_n != blds.size():
			_own_n = blds.size()
			var by := {}
			for b in blds:
				if not by.has(int(b.own)):
					by[int(b.own)] = []
				by[int(b.own)].append(int(b.id))
			_own = by
		return PackedInt32Array(_own.get(hid, []))
	func cit_agent(aid: int) -> Dictionary:
		return agents.get(aid, {})
	func cit_building(bid: int) -> Dictionary:
		return blds[bid - 1] if bid > 0 and bid <= blds.size() else {}
	func cit_building_pos(bid: int) -> Dictionary:
		return cit_building(bid)

class FakeSim extends RefCounted:
	var colony = null
	var tick := 0

## fams families of three (adult 3h-2, adult 3h-1, child 3h); family h has h houses, so the last is the richest.
static func _made(fams: int) -> Dictionary:
	var h0 = Host.new(7, 2000)
	var e = Econ.new()
	e.charter(h0.colony.econ_charter_input(), 0)
	for fid in int(e.firms.n):
		e.firms.gov_bp[fid] = DE.BP                   # what the charter made is the state's: only ours count
	var c := FakeColony.new()
	c.cit = FakeCit.new()
	c.cit.host = c
	var bid := 0
	for h in range(1, fams + 1):
		var m := PackedInt32Array()
		for k in 3:
			var aid := 3 * h - 2 + k
			m.append(aid)
			c.agents[aid] = {"id": aid, "hh": h, "ls": 1 if k == 2 else 0, "born": -1000 * (3 - k)}
			c.cit.hh_of[aid] = h
		c.cit.hh.members.append(m)
		c.cit.hh.crest.append(100 + h)
		for i in h:
			bid += 1
			c.blds.append({"id": bid, "kind": "house", "own": h, "done": true})
	c.cit.hh.cap = fams
	var s := FakeSim.new()
	s.colony = c
	e.sim = s
	e.notables.hold = 0                               # the wait has its own test
	return {"e": e, "c": c, "s": s, "d": 1, "bid": bid}

static func _firm(w: Dictionary, kind: String, value: int, workers: int = 20) -> int:
	var fm = w.e.firms
	var fid: int = fm.create(kind, -1, DE.ACC_HH + DE.Cls.OWN)
	fm.status[fid] = DE.FS_ACTIVE
	fm.cap_book[fid] = value
	fm.workers_c[fid * DE.CLS_COUNT] = workers
	return fid

## n companies, each worth more than the one before.
static func _firms(w: Dictionary, n: int, workers: int = 20) -> Array:
	var out: Array = []
	for i in n:
		out.append(_firm(w, "farm", 100000000 + i * 1000000, workers))
	return out

## Family hid's workplace that became company fid at the charter.
static func _handover(w: Dictionary, fid: int, hid: int) -> int:
	w.bid += 1
	w.c.blds.append({"id": w.bid, "kind": "farm", "own": hid, "done": true})
	var rows: Array = w.e.cit_hand.get("rows", [])
	rows.append([w.bid, fid, hid, int(w.e.firms.serial[fid])])
	w.e.cit_hand["rows"] = rows
	return int(w.bid)

static func _day(w: Dictionary, n: int = 1) -> void:
	w.c._own_n = -1                    # a test may have changed an owner
	for _i in n:
		w.e.h = int(w.d) * DE.HOURS_PER_DAY
		w.e.notables.day(int(w.d))
		w.d += 1

static func _list(w: Dictionary, fid: int, on: bool = true) -> void:
	var x = w.e.exchange
	while x.lst.size() <= fid:
		x.lst.append(0)
	x.nn = maxi(int(x.nn), x.lst.size())
	x.lst[fid] = 1 if on else 0
	x._ids = PackedInt32Array([fid]) if on else PackedInt32Array()

static func _die(w: Dictionary, aid: int) -> void:
	var h: int = w.c.cit.hh_of[aid]
	w.c.cit.hh_of[aid] = 0
	w.c.agents.erase(aid)
	var m: PackedInt32Array = w.c.cit.hh.members[h]
	m.remove_at(m.find(aid))
	w.c.cit.hh.members[h] = m

static func _runner(w: Dictionary, fid: int) -> Dictionary:
	for r in w.e.notables.recs:
		if int(r.run) == 1 and int(r.fid) == fid:
			return r
	return {}

static func _last_news(e) -> String:
	for i in e.news.count:
		var j: int = (int(e.news.head) - 1 - i + DE.NEWS_RING) % DE.NEWS_RING * DE.NEWS_FIELDS
		if int(e.news.ring[j + 2]) == DE.NewsKind.NOTABLE:
			return e.news.text_of({"kind": DE.NewsKind.NOTABLE, "subject": e.news.ring[j + 3], "cause": e.news.ring[j + 4],
				"mag_bp": e.news.ring[j + 5], "a": e.news.ring[j + 6], "b": e.news.ring[j + 7]})
	return ""

# --- Companies -------------------------------------------------------------------------------------------------------

func test_notables_top_five(t) -> void:
	var w := _made(20)
	var f := _firms(w, 12)
	_day(w)
	var nt = w.e.notables
	t.check(nt.recs.size() == 5, "five biggest companies, five people (%d)" % nt.recs.size())
	for i in 12:
		t.check(_runner(w, f[i]).is_empty() == (i < 7), "company %d of 12 by value: %s" % [i, "no" if i < 7 else "a person"])
	var top := _runner(w, f[11])
	t.check(int(top.hid) == 20, "the biggest goes to the wealthiest family (%d)" % int(top.hid))
	t.check(int(top.id) == 58, "of two equal adults, the lowest id (%d)" % int(top.id))
	t.check(int(top.own) == 0 and String(nt.title_of(top)) == "Runs %s" % w.e.firms.name_of(f[11]), "asked to run it, never called its owner: %s" % nt.title_of(top))
	var hids := {}
	var names := {}
	for r in nt.recs:
		hids[int(r.hid)] = true
		names[nt.name_of(r)] = true
		t.check(Names.is_clean(nt.name_of(r)), "clean name " + nt.name_of(r))
	t.check(hids.size() == 5 and names.size() == 5, "five families, five names")
	t.check(_last_news(w.e).contains("biggest companies"), "news: " + _last_news(w.e))
	var before: Array = nt.recs.duplicate(true)
	_day(w)
	t.check(nt.recs.size() == 5 and nt.recs[0].ev.size() == 1 and int(nt.recs[0].id) == int(before[0].id), "nothing is chosen again the next day")

func test_notables_needs_big(t) -> void:
	var w := _made(20)
	_firms(w, 9)
	_day(w)
	t.check(w.e.notables.recs.is_empty(), "nine companies: no five biggest yet")
	t.check(w.e.notables.to_dict().is_empty() and not w.e.to_dict().has("notables"), "nobody notable: nothing in the save")
	var w2 := _made(20)
	_firms(w2, 12, 9)
	_day(w2)
	t.check(w2.e.notables.recs.is_empty(), "nine workers: not a big company")
	var w3 := _made(20)
	var f := _firms(w3, 12)
	w3.e.firms.gov_bp[f[11]] = DE.BP
	_day(w3)
	t.check(_runner(w3, f[11]).is_empty() and not _runner(w3, f[6]).is_empty(), "a state company has no private head")

func test_notables_ties(t) -> void:
	var w := _made(20)
	for h in range(1, 20):                          # everybody level with family 20
		for i in 20 - h:
			w.bid += 1
			w.c.blds.append({"id": w.bid, "kind": "house", "own": h, "done": true})
	var f: Array = []
	for i in 12:
		f.append(_firm(w, "farm", 100000000))
	_day(w)
	for i in 12:
		t.check(_runner(w, f[i]).is_empty() == (i >= 5), "level companies: the lowest ids (%d)" % i)
	t.check(int(_runner(w, f[0]).hid) == 1 and int(_runner(w, f[4]).hid) == 5, "level families: the lowest ids")
	t.check(_day_rich(w) == 0, "level with everybody is not rich")

static func _day_rich(w: Dictionary) -> int:
	var n := 0
	for r in w.e.notables.recs:
		n += int(r.rich)
	return n

func test_notables_skill_fits(t) -> void:
	var w := _made(20)
	var f := _firms(w, 12)
	var sk: int = N.DC.skill_of_kind("farm")
	w.c.cit.sk.lv[[59, sk]] = 40                    # the second adult of the richest family farms well
	w.c.cit.sk.lv[[60, sk]] = 90                    # a child never
	_day(w)
	t.check(int(_runner(w, f[11]).id) == 59, "the adult whose skill fits (%s)" % str(_runner(w, f[11]).get("id")))

func test_notables_real_owner(t) -> void:
	var w := _made(20)
	var f := _firms(w, 12)
	var b := _handover(w, f[11], 3)
	_day(w)
	var r := _runner(w, f[11])
	var nt = w.e.notables
	t.check(int(r.hid) == 3 and int(r.own) == 1, "the family that owns the workplace is its owner")
	t.check(String(nt.title_of(r)) == "Owner of " + w.e.firms.name_of(f[11]), nt.title_of(r))
	t.check(int(r.w) >= 100000000, "an owner's worth counts the company (%d)" % int(r.w))
	t.check(int(_runner(w, f[10]).w) < 100000000, "someone only running a company is not worth the company")
	w.c.cit_building(b).own = 4
	_day(w)
	t.check(int(nt.of(int(r.id)).st) == N.St.FORMER, "the workplace passed on: former owner")
	t.check(String(nt.title_of(nt.of(int(r.id)))).begins_with("Former owner of "), nt.title_of(nt.of(int(r.id))))
	t.check(int(_runner(w, f[11]).hid) == 4, "the new owning family is recognised")

func test_notables_listed(t) -> void:
	var w := _made(20)
	var f := _firms(w, 3)
	_list(w, f[1])
	_day(w)
	var nt = w.e.notables
	t.check(nt.recs.size() == 1 and not _runner(w, f[1]).is_empty(), "a listed company is enough by itself")
	t.check(_last_news(w.e).ends_with("now runs a company listed on the exchange."), _last_news(w.e))

# --- Falls -----------------------------------------------------------------------------------------------------------

func test_notables_bankrupt(t) -> void:
	var w := _made(20)
	var f := _firms(w, 12)
	_handover(w, f[11], 3)                          # an owner: the company was nearly everything they had
	_day(w)
	var owner := int(_runner(w, f[11]).id)
	var boss := int(_runner(w, f[10]).id)
	var nt = w.e.notables
	w.e.firms.status[f[11]] = DE.FS_LIQUIDATING
	w.e.firms.status[f[10]] = DE.FS_FREE
	_day(w)
	t.check(int(nt.of(owner).st) == N.St.RUINED, "the owner is ruined (%d)" % int(nt.of(owner).st))
	t.check(String(nt.title_of(nt.of(owner))).begins_with("Ruined. Former owner of "), nt.title_of(nt.of(owner)))
	t.check(int(nt.of(boss).st) == N.St.FORMER, "who only ran one is a former head")
	t.check(String(nt.story(nt.of(owner))[1][1]).contains("bankrupt"), str(nt.story(nt.of(owner))))
	var on := false
	for r in nt.live():
		on = on or int(r.id) == owner
	t.check(not on and nt.past().size() == 2, "off the live list, still in the history")

func test_notables_state_takeover(t) -> void:
	var w := _made(20)
	var f := _firms(w, 12)
	_day(w)
	var a := int(_runner(w, f[11]).id)
	w.e.firms.gov_bp[f[11]] = DE.BP
	_day(w)
	t.check(int(w.e.notables.of(a).st) == N.St.FORMER and _last_news(w.e) != "", "taken over by the state")

func test_notables_death_and_heir(t) -> void:
	var w := _made(20)
	var f := _firms(w, 12)
	_day(w)
	var r := _runner(w, f[11])
	var a := int(r.id)
	var nt = w.e.notables
	w.c.cit.hh_of[a] = 0                            # a soldier: off the household rolls but alive
	_day(w)
	t.check(int(nt.of(a).st) == N.St.NOW, "away is not dead")
	w.c.cit.hh_of[a] = 20
	_die(w, a)
	_day(w)
	var h := _runner(w, f[11])
	t.check(int(nt.of(a).st) == N.St.DEAD and int(nt.of(a).run) == 0, "dead, and kept")
	t.check(int(h.hid) == 20 and int(h.id) == 59, "the same family carries on (%s)" % str(h.get("id")))
	t.check(int(h.ln) == int(r.ln), "one family, one surname")
	t.check(_last_news(w.e).contains("took over") and _last_news(w.e).contains(nt.name_of(nt.of(a))), _last_news(w.e))
	_day(w, 3)
	t.check(nt.of(a).ev.size() == 2, "a death is told once")

func test_notables_top_ends(t) -> void:
	var w := _made(20)
	var f := _firms(w, 12)
	_day(w)
	var a := int(_runner(w, f[7]).id)
	_firm(w, "farm", 900000000)
	_day(w)
	var r: Dictionary = w.e.notables.of(a)
	t.check(int(r.st) == N.St.NOW and int(r.run) == 1 and int(r.top) == 0, "passed by a bigger one: still running it, not in the five")

# --- Wealth ----------------------------------------------------------------------------------------------------------

func test_notables_rich(t) -> void:
	var w := _made(66)                              # 66 x 3 x 5 = 990 citizens: 1 % = 9
	_day(w)
	t.check(w.e.notables.recs.is_empty(), "under 10 people in the top 1 %: nobody is rich")
	w = _made(200)                                  # 3,000 citizens: 1 % = 30 = two families
	_day(w)
	var nt = w.e.notables
	t.check(nt.recs.size() == 2 and _day_rich(w) == 2, "two families fill the 1 %% (%d)" % nt.recs.size())
	t.check(int(nt.recs[0].hid) == 200 and int(nt.recs[0].id) == 598, "the oldest grown-up of the richest family")
	t.check(String(nt.title_of(nt.recs[0])) == "Among the richest 1%", nt.title_of(nt.recs[0]))
	for i in 3:                                     # third place overtakes: 199 stays while inside the top 2 %
		w.bid += 1
		w.c.blds.append({"id": w.bid, "kind": "house", "own": 198, "done": true})
	_day(w)
	t.check(nt.recs.size() == 3 and _day_rich(w) == 3, "one more, nobody out (%d)" % _day_rich(w))
	for b in w.c.blds:
		if int(b.own) == 200:
			b.own = 1
	_day(w)
	t.check(int(nt.recs[0].st) == N.St.FORMER and int(nt.recs[0].rich) == 0, "lost it all: former")
	t.check(nt.recs[0].pk > nt.recs[0].w, "the peak is remembered")

func test_notables_worth_line(t) -> void:
	var w := _made(20)
	_firms(w, 12)
	_day(w, DE.QUARTER_DAYS * 20)
	var r: Dictionary = w.e.notables.recs[0]
	t.check(r.ws.size() == N.WORTH_N, "one sample a quarter, %d kept (%d)" % [N.WORTH_N, r.ws.size()])

# --- Caps, hooks -----------------------------------------------------------------------------------------------------

func test_notables_caps(t) -> void:
	var w := _made(100)
	var nt = w.e.notables
	for h in range(1, 101):
		w.e.h = h
		nt.recognise(3 * h - 2, N.Ev.HERO)
	t.check(nt.live().size() == N.LIVE_CAP, "live list capped (%d)" % nt.live().size())
	t.check(nt.recs.size() == N.KEEP_CAP, "records capped (%d)" % nt.recs.size())
	t.check(int(nt.live()[0].hid) == 100, "the wealthiest first")
	var names := {}
	for r in nt.recs:
		names[nt.name_of(r)] = true
	t.check(names.size() == N.KEEP_CAP, "no two bear one name (%d)" % names.size())
	var a := int(nt.live()[0].id)
	nt.release(a)
	t.check(int(nt.of(a).st) == N.St.FORMER and int(nt.of(a).tag) == 0, "stood down: former")
	t.check(nt.recognise(999999, N.Ev.HERO).is_empty() and nt.recognise(1, N.Ev.TOP).is_empty(), "hooks refuse strangers and other reasons")

func test_notables_full_list_takes_only_richer(t) -> void:
	var w := _made(200)
	var nt = w.e.notables
	for h in range(150, 162):
		nt.recognise(3 * h - 2, N.Ev.HERO)
	var f := _firms(w, 3)
	_list(w, f[1])
	_day(w)
	t.check(not _runner(w, f[1]).is_empty(), "a full list still takes someone richer than its poorest")

# --- Words -----------------------------------------------------------------------------------------------------------

func test_notables_words(t) -> void:
	var w := _made(20)
	var nt = w.e.notables
	for kind in ["farm", "quarry", "sawmill", "bakery"]:
		var fid := _firm(w, kind, 1000)
		t.check(nt.firm_name(int(w.e.firms.serial[fid]), int(w.e.firms.kind[fid])) == w.e.firms.name_of(fid), "company name " + kind)
	for ev in N.Ev.values():
		for own in 2:
			var a: int = 7 + 100 * 9 + 10000 * int(ev) + 1000000 * 3 + 100000000 * own
			var s: String = nt.news_text(a, 6 * 10000 + 1208)
			t.check(s.begins_with(N.full_name(7, 9)) and s.ends_with(".") and not s.contains("%"[0] + "s"), s)
	var dots := 0
	for sr in 60:                      # "... for running Dale Builders Co." ends with one full stop, not two
		var s: String = nt.news_text(7 + 100 * 9 + 10000 * int(N.Ev.DIED) + 1000000 * 3, (sr + 1) * 10000)
		dots += int(s.ends_with("Co.") or s.ends_with("Ltd."))
		t.check(s.ends_with(".") and not s.ends_with(".."), s)
	t.check(dots > 0, "some of them end in Co. or Ltd.")
	t.check(EUI.NEWS_TEXT.size() == DE.NewsKind.size() and DE.NEWS_IDS.size() == DE.NewsKind.size(), "one heading per kind of news")
	t.check(News.GROUP_OF.has(DE.NewsKind.NOTABLE), "News page group")
	t.check(DE.NEWS_IDS[DE.NewsKind.NOTABLE] == "notable", "id")

# --- Save, load, two machines ----------------------------------------------------------------------------------------

func test_notables_save_load(t) -> void:
	var w := _made(20)
	var f := _firms(w, 12)
	_day(w, 4)
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(w.e.to_dict())))
	t.check(e2.state_hash() == w.e.state_hash(), "hash after load")
	t.check(e2.notables.recs == w.e.notables.recs, "same people")
	e2.sim = w.s
	e2.notables.hold = 0
	w.e.firms.status[f[11]] = DE.FS_LIQUIDATING
	e2.firms.status[f[11]] = DE.FS_LIQUIDATING
	var w2 := w.duplicate()
	w2.e = e2
	_day(w)
	_day(w2)
	t.check(e2.state_hash() == w.e.state_hash(), "and after the next day")
	var old: Dictionary = w.e.to_dict()
	old.erase("notables")
	var e3 = Econ.new()
	e3.from_dict(JSON.parse_string(JSON.stringify(old)))
	t.check(e3.notables.recs.is_empty(), "an old save has nobody")
	e3.sim = w.s
	e3.notables.hold = 0
	var w3 := w.duplicate()
	w3.e = e3
	_day(w3)
	t.check(e3.notables.recs.size() == 5, "then they appear by the rules (%d)" % e3.notables.recs.size())

func test_notables_two_machines(t) -> void:
	var h: Array = []
	for _k in 2:
		var w := _made(200)
		_firms(w, 12)
		_day(w, 2)
		_die(w, int(w.e.notables.recs[0].id))
		_day(w, 5)
		h.append(w.e.state_hash())
	t.check(h[0] == h[1], "same town, same people (%d vs %d)" % [h[0], h[1]])

## A name takes HOLD_DAYS in a row among the biggest; a day out starts the wait again, a save and load does not.
func test_notables_hold(t) -> void:
	var w := _made(20)
	w.e.notables.hold = N.HOLD_DAYS
	var f := _firms(w, 12)
	_day(w, N.HOLD_DAYS)
	t.check(w.e.notables.recs.is_empty() and w.e.notables.big.size() == 5, "nobody yet, five companies waiting")
	w.e.firms.cap_book[f[11]] = 1000000                      # the biggest has a bad day
	var sim_: Object = w.e.sim
	var col = w.e._col
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(w.e.to_dict())))
	t.check(e2.notables.big == w.e.notables.big, "the wait is saved")
	e2.sim = sim_
	e2._col = col
	_day(w)
	e2.h = w.e.h
	e2.notables.day(int(w.d) - 1)
	t.check(w.e.notables.recs.size() == 4, "the four that stayed (%d)" % w.e.notables.recs.size())
	t.check(e2.notables.to_dict() == w.e.notables.to_dict(), "the loaded machine names the same people")
	w.e.firms.cap_book[f[11]] = 400000000
	_day(w, N.HOLD_DAYS)
	t.check(w.e.notables.recs.size() == 4, "back on top, waiting again")
	_day(w)
	t.check(w.e.notables.recs.size() == 5, "and named after the full wait (%d)" % w.e.notables.recs.size())
	var w2 := _made(20)
	w2.e.notables.hold = N.HOLD_DAYS
	var g := _firms(w2, 12)
	_list(w2, g[11])
	_day(w2)
	t.check(w2.e.notables.recs.size() == 1, "a listed company does not wait (%d)" % w2.e.notables.recs.size())

## A company that counted yesterday is only passed by one more than 10 % bigger.
func test_notables_no_daily_swaps(t) -> void:
	var w := _made(20)
	var f := _firms(w, 12)
	_day(w)
	var n0: int = w.e.notables.recs.size()
	w.e.firms.cap_book[f[6]] = int(w.e.firms.cap_book[f[7]]) + 1000000
	_day(w)
	t.check(w.e.notables.recs.size() == n0, "a hair bigger changes nothing (%d, %d)" % [n0, w.e.notables.recs.size()])
	w.e.firms.cap_book[f[6]] = int(w.e.firms.cap_book[f[7]]) * 2
	_day(w)
	t.check(w.e.notables.recs.size() == n0 + 1, "twice as big does (%d)" % w.e.notables.recs.size())

## The Developed city's families own what the map says they own, before any load (a joining player loads the world).
func test_notables_city_index(t) -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(4242)
	Sim.citizens_new_worlds = false
	load("res://sim/dev_city.gd").setup_new(s, 24, false)
	var c = s.colony
	var want := {}
	for b in c.buildings:
		var h := int(b.get("own", 0))
		if h > 0:
			want[h] = want.get(h, []) + [int(b.id)]
	var bad := 0
	for h in c.cit.hh.ids():
		var l: Array = want.get(h, [])
		l.sort()
		bad += 0 if Array(c.cit.owned(h)) == l else 1
	t.check(want.size() >= 10 and bad == 0, "%d owning families, %d wrong" % [want.size(), bad])

## A real citizens town under the charter: the module reads the real households, names somebody, and a save taken then
## runs on to the same hash through the next day end.
func test_notables_real_town(t) -> void:
	var s = Town._town(77)
	Sandbox.charter(s)
	var c = s.colony
	var e = c.econ
	t.check(e != null and e.chartered(), "chartered")
	var w := {"e": e}
	var f := _firms(w, 12)
	var hids: PackedInt32Array = c.cit.hh.ids()
	var k := 0
	for b in c.buildings:                           # the town's owning families all have companies: give public buildings to
		if bool(b.done) and int(b.get("own", 0)) == 0 and k < mini(4, hids.size()):     # the newest families, who have none
			c.cit._set_owner(int(b.id), hids[hids.size() - 1 - k])
			k += 1
	e.sim = s
	e.notables.hold = 0
	e.notables.day(int(e.h) / DE.HOURS_PER_DAY)
	e.notables.hold = N.HOLD_DAYS
	e.sim = null
	t.check(e.notables.recs.size() >= 1, "somebody is recognised (%d)" % e.notables.recs.size())
	for r in e.notables.recs:
		var a: Dictionary = c.cit_host.cit_agent(int(r.id))
		t.check(not a.is_empty() and int(a.ls) != 1 and int(a.hh) == int(r.hid), "a grown-up colonist of family %d" % int(r.hid))
	t.check(f.size() == 12, "companies")
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(s2.state_hash() == s.state_hash(), "hash after load")
	var d0: int = int(e.h) / DE.HOURS_PER_DAY
	var n := 0
	while int(e.h) / DE.HOURS_PER_DAY == d0 and n < 20000:
		s.step()
		s2.step()
		n += 1
	for _i in 800:
		s.step()
		s2.step()
	t.check(s2.state_hash() == s.state_hash(), "same through the next day end (%d ticks)" % n)
	t.check(s2.colony.econ.notables.recs == e.notables.recs, "same people")
