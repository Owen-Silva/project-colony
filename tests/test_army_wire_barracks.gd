extends RefCounted
## Lane army-wire-b, barracks.gd hooks B1-B4 in the Sim (B5 is colony.gd, B6 verify only). Pure tests, no nodes.
## 1. untouched world: no colony.mil, no "mil" in the save, army.on_dead bound (B4);
## 2. B1/B2: "recruit" drafts colonists through the command path (soldiers leave colony.agents, pop unchanged,
##    B6: player-faction rows), saved + hashed, a round trip hashes equal; a refusal raises an event and changes
##    nothing; "discharge" brings them back and colony.mil returns to null;
## 3. B3: the Sim ticks graduations right after army.tick (rank 1 on the graduation tick);
## 4. B4: a soldier row that dies leaves its colony's pop (record gone, colony.mil null, agent not back).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const CA = preload("res://sim/colony_army.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const SEED_B := 6161

static func _apply_now(s, cmds: Array) -> void:
	for c in cmds:
		c["tick"] = s.tick
		s.enqueue(c)
	s.apply_due()

static func _spot(c, kind: String) -> Vector2i:
	var sz: Vector2i = Defs.bdef(kind).size
	for off: Vector2i in Colony._rings(20):
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) != "":
			continue
		var ok := true
		for oy in range(-1, sz.y + 1):
			for ox in range(-1, sz.x + 1):
				if not c.world.passable(x + ox, y + oy):
					ok = false
		if ok:
			return Vector2i(posmod(x, Defs.WORLD_W), y)
	return Vector2i(-1, -1)

## A new game with a finished barracks; [sim, barracks id] ([sim, 0] when no spot was found).
static func _with_barracks(seed: int) -> Array:
	var s = Sim.new()
	s.new_game(seed)
	s.step()
	var c = s.colony
	for i in Defs.RES_COUNT:
		c.stock[i] = 5000
	var p := _spot(c, B.KIND)
	if p.x == -1:
		return [s, 0]
	var id: int = c.place(B.KIND, p.x, p.y)
	if id <= 0:
		return [s, 0]
	c.complete(c.building(id))
	return [s, id]

static func _roundtrip(t, s, what: String):
	var copy = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), copy)
	t.check(err == "", "%s: load error %s" % [what, err])
	t.check(copy.state_hash() == s.state_hash(), "%s: loaded hash != live hash" % what)
	return copy

func test_wbar_untouched_world(t) -> void:
	var s = Sim.new()
	s.new_game(SEED_B)
	for i in 30:
		s.step()
	t.check(s.colony.mil == null, "no recruit: colony.mil stays null")
	t.check(s.army.on_dead.is_valid(), "B4: army.on_dead is bound by the Sim")
	t.check(SaveSystem.to_json(s, 1).find("\"mil\"") < 0, "no recruit: no \"mil\" key in the save")
	var copy = _roundtrip(t, s, "untouched")
	t.check(copy.army.on_dead.is_valid(), "B4: a loaded game rebinds army.on_dead")

