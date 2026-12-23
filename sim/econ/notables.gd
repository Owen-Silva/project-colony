extends "res://sim/econ/econ_module.gd"
## Notable people (Owen, 2026-12-06): everyone starts unnamed, and a colonist earns a name only through a real cause in
## the simulation. This module decides who, once per econ day, and remembers their story. ECON_CONTRACT 5.1.
##
## It lives with the economy because every cause it reads today (companies, the exchange, prices) and everything it
## needs (the day schedule, the news, the save and the hash) is here; families are read through the colony host.
## Recognition only: it never moves money, goods, jobs or ownership, and no other module reads it to decide anything.
##
## Causes. FIRM: the person behind a company that has been one of the TOP_FIRMS biggest private ones for HOLD_DAYS (book
## equity, then workers, then the lowest id) or behind one listed on the exchange. RICH: one of the richest 1 % of citizens by family property, only
## while that 1 % is at least RICH_MIN people. HERO and LEADER are hooks: recognise() / release().
##
## Who stands behind a company (the company's money itself belongs to the owners' pool, not to a person):
##   1. A company that began as a family's own workplace (the charter handover rows): the family that owns that
##      building today. They are its "owner".
##   2. Any other company: at the moment it has earned a name for its head, the wealthiest family without a company is asked to
##      run it. They "run it for its owners" and are never called an owner, and it adds nothing to their worth.
##   In the family: the adult (an elder only when there is no adult, never a child) with the highest skill for the
##   company's trade, then the most days at it, then the lowest id. The choice is kept, never made again, until the
##   person dies, the company ends, or (rule 1) the building changes hands. After a death the same family is asked first.
##
## Worlds without citizen households have no real people to name, so nobody is recognised there. Freight companies keep
## their own founding families (freight.gd founder()); those are not colonists and are not listed here.

const Firms = preload("res://sim/econ/firms.gd")
const Officials = preload("res://sim/econ/officials.gd")
const Names = preload("res://sim/names.gd")
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const TOP_FIRMS := 5
const MIN_FIRMS := 10              # "one of the 5 biggest" means nothing in a town with six companies
const TOP_KEEP_PCT := 10           # a company already among them is passed only by one this much bigger (no daily swaps)
const HOLD_DAYS := 6               # days in a row among them before its person earns a name (half a year: one good order is no big figure)
const MIN_WORKERS := 10            # and a two-hand workshop is not a big company
const ECON_SCALE := 5              # = Colony.ECON_SCALE: citizens one colonist stands for
const RICH_MIN := 10               # people the top 1 % must hold before anyone is "rich"
const RICH_STAY := 2               # someone already rich stays so while inside the top 2 % (no daily in and out)
const LIVE_CAP := 12               # people on the live list
const KEEP_CAP := 72               # records kept in all; the oldest of the dead and fallen go first
const EVENTS_CAP := 12             # story lines per person (the first is always kept)
const WORTH_N := 16                # worth samples, one per quarter
const RUIN_BP := 2500              # after a bankruptcy: less than this share of the peak worth left = ruined

enum St { NOW, FORMER, RUINED, DEAD }
enum Ev { TOP, LISTED, HEIR, RICH, BANKRUPT, STATE, PASSED, RICH_OUT, DIED, HERO, LEADER, STOOD_DOWN }
const NO_NAME := 9999

var recs: Array = []               # one Dictionary per person, in the order they were first recognised
var big: Array = []                # [company serial, first day of its present run among the biggest], biggest first
var hold := HOLD_DAYS              # not saved: only tests of the other rules shorten it

# Transient, valid only inside day() / recognise().
var _cit = null
var _val := {}                     # building kind (and a grown one's level) -> mills (lookup only)
var _prop := PackedInt64Array()    # hid -> property, mills
var _bid_firm := {}                # workplace building id -> fid (lookup only)
var _frow := {}                    # fid -> workplace building id (lookup only)

func reset() -> void:
	recs = []
	big = []
	_end()

func _end() -> void:
	_cit = null
	_val = {}
	_prop = PackedInt64Array()
	_bid_firm = {}
	_frow = {}

func to_dict() -> Dictionary:
	var out := {}
	if not recs.is_empty():
		out["recs"] = recs.duplicate(true)
	if not big.is_empty():
		out["big"] = big.duplicate(true)
	return out

