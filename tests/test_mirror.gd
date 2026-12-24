extends RefCounted
## Lane mirror-audit: a machine that has just loaded the host's save (a friend who joins, a resync) must hold what the
## host holds, or the same orders give two different worlds. tools/mirror_audit.gd is the wide search over the
## recorded worlds; here are the faults it found, one small case each.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Orders = preload("res://sim/orders.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Look = preload("res://sim/look.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const FT = preload("res://tests/test_first_turn.gd")
const Walk = preload("res://tests/mirror_walk.gd")
const Known = preload("res://tests/mirror_known.gd")

static func _both(h, l, cmds: Array) -> void:
	for s in [h, l]:
		for c in cmds:
			var cc: Dictionary = c.duplicate(true)
			cc["tick"] = s.tick
			s.enqueue(cc)
		s.apply_due()

## Both play on; "" = equal all the way.
static func _on(h, l, steps := 40) -> String:
	var d := FT._apart(h, l)
	if d != "":
		return "right after the orders " + d
	for i in steps:
		h.step()
		l.step()
		if i == 0 or i == steps - 1:
			d = FT._apart(h, l)
			if d != "":
				return "%d steps later %s" % [i + 1, d]
	return ""

# --- answers remembered for one tick ------------------------------------------------------------------------

## What a family's review or the sunrise in the last step leaves behind: the crew's places, counted in a step. (A
## played town had it: "test_first_turn_crew_orders" looks for the turn, here it is asked by hand.)
static func _counted(h, forget := true) -> int:
	Look.on = Look.STEP
	var n: int = h.colony.cit.crew_places()
	if forget and h.has_method("_forget_tick"):
		h._forget_tick()             # the end of a step does this since the repair
	Look.on = Look.LOOK
	return n

## The public food carries more crew places than set at the pay of 5 meals; the player raises the pay to 20, it
## carries no more than the set ones. The host must not call the families to places counted at the old pay.
func test_mirror_crew_pay_after_a_count(t) -> void:
	var h = FT._load(FT._families(""))
	var cit = h.colony.cit
	for i in 6000:
		if cit.crew_ids().size() >= 1:
			break
		h.step()
	var crew: int = cit.crew_ids().size()
	for r in Defs.FOOD_EAT_ORDER:       # public food for 4 days of 6 people's pay
		var got: int = cit.take(0, int(r), cit.held(0, int(r)))
		h.colony.stock[int(r)] -= got
	h.colony.stock[Defs.Res.FOOD] += 130
	cit.deposit(0, Defs.Res.FOOD, 130)
	h.colony.cit_host._bank_tick = -1
	var n := _counted(h)
	print("  [mirror] tick %d: crew %d, places %d" % [h.tick, crew, n])
	t.check(crew >= 1 and n > crew, "the case is set up: crew %d, places %d" % [crew, n])
	var l = FT._load(SaveSystem.to_json(h, 1))
	Walk.seat(l)
	_both(h, l, [{"type": "cit_crew", "slots": crew, "pay": 20}])
	var parted := _on(h, l)
	t.check(parted == "", "MIRROR crew pay after a count: %s" % parted)

## A town with its charter: new public camps, not staffed yet, count as crew places; the player takes them down and
## touches the crew panel in the same turn. The host must not hire people for camps that are gone. First the case with
## the remembered count left standing, as before the repair: there the two games have to part, or it proves nothing.
func test_mirror_crew_after_a_camp_goes(t) -> void:
	var kept := _camps_go(t, false)
	t.check(kept != "", "the case can part: with the old count kept the two games stay equal")
	print("  [mirror] camps, old count kept: %s" % kept)
	var parted := _camps_go(t, true)
	t.check(parted == "", "MIRROR crew after a camp goes: %s" % parted)

