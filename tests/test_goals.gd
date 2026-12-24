extends RefCounted
## Lane goal-cards (sim/goals.gd): the goal cards' rules, pure tests (no nodes).
##
## - offer filtering on a stand-in colony: the tier rule, done / already-met cards skipped, the current tier first and
##   the lower tiers filling up to 3, rotation by done count + pid, [] with an active goal, deterministic;
## - can_pick's reasons and the "goal" command (pick / drop / dismiss / show) through Sim.enqueue + step;
## - completion on a real sandbox colony: sticky steps, only on the 30-tick cadence, done grows, a fresh offer;
## - saves: single player and pid 1 of a 2-player world, old saves (no "goals" key), pick-then-drop hashes as untouched;
## - every card completable: static (kinds, techs, produced resources exist) and dynamic (a fresh sandbox colony
##   places each card's buildings for real, researches its techs by marking them done, counts its production by
##   raising colony.produced, and steps the sim until the cadence check finishes the card, one card after another).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Goals = preload("res://sim/goals.gd")
const Tech = preload("res://sim/tech.gd")
const EC = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Levels = preload("res://sim/levels.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Res = Defs.Res
const DE_TAX_START: Array = preload("res://sim/econ/defs_econ.gd").TAX_START_BP
const DE_CLS_START: Array = preload("res://sim/econ/defs_econ.gd").TAX_INCOME_CLS_START_BP

const SEED := 4243

# ---- a stand-in colony for the offer rules (only what sim/goals.gd reads) ----

class FakeTech:
	var done := {}
	func unlocked(id: String) -> bool:
		return done.has(id)

class FakeColony:
	var tech := FakeTech.new()
	var buildings: Array = []
	var produced := Defs.zeros()
	var stock := Defs.zeros()
	var beds := 0
	func housing_capacity() -> int:
		return beds
	func add(kind: String, n := 1) -> void:
		for i in n:
			buildings.append({"kind": kind, "done": true})

static func _fake(t: int) -> FakeColony:
	var c := FakeColony.new()
	if t >= 2:
		c.beds = 4
		for r in [Res.PLANKS, Res.WHEAT, Res.CLOTH, Res.CUT_STONE]:
			c.stock[r] = 500          # first-hour: a card waits until the town can get what it needs
	if t >= 3:
		c.tech.done["surveying"] = true
		c.stock[Defs.Res.IRON] = 500   # words-1222: the iron goals wait for the first iron
	return c

## Every card on offer to a town over all rotations.
static func _all_offers(c) -> Array:
	var g = Goals.new()
	var out: Array = []
	for pid in 12:
		for id in g.offer(c, pid):
			if not out.has(id):
				out.append(id)
	return out

# ---- real sims ----

static func _sim():
	var s = Sim.new()
	s.new_game(SEED)
	return s

## A sandbox world (instant build, endless stock); every tech is cleared again unless `keep_tech`.
static func _sbx(keep_tech := false):
	var s = _sim()
	Sandbox.setup_new(s, Sandbox.START_EMPTY)
	if not keep_tech:
		s.colony.tech.done.clear()
	return s

static func _steps(s, n: int) -> void:
	for i in n:
		s.step()

## Step until the next step runs the goal check (the sim's tick % 30 pass), not running it.
static func _to_check(s) -> void:
	while s.tick % Goals.CHECK_TICKS != 0:
		s.step()

## Step through the next goal check (it runs in the step that starts on tick % 30 == 0).
static func _through_check(s) -> void:
	_to_check(s)
	s.step()

## A spot for a mine: on a deposit within 90 tiles of home, else (-1, -1).
static func _mine_spot(s, kind := "mine") -> Vector2i:
	var h: Vector2i = s.colony.home
	for r in range(2, 90):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var x := posmod(h.x + ox, Defs.WORLD_W)
				var y := h.y + oy
				if s.world.deposit_id_at(x, y) >= 0 and s.placement_error(kind, x, y) == "":   # v0.2.1: a mine skips saltpeter/oil
					return Vector2i(x, y)
	return Vector2i(-1, -1)

## Place a finished `kind` the way a player does (the place command; the sandbox builds it at once). Unlocks the
## tech that gates an S3 kind first. Returns the building id, 0 if no spot was found.
static func _build(s, kind: String) -> int:
	var c = s.colony
	if Defs.is_s3_kind(kind):
		for n in Tech.NODES:
			if n.kinds.has(kind):
				c.tech.done[String(n.id)] = true
	var p: Vector2i = _mine_spot(s, kind) if bool(Defs.bdef(kind).get("deposit", false)) else Sandbox._spot(s, kind, c.home)
	if p.x < 0:
		return 0
	var n0: int = c.buildings.size()
	s.enqueue(Commands.place(s.tick, kind, p.x, p.y))
	s.step()
	if c.buildings.size() <= n0:
		return 0
	var b = c.buildings[c.buildings.size() - 1]
	if String(b.kind) != kind:
		return 0
	if not b.done:
		c.debug_complete(int(b.id))
	return int(b.id) if b.done else 0

static func _count(c, kind: String) -> int:
	var n := 0
	for b in c.buildings:
		if b.done and String(b.kind) == kind:
			n += 1
	return n

static func _pick(s, id: String) -> void:
	s.enqueue(Commands.goal_pick(s.tick, id))
	s.step()

## Sign the town charter (a sandbox world needs no Town Hall for it).
static func _charter(s) -> void:
	s.enqueue(load("res://sim/econ/commands_econ.gd").charter(s.tick))
	_steps(s, 2)

static func _op(s, op: String) -> void:
	s.enqueue(Commands.goal_op(s.tick, op))
	s.step()

static func _reload(s):
	var s2 = Sim.new()
	var err := SaveSystem.from_json(SaveSystem.to_json(s, 1), s2)
	return s2 if err == "" else null

# ---- 1. offers ----

func test_goals_tier_rule(t) -> void:
	t.check(Goals.tier(_fake(1)) == 1, "no beds, no tech: tier 1")
	t.check(Goals.tier(_fake(2)) == 2, "beds: tier 2")
	t.check(Goals.tier(_fake(3)) == 3, "a tech done: tier 3")
	var c := FakeColony.new()
	c.tech.done["mining"] = true
	t.check(Goals.tier(c) == 3, "a tech done without beds: tier 3")
	# The same on a real colony: the landing, then a finished shelter, then a tech.
	var s = _sim()
	var rc = s.colony
	t.check(rc.housing_capacity() == 0 and rc.tech.done.is_empty(), "the landing has no beds and no tech")
	t.check(Goals.tier(rc) == 1, "the landing is tier 1")
	var g = s.players[0].goals
	t.check(g.can_pick(rc, "homes") == "not yet" and g.can_pick(rc, "iron") == "not yet", "tier 2/3 cards locked at the landing")
	var p := Sandbox._spot(s, "shelter", rc.home)
	var id: int = rc.place_checked("shelter", p.x, p.y)
	rc.debug_complete(id)
	t.check(rc.housing_capacity() > 0 and Goals.tier(rc) == 2, "a finished shelter: tier 2 (beds %d)" % rc.housing_capacity())
	t.check(g.can_pick(rc, "homes") == "" and g.can_pick(rc, "iron") == "not yet", "tier 2 open, tier 3 not")
	rc.tech.done["surveying"] = true
	t.check(Goals.tier(rc) == 3 and g.can_pick(rc, "iron") == "", "a tech done: tier 3, iron pickable")
	var cs = _sbx()
	cs.colony.tech.done["surveying"] = true
	var cg = cs.players[0].goals
	t.check(Goals.tier(cs.colony) == 3 and cg.can_pick(cs.colony, "faster") == "not yet", "no charter: tier 3, the tier 4 card locked")
	_charter(cs)
	t.check(Goals.tier(cs.colony) == 4 and cg.can_pick(cs.colony, "faster") == "", "the charter signed: tier 4, its card open")

func test_goals_offer_tiers_and_fill(t) -> void:
	var g = Goals.new()
	t.check(g.offer(_fake(1), 0) == ["roof", "food", "lumber"], "tier 1 offer: %s" % [g.offer(_fake(1), 0)])
	t.check(g.offer(_fake(2), 0) == ["homes", "bread", "cloth"], "tier 2 offer: %s" % [g.offer(_fake(2), 0)])
	t.check(g.offer(_fake(3), 0) == ["iron", "power", "safe"], "tier 3 offer: %s" % [g.offer(_fake(3), 0)])
	# Current tier first, then the lower tiers' leftovers in list order to fill 3.
	g.done = ["iron", "power", "safe"]
	t.check(g.offer(_fake(3), 0) == ["town", "homes", "bread"], "tier 3 with one card left fills from tier 2: %s" % [g.offer(_fake(3), 0)])
	g.done = ["iron", "power", "safe", "town", "homes", "bread", "cloth"]
	t.check(g.offer(_fake(3), 0) == ["stonework", "lab", "roof"], "fills through tier 2 into tier 1: %s" % [g.offer(_fake(3), 0)])
	g.done = []
	for cd in Goals.CARDS:
		g.done.append(cd.id)
	t.check(g.offer(_fake(3), 0).is_empty(), "every card done: no offer")
	t.check(Goals.OFFER_N == 3, "offers hold 3 cards")

func test_goals_offer_skips_done_and_met(t) -> void:
	var g = Goals.new()
	g.done = ["food"]
	var o: Array = g.offer(_fake(1), 0)
	t.check(not o.has("food") and o.size() == 2, "a done card is not offered: %s" % [o])
	g.done = []
	var c := _fake(1)
	c.add("shelter"); c.add("campfire")
	t.check(g.offer(c, 0).has("roof"), "a partly met card is still offered")
	c.add("storage")
	o = g.offer(c, 0)
	t.check(not o.has("roof") and o == ["food", "lumber"], "an already met card is not offered: %s" % [o])
	# Met in a lower tier too (stonework all built on a tier 3 colony with one tier 3 card left).
	var c3 := _fake(3)
	c3.add("quarry"); c3.add("mason"); c3.add("warehouse")
	g.done = ["iron", "power", "safe"]
	o = g.offer(c3, 0)
	t.check(o == ["town", "homes", "bread"] and not o.has("stonework"), "met lower-tier card skipped: %s" % [o])
	c3.add("house", 2)
	c3.beds = 16
	o = g.offer(c3, 0)
	t.check(o == ["town", "bread", "cloth"], "homes met too: %s" % [o])
	# A production step counts too.
	var cf := _fake(1)
	cf.add("forager"); cf.add("farm")
	t.check(g.offer(cf, 0).has("food"), "food offered before 20 wheat")
	cf.produced[Res.WHEAT] = 20
	t.check(not g.offer(cf, 0).has("food"), "food met with 20 wheat: not offered")

func test_goals_offer_rotation(t) -> void:
	var g = Goals.new()
	var c := _fake(1)
	t.check(g.offer(c, 1) == ["food", "lumber", "roof"], "pid 1 rotates by 1: %s" % [g.offer(c, 1)])
	t.check(g.offer(c, 2) == ["lumber", "roof", "food"], "pid 2 rotates by 2: %s" % [g.offer(c, 2)])
	t.check(g.offer(c, 3) == g.offer(c, 0), "rotation wraps (3 cards, pid 3 = pid 0)")
	var c2 := _fake(2)
	t.check(g.offer(c2, 1) == ["bread", "cloth", "stonework"], "tier 2 pid 1: %s" % [g.offer(c2, 1)])
	g.done = ["homes"]
	t.check(g.offer(c2, 0) == ["cloth", "stonework", "lab"], "one done (row of 4) rotates by 1: %s" % [g.offer(c2, 0)])
	t.check(g.offer(c2, 1) == ["stonework", "lab", "bread"], "one done + pid 1 rotates by 2: %s" % [g.offer(c2, 1)])
	# Done cards in another tier still count for the rotation of this tier's row.
	g.done = ["roof", "food"]
	t.check(g.offer(c2, 0) == ["cloth", "stonework", "lab"], "two done (tier 1) rotate tier 2 by 2: %s" % [g.offer(c2, 0)])
	# The lower tiers' fill is not rotated.
	g.done = ["iron", "power", "safe"]
	t.check(g.offer(_fake(3), 1) == ["town", "homes", "bread"], "fill from a lower tier is in list order: %s" % [g.offer(_fake(3), 1)])

## first-hour row 1: no card whose goods this town can not get, and the card that leads there is on offer instead.
func test_goals_offer_only_what_the_town_can_make(t) -> void:
	var g = Goals.new()
	var c := FakeColony.new()
	c.beds = 4
	c.add("shelter"); c.add("campfire"); c.add("woodcutter")
	for pid in 6:
		var o: Array = g.offer(c, pid)
		t.check(o == ["lumber", "roof", "food"], "a bed, no planks, no sawmill, pid %d: %s" % [pid, o])
	g.done = ["roof", "food"]
	t.check(g.offer(c, 0) == ["lumber"], "only the sawmill leads on: %s" % [g.offer(c, 0)])
	c.stock[Res.PLANKS] = 12          # a few planks in a crate are not a sawmill
	t.check(g.offer(c, 0) == ["lumber"], "12 planks: no house, ranch or lab yet: %s" % [g.offer(c, 0)])
	c.stock[Res.PLANKS] = 0
	c.add("sawmill")
	var a := _all_offers(c)
	t.check(a.has("homes") and a.has("cloth") and a.has("stonework") and a.has("lab"), "the sawmill opens the rest: %s" % [a])
	t.check(not a.has("bread"), "the bakery waits for cut stone: %s" % [a])
	c.add("mason")
	t.check(not _all_offers(c).has("bread"), "bread waits for wheat: %s" % [_all_offers(c)])
	c.add("farm")
	t.check(_all_offers(c).has("bread"), "farm and mason: bread: %s" % [_all_offers(c)])
	c.tech.done["surveying"] = true
	a = _all_offers(c)
	t.check(a.has("iron") and not a.has("power") and not a.has("safe") and not a.has("town"), "tier 3 without cloth and iron: %s" % [a])
	c.add("weaver")
	c.add("smelter")
	a = _all_offers(c)
	t.check(a.has("power") and a.has("safe") and a.has("town"), "with cloth and iron: %s" % [a])
	# Goods that were bought count, and so does a maker that burned down after its first goods.
	var b := FakeColony.new()
	b.beds = 4
	b.stock[Res.PLANKS] = 60
	t.check(_all_offers(b).has("homes"), "60 bought planks are two houses: %s" % [_all_offers(b)])
	b.stock[Res.PLANKS] = 0
	b.produced[Res.PLANKS] = 5
	g.done = []
	t.check(g.offer(b, 1)[0] == "lumber" and _all_offers(b).has("homes"), "the sawmill burned: lumber first, homes stay: %s" % [g.offer(b, 1)])

func test_goals_offer_empty_when_active_and_deterministic(t) -> void:
	var g = Goals.new()
	var c := _fake(2)
	var a: Array = g.offer(c, 1)
	t.check(a == g.offer(c, 1), "same state, same offer")
	var g2 = Goals.new()
	t.check(g2.offer(c, 1) == a, "another Goals with the same state: same offer")
	t.check(g.can_pick(c, "homes") == "", "homes pickable")
	t.check(g.run(c, {"op": "pick", "goal": "homes"}) == "", "pick runs")
	t.check(g.offer(c, 0).is_empty() and g.offer(c, 1).is_empty(), "no offer with an active goal")
	g.run(c, {"op": "drop"})
	t.check(g.offer(c, 1) == a, "dropped: the same offer again")

# ---- 2. can_pick and the command ----

func test_goals_can_pick_reasons(t) -> void:
	var s = _sim()
	var c = s.colony
	var g = s.players[0].goals
	t.check(g.can_pick(c, "nope") == "unknown goal", "unknown id")
	t.check(g.can_pick(c, "") == "unknown goal", "empty id")
	t.check(g.can_pick(c, "iron") == "not yet", "tier 3 at tier 1")
	t.check(g.can_pick(c, "roof") == "", "tier 1 pickable")
	g.done.append("food")
	t.check(g.can_pick(c, "food") == "already done", "done card")
	g.done.clear()
	g.active = "roof"
	t.check(g.can_pick(c, "roof") == "already chosen", "active card")
	t.check(g.run(c, {"op": "pick", "goal": "roof"}) == "already chosen", "run returns the reason")
	t.check(g.run(c, {"op": "bogus"}) == "unknown op", "unknown op")
	g.active = ""

func test_goals_commands_through_sim(t) -> void:
	var s = _sim()
	var g = s.players[0].goals
	var h0: int = s.state_hash()
	# A bad pick changes nothing (the hash is that of an untouched game: compare with a twin stepped the same).
	var twin = _sim()
	_pick(s, "iron")
	twin.step()
	t.check(g.active == "" and not g.has_state(), "a 'not yet' pick did nothing")
	_pick(s, "nope")
	twin.step()
	t.check(g.active == "" and not g.has_state(), "an unknown pick did nothing")
	t.check(s.state_hash() == twin.state_hash() and h0 != 0, "bad picks leave the state as untouched")
	_pick(s, "roof")
	t.check(g.active == "roof" and g.steps == 0, "pick: active roof")
	t.check(g.has_state(), "a picked goal is state")
	var before: Array = g.canonical()
	_pick(s, "nope")
	t.check(g.canonical() == before, "a bad pick with an active goal changes nothing")
	_pick(s, "roof")
	t.check(g.canonical() == before, "picking the active card again changes nothing")
	_op(s, "drop")
	t.check(g.active == "" and g.steps == 0, "drop clears the goal")
	t.check(not g.done.has("roof"), "a dropped goal is not done")
	_op(s, "dismiss")
	t.check(g.dismissed and g.has_state(), "dismiss hides the offer (state)")
	t.check(not g.offer(s.colony, 0).is_empty(), "the offer itself is still computed while dismissed")
	_op(s, "show")
	t.check(not g.dismissed, "show brings it back")
	_op(s, "dismiss")
	_pick(s, "food")
	t.check(g.active == "food" and not g.dismissed, "a pick clears dismissed")
	_op(s, "drop")
	t.check(not g.has_state(), "picked, dropped, shown: no state left")

# ---- 3. completion ----

func test_goals_completion_sticky_and_cadence(t) -> void:
	var s = _sbx()
	var c = s.colony
	var g = s.players[0].goals
	t.check(g.offer(c, 0) == ["roof", "food", "lumber"], "sandbox start (tech cleared): tier 1 offer %s" % [g.offer(c, 0)])
	_pick(s, "roof")
	t.check(g.active == "roof", "picked roof")
	var shelter := _build(s, "shelter")
	var fire := _build(s, "campfire")
	t.check(shelter > 0 and fire > 0, "shelter %d and campfire %d built" % [shelter, fire])
	_through_check(s)
	t.check(g.active == "roof" and g.steps == 3, "two steps met after the check: steps %d" % g.steps)
	t.check(g.next_step(c) == 2, "next step: storage (%d)" % g.next_step(c))
	# Remove the campfire: its step stays met.
	s.enqueue(Commands.deconstruct(s.tick, fire))
	s.step()
	t.check(_count(c, "campfire") == 0, "the campfire is gone")
	t.check(not Goals.step_met(c, Goals.card("roof").steps[1]), "campfire step not met now")
	_through_check(s)
	t.check(g.steps == 3 and g.is_met(c, 1), "the campfire step stays met (sticky): steps %d" % g.steps)
	# The last step met just after a check: nothing happens until the next tick % 30 pass.
	s.step()   # now past the check tick
	var store := _build(s, "storage")
	t.check(store > 0 and Goals.all_met(c, Goals.card("roof")) == false, "storage built; campfire gone so all_met is false (the sticky bit carries it)")
	var early := 0
	while s.tick % Goals.CHECK_TICKS != 0:
		if g.active != "roof":
			early += 1
		s.step()
	t.check(early == 0, "no completion between checks")
	t.check(g.active == "roof" and g.done.is_empty(), "still active right before the check (tick %d)" % s.tick)
	s.step()
	t.check(g.active == "" and g.done == ["roof"] and g.steps == 0, "completed on the check: done %s active '%s'" % [g.done, g.active])
	var o: Array = g.offer(c, 0)
	t.check(not o.is_empty() and not o.has("roof"), "a fresh offer without roof: %s" % [o])
	t.check(g.can_pick(c, "roof") == "already done", "roof can't be picked again")
	# No check without an active goal: nothing changes over a few checks.
	var before: Array = g.canonical()
	_steps(s, 70)
	t.check(g.canonical() == before, "no goal: state unchanged")

func test_goals_no_completion_without_check(t) -> void:
	# check() itself completes at once when all steps hold; the sim only calls it on the cadence.
	var s = _sbx()
	var c = s.colony
	var g = s.players[0].goals
	_build(s, "shelter"); _build(s, "campfire"); _build(s, "storage")
	t.check(Goals.all_met(c, Goals.card("roof")), "roof all met before picking")
	t.check(not g.offer(c, 0).has("roof"), "an already met card is not offered")
	_to_check(s)
	s.step()                        # a check passes with no goal
	_pick(s, "roof")                # picking it is still allowed (can_pick does not test all_met)
	t.check(g.active == "roof", "picked while met")
	var n := 0
	while g.active == "roof" and n < 40:
		s.step()
		n += 1
	t.check(g.done == ["roof"] and n <= 30, "completed within one cadence (%d steps)" % n)

# ---- 4. saves ----

func test_goals_save_round_trip_single(t) -> void:
	var s = _sbx()
	var g = s.players[0].goals
	_pick(s, "roof")
	_build(s, "shelter")
	_through_check(s)
	g.done = ["food", "lumber"]
	g.dismissed = true
	t.check(g.active == "roof" and g.steps == 1, "state to save: roof, step 0 met (steps %d)" % g.steps)
	t.check(s.to_dict().has("goals"), "the save has a goals key")
	var s2 = _reload(s)
	t.check(s2 != null, "the save loads")
	if s2 == null:
		return
	var g2 = s2.players[0].goals
	t.check(g2.canonical() == g.canonical(), "goals round trip: %s vs %s" % [g2.canonical(), g.canonical()])
	t.check(s2.state_hash() == s.state_hash(), "same state hash after load")
	_steps(s, 45); _steps(s2, 45)
	t.check(s2.state_hash() == s.state_hash(), "same state hash after stepping on")

func test_goals_save_round_trip_two_players(t) -> void:
	var s = _sim()
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "a second player")
	if p == null:
		return
	var cmd: Dictionary = Commands.goal_pick(s.tick, "food")
	cmd["by"] = 1
	s.enqueue(cmd)
	_pick(s, "roof")
	t.check(s.players[0].goals.active == "roof" and s.players[1].goals.active == "food",
		"each player's own goal: '%s' / '%s'" % [s.players[0].goals.active, s.players[1].goals.active])
	s.players[1].goals.done = ["lumber"]
	var c1: Dictionary = Commands.goal_op(s.tick, "dismiss")
	c1["by"] = 1
	s.enqueue(c1)
	s.step()
	t.check(s.players[1].goals.dismissed and not s.players[0].goals.dismissed, "pid 1's dismiss is pid 1's only")
	var s2 = _reload(s)
	t.check(s2 != null and s2.players.size() == 2, "two players after load")
	if s2 == null or s2.players.size() != 2:
		return
	t.check(s2.players[0].goals.canonical() == s.players[0].goals.canonical(), "pid 0's goals survive")
	t.check(s2.players[1].goals.canonical() == s.players[1].goals.canonical(), "pid 1's goals survive: %s" % [s2.players[1].goals.canonical()])
	t.check(s2.state_hash() == s.state_hash(), "same state hash after load")

