extends RefCounted
## v0.2.1 jobs (lane v021-J6): the jobs invariant checker. READ-ONLY. One call checks a whole world:
##   var fails: PackedStringArray = CitJobsCheck.check(sim)      # [] = every invariant holds
## Each failure is "<name>: <detail>", name one of NAMES. Used once per game day by tools/cit_jobs_measure.gd (the
## cloud soak, tools/qa/cloud_cit_jobs.sh) and fed broken worlds by tests/test_citizens_jobs.gd (it must catch them).
## Everything is read through get() / untyped vars, so the file also runs on a tree without jobs (it then checks the
## jobs-off rules only): the soak copies it into the BASE checkout for the jobs-off control (BASE has jobs code
## since 8e3c6c32, switched off; the older d6920264 had none).
##   money   the money economy's ledger (after a charter): ledger.check() failures (I1, money limit)
##   food    public food, any family's food claim or the colony's food stock below zero
##   stock   any other good: public share, a family claim or the colony stock below zero
##   ledger  the claims ledger: colony stock == public + family claims (+ market escrow), citizens.check_ledger()
##   hired   every HIRED agent's employer building exists (a.jt and the jobs record), every jobs record's building
##           exists and its agent is alive, and a HIRED agent's jobs record names the same building
##   study   no agent both studying (Job.STUDY or a school seat) and hired (HIRED or a jobs employer)
##   landlord every rented house's owner (registry) owns the house (host building own) and is a living family, the
##           tenant lives there; plus housing.check() (registry order, one owner and one tenant a house)
##   seats   every school / university: seat units used <= capacity (staff x units), and used == the seats taken
##   ints    integers only: the citizens hash rows (canonical()) and the jobs save hold no float anywhere, and
##           agents' a.wk / a.sk are ints
##   jobs_off with jobs off: no "jobs" save key, no ["jobs", ...] hash row, no jobs objects, no a.wk / a.sk

const Defs = preload("res://sim/defs.gd")
const NAMES := ["money", "food", "stock", "ledger", "hired", "study", "landlord", "seats", "ints", "jobs_off"]
const JOB_HIRED := 6     # DC.Job.HIRED (defs_cit.gd: NONE, BUILDING, COMMONS, SITE, CREW, BOUNTY, HIRED, STUDY)
const JOB_STUDY := 7
const MAX_PER_NAME := 3  # details kept per invariant (the count says how many more)

## All failures in the world `s` (a Sim). Empty = OK. Citizens off = only the money / stock checks run.
static func check(s) -> PackedStringArray:
	var f := {}
	var c = s.colony
	_money(c, f)
	_stock(c, f)
	var cit = c.get("cit")
	if cit != null:
		var led: String = cit.check_ledger()
		if led != "":
			_add(f, "ledger", led)
		if cit.get("jobs_on") == true:
			_hired(c, cit, f)
			_study(c, cit, f)
			_landlord(c, cit, f)
			_seats(cit, f)
			_ints(c, cit, f)
		else:
			_jobs_off(c, cit, f)
	var out := PackedStringArray()
	for n in NAMES:
		if not f.has(n):
			continue
		var lst: Array = f[n]
		for i in mini(lst.size(), MAX_PER_NAME):
			out.append("%s: %s" % [n, lst[i]])
		if lst.size() > MAX_PER_NAME:
			out.append("%s: ... %d more" % [n, lst.size() - MAX_PER_NAME])
	return out