static func _camps_go(t, forget: bool) -> String:
	var h = FT._load(FT._families(Sandbox.START_TOWN))
	var ids := []
	for i in 3:
		ids.append_array([FT._built(h.colony, "forager"), FT._built(h.colony, "woodcutter")])
	h.colony.cit_host._psj_tick = -1
	var n := _counted(h, forget)
	var crew: int = h.colony.cit.crew_ids().size()
	var idle: int = h.colony.cit_host.cit_idle_adults().size()
	print("  [mirror] charter: crew %d, places %d, idle %d, camps %s" % [crew, n, idle, ids])
	t.check(n > crew and idle > 0 and not ids.has(0), "the case is set up: crew %d, places %d, idle %d" % [crew, n, idle])
	var l = FT._load(SaveSystem.to_json(h, 1))
	Walk.seat(l)
	var cmds := []
	for id in ids:
		cmds.append(Commands.deconstruct(0, id))
	cmds.append({"type": "cit_crew", "slots": 1, "pay": DC.CREW_PAY_DEFAULT})
	_both(h, l, cmds)
	return _on(h, l)

# --- two big work areas while the game is paused ------------------------------------------------------------

## Paused, the host marks a big area; a friend joins; the host marks another one. The number of tiles new areas list
## in one tick is limited, and the first area had used it up on the host only.
func test_mirror_two_big_areas_paused(t) -> void:
	var h = FT._load(FT._families(""))
	for i in 5:
		h.step()
	var o: Vector2i = h.colony.home
	h.enqueue(Commands.set_paused(h.tick, true))
	h.apply_due()
	t.check(h.paused, "the game is paused")
	var one := Orders.cmd_area(h.tick, "clear", o.x - 60, o.y - 60, o.x + 3, o.y + 3, [])
	h.enqueue(one)
	h.apply_due()
	var l = FT._load(SaveSystem.to_json(h, 1))
	Walk.seat(l)
	print("  [mirror] scan spent %d, loaded %d" % [h.colony.orders.scan_spent, l.colony.orders.scan_spent])
	_both(h, l, [Orders.cmd_area(h.tick, "clear", o.x, o.y - 60, o.x + 63, o.y + 3, [])])
	var parted := FT._apart(h, l)
	for s in [h, l]:
		s.paused = false
	if parted == "":
		parted = _on(h, l)
	t.check(parted == "", "MIRROR two big areas while paused: %s" % parted)

# --- a count made at one time, made again by a load ----------------------------------------------------------

const DE = preload("res://sim/econ/defs_econ.gd")
const L5 = preload("res://tests/test_econ_l5.gd")

## The stock market's mood takes the year's bankruptcies per company. The host kept the number of companies from the
## last quarter's end, a load counted them anew: with companies founded since, the two moods (saved, part of every
## share price) part at the next day's end, with no order given at all.
func test_mirror_exchange_company_count(t) -> void:
	var l5 = L5.new()
	var h = l5._open_econ(13)[0]
	t.check(h.exchange.is_open, "the case is set up: the exchange is open")
	h.stats.force[DE.Ind.BANKRUPT_Y] = 3
	for i in 3:                          # one of them is looked at on each day of the quarter
		l5._firm(h, "bakery", 3000000, 50000000)
	l5._days(h, 27, 28)
	var l = l5._econ(13, 3000)[0]
	for k in ["pq", "rq", "eq", "ser", "dead", "stake", "dirs", "next_ser"]:
		var v = h.firms.get(k)
		l.firms.set(k, v.duplicate(true) if typeof(v) == TYPE_DICTIONARY else v)
	l.stats.force = h.stats.force.duplicate()
	l.from_dict(JSON.parse_string(JSON.stringify(h.to_dict())))
	print("  [mirror] companies: host %d, loaded %d" % [h.exchange.n_alive, l.exchange.n_alive])
	t.check(l.canonical() == h.canonical(), "equal right after the load")
	for d in range(28, 34):
		l5._days(h, d, d + 1)
		l5._days(l, d, d + 1)
		var a: Array = [Array(h.exchange.mac), h.exchange.index()]
		var b: Array = [Array(l.exchange.mac), l.exchange.index()]
		var same: bool = JSON.stringify(h.exchange.to_dict()) == JSON.stringify(l.exchange.to_dict())
		t.check(same, "MIRROR exchange company count: day %d, mood and index host %s, loaded %s" % [d, a, b])
		if not same:
			break

# --- a way that is still being looked for ---------------------------------------------------------------------