func test_goals_old_save_loads_as_no_goal(t) -> void:
	var s = _sim()
	_pick(s, "roof")
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	t.check(d.sim.has("goals"), "the save has goals")
	d.sim.erase("goals")
	var s2 = Sim.new()
	var err := SaveSystem.from_json(JSON.stringify(d), s2)
	t.check(err == "", "an old save loads: '%s'" % err)
	t.check(s2.players[0].goals.active == "" and not s2.players[0].goals.has_state(), "no goals key: no goal")
	t.check(s2.players[0].goals.offer(s2.colony, 0) == ["roof", "food", "lumber"], "and the landing offer")
	# Bad values load as no goal too.
	var g = Goals.new()
	g.load_save({"active": "nope", "steps": 7, "done": ["roof", "bogus", "roof"], "dismissed": false})
	t.check(g.active == "" and g.steps == 0 and g.done == ["roof"], "bad ids dropped: %s" % [g.canonical()])
	g.load_save(null)
	t.check(not g.has_state(), "null: no goal")
	g.load_save("junk")
	t.check(not g.has_state(), "junk: no goal")

func test_goals_pick_then_drop_hashes_as_untouched(t) -> void:
	var a = _sim()
	var b = _sim()
	_pick(a, "roof")
	b.step()
	t.check(a.state_hash() != b.state_hash(), "an active goal is in the hash")
	_op(a, "drop")
	b.step()
	t.check(not a.players[0].goals.has_state(), "picked then dropped: no state")
	t.check(a.state_hash() == b.state_hash(), "same hash as a game that never touched goals")
	t.check(not a.to_dict().has("goals"), "no goals key in the save")
	_steps(a, 40); _steps(b, 40)
	t.check(a.state_hash() == b.state_hash(), "still the same after stepping on")

