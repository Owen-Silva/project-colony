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
##   busy_with(cid, pid) -> bool: soldiers of the civ are arming, marching, here or leaving, against this player
##   on_peace(cid, pid) -> void: the war is over; the host stands down or turns back within 30 ticks

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Raids = preload("res://sim/army/raids.gd")
const Trade = preload("res://sim/trade.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const Hauling = preload("res://sim/hauling.gd")
const CivSiege = preload("res://sim/civs/civ_siege.gd")   # war-l5: outposts taken, buildings broken
const Landing = preload("res://sim/civs/civ_landing.gd")

const DAY := Defs.DAY_TICKS
const PASS_TICKS := 30          # rows are looked at this often
const SCAN_TICKS := 300         # new quarrels are looked for this often

## WAIT = at war, at home (busy player, shield, too weak); REST = back home, not again for REST_DAYS.
enum St { WAIT, MUSTER, MARCH, HERE, LEAVE, HOME, REST }
enum Aim { DEMAND, RAID, OUTPOST, SIEGE, RETAKE }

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
const WEARY_DAY := 4             # how much a day at war tires a civ (every dead soldier: 1)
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
var tolls := {}             # civ id * 8 + pid -> [weary, out, lost] of its war with a player the row does not name now
							#   (saved and hashed only when there is one; never without a row of that civ)
var siege := CivSiege.new()   # what hosts do besides robbing, and the outposts civs hold (war-l5)
var civs = null             # sim.civs, bound with every new world and load (never saved)
var difficulty := 1         # the world's, refreshed every pass (never saved)
var sea := Landing.new()    # war-l7: hosts that come by sea (saved as "sea", only while it has rows)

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
	var h := {"civ": cid, "pid": int(r.pid), "state": int(r.state), "aim": int(r.aim), "soldiers": int(r.soldiers),
		"kinds": kinds, "out": int(r.out), "lost": int(r.lost), "loot": loot, "since": int(r.since),
		"muster": int(r.muster_tick), "launch": int(r.launch_tick), "arrive": int(r.arrive_tick),
		"from": [int(r.fx), int(r.fy)], "target": [int(r.tx), int(r.ty)], "edge": [int(r.ex), int(r.ey)],
		"squads": r.squads.duplicate(), "weary": int(r.weary)}
	if sea.has(cid):
		h["sea"] = sea.info(cid)   # war-l7: this key is there only for a host that comes by sea
	return h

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

## Its soldiers are arming against this player, on the road to him, at his town or walking out of it.
func busy_with(cid: int, pid: int) -> bool:
	return rows.has(cid) and int(rows[cid].pid) == pid and _busy(rows[cid])

## Can it start a new host by tick `until`? (Nobody is out and its rest is over by then.)
func may_arm(cid: int, until: int) -> bool:
	if not rows.has(cid):
		return true
	var st := int(rows[cid].state)
	return st == St.WAIT or st == St.REST and int(rows[cid].since) + REST_DAYS * DAY <= until

## The open paper of a civ that arms its soldiers against this player: signed before they leave (host_info().launch),
## they stay home. {} = there is none.
func demand_of(sim, cid: int, pid: int) -> Dictionary:
	if sim.diplo == null or not rows.has(cid) or int(rows[cid].pid) != pid or int(rows[cid].state) != St.MUSTER:
		return {}
	var d: Dictionary = sim.diplo.paper(int(rows[cid].paper))
	return d if String(d.get("state", "")) == "offered" else {}

## One more day at war with this player (diplo.gd, once a civ day): it tires them. Returns how tired they are now.
func war_day(cid: int, pid: int) -> int:
	if not rows.has(cid):
		return 0
	if int(rows[cid].pid) == pid:
		rows[cid].weary = int(rows[cid].weary) + WEARY_DAY
	else:
		var key := cid * 8 + pid
		if not tolls.has(key):
			tolls[key] = [0, 0, 0]
		tolls[key][0] = int(tolls[key][0]) + WEARY_DAY
	return int(toll(cid, pid)[0])

## What its war with this one player has cost the civ: [how tired it is, soldiers of the last host, how many of them fell].
func toll(cid: int, pid: int) -> Array:
	if rows.has(cid) and int(rows[cid].pid) == pid:
		return [int(rows[cid].weary), int(rows[cid].out), int(rows[cid].lost)]
	return (tolls.get(cid * 8 + pid, [0, 0, 0]) as Array).duplicate()

## The row turns to another player: each war keeps its own count.
func _turn_to(sim, r: Dictionary, pid: int) -> void:
	var cid := int(r.cid)
	var was := int(r.pid)
	if was == pid:
		return
	var old := toll(cid, was)
	var new := toll(cid, pid)
	tolls.erase(cid * 8 + pid)
	if _anger(sim, cid, was) > 0 and old != [0, 0, 0]:
		tolls[cid * 8 + was] = old
	r.pid = pid
	r.weary = new[0]
	r.out = new[1]
	r.lost = new[2]

## Quarrels that are over leave nothing behind (all: the civ has no row any more).
func _clear_tolls(sim, cid: int, all: bool) -> void:
	for pid in 8:
		if all or _anger(sim, cid, pid) == 0:
			tolls.erase(cid * 8 + pid)
			siege.forgive(cid, pid)

func on_peace(cid: int, pid: int) -> void:
	if rows.has(cid) and int(rows[cid].pid) == pid:
		rows[cid].peace = 1

# --- Small helpers -----------------------------------------------------------------------------

func has_state() -> bool:
	return not rows.is_empty() or siege.has_state()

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

# --- What a civ thinks of a player --------------------------------------------------------------

## 0 = no quarrel, 1 = it has warned the player, 2 = war.
static func _anger(sim, cid: int, pid: int) -> int:
	if sim.diplo == null:
		return 0
	var w = sim.diplo.rows.get(cid * 8 + pid)
	if w == null:
		return 0
	return 2 if int(w[Diplo.WAR]) == 1 else (1 if int(w[Diplo.WARN]) != 0 else 0)

static func _colony(sim, pid: int):
	var pl = sim.player(pid)
	return pl.colony if pl != null else null

## Near enough, and on the same land or far enough along to sail (civ_landing.gd).
func _reachable(sim, cid: int, pid: int) -> bool:
	var col = _colony(sim, pid)
	var c = _cs(cid)
	if col == null or c == null or _dist(c.x, c.y, col.home.x, col.home.y) > REACH_TILES:
		return false
	var g = sim.world.gen
	if g.gen_ver < 2:
		return true
	var l: int = g.land_label(col.home.x, col.home.y)
	var m: int = g.land_label(posmod(c.x, Defs.WORLD_W), c.y)
	return l >= 0 and (m == l or Landing.by_sea(c.tech, l, m))

## For a new attack: the player is in the game, on this planet or another, and no shield (new colony, offline, coming
## back) covers the town.
static func _open(sim, pid: int) -> bool:
	return _colony(sim, pid) != null and sim.online(pid) and not sim.raids.colony_shielded(pid, sim.tick)

## For a host that marches or is there already (away-fix 10): only the shield itself sends it home. A player who drops out
## is still in it until his five minutes are over, or pulling the plug would end any siege.
static func _on(sim, pid: int) -> bool:
	return _colony(sim, pid) != null and not sim.raids.colony_shielded(pid, sim.tick)

## Bandits came less than a day ago: one trouble at a time.
static func _raided(sim, pid: int) -> bool:
	return sim.tick < sim.raids.colony_field(pid, Raids.K_LAST_RAID) + DAY

static func _hungry(c) -> bool:
	return c.short > 0 or c.food < c.need

## How many would march on this player now (0 = none).
func _host_size(sim, cid: int, pid: int) -> int:
	var c = _cs(cid)
	if difficulty <= 0 or _hungry(c) or c.ch + c.ad + c.el < PEOPLE_MIN * 1000:
		return 0
	if not _open(sim, pid) or _raided(sim, pid) or not sim.player(pid).trade.is_met(cid):
		return 0
	var n := 0
	for k in rows:   # (a count: the order does not matter)
		if int(rows[k].pid) == pid and _busy(rows[k]):
			n += 1
	if n >= HOSTS_PER_PLAYER:
		return 0
	var st := strength_of(cid)
	n = mini(int(st.march), int(st.home)) * sim.raids.colony_mod_bp(pid, sim.tick) / 10000
	return n if n >= HOST_MIN else 0

## Where the host steps onto the map: APPROACH_TILES out on its side of the town, nearer if that is water or other land.
func _edge(sim, cid: int, pid: int) -> Vector2i:
	return _edge_to(sim, cid, _colony(sim, pid).home)

func _edge_to(sim, cid: int, h: Vector2i) -> Vector2i:
	var c = _cs(cid)
	var d := maxi(1, _dist(c.x, c.y, h.x, h.y))
	var g = sim.world.gen
	var r: int = mini(Raids.APPROACH_TILES, d)
	while r >= 20 or r == d:
		var at: Vector2i = sim._raid_spawn_tile(posmod(h.x + Defs.wrap_dx(c.x, h.x) * r / d, Defs.WORLD_W), h.y + (c.y - h.y) * r / d)
		if sim.world.passable(at.x, at.y) and (g.gen_ver < 2 or g.land_label(at.x, at.y) == g.land_label(h.x, h.y)):
			return at
		r -= 8
	return Vector2i(-1, -1)

func _tell(sim, r: Dictionary, text: String) -> void:
	sim.diplo._tell(sim, int(r.cid), int(r.pid), CivSiege.words(sim, r, text))   # (only to a player who has met them)

func _name(sim, r: Dictionary) -> String:
	return Trade.civ_name(sim, int(r.cid))

# --- Time --------------------------------------------------------------------------------------

func due(sim) -> bool:
	return sim.tick % PASS_TICKS == 0 and (has_state() or (sim.diplo != null and sim.tick % SCAN_TICKS == 0))

func step(sim) -> void:
	difficulty = sim.difficulty
	for cid in _cids():
		_row_step(sim, rows[cid], sim.tick)
	if siege.has_state():
		siege.step(sim, self)
	if sim.tick % SCAN_TICKS == 0 and sim.diplo != null:
		_scan(sim, sim.tick)

## Civs at home with a quarrel: arm against the next player in turn that can be marched on, or wait.
## By sea (war-l7) it stays with one player until it has found a beach or knows there is none, as long as that player can
## be marched on at all; and of the civs that want to look one does, the one that has waited longest.
func _scan(sim, t: int) -> void:
	var np: int = sim.players.size()
	var sail: Array = []
	for cid in civs.life.ids:
		var r = rows.get(cid)
		if r != null and int(r.state) != St.WAIT:
			continue
		var foe := -1
		var go := -1
		var n := 0
		if difficulty > 0 and _cs(cid).alive:
			var turn := 0 if r == null else (int(r.pid) if sea.seeking(cid, int(r.pid)) else int(r.pid) + 1)
			for i in np:
				var pid: int = (turn + i) % np
				if _anger(sim, cid, pid) == 0 or not _reachable(sim, cid, pid):
					continue
				if foe < 0 or (r != null and pid == int(r.pid)):
					foe = pid
				if go < 0:
					n = _host_size(sim, cid, pid)
					if n > 0:
						go = pid
		_clear_tolls(sim, cid, foe < 0)
		if foe < 0:
			rows.erase(cid)
			sea.rows.erase(cid)
			continue
		if r == null:
			r = {}
			for k in K_INT:
				r[k] = 0
			for k in K_ARR:
				r[k] = []
			r.cid = cid
			r.pid = foe
			r.since = t
			rows[cid] = r
		_turn_to(sim, r, foe)
		if go >= 0:
			_turn_to(sim, r, go)
			if Landing.sails(sim, _cs(cid), _colony(sim, go).home):
				sail.append(cid)
			else:
				_muster(sim, r, n, t)
	for cid in sea.in_turn(sail, rows):
		var n := _host_size(sim, cid, int(rows[cid].pid))   # (again: the hosts on foot may have taken the places)
		if n > 0:
			_muster(sim, rows[cid], n, t)
			break

func _muster(sim, r: Dictionary, n: int, t: int) -> void:
	var cid := int(r.cid)
	var c = _cs(cid)
	var h: Vector2i = _colony(sim, int(r.pid)).home
	var e := sea.landing(sim, r, c, h, t) if Landing.sails(sim, c, h) else _edge(sim, cid, int(r.pid))
	if e.x == -2:
		return              # still looking for a beach: it waits for the next scan
	r.since = t
	r.peace = 0
	if e.x < 0:
		r.state = St.REST   # no way in: look again later
		return
	n = civs.life.soldiers_out(cid, n, ARM_GOODS)
	r.state = St.MUSTER
	r.aim = Aim.DEMAND         # (a host by sea has only these two aims: never one that needs it to stay, OUTPOST or SIEGE)
	r.muster_tick = t
	r.launch_tick = t + DAY
	r.arrive_tick = t + DAY + _way(cid, c, h)
	r.soldiers = n
	r.out = n
	r.lost = 0
	r.kinds = _kinds(c.tech, n)
	r.loot = []
	r.squads = []
	r.fx = c.x
	r.fy = c.y
	r.tx = h.x
	r.ty = h.y
	r.ex = e.x
	r.ey = e.y
	if sea.has(cid):
		_tell(sim, r, "%s is arming %d soldiers. They come by sea and leave in one game day unless you make it right. They mean to land %s." % [
			_name(sim, r), n, sea.where(cid, h)])
	else:
		siege.choose(sim, self, r)   # (never asked for a host by sea)
		_tell(sim, r, "%s is arming %d soldiers. They march in one game day unless you make it right." % [_name(sim, r), n])
		siege.warn(sim, r)
	_demand(sim, r, t)

static func _walk(c, h: Vector2i) -> int:
	return maxi(1, _dist(c.x, c.y, h.x, h.y) - Raids.APPROACH_TILES) * Raids.MARCH_TICKS_PER_TILE

## Ticks from the civ's town to the edge of the colony, on foot or by sea.
func _way(cid: int, c, h: Vector2i) -> int:
	return sea.trip(cid) if sea.has(cid) else _walk(c, h)

## "Pay this, or we march": a paper like any other, open until they leave. Signing it is peace.
func _demand(sim, r: Dictionary, t: int) -> void:
	var dip = sim.diplo
	r.paper = 0
	if not dip.open_paper(int(r.cid), int(r.pid)).is_empty():
		return
	var stock = _colony(sim, int(r.pid)).stock
	var best := -1
	var have := 0
	for i in Diplo.PAY.size():
		var s := int(stock[Diplo._res([Diplo.TRIBUTE, 0, 1, i])])
		if s > have:
			have = s
			best = i
	var ts: Array = [[Diplo.PEACE, 0, 0, -1]]
	if best >= 0:
		ts.append([Diplo.TRIBUTE, 0, clampi(mini(int(r.soldiers) / 2, have / TRIBUTE_DAYS), 1, Diplo.TRIBUTE_MAX), best])
	var d: Dictionary = dip._write(int(r.cid), int(r.pid), 1, "offered", t, int(r.launch_tick), ts, TRIBUTE_DAYS, 0, "", {})
	r.paper = int(d.id)
	_tell(sim, r, ("%s demands: %s. Sign it before their soldiers leave by sea and they stay home." if sea.has(int(r.cid)) else
		"%s demands: %s. Sign it before their soldiers leave and they stay home.") % [_name(sim, r), dip.terms_text(sim, d)])
	dip._after(sim, t)

func _row_step(sim, r: Dictionary, t: int) -> void:
	var cid := int(r.cid)
	var pid := int(r.pid)
	var st := int(r.state)
	var c = _cs(cid)
	if c == null or not c.alive:   # (a fallen civ has no `away` left: its soldiers scatter)
		var at := Vector2i(int(r.tx), int(r.ty))
		for u in _units(sim, r):
			at = sea.dry_spot(cid, Vector2i(sim.army.x[u] / AD.SUB, sim.army.y[u] / AD.SUB))
			break
		_remove(sim, r)
		if st == St.HERE or st == St.LEAVE:
			_leave_loot(sim, r, at)
		elif st == St.REST and not r.loot.is_empty() and int(r.lost) >= int(r.out):
			_lying_loot(sim, r, true)
		if st >= St.MUSTER and st <= St.HOME and sim.diplo != null:
			_tell(sim, r, "%s has fallen. Its soldiers have no home to go back to and scattered." % _name(sim, r))
		_clear_tolls(sim, cid, true)
		rows.erase(cid)
		sea.rows.erase(cid)
		return
	if st == St.WAIT:
		return
	if st == St.REST:
		var rested: bool = t >= int(r.since) + REST_DAYS * DAY
		if not r.loot.is_empty() and int(r.lost) >= int(r.out):
			_lying_loot(sim, r, rested)
		if rested:
			r.state = St.WAIT
			r.since = t
		return
	if st == St.HOME:
		if t >= int(r.arrive_tick):
			_home(sim, r, t)
		return
	var over: bool = int(r.peace) == 1 or _anger(sim, cid, pid) == 0 or difficulty <= 0
	match st:
		St.MUSTER: _step_muster(sim, r, c, over, t)
		St.MARCH: _step_march(sim, r, c, over, t)
		St.HERE, St.LEAVE: _step_here(sim, r, c, over, t)

func _step_muster(sim, r: Dictionary, c, over: bool, t: int) -> void:
	var pid := int(r.pid)
	if over:
		_stand_down(r, t)
		_tell(sim, r, "The soldiers of %s went back to work. Nobody marches." % _name(sim, r))
		return
	if _raided(sim, pid):
		_put_off(sim, r, sim.raids.colony_field(pid, Raids.K_LAST_RAID) + DAY, t)
	if int(r.paper) == 0 and t < int(r.launch_tick):   # another paper lay on the desk: ask as soon as it is off it
		_demand(sim, r, t)
	if t < int(r.launch_tick) or _anger(sim, int(r.cid), pid) < 2:
		return
	if _hungry(c) or not _open(sim, pid):
		_stand_down(r, t)
		if _hungry(c):
			_tell(sim, r, "%s is too short of food to march. Its soldiers went back to work." % _name(sim, r))
		return
	var h := siege.launch(sim, self, r)   # his home, or the outpost they come for (sets the aim)
	r.state = St.MARCH
	r.since = t
	r.launch_tick = t
	r.arrive_tick = t + _way(int(r.cid), c, h)
	r.tx = h.x
	r.ty = h.y
	if sea.has(int(r.cid)):
		_tell(sim, r, "%d soldiers of %s have set out by sea. They reach your coast in about %s and mean to land %s." % [int(r.soldiers),
			_name(sim, r), _march_time(int(r.arrive_tick) - t), sea.where(int(r.cid), h)])
		return
	_tell(sim, r, "%d soldiers of %s have set out for your colony. They arrive in about %s." % [int(r.soldiers),
		_name(sim, r), _march_time(int(r.arrive_tick) - t)])

static func _march_time(ticks: int) -> String:
	var hours := maxi(1, (ticks * 24 + DAY - 1) / DAY)
	return "1 game hour" if hours == 1 else "%d game hours" % hours

## Bandits came first: the soldiers wait until `launch`, and the demand stays open just as long.
func _put_off(sim, r: Dictionary, launch: int, t: int) -> void:
	if launch <= int(r.launch_tick):
		return
	r.arrive_tick = int(r.arrive_tick) + launch - int(r.launch_tick)
	r.launch_tick = launch
	var d: Dictionary = sim.diplo.paper(int(r.paper))
	if d.is_empty():
		return
	if String(d.state) == "offered":
		d.at = launch
		sim.diplo._after(sim, t)
	elif String(d.state) == "lapsed":                                  # (it ran out a moment before the bandits were seen)
		_demand(sim, r, t)

## Nobody left: everyone back to work with his arms.
func _stand_down(r: Dictionary, t: int) -> void:
	civs.life.soldiers_back(int(r.cid), int(r.soldiers), ARM_GOODS)
	r.state = St.WAIT
	r.since = t
	r.soldiers = 0
	r.kinds = []
	sea.rows.erase(int(r.cid))

func _step_march(sim, r: Dictionary, c, over: bool, t: int) -> void:
	var why := ""
	if over:
		why = "The soldiers of %s have turned back: the quarrel is over."
	elif c.short > 0:
		why = "The soldiers of %s have turned back: their people are going hungry."
	elif t >= int(r.arrive_tick):
		if _on(sim, int(r.pid)):
			_arrive(sim, r, t)
			return
		why = "The soldiers of %s have turned back."
	if why != "":
		_tell(sim, r, why % _name(sim, r))
		_go_home(r, t, t - int(r.since))

func _go_home(r: Dictionary, t: int, walk: int) -> void:
	r.state = St.HOME
	r.since = t
	r.arrive_tick = t + maxi(1, walk)
	r.squads = []

# --- At the colony ------------------------------------------------------------------------------

func _arrive(sim, r: Dictionary, t: int) -> void:
	var army = sim.army
	var fac := AD.Faction.CIV_FIRST + int(r.cid)
	var by_sea: bool = sea.has(int(r.cid))
	var at: Vector2i = sea.start(int(r.cid)) if by_sea else sim._raid_spawn_tile(int(r.ex), int(r.ey))
	var sq := -1
	var k := 0
	var here := 0
	var kinds: Array = []
	for i in range(0, r.kinds.size(), 2):
		var got := 0
		for j in int(r.kinds[i + 1]):
			if sq < 0 or army.squads.size(sq) >= AD.SQUAD_MAX:
				sq = army.squads.create(fac)
				army.squads.stance[sq] = AD.Stance.AGGRESSIVE
				r.squads.append(sq)
			var tx := posmod(at.x + k % 8, Defs.WORLD_W)
			var ty := at.y + (k / 8) % 8
			if ty < 0 or ty >= Defs.WORLD_H or not sim.world.passable(tx, ty):
				tx = at.x
				ty = at.y
			var u: int = army.spawn(int(r.kinds[i]), fac, tx * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq)
			if u >= 0:
				army.ammomax[u] = 0   # like raiders: no supply line, never out of ammo
				got += 1
			k += 1
		if got > 0:
			kinds.append_array([int(r.kinds[i]), got])
		here += got
	if by_sea:                   # into the craft before anything else looks at them
		kinds = sea.embark(sim, r, t)
		here = 0
		for i in range(1, kinds.size(), 2):
			here += int(kinds[i])
	if here < int(r.soldiers):   # (no room for more unit rows: the rest turn back at once)
		civs.life.soldiers_back(int(r.cid), int(r.soldiers) - here, ARM_GOODS)
	r.soldiers = here
	r.out = here
	r.kinds = kinds
	if here == 0:
		_rest(r, t)
		return
	r.state = St.HERE
	r.since = t
	r.arrive_tick = t
	if not by_sea:
		_orders(sim, r, AD.Op.MOVE, int(r.tx), int(r.ty))
	var pl = sim.player(int(r.pid))
	if pl.families != null:
		pl.families.note_raid(t)
	if by_sea:
		_tell(sim, r, "Landing craft of %s are off your coast with %d soldiers. They make for a beach %s." % [_name(sim, r), here,
			sea.where(int(r.cid), Vector2i(int(r.tx), int(r.ty)))])
		return
	_tell(sim, r, "Soldiers of %s are at your colony (%d of them)." % [_name(sim, r), here])

## The hosts at a player whose shield is up do him no harm (sim._calm_sync, before every army tick).
func calm(sim) -> void:
	for cid in rows:   # (marks in a table: the order does not matter)
		var r: Dictionary = rows[cid]
		if (int(r.state) != St.HERE and int(r.state) != St.LEAVE) or not sim.raids.colony_shielded(int(r.pid), sim.tick):
			continue
		var fac := AD.Faction.CIV_FIRST + int(cid)
		var garr: Dictionary = sim.town_fight.squads_of(int(cid))
		for sq in r.squads + (sea.rows[cid].craft if sea.rows.has(cid) else []):
			if not garr.has(int(sq)) and sim.army.squads.is_live(sq) and sim.army.squads.faction[sq] == fac:
				sim._calm_add(int(sq), fac, int(r.pid))

## (The number of a squad that died out can be a town's garrison by now: that one is not the host's.)
func _orders(sim, r: Dictionary, op: int, x: int, y: int) -> void:
	var garr: Dictionary = sim.town_fight.squads_of(int(r.cid))
	for sq in r.squads:
		if not garr.has(int(sq)) and sim.army.squads.is_live(sq) and sim.army.squads.faction[sq] == AD.Faction.CIV_FIRST + int(r.cid):
			sim.army.set_order(sq, op, x, y)

## The host's soldiers, ids ascending (a civ has one host, so its faction is the host, less the garrisons of its
## towns: town_fight.gd counts those). Landing craft are not soldiers.
func _units(sim, r: Dictionary) -> PackedInt32Array:
	var out := PackedInt32Array()
	var army = sim.army
	var fac := AD.Faction.CIV_FIRST + int(r.cid)
	var garr: Dictionary = sim.town_fight.squads_of(int(r.cid))
	for u in army.n:
		if army.faction[u] == fac and army.state[u] != AD.St.FREE and army.mover[u] != AD.Mover.SHIP \
				and not garr.has(army.squad[u]):
			out.append(u)
	return out

func _remove(sim, r: Dictionary) -> void:
	for u in _units(sim, r):
		sim.army.kill(u)
	sea.drop_craft(sim, int(r.cid))
	r.squads = []

## Settle the dead since the last pass: they leave the civ for good (counted here, never inside the army tick).
func _settle(r: Dictionary, by: Dictionary, alive: int) -> void:
	var dead := int(r.soldiers) - alive
	if dead <= 0:
		return
	civs.life.soldiers_dead(int(r.cid), dead)
	r.lost = int(r.lost) + dead
	r.weary = int(r.weary) + dead
	r.soldiers = alive
	var ks: Array = by.keys()
	ks.sort()
	r.kinds = []
	for k in ks:
		r.kinds.append_array([k, by[k]])

func _step_here(sim, r: Dictionary, c, over: bool, t: int) -> void:
	var army = sim.army
	var pid := int(r.pid)
	var by := {}
	var standing := 0
	var alive := 0
	var lead := -1
	var up := {}
	for u in _units(sim, r):
		alive += 1
		by[army.kind[u]] = int(by.get(army.kind[u], 0)) + 1
		if army.state[u] != AD.St.DOWNED:
			standing += 1
			up[army.kind[u]] = int(up.get(army.kind[u], 0)) + 1
			if lead < 0:
				lead = u
	_settle(r, by, alive)
	sea.wrecks(sim, r)
	if standing == 0:
		var fell := _fell_at(sim, r)
		_settle(r, {}, 0)
		_remove(sim, r)
		_drop_loot(sim, r, 0, fell)
		siege.leave(sim, r, 0, false)
		_tell(sim, r, "None of the %d soldiers of %s will go home." % [int(r.out), _name(sim, r)])
		_rest(r, t)
		return
	if sea.step(sim, r, up, standing, over, t):
		return
	var lx: int = army.x[lead] / AD.SUB
	var ly: int = army.y[lead] / AD.SUB
	if int(r.state) == St.HERE:
		var shut: bool = not _on(sim, pid)
		var work := int(r.aim) > Aim.RAID
		var near := not work and _dist(lx, ly, int(r.tx), int(r.ty)) <= Raids.LOOT_REACH_TILES
		var ready: bool = work and not over and not shut and siege.here(sim, self, r, Vector2i(lx, ly), standing)
		if not (over or shut or near or ready or c.short > 0 or standing * 2 <= int(r.out) or t >= int(r.since) + Raids.STAY_TICKS):
			return
		var got := 0
		if near and not over and not shut:
			got = _rob(sim, r, standing * Raids.CARRY_PER_UNIT)
		var did: int = siege.leave(sim, r, got, over or shut or c.short > 0)
		r.state = St.LEAVE
		r.since = t
		_orders(sim, r, AD.Op.RETREAT, int(r.ex), int(r.ey))
		if over:
			_tell(sim, r, "The soldiers of %s are going home: the quarrel is over." % _name(sim, r))
		elif got > 0:
			_tell(sim, r, "Soldiers of %s took %d goods and are leaving." % [_name(sim, r), got])
		elif did > 0:
			_tell(sim, r, "The soldiers of %s have done what they came for and are leaving." % _name(sim, r))
		else:
			_tell(sim, r, "The soldiers of %s are leaving with nothing." % _name(sim, r))
		return
	_drop_loot(sim, r, standing * Raids.CARRY_PER_UNIT, Vector2i(lx, ly))
	if _dist(lx, ly, int(r.ex), int(r.ey)) <= 2 or t >= int(r.since) + Raids.LEAVE_TICKS:
		_settle(r, up, standing)   # the wounded left on the field do not come home
		_remove(sim, r)
		_go_home(r, t, _walk(c, Vector2i(int(r.tx), int(r.ty))))

## What _take_split takes, by resource.
class Bag extends RefCounted:
	var got := {}
	func deposit_goods(res: int, n: int) -> int:
		got[res] = int(got.get(res, 0)) + n
		return n

func _rob(sim, r: Dictionary, carry: int) -> int:
	var col = _colony(sim, int(r.pid))
	var total: int = col.stock_total()
	var bag := Bag.new()
	var n: int = sim._take_split(col, mini(total * int(Raids.LOOT_CAP_PCT[clampi(difficulty, 0, 2)]) / 100, carry), total, bag)
	var ks: Array = bag.got.keys()
	ks.sort()
	r.loot = []
	for k in ks:
		r.loot.append_array([k, int(bag.got[k])])
	sim.note_away(int(r.pid), "goods", n, "")
	return n

## Where the last of them lies (the middle of the town when nothing is left of them).
func _fell_at(sim, r: Dictionary) -> Vector2i:
	for u in _units(sim, r):
		return Vector2i(sim.army.x[u] / AD.SUB, sim.army.y[u] / AD.SUB)
	return Vector2i(int(r.tx), int(r.ty))

## Fewer hands carry less: what they can no longer hold is the colony's again. With full stores logs, stone and ore lie
## where they stand, and the rest stays in the bags: the next pass tries again.
func _drop_loot(sim, r: Dictionary, hold: int, at: Vector2i) -> void:
	var sum := 0
	for i in range(0, r.loot.size(), 2):
		sum += int(r.loot[i + 1])
	var left := sum - hold
	if left <= 0:
		return
	var col = _colony(sim, int(r.pid))
	if col == null:
		return
	at = sea.dry_spot(int(r.cid), at)
	var back := 0
	var lie := 0
	var keep: Array = []
	for i in range(0, r.loot.size(), 2):
		var res := int(r.loot[i])
		var k := mini(left, int(r.loot[i + 1]))
		var got: int = col.deposit_goods(res, k) if k > 0 else 0
		back += got
		if got < k and Hauling.GROUND_RES.has(res):
			col.ground.drop(col, res, k - got, at)
			lie += k - got
			got = k
		left -= got
		if int(r.loot[i + 1]) > got:
			keep.append_array([res, int(r.loot[i + 1]) - got])
	r.loot = keep
	if back > 0:
		_tell(sim, r, "Your people got %d stolen goods back." % back)
	if lie > 0:
		_tell(sim, r, "Your stores are full. %d stolen goods lie on the ground where the soldiers dropped them." % lie)
	if hold == 0 and not keep.is_empty() and int(r.state) != St.REST:
		_tell(sim, r, "Your stores are full. %d stolen goods wait in the bags of the fallen. Make room within %d days." % [_sum(keep), REST_DAYS])

static func _sum(goods: Array) -> int:
	var n := 0
	for i in range(0, goods.size(), 2):
		n += int(goods[i + 1])
	return n

## Nobody of the host lives and the stores were full: what lies in the bags comes in as there is room, for REST_DAYS.
func _lying_loot(sim, r: Dictionary, last: bool) -> void:
	_drop_loot(sim, r, 0, Vector2i(int(r.tx), int(r.ty)))
	if last and not r.loot.is_empty():
		_tell(sim, r, "%d stolen goods spoiled in the bags of the fallen. Your stores had no room for them." % _sum(r.loot))
		r.loot = []

## A fallen civ's soldiers let go of all they took: logs, stone and ore lie where they stood, the rest (nothing else can
## lie on the ground) goes back to the stores.
func _leave_loot(sim, r: Dictionary, at: Vector2i) -> void:
	var col = _colony(sim, int(r.pid))
	var n := 0
	var all := _sum(r.loot)
	if col != null:
		for i in range(0, r.loot.size(), 2):
			var res := int(r.loot[i])
			var k := int(r.loot[i + 1])
			if k <= 0:
				continue
			if Hauling.GROUND_RES.has(res):
				col.ground.drop(col, res, k, at)
				n += k
			else:
				n += col.deposit_goods(res, k)
	r.loot = []
	if n > 0:
		_tell(sim, r, "The soldiers of %s left %d stolen goods behind." % [_name(sim, r), n])
	if all > n and col != null:
		_tell(sim, r, "Your stores are full, so the soldiers of %s kept %d stolen goods." % [_name(sim, r), all - n])

func _home(sim, r: Dictionary, t: int) -> void:
	var cid := int(r.cid)
	civs.life.soldiers_back(cid, int(r.soldiers), ARM_GOODS)
	for i in range(0, r.loot.size(), 2):
		var res := int(r.loot[i])
		var pm := Trade.pm_of(res, int(r.loot[i + 1]))
		civs.life.player_trade(cid, pm if int(Trade.COM[res]) == Trade.FOOD else 0, pm if int(Trade.COM[res]) == Trade.GOODS else 0, 0, t)
	_tell(sim, r, "The soldiers of %s are home: %d of %d came back." % [_name(sim, r), int(r.soldiers), int(r.soldiers) + int(r.lost)])
	_rest(r, t)

func _rest(r: Dictionary, t: int) -> void:
	r.state = St.REST
	r.since = t
	r.soldiers = 0
	r.kinds = []
	r.squads = []
	sea.rows.erase(int(r.cid))

## The player starts over (sim.gd _rel_restart): the host leaves the old town at once.
func on_restart(sim, pid: int) -> void:
	siege.on_restart(pid)
	for cid in _cids():
		tolls.erase(cid * 8 + pid)
		var r: Dictionary = rows[cid]
		if int(r.pid) != pid:
			continue
		match int(r.state):
			St.WAIT, St.REST:
				sea.rows.erase(cid)      # (what it knew of the old town's beaches)
				r.loot = []
			St.MUSTER:
				_stand_down(r, sim.tick)
			St.MARCH:
				_go_home(r, sim.tick, sim.tick - int(r.since))
			St.HERE, St.LEAVE:
				var left := _units(sim, r).size()
				if left < int(r.soldiers):
					civs.life.soldiers_dead(cid, int(r.soldiers) - left)
					r.lost = int(r.lost) + int(r.soldiers) - left
					r.soldiers = left
				if left == 0:
					r.loot = []
				_remove(sim, r)
				_go_home(r, sim.tick, _way(cid, _cs(cid), Vector2i(int(r.tx), int(r.ty))))

# --- Save / hash -------------------------------------------------------------------------------

func canonical() -> Array:
	var a: Array = ["civ_war", rows.size()]
	for cid in _cids():
		for k in K_INT:
			a.append(int(rows[cid][k]))
		for k in K_ARR:
			a.append((rows[cid][k] as Array).size())
			a.append_array(rows[cid][k])
	a.append_array(siege.canonical())
	for key in _toll_keys():
		a.append("toll")
		a.append(key)
		a.append_array(tolls[key])
	if not sea.rows.is_empty():
		a.append_array(sea.canonical())
	return a

func _toll_keys() -> Array:
	var ks: Array = tolls.keys()
	ks.sort()
	return ks

func to_dict() -> Dictionary:
	var out: Array = []
	for cid in _cids():
		out.append(rows[cid].duplicate(true))
	var d := {"rows": out}
	if siege.has_state():
		d["siege"] = siege.to_dict()
	if not tolls.is_empty():
		d["tolls"] = _toll_keys().map(func(key): return [key] + tolls[key])
	if not sea.rows.is_empty():
		d["sea"] = sea.to_dict()
	return d

func from_dict(d: Dictionary) -> void:
	siege.from_dict(d.get("siege", {}))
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
	tolls = {}
	for o in d.get("tolls", []):
		if typeof(o) == TYPE_ARRAY and o.size() == 4 and rows.has(int(o[0]) / 8):
			tolls[int(o[0])] = [int(o[1]), int(o[2]), int(o[3])]
	sea.from_dict(d.get("sea", []), rows)