func from_dict(d: Dictionary) -> void:
	reset()
	var a = d.get("recs", [])
	if typeof(a) == TYPE_ARRAY:
		recs = a.duplicate(true)
	for row in d.get("big", []):
		big.append([int(row[0]), int(row[1])])

# --- The day --------------------------------------------------------------------------------------------------------

func _begin() -> bool:
	var ho = econ().host()
	if ho == null or not ("cit" in ho) or ho.cit == null:
		return false
	_cit = ho.cit
	for row in econ().handover_firms():
		_bid_firm[int(row[0])] = int(row[1])
		_frow[int(row[1])] = int(row[0])
	return true

## Slot 12 at day end, after the exchange closed and the news scan ran.
func day(d: int) -> void:
	if not _begin():
		return
	var heirs := {}                # firm serial -> the record of the person who died running it (lookup only)
	for r in recs:
		if int(r.st) != St.DEAD:
			_check(r, d, heirs)
	for row in _big(d):
		_seat(int(row[0]), int(row[1]), d, heirs)
	_rich(d)
	for r in recs:
		if int(r.st) != St.DEAD:
			_worth(r, d)
	_trim()
	_end()

## Has this person died, or lost the company?
func _check(r: Dictionary, d: int, heirs: Dictionary) -> void:
	var aid := int(r.id)
	var hid: int = _cit.household_of(aid)
	if hid <= 0:
		# A soldier or a courier leaves the colony's agent list but stays in the household; only a death ends both.
		if not _cit.host.cit_agent(aid).is_empty():
			return
		if int(r.run) == 1:
			heirs[int(r.sr)] = r
		_event(r, d, Ev.DIED, int(r.sr), int(r.sk), NO_NAME, DE.Cause.POP_DECLINE)
		r.run = 0
		r.rich = 0
		r.tag = 0
		_state(r, St.DEAD, d)
		return
	r.hid = hid
	r.cr = int(_cit.hh.crest[hid])
	if int(r.run) == 0:
		return
	var fm = econ().firms
	var fid := int(r.fid)
	if int(fm.serial_of(fid)) != int(r.sr) or int(fm.status_of(fid)) == DE.FS_LIQUIDATING:
		r.run = 0
		_event(r, d, Ev.BANKRUPT, int(r.sr), int(r.sk), NO_NAME, DE.Cause.BANKRUPTCY)
		if int(r.rich) == 0 and int(r.tag) == 0:
			_state(r, St.RUINED if _worth_of(r) * DE.BP < int(r.pk) * RUIN_BP else St.FORMER, d)
	elif int(fm.gov_stake(fid)) >= DE.BP:
		_lose(r, d, Ev.STATE, DE.Cause.CONTROL)
	elif int(r.own) == 1 and _frow.has(fid) and _owner(fid) != hid and not _cit.host.cit_building_pos(int(_frow[fid])).is_empty():
		_lose(r, d, Ev.PASSED, DE.Cause.CONTROL)

func _lose(r: Dictionary, d: int, ev: int, cause: int) -> void:
	r.run = 0
	_event(r, d, ev, int(r.sr), int(r.sk), NO_NAME, cause)
	_settle(r, d)

## A living person with no reason left is a former notable.
func _settle(r: Dictionary, d: int) -> void:
	if int(r.run) == 0 and int(r.rich) == 0 and int(r.tag) == 0 and int(r.st) == St.NOW:
		_state(r, St.FORMER, d)

func _state(r: Dictionary, st: int, d: int) -> void:
	if int(r.st) != st:
		r.st = st
		r.std = d

# --- Companies ------------------------------------------------------------------------------------------------------