# ---- 6. every card completable ----

## Resources some building outputs (recipe / craft "out"); wheat is grown by farms (Colony.grows_wheat).
static func _made_by(r: int) -> Array:
	var out: Array = []
	for table in [Defs.BUILDINGS, Defs.BUILDINGS_S3]:
		for k in table:
			var d: Dictionary = table[k]
			for key in ["recipe", "craft"]:
				if d.has(key) and typeof(d[key].get("out")) == TYPE_INT and int(d[key].out) == r:
					out.append(k)
	if r == Res.WHEAT and Defs.has_kind("farm"):
		out.append("farm")
	return out

func test_goals_cards_static(t) -> void:
	var ids := {}
	var techs := {}
	for n in Tech.NODES + Tech.LEVELS_NODES + Tech.SPACE_NODES + Tech.JOBS_NODES + Tech.TRANSPORT_NODES + Tech.NAVY_NODES:
		techs[String(n.id)] = true
		t.check(Goals.tech_name(String(n.id)) == String(n.name), "a goal calls %s by its name: %s" % [n.id, Goals.tech_name(String(n.id))])
	for cd in Goals.CARDS:
		var id := String(cd.id)
		t.check(not ids.has(id), "duplicate card id %s" % id)
		ids[id] = true
		t.check(int(cd.tier) >= 1 and int(cd.tier) <= 4, "%s: tier %d" % [id, int(cd.tier)])
		t.check(String(cd.get("name", "")) != "" and String(cd.get("desc", "")) != "", "%s: name and desc" % id)
		t.check(not cd.steps.is_empty() and cd.steps.size() <= 30, "%s: %d steps" % [id, cd.steps.size()])
		for st in cd.steps:
			match String(st[0]):
				"b":
					t.check(st.size() == 3 and Defs.has_kind(String(st[1])) and int(st[2]) >= 1, "%s: building step %s" % [id, st])
					if Defs.has_kind(String(st[1])):
						t.check(bool(Defs.bdef(String(st[1])).get("buildable", true)), "%s: %s is buildable" % [id, st[1]])
					else:
						continue
				"t":
					t.check(st.size() == 2 and (String(st[1]) == "" or techs.has(String(st[1]))), "%s: tech step %s" % [id, st])
				"p":
					t.check(st.size() == 3 and int(st[1]) >= 0 and int(st[1]) < Defs.RES_COUNT and int(st[2]) >= 1, "%s: production step %s" % [id, st])
					if int(st[1]) >= 0 and int(st[1]) < Defs.RES_COUNT:
						t.check(not _made_by(int(st[1])).is_empty(), "%s: nothing makes %s" % [id, Defs.RES_IDS[int(st[1])]])
				"beds", "firm":
					t.check(st.size() == 2 and int(st[1]) >= 1, "%s: %s" % [id, st])
				"charter":
					t.check(st.size() == 1, "%s: %s" % [id, st])
				"lv":
					t.check(st.size() == 3 and Levels.has_levels(String(st[1])) and Levels.valid_level(String(st[1]), int(st[2])), "%s: level step %s" % [id, st])
				_:
					t.check(false, "%s: unknown step kind %s" % [id, st])
					continue
			var tx := Goals.step_text(st)
			t.check(tx != "?" and tx != "", "%s: step text for %s" % [id, st])
			var sh := Goals.step_short(st)
			t.check(sh != "?" and sh != "" and sh.length() <= 24, "%s: short text '%s'" % [id, sh])
	t.check(Goals.CARDS.size() == 15, "15 cards (%d)" % Goals.CARDS.size())
	for tr in [1, 2, 3]:
		var n := 0
		for cd in Goals.CARDS:
			if int(cd.tier) == tr:
				n += 1
		t.check(n >= Goals.OFFER_N, "tier %d has at least %d cards (%d)" % [tr, Goals.OFFER_N, n])