func test_wbar_recruit_and_discharge(t) -> void:
	var r := _with_barracks(SEED_B)
	var s = r[0]
	var bid: int = r[1]
	t.check(bid > 0, "a finished barracks")
	if bid <= 0:
		return
	var c = s.colony
	var pop0: int = c.population()
	var ag0: int = c.agents.size()
	var h0: int = s.state_hash()
	var ev0: int = s.events.size()
	_apply_now(s, [Commands.recruit(0, bid + 99999, "militia", 1)])
	t.check(s.events.size() > ev0 and c.mil == null and c.agents.size() == ag0, "a bad barracks id is refused with an event, nothing changes")
	var room: int = mini(2, CA.labour(c) - B.work_floor(pop0))
	t.check(room >= 1, "room above the work floor (labour %d)" % CA.labour(c))
	if room < 1:
		return
	ev0 = s.events.size()
	_apply_now(s, [Commands.recruit(0, bid, "militia", CA.labour(c) - B.work_floor(pop0) + 1)])
	t.check(s.events.size() > ev0 and c.mil == null and c.agents.size() == ag0, "past the work floor: refused with an event, nothing changes")
	_apply_now(s, [Commands.recruit(0, bid, "militia", room)])
	t.check(c.mil != null and c.mil.count() == room, "B2: recruit command drafts %d soldier(s)" % room)
	t.check(c.agents.size() == ag0 - room and c.population() == pop0, "soldiers leave the labour pool, pop still counts them")
	var ids: PackedInt32Array = CA.soldiers(c)
	if ids.size() != room:
		return
	var fac_ok := true
	for u in ids:
		fac_ok = fac_ok and s.army.is_live(u) and s.army.faction[u] == AD.player_faction(0)
	t.check(fac_ok, "B6: each soldier is a live player-0 army row")
	t.check(s.state_hash() != h0, "the hash covers the soldiers")
	t.check(SaveSystem.to_json(s, 1).find("\"mil\"") >= 0, "the save carries \"mil\"")
	var copy = _roundtrip(t, s, "recruited")
	t.check(copy.colony.mil != null and copy.colony.mil.count() == room, "soldiers survive a round trip")
	_apply_now(s, [Commands.discharge(0, Array(ids))])
	t.check(c.mil == null, "B2: discharge of every soldier drops colony.mil")
	t.check(c.agents.size() == ag0 and c.population() == pop0, "discharged colonists are back in the labour pool")
	t.check(not s.army.is_live(ids[0]) and not s.army.is_live(ids[ids.size() - 1]), "their army rows are gone")
	ev0 = s.events.size()
	_apply_now(s, [Commands.discharge(0, [ids[0]])])
	t.check(s.events.size() > ev0, "discharging a non-soldier is refused with an event")

func test_wbar_graduation_ticks_in_sim(t) -> void:
	var r := _with_barracks(SEED_B + 1)
	var s = r[0]
	var bid: int = r[1]
	t.check(bid > 0, "a finished barracks")
	if bid <= 0:
		return
	var c = s.colony
	_apply_now(s, [Commands.recruit(0, bid, "militia", 1)])
	t.check(c.mil != null, "recruited")
	if c.mil == null:
		return
	var u: int = CA.soldiers(c)[0]
	t.check(c.mil.next_grad == s.tick + B.TRAIN_TICKS, "graduation stamped at recruit + TRAIN_TICKS")
	# Pull the graduation in so the test stays short (the rule itself is covered by test_army_barracks).
	var due: int = s.tick + 3
	c.mil.sol[u][CA.R_GRAD] = due
	c.mil._refresh_grad()
	while s.tick <= due:   # (the Sim ticks the army, then the clock: CA.tick sees `due` on the step that leaves it)
		s.step()
	t.check(c.mil.next_grad == -1 and s.army.is_live(u) and s.army.rank[u] >= 1, "B3: the Sim graduates the soldier on its tick")

func test_wbar_death_leaves_pop(t) -> void:
	var r := _with_barracks(SEED_B + 2)
	var s = r[0]
	var bid: int = r[1]
	t.check(bid > 0, "a finished barracks")
	if bid <= 0:
		return
	var c = s.colony
	_apply_now(s, [Commands.recruit(0, bid, "militia", 1)])
	t.check(c.mil != null, "recruited")
	if c.mil == null:
		return
	var pop1: int = c.population()
	var ag1: int = c.agents.size()
	var u: int = CA.soldiers(c)[0]
	s.army._die(u, -1, "battle")
	t.check(not s.army.is_live(u), "the row is dead")
	t.check(c.mil == null, "B4: the dead soldier's record is gone (last one: colony.mil null)")
	t.check(c.population() == pop1 - 1 and c.agents.size() == ag1, "pop drops by one; the colonist does not come back")
	s.step()
	_roundtrip(t, s, "after a soldier death")
