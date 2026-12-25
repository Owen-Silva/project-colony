extends RefCounted
## Self-running citizens: the household store (plan 1.1). Packed arrays indexed by household id (hid >= 1; slot 0 is
## unused, 0 means "the public" everywhere). Ids are reused lowest-free-first, so the same history gives the same ids.
## Iteration is always ascending (ids()). Members are colony agent ids, kept ascending per household.
## Integer only (CITIZENS_CONTRACT section 1).

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const RES := DC.RES
const TIERS := DC.TIERS
const Housing = preload("res://sim/citizens/housing.gd")
const PrivStore = preload("res://sim/citizens/storage.gd")   # lane v022-storage

var cap := 1                              # slots allocated (hid < cap)
var alive := PackedByteArray([0])
var crest := PackedInt32Array([0])        # crest colour index (view): the number the family is shown with
var home := PackedInt32Array([0])         # own home building id, 0 = none
var claims := PackedInt64Array()          # hid * RES + r: goods it owns (the ledger)
var carry := PackedInt64Array()           # hid * RES + r: levy remainder in bp (no rounding loss)
var sat := PackedInt32Array()             # hid * TIERS + k: satisfaction 0..BP per need tier
var plan_kind := PackedStringArray([""])  # the one open project ("" = none)
var plan_state := PackedInt32Array([0])   # DC.Plan
var plan_site := PackedInt32Array([0])    # site building id while SUPPLYING / BUILDING
var plan_reason := PackedStringArray([""])
var fail_kind := PackedStringArray([""])  # a kind the planner found no room for ...
var fail_until := PackedInt64Array([0])   # ... not tried again before this tick
var granted := PackedByteArray([0])       # had its shelter grant
var approval := PackedInt32Array([0])     # 0..100
var petition := PackedStringArray([""])   # open petition text ("" = none)
var pet_granted := PackedInt32Array([0])  # lane gov-laws: game day Owen granted the open petition (0 = not granted)
var pet_quiet := PackedInt32Array([0])    # lane gov-laws: declined: no new petition before this game day (0 = none)
## Lane store-sells: the value (DC.BASE_VP) the family owes the town store for goods lent to its workshop site.
var debt := PackedInt64Array([0])
var rations := PackedInt32Array([0])      # public meals eaten since its last review
var hungry := PackedInt32Array([0])       # missed meals seen at its last review
var founded := PackedInt64Array([0])      # tick it was founded
var members: Array = [PackedInt32Array()]   # Array of PackedInt32Array (ascending agent ids)
var reasons: Array = [PackedStringArray()]  # last DC.REASONS_KEPT decision lines, newest last
var next_crest := 1
## v0.2.1 housing (lane v021-H1): spare houses for sale / to let (housing.gd). Null while jobs are off and until the
## first record; saved under "housing" and hashed as a trailing row only when non-empty (jobs off: byte-identical).
var housing = null
## v0.2.2 personal storage (lane v022-storage): family stores, public stores listed for rent, and the leases on them
## (storage.gd). Same rule as housing: null while jobs are off; saved / hashed only when non-empty.
var stores = null
## Lane store-fix: the families of a running market day, ascending (citizens.gd _mk_ids). Their goods lie in escrow by
## number until the market settles, so a number that falls free meanwhile is not given out. Derived, never saved.
var market_ids := PackedInt32Array()
var _ids := PackedInt32Array()
var _ids_dirty := true

func _init() -> void:
	claims.resize(RES)
	carry.resize(RES)
	sat.resize(TIERS)

## Live household ids, ascending (cached; rebuilt after a create or dissolve).
func ids() -> PackedInt32Array:
	if _ids_dirty:
		_ids.resize(0)
		for h in range(1, cap):
			if alive[h] == 1:
				_ids.append(h)
		_ids_dirty = false
	return _ids

func count() -> int:
	return ids().size()

func is_alive(hid: int) -> bool:
	return hid > 0 and hid < cap and alive[hid] == 1

func _in_market(h: int) -> bool:
	var i: int = market_ids.bsearch(h)
	return i < market_ids.size() and market_ids[i] == h

## A new household (lowest free id; not one whose goods still lie in a running market). Its crest is the next number in
## order (never reused: families stay distinct).
func create(tick: int) -> int:
	var hid := 0
	for h in range(1, cap):
		if alive[h] == 0 and not _in_market(h):
			hid = h
			break
	if hid == 0:
		hid = cap
		_grow(cap + 1)
	alive[hid] = 1
	crest[hid] = next_crest
	next_crest += 1
	home[hid] = 0
	for r in RES:
		claims[hid * RES + r] = 0
		carry[hid * RES + r] = 0
	for k in TIERS:
		sat[hid * TIERS + k] = 0
	plan_kind[hid] = ""
	plan_state[hid] = DC.Plan.NONE
	plan_site[hid] = 0
	plan_reason[hid] = ""
	fail_kind[hid] = ""
	fail_until[hid] = 0
	granted[hid] = 0
	approval[hid] = DC.APPROVAL_START
	petition[hid] = ""
	pet_granted[hid] = 0
	pet_quiet[hid] = 0
	debt[hid] = 0
	rations[hid] = 0
	hungry[hid] = 0
	founded[hid] = tick
	members[hid] = PackedInt32Array()
	reasons[hid] = PackedStringArray()
	_ids_dirty = true
	return hid