## Bring every step of `id` true on the sandbox colony the way a player would (buildings placed for real; techs marked
## researched; production counted in colony.produced; beds from extra shelters). Returns "" or what failed.
static func _do_card(s, id: String) -> String:
	var c = s.colony
	for st in Goals.card(id).steps:
		match String(st[0]):
			"b":
				var kind := String(st[1])
				var guard := 0
				while _count(c, kind) < int(st[2]) and guard < 6:
					if _build(s, kind) == 0:
						return "could not place %s" % kind
					guard += 1
			"t":
				var tid := String(st[1])
				c.tech.done[tid if tid != "" else "surveying"] = true
			"p":
				c.produced[int(st[1])] = maxi(int(c.produced[int(st[1])]), int(st[2]))
			"beds":
				var guard := 0
				while c.housing_capacity() < int(st[1]) and guard < 10:
					if _build(s, "shelter") == 0:
						return "could not place a shelter"
					guard += 1
			"charter":
				s.enqueue(EC.charter(s.tick))
				s.step()
			"firm":
				if c.econ.firms.count() < int(st[1]) and c.econ.firms.create("forager", -1, DE.ACC_HH + DE.Cls.OWN) < 0:
					return "no company"
			"lv":
				for b in c.buildings.filter(func(x): return x.done and String(x.kind) == String(st[1])):
					while Levels.lv(b) < int(st[2]):
						var at := Levels.lv(b)
						s.enqueue(Commands.upgrade(s.tick, int(b.id), at + 1))
						s.step()
						if Levels.lv(b) == at:
							break              # this one can't (a family owns it, or no room to grow): the next
				if not Goals.step_met(c, st):
					return "could not upgrade a %s" % st[1]
	return ""

