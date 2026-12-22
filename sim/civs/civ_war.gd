extends RefCounted
## sim/civs/civ_war.gd (lane war-l1): a civ the player has angered arms real people, says so a day ahead, walks to the
## player's town, takes goods and goes home. One host per civ, two on the way to any one player.
##
## Rules it never breaks: no soldier leaves home less than one DAY after the player was told, for every trip; Peaceful
## sends nobody; an offline, new or shielded colony is left alone; soldiers are adults of the civ (CivLife `away` while
## they are out), the dead are gone for good; nobody walks over water.
##
## Lockstep: integers only, no dice, civs and players ascending. Work happens on tick % 30 while a row exists, else on
## tick % 300 once a player has dealt with a civ (sim.gd _civ_war_due). No row = not saved, not hashed.
##
## READ API (names, arguments and result keys are frozen; other lanes build on them):
##   host_info(cid) -> {} (nothing going on) or {civ, pid, state, aim, soldiers, kinds, out, lost, loot, since, muster,
##       launch, arrive, from, target, edge, squads, weary}
##   hosts_for(pid) -> [host_info, ...] of the hosts arming, marching, here or walking back out, civ ascending
##   strength_of(cid) -> {civ, adults, soldiers, march, home, away, tech, kinds}
##   on_peace(cid, pid) -> void: the war is over; the host stands down or turns back within 30 ticks

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Raids = preload("res://sim/army/raids.gd")
const Trade = preload("res://sim/trade.gd")
const Diplo = preload("res://sim/civs/diplo.gd")

const DAY := Defs.DAY_TICKS
const PASS_TICKS := 30          # rows are looked at this often
const SCAN_TICKS := 300         # new quarrels are looked for this often

## WAIT = at war, at home (busy player, shield, too weak); REST = back home, not again for REST_DAYS.
enum St { WAIT, MUSTER, MARCH, HERE, LEAVE, HOME, REST }
enum Aim { DEMAND, RAID }

const SHARE_BP := [600, 800, 1000, 1200, 1500]   # of the adults, by tech 0..4 (at full stability; 0 stability = half)
const MARCH_NUM := 2            # two thirds may march, one third always guards home
const MARCH_DEN := 3
const HOST_CAP := [0, 30, 60]   # by difficulty: Peaceful, Chill, Hard
const HOST_MIN := 4             # fewer than this stay home
const ARM_GOODS := 2            # goods that arm one soldier (they come back with him)
const PEOPLE_MIN := 40          # a civ this small sends nobody
const REACH_TILES := 2600
const HOSTS_PER_PLAYER := 2
const REST_DAYS := 3
const TRIBUTE_DAYS := 5
## What marches, by tech: [unit, percent]; the first takes what rounding leaves. Guns wait for the siege lane.
const TROOPS := [
	[["militia", 70], ["axeman", 30]],
	[["guard", 50], ["axeman", 20], ["archer", 30]],
	[["swordsman", 45], ["crossbowman", 30], ["rider", 15], ["medic", 10]],
	[["rifleman", 60], ["dragoon", 30], ["medic", 10]],
	[["rifler", 70], ["grenadier", 20], ["medic", 10]],
]
## A row, in this order (canonical and save). kinds = [unit kind index, n, ...] alive with the host; loot = [res, n, ...].
const K_INT := ["cid", "pid", "state", "since", "muster_tick", "launch_tick", "arrive_tick", "aim", "soldiers", "out",
	"lost", "weary", "peace", "paper", "fx", "fy", "tx", "ty", "ex", "ey"]
const K_ARR := ["kinds", "loot", "squads"]

var rows := {}              # civ id -> row (Dictionary of K_INT and K_ARR)
var civs = null             # sim.civs, bound with every new world and load (never saved)
var difficulty := 1         # the world's, refreshed every pass (never saved)

func bind(p_civs, p_difficulty: int) -> void:
	civs = p_civs
	difficulty = p_difficulty

# --- Read API ----------------------------------------------------------------------------------

