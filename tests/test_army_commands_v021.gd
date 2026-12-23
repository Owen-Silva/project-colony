extends RefCounted

## v0.2.1 L11: the colony commands of army-modern (arms_order, arms_offer, arms_request, arms_deal, retrain,
## wall_upgrade, wall_upgrade_cancel, mine): each one's success and its refusals, the wall upgrade end to end (order ->
## a colonist finishes it -> the gun re-registers with the new piece's cap), a landmine laid, sprung and re-armed from
## the armoury, the raid era hook, and arms carried off by a raid.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const Defences = preload("res://sim/army/defences.gd")
const Raids = preload("res://sim/army/raids.gd")
const CA = preload("res://sim/colony_army.gd")
const B = preload("res://sim/army/barracks.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const MarketScr = preload("res://sim/army/arms_market.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const MT = preload("res://tests/test_arms_market.gd")
const BA = preload("res://tests/test_barracks_arms.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const A = ArmsScr.Arms

const SEED_C := 5151

## A colony stand-in for apply_v021's market branches (fields read with Object.get).
class MktColony:
	var arms = null
	var arms_market = null

static func _apply_now(s, cmds: Array) -> void:
	for c in cmds:
		c["tick"] = s.tick
		s.enqueue(c)
	s.apply_due()

static func _rich(c) -> void:
	for i in Defs.RES_COUNT:
		c.stock[i] = 5000

static func _stock(c) -> Array:
	var out: Array = []
	for i in Defs.RES_COUNT:
		out.append(int(c.stock[i]))
	return out

static func _solo(seed: int):
	var s = Sim.new()
	s.new_game(seed)
	_rich(s.colony)
	return s

## Top-left of a free w x h block near c's home: passable, no road, no hero on it (test_army_wire_defences2).
## `reach`: also the colonists must be able to walk to it (open ground joins the crate to the block, and a path
## search from the crate reaches its first tile). A test whose colonists walk there needs it: on SEED_C the first
## passable block (30 tiles left of home) is cut off from the colony, so nobody could ever get there.
static func _free_block(s, c, w: int, h: int, reach: bool = false) -> Vector2i:
	var hm: Vector2i = c.home
	var heroes: Array = []
	heroes.append(s.hero_tile())
	for p in s.players:
		heroes.append(s.hero_tile_for(p.pid))
	for dy in range(6, 40):
		for dx in range(-30, 30):
			var ok := true
			for oy in h:
				for ox in w:
					var x := posmod(hm.x + dx + ox, Defs.WORLD_W)
					var y := hm.y + dy + oy
					if y < 0 or y >= Defs.WORLD_H or not s.world.passable(x, y) or c.roads.has(Defs.tkey(x, y)) \
							or heroes.has(Vector2i(x, y)):
						ok = false
						break
				if not ok:
					break
			if ok and reach:
				ok = _reachable(c, Vector2i(posmod(hm.x + dx, Defs.WORLD_W), hm.y + dy), w, h)
			if ok:
				return Vector2i(posmod(hm.x + dx, Defs.WORLD_W), hm.y + dy)
	return Vector2i(-1, -1)

static func _reachable(c, p: Vector2i, w: int, h: int) -> bool:
	if c._cut_off(p.x, p.y, Vector2i(w, h)):
		return false
	var start := Vector2i(-1, -1)
	for k in c._ring_goals(c.buildings[0]):
		start = Defs.key_tile(k)
		break
	return start.x >= 0 and Pathfind.find(c.world, start, c._tile_goals(p, true), p) != null

## Applies cmd now; returns every event text it raised, joined ("" = accepted silently).
static func _try(s, cmd: Dictionary) -> String:
	s.events.clear()
	s.event_to.clear()
	_apply_now(s, [cmd])
	var out := ""
	for e in s.events:
		out += str(e) + "\n"
	return out

static func _has_event(s, part: String) -> bool:
	for e in s.events:
		if str(e).contains(part):
			return true
	if s.colony != null:
		for e in s.colony.events:
			if str(e).contains(part):
				return true
	return false

static func _v(cmd: Dictionary) -> String:
	return CommandsArmy.validate_v021(cmd)

# --- arms_order -------------------------------------------------------------------------------------------------

func test_cmd21_arms_order(t) -> void:
	var s = _solo(SEED_C)
	var c = s.colony
	t.check(c.arms != null, "a colony has an armoury")
	if c.arms == null:
		return
	t.check(_v({"type": "walk"}) == "not an arms command", "not an arms command")
	t.check(_v(Commands.arms_order(0, "smelt")) == "unknown op", "unknown op")
	t.check(_v(Commands.arms_order(0, "add", {"item": "nope", "n": 2})) == "bad item", "bad item")
	t.check(_v(Commands.arms_order(0, "add", {"item": "spear", "n": 0, "keep": 0})) == "bad count", "n 0 keep 0")
	t.check(_v(Commands.arms_order(0, "add", {"item": "spear", "n": -1})) == "bad count", "negative n")
	t.check(_v(Commands.arms_order(0, "add", {"item": "spear", "n": "x"})) == "bad count", "n not a number")
	t.check(_v(Commands.arms_order(0, "remove")) == "no row", "remove without row")
	t.check(_v(Commands.arms_order(0, "reorder", {"row": 0})) == "no row", "reorder without to")
	t.check(_v(Commands.arms_order(0, "keep", {"row": 0, "keep": -2})) == "bad count", "keep < 0")
	var fake := MktColony.new()
	t.check(CommandsArmy.apply_v021(fake, null, null, Commands.arms_order(0, "add", {"item": "spear", "n": 2}), 0, 0) \
		== "no armoury", "no armoury")
	t.check(CommandsArmy.apply_v021(null, null, null, Commands.arms_order(0, "add", {"item": "spear", "n": 2}), 0, 0) \
		== "no colony", "no colony")
	# success, through the Sim
	t.check(_try(s, Commands.arms_order(0, "add", {"item": "spear", "n": 5})) == "" and c.arms.queue_size() == 1, "add")
	t.check(_try(s, Commands.arms_order(0, "add", {"item": A.BOW, "n": 0, "keep": 3})) == "" and c.arms.queue_size() == 2,
		"add by id, keep-only row")
	t.check(_try(s, Commands.arms_order(0, "reorder", {"row": 1, "to": 0})) == "", "reorder")
	t.check(_try(s, Commands.arms_order(0, "keep", {"row": 0, "keep": 4})) == "", "keep")
	t.check(_try(s, Commands.arms_order(0, "remove", {"row": 0})) == "" and c.arms.queue_size() == 1, "remove")
	var e := _try(s, Commands.arms_order(0, "remove", {"row": 9}))
	t.check(e.contains("Can't change the arms orders: no such row."), "remove a missing row: event (%s)" % e)
	e = _try(s, Commands.arms_order(0, "reorder", {"row": 9, "to": 0}))
	t.check(e.contains("no such row"), "reorder a missing row")
	e = _try(s, Commands.arms_order(0, "keep", {"row": 9, "keep": 1}))
	t.check(e.contains("no such row"), "keep on a missing row")
	while c.arms.queue_size() < ArmsScr.QUEUE_CAP:
		c.arms.queue_add(A.SPEAR, 1, 0)
	e = _try(s, Commands.arms_order(0, "add", {"item": "spear", "n": 1}))
	t.check(e.contains("the order list is full") and c.arms.queue_size() == ArmsScr.QUEUE_CAP, "the order list is full")
	t.check(Commands.SCOPE.has("arms_order") and Commands.SCOPE.has("mine") and Commands.SCOPE.has("retrain"),
		"SCOPE rows")

# --- arms_offer + arms_deal (market stand-in) ------------------------------------------------------------------

func test_cmd21_arms_offer_and_deal(t) -> void:
	var h = MT._host()
	var m = MT._mk(h)
	var c := MktColony.new()
	c.arms = h.arms
	c.arms_market = m
	t.check(_v(Commands.arms_offer(0, 1, "haggle")) == "unknown op", "offer: unknown op")
	t.check(_v({"type": "arms_offer", "op": "accept"}) == "no offer", "offer: no id")
	t.check(CommandsArmy.apply_v021(c, null, null, Commands.arms_offer(0, 77, "accept"), 0, 0) == "no such offer",
		"offer: unknown id")
	t.check(CommandsArmy.apply_v021(c, null, null, Commands.arms_offer(0, 77, "decline"), 0, 0) == "no such offer",
		"decline: unknown id")
	var nomkt := MktColony.new()
	t.check(CommandsArmy.apply_v021(nomkt, null, null, Commands.arms_offer(0, 1, "accept"), 0, 0) == "no such offer",
		"offer: no market")
	# decline, on a market of its own
	var h2 = MT._host()
	var m2 = MT._mk(h2)
	var c2 := MktColony.new()
	c2.arms = h2.arms
	c2.arms_market = m2
	h2.gaps[A.SPEAR] = 4
	m2.maker_review(5)
	t.check(m2.offers_n() == 1, "fixture: an offer to decline")
	if m2.offers_n() == 1:
		var oid := int(m2.offers_view()[0]["id"])
		t.check(CommandsArmy.apply_v021(c2, null, null, Commands.arms_offer(0, oid, "decline"), 0, 0) == ""
			and m2.offers_n() == 0 and m2.deals_n() == 0, "decline")
		t.check(CommandsArmy.apply_v021(c2, null, null, Commands.arms_offer(0, oid, "decline"), 0, 0) == "no such offer",
			"decline twice")
	h.gaps[A.SPEAR] = 4
	m.maker_review(5)
	t.check(m.offers_n() >= 1, "an offer is open")
	if m.offers_n() < 1:
		return
	var o: Dictionary = m.offers_view()[0]
	t.check(CommandsArmy.apply_v021(c, null, null, Commands.arms_offer(0, int(o["id"]), "accept"), 0, 0) == ""
		and m.deals_n() == 1, "accept -> deal")
	t.check(CommandsArmy.apply_v021(c, null, null, Commands.arms_offer(0, int(o["id"]), "accept"), 0, 0) == "no such offer",
		"accept twice")
	var d: Dictionary = m.deals_view()[0]
	var did := int(d["id"])
	# deal cancel
	t.check(_v(Commands.arms_deal(0, did)) == "", "deal: well formed")
	t.check(_v({"type": "arms_deal", "op": "renege", "id": did}) == "unknown op", "deal: unknown op")
	t.check(_v({"type": "arms_deal", "op": "cancel"}) == "no deal", "deal: no id")
	t.check(CommandsArmy.apply_v021(c, null, null, Commands.arms_deal(0, 999), 0, 0) == "no such deal", "deal: unknown id")
	m.made(5, A.SPEAR, 1, 1)
	t.check(CommandsArmy.apply_v021(c, null, null, Commands.arms_deal(0, did), 0, 0)
		== "too late to cancel (or not late enough)" and m.deals_n() == 1, "deal: under way, not late -> refused")

func test_cmd21_arms_deal_cancel(t) -> void:
	var h = MT._host()
	var m = MT._mk(h)
	var c := MktColony.new()
	c.arms = h.arms
	c.arms_market = m
	h.gaps[A.SPEAR] = 4
	m.maker_review(5)
	t.check(m.offers_n() == 1 and m.accept(m.offers_view()[0]["id"]), "fixture: a deal")
	if m.deals_n() != 1:
		return
	var did := int(m.deals_view()[0]["id"])
	t.check(CommandsArmy.apply_v021(c, null, null, Commands.arms_deal(0, did), 0, 0) == "" and m.deals_n() == 0,
		"cancel a deal nothing was made for yet")

# --- arms_request (the colony's own market, through the Sim) ---------------------------------------------------

func test_cmd21_arms_request(t) -> void:
	var s = _solo(SEED_C)
	s.step()
	var c = s.colony
	t.check(c.arms_market != null, "a colony has a market")
	if c.arms_market == null:
		return
	var mk = c.arms_market
	mk.crafts_override = {"smithy": [{"out": A.BOW, "arms": true, "n": 1, "in": [[0, 1]], "ticks": 100, "tech": ""}]}
	var day: int = MarketScr.day_of(c.tick)
	t.check(_v(Commands.arms_request(0, "bargain")) == "unknown op", "request: unknown op")
	t.check(_v(Commands.arms_request(0, "post", {"item": "nope", "count": 1, "due_day": day + 2})) == "bad item", "bad item")
	t.check(_v(Commands.arms_request(0, "post", {"item": "bow", "due_day": day + 2})) == "bad request", "no count")
	t.check(_v(Commands.arms_request(0, "post", {"item": "bow", "count": 1})) == "bad request", "no due day")
	t.check(_v(Commands.arms_request(0, "cancel")) == "no request", "cancel without id")
	t.check(_v(Commands.arms_request(0, "pick", {"id": 1})) == "no row", "pick without row")
	var nomkt := MktColony.new()
	t.check(CommandsArmy.apply_v021(nomkt, null, null, Commands.arms_request(0, "cancel", {"id": 1}), 0, 0) == "no colony",
		"request: no market")
	var e := _try(s, Commands.arms_request(0, "post", {"item": "bow", "count": 0, "due_day": day + 2}))
	t.check(e.contains("Can't change that request: count must be 1-999."), "count 0 (%s)" % e)
	e = _try(s, Commands.arms_request(0, "post", {"item": "bow", "count": 2, "due_day": day}))
	t.check(e.contains("latest day must be after today"), "due today (%s)" % e)
	e = _try(s, Commands.arms_request(0, "post", {"item": "bow", "count": 2, "due_day": day + 2, "max_price": 50}))
	t.check(e == "" and mk.requests_n() == 1, "post (%s)" % e)
	if mk.requests_n() != 1:
		return
	var rid := int(mk.requests_view()[0]["id"])
	t.check(_try(s, Commands.arms_request(0, "auto", {"id": rid, "on": false})) == "", "auto off")
	e = _try(s, Commands.arms_request(0, "pick", {"id": rid, "row": 0}))
	t.check(e.contains("that choice is not open"), "pick with no bids (%s)" % e)
	e = _try(s, Commands.arms_request(0, "pick", {"id": 999, "row": 0}))
	t.check(e.contains("no such request"), "pick a missing request")
	e = _try(s, Commands.arms_request(0, "auto", {"id": 999}))
	t.check(e.contains("no such request"), "auto on a missing request")
	t.check(_try(s, Commands.arms_request(0, "cancel", {"id": rid})) == "" and mk.requests_n() == 0, "cancel")
	e = _try(s, Commands.arms_request(0, "cancel", {"id": rid}))
	t.check(e.contains("no such request"), "cancel twice")

# --- retrain ----------------------------------------------------------------------------------------------------

func test_cmd21_retrain(t) -> void:
	t.check(_v(Commands.retrain(0, [], "archer")) == "no soldiers selected", "no ids")
	t.check(_v({"type": "retrain", "cls": "archer"}) == "no soldiers selected", "ids missing")
	var many: Array = []
	for i in CommandsArmy.RETRAIN_MAX + 1:
		many.append(i)
	t.check(_v(Commands.retrain(0, many, "archer")) == "too many soldiers", "too many")
	t.check(_v(Commands.retrain(0, ["x"], "archer")) == "bad soldier id", "bad id")
	t.check(_v(Commands.retrain(0, [1], "")) == "no class", "no class")
	# success, the way Sim._apply runs it (validate_v021, then ColonyArmy.retrain on the sorted ids)
	var c = BA._colony(12)
	var army = BA.FakeArmy.new()
	c.arms.add(A.BOW, 1, 1)
	c.arms.add(A.ARROWS, 0, 2)
	t.check(CA.recruit(c, army, 0, BA.BID, "archer", 1, BA.NOW) == "", "fixture: an archer")
	var us: Array = BA._new_units(army, {})
	if us.size() != 1:
		t.check(false, "fixture: one unit")
		return
	var u: int = us[0]
	c.arms.add(A.CROSSBOW, 2, 1)
	var cmd := Commands.retrain(0, [u], "crossbowman")
	t.check(_v(cmd) == "", "well formed")
	var e: String = CA.retrain(c, army, Array(cmd.ids), String(cmd.cls), BA.NOW + 5)
	t.check(e == "" and not army.is_live(u), "archer -> crossbowman (%s)" % e)
	# refusals through the Sim raise "Can't retrain: ..."
	var s = _solo(SEED_C)
	s.colony.tech.unlock_all(true)
	var ev := _try(s, Commands.retrain(0, [987654], "militia"))
	t.check(ev.contains("Can't retrain: %s." % B.E_NOT_SOLDIER), "not a soldier (%s)" % ev)
	ev = _try(s, Commands.retrain(0, [987654], "wizard"))
	t.check(ev.contains("Can't retrain: %s." % B.E_CLASS), "unknown class (%s)" % ev)
	ev = _try(s, Commands.retrain(0, [], "militia"))
	t.check(ev.contains("Can't retrain: no soldiers selected."), "no soldiers (%s)" % ev)

# --- wall_upgrade + wall_upgrade_cancel -------------------------------------------------------------------------

func test_cmd21_wall_upgrade_refusals_and_cancel(t) -> void:
	var s = _solo(SEED_C)
	var c = s.colony
	var at := _free_block(s, c, 3, 1)
	if at.x < 0:
		t.check(false, "no free run")
		return
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "gun_turret")])
	_apply_now(s, [Commands.wall(0, at.x + 1, at.y, at.x + 1, at.y, "tower")])
	t.check(s.defences.has_turret(at.x, at.y) and c.walls.kind_at(at.x + 1, at.y) == Walls.TOWER, "fixture: turret + tower")
	t.check(_v({"type": "wall_upgrade", "to": "bunker"}) == "no tile", "no tile")
	t.check(_v(Commands.wall_upgrade(0, at.x, at.y, "moat")) == "unknown wall piece", "unknown piece")
	t.check(_v(Commands.wall_upgrade(0, at.x, at.y, 99)) == "unknown wall piece", "unknown piece id")
	t.check(_v({"type": "wall_upgrade_cancel", "x": at.x}) == "no tile", "cancel: no tile")
	var e := _try(s, Commands.wall_upgrade(0, at.x, at.y, "mg_nest"))
	t.check(e.contains("Can't upgrade that: not researched."), "no fortification: not researched (%s)" % e)
	c.tech.unlock_all(true)
	e = _try(s, Commands.wall_upgrade(0, at.x + 2, at.y, "bunker"))
	t.check(e.contains("no wall here"), "no wall here (%s)" % e)
	e = _try(s, Commands.wall_upgrade(0, at.x, at.y, "bunker"))
	t.check(e.contains("cannot upgrade this piece to that"), "turret -> bunker refused (%s)" % e)
	t.check(CommandsArmy.apply_v021(c, s.defences, s.world, Commands.wall_upgrade(0, at.x, at.y, "mg_nest"), 1, s.tick)
		== "not your wall", "not your wall")
	var keep := _stock(c)
	for i in Defs.RES_COUNT:
		c.stock[i] = 0
	e = _try(s, Commands.wall_upgrade(0, at.x + 1, at.y, "bunker"))
	t.check(e.contains("not enough") and c.walls.upgrade_pending_at(at.x + 1, at.y) < 0, "short stock (%s)" % e)
	for i in Defs.RES_COUNT:
		c.stock[i] = keep[i]
	var st0 := _stock(c)
	var cost: Array = Walls.upgrade_cost_kinds(Walls.TOWER, Walls.BUNKER)
	t.check(_try(s, Commands.wall_upgrade(0, at.x + 1, at.y, "bunker")) == "", "tower -> bunker ordered")
	t.check(c.walls.upgrade_pending_at(at.x + 1, at.y) == Walls.BUNKER, "pending bunker")
	var paid := true
	for r in Defs.RES_COUNT:
		if int(c.stock[r]) != int(st0[r]) - int(cost[r]):
			paid = false
	t.check(paid, "the order paid the upgrade cost at once")
	e = _try(s, Commands.wall_upgrade(0, at.x + 1, at.y, "bunker"))
	t.check(e.contains("already being upgraded"), "ordered twice (%s)" % e)
	t.check(CommandsArmy.apply_v021(c, s.defences, s.world, Commands.wall_upgrade_cancel(0, at.x + 1, at.y), 1, s.tick)
		== "not your wall", "cancel: not your wall")
	e = _try(s, Commands.wall_upgrade_cancel(0, at.x + 2, at.y))
	t.check(e.contains("Can't cancel that upgrade: no wall here."), "cancel: no wall here (%s)" % e)
	e = _try(s, Commands.wall_upgrade_cancel(0, at.x, at.y))
	t.check(e.contains("no upgrade ordered"), "cancel: nothing ordered (%s)" % e)
	t.check(_try(s, Commands.wall_upgrade_cancel(0, at.x + 1, at.y)) == "", "cancel")
	t.check(c.walls.upgrade_pending_at(at.x + 1, at.y) < 0 and _stock(c) == st0, "cancel refunds in full")
	for i in 400:
		s.step()
	t.check(c.walls.kind_at(at.x + 1, at.y) == Walls.TOWER, "a cancelled upgrade is never built")