## [[fid, Ev.TOP | Ev.LISTED]]: the biggest private companies first, then the other listed ones by id.
func _big(d: int) -> Array:
	var e = econ()
	var fm = e.firms
	var rows: Array = []
	var firms_n := 0
	var was := {}                  # company serial -> first day of its run among the biggest, yesterday's (lookup only)
	for row in big:
		was[int(row[0])] = int(row[1])
	big = []
	for fid in int(fm.n):
		var st: int = fm.status[fid]
		if (st != DE.FS_ACTIVE and st != DE.FS_DISTRESS) or fm.gov_stake(fid) * 2 >= DE.BP:
			continue
		firms_n += 1
		var w := 0
		for c in DE.CLS_COUNT:
			w += int(fm.workers(fid, c))
		if w < MIN_WORKERS:
			continue
		var q: int = fm.equity(fid)
		if was.has(int(fm.serial_of(fid))):
			q += q / 100 * TOP_KEEP_PCT
		if q > 0:
			rows.append([q, w, fid])
	rows.sort_custom(_bigger)
	var out: Array = []
	var seen := {}                 # among the biggest today
	var got := {}                  # has a place in out
	if firms_n >= MIN_FIRMS:
		for i in mini(TOP_FIRMS, rows.size()):
			var fid := int(rows[i][2])
			var sr := int(fm.serial_of(fid))
			var since := int(was.get(sr, d))
			big.append([sr, since])
			seen[fid] = true
			if d - since >= hold:
				out.append([fid, Ev.TOP])
				got[fid] = true
	for r in recs:
		r.top = 1 if int(r.run) == 1 and seen.has(int(r.fid)) else 0
	var ls: PackedInt32Array = e.exchange.listed_ids()
	ls.sort()
	for fid in ls:
		if not got.has(fid) and fm.gov_stake(fid) * 2 < DE.BP and int(fm.status_of(fid)) != DE.FS_LIQUIDATING:
			out.append([fid, Ev.LISTED])
	return out

static func _bigger(a: Array, b: Array) -> bool:
	if int(a[0]) != int(b[0]):
		return int(a[0]) > int(b[0])
	if int(a[1]) != int(b[1]):
		return int(a[1]) > int(b[1])
	return int(a[2]) < int(b[2])

## The family that owns the workplace this company began as, 0 = none (rule 2 applies).
func _owner(fid: int) -> int:
	if not _frow.has(fid):
		return 0
	var b: Dictionary = _cit.host.cit_building(int(_frow[fid]))
	var own := int(b.get("own", 0))
	return own if own > 0 and _cit.hh.is_alive(own) else 0

## Give a big company its person, unless it has one.
func _seat(fid: int, ev: int, d: int, heirs: Dictionary) -> void:
	var fm = econ().firms
	var sr: int = fm.serial_of(fid)
	for r in recs:
		if int(r.run) == 1 and int(r.sr) == sr:
			return
	var si: int = fm.kind[fid]
	var hid := _owner(fid)
	var own := 1 if hid > 0 else 0
	var dead: Dictionary = heirs.get(sr, {})
	var aid := 0
	if own == 0 and not dead.is_empty() and _cit.hh.is_alive(int(dead.hid)) and int(_cit.hh.crest[int(dead.hid)]) == int(dead.cr):
		hid = int(dead.hid)
		aid = _fit(hid, si)
	if aid == 0:
		if own == 0:
			hid = _wealthiest(si)
		if hid <= 0:
			return
		aid = _fit(hid, si)
	if aid == 0:
		return
	if ev == Ev.LISTED and _find(aid) == null and not _room(_property(hid)):
		return
	var r2: Dictionary = _person(aid, hid, d)
	r2.run = 1
	r2.fid = fid
	r2.sr = sr
	r2.sk = si
	r2.own = own
	r2.top = 1 if ev == Ev.TOP else 0
	_state(r2, St.NOW, d)
	if dead.is_empty():
		_event(r2, d, ev, sr, si, NO_NAME, DE.Cause.EARNINGS if ev == Ev.TOP else DE.Cause.CONTROL)
	else:
		_event(r2, d, Ev.HEIR, sr, si, int(dead.fn) + 100 * int(dead.ln), DE.Cause.POP_DECLINE)

