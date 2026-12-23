extends RefCounted
## A town a player took and keeps (lane war-l6). town_fight.gd owns the fight; this file owns what comes after it:
##  asks   a town fell: for ASK_TICKS the player who took it may KEEP it; if he doesn't answer his soldiers just take
##         the loot (town_fight.gd took it already: keeping puts it back)
##  rows   the towns that are kept. The people, their food and their goods move out of the civ's stores (civ_life.gd) into
##         the row and back again when the town goes home, so nobody is counted twice. The settlement keeps its civ id
##         (its style, its name, whom it goes back to); civs.gd reads the row through `civs.held`.
## Each row runs on its own clock, which stands still while its owner is away or shielded: no tax, no unrest, no rising.
## No dice. Saved and hashed only while there is something in it.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const CivLife = preload("res://sim/civs/civ_life.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const LC = preload("res://sim/civs/life_constants.gd")
const Trade = preload("res://sim/trade.gd")

# --- The numbers, all of them ------------------------------------------------------------------

const DAY := Defs.DAY_TICKS
const PASS_TICKS := 30              # = CivWar.PASS_TICKS
const ASK_TICKS := DAY              # so long he may choose

enum Tax { NONE, LIGHT, FULL }
const TAX_WORDS := ["none", "light", "full"]
const TAX_PCT := [0, 10, 25]        # of what the town makes in a day
const MADE_PCT := 120               # what a town makes in a day, of what it needs itself (food: by season)
const SEASON_MEAN := 95             # the mean of CD.SEASON_FOOD_PCT

const UNREST_START := 600
const UNREST_MAX := 1000
const UNREST_CALM := 200            # under this one soldier is enough
const UNREST_WON := 500             # after a rising that failed
const FEW_SOLDIERS := 60            # what a day does to it
const ENOUGH_SOLDIERS := -40
const NO_FOOD := 80
const NO_TAX := -30
const ADULTS_PER_SOLDIER := 10

const LEAVE_PCT := 10               # of the people go on the first day ...
const LEAVE_PER_HOUSE := 2          # ... and this many more for every house that was broken
const LEAVE_MOST := 40

const RISE_PCT := 15                # of the grown-ups take up arms
const RISE_LOST_TICKS := 1800       # a minute without a soldier of his in the town and it is lost
const RISE_DOWN_TICKS := 600         # so long none of them has the nerve to fight: it is put down
const RISE_MOST_TICKS := DAY        # so long they fight at most; then the people have won
const AGAIN := 2                    # row.warn: he went away while they fought, and that fight is still to come ...
const AGAIN_TICKS := DAY / 4        # ... so long after he is back

const RETAKE_TICKS := 1800          # their soldiers stand in it a minute, and none of his: it is theirs again
const WORTH := 20                   # what a town given back is worth on a paper, in points of standing ...
const WORTH_MOST := 60              # ... and with all their people in it

const LOOT_HIT := 20                # standing with the civ; a quarter of it with everybody else who knows him
const KEEP_HIT := 30
const KEEP_CAPITAL_HIT := 45
const BACK_GAIN := 15
const HEARD_PART := 4

# ch, ad, el, food, goods, peak: as in civ_life.gd CS (x1000). cap: 1 = it was the civ's seat. warn: 1 = he was told that
# they will rise, AGAIN = an owed rising (`clock` counts to it). rise: tick the rising began, 0 = none. lost: how long
# nobody of his was there. tf, tg: tax not yet a whole unit. foe: how long soldiers of its old civ stand in it with none of his.
const K_INT := ["sid", "pid", "civ", "cap", "ch", "ad", "el", "food", "goods", "peak", "tech", "unrest", "tax", "since",
	"clock", "days", "broken", "hungry", "warn", "rise", "lost", "down", "tf", "tg", "told", "foe"]
const K_ARR := ["due", "last"]      # [resource, n, ...]: tax that found no room yet; the tax of the last day
const K_ASK := ["sid", "pid", "civ", "until", "loot", "broken"]

var rows := {}              # settlement id -> row
var asks := {}              # settlement id -> the choice that is open (K_ASK)
var wars := 0               # derived: the risings, bits as in diplo.gd `wars` (sim.gd _rel_sync lays them over the army's tables)
var civs = null             # sim.civs, bound with every new world and load (never saved)

func bind(p_civs) -> void:
	civs = p_civs
	civs.held = rows

# --- Read API (never changes the world) --------------------------------------------------------

func has_state() -> bool:
	return not rows.is_empty() or not asks.is_empty()

func holder(sid: int) -> int:
	return int(rows[sid].pid) if rows.has(sid) else -1

## The towns of a player, ids ascending.
func towns_of(pid: int) -> Array:
	return _sorted(rows).filter(func(s): return int(rows[s].pid) == pid)

func asks_of(pid: int) -> Array:
	return _sorted(asks).filter(func(s): return int(asks[s].pid) == pid)

static func people(r: Dictionary) -> int:
	return (int(r.ch) + int(r.ad) + int(r.el)) / 1000