func test_cmd21_wall_upgrade_end_to_end(t) -> void:
	var s = _solo(SEED_C)
	var c = s.colony
	c.tech.unlock_all(true)
	var at := _free_block(s, c, 2, 1, true)   # colonists walk to it
	if at.x < 0:
		t.check(false, "no free tile")
		return
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "gun_turret")])
	t.check(s.defences.has_turret(at.x, at.y), "turret placed")
	var cap0: int = s.defences.gun_cap(at.x, at.y)
	t.check(_try(s, Commands.wall_upgrade(0, at.x, at.y, "mg_nest")) == "", "turret -> mg nest ordered")
	t.check(c.walls.kind_at(at.x, at.y) == Walls.TURRET and s.defences.gun_cap(at.x, at.y) == cap0,
		"nothing changes until a colonist does the work")
	# a save taken mid-order runs on identically (the colony's upgrade list is derived, not saved)
	var q = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
	t.check(err == "" and q.state_hash() == s.state_hash(), "mid-order load hash == live hash")
	var done := false
	var said := false
	for i in Defs.DAY_TICKS * 2:
		s.step()
		if c.walls.kind_at(at.x, at.y) == Walls.MG_NEST:
			done = true
			said = _has_event(s, "is finished")
			break
	t.check(done, "a colonist finished the upgrade (tick %d)" % s.tick)
	if not done:
		return
	t.check(said, "the finish raised an event")
	t.check(c.walls.upgrade_pending_at(at.x, at.y) < 0, "no upgrade left pending")
	t.check(s.defences.has_turret(at.x, at.y), "the gun re-registered on the new piece")
	var cap1: int = s.defences.gun_cap(at.x, at.y)
	t.check(cap1 != cap0 and cap1 == 400, "the cap changed with the piece (%d -> %d)" % [cap0, cap1])
	while q.tick < s.tick:
		q.step()
	t.check(q.state_hash() == s.state_hash() and q.colony.walls.kind_at(at.x, at.y) == Walls.MG_NEST,
		"the loaded twin finished the same upgrade on the same tick")