## The adult of the family whose skill fits the trade best and who does not already run a company; 0 = nobody.
func _fit(hid: int, si: int) -> int:
	var s: int = DC.skill_of_kind(String(DE.SECTORS[si].kind))
	var best := 0
	var bk := [-1, -1, -1]
	for aid in _cit.hh.members[hid]:
		var a: Dictionary = _cit.host.cit_agent(aid)
		if a.is_empty() or int(a.ls) == 1:
			continue
		var r = _find(aid)
		if r != null and int(r.run) == 1:
			continue
		var on: bool = _cit.jobs_on and _cit.sk != null
		var k := [1 if int(a.ls) == 0 else 0, _cit.sk.level(aid, s) if on else 0, _cit.sk.days(aid, s) if on else 0]
		if k[0] > bk[0] or (k[0] == bk[0] and (k[1] > bk[1] or (k[1] == bk[1] and k[2] > bk[2]))):
			best = aid
			bk = k
	return best

## The family with the most property that neither owns nor runs a company, has no living member who already lost one
## (nobody is handed the next company the day theirs went bankrupt), and has a grown-up at home to take on trade si
## (ties: the lowest id); 0 = none.
func _wealthiest(si: int) -> int:
	_families()
	var busy := {}
	for r in recs:
		if int(r.run) == 1 or int(r.st) == St.FORMER or int(r.st) == St.RUINED:
			busy[int(r.hid)] = true
	var best := 0
	for hid in _cit.hh.ids():
		if _prop[hid] <= 0 or busy.has(hid) or (best > 0 and _prop[hid] <= _prop[best]):
			continue
		var has := false
		for bid in _cit.owned(hid):
			has = has or _bid_firm.has(bid)
		if not has and _fit(hid, si) > 0:
			best = hid
	return best

# --- Wealth ---------------------------------------------------------------------------------------------------------

## What building b's materials cost at today's prices, mills: at its own level when it has grown.
func _bld_value(b: Dictionary) -> int:
	var kind := String(b.kind)
	var key := "%s:%d" % [kind, int(b.lv)] if b.has("lv") else kind
	if _val.has(key):
		return int(_val[key])
	var v := 0
	var cost: Array = Levels.cost(kind, int(b.lv)) if b.has("lv") else Defs.bdef(kind).cost
	for r in mini(cost.size(), Defs.RES_COUNT):
		var g := DE.good_of_res(r)
		if g >= 0:
			v += int(cost[r]) * int(econ().market.prices[g])
	_val[key] = v
	return v

## The family's finished buildings. A workplace that became a company is left out: it counts through the company.
func _property(hid: int) -> int:
	var v := 0
	for bid in _cit.owned(hid):
		if _bid_firm.has(bid):
			continue
		var b: Dictionary = _cit.host.cit_building_pos(bid)
		if not b.is_empty() and bool(b.done):
			v += _bld_value(b)
	return v

func _families() -> void:
	if _prop.size() > 0:
		return
	_prop = F.zeros(int(_cit.hh.cap) + 1)
	for hid in _cit.hh.ids():
		_prop[hid] = _property(hid)

## Family worth: property, plus the private share of the companies it really owns. At a listing the public buys new
## shares, so an owner's part shrinks to 1 / (1 + IPO_NEW_BP). Money in the owners' pool is never counted.
func _family_worth(hid: int) -> int:
	var e = econ()
	var v := _prop[hid] if hid < _prop.size() else _property(hid)
	for bid in _cit.owned(hid):
		if not _bid_firm.has(bid):
			continue
		var fid := int(_bid_firm[bid])
		if int(e.firms.status_of(fid)) == DE.FS_LIQUIDATING:
			continue
		var q := F.muldiv(maxi(0, e.firms.equity(fid)), DE.BP - int(e.firms.gov_stake(fid)), DE.BP)
		if e.exchange.listed(fid):
			q = F.muldiv(q, DE.BP, DE.BP + int(e.exchange.IPO_NEW_BP))
		v += q
	return v

func _worth_of(r: Dictionary) -> int:
	return _family_worth(int(r.hid))

func _worth(r: Dictionary, d: int) -> void:
	r.w = _worth_of(r)
	r.pk = maxi(int(r.pk), int(r.w))
	if (r.ws as Array).is_empty() or d - int(r.wd) >= DE.QUARTER_DAYS:
		r.ws.append(int(r.w))
		r.wd = d
		if r.ws.size() > WORTH_N:
			r.ws.pop_front()

