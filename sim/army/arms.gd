extends RefCounted
## The government-only armoury (v0.2.1 lane L4, army-modern plan 3.2 / 3.4 / 3.6.7 / 9.2-9.3): `colony.arms`.
## Weapons, ammo and vehicles are goods kept OUT of the family economy (`Defs.Res`): families may make arms, but
## only the armoury ever holds them, so the barter clearing, claims ledger and HUD stock rows never see an arms id.
## Pure sim, no scene code. Nothing calls this file in v0.2.0 (L5 wires it into colony_army.gd), so it cannot move
## an existing hash.
##
## Interface (item = an `Arms` id 0..ARMS_COUNT-1; grade 0 Standard, 1 Fine, 2 Superior):
##   valid_item(item) / is_ammo(item) / is_vehicle(item) / item_name(item)      static id helpers
##   add(item, grade, n) -> int          units actually added (0 = rejected: bad id or grade, n <= 0). Ammo ids
##                                       18-22 are clamped to grade 0. Stock per cell is capped at STOCK_MAX.
##   count(item, grade) -> int           one cell (0 for a bad id or grade)
##   total(item) -> int                  all grades of one item (one read of a derived array)
##   take(item, grade, n) -> int         takes up to n from one cell; returns how many were taken
##   take_best(item, n) -> Array         [[grade, n], ...] taken, best grade first (2 down to 0); may take fewer
##                                       than n when short (the caller checks kit_ok / total first); [] when none
##   kit_ok(kit) -> bool                 a kit (Array / PackedInt32Array of 0..KIT_MAX arms ids) is in stock; one
##                                       read per kit entry (at most 3). Empty kit = true (militia, medic).
##                                       A repeated id needs that many units. Bad id or > KIT_MAX entries = false.
##   grade_of_q(q) / grade_for(colony, bid) -> 0..2    static; 3.6.7 quality thresholds
##   Public arms order queue (fixed capacity QUEUE_CAP, packed rows [item, count, keep_n], queue order = priority):
##     queue_add(item, count, keep_n) -> int   row index appended at the back, -1 when full / bad item / both <= 0
##     queue_remove(i) -> bool / queue_move(i, to) -> bool / queue_set_keep(i, keep_n) -> bool
##     queue_set_count(i, count) -> bool / queue_size() -> int / queue_row(i) -> PackedInt32Array (copy)
##     next_public_job(can_make := Callable()) -> int   the item of the FIRST row in queue order that wants work
##                                       (count > 0, or total(item) < keep_n) and that `can_make.call(item)`
##                                       accepts (when given); -1 when none. Read-only.
##     job_done(item) -> bool            one finished cycle: the first row of `item` with count > 0 loses 1; a row
##                                       reaching count 0 with keep_n 0 is removed. The made unit itself goes in
##                                       with add(). false when no counted row of that item exists (keep-N only).
##   is_empty() -> bool                  no stock and no queue rows
##   to_save() -> Dictionary             {} when empty (the caller skips the "arms" key); else
##                                       {"v": 1, "s": [cell, n, ...] (nonzero cells, ascending cell = item*3+grade),
##                                        "qc": QCOLS, "q": [item, count, keep_n, ...] (queue order)}
##   from_save(d) -> void                replaces the state (JSON floats cast; unknown cells and bad rows skipped;
##                                       missing key / {} = empty). to_dict / load_dict / static from_dict: aliases
##                                       matching the sibling army modules.
##   canonical() -> PackedInt32Array     EMPTY when is_empty(); else "ARM1", nonzero cells as (cell, n) ascending,
##                                       then the queue rows in queue order.
##
## Determinism: ints only, no RNG, no Dictionary iteration; every scan is in ascending cell / queue order.
## Cost: add / count / take / total O(1); kit_ok <= KIT_MAX reads; take_best <= 3 cells; next_public_job
## O(queue rows) with no allocation.