## Free the slot. The caller moves its claims and buildings first (citizens.gd _dissolve).
func dissolve(hid: int) -> void:
	if not is_alive(hid):
		return
	alive[hid] = 0
	members[hid] = PackedInt32Array()
	for r in RES:
		claims[hid * RES + r] = 0
		carry[hid * RES + r] = 0
	plan_kind[hid] = ""
	plan_state[hid] = DC.Plan.NONE
	plan_site[hid] = 0
	home[hid] = 0
	debt[hid] = 0
	_ids_dirty = true

func add_member(hid: int, aid: int) -> void:
	var m: PackedInt32Array = members[hid]
	if m.has(aid):
		return
	var i := 0
	while i < m.size() and m[i] < aid:
		i += 1
	m.insert(i, aid)
	members[hid] = m

func remove_member(hid: int, aid: int) -> void:
	var m: PackedInt32Array = members[hid]
	var i := m.find(aid)
	if i >= 0:
		m.remove_at(i)
		members[hid] = m

func size_of(hid: int) -> int:
	var m: PackedInt32Array = members[hid]
	return m.size()

func claim(hid: int, r: int) -> int:
	return claims[hid * RES + r]

func add_claim(hid: int, r: int, n: int) -> void:
	claims[hid * RES + r] += n

func get_sat(hid: int, k: int) -> int:
	return sat[hid * TIERS + k]

func set_sat(hid: int, k: int, v: int) -> void:
	sat[hid * TIERS + k] = clampi(v, 0, DC.BP)

## Remember a decision line (the "why" every choice must have).
func note(hid: int, text: String) -> void:
	var q: PackedStringArray = reasons[hid]
	q.append(text)
	while q.size() > DC.REASONS_KEPT:
		q.remove_at(0)
	reasons[hid] = q

func _grow(n: int) -> void:
	cap = n
	alive.resize(n)
	crest.resize(n)
	home.resize(n)
	claims.resize(n * RES)
	carry.resize(n * RES)
	sat.resize(n * TIERS)
	plan_kind.resize(n)
	plan_state.resize(n)
	plan_site.resize(n)
	plan_reason.resize(n)
	fail_kind.resize(n)
	fail_until.resize(n)
	granted.resize(n)
	approval.resize(n)
	petition.resize(n)
	pet_granted.resize(n)
	pet_quiet.resize(n)
	debt.resize(n)
	rations.resize(n)
	hungry.resize(n)
	founded.resize(n)
	while members.size() < n:
		members.append(PackedInt32Array())
	while reasons.size() < n:
		reasons.append(PackedStringArray())

# --- Save / hash ----------------------------------------------------------------------------------------------

func to_save() -> Dictionary:
	var mem: Array = []
	var why: Array = []
	for h in cap:
		mem.append(Array(members[h]))
		why.append(Array(reasons[h]))
	var d := {"cap": cap, "next_crest": next_crest, "alive": Array(alive), "crest": Array(crest), "home": Array(home),
		"claims": Array(claims), "carry": Array(carry), "sat": Array(sat), "plan_kind": Array(plan_kind),
		"plan_state": Array(plan_state), "plan_site": Array(plan_site), "plan_reason": Array(plan_reason),
		"fail_kind": Array(fail_kind), "fail_until": Array(fail_until), "granted": Array(granted),
		"approval": Array(approval), "petition": Array(petition), "rations": Array(rations), "hungry": Array(hungry),
		"founded": Array(founded), "members": mem, "reasons": why}
	if pet_answered():                      # lane gov-laws: optional keys (an old save loads them as 0)
		d["pet_granted"] = Array(pet_granted)
		d["pet_quiet"] = Array(pet_quiet)
	if has_debt():                          # lane store-sells: optional key (an old save loads it as 0)
		d["debt"] = Array(debt)
	if housing != null and not housing.is_empty():   # lane v021-H1: optional key (jobs on only)
		d["housing"] = housing.to_save()
	if stores != null and not stores.is_empty():     # lane v022-storage: optional key (jobs on only)
		d["stores"] = stores.to_save()
	return d

