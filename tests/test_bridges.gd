extends RefCounted
## v0.2.2 bridges (sim/bridges.gd): drag placement bank to bank with plain reasons, the per-tile price, the deck
## (GRAVEL terrain + world.decks) people path across, the way around when there is no bridge, a bridge removed with a
## colonist on it, upgrade in place (old deck stays open) and cancel, vehicle deck levels, hit points, the commands and
## save / load. A painted river east of the landing crate (4 tiles of water, a land gap at the south end so there is
## always a long way round) and a 12-wide pond to the west.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Bridges = preload("res://sim/bridges.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Commands = preload("res://sim/commands.gd")
const Vehicles = preload("res://sim/army/vehicles.gd")
const T = Defs.Terrain

# --- arena --------------------------------------------------------------------------------------------

static func paint(w, x0: int, y0: int, x1: int, y1: int, terr: int) -> void:
	for y: int in range(y0, y1 + 1):
		for x: int in range(x0, x1 + 1):
			w.tile(Defs.wrap_x(x), y)   # load the chunk first: set_tile only edits cached chunks
			w.set_tile(Defs.wrap_x(x), y, terr)

## A fresh game with the arena painted; returns [sim, colony, home].
static func arena(seed_v: int = 424242) -> Array:
	var s = Sim.new()
	s.new_game(seed_v)
	s.step()
	var c = s.players[0].colony
	var h: Vector2i = c.home
	var w = s.world
	# east: grass x+10..x+40, y-40..y+40; river x+22..x+25 from y-40 to y+30 (gap y+31..y+40 = the way round)
	paint(w, h.x + 10, h.y - 40, h.x + 40, h.y + 40, T.GRASS)
	paint(w, h.x + 22, h.y - 40, h.x + 25, h.y + 30, T.WATER)
	paint(w, h.x + 23, h.y + 3, h.x + 23, h.y + 3, T.GRASS)   # an islet: "land in the middle" on row y+3
	# west: a 12-wide pond x-40..x-29, y-5..y+5 in grass x-45..x-24, y-8..y+8
	paint(w, h.x - 45, h.y - 8, h.x - 24, h.y + 8, T.GRASS)
	paint(w, h.x - 40, h.y - 5, h.x - 29, h.y + 5, T.WATER)
	# far: 2 tiles of water 70 tiles east (outside COLONY_RADIUS)
	paint(w, h.x + 66, h.y, h.x + 74, h.y, T.GRASS)
	paint(w, h.x + 69, h.y, h.x + 70, h.y, T.WATER)
	return [s, c, h]

static func path(c, from: Vector2i, to: Vector2i):
	return Pathfind.find(c.world, from, {Defs.tkey(to.x, to.y): true}, to, Pathfind.MAX_EXPAND, false, true)

static func crosses_deck(c, p) -> bool:
	if p == null:
		return false
	for k in p:
		if c.world.decks.has(int(k)):
			return true
	return false

static func has_event(list: Array, part: String) -> bool:
	for e in list:
		if String(e).contains(part):
			return true
	return false

# --- tests --------------------------------------------------------------------------------------------

