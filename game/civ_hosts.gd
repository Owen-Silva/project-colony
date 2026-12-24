extends RefCounted
## lane war-l2: a civ's soldiers on their way to a player, as the map, the Army screen and the alarm show them.
## Reads sim.civ_war only (host_info / strength_of): no command, no sim write, no random number.

const Defs = preload("res://sim/defs.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Raids = preload("res://sim/army/raids.gd")
const MeView = preload("res://game/me_view.gd")
const St = CivWar.St

## Any civ with soldiers called up, on the road, at a town or going home? Almost always no rows at all.
static func any(sim) -> bool:
	var cw = sim.civ_war
	if cw == null or cw.rows.is_empty():
		return false
	for cid in cw.rows:
		var st := int(cw.rows[cid].state)
		if st >= St.MUSTER and st <= St.HOME:
			return true
	return false

## host_info of every trip aimed at player `pid` (-1 = at anyone), civ ascending. hosts_for() leaves out the way home
## (HOME), which the map and the Raids tab still show, so this asks per civ.
static func trips(sim, pid := -1) -> Array:
	var out: Array = []
	var cw = sim.civ_war
	if cw == null or cw.rows.is_empty():
		return out
	var ids: Array = cw.rows.keys()
	ids.sort()
	for cid in ids:
		var r: Dictionary = cw.rows[cid]
		var st := int(r.state)
		if st >= St.MUSTER and st <= St.HOME and (pid < 0 or int(r.pid) == pid):
			out.append(cw.host_info(cid))
	return out

## A small number that changes when a row's look changes (state, head count, loot, dates), without building a Dictionary.
static func sig(sim, pid := -1) -> int:
	var cw = sim.civ_war
	if cw == null or cw.rows.is_empty():
		return 0
	var h := 0                             # stays 0 with nobody on the move
	for cid in cw.rows:
		var r: Dictionary = cw.rows[cid]
		var st := int(r.state)
		if st < St.MUSTER or st > St.HOME or (pid >= 0 and int(r.pid) != pid):
			continue
		h = (h * 31 + int(cid) * 8 + st + 1) & 0xffffffffffff
		h = (h * 31 + int(r.soldiers) * 4 + int(r.aim)) & 0xffffffffffff
		h = (h * 31 + int(r.launch_tick)) & 0xffffffffffff
		h = (h * 31 + int(r.arrive_tick)) & 0xffffffffffff
		h = (h * 31 + r.loot.size() * 64 + r.squads.size()) & 0xffffffffffff
	return h | 1 if h != 0 else 0

static func is_met(sim, me: int, cid: int) -> bool:
	var tr = MeView.trade(sim, me)
	return tr != null and tr.is_met(cid)

## The civ's own colour, as on its towns and borders.
static func color(sim, cid: int) -> Color:
	if sim.civs == null or not sim.civs.civs.has(cid):
		return Color.WHITE
	return Color.hex(int(sim.civs.civs[cid].color) << 8 | 0xff)

# --- Where the column is -----------------------------------------------------------------------------------------

## Ticks of the whole walk from the civ's town to the edge of the target colony (civ_war._walk).
static func full_walk(h: Dictionary) -> int:
	if h.has("sea"):                       # war-l7: on foot to their coast, then by craft
		return maxi(1, int(h.sea.walk) + int(h.sea.sail))
	var d := maxi(absi(Defs.wrap_dx(int(h.from[0]), int(h.target[0]))), absi(int(h.from[1]) - int(h.target[1])))
	return maxi(1, d - Raids.APPROACH_TILES) * Raids.MARCH_TICKS_PER_TILE

## How far along the road town -> edge the head of the column is, 0..1. On the way home it starts where they turned
## back: a trip called off half way has only the ticks already walked in front of it.
static func along(state: int, launch: int, since: int, arrive: int, walk: int, tick: float) -> float:
	if state == St.MARCH:
		return clampf((tick - float(launch)) / float(maxi(1, arrive - launch)), 0.0, 1.0)
	if state == St.HOME:
		var span := maxi(1, arrive - since)
		var start := clampf(float(span) / float(maxi(1, walk)), 0.0, 1.0)
		return start * (1.0 - clampf((tick - float(since)) / float(span), 0.0, 1.0))
	return 0.0 if state == St.MUSTER else 1.0

## The tile the head of the column is on at `tick` (`h` = host_info): town -> edge of the colony; by sea first to their
## coast, then over the water. The same road the map draws (army_view._host_cache).
static func column_at(h: Dictionary, tick: float) -> Vector2:
	var p := along(int(h.state), int(h.launch), int(h.since), int(h.arrive), full_walk(h), tick)
	var a: Array = h.from
	var b: Array = h.edge
	if h.has("sea"):
		var cut := float(int(h.sea.walk)) / float(full_walk(h))
		b = h.sea.coast
		if p > cut:
			a = b
			b = h.sea.start
			p = (p - cut) / maxf(0.0001, 1.0 - cut)
		else:
			p = p / maxf(0.0001, cut)
	return Vector2(fposmod(float(a[0]) + p * Defs.wrap_dx(int(b[0]), int(a[0])), Defs.WORLD_W), lerpf(float(a[1]), float(b[1]), p))

# --- Words -------------------------------------------------------------------------------------------------------

## Rough head count: to the nearest 5 under 50, 10 under 200, 50 above. Never "about 0".
static func rough(n: int) -> int:
	if n <= 3:
		return n
	var step := 5 if n < 50 else (10 if n < 200 else 50)
	return maxi(step, (n + step / 2) / step * step)

## "About 40 could fight." for a met, living civ ("" otherwise).
static func strength_line(sim, me: int, cid: int) -> String:
	if sim.civ_war == null or not is_met(sim, me, cid):
		return ""
	var g: Dictionary = sim.civ_war.strength_of(cid)
	if int(g.adults) <= 0:
		return ""
	var n := int(g.soldiers)
	if n <= 0:
		return "Nobody there could fight."
	return "About %d could fight." % rough(n)