# --- mine -------------------------------------------------------------------------------------------------------

func test_cmd21_mine(t) -> void:
	var s = _solo(SEED_C)
	var c = s.colony
	var at := _free_block(s, c, 3, 1, true)   # colonists walk to it
	if at.x < 0:
		t.check(false, "no free run")
		return
	t.check(_v({"type": "mine", "x": at.x}) == "no tile", "no tile")
	var e := _try(s, Commands.mine(0, at.x, at.y))
	t.check(e.contains("Can't lay a mine: not researched."), "no explosives: not researched (%s)" % e)
	c.tech.unlock_all(true)
	e = _try(s, Commands.mine(0, at.x, at.y))
	t.check(e.contains("no landmine in the armoury"), "empty armoury (%s)" % e)
	c.arms.add(A.LANDMINE, 0, 3)
	t.check(CommandsArmy.apply_v021(c, null, s.world, Commands.mine(0, at.x, at.y), 0, s.tick) == "no defences",
		"no defences")
	e = _try(s, Commands.mine(0, at.x, -1))
	t.check(e.contains("off the map"), "off the map (%s)" % e)
	var far: Vector2i = c.home + Vector2i(Defs.COLONY_RADIUS + 3, 0)
	e = _try(s, Commands.mine(0, far.x, far.y))
	t.check(e.contains("too far from your colony"), "too far (%s)" % e)
	var hm: Vector2i = c.home
	var blocked := Vector2i(-1, -1)
	for dy in range(-20, 21):
		for dx in range(-20, 21):
			var bx := posmod(hm.x + dx, Defs.WORLD_W)
			var by := hm.y + dy
			if blocked.x < 0 and by >= 0 and by < Defs.WORLD_H and not s.world.passable(bx, by) \
					and c.walls.kind_at(bx, by) < 0:
				blocked = Vector2i(bx, by)
	if blocked.x >= 0:
		e = _try(s, Commands.mine(0, blocked.x, blocked.y))
		t.check(e.contains("the ground there is blocked"), "blocked ground (%s)" % e)
	t.check(c.arms.total(A.LANDMINE) == 3, "refusals took no landmine")
	t.check(_try(s, Commands.mine(0, at.x, at.y)) == "", "mine laid")
	t.check(s.defences.trap_kind(at.x, at.y) == Defences.TRAP_MINE and s.defences.trap_armed(at.x, at.y), "an armed mine")
	t.check(s.defences.trap_pid(at.x, at.y) == 0 and c.arms.total(A.LANDMINE) == 2, "the sender's, 1 landmine spent")
	e = _try(s, Commands.mine(0, at.x, at.y))
	t.check(e.contains("there is a trap here already") and c.arms.total(A.LANDMINE) == 2, "a trap here already (%s)" % e)
	_apply_now(s, [Commands.wall(0, at.x + 2, at.y, at.x + 2, at.y, "palisade")])
	e = _try(s, Commands.mine(0, at.x + 2, at.y))
	t.check(e.contains("Can't lay a mine:") and c.arms.total(A.LANDMINE) == 2, "not on a wall (%s)" % e)
	# saved and loaded with the mine
	var q = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
	t.check(err == "" and q.state_hash() == s.state_hash() and q.defences.trap_kind(at.x, at.y) == Defences.TRAP_MINE,
		"mine round trip")
	# a bandit walks onto it
	c.arms.take_best(A.LANDMINE, 1)   # one left for the re-arm
	var a = s.army
	var v: int = a.spawn("bandit_thug", AD.Faction.BANDIT, at.x * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
	if v < 0:
		t.check(false, "bandit not spawned")
		return
	var hp0: int = a.hp[v]
	var sprung := false
	for i in 600:
		s.step()
		if not s.defences.trap_armed(at.x, at.y):
			sprung = true
			break
	t.check(sprung, "the mine went off under the bandit")
	t.check(not a.is_live(v) or int(a.hp[v]) < hp0, "the blast hurt the bandit")
	t.check(s.defences.has_trap(at.x, at.y), "a sprung mine stays (single use, waits for a re-arm)")
	if a.is_live(v):
		a.kill(v)
	var rearmed := false
	for i in Defs.DAY_TICKS * 2:
		s.step()
		if s.defences.trap_armed(at.x, at.y):
			rearmed = true
			break
	t.check(rearmed, "a colonist re-armed the mine from the armoury")
	t.check(c.arms.total(A.LANDMINE) == 0, "the re-arm spent the last landmine (%d left)" % c.arms.total(A.LANDMINE))

# --- raids: era hook + arms loot --------------------------------------------------------------------------------

func test_cmd21_raid_era_hook(t) -> void:
	var s = Sim.new()
	s.new_game(9001)
	t.check(s.raids.colony_era.is_valid(), "the Sim set the raid era hook")
	t.check(int(s.raids.colony_era.call(0)) == s.colony.tech.era() and s.colony.tech.era() == 0, "era 0 colony")
	var late: int = Defs.DAY_TICKS * 400
	t.check(s.raids.raid_era_for(0, late) == 0, "an era-0 colony meets era-0 raiders")
	s.colony.tech.unlock_all(true)
	t.check(int(s.raids.colony_era.call(0)) == 2, "the hook reads the colony's tech")
	var want: int = clampi(mini(2, Raids.tier_for_day(late / Defs.DAY_TICKS)), 0, Raids.ERA_MAX)
	t.check(s.raids.raid_era_for(0, late) == want, "raid era = min(colony era, world tier) (%d)" % want)
	t.check(int(s.raids.colony_era.call(7)) == 0, "no such player: era 0")
	var q = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
	t.check(err == "" and q.raids.colony_era.is_valid() and int(q.raids.colony_era.call(0)) == 2,
		"a load sets the hook again")
	t.check(q.state_hash() == s.state_hash(), "load hash == live hash")

func test_cmd21_raid_loots_arms(t) -> void:
	var s = Sim.new()
	s.new_game(9001)
	s.enqueue({"type": "difficulty", "value": 2, "tick": 0})
	var cap: int = Defs.DAY_TICKS * 5
	while s.raids.parties.is_empty() and s.tick < cap:
		s.step()
	if s.raids.parties.is_empty():
		t.check(false, "a party materialized within 5 days")
		return
	var rid: int = s.raids.party_raids()[0]
	var c = s.colony
	for i in Defs.RES_COUNT:
		c.stock[i] = 0
	c.arms.add(A.SPEAR, 0, 200)
	var said := false
	var end: int = s.tick + Defs.DAY_TICKS * 2
	while s.tick < end and not s.raids.raid_info(rid).is_empty() and s.raids.raid_state(rid) != Raids.RS_LEAVING:
		for i in Defs.RES_COUNT:
			c.stock[i] = 0   # nothing else to carry: the bandits' whole carry is free for arms
		s.step()
		said = said or (_has_event(s, "arms.") and _has_event(s, "Bandits from the camp in the "))
	t.check(s.raids.raid_state(rid) == Raids.RS_LEAVING, "the party robbed and turned back")
	var left: int = c.arms.total(A.SPEAR)
	t.check(left < 200, "the raid carried off arms (%d of 200 left)" % left)
	t.check(said, "\"Bandits from the camp in the <way> carried off N arms.\" event")
	t.check(s.raids.raid_loot(rid) >= 200 - left, "the arms count as the raid's loot")