## The richest 1 % of citizens. Families in order of worth fill the 1 %; one that only ties with the first family
## left out does not count (being level with the crowd is not being rich).
func _rich(d: int) -> void:
	var people := 0
	for hid in _cit.hh.ids():
		people += _cit.hh.members[hid].size() * ECON_SCALE
	var cut := people / 100
	var rows: Array = []
	if cut >= RICH_MIN:
		_families()
		for hid in _cit.hh.ids():
			var w := _family_worth(hid)
			if w > 0:
				rows.append([w, 0, hid])
		rows.sort_custom(_bigger)
	var stay := {}
	var got := 0
	for i in rows.size():
		if got >= cut * RICH_STAY:
			break
		stay[int(rows[i][2])] = true
		got += _cit.hh.members[int(rows[i][2])].size() * ECON_SCALE
	for r in recs:
		if int(r.rich) == 1 and not stay.has(int(r.hid)):
			r.rich = 0
			_event(r, d, Ev.RICH_OUT, -1, 0, NO_NAME, DE.Cause.NONE)
			_settle(r, d)
	var top := 0
	got = 0
	while top < rows.size() and got + _cit.hh.members[int(rows[top][2])].size() * ECON_SCALE <= cut:
		got += _cit.hh.members[int(rows[top][2])].size() * ECON_SCALE
		top += 1
	if top >= rows.size():
		return                     # nobody is left out to be richer than
	for i in top:
		if int(rows[i][0]) > int(rows[top][0]):
			_make_rich(int(rows[i][2]), int(rows[i][0]), d)

func _make_rich(hid: int, w: int, d: int) -> void:
	var who = null
	for r in recs:
		if int(r.st) != St.DEAD and int(r.hid) == hid:
			if int(r.rich) == 1:
				return             # one person stands for the family
			if who == null:
				who = r
	if who == null:
		var aid := _head(hid)
		if aid == 0 or not _room(w):
			return
		who = _person(aid, hid, d)
	who.rich = 1
	_state(who, St.NOW, d)
	_event(who, d, Ev.RICH, -1, 0, NO_NAME, DE.Cause.NONE)

## The oldest grown-up of the family (ties: the lowest id); 0 = none at home.
func _head(hid: int) -> int:
	var best := 0
	var born := 0
	for aid in _cit.hh.members[hid]:
		var a: Dictionary = _cit.host.cit_agent(aid)
		if a.is_empty() or int(a.ls) == 1:
			continue
		if best == 0 or int(a.born) < born:
			best = aid
			born = int(a.born)
	return best

# --- People ---------------------------------------------------------------------------------------------------------

func _find(aid: int):
	for r in recs:
		if int(r.id) == aid:
			return r
	return null

## Is there room on the live list for a newcomer of this worth? A full list takes only someone richer than its
## poorest member (the head of a top company, a hero or a leader is always taken: see live()).
func _room(w: int) -> bool:
	var l := live()
	return l.size() < LIVE_CAP or w > int(l[l.size() - 1].w)

func _person(aid: int, hid: int, d: int) -> Dictionary:
	var r = _find(aid)
	if r != null:
		return r
	var nm := _new_name(aid, int(_cit.hh.crest[hid]))
	var n := {"id": aid, "hid": hid, "cr": int(_cit.hh.crest[hid]), "fn": nm[0], "ln": nm[1], "d": d, "st": St.NOW,
		"std": d, "run": 0, "own": 0, "fid": -1, "sr": -1, "sk": 0, "top": 0, "rich": 0, "tag": 0, "w": 0, "pk": 0,
		"ws": [], "wd": d, "ev": []}
	recs.append(n)
	return n

## The family gives the surname, the person the first name. A name somebody here already bears, or one names.gd
## refuses, moves on to the next first name (then the next surname).
func _new_name(aid: int, crest: int) -> Array:
	var seed: int = econ().world_seed
	var nf: int = Officials.FIRST.size()
	var nl: int = Officials.LAST.size()
	var f0 := F.hash3(seed, aid, DE.NS_NOTABLE)
	var l0 := F.hash3(seed, -crest, DE.NS_NOTABLE)
	for i in 2 * nf * nl:          # the first round also skips surnames another family here bears
		var f := (f0 + i) % nf
		var l := (l0 + i / nf) % nl
		var used := false
		for r in recs:
			used = used or (int(r.ln) == l and (int(r.fn) == f or (i < nf * nl and int(r.cr) != crest)))
		if not used and Names.is_clean(Officials.FIRST[f] + " " + Officials.LAST[l]):
			return [f, l]
	return [f0 % nf, l0 % nl]