enum Arms {
	SPEAR, SWORD, AXE, SHIELD, BOW, CROSSBOW,                                       # 0-5   era 0
	MUSKET, RIFLE, PISTOL, GRENADE, CANNON, MORTAR,                                 # 6-11  era 1
	ASSAULT_RIFLE, MACHINE_GUN, SNIPER_RIFLE, ROCKET_LAUNCHER, ARTILLERY_GUN, LANDMINE,  # 12-17 era 2
	ARROWS, SHOT, SHELLS, CARTRIDGES, ROCKETS,                                      # 18-22 ammo (grade 0 only)
	ARMORED_CAR, APC, LIGHT_TANK, HEAVY_TANK, SP_ARTILLERY,                         # 23-27 vehicles
	HULL_LIGHT, HULL_HEAVY, NAVAL_GUN, ENGINE_MARINE,                               # 28-31 navy parts (N1)
	AIRFRAME, AERO_ENGINE, BOMB_RACK,                                               # 32-34 air parts (N1)
}

## Navy/air N1 appends 28-34: ship and plane parts. They grade like weapons (not ammo) and are not is_vehicle():
## a ship or plane is built from parts, so VEHICLE_FIRST..LAST stays the five land vehicles. navy-n14: the vehicle
## factory makes the hulls, marine engines, airframes and aero engines, the arms factory the naval gun and bomb rack
## (defs.gd crafts, tech-gated); the save and canonical forms are sparse, so old stocks read the same.
const ARMS_COUNT := 35            # ids are save-stable: append only once shipped
const GRADES := 3                 # 0 Standard, 1 Fine, 2 Superior
const CELLS := ARMS_COUNT * GRADES
const AMMO_FIRST := Arms.ARROWS
const AMMO_LAST := Arms.ROCKETS
const VEHICLE_FIRST := Arms.ARMORED_CAR
const VEHICLE_LAST := Arms.SP_ARTILLERY
const KIT_MAX := 3
const STOCK_MAX := 1 << 30        # per cell; keeps every sum inside int32 for canonical()

## 3.6.7: grade 2 if q >= GRADE_SUPERIOR_Q, grade 1 if q >= GRADE_FINE_Q, else 0.
const GRADE_FINE_Q := 50
const GRADE_SUPERIOR_Q := 75
## The jobs plan's switch (jobs-plan J2: a `cit_jobs` flag on the colony). Read by name; absent = off.
const JOBS_FLAG := "cit_jobs"

const QUEUE_CAP := 16
const QCOLS := 3                  # [item, count, keep_n]; columns only ever appended
const QC_ITEM := 0
const QC_COUNT := 1
const QC_KEEP := 2
const QTY_MAX := 1 << 20          # per-row count / keep_n cap

const SAVE_V := 1
const HASH_TAG := 0x41524D31      # "ARM1"

var stock := PackedInt32Array()   # CELLS ints, index item * GRADES + grade
var tot := PackedInt32Array()     # ARMS_COUNT ints, derived (never saved): sum of an item's grades
var q := PackedInt32Array()       # qn * QCOLS ints, queue order
var qn := 0
var _units := 0                   # nonzero cells count (derived): is_empty() in O(1)

func _init() -> void:
	stock.resize(CELLS)
	tot.resize(ARMS_COUNT)

# --- id helpers -------------------------------------------------------------------------------------------

static func valid_item(item: int) -> bool:
	return item >= 0 and item < ARMS_COUNT

static func is_ammo(item: int) -> bool:
	return item >= AMMO_FIRST and item <= AMMO_LAST

static func is_vehicle(item: int) -> bool:
	return item >= VEHICLE_FIRST and item <= VEHICLE_LAST

static func item_name(item: int) -> String:
	if not valid_item(item):
		return ""
	return String(Arms.keys()[item])

## The grade a cell really uses: ammo always 0; -1 for a bad item or grade.
static func _grade_ok(item: int, grade: int) -> int:
	if not valid_item(item) or grade < 0 or grade >= GRADES:
		return -1
	return 0 if is_ammo(item) else grade

# --- stock ------------------------------------------------------------------------------------------------