## A long way is looked for over several ticks. A site goes down on the ground already looked at, then a friend joins:
## his machine looks again from the start, on the ground of today. The host must not go on with the old ground.
func test_mirror_way_search_over_new_site(t) -> void:
	var base: String = FT.new()._small(t)
	var cases := 0
	var parted := []
	for i in 48:
		if cases >= 6:
			break
		var h = FT._load(base)
		var c = h.colony
		var dir: Vector2i = [Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0),
			Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1)][i % 8]
		var to: Vector2i = c.home + dir * (24 + 12 * (i / 8))
		var ids := []
		for a in c.agents:
			ids.append(int(a.id))
		h.enqueue({"type": "order", "tick": h.tick, "op": "target", "ids": ids, "x": to.x, "y": to.y})
		var id := 0
		for k in 12:
			h.step()
			id = _searching(c, 150)
			if id != 0:
				break
		if id == 0:
			continue
		var site := _site_on_way(c, c.orders._probes[id])
		if site.is_empty():
			continue
		h.enqueue(Commands.place(h.tick, site[0], site[1], site[2]))
		var had: int = c.buildings.size()
		h.step()
		if c.buildings.size() == had or _searching(c, 1) != id:
			continue
		cases += 1
		var l = FT._load(SaveSystem.to_json(h, 1))
		Walk.seat(l)
		var got := ""
		for k in 8:
			if got == "":
				got = _on(h, l, 15)
		print("  [mirror] way %d to %s, %s on it: %s" % [i, to, site, got])
		if got != "":
			parted.append(got)
	t.check(cases >= 2, "the case is set up: %d ways" % cases)
	t.check(parted.is_empty(), "MIRROR way search over a new site: %d of %d parted, first %s" % [parted.size(), cases,
		parted[0] if not parted.is_empty() else ""])

## Who has a search under way that has looked at `least` tiles or more (0 = nobody).
static func _searching(c, least: int) -> int:
	for id in c.orders._probes:
		if int(c.orders._probes[id].n) >= least:
			return id
	return 0

## A site that can go down on the best way found so far: [kind, x, y].
static func _site_on_way(c, st: Dictionary) -> Array:
	if st.heap.is_empty():
		return []
	var way: Array = Pathfind._unwind(st.parent, st.seq[int(st.heap[0]) & 0xffffff], int(st.n0), st.start)
	for j in range(way.size() / 2, 2, -1):
		var p := Defs.key_tile(int(way[way.size() - j]))
		for kind in ["house", "woodcutter", "forager"]:
			for off in [Vector2i.ZERO, Vector2i(-1, 0), Vector2i(0, -1), Vector2i(-1, -1)]:
				if c.placement_error(kind, posmod(p.x + off.x, Defs.WORLD_W), p.y + off.y) == "":
					return [kind, posmod(p.x + off.x, Defs.WORLD_W), p.y + off.y]
	return []

# --- nothing new that a load leaves out ------------------------------------------------------------------------

## Stamped with a tick on the host and not on the loaded one, and that is safe: they are stamped with sim.tick, which
## has moved on before the first order of a turn asks.
const STAMPS := ["host_colony.gd:_lit_tick", "host_colony.gd:_need_tick", "host_colony.gd:_need_tick2",
	"host_colony.gd:_mk_tick", "host_colony.gd:_mk_tick2",
	"host_colony.gd:_fr_tick", "host_colony.gd:_fr_tick2"]

## Not a stamp: ticks since the hero was last hurt, the same number as the clock while nobody has hurt him. The live count
## is sim.hero_calm, which is saved; Hero.calm is its copy, brought up to date (_flush_hero) before anything reads it.
const COUNTS := ["hero.gd:calm"]

## {"file.gd:name": true} of tests/mirror_known.gd.
static func _known() -> Dictionary:
	var out := {}
	for g in Known.KNOWN:
		for f in g[1]:
			for n in String(g[1][f]).split(" ", false):
				out[f + ":" + n] = true
	return out

## "army.gd:rows[*].x (order)" -> "army.gd:rows".
static func _name(key: String) -> String:
	var at := key.rfind(":")
	var n := key.substr(at + 1)
	for stop in ["[", " ", "."]:
		n = n.get_slice(stop, 0)
	return key.get_slice(":", 0) + ":" + n