## first-hour row 3: the charter card comes up with the finished Town Hall, the company card with the charter.
func test_goals_charter_and_company_when_ready(t) -> void:
	var s = _sbx()
	var c = s.colony
	var g = s.players[0].goals
	c.tech.done["civics"] = true
	t.check(not _all_offers(c).has("charter") and not _all_offers(c).has("company"), "no Town Hall: neither card")
	t.check(_build(s, "town_hall") > 0, "a Town Hall stands")
	var o: Array = g.offer(c, 0)
	t.check(o[0] == "charter" and not o.has("company"), "the hall stands: the charter leads: %s" % [o])
	t.check(Goals.step_short(g.first_open(c, "charter")) == "sign the charter", "its next step")
	s.enqueue(EC.charter(s.tick))
	s.step()
	t.check(c.econ.chartered(), "signed")
	for fid in c.econ.firms.n:
		c.econ.firms.status[fid] = DE.FS_FREE
	o = g.offer(c, 0)
	t.check(o[0] == "company" and not o.has("charter"), "chartered, no company: %s" % [o])
	var fid: int = c.econ.firms.create("forager", -1, DE.ACC_HH + DE.Cls.OWN)
	t.check(fid >= 0 and not g.offer(c, 0).has("company"), "a company stands: the card is gone: %s" % [g.offer(c, 0)])

