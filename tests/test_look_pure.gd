extends RefCounted
## Lane look-pure: looking at a panel can never change what the simulation decides. In multiplayer every computer runs
## the same steps but shows other panels, so an answer a panel read leaves behind must never be used by a step
## (sim/look.gd). The base before the lane fails test_store_limit_*: a woodcutter's card read between two steps told
## the next step "storage full, stop" although a new site had just asked for logs.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Automation = preload("res://sim/automation.gd")
const Levels = preload("res://sim/levels.gd")
const Reads = preload("res://tests/look_reads.gd")
const Town = preload("res://tests/look_town.gd")
const TownFightT = preload("res://tests/test_town_fight.gd")

const SEED := 41
const LOGS := Defs.Res.LOGS
const FULL := 200            # host_colony PUB_KEEP

var _keep: Array = []
var _look = load("res://sim/look.gd") if ResourceLoader.exists("res://sim/look.gd") else null   # absent on the base

func _world():
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	_keep.append(s)
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	for i in 3:
		s.step()
	return s

func _spot(s, kind: String) -> Vector2i:
	var h: Vector2i = s.colony.home
	for r in range(4, 40):
		for dy in range(-r, r + 1):
			for dx in [-r, r]:
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if s.colony.placement_error(kind, p.x, p.y) == "":
					return p
	return Vector2i(-1, -1)

func _build(s, kind: String) -> int:
	var p := _spot(s, kind)
	if p.x < 0:
		return 0
	var id: int = s.colony.place(kind, p.x, p.y)
	if id > 0:
		s.colony.debug_complete(id)
	return id

## What a step would be told now.
func _in_step(s, id: int) -> bool:
	if _look != null:
		_look.on = _look.STEP
	var r: bool = Automation.target_reached(s.colony, s.colony.building(id))
	if _look != null:
		_look.on = _look.LOOK
	return r

## The town stands exactly at the line where its public woodcutter stops; a site that needs logs is placed next.
func test_store_limit_read_before_a_site_is_placed(t) -> void:
	var a = _world()
	var b = _world()
	var ia := _build(a, "woodcutter")
	var ib := _build(b, "woodcutter")
	t.check(ia > 0 and ia == ib, "a woodcutter in both towns (%d, %d)" % [ia, ib])
	if ia <= 0 or ia != ib:
		return
	for s in [a, b]:
		s.step()
		s.colony.cit.pub[LOGS] = FULL
	var at := _spot(a, "storage")
	var seen: bool = Automation.target_reached(a.colony, a.colony.building(ia))      # the card, between two steps
	t.check(seen, "the town stands at its line: the card says the woodcutter rests")
	for s in [a, b]:
		s.enqueue(Commands.place(s.tick, "storage", at.x, at.y))
		s.apply_due()
	var da := _in_step(a, ia)
	var db := _in_step(b, ib)
	t.check(not db, "nobody looked: the new site needs logs, the woodcutter works")
	t.check(da == db, "somebody looked: the same step decides the same (looked %s, not looked %s)" % [da, db])
	t.check(a.state_hash() == b.state_hash(), "same world")

## The same through real steps: a site placed and cancelled again and again at the line, the card open in one town.
func test_store_limit_through_steps(t) -> void:
	var sims := [_world(), _world()]
	var ids: Array = []
	for s in sims:
		ids.append(_build(s, "woodcutter"))
		s.enqueue(Commands.set_workers(s.tick, ids[-1], 2))
	var at := _spot(sims[0], "storage")
	for i in 200:
		for s in sims:
			s.step()
	var bad := -1
	for i in 400:
		for s in sims:
			s.colony.cit.pub[LOGS] = FULL
		Automation.target_reached(sims[0].colony, sims[0].colony.building(ids[0]))
		for s in sims:
			if i % 2 == 0:
				s.enqueue(Commands.place(s.tick, "storage", at.x, at.y))
			else:
				var b: Dictionary = s.colony.buildings[-1]
				if not bool(b.done):
					s.enqueue(Commands.cancel(s.tick, int(b.id)))
			s.step()
		if sims[0].state_hash() != sims[1].state_hash():
			bad = i
			break
	t.check(bad < 0, "worlds differ after %d steps" % bad)