## Soldiers it takes to keep the town quiet.
static func need_of(r: Dictionary) -> int:
	if int(r.unrest) < UNREST_CALM:
		return 1
	return maxi(1, (int(r.ad) / 1000 + ADULTS_PER_SOLDIER - 1) / ADULTS_PER_SOLDIER)

static func unrest_word(v: int) -> String:
	if v < UNREST_CALM:
		return "calm"
	if v < 500:
		return "uneasy"
	return "angry" if v < 800 else "close to a rising"

## Standing soldiers of the owner in every held town: settlement id -> how many. One look at the army for all of them.
func guards(sim) -> Dictionary:
	var out := {}
	var at := {}   # pid -> [[sid, x, y, r], ...]
	for sid in rows:
		out[sid] = 0
		var pid := int(rows[sid].pid)
		var s: Dictionary = civs.sets[sid]
		if not at.has(pid):
			at[pid] = []
		at[pid].append([sid, int(s.x), int(s.y), int(s.r)])
	if out.is_empty():
		return out
	var army = sim.army
	for u in army.n:
		if not army.is_live(u) or not AD.is_player(army.faction[u]) or army.state[u] == AD.St.DOWNED or army.mover[u] != 0:
			continue
		var l = at.get(AD.faction_pid(army.faction[u]))
		if l == null:
			continue
		for e in l:
			if _dist(army.x[u] / AD.SUB, army.y[u] / AD.SUB, e[1], e[2]) <= e[3]:
				out[e[0]] += 1
	return out

static func _dist(ax: int, ay: int, bx: int, by: int) -> int:
	return maxi(absi(Defs.wrap_dx(ax, bx)), absi(ay - by))

## Is tile h within r tiles of a house of a town player `pid` holds? Measured as for his own buildings (sim.gd
## hero_air_safe). A house that is broken does not count, like one of his own that is not finished.
func air_near(sim, pid: int, h: Vector2i, r: int) -> bool:
	if rows.is_empty() or civs == null:
		return false
	for sid in towns_of(pid):
		var s: Dictionary = civs.sets[sid]
		if _dist(h.x, h.y, int(s.x), int(s.y)) > int(s.r) + 2 * r:
			continue
		for b in civs.layout(sid, sim.tick).buildings:
			var sz: Vector2i = CD.ROLE_SIZE[b[0]]
			if _dist(h.x, h.y, int(b[1]) + sz.x / 2, int(b[2]) + sz.y / 2) <= r + maxi(sz.x, sz.y) / 2 \
					and not sim.town_fight.solid.fell(sid, Defs.tkey(int(b[1]), int(b[2]))):
				return true
	return false

## Everything the panel of a held town shows.
## `men` = guards(sim), for a caller that asks about many towns.
func info(sim, sid: int, men := {}) -> Dictionary:
	if men.is_empty():
		men = guards(sim)
	var r: Dictionary = rows[sid]
	return {"sid": sid, "pid": int(r.pid), "town": _town(sid), "owner": _player(sim, int(r.pid)), "civ": Trade.civ_name(sim, int(r.civ)),
		"people": people(r), "unrest": int(r.unrest), "word": "in revolt" if int(r.rise) != 0 else unrest_word(int(r.unrest)), "men": int(men[sid]), "need": need_of(r),
		"tax": int(r.tax), "last": r.last.duplicate(), "due": r.due.duplicate(), "hungry": int(r.hungry) != 0, "warn": int(r.warn) != 0,
		"rise": int(r.rise) != 0, "again": owed(r), "open": CivWar._open(sim, int(r.pid)), "left": (AGAIN_TICKS if owed(r) else DAY) - int(r.clock)}

## They rose, he went away in the middle of it, and the fight is still to come.
static func owed(r: Dictionary) -> bool:
	return int(r.warn) == AGAIN and int(r.rise) == 0

## What the paper says about a town nobody holds yet: its people, the soldiers it will take, and what goes with it
## (`left` = its villages that do not come along, _left; without a sim nobody asks about those).
func preview(sid: int, sim = null) -> Dictionary:
	var cid := int(civs.sets[sid].civ)
	var c = civs.life.civ[cid]
	var left: int = _left(sim, sid, int(asks[sid].pid)).size() if sim != null and asks.has(sid) and _is_seat(sid) else 0
	return {"people": civs._life_pop(sid), "need": need_of({"ad": civs._share(sid, int(c.ad)), "unrest": UNREST_START}),
		"cap": _is_seat(sid), "villages": civs.civs[cid].settlements.size() - 1 - left if _is_seat(sid) else 0, "left": left}

## The other towns of that civ that do not go with its seat `sid` when `pid` keeps it: another player still has his own
## choice open there, or he is fighting for it now. His choice and his fight are his.
func _left(sim, sid: int, pid: int) -> Array:
	var cid := int(civs.sets[sid].civ)
	var foes = null
	var out: Array = []
	for s in civs.civs[cid].settlements:
		if s == sid:
			continue
		if asks.has(s) and int(asks[s].pid) != pid:
			out.append(s)
			continue
		var f = sim.town_fight.rows.get(s)
		if f == null or int(f.won) != 0:
			continue
		if foes == null:
			foes = sim.town_fight._foes(sim).filter(func(e): return e[0] >= 0 and e[0] != pid)
		if not sim.town_fight._near(sim, s, foes, sim.town_fight.TOUCH_TILES)[0].is_empty():
			out.append(s)
	return out