func test_bridge_placement_reasons(t) -> void:
	var a := arena()
	var c = a[1]
	var h: Vector2i = a[2]
	var y := h.y
	t.check(Bridges.error(c, "bridge_wood", h.x + 19, y, h.x + 28, y) == "", "a 4-tile river bank to bank is fine: '%s'" % Bridges.error(c, "bridge_wood", h.x + 19, y, h.x + 28, y))
	var sp := Bridges.span(c.world, h.x + 19, y, h.x + 28, y)
	t.check(int(sp.get("n", 0)) == 4 and int(sp.get("x", 0)) == h.x + 22 and int(sp.get("ax", -1)) == 0, "span = the 4 water tiles: %s" % str(sp))
	t.check(sp.get("a", Vector2i.ZERO) == Vector2i(h.x + 21, y) and sp.get("b", Vector2i.ZERO) == Vector2i(h.x + 26, y), "banks are the land tiles either side")
	var sp2 := Bridges.span(c.world, h.x + 28, y, h.x + 19, y)
	t.check(int(sp2.get("x", 0)) == h.x + 22 and int(sp2.get("n", 0)) == 4, "a right-to-left drag makes the same span")
	t.check(Bridges.error(c, "bridge_wood", h.x + 19, y, h.x + 28, y + 2) == "", "a slightly diagonal drag follows its main axis")
	t.check(Bridges.error(c, "bridge_wood", h.x + 12, y, h.x + 18, y) == "no water to cross", "dry drag: '%s'" % Bridges.error(c, "bridge_wood", h.x + 12, y, h.x + 18, y))
	t.check(Bridges.error(c, "bridge_wood", h.x + 23, y, h.x + 28, y) == "not bank to bank: start and end on dry land", "starting in the water is refused")
	t.check(Bridges.error(c, "bridge_wood", h.x + 19, y + 3, h.x + 28, y + 3) == "not bank to bank: land in the middle", "an islet mid-span is refused")
	var lng := Bridges.error(c, "bridge_wood", h.x - 43, y, h.x - 26, y)
	t.check(lng == "too long: 12 tiles of water (a wooden footbridge spans at most 10)", "12 tiles for wood: '%s'" % lng)
	var lk := Bridges.error(c, "bridge_stone", h.x - 43, y, h.x - 26, y)
	t.check(lk == "locked: research Roads first", "stone needs Roads: '%s'" % lk)
	t.check(Bridges.error(c, "bridge_steel", h.x + 19, y, h.x + 28, y).begins_with("locked: research Steelmaking"), "steel needs Steelmaking")
	c.tech.done["roads"] = true
	t.check(Bridges.error(c, "bridge_stone", h.x - 43, y, h.x - 26, y) == "", "a stone bridge spans the 12-wide pond")
	t.check(Bridges.error(c, "bridge_steel", h.x + 64, y, h.x + 76, y) != "", "still locked")
	c.tech.done["steelmaking"] = true
	t.check(Bridges.error(c, "bridge_wood", h.x + 64, y, h.x + 76, y) == "too far from the colony", "far water: '%s'" % Bridges.error(c, "bridge_wood", h.x + 64, y, h.x + 76, y))
	t.check(Bridges.error(c, "bridge_x", h.x + 19, y, h.x + 28, y) == "unknown bridge", "unknown kind")
	var bank := Defs.tkey(h.x + 26, y)
	c.world.blocked[bank] = 999999
	t.check(Bridges.error(c, "bridge_wood", h.x + 19, y, h.x + 28, y) == "blocked: the bank at one end is not open ground", "a building on the bank blocks it")
	c.world.blocked.erase(bank)
	t.check(Bridges.error(c, "bridge_wood", h.x + 19, y, h.x + 99, y) == "too long", "a drag past the 64-tile line limit")

