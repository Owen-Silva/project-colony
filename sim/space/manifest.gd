extends RefCounted
## What a ship carries between two planets (lane space-ship): lift() takes a player's hero, colonists, squads and goods
## out of one Sim and into a load (a plain Dictionary, saved with the ship); put() lands a load in a Sim; lose() is a
## ship that never arrives. Everything is checked before anything is changed: a refusal is one sentence and has changed
## nothing. No dice, whole numbers only. Nothing here runs per tick.
##
## Load ({} = empty): {hero: {name, civ, color, hp, cold, air, pack [[res, n]]}, people: [person], squads: [squad],
## goods: [[res, n]]}. Ids belong to a planet, so people and soldiers get new ones where they land, and times are kept
## as ages: nobody grows older aboard.
##
## Where a colonist's id is held on the planet it leaves, and what happens there:
##   colony.agents            the row travels whole; its task, path, reservations and workplace are given back first
##   building.workers         one less
##   orders (by_agent, free)  its order and search end
##   host pins, work crew     forgotten (removed)
##   household                it leaves; those aboard from one family make one new family where they land. The last one
##                            out leaves the family's goods and houses to whoever shares its home, else to the town
##   job, application, school given up (as when somebody dies); skills, diplomas and a worker's degree travel
##   families.pregnant        travels; the baby is born in the new town
##   colony.mil               soldiers are carried by whole squads, with their crew's colonist rows inside
##   econ.notables            a well known person is refused: the economy has no "moved away" and would report a death
##   letters, crossings       couriers are not in colony.agents and a crew at sea has "sv": both are refused
## Money is kept per class of the town and never per person, and no share or company is held in a person's name, so
## nobody carries coins.