func test_goals_every_card_completable(t) -> void:
	var s = _sbx()
	var c = s.colony
	var g = s.players[0].goals
	for cd in Goals.CARDS:
		var id := String(cd.id)
		if g.done.has(id):
			continue
		if int(cd.tier) == 4 and Goals.tier(c) < 4:
			_charter(s)
		var why: String = g.can_pick(c, id)
		t.check(why == "", "%s pickable in list order (tier %d): '%s'" % [id, Goals.tier(c), why])
		if why != "":
			continue
		_pick(s, id)
		t.check(g.active == id, "%s picked" % id)
		var e := _do_card(s, id)
		t.check(e == "", "%s: %s" % [id, e])
		var n := 0
		while g.active == id and n < Goals.CHECK_TICKS + 2:
			s.step()
			n += 1
		t.check(g.done.has(id) and g.active == "", "%s completed by the check (%d steps; steps %d, next %d)" % [id, n, g.steps, g.next_step(c)])
		if g.active == id:
			_op(s, "drop")
	t.check(g.done.size() == Goals.CARDS.size(), "every card done: %s" % [g.done])
	t.check(g.offer(c, 0).is_empty(), "nothing left to offer")

## lane goal-cards-2: the one-pass building counts (count_kinds / checklist / offer) read the same as the per-step walk.
func test_goals_counts_match_per_step(t) -> void:
	var s = _sbx()
	var c = s.colony
	var g = s.players[0].goals
	_build(s, "shelter")
	_build(s, "shelter")
	_build(s, "campfire")
	var cnt := {}
	for cd in Goals.CARDS:
		var sts: Array = cd.steps
		Goals.count_kinds(c, sts, cnt)
		for st in sts:
			t.check(Goals.step_met(c, st, cnt) == Goals.step_met(c, st), "%s %s: met with counts = met by walk" % [cd.id, st])
			t.check(Goals.step_progress(c, st, cnt) == Goals.step_progress(c, st), "%s %s: progress with counts = by walk" % [cd.id, st])
		g.active = String(cd.id)
		g.steps = 0
		var rows: Array = g.checklist(c)
		t.check(rows.size() == sts.size(), "%s: a checklist row per step" % cd.id)
		for i in sts.size():
			var pr: Array = Goals.step_progress(c, sts[i])
			t.check(rows[i] == [g.is_met(c, i), int(pr[0]), int(pr[1])], "%s step %d: checklist row %s" % [cd.id, i, rows[i]])
	g.active = ""
	g.steps = 0
	Goals.count_kinds(c, Goals.card("roof").steps, cnt, 0b11)
	t.check(not cnt.has("shelter") and not cnt.has("campfire") and cnt.get("storage", -1) == _count(c, "storage"),
		"count_kinds skips the steps already met: %s" % cnt)
	t.check(int(Goals.card("roof").steps.size()) == 3 and g.offer(c, 0) == g.offer(c, 0), "offer stable across calls")
	# A loaded colony (save -> JSON -> load): its building kinds must still hit count_kinds' String keys
	# (lane goal-cards-3 review: a StringName/int kind would make cnt.has(b.kind) miss silently).
	var s2 = _reload(s)
	t.check(s2 != null, "the colony reloads")
	if s2 == null:
		return
	var c2 = s2.colony
	var typed := true
	for b in c2.buildings:
		typed = typed and typeof(b.kind) == TYPE_STRING
	t.check(typed and c2.buildings.size() == c.buildings.size(), "loaded buildings keep String kinds")
	for cd in Goals.CARDS:
		Goals.count_kinds(c2, cd.steps, cnt)
		for st in cd.steps:
			t.check(Goals.step_met(c2, st, cnt) == Goals.step_met(c, st) and Goals.step_progress(c2, st, cnt) == Goals.step_progress(c, st),
				"%s %s: loaded colony counts = original walk" % [cd.id, st])