func test_bridge_build_and_cross(t) -> void:
	var a := arena()
	var c = a[1]
	var h: Vector2i = a[2]
	var y := h.y
	var w_side := Vector2i(h.x + 17, y)
	var e_side := Vector2i(h.x + 30, y)
	var p0 = path(c, w_side, e_side)
	t.check(p0 != null and p0.size() > 60, "no bridge: the way round the south end (%s steps)" % (str(p0.size()) if p0 != null else "none"))
	if p0 != null:
		var wet := false
		for k in p0:
			var q := Defs.key_tile(int(k))
			wet = wet or c.world.tile(q.x, q.y) == T.WATER
		t.check(not wet, "the way round never steps in the water")
	var id := Bridges.place(c, "bridge_wood", h.x + 19, y, h.x + 28, y)
	t.check(id > 0, "placed")
	var b = c.building(id)
	t.check(b != null and int(b.w) == 4 and int(b.h) == 1 and int(b.x) == h.x + 22 and int(b.get("ax", -1)) == 0, "site covers the water")
	var cost: Array = Defs.cost_of(b)
	t.check(int(cost[Defs.Res.LOGS]) == 12 and int(cost[Defs.Res.PLANKS]) == 8, "price per tile x 4: %s" % str(cost))
	t.check(Defs.build_of(b) == 360, "build time per tile x 4: %d" % Defs.build_of(b))
	t.check(c.world.blocked.has(Defs.tkey(h.x + 23, y)), "a site blocks its tiles")
	t.check(not crosses_deck(c, path(c, w_side, e_side)), "nobody crosses a site")
	t.check(Bridges.place(c, "bridge_wood", h.x + 19, y, h.x + 28, y) == 0, "a second site on the same water is refused")
	t.check(Bridges.error(c, "bridge_wood", h.x + 19, y, h.x + 28, y) == "blocked: another bridge is being built there", "reason: '%s'" % Bridges.error(c, "bridge_wood", h.x + 19, y, h.x + 28, y))
	c.debug_complete(id)
	t.check(b.done, "built")
	var all_deck := true
	for i in 4:
		var tk := Defs.tkey(h.x + 22 + i, y)
		all_deck = all_deck and c.world.tile(h.x + 22 + i, y) == Bridges.DECK and int(c.world.decks.get(tk, 0)) == 1 and not c.world.blocked.has(tk)
	t.check(all_deck, "the deck is open ground at level 1")
	t.check(c.world.is_deck(h.x + 23, y) and not c.world.is_deck(h.x + 21, y) and not c.world.is_deck(h.x + 23, y + 1), "World.is_deck: the deck tiles only")
	var p1 = path(c, w_side, e_side)
	t.check(p1 != null and p1.size() <= 15 and crosses_deck(c, p1), "with the bridge: straight across (%s steps)" % (str(p1.size()) if p1 != null else "none"))
	t.check(c.placement_error("house", h.x + 23, y) != "", "nothing is built on a deck")
	t.check(a[0]._wall_tile_why(c, h.x + 23, y) == "that's a bridge: build on the banks", "no walls, traps or mines on a deck")
	t.check(Bridges.hp_of(b) == 160 and Sim._bld_hp(b) == 160, "hp = 40 per tile x 4")

func test_bridge_command_events(t) -> void:
	var a := arena()
	var s = a[0]
	var c = a[1]
	var h: Vector2i = a[2]
	var n0: int = c.buildings.size()
	s.enqueue(Commands.bridge(s.tick, h.x + 12, h.y, h.x + 18, h.y, "bridge_wood"))
	s.step()
	t.check(c.buildings.size() == n0 and has_event(s.events, "Can't build a bridge: no water to cross."), "a bad drag says why")
	s.enqueue(Commands.bridge(s.tick, h.x + 19, h.y, h.x + 28, h.y, "bridge_wood"))
	s.step()
	var bid := 0
	for b in c.buildings:
		if String(b.kind) == "bridge_wood":
			bid = int(b.id)
	t.check(bid > 0, "the command starts a site")
	s.enqueue(Commands.bridge_upgrade(s.tick, bid))
	s.step()
	t.check(has_event(s.events, "Can't upgrade that bridge: finish building it first."), "an unfinished bridge isn't upgraded")

func test_bridge_destroy_mid_crossing(t) -> void:
	var a := arena()
	var s = a[0]
	var c = a[1]
	var h: Vector2i = a[2]
	var y := h.y
	var id := Bridges.place(c, "bridge_wood", h.x + 19, y, h.x + 28, y)
	c.debug_complete(id)
	t.check(c.agents.size() >= 2, "two colonists to test with")
	if c.agents.size() < 2:
		return
	var on = c.agents[0]
	var near = c.agents[1]
	on.x = (h.x + 23) * Defs.SUB + Defs.SUB / 2
	on.y = y * Defs.SUB + Defs.SUB / 2
	on.path = [Defs.tkey(h.x + 26, y), Defs.tkey(h.x + 25, y), Defs.tkey(h.x + 24, y)]
	near.x = (h.x + 19) * Defs.SUB + Defs.SUB / 2
	near.y = y * Defs.SUB + Defs.SUB / 2
	near.path = [Defs.tkey(h.x + 23, y), Defs.tkey(h.x + 22, y), Defs.tkey(h.x + 21, y), Defs.tkey(h.x + 20, y)]
	var nx: int = near.x
	t.check(c.deconstruct(id) == "", "removed")
	t.check(c.building(id) == null, "gone from the list")
	t.check(c.world.tile(h.x + 23, y) == T.WATER and c.world.decks.is_empty(), "the deck is water again")
	t.check(not c.world.is_deck(h.x + 23, y), "World.is_deck: false once it falls")
	t.check(int(on.x) / Defs.SUB == h.x + 21 and int(on.y) / Defs.SUB == y and on.path.is_empty(), "the colonist on it steps off to the nearer bank (%d,%d)" % [int(on.x) / Defs.SUB, int(on.y) / Defs.SUB])
	t.check(int(near.x) == nx and near.path.is_empty(), "one about to cross keeps its place and plans again")
	var p = path(c, Vector2i(h.x + 17, y), Vector2i(h.x + 30, y))
	t.check(p != null and p.size() > 60, "paths go round again at once")
	t.check(not c.world.fell.is_empty(), "the fall is queued for the other colonies")
	s.step()
	t.check(c.world.fell.is_empty(), "and the sim clears it each step")