## Why this player can't keep this town now ("" = he can). The paper shows it.
func keep_refusal(sim, pid: int, sid: int) -> String:
	if rows.has(sid):
		return "This town is yours already." if int(rows[sid].pid) == pid else "%s holds this town." % _player(sim, int(rows[sid].pid))
	var a = asks.get(sid)
	if a == null:
		return "There is nothing to choose here now."
	if int(a.pid) != pid:
		return "%s took this town. The choice is not yours." % _player(sim, int(a.pid))
	var town := _town(sid)
	if not civs.life.alive(int(a.civ)):
		return "The people of %s are gone." % town
	if not _war(sim, a):
		return "You made peace with %s. %s stays theirs." % [Trade.civ_name(sim, int(a.civ)), town]
	if int(a.loot) != 0 and _bag(sim, a) == null:
		return "The loot has left %s. You can not keep the town any more." % town
	if _soldiers(sim, pid, sid) == 0:
		return "You need soldiers in %s to keep it." % town
	return ""

static func _war(sim, a: Dictionary) -> bool:
	return sim.diplo != null and sim.diplo.war(AD.player_faction(int(a.pid)), AD.Faction.CIV_FIRST + int(a.civ))

## What a choice costs him: [[civ, standing now, standing after], ...], the town's civ first. v < 0 = it costs.
static func word_cost(sim, pid: int, cid: int, v: int) -> Array:
	var out: Array = []
	var p = sim.player(pid)
	if p == null or p.trade == null or sim.civs == null or sim.diplo == null:
		return out
	for k in [cid] + sim.civs.civ_ids().filter(func(e): return e != cid):
		if p.trade.is_met(k) and sim.civs.life.alive(k):
			var now: int = sim.diplo.standing(k, pid, sim)
			out.append([k, now, clampi(now + (v if k == cid else v / HEARD_PART), -100, 100)])
	return out

func keep_hit(sid: int) -> int:
	return KEEP_CAPITAL_HIT if _is_seat(sid) else KEEP_HIT

func _is_seat(sid: int) -> bool:
	return int(civs.civs[int(civs.sets[sid].civ)].capital) == sid

func _town(sid: int) -> String:
	return String(civs.sets[sid].name)

static func _player(sim, pid: int) -> String:
	var p = sim.player(pid)
	return String(p.name) if p != null and String(p.name) != "" else "Another player"

func _soldiers(sim, pid: int, sid: int) -> int:
	var s: Dictionary = civs.sets[sid]
	var army = sim.army
	var n := 0
	for u in army.n:
		if army.is_live(u) and army.faction[u] == AD.player_faction(pid) and army.state[u] != AD.St.DOWNED and army.mover[u] == 0 \
				and _dist(army.x[u] / AD.SUB, army.y[u] / AD.SUB, int(s.x), int(s.y)) <= int(s.r):
			n += 1
	return n

## The loot of this fall while none of it was handed over at home, or null.
static func _bag(sim, a: Dictionary) -> Variant:
	for b in sim.town_fight.bags:
		if int(b.sid) == int(a.sid) and int(b.pid) == int(a.pid) and b.got.is_empty():
			return b
	return null

# --- Giving it back on a paper (diplo.gd TOWN) -------------------------------------------------

func can_give(pid: int, cid: int, sid: int) -> bool:
	var r = rows.get(sid)
	return r != null and int(r.pid) == pid and int(r.civ) == cid and int(r.rise) == 0 and not owed(r)

func worth(sid: int) -> int:
	var r = rows.get(sid)
	if r == null:
		return 0
	var n := people(r)
	return WORTH + (WORTH_MOST - WORTH) * n / maxi(1, n + civs.life.pop_of(int(r.civ)))

# --- Its old civ marches on it (civ_siege.gd RETAKE; the host is civ_war.gd's) ---------------------

## A host was raised against r.pid: does it go for a town of theirs that he holds and they can walk to? The nearest one
## with fewer soldiers in it than it needs. When every one is guarded well, only every second day: else a strong
## garrison far away would keep his home safe for good.
func aim_at(sim, war, r: Dictionary) -> bool:
	if rows.is_empty():
		return false
	var c = war._cs(int(r.cid))
	var g = sim.world.gen
	var men := guards(sim)
	var best := -1
	var bd := 1 << 30
	var weak := false
	for sid in towns_of(int(r.pid)):
		if not can_give(int(r.pid), int(r.cid), sid):
			continue
		var few: bool = int(men[sid]) < need_of(rows[sid])
		if weak and not few:
			continue
		var s: Dictionary = civs.sets[sid]
		var d := _dist(c.x, c.y, int(s.x), int(s.y))
		if (d < bd or few and not weak) and (g.gen_ver < 2 or g.land_label(posmod(int(s.x), Defs.WORLD_W), int(s.y)) == g.land_label(posmod(c.x, Defs.WORLD_W), c.y)):
			best = sid
			bd = d
			weak = few
	if best < 0 or not weak and sim.tick / DAY % 2 == 1:
		return false
	var at := _mid(sim, best)
	var e: Vector2i = war._edge_to(sim, int(r.cid), at)
	if e.x < 0:
		return false
	r.aim = CivWar.Aim.RETAKE
	r.tx = at.x
	r.ty = at.y
	r.ex = e.x
	r.ey = e.y
	r.arrive_tick = int(r.launch_tick) + war._walk(c, at)
	return true