## Lane army-ui-pvp: the goal column moves right past an open LEFT side panel (Build mode's picker) instead of covering
## it, right-docked panels (the building panel, the minimap) leave its x alone, and the centred panel's free span lies
## between the two.
func test_goals_cards_clear_side_panels(t) -> void:
	var GC = load("res://ui/goal_cards.gd")
	var view := Vector2(1280, 720)
	var dock := Rect2(6, 80, 260, 560)
	var right := Rect2(900, 100, 370, 400)
	t.check(is_equal_approx(GC._clear_x(6.0, 200.0, view, []), 6.0), "no side panel: the column stays at x=6")
	var x: float = GC._clear_x(6.0, 200.0, view, [dock])
	t.check(x >= dock.end.x, "left dock: the column moves right of it (x=%s, dock ends %s)" % [x, dock.end.x])
	t.check(not Rect2(x, 80, 200, 300).intersects(dock), "left dock: the moved column does not meet it")
	t.check(is_equal_approx(GC._clear_x(6.0, 200.0, view, [right]), 6.0), "right panel: the column's x is unchanged")
	t.check(is_equal_approx(GC._clear_x(6.0, 200.0, view, [Rect2()]), 6.0), "an empty rect is ignored")
	var span: Vector2 = GC._free_span(view, [dock, right])
	t.check(span.x >= dock.end.x and span.y <= right.position.x and span.x < span.y,
		"free span %s lies between the dock (ends %s) and the right panel (starts %s)" % [span, dock.end.x, right.position.x])
	var whole: Vector2 = GC._free_span(view, [])
	t.check(is_equal_approx(whole.x, 0.0) and is_equal_approx(whole.y, view.x), "no side panel: the whole width")

## v0.2.0 QA: F1 (main.hud_hidden) hid the HUD but left the "Choose a goal" strip / checklist on screen.
class _HudHiddenMain extends RefCounted:
	var sim = {"colony": {}}
	var playing := true
	var title = null
	var hud_hidden := true

func test_goals_cards_hide_with_f1(t) -> void:
	var g = load("res://ui/goal_cards.gd").new()
	var m := _HudHiddenMain.new()
	g.main = m
	t.check(g._hidden_now(), "F1 (hud_hidden): the goal cards hide with the rest of the HUD")
	m.hud_hidden = false
	m.playing = false
	t.check(g._hidden_now(), "not playing: still hidden (the old rule unchanged)")
	g.free()

## simp-a 7: the late joiner's "You are Lata, blue" card and the goal column covered the left side together: the
## column waits till the card is gone.
class _CardHud extends RefCounted:
	var up := true
	func colour_card_up() -> bool:
		return up

class _CardMain extends RefCounted:
	var sim = {"colony": {}}
	var playing := true
	var title = null
	var hud_hidden := false
	var hud = _CardHud.new()

func test_goals_cards_wait_for_colour_card(t) -> void:
	var g = load("res://ui/goal_cards.gd").new()
	var m := _CardMain.new()
	g.main = m
	t.check(g._hidden_now(), "the colour card is up: the goal column is hidden")
	g.free()

## The same for "While you were away": on a phone the goal column lay over the card.
class _AwayHud extends Node:
	var away_card := PanelContainer.new()

class _AwaySim extends RefCounted:
	var colony := {}
	var players := [{"defeated": false, "colony": {}}]     # (the cards ask for the player's own town: space)

class _AwayMain extends RefCounted:
	var sim
	var playing := true
	var title = null
	var hud_hidden := false
	var hud_survival := _AwayHud.new()

func test_goals_cards_wait_for_away_card(t) -> void:
	var g = load("res://ui/goal_cards.gd").new()
	var m := _AwayMain.new()
	m.sim = _AwaySim.new()
	g.main = m
	t.check(g._hidden_now(), "the away card is up: the goal column is hidden")
	m.hud_survival.away_card.visible = false
	t.check(not g._hidden_now(), "closed: the goals are back")
	m.hud_survival.away_card.free()
	m.hud_survival.free()
	g.free()

## wave-a2 (pacts-3's titlemp run): the "Hosting: invite code ..." chip came back wider over the goal cards and stayed
## on them until the next refresh. A chip that moved, grew or went makes the column stale at once, and it goes under it.
class _ChipHud extends RefCounted:
	var chip := Rect2()
	func session_chip_rect() -> Rect2:
		return chip

class _ChipMain extends RefCounted:
	var hud = _ChipHud.new()

func test_goals_cards_follow_the_hosting_chip(t) -> void:
	var g = load("res://ui/goal_cards.gd").new()
	var m := _ChipMain.new()
	g.main = m
	t.check(not g._stale(), "no chip: nothing to do")
	m.hud.chip = Rect2(500, 118, 120, 22)
	t.check(g._stale(), "a chip appeared: re-place now")
	g._chip = m.hud.chip
	t.check(not g._stale(), "placed for this chip: quiet")
	m.hud.chip = Rect2(327, 118, 458, 22)
	t.check(g._stale(), "it grew: re-place now")
	var room: Vector2 = g._room(Rect2(12, 0, 340, 720), Vector2(1280, 720), false)
	t.check(room.x >= 140.0, "the column starts under it (%s)" % room)
	g.free()

## Lane simp-b (simplicity review item 4): the "Your first steps" card after the charter reads the sim (never sends):
## none before the charter; three rows in a citizens world; a tax change ticks the tax step; the market step is goods
## sold for the town's money; a ticked step stays ticked; all ticked shows briefly, then the card goes for good.
class _FirstMain extends RefCounted:
	var sim