func test_bridge_upgrade(t) -> void:
	var a := arena()
	var c = a[1]
	var h: Vector2i = a[2]
	var y := h.y
	var id := Bridges.place(c, "bridge_wood", h.x + 19, y, h.x + 28, y)
	t.check(Bridges.upgrade(c, id, "bridge_stone") == "finish building it first", "a site isn't upgraded")
	c.debug_complete(id)
	var b = c.building(id)
	t.check(Bridges.upgrade(c, id, "bridge_stone") == "locked: research Roads first", "stone needs Roads")
	t.check(Bridges.upgrade(c, id, "bridge_wood") == "it is already that good", "no sideways upgrade")
	t.check(Bridges.next_kind("bridge_wood") == "bridge_stone" and Bridges.next_kind("bridge_stone") == "bridge_steel" and Bridges.next_kind("bridge_steel") == "", "the ladder")
	c.tech.done["roads"] = true
	t.check(Bridges.upgrade(c, id, "bridge_stone") == "", "upgrade starts")
	t.check(String(b.kind) == "bridge_stone" and String(b.get("was", "")) == "bridge_wood" and not b.done, "it is a stone site over the old deck")
	t.check(int(Defs.cost_of(b)[Defs.Res.STONE]) == 16, "stone price x 4")
	t.check(int(c.world.decks.get(Defs.tkey(h.x + 23, y), 0)) == 1 and not c.world.blocked.has(Defs.tkey(h.x + 23, y)), "the old deck stays open while it builds")
	t.check(crosses_deck(c, path(c, Vector2i(h.x + 17, y), Vector2i(h.x + 30, y))), "people still cross")
	t.check(Vehicles.deck_low(c.world, h.x + 23, y), "trucks can't use a wooden deck")
	t.check(c.cancel(id), "cancel the upgrade")
	t.check(c.building(id) != null and String(b.kind) == "bridge_wood" and b.done and not b.has("was"), "back to the finished wooden bridge")
	t.check(Bridges.upgrade(c, id, "") != "", "empty kind is refused")
	t.check(Bridges.upgrade(c, id, "bridge_stone") == "", "upgrade again")
	c.debug_complete(id)
	t.check(b.done and not b.has("was") and int(c.world.decks.get(Defs.tkey(h.x + 23, y), 0)) == 2, "stone deck, level 2")
	t.check(Bridges.hp_of(b) == 600, "stone hp 150 x 4")
	t.check(Vehicles.deck_low(c.world, h.x + 23, y), "a stone deck still keeps trucks off")
	t.check(Bridges.upgrade(c, id, "bridge_steel").begins_with("locked: research Steelmaking"), "steel needs Steelmaking")
	c.tech.done["steelmaking"] = true
	t.check(Bridges.upgrade(c, id, "bridge_steel") == "", "steel upgrade")
	c.debug_complete(id)
	t.check(int(c.world.decks.get(Defs.tkey(h.x + 23, y), 0)) == 3 and not Vehicles.deck_low(c.world, h.x + 23, y), "a steel deck carries trucks")
	t.check(not Vehicles.deck_low(c.world, h.x + 12, y), "plain ground is not a deck")