func _mid(sim, sid: int) -> Vector2i:
	var z: Array = civs.layout(sid, sim.tick).plaza
	return Vector2i(posmod(int(z[0]) + int(z[2]) / 2, Defs.WORLD_W), int(z[1]) + int(z[3]) / 2)

## The town host r goes for, while it is still his (-1 = no more).
func target(r: Dictionary) -> int:
	for sid in towns_of(int(r.pid)):
		var s: Dictionary = civs.sets[sid]
		if int(rows[sid].civ) == int(r.cid) and _dist(int(r.tx), int(r.ty), int(s.x), int(s.y)) <= int(s.r):
			return sid
	return -1

## Its name, for the news and the army screen.
func target_town(r: Dictionary) -> String:
	var sid := target(r)
	return _town(sid) if sid >= 0 else "the town you hold"

## One pass of their host at his place. True = nothing (more) to do here.
func retake(sim, r: Dictionary) -> bool:
	var sid := target(r)
	if sid < 0:
		return true
	var h: Dictionary = rows[sid]
	if int(h.rise) != 0 or not _stand_in(sim, r, civs.sets[sid]) or _soldiers(sim, int(h.pid), sid) > 0:
		h.foe = 0
		return false
	if int(h.foe) == 0:
		_tell(sim, int(h.civ), int(h.pid), "Soldiers of %s stand in %s. Send soldiers there within 60 seconds to keep it." % [
			Trade.civ_name(sim, int(h.civ)), _town(sid)])
	h.foe = int(h.foe) + PASS_TICKS
	if int(h.foe) <= RETAKE_TICKS:
		return false
	give_back(sim, sid)
	sim.civ_war.siege.done[int(r.cid)] = 1
	return true

## At least half of the host's men on their feet are in the town: one who is held up outside does not stop the rest, and
## one who runs ahead does not take it for them.
static func _stand_in(sim, r: Dictionary, s: Dictionary) -> bool:
	var army = sim.army
	var men := 0
	var inside := 0
	for u in sim.civ_war._units(sim, r):
		if army.state[u] != AD.St.DOWNED and army.state[u] != AD.St.ROUT:
			men += 1
			inside += int(_dist(army.x[u] / AD.SUB, army.y[u] / AD.SUB, int(s.x), int(s.y)) <= int(s.r))
	return inside > 0 and inside * 2 >= men

# --- Commands ----------------------------------------------------------------------------------

## Sim._apply "held_town": {op, sid, v}. Every refusal is one event to pid and changes nothing.
func apply(sim, pid: int, cmd: Dictionary) -> void:
	var sid := int(cmd.get("sid", -1))
	if sim.player(pid) == null or civs == null or not civs.sets.has(sid):
		return
	var no := ""
	match String(cmd.get("op", "")):
		"keep":
			no = keep_refusal(sim, pid, sid)
			if no == "":
				_keep(sim, asks[sid], sim.tick)
		"loot":
			if asks.has(sid) and int(asks[sid].pid) == pid:
				_settle(sim, asks[sid])
			else:
				no = "There is nothing to choose here now."
		"tax":
			var v := int(cmd.get("v", -1))
			no = _mine(sim, pid, sid)
			if no == "" and v >= 0 and v < TAX_PCT.size():
				rows[sid].tax = v
		"back":
			no = _mine(sim, pid, sid)
			if no == "" and int(rows[sid].rise) != 0:
				no = "The people of %s are fighting you now." % _town(sid)
			elif no == "" and owed(rows[sid]):
				no = "The people of %s will fight you again soon. You can not give the town back before that." % _town(sid)
			if no == "":
				give_back(sim, sid, pid)
	if no != "":
		sim.event(no, pid)

func _mine(sim, pid: int, sid: int) -> String:
	if not rows.has(sid):
		return "This town is not yours."
	return "" if int(rows[sid].pid) == pid else "%s holds this town." % _player(sim, int(rows[sid].pid))

# --- The choice --------------------------------------------------------------------------------

## town_fight.gd _fall: the town fell to `pid`; `loot` = his soldiers carry something away; `broken` houses.
func on_fall(sim, sid: int, cid: int, pid: int, loot: bool, broken: int) -> void:
	if asks.has(sid):
		_settle(sim, asks[sid])
	asks[sid] = {"sid": sid, "pid": pid, "civ": cid, "until": int(sim.tick) + ASK_TICKS, "loot": int(loot), "broken": broken}

## He goes with the loot: said, or the day is over.
func _settle(sim, a: Dictionary) -> void:
	asks.erase(int(a.sid))
	if int(a.loot) == 0:
		return
	_judged(sim, int(a.civ), int(a.pid), -LOOT_HIT)
	_tell(sim, int(a.civ), int(a.pid), "Everybody heard that you robbed %s. Other people think less of you." % _town(int(a.sid)))