func test_goals_first_steps_after_charter(t) -> void:
	var GC = load("res://ui/goal_cards.gd")
	var CE = load("res://sim/econ/commands_econ.gd")
	var Charter = load("res://sim/charter.gd")
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	s.step()
	var c = s.colony
	t.check(GC.first_steps(c).is_empty(), "before the charter: no first steps")
	s.enqueue(CE.charter(s.tick))
	s.step()
	s.step()
	t.check(Charter.chartered(c), "the town is chartered")
	var rows: Array = GC.first_steps(c)
	t.check(rows.size() == 3, "citizens world: three steps (%s)" % [rows])
	if rows.size() != 3:
		return
	t.check(String(rows[0][0]) == GC.FIRST_TAX % "Economy (Y)" and String(rows[1][0]) == GC.FIRST_CREW
		and String(rows[2][0]) == GC.FIRST_MARKET % Charter.currency_name(c), "the step texts (%s)" % [rows])
	t.check(not bool(rows[0][1]), "tax step open right after the charter")
	t.check(bool(rows[1][1]) == (c.cit.crew_ids().size() > 0), "crew step = someone on the works crew")
	var g = GC.new()
	var m := _FirstMain.new()
	m.sim = s
	g.main = m
	g.first_done_s = 0.0
	var shown: Array = g._first_rows(c)
	t.check(shown.size() == 3 and not bool(shown[0][1]), "the card shows with the tax step open")
	s.enqueue(CE.set_tax(s.tick, "income", -1, 2000))
	s.step()
	s.step()
	rows = GC.first_steps(c)
	t.check(bool(rows[0][1]), "a tax change ticks the tax step")
	var gov = c.econ.gov
	var q0 := int(gov.tax_q)
	var tax0: PackedInt64Array = gov.tax.duplicate()
	var cls0: PackedInt64Array = gov.tax_cls.duplicate()
	g._first_rows(c)
	gov.tax_q = -1                               # (a throwaway sim: put the rates back to the start)
	for i in DE_TAX_START.size():
		gov.tax[i] = int(DE_TAX_START[i])
	for i in DE_CLS_START.size():
		gov.tax_cls[i] = int(DE_CLS_START[i])
	t.check(not bool(GC.first_steps(c)[0][1]), "rates back at the start: the sim reads the tax step open again")
	t.check(bool(g._first_rows(c)[0][1]), "the card keeps a ticked step ticked")
	gov.tax_q = q0
	gov.tax = tax0
	gov.tax_cls = cls0
	var mk = c.econ.market
	mk.sold_d[0] = maxi(1, int(mk.sold_d[0]))
	t.check(bool(GC.first_steps(c)[2][1]), "goods sold for money tick the market step")
	if c.cit.crew_ids().is_empty():
		g._first_done[1] = true                   # (the crew is its own test: test_bldg_crew / govqa hire for real)
	shown = g._first_rows(c)
	t.check(shown.size() == 3 and bool(shown[0][1]) and bool(shown[1][1]) and bool(shown[2][1]), "all three ticked: shown done")
	t.check(g._first_rows(c).is_empty() and g._first_over, "after first_done_s the card is gone for good")
	g.free()

## Choosing "Faster research" with its own button: it is offered once the charter is signed (red without the `return 4`
## in Goals.tier: then no card shows and the command says "not yet"), and its three steps finish it.
func scene_test_goals_faster_research_by_the_choose_button(t) -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	s.step()
	s.colony.tech.done.erase("brickmaking")
	var keep: int = GameTheme.ui_scale
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "goals_faster/saves/"
	m.worlds_dir = t.tmp_dir + "goals_faster/worlds/"
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	sv.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	m._attach(s)
	m._process(0.016)
	var g = load("res://ui/goal_cards.gd").attach(m)
	g.auto_refresh = false
	for sc in m.find_children("ThemeScaler", "", true, false):
		sc._check()
	_faster(t, m, g)
	sv.queue_free()
	GameTheme.ui_scale = keep

## The goal cards as the player opens them: the "Goals" button is pressed when it stands in for them.
static func _open_cards(g) -> void:
	g.hide_first()                               # the first steps after the charter are their own card
	if g.shown == "wait":
		g.wait_btn.pressed.emit()

func _faster(t, m, g) -> void:
	var s = m.sim
	var c = s.colony
	var goals = s.players[0].goals
	_open_cards(g)
	t.check(not g.offered.has("faster") and goals.can_pick(c, "faster") == "not yet", "before the charter it is not offered: %s" % [g.offered])
	_charter(s)
	t.check(c.econ != null and c.econ.chartered(), "setup: the charter is signed")
	_open_cards(g)
	var card = g.root.find_child("Card_faster", true, false)
	t.check(card != null and card.is_visible_in_tree(), "the card shows after the charter: %s, %s" % [g.shown, g.offered])
	if card == null:
		return
	var said := ""
	for l in card.find_children("*", "Label", true, false):
		said += l.text.replace("\n", " ") + "|"
	for w in ["Faster research", "Research Brickmaking", "Build 3 research huts", "Upgrade a research hut to a laboratory"]:
		t.check(said.contains(w), "the card says '%s': %s" % [w, said])
	var choose = null
	for b in card.find_children("*", "Button", true, false):
		if b.text == "Choose":
			choose = b
	t.check(choose != null and choose.is_visible_in_tree() and not choose.disabled, "its Choose button can be pressed")
	if choose == null:
		return
	choose.pressed.emit()
	s.step()
	t.check(goals.active == "faster", "chosen: '%s'" % goals.active)
	g.refresh()
	var list = g.root.find_child("Checklist", true, false)
	t.check(g.shown == "check" and list != null, "the checklist stands there: %s" % g.shown)
	if list != null:
		for i in 3:
			var l = list.find_child("Step%d" % i, true, false)
			t.check(l != null and not l.text.begins_with("[x]"), "step %d is open: %s" % [i, l.text if l != null else "none"])
	var e := _do_card(s, "faster")
	t.check(e == "", "a player can do its steps: %s" % e)
	_through_check(s)
	t.check(goals.done.has("faster") and goals.active == "", "done: %s (steps %d)" % [goals.done, goals.steps])
	_open_cards(g)
	t.check(g.root.find_child("Card_faster", true, false) == null, "and not offered again: %s" % [g.offered])