func _set_cell(i: int, v: int) -> void:
	var old: int = stock[i]
	if old == v:
		return
	stock[i] = v
	tot[i / GRADES] += v - old
	if old == 0:
		_units += 1
	elif v == 0:
		_units -= 1

func add(item: int, grade: int, n: int) -> int:
	var g := _grade_ok(item, grade)
	if g < 0 or n <= 0:
		return 0
	var i := item * GRADES + g
	var have: int = stock[i]
	var put := mini(n, STOCK_MAX - have)
	if put <= 0:
		return 0
	_set_cell(i, have + put)
	return put

func count(item: int, grade: int) -> int:
	if not valid_item(item) or grade < 0 or grade >= GRADES:
		return 0
	return stock[item * GRADES + grade]

func total(item: int) -> int:
	if not valid_item(item):
		return 0
	return tot[item]

func take(item: int, grade: int, n: int) -> int:
	if not valid_item(item) or grade < 0 or grade >= GRADES or n <= 0:
		return 0
	var i := item * GRADES + grade
	var have: int = stock[i]
	var got := mini(n, have)
	if got > 0:
		_set_cell(i, have - got)
	return got

func take_best(item: int, n: int) -> Array:
	var out: Array = []
	if not valid_item(item) or n <= 0 or tot[item] == 0:
		return out
	var left := n
	var g := GRADES - 1
	while g >= 0 and left > 0:
		var got := take(item, g, left)
		if got > 0:
			out.append([g, got])
			left -= got
		g -= 1
	return out

func kit_ok(kit) -> bool:
	if not (kit is Array or kit is PackedInt32Array):
		return false
	var k: int = kit.size()
	if k > KIT_MAX:
		return false
	for a in k:
		var id := int(kit[a])
		if not valid_item(id):
			return false
		var need := 1
		for b in a:
			if int(kit[b]) == id:
				need += 1
		if tot[id] < need:
			return false
	return true

# --- quality (3.6.7) --------------------------------------------------------------------------------------

static func grade_of_q(qual: int) -> int:
	if qual >= GRADE_SUPERIOR_Q:
		return 2
	if qual >= GRADE_FINE_Q:
		return 1
	return 0

static func _field(o, key: String):
	if o == null:
		return null
	if o is Object:
		return o.get(key)
	if o is Dictionary:
		return o.get(key)
	return null

## 0 unless the jobs plan is live: colony.<JOBS_FLAG> truthy AND colony.cit.jobs has quality_of(bid).
static func grade_for(colony, bid: int) -> int:
	if colony == null:
		return 0
	var on = _field(colony, JOBS_FLAG)
	if (typeof(on) != TYPE_BOOL and typeof(on) != TYPE_INT) or not on:
		return 0
	var cit = _field(colony, "cit")
	var jobs = _field(cit, "jobs")
	if jobs == null or not (jobs is Object) or not jobs.has_method("quality_of"):
		return 0
	var v = jobs.quality_of(bid)
	if typeof(v) != TYPE_INT and typeof(v) != TYPE_FLOAT:
		return 0
	return grade_of_q(clampi(int(v), 0, 100))

# --- public arms order queue ------------------------------------------------------------------------------

func queue_size() -> int:
	return qn

func queue_row(i: int) -> PackedInt32Array:
	if i < 0 or i >= qn:
		return PackedInt32Array()
	return q.slice(i * QCOLS, i * QCOLS + QCOLS)

func queue_add(item: int, n: int, keep_n: int = 0) -> int:
	if not valid_item(item) or qn >= QUEUE_CAP:
		return -1
	var c := clampi(n, 0, QTY_MAX)
	var k := clampi(keep_n, 0, QTY_MAX)
	if c == 0 and k == 0:
		return -1
	q.append(item); q.append(c); q.append(k)
	qn += 1
	return qn - 1

func queue_remove(i: int) -> bool:
	if i < 0 or i >= qn:
		return false
	for _c in QCOLS:
		q.remove_at(i * QCOLS)
	qn -= 1
	return true