## town_fight.gd _carry: nobody who carried the loot is left. If he had not chosen yet, he has now, and has nothing for it.
func on_loot_lost(sim, sid: int, pid: int) -> void:
	if not asks.has(sid) or int(asks[sid].pid) != pid or int(asks[sid].loot) == 0:
		return
	var cid := int(asks[sid].civ)
	asks.erase(sid)
	_judged(sim, cid, pid, -LOOT_HIT)
	_tell(sim, cid, pid, "The loot from %s is lost: nobody who carried it is left. People still know that you robbed the town, and think less of you." % _town(sid))

func _keep(sim, a: Dictionary, t: int) -> void:
	var sid := int(a.sid)
	var cid := int(a.civ)
	var pid := int(a.pid)
	var b = _bag(sim, a)
	if b != null:   # what they were to carry away stays in the town
		for i in range(0, b.loot.size(), 2):
			sim.town_fight._stock(sim, pid, cid, int(b.loot[i]), int(b.loot[i + 1]))
		sim.town_fight.bags.erase(b)
	asks.erase(sid)
	var seat := _is_seat(sid)
	var name := Trade.civ_name(sim, cid)
	var hit := keep_hit(sid)
	_judged(sim, cid, pid, -hit)
	if not seat:
		_take(sim, sid, pid, t, int(a.broken))
		_tell(sim, cid, pid, "%s is yours now. Keep %d soldiers there, or its people rise against you." % [_town(sid), need_of(rows[sid])])
		return
	var left := _left(sim, sid, pid)
	var with: Array = civs.civs[cid].settlements.filter(func(s): return s != sid and not left.has(s))
	if not left.is_empty():   # the civ lives on in what others still fight about: that is its seat now
		civs.civs[cid].capital = left[0]
	for s in with + [sid]:   # the seat last: it takes what the shares leave over
		if asks.has(s) and s != sid:
			_settle(sim, asks[s])
		_take(sim, s, pid, t, int(a.broken) if s == sid else 0)
	rows[sid].cap = 1
	var along := (", and its %d villages with it" % with.size() if with.size() > 1 else ", and its village with it") if with.size() > 0 else ""
	if not left.is_empty():
		_tell(sim, cid, pid, "%s is yours now%s. %s lives on in %s: another player is there." % [_town(sid), along, name,
			_town(left[0]) if left.size() == 1 else "%d other towns" % left.size()])
		return
	_end_civ(sim, cid, t)
	_tell(sim, cid, pid, "%s is yours now%s. %s is no more." % [_town(sid), along, name])

## The settlement leaves its civ: people, food and goods by its share.
func _take(sim, sid: int, pid: int, t: int, broken: int) -> void:
	var cid := int(civs.sets[sid].civ)
	var c = civs.life.civ[cid]
	if sim.town_fight.rows.has(sid):
		sim.town_fight._close(sim, sim.town_fight.rows[sid])   # (soldiers of theirs still there are people again)
	sim.town_fight.fallen.erase(sid)
	var r := {}
	for k in K_INT:
		r[k] = 0
	for k in K_ARR:
		r[k] = []
	r.sid = sid
	r.pid = pid
	r.civ = cid
	r.tech = int(c.tech)
	for k in ["ch", "ad", "el", "food", "goods", "peak"]:
		r[k] = clampi(civs._share(sid, int(c.get(k))), 0, int(c.get(k)))
		c.set(k, int(c.get(k)) - int(r[k]))
	r.unrest = UNREST_START
	r.tax = Tax.LIGHT
	r.since = t
	r.broken = broken
	civs.civs[cid].settlements.erase(sid)
	rows[sid] = r
	_moved(sim, cid)

## The civ has other settlements now: whatever is worked out from them, again.
func _moved(sim, cid: int) -> void:
	civs.resettle(cid)
	for p in sim.players:
		if p.trade != null:
			p.trade._sites.erase(cid)

## The seat fell and with it the civ: nobody flees (they are his people now), and every paper and war of it ends.
func _end_civ(sim, cid: int, t: int) -> void:
	var c = civs.life.civ[cid]
	c.fell_t = t
	c.fell_cause = "its capital was taken"
	civs.life._event(c, t, "collapse", "%s has fallen (%s)" % [c.name, c.fell_cause])
	c.alive = false
	for k in ["ch", "ad", "el", "away", "emig_acc", "short", "peak"]:
		c.set(k, 0)
	c.mood = "ruins"
	c.cause = "Fell in year %d (%s)" % [LC.year_of(t) + 1, c.fell_cause]
	if sim.diplo != null:
		sim.diplo.civ_gone(sim, cid)

# --- Going home --------------------------------------------------------------------------------