## What the loaded one holds otherwise than the host: [names nobody has looked at yet, ticks remembered on the host only].
static func _news(h, l, known: Dictionary) -> Array:
	var names := {}
	var stamps := {}
	var clocks := [str(h.tick), str(h.tick - 1)]
	if h.army.now > 0:   # 0 = no army has ticked yet: not a clock, and every plain 0 would look like one
		clocks.append(str(h.army.now))
	var rows: Dictionary = Walk.diff(h, l)
	for key in rows:
		var r: Dictionary = rows[key]
		var n := _name(key)
		var row := "%s (%s: host %s, loaded %s)" % [n, r.at, r.host, r.load]
		if not known.has(n) and not names.has(n):
			names[n] = row
		if h.tick > 1000 and String(r.host) in clocks and not STAMPS.has(n) and not COUNTS.has(n):
			stamps[n] = row
	return [names, stamps]

func _mirror_world(t, what: String, h) -> void:
	t.check(h != null, "%s: the world is there" % what)
	if h == null:
		return
	var known := _known()
	var l = FT._load(SaveSystem.to_json(h, 1))
	t.check(l != null, "%s: the save loads" % what)
	if l == null:
		return
	var parted := ""
	for part in ["at the load", "60 steps on"]:
		var got := _news(h, l, known)
		for n in got[0]:
			print("  [mirror] NEW %s %s: %s" % [what, part, got[0][n]])
		t.check(got[0].is_empty(), "MIRROR %s, %s: not in the save and not in tests/mirror_known.gd: %s" % [what, part,
			", ".join(PackedStringArray(got[0].keys()))])
		t.check(got[1].is_empty(), "MIRROR %s, %s: a tick only the host remembers (Sim._forget_tick has to drop it): %s" % [
			what, part, ", ".join(PackedStringArray(got[1].values()))])
		if part == "at the load":
			parted = _on(h, l, 60)
	t.check(parted == "", "MIRROR %s: the two games part: %s" % [what, parted])

static func _friend(s) -> void:
	var o: Vector2i = s.players[0].colony.home
	if s.add_player("Friend", "Folk", 1) == null:
		s.add_player("Friend", "Folk", 1, s.find_landing(posmod(o.x + 300, Defs.WORLD_W), o.y))

static func _played(s, steps: int):
	for i in steps:
		s.step()
	return s

func test_mirror_nothing_new_families(t) -> void:
	var h = FT._load(FT._families(""))
	_friend(h)
	_mirror_world(t, "families and a friend", _played(h, 1500))

func test_mirror_nothing_new_charter(t) -> void:
	_mirror_world(t, "a town with its charter", _played(FT._load(FT._families(Sandbox.START_TOWN)), 1500))

func test_mirror_nothing_new_army_at_the_town(t) -> void:
	var h = load("res://tests/test_civ_war.gd")._here(t)[0]
	h._raids_rebuild()
	_mirror_world(t, "an army at the town", _played(h, 200))

func test_mirror_nothing_new_siege(t) -> void:
	var tt = load("res://tests/test_town_fight.gd")
	var w: Array = tt._siege(t)
	tt._troops(w[0], 48, w[3], w[4])
	w[0]._raids_rebuild()
	_mirror_world(t, "a siege", _played(w[0], 200))

## The two checks above can go red: a name taken off the list, and a count stamped with the host's tick.
func test_mirror_check_can_go_red(t) -> void:
	var h = _played(FT._load(FT._families("")), 1500)
	var l = FT._load(SaveSystem.to_json(h, 1))
	var known := _known()
	var name := ""
	for key in Walk.diff(h, l):
		if known.has(_name(key)):
			name = _name(key)
			break
	known.erase(name)
	var before := _news(h, l, known)
	t.check(name != "" and before[0].has(name), "a name that is not on the list is told: '%s'" % name)
	t.check(before[1].is_empty(), "no tick is told before one is put there: %s" % [before[1].values()])
	h.colony.cit_host._bank_tick = h.colony.tick
	t.check(_news(h, l, known)[1].has("host_colony.gd:_bank_tick"), "a tick only the host remembers is told")
