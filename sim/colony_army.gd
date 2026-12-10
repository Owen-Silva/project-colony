extends RefCounted
## Colony side of the army (stage 5, army wave 1 lane army-barracks / A4): who of this colony is a soldier.
## A recruit is a colonist taken OUT of the labour pool: its agent dict leaves `colony.agents` (so no job, haul,
## economy or labour loop ever sees it) and is kept here untouched until discharge puts it back; `pop` still
## counts it (`count()`). NO army cap (Owen): the only limit is the pop floor (Barracks.work_floor), so the
## colony always keeps able workers. Training is tick-stamped (graduation tick); ranks live in the army rows
## (xp / rank) and follow Barracks.rank_of.
## One object per colony, `colony.mil`, created by the first recruit and dropped (null) when the last soldier
## leaves, so an unused colony pays nothing and saves / hashes exactly as before.
## Every call site the sim needs (commands, tick, death hook, colony.gd one-liners, save / hash): the HOOKS FOR
## WAVE 1 header in sim/army/barracks.gd (B1-B7). Static entry points below take the colony object.
##   cmd_recruit(colony, army, cmd, pid, now) -> String     recruit(colony, army, pid, barracks_id, cls, n, now)
##   cmd_discharge(colony, army, cmd, pid) -> String        discharge(colony, army, ids)
##   tick(colony, army, now)                                on_unit_dead(colony, u, cause) ; rekey(colony, a, b)
##   count(colony) ; population(colony) ; labour(colony) ; soldiers(colony) -> PackedInt32Array (ascending)
##   load_from(d) -> ColonyArmy or null ; to_dict() ; is_empty() ; canonical() -> PackedInt32Array
## Determinism: integers only; soldiers keyed by army unit id, always walked in ascending id order.