## The town is its old civ's again. by = the player who gave it back, -1 = nobody asked him.
func give_back(sim, sid: int, by: int = -1) -> void:
	var r: Dictionary = rows[sid]
	var cid := int(r.civ)
	var pid := int(r.pid)
	var c = civs.life.civ[cid]
	if sim.town_fight.rows.has(sid):
		sim.town_fight._close(sim, sim.town_fight.rows[sid])
	if by >= 0:   # (he gives it back himself: what waited comes along. Nobody who throws him out sends it after him)
		_bring(sim, r)
	rows.erase(sid)
	var l: Array = civs.civs[cid].settlements
	l.append(sid)
	l.sort_custom(func(a, b): return int(civs.sets[a].idx) < int(civs.sets[b].idx))
	for k in ["ch", "ad", "el", "food", "goods", "peak"]:
		c.set(k, int(c.get(k)) + int(r[k]))
	var back: bool = not c.alive
	if back:   # a fresh small people with the old name
		c.alive = true
		c.fell_t = -1
		c.fell_cause = ""
		c.stab = 50
		c.famine_days = 0
		c.mood = "steady"
		c.cause = "Steady: a new start"
		if not l.has(int(civs.civs[cid].capital)):
			civs.civs[cid].capital = sid
	_moved(sim, cid)
	c.need = CivLife._food_need(c)
	c.gneed = CivLife._goods_need(c)
	c.size = CivLife._size_of(c)
	if back:
		civs.life._event(c, sim.tick, "growth", "%s is back: the people of %s are free" % [c.name, _town(sid)])
	_mask(sim)
	if by >= 0:
		sim.town_fight.fallen[sid] = sim.tick   # (his soldiers still stand on the plaza: they do not take it again at once)
		_judged(sim, cid, by, BACK_GAIN)
		_tell(sim, cid, by, "You gave %s back to %s. People think better of you." % [_town(sid), Trade.civ_name(sim, cid)])
	elif sim.player(pid) != null:
		_tell(sim, cid, pid, "%s belongs to %s again." % [_town(sid), Trade.civ_name(sim, cid)])
	if not r.due.is_empty():
		_tell(sim, cid, pid, "%s you had not collected stayed in %s." % [sim.town_fight._words(r.due), _town(sid)])

## The player starts over or is gone for good: his towns go home, and nobody holds it for or against him.
func on_restart(sim, pid: int) -> void:
	for sid in asks_of(pid):
		asks.erase(sid)
	for sid in towns_of(pid):
		give_back(sim, sid)

# --- Standing ----------------------------------------------------------------------------------

func _judged(sim, cid: int, pid: int, v: int) -> void:
	if sim.diplo == null:
		return
	for e in word_cost(sim, pid, cid, v):
		sim.diplo._row(sim, int(e[0]), pid)[Diplo.ST] = int(e[2])
	sim.diplo._after(sim, sim.tick)

static func _tell(sim, cid: int, pid: int, text: String) -> void:
	if sim.diplo != null:
		sim.diplo._tell(sim, cid, pid, text)

# --- Time --------------------------------------------------------------------------------------

func due(sim) -> bool:
	return sim.tick % PASS_TICKS == 0 and has_state()

## sim.step, before town_fight.gd's.
## On a planet that sleeps all of this (choices, days, tax, risings) stands still and is never caught up: nothing happens to a player who is not there.
func step(sim) -> void:
	var t: int = sim.tick
	for sid in _sorted(asks):
		var a: Dictionary = asks[sid]
		if not _war(sim, a) or (int(a.loot) != 0 and _bag(sim, a) == null):
			_settle(sim, a)
		elif not CivWar._open(sim, int(a.pid)):   # he is away: his day to choose waits for him
			a.until = int(a.until) + PASS_TICKS
		elif t >= int(a.until):
			_settle(sim, a)
	var men = null
	for sid in _sorted(rows):
		var r: Dictionary = rows[sid]
		if int(r.foe) != 0 and not sim.civ_war.siege._at_work(sim.civ_war, int(r.civ)):
			r.foe = 0
		if int(r.rise) != 0 or not CivWar._open(sim, int(r.pid)):
			continue
		if not r.due.is_empty():   # there may be room by now
			_deliver(sim, r)
		if owed(r):
			if men == null:
				men = guards(sim)
			_again(sim, r, int(men[sid]), t)
			continue
		r.clock = int(r.clock) + PASS_TICKS
		if int(r.clock) < DAY:
			continue
		r.clock = 0
		if men == null:
			men = guards(sim)
		_day(sim, r, int(men[sid]), t)

## He is back, and the rising he left goes on: he is told, has a quarter of a day to bring soldiers, and then they rise
## as strong as before. No day goes by meanwhile: no tax, and nobody calms down.
func _again(sim, r: Dictionary, men: int, t: int) -> void:
	if int(r.clock) == 0:
		_tell(sim, int(r.civ), int(r.pid), "The people of %s will rise again in a quarter of a day. You have %d soldiers there and need %d." % [
			_town(int(r.sid)), men, need_of(r)])
	r.clock = int(r.clock) + PASS_TICKS
	if int(r.clock) >= AGAIN_TICKS:
		r.clock = 0
		_rise(sim, r, men, t)