## The invariant names that failed (sorted as NAMES), for the PASS/FAIL table.
static func names_of(fails: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	for n in NAMES:
		for line in fails:
			if line.begins_with(n + ": "):
				out.append(n)
				break
	return out

static func _add(f: Dictionary, n: String, why: String) -> void:
	if not f.has(n):
		f[n] = []
	f[n].append(why)

static func _money(c, f: Dictionary) -> void:
	var e = c.get("econ")
	if e == null:
		return
	var fails: Array = []
	if e.has_method("check_invariants"):
		fails = e.check_invariants()     # I1 money, I2 no negative stock / cash, I3 head counts
	elif e.get("ledger") != null:
		fails = e.ledger.check()
	for why in fails:
		_add(f, "money", str(why))

static func _res_name(r: int) -> String:
	return String(Defs.RES_IDS[r]) if r < Defs.RES_IDS.size() else "r%d" % r

static func _stock(c, f: Dictionary) -> void:
	var st = c.get("stock")
	if st != null:
		for r in st.size():
			if int(st[r]) < 0:
				_add(f, "food" if r == Defs.Res.FOOD else "stock", "colony stock %s %d" % [_res_name(r), int(st[r])])
	var cit = c.get("cit")
	if cit == null:
		return
	var pub = cit.pub
	for r in pub.size():
		if int(pub[r]) < 0:
			_add(f, "food" if r == Defs.Res.FOOD else "stock", "public %s %d" % [_res_name(r), int(pub[r])])
	var hh = cit.hh
	var nres: int = pub.size()
	for h in hh.ids():
		for r in nres:
			var v: int = int(hh.claim(h, r))
			if v < 0:
				_add(f, "food" if r == Defs.Res.FOOD else "stock", "family %d holds %d %s" % [h, v, _res_name(r)])

static func _hired(c, cit, f: Dictionary) -> void:
	var jb = cit.jobs
	var live := {}
	for a in c.agents:
		live[int(a.id)] = true
	for a in c.agents:
		if int(a.get("job", 0)) != JOB_HIRED:
			continue
		var aid: int = int(a.id)
		var jt: int = int(a.get("jt", 0))
		if jt <= 0 or c.building(jt) == null:
			_add(f, "hired", "agent %d HIRED at building %d, which does not exist" % [aid, jt])
		var e: int = int(jb.employer(aid))
		if e > 0 and e != jt:
			_add(f, "hired", "agent %d HIRED at %d but the jobs record says %d" % [aid, jt, e])
	for aid in range(1, int(jb.na)):
		var e: int = int(jb.emp[aid])
		if e <= 0:
			continue
		if c.building(e) == null:
			_add(f, "hired", "agent %d employed by building %d, which does not exist" % [aid, e])
		if not live.has(aid):
			_add(f, "hired", "a jobs record for agent %d, who is gone (building %d)" % [aid, e])

static func _study(c, cit, f: Dictionary) -> void:
	var jb = cit.jobs
	var sc = cit.schools
	for a in c.agents:
		var aid: int = int(a.id)
		var job: int = int(a.get("job", 0))
		var seat: int = int(sc.seat_of(aid)) if sc != null else 0
		var studying: bool = job == JOB_STUDY or seat > 0
		var hired: bool = job == JOB_HIRED or int(jb.employer(aid)) > 0
		if studying and hired:
			_add(f, "study", "agent %d studies (job %d seat %d) and is hired (employer %d)" % [aid, job, seat, int(jb.employer(aid))])

static func _landlord(c, cit, f: Dictionary) -> void:
	var hs = cit.hh.get("housing")
	if hs == null:
		return
	var hh = cit.hh
	for b in hs.houses():
		var ten: int = int(hs.tenant_of(b))
		if ten == 0:
			continue
		var own: int = int(hs.owner_of(b))
		var bd: Dictionary = cit.host.cit_building(b)
		if bd.is_empty():
			_add(f, "landlord", "house %d rented to family %d is gone" % [b, ten])
			continue
		if int(bd.get("own", 0)) != own:
			_add(f, "landlord", "house %d rented to family %d: landlord %d, owner on the map %d" % [b, ten, own, int(bd.get("own", 0))])
		if own <= 0 or not hh.is_alive(own):
			_add(f, "landlord", "house %d rented to family %d: landlord %d is not a living family" % [b, ten, own])
		if int(hh.home[ten]) != int(b):
			_add(f, "landlord", "house %d: tenant %d lives in %d" % [b, ten, int(hh.home[ten])])
	var why: String = hs.check(cit)
	if why != "":
		_add(f, "landlord", why)

static func _seats(cit, f: Dictionary) -> void:
	var sc = cit.schools
	if sc == null:
		return
	var taken := {}
	for aid in range(1, int(sc.na)):
		var b: int = int(sc.seat[aid])
		if b > 0:
			var i: int = sc._row(b)
			if i < 0:
				_add(f, "seats", "agent %d holds a seat at %d, which is not a school" % [aid, b])
				continue
			taken[i] = int(taken.get(i, 0)) + int(sc._units(i, aid))
	for i in sc.bids.size():
		var cap: int = int(sc._cap(i))
		var used: int = int(sc.used[i])
		if used > cap:
			_add(f, "seats", "building %d: %d seat units used, capacity %d (staff %d)" % [int(sc.bids[i]), used, cap, int(sc.staff[i])])
		if used != int(taken.get(i, 0)):
			_add(f, "seats", "building %d: used %d but the seated agents take %d" % [int(sc.bids[i]), used, int(taken.get(i, 0))])

static func _ints(c, cit, f: Dictionary) -> void:
	var where := _float_in(cit.canonical(), "canonical")
	if where != "":
		_add(f, "ints", where)
	var js: Dictionary = cit._jobs_save()
	where = _float_in(js, "save")
	if where != "":
		_add(f, "ints", where)
	for a in c.agents:
		for k in ["wk", "sk"]:
			if a.has(k) and typeof(a[k]) == TYPE_FLOAT:
				_add(f, "ints", "agent %d %s is a float (%s)" % [int(a.id), k, str(a[k])])

## The path to the first float (or packed float array) inside v, "" = none.
static func _float_in(v, path: String) -> String:
	match typeof(v):
		TYPE_FLOAT, TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_VECTOR2, TYPE_VECTOR3:
			return "%s is a float (%s)" % [path, str(v)]
		TYPE_ARRAY:
			for i in v.size():
				var w := _float_in(v[i], "%s[%d]" % [path, i])
				if w != "":
					return w
		TYPE_DICTIONARY:
			for k in v:
				var w := _float_in(v[k], "%s.%s" % [path, str(k)])
				if w != "":
					return w
	return ""

static func _jobs_off(c, cit, f: Dictionary) -> void:
	if cit.get("jobs") != null or cit.get("sk") != null or cit.get("schools") != null:
		_add(f, "jobs_off", "jobs objects present with jobs off")
	if cit.to_save().has("jobs"):
		_add(f, "jobs_off", "a \"jobs\" save key with jobs off")
	for row in cit.canonical():
		if typeof(row) == TYPE_ARRAY and row.size() > 0 and typeof(row[0]) == TYPE_STRING and String(row[0]) == "jobs":
			_add(f, "jobs_off", "a [\"jobs\", ...] hash row with jobs off")
	for a in c.agents:
		if a.has("wk") or a.has("sk"):
			_add(f, "jobs_off", "agent %d carries a.wk / a.sk with jobs off" % int(a.id))
			break
	if c.get("cit_jobs") == true:
		_add(f, "jobs_off", "colony.cit_jobs true with jobs off")