func test_bridge_save_load(t) -> void:
	var a := arena()
	var s = a[0]
	var c = a[1]
	var h: Vector2i = a[2]
	var y := h.y
	var plain: int = s.state_hash()
	var id := Bridges.place(c, "bridge_wood", h.x + 19, y, h.x + 28, y)
	c.debug_complete(id)
	c.tech.done["roads"] = true
	var site := Bridges.place(c, "bridge_stone", h.x - 43, y, h.x - 26, y)
	t.check(site > 0, "a stone site on the pond")
	t.check(s.state_hash() != plain, "bridges change the hash")
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	var s2 = Sim.new()
	s2.from_dict(d)
	var c2 = s2.players[0].colony
	t.check(s2.state_hash() == s.state_hash(), "same hash after load")
	t.check(s2.world.tile(h.x + 23, y) == Bridges.DECK and int(s2.world.decks.get(Defs.tkey(h.x + 23, y), 0)) == 1, "the deck comes back")
	t.check(not s2.world.blocked.has(Defs.tkey(h.x + 23, y)), "a finished deck is not blocked after load")
	t.check(s2.world.blocked.has(Defs.tkey(h.x - 35, y)) and not s2.world.decks.has(Defs.tkey(h.x - 35, y)), "the site still blocks, no deck yet")
	var b2 = c2.building(id)
	t.check(b2 != null and int(b2.get("ax", -1)) == 0 and int(b2.w) == 4, "the bridge keeps its shape")
	t.check(int(Defs.cost_of(c2.building(site))[Defs.Res.STONE]) == 48, "the site keeps its per-tile price (4 x 12)")
	t.check(Bridges.upgrade(c2, id, "bridge_stone") == "", "upgrade after load")
	var d2 = JSON.parse_string(JSON.stringify(s2.to_dict()))
	var s3 = Sim.new()
	s3.from_dict(d2)
	t.check(int(s3.world.decks.get(Defs.tkey(h.x + 23, y), 0)) == 1 and not s3.world.blocked.has(Defs.tkey(h.x + 23, y)), "an upgrade site keeps the old deck open after load")
	t.check(crosses_deck(s3.players[0].colony, path(s3.players[0].colony, Vector2i(h.x + 17, y), Vector2i(h.x + 30, y))), "and people cross it")

func test_bridge_no_bridges_no_keys(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	s.step()
	t.check(s.world.decks.is_empty() and s.world.fell.is_empty(), "no bridges: nothing derived")
	var any := false
	for b in s.players[0].colony.buildings:
		any = any or b.has("ax") or b.has("was") or b.has("bt")
	t.check(not any, "no bridge fields on buildings without bridges")

## The build menu lists the three bridges in a Transport group, priced per tile, routed to the bridge tool (never held).
func test_bridge_build_menu_entries(t) -> void:
	var Contract = load("res://ui/contract.gd")
	var ids: Array = []
	for e in Contract.picker_catalog():
		if bool(e.get("bridge", false)):
			ids.append(String(e.id))
			t.check(String(e.category) == "Transport" and bool(e.get("per_tile", false)), "%s: Transport, per tile" % e.id)
	t.check(ids == Defs.BRIDGE_KINDS, "picker lists %s" % str(ids))
	for k in Defs.BRIDGE_KINDS:
		t.check(Contract.is_defence(k) and not Contract.is_buildable(k), "%s goes to the placement tool, never held" % k)
	t.check(String(Contract.entry("bridge_wood").get("name", "")) == "Wooden footbridge", "entry lookup")
	t.check(Contract.cost_text(Contract.entry("bridge_wood").cost) == "3 logs, 2 planks", "wood price per tile: '%s'" % Contract.cost_text(Contract.entry("bridge_wood").cost))
	var Alerts = load("res://game/alerts.gd")
	t.check(Alerts._bname("bridge_wood") == "Wooden footbridge", "the done toast names the bridge: '%s'" % Alerts._bname("bridge_wood"))