## Every per-tick answer (a var *_tick2) keeps the step's stamp and the reads' stamp apart.
func test_reads_never_stamp_the_steps_answers(t) -> void:
	var s = _world()
	_build(s, "woodcutter")
	_build(s, "campfire")
	_build(s, "shelter")
	var rd = Reads.new()
	for i in 24:
		s.step()
		rd.look(s, 0, i)
	t.check(rd.problems() == "", "reads not made: " + rd.problems())
	var read := 0
	var kept := 0
	for o in [s.colony, s.colony.cit_host, s.colony.get("arms_market")]:
		if o == null:
			continue
		for p in o.get_property_list():
			var name := String(p.name)
			if name.ends_with("_tick2"):
				var v: PackedInt64Array = o.get(name)
				kept += 1
				t.check(v[0] < s.tick, "%s: a read stamped the coming step (%d at tick %d)" % [name, v[0], s.tick])
				read += 1 if v[1] >= s.tick - 1 else 0      # Colony.tick is the last step's until the next begins
	t.check(kept >= 8, "the per-tick answers have two slots (%d found)" % kept)
	t.check(read >= 6, "the reads did fill their own slots (%d of %d)" % [read, kept])
	t.check(_look != null and _look.on == _look.LOOK, "outside a step the reads' slot is in use")

## A public level up asked for between two steps (panel-1222's _need_up, counted with _need): a panel that read before
## it leaves the step's count alone, and its own next count does not touch the step's either.
func test_level_up_goods_are_counted_apart(t) -> void:
	var s = _world()
	s.colony.tech.unlock_all()
	var h = s.colony.cit_host
	var id := _build(s, "woodcutter")
	s.step()
	var b = s.colony.building(id)
	t.check(b != null and Levels.can_upgrade(s.colony, b, 2) == "", "a woodcutter ready for level 2")
	if b == null:
		return
	var cost: Array = Levels.step_cost("woodcutter", 2)
	var r := 0
	while r < cost.size() - 1 and int(cost[r]) <= 0:
		r += 1
	var before: int = h._site_need(0, r)                     # a panel asks, between two steps
	t.check(Levels.apply_upgrade(s.colony, {"id": id, "to": 2}) == "", "the level up starts")
	_look.on = _look.STEP
	var in_step: int = h._site_need(0, r)
	var ups: Dictionary = h._need_up.duplicate()
	_look.on = _look.LOOK
	t.check(in_step == before + int(cost[r]) and int(ups.get(r, 0)) == int(cost[r]),
		"the step counts the level up: %d, before %d, %s, costs %d" % [in_step, before, ups, int(cost[r])])
	t.check(int(h._need_up.get(r, 0)) == 0, "the panel's answer is still the one from before: %s" % h._need_up)
	Levels.cancel_upgrade(s.colony, b)
	h._need_tick2[_look.LOOK] = -1                           # the panel counts again: no level up now
	h._site_need(0, r)
	t.check(h._need_up.is_empty(), "the panel's new count has no level up: %s" % h._need_up)
	t.check(h._need_up2[_look.STEP] == ups, "and the step's count is as it was: %s" % h._need_up2[_look.STEP])

## The list of reads says so when one cannot be made: callv itself only prints an engine error and goes on.
func test_a_read_that_cannot_be_made_is_reported(t) -> void:
	var s = _world()
	var rd = Reads.new()
	rd._r(s.colony, "econ_building_at", [Defs.tkey(s.colony.home.x, s.colony.home.y)])
	rd._r(Automation, "target_reached", [s.colony, s.colony.building(_build(s, "woodcutter"))])
	t.check(rd.problems() == "" and rd.calls.size() == 2, "two good reads: " + rd.problems())
	rd._r(s.colony, "econ_building_at", [s.colony.home])
	rd._r(s.colony, "building", [])
	rd._r(s.colony, "population", [1])
	rd._r(s.colony, "no_such_read")
	t.check(rd.refused.size() == 3 and rd.missing.size() == 1, "four bad ones: " + rd.problems())
	t.check(rd.calls.size() == 2, "a refused read does not count as made")

## The want list of the arms market: read, then changed by a command, then asked by the step.
func test_arms_want_list(t) -> void:
	var s = _world()
	var m = s.colony.get("arms_market")
	t.check(m != null, "the town has an arms market")
	if m == null:
		return
	m.want_list()
	t.check(m._want_tick2[0] != m._want_tick2[1], "the read left the step's want list alone")
	_look.on = _look.STEP
	var step_list: PackedInt32Array = m.want_list()
	_look.on = _look.LOOK
	t.check(step_list == m.want_list(), "both lists say the same when nothing changed")