func _event(r: Dictionary, d: int, ev: int, sr: int, si: int, p: int, cause: int) -> void:
	r.ev.append([d, ev, sr, si, p, int(r.own)])
	if r.ev.size() > EVENTS_CAP:
		r.ev.remove_at(1)
	econ().news.log(DE.NewsKind.NOTABLE, int(r.id), cause, 0,
		int(r.fn) + 100 * int(r.ln) + 10000 * ev + 1000000 * si + 100000000 * int(r.own), (sr + 1) * 10000 + p)

## Over KEEP_CAP: the longest dead go first, then the longest fallen, then the last of the current ones.
func _trim() -> void:
	while recs.size() > KEEP_CAP:
		var j := -1
		for i in recs.size():
			if j < 0 or _less_kept(recs[i], recs[j]):
				j = i
		recs.remove_at(j)

static func _less_kept(a: Dictionary, b: Dictionary) -> bool:
	var ka := 0 if int(a.st) == St.DEAD else (1 if int(a.st) != St.NOW else 2)
	var kb := 0 if int(b.st) == St.DEAD else (1 if int(b.st) != St.NOW else 2)
	if ka != kb:
		return ka < kb
	if ka < 2:
		return int(a.std) < int(b.std) or (int(a.std) == int(b.std) and int(a.id) < int(b.id))
	return _before(b, a)

# --- Hooks for the next steps (not used yet) ------------------------------------------------------------------------

## An army hero (ev = Ev.HERO) or a civilisation leader (Ev.LEADER) earns a name the same way: call it from the sim,
## in a tick, with the colonist's id. Returns the record, or {} when the colonist is in no household here.
func recognise(aid: int, ev: int) -> Dictionary:
	if (ev != Ev.HERO and ev != Ev.LEADER) or not _begin():
		return {}
	var hid: int = _cit.household_of(aid)
	var r := {}
	if hid > 0:
		var d: int = econ().h / DE.HOURS_PER_DAY
		r = _person(aid, hid, d)
		r.tag = ev
		_state(r, St.NOW, d)
		_event(r, d, ev, -1, 0, NO_NAME, DE.Cause.NONE)
		_worth(r, d)
		_trim()
	_end()
	return r

## The hero left the army or the leader the office: they stay in the list as a former notable.
func release(aid: int) -> void:
	var r = _find(aid)
	if r == null or int(r.tag) == 0:
		return
	var d: int = econ().h / DE.HOURS_PER_DAY
	r.tag = 0
	_event(r, d, Ev.STOOD_DOWN, -1, 0, NO_NAME, DE.Cause.NONE)
	_settle(r, d)

# --- Read API (UI, news) --------------------------------------------------------------------------------------------

static func _before(a: Dictionary, b: Dictionary) -> bool:
	var ka := 1 if int(a.top) == 1 or int(a.tag) != 0 else 0
	var kb := 1 if int(b.top) == 1 or int(b.tag) != 0 else 0
	if ka != kb:
		return ka > kb
	if int(a.w) != int(b.w):
		return int(a.w) > int(b.w)
	return int(a.id) < int(b.id)

## The live list: heads of the biggest companies, heroes and leaders first, then by worth; at most LIVE_CAP.
func live() -> Array:
	var out: Array = []
	for r in recs:
		if int(r.st) == St.NOW:
			out.append(r)
	out.sort_custom(_before)
	return out.slice(0, LIVE_CAP)

## Everyone else who was ever recognised, the latest change first.
func past() -> Array:
	var on := {}
	for r in live():
		on[int(r.id)] = true
	var out: Array = []
	for r in recs:
		if not on.has(int(r.id)):
			out.append(r)
	out.sort_custom(_later)
	return out

static func _later(a: Dictionary, b: Dictionary) -> bool:
	return int(a.std) > int(b.std) or (int(a.std) == int(b.std) and int(a.id) < int(b.id))

## The record of colonist aid, {} = not notable.
func of(aid: int) -> Dictionary:
	var r = _find(aid)
	return r if r != null else {}

