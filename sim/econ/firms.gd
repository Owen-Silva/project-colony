extends "res://sim/econ/econ_module.gd"
## L3 (firms) owns this file. STUB from L1: binding signatures, SoA storage, create(), trivial phase bodies.
## Firms are SoA arrays indexed by fid with free-list reuse, never a Dictionary keyed by id (model 3.3).
## Cash and debt are NOT stored here: they are ledger.bal / ledger.loan of DE.ACC_FIRM + fid.

var n := 0                           # high-water mark: fids 0..n-1 have been used
var free := PackedInt32Array()       # reusable fids (LIFO)
var status := PackedInt64Array()     # DE.FS_*
var kind := PackedInt64Array()       # DE.SECTORS index
var level := PackedInt64Array()      # 1..5
var cell := PackedInt64Array()       # map cell (tile key) of the main site, -1 = abstract
var owner_pool := PackedInt64Array() # account that founded it (owners' equity came from there)
var trait_eff := PackedInt64Array()  # bp 8500..11500, fixed at founding by hash
var trait_risk := PackedInt64Array() # bp, expansion aggressiveness
var wage_mult := PackedInt64Array()  # bp relative to the class market wage
var workers_c := PackedInt64Array()  # flat fid * 4 + class
var want_c := PackedInt64Array()     # flat fid * 4 + class
var inv_out := PackedInt64Array()    # units
var inv_in := PackedInt64Array()     # flat fid * DE.MAX_INPUTS + k, units
var prod_acc := PackedInt64Array()   # milli-units carry
var rev_d := PackedInt64Array()      # mills today
var cost_d := PackedInt64Array()     # mills today
var age_d := PackedInt64Array()      # days
var distress_d := PackedInt64Array() # days with cash < 0 and no credit

const _FIELDS := ["status", "kind", "level", "cell", "owner_pool", "trait_eff", "trait_risk", "wage_mult", "inv_out",
	"prod_acc", "rev_d", "cost_d", "age_d", "distress_d"]

func reset() -> void:
	n = 0
	free = PackedInt32Array()
	for f in _FIELDS:
		set(f, PackedInt64Array())
	workers_c = PackedInt64Array()
	want_c = PackedInt64Array()
	inv_in = PackedInt64Array()

func _grow(need: int) -> void:
	var old := status.size()
	if need <= old:
		return
	var cap := maxi(need, maxi(DE.FIRMS_CAP_START, old * 2))
	for f in _FIELDS:
		var a: PackedInt64Array = get(f)
		a.resize(cap)
		for i in range(old, cap):
			a[i] = 0
		set(f, a)
	workers_c.resize(cap * DE.CLS_COUNT)
	want_c.resize(cap * DE.CLS_COUNT)
	inv_in.resize(cap * DE.MAX_INPUTS)
	for i in range(old * DE.CLS_COUNT, cap * DE.CLS_COUNT):
		workers_c[i] = 0
		want_c[i] = 0
	for i in range(old * DE.MAX_INPUTS, cap * DE.MAX_INPUTS):
		inv_in[i] = 0

## Found a firm of building kind `kind` at map cell `cell`, funded by account owner_pool. Returns fid or -1.
## STUB: starts ACTIVE at level 1 with no workers (L3 adds BUILDING, capex, the site and the loan).
func create(p_kind: String, p_cell: int, p_owner_pool: int) -> int:
	var si := DE.sector(p_kind)
	if si < 0:
		return -1
	var e = econ()
	var fid: int
	if free.size() > 0:
		fid = free[free.size() - 1]
		free.resize(free.size() - 1)
	else:
		fid = n
		n += 1
		_grow(n)
	if e.ledger.open_firm(fid) < 0:
		return -1
	var seed: int = e.world_seed
	status[fid] = DE.FS_ACTIVE
	kind[fid] = si
	level[fid] = 1
	cell[fid] = p_cell
	owner_pool[fid] = p_owner_pool
	trait_eff[fid] = F.hash_range(seed, fid, DE.NS_FIRM_TRAIT, DE.TRAIT_EFF_MIN, DE.TRAIT_EFF_MAX)
	trait_risk[fid] = F.hash_range(seed, fid, DE.NS_FIRM_RISK, 0, DE.BP)
	wage_mult[fid] = DE.BP
	e.news.log(DE.NewsKind.FIRM_OPEN, fid, DE.Cause.NONE, 0, si, 0)
	return fid

func workers(fid: int, c: int) -> int:
	return workers_c[fid * DE.CLS_COUNT + c] if fid >= 0 and fid < n else 0

func status_of(fid: int) -> int:
	return status[fid] if fid >= 0 and fid < n else DE.FS_FREE

## Main cause behind the firm's state (DE.Cause). STUB: NONE.
func diagnose(_fid: int) -> int:
	return DE.Cause.NONE

## Fids of firms that exist (any status but FREE), ascending.
func active_ids() -> PackedInt32Array:
	var out := PackedInt32Array()
	for fid in n:
		if status[fid] != DE.FS_FREE:
			out.append(fid)
	return out

func count() -> int:
	var k := 0
	for fid in n:
		if status[fid] != DE.FS_FREE:
			k += 1
	return k

## Phase hooks (ECON_CONTRACT 4). STUB: nothing happens.
func apply_shock(_kind: int, _subject: int, _mag_bp: int, _days: int, _cause: int) -> void:
	pass

func refresh_capacity(_h: int) -> void:
	pass

func produce_hour(_h: int) -> void:
	pass

func daily_slice(_slot: int) -> void:
	pass

func pay_day(_d: int) -> void:
	pass

func quarter_close(_q: int) -> void:
	pass

func to_dict() -> Dictionary:
	var d := {"n": n, "free": Array(free), "workers_c": F.unpack(workers_c.slice(0, n * DE.CLS_COUNT)),
		"want_c": F.unpack(want_c.slice(0, n * DE.CLS_COUNT)), "inv_in": F.unpack(inv_in.slice(0, n * DE.MAX_INPUTS))}
	for f in _FIELDS:
		var a: PackedInt64Array = get(f)
		d[f] = F.unpack(a.slice(0, n))
	return d

func from_dict(d: Dictionary) -> void:
	reset()
	n = int(d.get("n", 0))
	_grow(n)
	for f in _FIELDS:
		var src: Array = d.get(f, [])
		var a: PackedInt64Array = get(f)
		for i in mini(n, src.size()):
			a[i] = int(src[i])
		set(f, a)
	var pairs := [["workers_c", workers_c, DE.CLS_COUNT], ["want_c", want_c, DE.CLS_COUNT], ["inv_in", inv_in, DE.MAX_INPUTS]]
	for p in pairs:
		var src: Array = d.get(p[0], [])
		var a: PackedInt64Array = p[1]
		for i in mini(n * int(p[2]), src.size()):
			a[i] = int(src[i])
		set(p[0], a)
	free = PackedInt32Array()
	for v in d.get("free", []):
		free.append(int(v))

func snapshot_part() -> Dictionary:
	var e = econ()
	var ids := active_ids()
	var k := PackedInt64Array(); var st := PackedInt64Array(); var lv := PackedInt64Array()
	var cash := PackedInt64Array(); var debt := PackedInt64Array()
	for fid in ids:
		k.append(kind[fid]); st.append(status[fid]); lv.append(level[fid])
		cash.append(e.ledger.bal(DE.ACC_FIRM + fid)); debt.append(e.ledger.loan(DE.ACC_FIRM + fid))
	return {"fid": ids, "kind": k, "status": st, "level": lv, "cash": cash, "debt": debt}