## An army's sight cache follows the ground after the world let its chunks go.
func test_army_sight_follows_the_ground(t) -> void:
	var s = _world()
	var h: Vector2i = s.colony.home
	var x := h.x + 6
	var y := h.y + 6
	var was: int = s.army.los.tile(x, y)
	var now := Defs.Terrain.SAND if was != Defs.Terrain.SAND else Defs.Terrain.GRASS
	s.world.drop_chunks()
	s.world.tile(x, y)
	s.world.set_tile(x, y, now)
	t.check(s.army.los.tile(x, y) == now, "sight says %d, the ground is %d" % [s.army.los.tile(x, y), now])

## A war and a fight in a civ's walled town: the desk, the levels panels, the map and the fight's own numbers are read
## between every two steps in one world, never in the other.
func test_a_town_fight_is_the_same_with_panels_open(t) -> void:
	var w := TownFightT._walled(t)
	var a = w[0]
	if a == null:
		return
	_keep.append(a)
	for k in a.civs.civ_ids():
		a.players[0].trade.meet(a, k, "explored")      # the desk has a line only for civs the player has met
	TownFightT._steps(a, 30)
	var b = TownFightT._copy(a)
	_keep.append(b)
	t.check(a.state_hash() == b.state_hash(), "loaded the same")
	for s in [a, b]:
		TownFightT._troops(s, 24, w[3], w[4])
	var rd = Reads.new()
	var differ := -1
	var fought := 0
	for i in 300:
		for g in ["_war", "_buildings", "_army", "_others"]:
			rd.call(g, b, 0, i)
		a.step()
		b.step()
		fought += int(a.town_fight.fighting(w[2]))
		if i % 25 == 24 and a.state_hash() != b.state_hash():
			differ = i
			break
	t.check(fought > 200, "a fight was on for %d of 300 steps" % fought)
	t.check(differ < 0, "the same fight with and without open panels (differ at step %d)" % differ)
	t.check(rd.problems() == "", "reads not made: " + rd.problems())
	for f in ["holder", "seconds_left", "war_text", "price_pct", "in_district", "flags"]:
		t.check(int(rd.calls.get(f, 0)) > 0, "%s was read" % f)

func _town(t, name: String, old_slots: bool, ticks: int):
	var w = Town.new()
	_keep.append(w)
	var why: String = w.make(4242, 24, false)
	t.check(why == "", "the town: " + why)
	if why != "":
		return null
	w.old_slots = old_slots
	var t0 := Time.get_ticks_msec()
	w.run(ticks, 25)
	t.check(w.reads.problems() == "", "reads not made: " + w.reads.problems())
	print("LOOKPURE %s: %d ticks %d ms, step %.2f ms, look %.2f ms, %d reads, differ at %d" % [name, ticks,
		Time.get_ticks_msec() - t0, w.step_usec / 1000.0 / ticks, w.reads.usec / 1000.0 / ticks, w.reads.calls.size(), w.bad_at])
	return w

## The check above must be able to see the bug: with the reads sharing the step's answers (as before) it finds it.
func test_the_town_check_sees_the_old_bug(t) -> void:
	var w = _town(t, "old slots", true, 600)
	if w == null:
		return
	t.check(w.at_line > 0, "the camp had hands and stood at its line on a staffing pass")
	t.check(w.bad_at >= 0, "reads that share the step's answers changed nothing in 600 ticks")

## The grown town (chartered, officials, companies, levels, armies, two players) twice, the same commands, every panel
## read between every two steps in one of them. Days of it: tools/look_pure_long.gd.
func test_a_town_with_every_panel_open(t) -> void:
	var w = _town(t, "every panel open", false, 720)
	if w == null:
		return
	t.check(w.bad_at < 0, "the looked at world differs after tick %d: %s" % [w.bad_at, "; ".join(w.bad_what)])
	t.check(w.at_line > 0, "the camp had hands and stood at its line on a staffing pass")
	print("LOOKPURE sent %s | landed %s | missed %s" % [w.sent, w.changed, w.info.get("missed")])
	for ty in ["place", "cancel", "upgrade", "upgrade_cancel", "research_set", "econ_set_tax", "army_order", "deal"]:
		t.check(int(w.changed.get(ty, 0)) > 0, "the script's %s did something" % ty)