func host_info(cid: int) -> Dictionary:
	if not rows.has(cid):
		return {}
	var r: Dictionary = rows[cid]
	var kinds := {}
	for i in range(0, r.kinds.size(), 2):
		kinds[String(AD.UNITS[int(r.kinds[i])].id)] = int(r.kinds[i + 1])
	var loot := {}
	for i in range(0, r.loot.size(), 2):
		loot[int(r.loot[i])] = int(r.loot[i + 1])
	return {"civ": cid, "pid": int(r.pid), "state": int(r.state), "aim": int(r.aim), "soldiers": int(r.soldiers),
		"kinds": kinds, "out": int(r.out), "lost": int(r.lost), "loot": loot, "since": int(r.since),
		"muster": int(r.muster_tick), "launch": int(r.launch_tick), "arrive": int(r.arrive_tick),
		"from": [int(r.fx), int(r.fy)], "target": [int(r.tx), int(r.ty)], "edge": [int(r.ex), int(r.ey)],
		"squads": r.squads.duplicate(), "weary": int(r.weary)}

func hosts_for(pid: int) -> Array:
	var out: Array = []
	for cid in _cids():
		if int(rows[cid].pid) == pid and _busy(rows[cid]):
			out.append(host_info(cid))
	return out

func strength_of(cid: int) -> Dictionary:
	var out := {"civ": cid, "adults": 0, "soldiers": 0, "march": 0, "home": 0, "away": 0, "tech": 0, "kinds": {}}
	var c = _cs(cid)
	if c == null or not c.alive:
		return out
	var adults: int = (c.ad + c.away) / 1000
	var away: int = c.away / 1000
	var n: int = adults * int(SHARE_BP[clampi(c.tech, 0, 4)]) / 10000 * (500 + c.stab * 10 / 2) / 1000
	n = maxi(away, mini(n, away + c.goods / (1000 * ARM_GOODS)))
	var march: int = mini(n * MARCH_NUM / MARCH_DEN, int(HOST_CAP[clampi(difficulty, 0, 2)]))
	if march < HOST_MIN:
		march = 0
	out.adults = adults
	out.soldiers = n
	out.march = march
	out.home = n - away
	out.away = away
	out.tech = int(c.tech)
	var ks := _kinds(c.tech, march)
	for i in range(0, ks.size(), 2):
		out.kinds[String(AD.UNITS[int(ks[i])].id)] = int(ks[i + 1])
	return out

func on_peace(cid: int, pid: int) -> void:
	if rows.has(cid) and int(rows[cid].pid) == pid:
		rows[cid].peace = 1

# --- Small helpers -----------------------------------------------------------------------------

func has_state() -> bool:
	return not rows.is_empty()

func _cids() -> Array:
	var ks: Array = rows.keys()
	ks.sort()
	return ks

func _cs(cid: int):
	if civs == null or civs.life == null or not civs.life.civ.has(cid):
		return null
	return civs.life.civ[cid]

## A host that takes one of the player's two places.
static func _busy(r: Dictionary) -> bool:
	return int(r.state) >= St.MUSTER and int(r.state) <= St.LEAVE

static func _dist(ax: int, ay: int, bx: int, by: int) -> int:
	return maxi(absi(Defs.wrap_dx(ax, bx)), absi(ay - by))

## n soldiers of a tech as [kind index, n, ...], kind indices ascending.
static func _kinds(tech: int, n: int) -> Array:
	if n <= 0:
		return []
	var by := {}
	var left := n
	var t: Array = TROOPS[clampi(tech, 0, TROOPS.size() - 1)]
	for i in range(1, t.size()):
		var k: int = n * int(t[i][1]) / 100
		by[AD.kind_index(t[i][0])] = k
		left -= k
	by[AD.kind_index(t[0][0])] = left
	var ks: Array = by.keys()
	ks.sort()
	var out: Array = []
	for k in ks:
		if int(by[k]) > 0:
			out.append_array([k, int(by[k])])
	return out

# --- Save / hash -------------------------------------------------------------------------------

func canonical() -> Array:
	var a: Array = ["civ_war", rows.size()]
	for cid in _cids():
		for k in K_INT:
			a.append(int(rows[cid][k]))
		for k in K_ARR:
			a.append((rows[cid][k] as Array).size())
			a.append_array(rows[cid][k])
	return a

func to_dict() -> Dictionary:
	var out: Array = []
	for cid in _cids():
		out.append(rows[cid].duplicate(true))
	return {"rows": out}

func from_dict(d: Dictionary) -> void:
	rows = {}
	for o in d.get("rows", []):
		if typeof(o) != TYPE_DICTIONARY:
			continue
		var r := {}
		for k in K_INT:
			r[k] = int(o.get(k, 0))
		for k in K_ARR:
			var a: Array = []
			for v in o.get(k, []):
				a.append(int(v))
			r[k] = a
		if _cs(int(r.cid)) != null:
			rows[int(r.cid)] = r