## One day of a held town.
func _day(sim, r: Dictionary, men: int, t: int) -> void:
	var sid := int(r.sid)
	var town := _town(sid)
	r.days = int(r.days) + 1
	if int(r.days) == 1:
		_leave(sim, r)
	_tax(sim, r, t)
	var enough := men >= need_of(r)
	var d := ENOUGH_SOLDIERS if enough else FEW_SOLDIERS
	if int(r.hungry) != 0:
		d += NO_FOOD
	if int(r.tax) == Tax.NONE:
		d += NO_TAX
	r.unrest = clampi(int(r.unrest) + d, 0, UNREST_MAX)
	if int(r.unrest) < UNREST_MAX:
		if int(r.warn) != 0:
			r.warn = 0
			_tell(sim, int(r.civ), int(r.pid), "The people of %s have calmed down a little. There is no rising for now." % town)
		return
	if int(r.warn) == 0:
		r.warn = 1
		_tell(sim, int(r.civ), int(r.pid), "The people of %s will rise against you in a day. %s" % [town, "They have nothing to eat." if enough
			else "You have %d soldiers there and need %d." % [men, need_of(r)]])
		return
	_rise(sim, r, men, t)

## The first day: some don't want to live under him. They go to their own civ, or to the nearest one if it is gone.
func _leave(sim, r: Dictionary) -> void:
	var cid := int(r.civ)
	var to := cid if civs.life.alive(cid) else -1
	if to < 0:
		for e in civs.life._mig.get(cid, []):
			if to < 0 and civs.life.alive(int(e[0])):
				to = int(e[0])
	if to < 0:
		return
	var pct := mini(LEAVE_MOST, LEAVE_PCT + LEAVE_PER_HOUSE * int(r.broken))
	var c = civs.life.civ[to]
	var n := 0
	for k in ["ch", "ad", "el"]:
		var g := int(r[k]) * pct / 100
		r[k] = int(r[k]) - g
		c.set(k, int(c.get(k)) + g)
		n += g
	_tell(sim, cid, int(r.pid), "%d people left %s for %s." % [n / 1000, _town(int(r.sid)), Trade.civ_name(sim, to)])

## What the town makes, what it eats and what he takes of it.
func _tax(sim, r: Dictionary, t: int) -> void:
	var pop := int(r.ch) + int(r.ad) + int(r.el)
	var need := int(r.ad) + int(r.el) + int(r.ch) * LC.CHILD_FOOD_PCT / 100
	var food := need * MADE_PCT / 100 * int(CD.SEASON_FOOD_PCT[LC.season_of(t)]) / SEASON_MEAN
	var goods := pop * int(CD.GOODS_NEED[int(r.tech)]) / 100 * MADE_PCT / 100
	var pct := int(TAX_PCT[int(r.tax)])
	var tf := food * pct / 100
	r.food = int(r.food) + food - tf - need
	r.hungry = int(int(r.food) < 0)
	r.food = clampi(int(r.food), 0, need * 2 * int(CD.FOOD_TARGET_DAYS[2]))
	r.tf = int(r.tf) + tf
	r.tg = int(r.tg) + goods * pct / 100
	var got: Array = []
	for e in [["tf", Trade.FOOD], ["tg", Trade.GOODS]]:
		var ks: Array = Trade.offer_kinds(int(r.tech), e[1])
		if ks.is_empty():
			continue
		var k := int(ks[int(r.days) % ks.size()])   # another kind every day
		var n := Trade.units_of(k, int(r[e[0]]))
		if n > 0:
			r[e[0]] = int(r[e[0]]) - Trade.pm_of(k, n)
			got.append_array([k, n])
	r.last = got
	for i in range(0, got.size(), 2):
		_add(r.due, got[i], got[i + 1])
	_deliver(sim, r)

## Into his storage, as trade goods come in: what there is room for. The rest stays in r.due; returns how much.
func _bring(sim, r: Dictionary) -> int:
	var p = sim.player(int(r.pid))
	var left: Array = []
	var stuck := 0
	for i in range(0, r.due.size(), 2):
		var n: int = r.due[i + 1]
		if p != null and p.colony != null:
			n -= p.colony.deposit_goods(r.due[i], n)
		if n > 0:
			left.append_array([r.due[i], n])
			stuck += n
	r.due = left
	return stuck

## The tax of the day. What finds no room waits in the town and he is told once.
func _deliver(sim, r: Dictionary) -> void:
	if sim.player(int(r.pid)).colony == null:
		return
	var stuck := _bring(sim, r)
	if stuck == 0:
		r.told = 0
	elif int(r.told) == 0:
		r.told = 1
		_tell(sim, int(r.civ), int(r.pid), "Your storage is full. %d goods of the tax wait in %s until there is room." % [stuck, _town(int(r.sid))])

static func _add(l: Array, res: int, n: int) -> void:
	for i in range(0, l.size(), 2):
		if l[i] == res:
			l[i + 1] += n
			return
	l.append_array([res, n])

# --- The rising --------------------------------------------------------------------------------

func _rise(sim, r: Dictionary, men: int, t: int) -> void:
	var sid := int(r.sid)
	if men == 0:
		_tell(sim, int(r.civ), int(r.pid), "The people of %s rose, and none of your soldiers were there." % _town(sid))
		give_back(sim, sid)
		return
	r.rise = t
	r.lost = 0
	r.down = 0
	_mask(sim)
	if sim.town_fight.open_rising(sim, sid, int(r.pid), t) == 0:
		r.rise = 0
		r.warn = 0
		r.unrest = UNREST_WON
		_mask(sim)
		_tell(sim, int(r.civ), int(r.pid), "Nobody in %s is able to fight. There is no rising." % _town(sid))