func from_save(d: Dictionary) -> void:
	var n: int = maxi(1, int(d.get("cap", 1)))
	_grow(n)
	next_crest = int(d.get("next_crest", 1))
	alive = PackedByteArray(_ints(d.get("alive", []), n))
	crest = PackedInt32Array(_ints(d.get("crest", []), n))
	home = PackedInt32Array(_ints(d.get("home", []), n))
	claims = PackedInt64Array(_ints(DC.restride(d.get("claims", []), n), n * RES))   # v0.2.4 LV-B: v0.2.3 = n * 22
	carry = PackedInt64Array(_ints(DC.restride(d.get("carry", []), n), n * RES))
	sat = PackedInt32Array(_ints(d.get("sat", []), n * TIERS))
	plan_state = PackedInt32Array(_ints(d.get("plan_state", []), n))
	plan_site = PackedInt32Array(_ints(d.get("plan_site", []), n))
	fail_until = PackedInt64Array(_ints(d.get("fail_until", []), n))
	granted = PackedByteArray(_ints(d.get("granted", []), n))
	approval = PackedInt32Array(_ints(d.get("approval", []), n))
	rations = PackedInt32Array(_ints(d.get("rations", []), n))
	hungry = PackedInt32Array(_ints(d.get("hungry", []), n))
	founded = PackedInt64Array(_ints(d.get("founded", []), n))
	plan_kind = PackedStringArray(_strs(d.get("plan_kind", []), n))
	plan_reason = PackedStringArray(_strs(d.get("plan_reason", []), n))
	fail_kind = PackedStringArray(_strs(d.get("fail_kind", []), n))
	petition = PackedStringArray(_strs(d.get("petition", []), n))
	pet_granted = PackedInt32Array(_ints(d.get("pet_granted", []), n))
	pet_quiet = PackedInt32Array(_ints(d.get("pet_quiet", []), n))
	debt = PackedInt64Array(_ints(d.get("debt", []), n))
	housing = null
	if d.has("housing"):
		housing = Housing.new()
		housing.from_save(d["housing"])
	stores = null
	if d.has("stores"):
		stores = PrivStore.new()
		stores.from_save(d["stores"])
	var mem: Array = d.get("members", [])
	var why: Array = d.get("reasons", [])
	for h in cap:
		var m := PackedInt32Array()
		if h < mem.size():
			for v in mem[h]:
				m.append(int(v))
		members[h] = m
		var q := PackedStringArray()
		if h < why.size():
			for s in why[h]:
				q.append(str(s))
		reasons[h] = q
	_ids_dirty = true

## JSON turns ints into floats: an Array of exactly n ints (missing = 0).
static func _ints(src: Array, n: int) -> Array:
	var out: Array = []
	out.resize(n)
	for i in n:
		out[i] = int(src[i]) if i < src.size() else 0
	return out

static func _strs(src: Array, n: int) -> Array:
	var out: Array = []
	out.resize(n)
	for i in n:
		out[i] = str(src[i]) if i < src.size() else ""
	return out

## Lane gov-laws: a petition answer (granted, or declined and still quiet) on record anywhere.
func pet_answered() -> bool:
	for h in cap:
		if pet_granted[h] != 0 or pet_quiet[h] != 0:
			return true
	return false

## Lane gov-laws: [hid, granted day, quiet until] per live household with an answer on record (hashed by
## citizens.canonical only when any, so a game that never answers a petition keeps its hash).
func pet_canonical() -> Array:
	var out: Array = []
	for h in ids():
		if pet_granted[h] != 0 or pet_quiet[h] != 0:
			out.append_array([h, pet_granted[h], pet_quiet[h]])
	return out

## Lane store-sells: a family owes the town store something.
func has_debt() -> bool:
	for h in cap:
		if debt[h] != 0:
			return true
	return false

## Lane store-sells: [hid, value owed, ...] of the families that owe something (hashed only when there is one).
func debt_canonical() -> Array:
	var out: Array = []
	for h in ids():
		if debt[h] != 0:
			out.append_array([h, debt[h]])
	return out

## small-8: every column as the save keeps it, for the live checkpoints alone (net/lockstep.gd _seat_more): canonical() goes
## into the whole-world hash, which may not move, and leaves these out or shows living families only. Packed lists hash fast.
func rest_words() -> Array:
	return [cap, alive, crest, home, claims, carry, sat, plan_kind, plan_reason, plan_state, plan_site, approval, fail_kind,
		fail_until, granted, petition, rations, hungry, founded, members, reasons]

## Decision state for the replay hash (ascending ids; view-only fields such as reasons are left out).
func canonical() -> Array:
	var out: Array = [next_crest]
	for h in ids():
		out.append(h)
		out.append(crest[h])
		out.append(home[h])
		out.append(plan_kind[h])
		out.append(plan_state[h])
		out.append(plan_site[h])
		out.append(approval[h])
		out.append(Array(members[h]))
		var c: Array = []
		for r in RES:
			c.append(claims[h * RES + r])
		out.append(c)
		var s: Array = []
		for k in TIERS:
			s.append(sat[h * TIERS + k])
		out.append(s)
	if housing != null and not housing.is_empty():   # lane v021-H1: trailing row, jobs on only
		out.append(housing.canonical())
	if stores != null and not stores.is_empty():     # lane v022-storage: trailing row, jobs on only
		out.append(stores.canonical())
	return out

## Lane v021-H1: the housing registry, made on first use (callers check jobs_on).
func hs():
	if housing == null:
		housing = Housing.new()
	return housing

## Lane v022-storage: the storage registry, made on first use (callers check jobs_on).
func st():
	if stores == null:
		stores = PrivStore.new()
	return stores