const Defs = preload("res://sim/defs.gd")
const Families = preload("res://sim/families.gd")
const Player = preload("res://sim/player.gd")
const Relations = preload("res://sim/army/relations.gd")
const ColonyArmy = preload("res://sim/colony_army.gd")
const B = preload("res://sim/army/barracks.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Landing = preload("res://sim/space/landing.gd")
const Pad = preload("res://sim/space/pad.gd")

const MAX_PEOPLE := 8
const MAX_SOLDIERS := B.SQUAD_SIZE
const MAX_GOODS := 400
const NEAR := Defs.COLONY_RADIUS       # tiles from the crate a later landing may be: as far as the town reaches

const E_PLAYER := "There is nobody to send."
const E_NOTHING := "Nothing was picked."
const E_HERO := "You are not on this planet. Fly there first, or leave your hero off."
const E_HERO_ABOARD := "You are already aboard."
const E_DOWN := "You are knocked out: wait until you are back on your feet."
const E_RIDING := "You are riding right now: get off first, then come aboard."
const E_NO_TOWN := "You have no town here."
const E_PERSON := "That colonist is not in town right now."
const E_PERSON_DOWN := "That colonist is hurt and can't travel yet."
const E_AWAY := "That colonist is out at sea right now."
const E_NOTABLE := "That colonist is too important to the town to leave."
const E_LAST := "Someone has to stay and run the town."
const E_MANY := "The ship has room for %d colonists."
const E_SQUAD := "That squad is not yours or is gone."
const E_SQUAD_AWAY := "Call the squad home first."
const E_SQUAD_BUSY := "That squad is busy: wait until it is standing by."
const E_VEHICLE := "Vehicles and big guns do not fit in this ship yet."
const E_SOLDIERS := "The ship has room for %d soldiers."
const E_GOODS := "There is not that much %s free in storage."
const E_GOODS_MAX := "The ship has room for %d goods."
const E_BAD := "That can't be loaded."
const E_NOT_YOURS := "That ship is not yours."
const E_ELSEWHERE := "That ship is not on this planet."

const E_EMPTY := "The ship is empty. Add people or goods."
const E_PICK := "Pick a place to land."
const E_FULL := "There is no room for another player on that planet."
const E_THERE := "You are already on that planet."
const E_FOUND := "Bring at least one grown colonist to start a town there."
const E_POP := "The town there is full: no more people fit. Take people off the ship."
const E_FAR := "Land closer to your town: within %d tiles of the crate."
const E_CUT := "Nobody could walk from there to your town."

const SK_ROWS := ["xp", "last", "dday", "peak", "wt", "carry"]
const UNIT_ROWS := ["hp", "hpf", "morale", "ammo", "xp", "rank", "loyalty", "fat", "qual", "air"]

# --- The load ----------------------------------------------------------------------------------------------------------

static func soldiers_in(load_: Dictionary) -> int:
	var n := 0
	for s in load_.get("squads", []):
		n += (s.men as Array).size()
	return n

static func goods_in(load_: Dictionary) -> int:
	var n := 0
	for g in load_.get("goods", []):
		n += int(g[1])
	return n

## Squads that go up from a planet (Drops.lift, `records` as a load holds them) go into `load_`. All or nothing: "" or why not.
static func take_up(load_: Dictionary, records: Array) -> String:
	if records.is_empty():
		return E_NOTHING
	if soldiers_in(load_) + soldiers_in({"squads": records}) > MAX_SOLDIERS:
		return E_SOLDIERS % MAX_SOLDIERS
	for r: Dictionary in records:
		_list(load_, "squads").append(r.duplicate(true))
	return ""

# --- Off the planet ----------------------------------------------------------------------------------------------------

## Take what `want` lists out of player pid's hands and town and into `load_` (added to what is aboard already).
## want: {hero: bool, people: [colonist ids], squads: [squad ids], goods: [[res, n], ...]}, every key optional.
## All of it or nothing: "" or why not.
static func lift(sim, pid: int, want: Dictionary, load_: Dictionary) -> String:
	var p = sim.player(pid)
	if p == null:
		return E_PLAYER
	sim._flush_hero()
	var c = p.colony
	var hero: bool = want.get("hero") is bool and want.hero
	var ids := _ids(want.get("people", []))
	var sqs := _ids(want.get("squads", []))
	var goods := _goods(want.get("goods", []))
	if ids.has(-1) or sqs.has(-1) or goods.has([-1, 0]):
		return E_BAD
	if not hero and ids.is_empty() and sqs.is_empty() and goods.is_empty():
		return E_NOTHING
	if hero:
		if load_.has("hero"):
			return E_HERO_ABOARD
		if not p.present or p.defeated:
			return E_HERO
		if int(p.hero.down) > 0:
			return E_DOWN
		if sim.hero_riding(pid):               # aboard a ferry or a plane: he would be in two places
			return E_RIDING
	if c == null and not (ids.is_empty() and sqs.is_empty() and goods.is_empty()):
		return E_NO_TOWN
	var why := _people_error(c, ids, load_)
	if why == "":
		why = _squads_error(sim, c, pid, sqs, load_)
	if why == "":
		why = _goods_error(c, goods, load_)
	if why != "":
		return why
	# Nothing below can fail.
	var lived: int = c.population() if c != null else 0
	if hero:
		load_["hero"] = _lift_hero(sim, p)
	for s in sqs:                             # before the people: their families may leave together
		_list(load_, "squads").append(_lift_squad(sim, c, s))
	for id in ids:
		var a = c.agent(id)
		var row := _person(sim, c, a)
		ColonyArmy._draft(c, a)
		_leave(sim, c, a)
		_list(load_, "people").append(row)
	if c != null:
		c.note_moved(Defs.RES_COUNT, lived - int(c.population()))   # who flies away or comes by ship is not how fast the town grows
	for g in goods:
		_add_goods(load_, int(g[0]), int(c.hand_out(int(g[0]), int(g[1]))))
	return ""

static func _list(load_: Dictionary, key: String) -> Array:
	if not load_.has(key):
		load_[key] = []
	return load_[key]

## A number out of a player's command, -1 when it is no whole number (a Vector2, a packed list or an object is none).
static func _num(v) -> int:
	if typeof(v) == TYPE_FLOAT and v == int(v):   # off the wire
		return int(v)
	return v if typeof(v) == TYPE_INT else -1

## Ids, ascending, once each; [-1] when it is no list of ids.
static func _ids(v) -> Array:
	if not (v is Array or v is PackedInt32Array):
		return [-1]
	var out: Array = []
	for e in v:
		if _num(e) < 0:
			return [-1]
		if not out.has(int(e)):
			out.append(int(e))
	out.sort()
	return out

## [[res, n], ...] summed per resource, ascending; [[-1, 0]] when it is no such list.
static func _goods(v) -> Array:
	var sum := {}
	if not v is Array:
		return [[-1, 0]]
	for g in v:
		if not g is Array or g.size() != 2 or _num(g[0]) < 0 or int(g[0]) >= Defs.RES_COUNT or _num(g[1]) < 0 \
				or int(g[1]) > MAX_GOODS:
			return [[-1, 0]]
		if int(g[1]) > 0:
			sum[int(g[0])] = int(sum.get(int(g[0]), 0)) + int(g[1])
	return _pairs(sum)

static func _pairs(d: Dictionary) -> Array:
	var ks: Array = d.keys()
	ks.sort()
	return ks.filter(func(k): return int(d[k]) > 0).map(func(k): return [int(k), int(d[k])])

static func _add_goods(load_: Dictionary, r: int, n: int) -> void:
	var sum := {r: n}
	for g in load_.get("goods", []):
		sum[int(g[0])] = int(sum.get(int(g[0]), 0)) + int(g[1])
	load_["goods"] = _pairs(sum)

static func _people_error(c, ids: Array, load_: Dictionary) -> String:
	if ids.is_empty():
		return ""
	if ids.size() + (load_.get("people", []) as Array).size() > MAX_PEOPLE:
		return E_MANY % MAX_PEOPLE
	var grown := 0
	for a in c.agents:
		if Families.can_work(a) and not ids.has(int(a.id)):
			grown += 1
	for id in ids:
		var a = c.agent(id)
		if a == null:
			return E_PERSON
		if bool(a.down):
			return E_PERSON_DOWN
		if a.has("sv"):
			return E_AWAY
		if _notable(c, id):
			return E_NOTABLE
	return E_LAST if grown < 1 else ""

static func _notable(c, aid: int) -> bool:
	return c.econ != null and c.econ.get("notables") != null and not c.econ.notables.of(aid).is_empty()

static func _squads_error(sim, c, pid: int, sqs: Array, load_: Dictionary) -> String:
	var heads := soldiers_in(load_)
	var A = sim.army
	var laden := {}                             # soldiers with goods of a town in hand: they bring them home first
	if sim.town_fight != null:
		for b in sim.town_fight.bags:
			for u in b.us:
				laden[int(u)] = true
	for s in sqs:
		if A == null or c.mil == null or not A.squads.is_live(s) \
				or int(A.squads.faction[s]) != AD.player_faction(pid) or A.squads.size(s) == 0:
			return E_SQUAD
		if A.supply.is_away(s):
			return E_SQUAD_AWAY
		for u in A.squads.members[s]:
			if not c.mil.sol.has(u):
				return E_SQUAD
			if int(A.mover[u]) != AD.Mover.FOOT or int(A.crew[u]) > 1 \
					or int(A.flags[u]) & (AD.F_FIXED | AD.F_VEHICLE | AD.F_CREW | AD.F_NAVAL | AD.F_AIRBORNE | AD.F_WHEELS) != 0 \
					or not ColonyArmy._crew_of(c.mil.sol[u]).is_empty():
				return E_VEHICLE
			if int(A.state[u]) != AD.St.IDLE and int(A.state[u]) != AD.St.MOVE:
				return E_SQUAD_BUSY
			if laden.has(int(u)) or A.discharge_block(u) != "":
				return E_SQUAD_BUSY
			if _notable(c, int(c.mil.sol[u][ColonyArmy.R_AGENT].id)):
				return E_NOTABLE
			heads += 1
	return E_SOLDIERS % MAX_SOLDIERS if heads > MAX_SOLDIERS and not sqs.is_empty() else ""

## Units of r nobody has claimed: not a hauler, not a buyer, not a family.
static func free_goods(c, r: int) -> int:
	var n := maxi(0, int(c.stock[r]) - int(c.stock_reserved[r]))
	return n if c.cit == null else mini(n, int(c.cit.held(0, r)))

static func _goods_error(c, goods: Array, load_: Dictionary) -> String:
	var n := goods_in(load_)
	for g in goods:
		n += int(g[1])
		if free_goods(c, int(g[0])) < int(g[1]):
			return E_GOODS % String(Defs.RES_NAMES[int(g[0])]).to_lower()
	return E_GOODS_MAX % MAX_GOODS if n > MAX_GOODS and not goods.is_empty() else ""

static func _lift_hero(sim, p) -> Dictionary:
	var out := {"name": p.name, "civ": p.civ, "color": int(p.color)}
	var was: int = sim._acting
	sim._enter_player(p)
	var bag := {}                           # the bag names its goods ("flour"), a load numbers them
	for k in sim.pack:
		bag[Defs.RES_IDS.find(String(k))] = int(sim.pack[k])
	out.merge({"hp": sim.hero_hp, "cold": sim.hero_cold, "air": sim.hero_air, "pack": _pairs(bag)})
	sim.pack = {}
	sim._enter_player(sim.players[was])
	sim.set_present(p.pid, false)
	sim._flush_hero()
	return out

## How far everybody's "born" in this town is ahead of the truth: more than 0 only while its player is away (families.gd).
static func _ahead(c) -> int:
	return int(c.families.rest_left) if c != null and c.families != null else 0

## A colonist's row for the trip: read only.
static func _person(sim, c, a: Dictionary) -> Dictionary:
	var id := int(a.id)
	var row := a.duplicate(true)
	for k in ["id", "x", "y", "px", "py", "b", "path", "task", "work", "wait", "sh", "inside", "born"]:
		row.erase(k)
	var out := {"a": row, "age": int(sim.tick) + _ahead(c) - int(a.get("born", int(sim.tick) + _ahead(c))), "fam": 0}
	if c.cit_host != null:
		for k in c.cit_host.AGENT_FIELDS:
			if k != "hun" and k != "mc":        # how hungry it is goes along; job, home and claims do not
				row.erase(k)
		out["fam"] = int(c.cit.household_of(id))
		var sk = c.cit.get("sk")
		if sk != null and id < sk.n:
			var day: int = c.cit_host.cit_day()
			var d := {"cred": int(sk.cred[id])}
			for f in SK_ROWS:
				var v: Array = []
				for s in sk.SK:
					var n := int(sk.get(f)[id * sk.SK + s])
					if (f == "last" and n >= 0) or (f == "dday" and n > 0):
						n = day - n                  # days ago
					elif f == "last" or f == "dday":
						n = -1                       # never
					v.append(n)
				d[f] = v
			out["sk"] = d
	if c.families != null:
		for e in c.families.pregnant:
			if int(e[2]) == id:
				out["baby"] = maxi(0, int(e[0]) - int(sim.tick))
	return out

## The town lets go of a colonist that is out of colony.agents already.
static func _leave(sim, c, a: Dictionary) -> void:
	var id := int(a.id)
	c._beds_tick = -1                       # (his bed is free this very tick)
	var o = c.orders
	if o != null:
		if o.has(id):
			o._stop(c, id)
			o.version += 1
		o._drop_probe(c, id)
	if c.families != null:
		for i in range(c.families.pregnant.size() - 1, -1, -1):
			if int(c.families.pregnant[i][2]) == id:
				c.families.pregnant.remove_at(i)
	if c.cit_host != null:
		c.cit_host.removed(a)
		c.cit._stats["deaths"] = maxi(0, int(c.cit._stats.get("deaths", 0)) - 1)   # it moved, it did not die

## A squad as a load holds it, without its men yet: what is in its packs, how it stands.
static func squad_out(sim, s: int, lo: Array) -> Dictionary:
	var A = sim.army
	var out := {"men": [], "food": [], "lo": lo.duplicate(), "form": int(A.squads.form[s]), "stance": int(A.squads.stance[s])}
	for id in Array(A.supply.res_ids):
		var cap: int = A.supply.cap_of(s, String(id))
		if cap > 0:
			out.food.append([String(id), int(A.supply.amount(s, String(id), int(sim.tick))), cap])
	return out

static func unit_out(A, u: int) -> Dictionary:
	var unit := {"kind": int(A.kind[u])}
	for f in UNIT_ROWS:
		unit[f] = int(A.get(f)[u])
	return unit

## A soldier of a load stands on the map again, at SUB (px, py). His unit id.
static func unit_in(A, unit: Dictionary, fac: int, px: int, py: int, sq: int) -> int:
	var u: int = A.spawn(int(unit.kind), fac, px, py, sq)
	for f in UNIT_ROWS:
		var col: PackedInt32Array = A.get(f)
		col[u] = int(unit[f])
		A.set(f, col)
	return u

## The packs of squad sq hold what they held in the load, not a free refill, and the squad is in the field from tick
## `now` on: in its own town army.gd _sup_home makes it home and full again.
static func packs_in(A, sq: int, food: Array, now: int) -> void:
	var P = A.supply
	var h: int = P._sq[sq]
	P._settle(h, now)
	for row in food:
		var id := String(row[0])
		if P.ensure_res(id) >= 0:
			var k: int = h * P.R + P.res_index(id)
			P.cap[k] = int(row[2])
			P.amt[k] = int(row[1])
	if P.away_t[h] < 0:
		P.away_t[h] = now
		P._ins(P._away, sq)
	P.stamp[h] = now
	P.out[h] = 0
	P.out_t[h] = -1
	P._mark_out(h, now)
	P._write_squad(h)

## A whole squad: each soldier's row, training, kit and colonist, and what the squad's packs hold. It packs as for a march
## (supply.set_home): the rounds its guns need come out of the town's store.
static func _lift_squad(sim, c, s: int) -> Dictionary:
	var A = sim.army
	var m = c.mil
	A.supply.set_home(s, false, int(sim.tick))
	var out := squad_out(sim, s, m.lo.get(s, []))
	for u in (A.squads.members[s] as PackedInt32Array).duplicate():
		var r: Array = m.sol[u]
		var a: Dictionary = r[ColonyArmy.R_AGENT]
		var grad := int(r[ColonyArmy.R_GRAD])
		out.men.append({"cls": int(r[ColonyArmy.R_CLS]), "ago": int(sim.tick) - int(r[ColonyArmy.R_T0]),
			"left": -1 if grad < 0 else maxi(0, grad - int(sim.tick)), "kit": ColonyArmy._kit_of(r).duplicate(),
			"unit": unit_out(A, u), "who": _person(sim, c, a)})
		m.sol.erase(u)                          # before army.kill: the death hook then finds no record
		A.kill(u)
		_leave(sim, c, a)
	m.lo.erase(s)
	m._refresh_grad()
	if m.is_empty():
		c.mil = null
	return out

# --- Onto the planet ---------------------------------------------------------------------------------------------------

## What put() may take for granted (`how`, added up): the ship comes down on the player's own pad or stands there already;
## the town's cap does not matter here; nobody is told that a ship has landed.
const SURE := 1
const ROOM := 2
const QUIET := 4

## The player's own landing pad with room for a ship, as the tile the ship stands on; (-1, -1) = none. `skip`: not these.
static func pad_at(sim, pid: int, skip := []) -> Vector2i:
	for id: int in Pad.of(sim, pid):
		if id in skip:
			continue
		var b: Dictionary = sim.player(pid).colony.building(id)
		if Pad.can_put(sim, b) == "":
			return middle(b)
	return Vector2i(-1, -1)

## The middle tile of a building.
static func middle(b: Dictionary) -> Vector2i:
	var sz: Vector2i = Defs.bdef(b.kind).size
	return Vector2i(posmod(int(b.x) + sz.x / 2, Defs.WORLD_W), int(b.y) + sz.y / 2)

## The player's own finished pad that covers this tile, 0 = none.
static func pad_under(sim, pid: int, at: Vector2i) -> int:
	for id: int in Pad.of(sim, pid):
		var b: Dictionary = sim.player(pid).colony.building(id)
		var sz: Vector2i = Defs.bdef(b.kind).size
		if posmod(at.x - int(b.x), Defs.WORLD_W) < sz.x and at.y >= int(b.y) and at.y < int(b.y) + sz.y:
			return id
	return 0

## The tile a ship really lands on: the chosen one, else the pad; (-1, -1) = none.
static func spot_for(sim, pid: int, at: Vector2i) -> Vector2i:
	return Vector2i(posmod(at.x, Defs.WORLD_W), at.y) if at.x >= 0 else pad_at(sim, pid)

## Is there no room in this player's town for the people and squads of this load? It is over the cap already. A town that
## filled up while they were gone still takes one ship's people (200 -> at most 220); over the cap ships can't grow it.
static func crowded(sim, pid: int, load_: Dictionary) -> bool:
	var p = sim.player(pid)
	return p != null and p.colony != null and (not (load_.get("people", []) as Array).is_empty() or load_.has("squads")) \
		and p.colony.population() > Defs.POP_MAX

## Is this a load that needs a town, with nobody aboard who can build one? Where his town is gone no tile takes it.
static func no_founder(load_: Dictionary) -> bool:
	return (load_.has("people") or load_.has("squads") or load_.has("goods")) \
		and not (load_.get("people", []) as Array).any(func(e): return Families.can_work(e.a))

## Would put() land this load here? Read only: "" or why not. It is the whole load or nothing; when it says E_POP and the
## hero is aboard, flights.gd lets him out alone.
static func put_error(sim, pid: int, load_: Dictionary, at := Vector2i(-1, -1), how := 0) -> String:
	if load_.is_empty():
		return E_EMPTY
	var p = sim.player(pid)
	if p == null and (pid != sim.players.size() or pid >= Player.MAX or not sim.joining.is_empty()):
		return E_FULL
	if p != null and p.present and load_.has("hero"):
		return E_THERE
	var spot := spot_for(sim, pid, at)
	if spot.x < 0:
		return E_PICK
	var pad := pad_at(sim, pid)
	if how & SURE == 0 and (pad.x < 0 or spot != pad):
		var rep: Dictionary = Landing.report(sim, spot.x, spot.y, p)
		if not rep.ok:
			return String(rep.why)
	var c = p.colony if p != null else null
	if c == null:
		return E_FOUND if no_founder(load_) else ""
	if not (load_.has("people") or load_.has("squads") or load_.has("goods")):
		return ""
	if how & ROOM == 0 and crowded(sim, pid, load_):
		return E_POP
	if how & SURE != 0:
		return ""
	if maxi(absi(Defs.wrap_dx(spot.x, c.home.x)), absi(spot.y - c.home.y)) > NEAR:
		return E_FAR % NEAR
	return "" if c.crate_reach(spot, NEAR) else E_CUT

## The clear ground nearest to the player's crate where put() would land this load, (-1, -1) = none (or no town there).
## Read only. For a ship whose player picked nothing, and for the "land at my town" button.
static func near_town(sim, pid: int, load_: Dictionary, how := 0) -> Vector2i:
	var p = sim.player(pid)
	if p == null or p.colony == null:
		return Vector2i(-1, -1)
	var no := {}                           # 4 by 4 blocks that already answered no: their neighbours say the same
	# put_error() asks this last, after counting the room round the tile, which takes seconds for a town walled off from
	# all the clear ground. The same tiles say no either way.
	var walk: bool = how & SURE == 0 and (load_.has("people") or load_.has("squads") or load_.has("goods"))
	for d in NEAR + 1:
		for oy in range(-d, d + 1):
			for ox in range(-d, d + 1, 1 if absi(oy) == d or d == 0 else 2 * d):
				var q := Vector2i(posmod(p.colony.home.x + ox, Defs.WORLD_W), p.colony.home.y + oy)
				var k := Vector2i(q.x >> 2, q.y >> 2)
				if no.has(k) or not Landing._clear5(sim.world, q.x, q.y):
					continue
				if walk and not p.colony.crate_reach(q, NEAR):
					no[k] = true
					continue
				var why := put_error(sim, pid, load_, q, how)
				if why == "":
					return q
				if why in [E_EMPTY, E_THERE, E_POP]:      # no tile would help
					return Vector2i(-1, -1)
				no[k] = true
	return Vector2i(-1, -1)

## Land a load for player pid at tile `at` ((-1, -1) = on the pad). His first landing with colonists founds his town
## there: a crate and what the ship carried, no gifts. A hero alone just stands there. "" or why not. Goods the
## stores have no room for stay in `load_`; otherwise it is {} afterwards. `who` {name, civ, color}: a player this
## planet has never seen, when his hero is not aboard. `who.jobs`: whether a town founded here has wage jobs.
static func put(sim, pid: int, load_: Dictionary, at := Vector2i(-1, -1), who := {}, how := 0) -> String:
	var why := put_error(sim, pid, load_, at, how)
	if why != "":
		return why
	var spot := spot_for(sim, pid, at)
	var hero: Dictionary = load_.get("hero", {})
	var town: bool = load_.has("people") or load_.has("squads") or load_.has("goods")
	var p = sim.player(pid)
	if p == null:
		var w: Dictionary = hero if not hero.is_empty() else who
		p = sim.add_visitor(String(w.get("name", "")), String(w.get("civ", "")), int(w.get("color", 0)), spot)
		sim.set_present(pid, false)
	if town and p.colony == null:
		_found(sim, p, spot, who.get("jobs"))
	if not hero.is_empty():
		_put_hero(sim, p, hero, spot if p.colony == null else _tiles(p.colony, spot, 1)[0])
		load_.erase("hero")
	if town:
		var c = p.colony
		var fam := {}                           # family number aboard -> a colonist of it already here
		var tiles := _tiles(c, spot, (load_.get("people", []) as Array).size() + soldiers_in(load_))
		var i := 0
		var lived: int = c.population()
		for e in load_.get("people", []):
			var a := _arrive(sim, c, e, tiles[i % tiles.size()], fam)
			a.task = {"k": "wander", "s": "go", "t": Defs.tkey(c.home.x, c.home.y)}
			i += 1
		load_.erase("people")
		for s in load_.get("squads", []):
			i = _put_squad(sim, c, pid, s, tiles, i, fam)
		load_.erase("squads")
		sim.note_away(pid, "came", i, "")
		c.note_moved(Defs.RES_COUNT, lived - int(c.population()))
		unload(sim, pid, load_)
	if how & QUIET == 0:
		sim.event("Your ship has landed.", pid)
	return ""

## Goods left aboard a landed ship go into the stores as far as they fit. Returns how many moved.
static func unload(sim, pid: int, load_: Dictionary) -> int:
	var p = sim.player(pid)
	if p == null or p.colony == null:
		return 0
	var moved := 0
	var left: Array = []
	for g in load_.get("goods", []):
		var got: int = p.colony.deposit_goods(int(g[0]), int(g[1]))
		moved += got
		if got < int(g[1]):
			left.append([int(g[0]), int(g[1]) - got])
	if left.is_empty():
		load_.erase("goods")
	else:
		load_["goods"] = left
	return moved

## A town with a crate and nothing in it: what add_player does, without the landing party and its supplies (the ship
## brought them). Citizens: the party counts as landed, so none comes on the next step. `jobs`: wage jobs on or off, null =
## as any new world. Before anybody steps off, or their skills would find no place here.
static func _found(sim, p, spot: Vector2i, jobs = null) -> void:
	var here: bool = p.present
	var map = p.explore                     # what he has seen here and his waypoints: a founding would start them anew
	sim._flush_hero()
	var at := [p.hero.x, p.hero.y, p.hero.prev_x, p.hero.prev_y]
	sim._found_colony(p, spot)
	p.founded = sim.tick
	var c = p.colony
	if c.cit_host != null:
		if jobs != null:
			c.cit_host._jobs_new = bool(jobs)
		c.cit_host.land_town([])
	else:
		c.agents.clear()
		c.stock.fill(0)
	var was: int = sim._acting
	sim._enter_player(p)
	if here:                                # he is walking about on this planet: he stays where he is
		sim.hero_x = at[0]
		sim.hero_y = at[1]
		sim.prev_x = at[2]
		sim.prev_y = at[3]
	if map != null:
		sim.explore = map
		sim.explored = map.masks
	sim.explore.hero_on = here
	sim._reveal()
	sim.explore.sync_home(sim)
	sim._enter_player(sim.players[was])
	if sim.relations != null:
		sim.relations.colony_founded(p.pid, sim.tick)
	if sim.raids != null:
		sim.raids.set_colony(p.pid, c.home.x, c.home.y, 0, 0, sim.tick, false)
	if sim.relations != null and sim.raids != null:   # its owner may be out of the game: sheltered until he is back
		if sim.online(p.pid):
			sim.relations.set_presence(p.pid, true, sim.tick)
		else:
			sim.relations.shelter(p.pid, sim.tick)
		var o: int = p.pid * Relations.K_N
		sim.raids.restore_presence(p.pid, sim.relations.cols[o + Relations.K_ONLINE] == 1,
			sim.relations.cols[o + Relations.K_OFF_SINCE], sim.relations.cols[o + Relations.K_BACK_UNTIL], sim.tick)

static func _put_hero(sim, p, h: Dictionary, spot: Vector2i) -> void:
	sim.set_present(p.pid, true)
	var was: int = sim._acting
	sim._enter_player(p)
	sim._place_visitor(spot)
	sim.hero_hp = clampi(int(h.hp), 1, Defs.HERO_HP)
	sim.hero_cold = int(h.cold)
	sim.hero_air = int(h.air)
	var pack: Dictionary = sim.pack.duplicate()
	for g in h.pack:
		var k: String = Defs.RES_IDS[int(g[0])]
		pack[k] = int(pack.get(k, 0)) + int(g[1])
	sim.pack = pack
	sim._enter_player(sim.players[was])
	sim._flush_hero()

## Up to n open tiles round the ship, nearest first; at least the ship's own.
static func _tiles(c, spot: Vector2i, n: int) -> Array:
	var out: Array = []
	for off: Vector2i in c._rings(6):
		if out.size() >= n:
			break
		var q := Vector2i(posmod(spot.x + off.x, Defs.WORLD_W), spot.y + off.y)
		if c.world.passable(q.x, q.y) and c.crate_reach(q, NEAR):
			out.append(q)
	return out if not out.is_empty() else [spot if c.world.passable(spot.x, spot.y) else c.home]

## A colonist steps off the ship: a new id, everything else as it was. In colony.agents and in a household.
static func _arrive(sim, c, e: Dictionary, tile: Vector2i, fam: Dictionary) -> Dictionary:
	var a: Dictionary = c._new_agent(tile)
	a.merge((e.a as Dictionary).duplicate(true), true)
	a.born = int(sim.tick) + _ahead(c) - int(e.age)
	c.agents.append(a)
	c._beds_tick = -1
	var id := int(a.id)
	if c.cit_host != null:
		var f := int(e.fam)
		c.cit_host.added(a, int(fam.get(f, 0)) if f > 0 else 0, true)
		if f > 0 and not fam.has(f):
			fam[f] = id
		var sk = c.cit.get("sk")
		if sk != null and e.has("sk"):
			var day: int = c.cit_host.cit_day()
			sk._grow(id)
			for k in SK_ROWS:
				var to = sk.get(k)
				for s in sk.SK:
					var n := int(e.sk[k][s])
					if k == "last":
						n = -1 if n < 0 else maxi(0, day - n)
					elif k == "dday":
						n = 0 if n < 0 else maxi(0, day - n)
					to[id * sk.SK + s] = n
				sk.set(k, to)
			sk.cred[id] = int(e.sk.cred)
			sk.pct[id] = 0                         # sent to the town again at the next daily pass
	if e.has("baby") and c.families != null:
		c.families.pregnant.append([int(sim.tick) + int(e.baby), 0, id])
	return a

static func _put_squad(sim, c, pid: int, s: Dictionary, tiles: Array, i: int, fam: Dictionary) -> int:
	var A = sim.army
	if c.mil == null:
		c.mil = load(ColonyArmy.SELF_PATH).new()
	var sq: int = A.squads.create(AD.player_faction(pid))
	A.squads.form[sq] = int(s.form)
	A.squads.stance[sq] = int(s.stance)
	for v in s.men:
		var a := _arrive(sim, c, v.who, tiles[i % tiles.size()], fam)
		i += 1
		c.agents.erase(a)                      # a soldier keeps its household but is no worker
		c._beds_tick = -1
		var u := unit_in(A, v.unit, AD.player_faction(pid), int(a.x), int(a.y), sq)
		c.mil.sol[u] = [int(v.cls), 0, int(sim.tick) - int(v.ago),
			-1 if int(v.left) < 0 else int(sim.tick) + int(v.left), a, (v.kit as Array).duplicate(), []]
	packs_in(A, sq, s.food, int(sim.tick))
	if Defs.tile_dist(tiles[0], c.home) <= Defs.COLONY_RADIUS:   # (a new squad has no leader yet: _sup_home would say home anywhere)
		A._sup_home(sq, int(sim.tick))        # in its own town it is home at once, not a second later: it can board again
	if not (s.lo as Array).is_empty():
		c.mil.lo[sq] = (s.lo as Array).duplicate()
	c.mil._refresh_grad()
	return i

# --- With a ship row ---------------------------------------------------------------------------------------------------
# What the universe calls: the row's phase and its load change together. `ships` is a sim/space/ship.gd object.

## Is ship id player pid's, and does it stand on (or fly to) planet `body`? -1 = the caller has looked. "" or why not.
static func ship_error(ships, id: int, pid: int, body: int) -> String:
	var r: Dictionary = ships.ship(id)
	if r.is_empty():
		return ships.E_NO_SHIP
	if pid >= 0 and int(r.pid) != pid:
		return E_NOT_YOURS
	if body >= 0 and body != int(r.from if int(r.ph) == ships.Ph.LOADING else r.to):
		return E_ELSEWHERE
	return ""

## Load what `want` lists into ship id, standing on the planet `sim`. "" or why not.
static func load_ship(ships, id: int, sim, want: Dictionary, pid := -1, body := -1) -> String:
	var no := ship_error(ships, id, pid, body)
	if no != "":
		return no
	var r: Dictionary = ships.ship(id)
	if int(r.ph) != ships.Ph.LOADING:
		return ships.E_NOT_LOADING
	return lift(sim, int(r.pid), want, r.load)

## Ship id is over the planet `sim`: land it at its chosen tile, else on the player's pad. "" or why not.
static func land_ship(ships, id: int, sim, now: int, who := {}, body := -1, how := 0) -> String:
	var no := ship_error(ships, id, -1, body)
	if no != "":
		return no
	var r: Dictionary = ships.ship(id)
	var ph: int = ships.phase(r, now)
	if ph != ships.Ph.WAITING:
		return ships.E_NOT_LEFT if ph == ships.Ph.LOADING else (ships.E_FLYING if ph == ships.Ph.WAY else ships.E_OVER)
	var why := put(sim, int(r.pid), r.load, ships.spot(r), who, how)
	if why == "":
		r.ph = ships.Ph.LANDED
	return why

## Ship id never arrives. home_sim: the planet of nearest_home(), only needed when the hero is aboard.
static func lose_ship(ships, id: int, home_sim) -> String:
	var r: Dictionary = ships.ship(id)
	if r.is_empty():
		return ships.E_NO_SHIP
	if int(r.ph) != ships.Ph.WAY:
		return ships.E_NOT_LEFT if int(r.ph) == ships.Ph.LOADING else ships.E_OVER
	var why := lose(home_sim, int(r.pid), r.load)
	if why == "":
		r.ph = ships.Ph.LOST
	return why

# --- Lost --------------------------------------------------------------------------------------------------------------

## The body of the player's town nearest to `from`, -1 none. sims: {body id: Sim}.
static func nearest_home(gal, sims: Dictionary, pid: int, from: int) -> int:
	var Ship = load("res://sim/space/ship.gd")
	var best := -1
	var bd := 0
	var ks: Array = sims.keys()
	ks.sort()
	for b in ks:
		var p = sims[b].player(pid)
		if p == null or p.colony == null or p.defeated:
			continue
		var d: int = 0 if int(b) == from else Ship.trip_ticks(gal, from, int(b))
		if best < 0 or d < bd:
			best = int(b)
			bd = d
	return best

## A hero knocked out on planet `sim` gets up in his town on `there`, healthy and with his bag.
static func get_up(sim, there, pid: int) -> void:
	var p = sim.player(pid)
	var was: int = sim._acting
	sim._enter_player(p)
	sim.hero_down = 0
	sim.hero_hp = Defs.HERO_HP
	sim._enter_player(sim.players[was])
	var h := _lift_hero(sim, p)
	var q = there.player(pid)
	_put_hero(there, q, h, q.colony.home)
	was = there._acting
	there._enter_player(q)
	there.hero_down = 0
	there._respawn()
	there._enter_player(there.players[was])
	there._flush_hero()

## The ship is gone, with everything and everyone in it but the hero: he is back at his town in `home_sim`, healthy and
## with empty hands. "" or why not (then nothing changed).
static func lose(home_sim, pid: int, load_: Dictionary) -> String:
	if load_.has("hero"):
		var p = home_sim.player(pid) if home_sim != null else null
		if p == null:
			return E_PLAYER
		if p.present:
			return E_THERE
		home_sim.set_present(pid, true)
		var was: int = home_sim._acting
		home_sim._enter_player(p)
		if p.colony == null:                # no town anywhere: where his game would start
			home_sim._place_visitor(Player.land_point(home_sim.seed, 0, home_sim.world.gen))
		home_sim._respawn()
		home_sim._enter_player(home_sim.players[was])
		home_sim._flush_hero()
	load_.clear()
	return ""