static func full_name(fn: int, ln: int) -> String:
	return String(Officials.FIRST[fn % Officials.FIRST.size()]) + " " + String(Officials.LAST[ln % Officials.LAST.size()])

func name_of(r: Dictionary) -> String:
	return full_name(int(r.fn), int(r.ln))

## A company's name from its serial and trade: the same words as firms.name_of, also after the company is gone.
func firm_name(sr: int, si: int) -> String:
	var hv: int = F.hash3(econ().world_seed, sr, DE.NS_NAME)
	return String(Firms.SURNAMES[hv % Firms.SURNAMES.size()]) + " " + String(Firms.NOUNS[si % Firms.NOUNS.size()]) \
		+ String(Firms.SUFFIXES[(hv / Firms.SURNAMES.size()) % Firms.SUFFIXES.size()])

## Who they are today, in a few words.
func title_of(r: Dictionary) -> String:
	var firm := firm_name(int(r.sr), int(r.sk)) if int(r.sr) >= 0 else ""
	var role := ""
	if int(r.run) == 1:
		role = ("Owner of %s" if int(r.own) == 1 else "Runs %s") % firm
	elif int(r.tag) == Ev.HERO:
		role = "War hero"
	elif int(r.tag) == Ev.LEADER:
		role = "Leader"
	elif int(r.rich) == 1:
		role = "Among the richest 1%"
	elif firm != "":
		role = ("Former owner of %s" if int(r.own) == 1 else "Former head of %s") % firm
	else:
		role = "Once notable"
	if int(r.st) == St.RUINED:
		return "Ruined. " + role
	if int(r.st) == St.DEAD:
		return "Dead. " + role
	return role

## Their story, oldest first: [[econ day, sentence]].
func story(r: Dictionary) -> Array:
	var out: Array = []
	for ev in r.ev:
		out.append([int(ev[0]), _say(int(ev[1]), "", int(ev[2]), int(ev[3]), int(ev[4]), int(ev[5]))])
	return out

func _say(ev: int, who: String, sr: int, si: int, p: int, own: int) -> String:
	var firm := firm_name(sr, si) if sr >= 0 else "" if ev == Ev.DIED else "a company"
	var by := "" if who == "" else who + (", owner of %s," % firm if own == 1 else ", asked to run %s for its owners," % firm)
	var t := ""
	match ev:
		Ev.TOP:
			if who != "":
				return by + (" now runs one of the %d biggest companies." % TOP_FIRMS)
			t = ("%s, their own company, became one of the %d biggest" if own == 1 else "was asked to run %s, one of the %d biggest companies") % [firm, TOP_FIRMS]
		Ev.LISTED:
			if who != "":
				return by + " now runs a company listed on the exchange."
			t = ("%s, their own company, was listed on the exchange" if own == 1 else "was asked to run %s, listed on the exchange") % firm
		Ev.HEIR:
			t = "took over %s after %s died" % [firm, full_name(p % 100, p / 100)]
		Ev.RICH:
			t = "became one of the richest 1% of citizens"
		Ev.BANKRUPT:
			t = "lost %s when it went bankrupt" % firm
		Ev.STATE:
			t = "left %s when the state took it over" % firm
		Ev.PASSED:
			t = "gave up %s when it passed to another family" % firm
		Ev.RICH_OUT:
			t = "is no longer among the richest citizens"
		Ev.DIED:
			t = "died" if firm == "" else ("died, owner of %s" if own == 1 else "died, known for running %s") % firm
		Ev.HERO:
			t = "was honoured as a war hero"
		Ev.LEADER:
			t = "became a leader of the people"
		Ev.STOOD_DOWN:
			t = "stood down"
	if t == "":
		return ""
	t = t.left(1).to_upper() + t.substr(1) if who == "" else who + " " + t
	return t if t.ends_with(".") else t + "."        # "Dale Builders Co." brings its own full stop

## The news line of a NOTABLE record. It needs only the record, so it still reads right after the person is dropped.
func news_text(a: int, b: int) -> String:
	return _say(a / 10000 % 100, full_name(a % 100, a / 100 % 100), b / 10000 - 1, a / 1000000 % 100, b % 10000, a / 100000000)