const B = preload("res://sim/army/barracks.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Families = preload("res://sim/families.gd")

const SELF_PATH := "res://sim/colony_army.gd"   # load(), not preload: a script cannot preload itself

## Record fields (one Array per soldier, keyed by army unit id).
const R_CLS := 0         # Barracks.CLASSES index
const R_BAR := 1         # barracks building id it was recruited at
const R_T0 := 2          # tick recruited
const R_GRAD := 3        # graduation tick; -1 = trained
const R_AGENT := 4       # the colonist dict, kept as it left colony.agents

var sol := {}                                    # unit id -> record
var sq: Array = [-1, -1, -1]                     # auto squad per class group (melee, ranged, medic), -1 none
var next_grad := -1                              # derived: lowest pending graduation tick, -1 none (never saved)

func count() -> int:
	return sol.size()

func is_empty() -> bool:
	return sol.is_empty()

func ids() -> PackedInt32Array:
	var out := PackedInt32Array()
	for k in sol:
		out.append(int(k))
	out.sort()
	return out

# --- Colony queries ----------------------------------------------------------------------------------------

static func count_of(c) -> int:
	return 0 if c.mil == null else c.mil.count()

## Pop including soldiers (what colony.population() returns once hook B5 is in).
static func population(c) -> int:
	return c.agents.size() + count_of(c)

## Able workers in the labour pool: adults and elders who are not down (soldiers are not in agents).
static func labour(c) -> int:
	var n := 0
	for a in c.agents:
		if Families.can_work(a) and not bool(a.get("down", false)):
			n += 1
	return n

## Soldier unit ids of this colony, ascending.
static func soldiers(c) -> PackedInt32Array:
	return PackedInt32Array() if c.mil == null else c.mil.ids()

# --- Recruit -----------------------------------------------------------------------------------------------

static func cmd_recruit(c, army, cmd: Dictionary, pid: int, now: int) -> String:
	var e := B.validate(cmd)
	if e != "":
		return e
	return recruit(c, army, pid, int(cmd.barracks), String(cmd.cls), int(cmd.n), now)

## Draft n colonists at barracks `bid` as class `cls`. All or nothing; "" or the refusal reason.
## Picks idle able adults first (ascending agent id), then employed ones (ascending id); never children, the
## downed, or anyone carrying goods.
static func recruit(c, army, pid: int, bid: int, cls: String, n: int, now: int) -> String:
	var ci := B.cls_index(cls)
	if ci < 0:
		return B.E_CLASS
	if n < 1 or n > B.RECRUIT_MAX_PER_CMD:
		return B.E_COUNT
	var bar = c.building(bid)
	if not B.is_barracks(bar):
		return B.E_BARRACKS
	var tech: String = _tech_of(ci)
	if tech != "" and not c.tech.unlocked(tech):
		return B.E_TECH % tech
	var floor_ := B.work_floor(population(c))
	if labour(c) - n < floor_:
		return B.E_FLOOR % floor_
	var picks: Array = []
	for pass_ in 2:
		for a in c.agents:
			if picks.size() >= n:
				break
			if (int(a.b) == 0) != (pass_ == 0):
				continue
			if not Families.can_work(a) or bool(a.get("down", false)) or int(a.get("carry", -1)) >= 0:
				continue
			picks.append(a)
	if picks.size() < n:
		return B.E_NO_WORKER
	if c.mil == null:
		c.mil = load(SELF_PATH).new()
	var m = c.mil
	var fac := AD.player_faction(pid)
	var g := B.group_of(ci)
	var unit: String = B.CLASSES[ci].unit
	var grad := B.train_end(now)
	for a in picks:
		var busy: bool = int(a.b) != 0 or not (a.get("task", {}) as Dictionary).is_empty()
		if busy:
			if c.has_method("_release"):
				c._release(a)             # same as colony._kill: frees reservations of the current task
			if int(a.b) != 0:
				var wb = c.building(int(a.b))
				if wb != null:
					wb.workers -= 1
				a.b = 0
			a.task = {}
		if not (a.get("path", []) as Array).is_empty():
			a.path = []
		c.agents.erase(a)
		var s: int = int(m.sq[g])
		if army != null and (s < 0 or not army.squads.is_live(s) or army.squads.size(s) >= B.SQUAD_SIZE):
			s = army.squads.create(fac)
			m.sq[g] = s
		var u: int = army.spawn(unit, fac, int(a.x), int(a.y), s) if army != null else _free_key(m)
		m.sol[u] = [ci, bid, now, grad, a]
	m._refresh_grad()
	return ""

static func _tech_of(ci: int) -> String:
	return String(B.CLASSES[ci].tech)

static func _free_key(m) -> int:
	var k := 0
	while m.sol.has(k):
		k += 1
	return k

# --- Discharge ---------------------------------------------------------------------------------------------

static func cmd_discharge(c, army, cmd: Dictionary, _pid: int) -> String:
	var e := B.validate(cmd)
	if e != "":
		return e
	var ids_: Array = []
	for v in cmd.get("ids", []):
		ids_.append(int(v))
	var s := int(cmd.get("squad", -1))
	if s >= 0 and c.mil != null and army != null:
		for u in c.mil.ids():
			if army.is_live(u) and army.squad[u] == s and not ids_.has(u):
				ids_.append(u)
	return discharge(c, army, ids_)

## Return soldiers to the labour pool. All or nothing; "" or the refusal reason. The colonist comes back
## where its soldier stands (SUB), idle, at its id-ordered place in colony.agents; xp and rank are lost.
static func discharge(c, army, ids_: Array) -> String:
	if ids_.is_empty():
		return B.E_NONE
	var m = c.mil
	var want := PackedInt32Array()
	for v in ids_:
		var u := int(v)
		if m == null or not m.sol.has(u):
			return B.E_NOT_SOLDIER
		if not want.has(u):
			want.append(u)
	want.sort()
	for u in want:
		var a: Dictionary = m.sol[u][R_AGENT]
		m.sol.erase(u)                 # before army.kill: the death hook then finds no record
		if army != null and army.is_live(u):
			var x: int = army.x[u]
			var y: int = army.y[u]
			if x != int(a.x) or y != int(a.y):
				a.x = x; a.y = y; a.px = x; a.py = y
			army.kill(u)
		_insert_agent(c, a)
	m._refresh_grad()
	if m.is_empty():
		c.mil = null
	return ""

## Put a colonist back in colony.agents keeping id order.
static func _insert_agent(c, a: Dictionary) -> void:
	var id := int(a.id)
	var lo := 0
	var hi: int = c.agents.size()
	while lo < hi:
		var mid := (lo + hi) >> 1
		if int(c.agents[mid].id) < id:
			lo = mid + 1
		else:
			hi = mid
	c.agents.insert(lo, a)

# --- Tick and army events ----------------------------------------------------------------------------------

## Once per tick per colony with c.mil != null (hook B3). Returns at once until the next graduation tick.
static func tick(c, army, now: int) -> void:
	var m = c.mil
	if m == null or m.next_grad < 0 or now < m.next_grad:
		return
	for u in m.ids():
		var r: Array = m.sol[u]
		if r[R_GRAD] >= 0 and r[R_GRAD] <= now:
			r[R_GRAD] = -1
			if army != null and army.is_live(u):
				army.xp[u] = maxi(army.xp[u], B.TRAIN_XP)
				army.rank[u] = maxi(army.rank[u], B.rank_of(army.xp[u]))
	m._refresh_grad()

## A soldier's row died in battle (hook B4): the citizen is gone, so pop drops. Returns the colonist dict or {}.
static func on_unit_dead(c, u: int, cause: String = "battle") -> Dictionary:
	var m = c.mil
	if m == null or not m.sol.has(u):
		return {}
	var a: Dictionary = m.sol[u][R_AGENT]
	m.sol.erase(u)
	m._refresh_grad()
	if m.is_empty():
		c.mil = null
	var ch = c.get("cit_host")
	if ch != null:
		ch.removed(a)                  # citizens: the household loses a member (as colony._kill)
	var fam = c.get("families")
	if fam != null:
		fam.on_death(c, a, cause)      # lane families: yearly counts (as colony._kill)
	return a

## A lane that replaces a soldier's row (garrison hand-off) moves the record to the new id.
static func rekey(c, u_old: int, u_new: int) -> void:
	var m = c.mil
	if m == null or not m.sol.has(u_old) or u_old == u_new:
		return
	m.sol[u_new] = m.sol[u_old]
	m.sol.erase(u_old)

func _refresh_grad() -> void:
	next_grad = -1
	for k in sol:
		var gt: int = sol[k][R_GRAD]
		if gt >= 0 and (next_grad < 0 or gt < next_grad):
			next_grad = gt

## Training progress of soldier u in per mille (view: "training 40 %").
static func train_permille(c, u: int, now: int) -> int:
	if c.mil == null or not c.mil.sol.has(u):
		return 0
	var r: Array = c.mil.sol[u]
	return B.train_permille(r[R_T0], r[R_GRAD], now)

# --- Save and hash -----------------------------------------------------------------------------------------

## {"s": [[u, cls, barracks, t0, grad, agent], ...] ascending u, "sq": [melee, ranged, medic]}; {} when empty.
func to_dict() -> Dictionary:
	if sol.is_empty():
		return {}
	var s: Array = []
	for u in ids():
		var r: Array = sol[u]
		s.append([u, r[R_CLS], r[R_BAR], r[R_T0], r[R_GRAD], (r[R_AGENT] as Dictionary).duplicate(true)])
	return {"s": s, "sq": [sq[0], sq[1], sq[2]]}

func from_dict(d: Dictionary) -> void:
	sol = {}
	sq = [-1, -1, -1]
	var q = d.get("sq", [])
	for i in mini(3, (q as Array).size() if q is Array else 0):
		sq[i] = int(q[i])
	for e in d.get("s", []):
		sol[int(e[0])] = [int(e[1]), int(e[2]), int(e[3]), int(e[4]), _ints(e[5])]
	_refresh_grad()

## The colony's mil from a save dict: null when absent or empty (old saves, unused colonies).
static func load_from(d) -> Variant:
	if not d is Dictionary or (d as Dictionary).is_empty():
		return null
	var m = load(SELF_PATH).new()
	m.from_dict(d)
	return null if m.is_empty() else m

## Packed hash words: empty when unused; else n, sq x3, then per soldier (ascending u) u, cls, barracks, t0,
## grad, agent id, agent x, agent y.
func canonical() -> PackedInt32Array:
	var out := PackedInt32Array()
	if sol.is_empty():
		return out
	out.append(sol.size())
	for v in sq:
		out.append(int(v))
	for u in ids():
		var r: Array = sol[u]
		var a: Dictionary = r[R_AGENT]
		for v in [u, r[R_CLS], r[R_BAR], r[R_T0], r[R_GRAD], int(a.id), int(a.x), int(a.y)]:
			out.append(int(v))
	return out

static func _ints(v):
	match typeof(v):
		TYPE_FLOAT:
			return int(v)
		TYPE_ARRAY:
			var out: Array = []
			for e in v:
				out.append(_ints(e))
			return out
		TYPE_DICTIONARY:
			var out := {}
			for k in v:
				out[k] = _ints(v[k])
			return out
	return v