## Moves row i so it ends up at index `to` (rows between shift by one).
func queue_move(i: int, to: int) -> bool:
	if i < 0 or i >= qn or to < 0 or to >= qn:
		return false
	if i == to:
		return true
	var row := queue_row(i)
	for _c in QCOLS:
		q.remove_at(i * QCOLS)
	for c in QCOLS:
		q.insert(to * QCOLS + c, row[c])
	return true

## keep_n 0 with count 0 removes the row (nothing left to do).
func queue_set_keep(i: int, keep_n: int) -> bool:
	if i < 0 or i >= qn:
		return false
	q[i * QCOLS + QC_KEEP] = clampi(keep_n, 0, QTY_MAX)
	_drop_if_done(i)
	return true

func queue_set_count(i: int, n: int) -> bool:
	if i < 0 or i >= qn:
		return false
	q[i * QCOLS + QC_COUNT] = clampi(n, 0, QTY_MAX)
	_drop_if_done(i)
	return true

func _drop_if_done(i: int) -> void:
	if q[i * QCOLS + QC_COUNT] == 0 and q[i * QCOLS + QC_KEEP] == 0:
		queue_remove(i)

func _row_wants(i: int) -> bool:
	var b := i * QCOLS
	return q[b + QC_COUNT] > 0 or tot[q[b + QC_ITEM]] < q[b + QC_KEEP]

func next_public_job(can_make: Callable = Callable()) -> int:
	var check := can_make.is_valid()
	for i in qn:
		if not _row_wants(i):
			continue
		var item: int = q[i * QCOLS + QC_ITEM]
		if check and not can_make.call(item):
			continue
		return item
	return -1

func job_done(item: int) -> bool:
	if not valid_item(item):
		return false
	for i in qn:
		var b := i * QCOLS
		if q[b + QC_ITEM] == item and q[b + QC_COUNT] > 0:
			q[b + QC_COUNT] -= 1
			_drop_if_done(i)
			return true
	return false

# --- save / hash ------------------------------------------------------------------------------------------

func is_empty() -> bool:
	return _units == 0 and qn == 0

func clear() -> void:
	stock.fill(0)
	tot.fill(0)
	q.resize(0)
	qn = 0
	_units = 0

func to_save() -> Dictionary:
	if is_empty():
		return {}
	var s: Array = []
	for i in CELLS:
		if stock[i] != 0:
			s.append(i); s.append(int(stock[i]))
	var rows: Array = []
	for v in q:
		rows.append(int(v))
	return {"v": SAVE_V, "s": s, "qc": QCOLS, "q": rows}

func from_save(d) -> void:
	clear()
	if not (d is Dictionary) or d.is_empty():
		return
	var s = d.get("s", [])
	if s is Array or s is PackedInt32Array:
		var p := 0
		while p + 1 < s.size():
			var i := int(s[p])
			var n := int(s[p + 1])
			p += 2
			if i < 0 or i >= CELLS or n <= 0:
				continue
			var item := i / GRADES
			add(item, i % GRADES, n)   # ammo cells above grade 0 fold into grade 0
	var cols := int(d.get("qc", QCOLS))
	var rows = d.get("q", [])
	if cols >= QCOLS and (rows is Array or rows is PackedInt32Array):
		var p := 0
		while p + cols <= rows.size():
			queue_add(int(rows[p + QC_ITEM]), int(rows[p + QC_COUNT]), int(rows[p + QC_KEEP]))
			p += cols

func to_dict() -> Dictionary:
	return to_save()

func load_dict(d) -> void:
	from_save(d)

static func from_dict(d):
	var a = load("res://sim/army/arms.gd").new()
	a.from_save(d)
	return a

func canonical() -> PackedInt32Array:
	var c := PackedInt32Array()
	if is_empty():
		return c
	c.append(HASH_TAG)
	c.append(_units)
	for i in CELLS:
		if stock[i] != 0:
			c.append(i); c.append(stock[i])
	c.append(qn)
	c.append_array(q)
	return c