## town_fight.gd: grown-ups of the town take up arms (they are not among its people meanwhile), come back, or are dead.
func rebels_out(sid: int, most: int) -> int:
	var r: Dictionary = rows[sid]
	var n := mini(most, mini(int(r.ad) / 1000, maxi(1, int(r.ad) * RISE_PCT / 100000)))
	r.ad = int(r.ad) - n * 1000
	return n

func rebels_back(sid: int, n: int) -> void:
	rows[sid].ad = int(rows[sid].ad) + n * 1000

## Somebody of these squads still fights. (Only the rebels count: the garrison of the next town or a host of the same
## civ may stand just as near, and they are not the rising.)
static func _up(army, squads: Array) -> bool:
	for sq in squads:
		if army.squads.is_live(sq):
			for u in army.squads.members[sq]:
				if army.is_live(u) and army.state[u] != AD.St.DOWNED and army.state[u] != AD.St.ROUT and not army._wavers(u):
					return true
	return false

## One pass of a rising (town_fight.gd _row_step). f = the row of the fight.
func rise_step(sim, f: Dictionary, foes: Array, t: int) -> void:
	var sid := int(f.sid)
	var r: Dictionary = rows[sid]
	var pid := int(r.pid)
	var fight = sim.town_fight
	if not CivWar._open(sim, pid):   # he is away: they wait for him, and rise again a quarter of a day after he is back
		fight._close(sim, f)
		r.rise = 0
		r.warn = AGAIN
		r.clock = 0
		_mask(sim)
		return
	fight._hold(sim, f, foes)
	fight._cornered(sim, f, foes)
	var s: Dictionary = civs.sets[sid]
	var at := [int(s.x), int(s.y)]
	var reach: int = int(s.r) + fight.TOUCH_TILES
	r.down = 0 if _up(sim.army, f.squads) else int(r.down) + PASS_TICKS
	if int(f.men) == 0 or int(r.down) >= RISE_DOWN_TICKS:   # (men who run find their nerve again: one bad moment ends nothing)
		fight._close(sim, f)
		r.rise = 0
		r.warn = 0
		r.unrest = UNREST_WON
		_mask(sim)
		_tell(sim, int(r.civ), pid, "Your soldiers put down the rising in %s." % _town(sid))
		return
	r.lost = 0 if fight._guarded(sim.army, AD.player_faction(pid), at, reach) else int(r.lost) + PASS_TICKS
	if int(r.lost) >= RISE_LOST_TICKS or t - int(r.rise) >= RISE_MOST_TICKS:
		_tell(sim, int(r.civ), pid, "The people of %s threw you out." % _town(sid))
		give_back(sim, sid)

## A rising began or ended: at once, as a load does it.
func _mask(sim) -> void:
	_wars()
	if sim.relations != null and sim._dip_moved():
		sim._rel_sync()

func _wars() -> void:
	wars = 0
	for sid in rows:
		if int(rows[sid].rise) != 0:
			wars |= Diplo._bit(int(rows[sid].civ), int(rows[sid].pid))

# --- Save / hash -------------------------------------------------------------------------------

static func _sorted(d: Dictionary) -> Array:
	var ks: Array = d.keys()
	ks.sort()
	return ks

func canonical() -> Array:
	var a: Array = ["held_towns", rows.size(), asks.size()]
	for sid in _sorted(rows):
		for k in K_INT:
			a.append(int(rows[sid][k]))
		for k in K_ARR:
			a.append((rows[sid][k] as Array).size())
			a.append_array(rows[sid][k])
	for sid in _sorted(asks):
		for k in K_ASK:
			a.append(int(asks[sid][k]))
	return a

func to_dict() -> Dictionary:
	return {"rows": _sorted(rows).map(func(s): return rows[s].duplicate(true)),
		"asks": _sorted(asks).map(func(s): return asks[s].duplicate())}

## After civs and players, before town_fight.gd's (a rising is a fight in a held town).
func from_dict(sim, d: Dictionary) -> void:
	rows.clear()
	asks.clear()
	for o in d.get("rows", []):
		if typeof(o) != TYPE_DICTIONARY:
			continue
		var r := {}
		for k in K_INT:
			r[k] = int(o.get(k, 0))
		for k in K_ARR:
			r[k] = (o.get(k, []) as Array).map(func(v): return int(v))
		if civs.sets.has(int(r.sid)) and int(civs.sets[int(r.sid)].civ) == int(r.civ) and sim.player(int(r.pid)) != null:
			rows[int(r.sid)] = r
	for o in d.get("asks", []):
		if typeof(o) != TYPE_DICTIONARY:
			continue
		var a := {}
		for k in K_ASK:
			a[k] = int(o.get(k, 0))
		if civs.sets.has(int(a.sid)) and sim.player(int(a.pid)) != null:
			asks[int(a.sid)] = a
	_wars()
