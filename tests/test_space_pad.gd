extends RefCounted
## SPACE pad (sim/space/pad.gd): Rocketry and Space flight, the launch pad and the rocket on it. Every reason for no,
## goods counted before and after (build, stop, take down, destroy), a round trip through a save in every state, two
## machines with the same hash, and a world without a pad that stays as it was.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Tech = preload("res://sim/tech.gd")
const Pad = preload("res://sim/space/pad.gd")
const Commands = preload("res://sim/commands.gd")
const Census = preload("res://sim/space/census.gd")
const R = Defs.Res

const SEED := 515
## What one whole rocket takes: [good, building it, filling it].
const WHOLE := [[R.STEEL, 48, 0], [R.ALLOY, 40, 0], [R.ENGINE, 8, 0], [R.ELECTRONICS, 24, 0], [R.FUEL, 0, 60]]

# --- Helpers ---------------------------------------------------------------------------------------------------------

static func _sim(seed := SEED):
	var s = Sim.new()
	s.new_game(seed)
	s.difficulty = Defs.Difficulty.PEACEFUL          # the world's own: a save restores the colony's from it
	s.colony.difficulty = Defs.Difficulty.PEACEFUL
	var tc = s.colony.tech
	tc.levels_switch_on()
	tc.unlock_all(true)
	tc.done["space_alloys"] = true
	tc.done["rocketry"] = true
	tc.done["space_flight"] = true
	return s

## A clear w x h spot near home (its own ring clear too).
static func _spot(s, w: int, h: int) -> Vector2i:
	var c = s.colony
	for r in range(6, 40):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var ok := true
				for oy in range(-1, h + 1):
					for ox in range(-1, w + 1):
						var x := posmod(c.home.x + dx + ox, Defs.WORLD_W)
						ok = ok and s.world.passable(x, c.home.y + dy + oy)
				if ok:
					return Vector2i(posmod(c.home.x + dx, Defs.WORLD_W), c.home.y + dy)
	return Vector2i(-1, -1)

static func _add(s, kind: String, x: int, y: int) -> Dictionary:
	var c = s.colony
	var b: Dictionary = c._new_building(kind, posmod(x, Defs.WORLD_W), y)
	c._add_building(b)
	c.debug_complete(int(b.id))
	return c.building(int(b.id))

## A pad next to a power pole with four coal generators full of coal, a warehouse, and `crew` workers on the pad.
static func _town(crew := 4, power := true, seed := SEED):
	var s = _sim(seed)
	var c = s.colony
	var p := _spot(s, 9, 9)
	var b := _add(s, "launch_pad", p.x, p.y)
	_add(s, "warehouse", p.x, p.y + 6)
	if power:
		_add(s, "power_pole", p.x + 5, p.y + 1)
		for i in 4:
			var g := _add(s, "coal_generator", p.x + 6 + (i % 2) * 2, p.y + (i / 2) * 2)
			g["fuel"] = 1000000
	for r in Defs.RES_COUNT:
		c.stock[r] = 0
	c.stock[R.BREAD] = 300
	c.set_workers(int(b.id), crew)
	return s

static func _pad(s) -> Dictionary:
	for b in s.colony.buildings:
		if b.kind == Pad.KIND:
			return b
	return {}

static func _give(s, part := 1) -> void:
	for w in WHOLE:
		s.colony.stock[w[0]] = (int(w[1]) + int(w[2])) * part

static func _cmd(s, cmd: Dictionary) -> void:
	s.enqueue(cmd)
	s.step()

## Steps in daylight, until `until` says so. Returns the ticks used, or -1.
static func _run(s, most: int, until: Callable) -> int:
	for i in most:
		if until.call():
			return i
		_awake(s)
		s.step()
	return -1

static func _awake(s) -> void:
	if s.day_time > Defs.NIGHT_START - Defs.DUSK_CALL - 600:
		s.enqueue(Commands.cheat(s.tick, "time_set", ["day"]))

## All of good r in the colony: storage, the pad's buffer, hands, and bundles being worked on.
static func _held(s, r: int) -> int:
	var c = s.colony
	var n: int = c.stock[r]
	for b in c.buildings:
		n += int(b.inp[r]) + int(b.out[r])
	for a in c.agents:
		if a.carry == r:
			n += int(a.amt)
		var t: Dictionary = a.task
		if t.get("k", "") == "craft" and t.get("w", false):
			var pb = c.building(int(t.b))
			if pb != null and pb.kind == Pad.KIND and pb.has("rk"):
				for e in Pad.STEPS[int(pb.rk.s)]["in"]:
					n += int(e[1]) if int(e[0]) == r else 0
	return n

## Goods built into the rocket (and in its tank) so far.
static func _inside(b: Dictionary, r: int) -> int:
	var n := 0
	if not b.has("rk"):
		return 0
	for i in Pad.STEPS.size():
		var k: int = int(Pad.STEPS[i].n) if i < int(b.rk.s) else int(b.rk.n) if i == int(b.rk.s) else 0
		for e in Pad.STEPS[i]["in"]:
			n += int(e[1]) * k if int(e[0]) == r else 0
	return n

static func _said(s, part: String) -> bool:
	for e in s.colony.events:
		if String(e).contains(part):
			return true
	for e in s.events:
		if str(e).contains(part):
			return true
	return false

static func _to(s, st: int, n := 0) -> void:
	_pad(s)["rk"] = {"s": st, "n": n}

# --- Research and placing ----------------------------------------------------------------------------------------------

func test_pad_research(t) -> void:
	var tc = Tech.new()
	t.check(tc.node("rocketry").is_empty() or not tc.available("rocketry"), "levels off: Rocketry is not offered")
	t.check(not JSON.stringify(tc.to_dict()).contains("rocketry"), "the save never names it before it is researched")
	tc.levels_switch_on()
	t.check(tc._missing_req("rocketry") != "" and tc._missing_req("space_flight") != "", "both need what comes before")
	tc.done["aviation"] = true
	t.check(tc._missing_req("rocketry") == "electronics", "Rocketry needs Electronics too")
	tc.done["electronics"] = true
	t.check(tc._missing_req("rocketry") == "", "Aviation and Electronics open Rocketry")
	t.check(not tc.available("rocketry"), "but it waits for the town charter in a normal game")
	tc.chartered = true
	t.check(tc.available("rocketry"), "with the charter a normal game can research it")
	tc.chartered = false
	tc.sandbox = true
	t.check(tc.available("rocketry"), "a sandbox can research it")
	tc.sandbox = false
	t.check(not tc.kind_unlocked("launch_pad"), "no launch pad before Rocketry")
	tc.done["rocketry"] = true
	t.check(tc.kind_unlocked("launch_pad"), "Rocketry gives the launch pad")
	t.check(tc._missing_req("space_flight") == "space_alloys", "Space flight needs space alloys")
	tc.done["space_alloys"] = true
	t.check(tc._missing_req("space_flight") == "", "Space flight has all it needs")
	t.check(int(tc.node("rocketry").cost) == 1500 and int(tc.node("space_flight").cost) == 2500, "costs as asked")
	var back = Tech.new()
	back.levels_switch_on()
	tc.done["space_flight"] = true
	back.from_dict(JSON.parse_string(JSON.stringify(tc.to_dict())))
	t.check(back.unlocked("rocketry") and back.unlocked("space_flight"), "both come back from a save")

func test_pad_placing_needs_research(t) -> void:
	var s = _sim()
	var p := _spot(s, 5, 5)
	s.colony.tech.done.erase("rocketry")
	t.check(s.colony.placement_error("launch_pad", p.x, p.y).contains("Rocketry"), "without Rocketry: %s" % s.colony.placement_error("launch_pad", p.x, p.y))
	_cmd(s, Commands.place(s.tick, "launch_pad", p.x, p.y))
	t.check(_pad(s).is_empty(), "the command is refused too")
	s.colony.tech.done["rocketry"] = true
	t.check(s.placement_error("launch_pad", p.x, p.y) == "", "with it: %s" % s.placement_error("launch_pad", p.x, p.y))
	_cmd(s, Commands.place(s.tick, "launch_pad", p.x, p.y))
	t.check(not _pad(s).is_empty(), "placed")

# --- The order -----------------------------------------------------------------------------------------------------------

func test_pad_order_reasons(t) -> void:
	var s = _town(0)
	var c = s.colony
	var b := _pad(s)
	var id := int(b.id)
	t.check(Pad.order(c, 999999, true) == "That launch pad is gone.", "no such building")
	t.check(Pad.order(c, int(c.buildings[0].id), true) == "That is not a launch pad.", "another building")
	t.check(Pad.order(c, id, false) == "There is no rocket on this pad.", "nothing to stop")
	c.tech.done.erase("space_flight")
	t.check(Pad.order(c, id, true) == "Research Space flight first.", "research: %s" % Pad.order(c, id, true))
	t.check(Pad.why(s, b) == "Research Space flight first.", "the panel says the same")
	c.tech.done["space_flight"] = true
	b.done = false
	t.check(Pad.order(c, id, true) == "The launch pad is not finished yet.", "a building site")
	b.done = true
	t.check(not b.has("rk"), "no refused order left a trace")
	_cmd(s, Commands.space_rocket(s.tick, id, true))
	t.check(Pad.state(b) == 1, "the command starts a rocket")
	_cmd(s, Commands.space_rocket(s.tick, id, true))
	t.check(_said(s, "already a rocket"), "a second one is refused and says so")
	for st in [4, 5]:
		_to(s, st)
		t.check(Pad.order(c, id, false) == "The rocket is already built.", "a whole rocket is not stopped (%d)" % st)
	b.erase("rk")
	for bad in [{"type": "space_rocket"}, {"type": "space_rocket", "pad": -5}, {"type": "space_rocket", "pad": 1 << 40, "on": true}]:
		bad["tick"] = s.tick
		bad["by"] = 0
		_cmd(s, bad)
	t.check(not b.has("rk"), "broken commands change nothing")

## Another player can't order on this pad: a command only ever reads its sender's own colony.
func test_pad_owner_only(t) -> void:
	var s = _town(0)
	var h: Vector2i = s.players[0].colony.home
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null, "a second player")
	if p == null:
		return
	var b: Dictionary = {}
	for x in s.players[0].colony.buildings:
		if x.kind == Pad.KIND:
			b = x
	_cmd(s, Commands.space_rocket(s.tick, int(b.id), true, 1))
	t.check(not b.has("rk"), "Sam's order does nothing to player 0's pad")
	t.check(Pad.of(s, 0) == [int(b.id)] and Pad.of(s, 1).is_empty() and Pad.of(s, 77).is_empty(), "of: own pads only")

# --- Building it -----------------------------------------------------------------------------------------------------------

func test_pad_builds_and_fills(t) -> void:
	var s = _town()
	_give(s)
	var b := _pad(s)
	t.check(int(b.workers) >= 1, "a crew (%d)" % b.workers)
	_cmd(s, Commands.space_rocket(s.tick, int(b.id), true))
	var seen := {}
	var off := [0]
	var used := _run(s, 90000, func() -> bool:
		seen[Pad.state(b)] = true
		for w in WHOLE:
			if _held(s, w[0]) + _inside(b, w[0]) != int(w[1]) + int(w[2]):
				off[0] += 1
		return Pad.state(b) == 3)
	t.check(used >= 0, "the rocket gets ready (state %d %s, %s)" % [Pad.state(b), b.get("rk"), Pad.why(s, b)])
	t.check(seen.has(1) and seen.has(2) and seen.has(3), "built, then filled, then ready")
	t.check(off[0] == 0, "no good taken twice or lost on any tick (%d)" % off[0])
	for w in WHOLE:
		t.check(_held(s, w[0]) == 0, "%s: all of it is in the rocket (%d over)" % [Defs.RES_NAMES[w[0]], _held(s, w[0])])
	t.check(Pad.built_pct(b) == 100 and Pad.fuel_pct(b) == 100 and Pad.to_go(b).is_empty(), "the numbers say done")
	t.check(Pad.why(s, b) == "", "nothing to complain about")
	print("  space pad: a rocket took %d ticks with %d workers" % [used, b.workers])

func test_pad_takes_only_what_it_needs(t) -> void:
	var s = _town()
	_give(s, 3)
	var b := _pad(s)
	_cmd(s, Commands.space_rocket(s.tick, int(b.id), true))
	t.check(_run(s, 90000, func() -> bool: return Pad.state(b) == 3) >= 0, "ready")
	_run(s, 600, func() -> bool: return false)
	for w in WHOLE:
		t.check(int(b.inp[w[0]]) == 0 and _held(s, w[0]) == 2 * (int(w[1]) + int(w[2])), "%s: exactly one rocket's worth is gone (%d left)" % [Defs.RES_NAMES[w[0]], _held(s, w[0])])

func test_pad_why(t) -> void:
	var s = _town(0)
	var c = s.colony
	var b := _pad(s)
	_cmd(s, Commands.space_rocket(s.tick, int(b.id), true))
	t.check(Pad.why(s, b) == "Nobody works here. Add workers.", "no crew: %s" % Pad.why(s, b))
	c.set_workers(int(b.id), 3)
	_run(s, 400, func() -> bool: return false)
	t.check(Pad.why(s, b) == "Out of steel. Get more into storage.", "no steel: %s" % Pad.why(s, b))
	_to(s, 4)
	t.check(Pad.why(s, b).begins_with("Out of fuel"), "no fuel: %s" % Pad.why(s, b))
	t.check(Pad.why(s, {"id": 424242, "kind": "launch_pad"}) == "That launch pad is gone.", "a pad that is gone")
	var dark = _town(3, false)
	_give(dark)
	var db := _pad(dark)
	_cmd(dark, Commands.space_rocket(dark.tick, int(db.id), true))
	_run(dark, 900, func() -> bool: return false)
	t.check(Pad.why(dark, db) == "No power. Connect it to a power plant.", "no power: %s" % Pad.why(dark, db))
	t.check(int(db.rk.n) == 0 and int(db.rk.s) == 0, "and nothing is built")

# --- Stopping, taking down, losing it ------------------------------------------------------------------------------------------

func test_pad_stop_gives_back(t) -> void:
	for more: int in [1, 700, 1500, 4000]:   # different moments: goods on the way, on the pad, in a worker's hands
		var s = _town()
		_give(s)
		var b := _pad(s)
		_cmd(s, Commands.space_rocket(s.tick, int(b.id), true))
		_run(s, more, func() -> bool: return false)
		var built := {}
		for w in WHOLE:
			built[w[0]] = _inside(b, w[0])
		_cmd(s, Commands.space_rocket(s.tick, int(b.id), false))
		t.check(not b.has("rk") and Pad.state(b) == 0, "stopped after %d" % more)
		for w in WHOLE:
			var all := int(w[1]) + int(w[2])
			t.check(_held(s, w[0]) == all - int(built[w[0]]), "after %d, %s: %d back, %d of %d built in" % [more, Defs.RES_NAMES[w[0]], _held(s, w[0]), built[w[0]], all])
			t.check(int(b.inp[w[0]]) == 0, "none left lying on the pad")
		_run(s, 900, func() -> bool: return false)
		for w in WHOLE:
			t.check(int(s.colony.stock[w[0]]) == int(w[1]) + int(w[2]) - int(built[w[0]]), "carried goods are back in storage too")
			t.check(int(s.colony.stock_reserved[w[0]]) == 0 and int(b.inp_inc[w[0]]) == 0, "nothing stays reserved")

func test_pad_taken_down(t) -> void:
	for st: Array in [[1, 3], [4, 7], [5, 0]]:
		var s = _town(0)
		var c = s.colony
		var b := _pad(s)
		_to(s, st[0], st[1])
		b.inp[R.ALLOY] = 6
		var fuel := Pad.fuel_in(b)
		var cost: Array = Defs.cost_of(b)
		_cmd(s, Commands.deconstruct(s.tick, int(b.id)))
		t.check(_pad(s).is_empty(), "the pad is gone (%s)" % [st])
		t.check(int(c.stock[R.FUEL]) == fuel, "the fuel in the tank comes back (%d of %d)" % [c.stock[R.FUEL], fuel])
		t.check(int(c.stock[R.ALLOY]) == 6, "goods on the pad come back")
		t.check(int(c.stock[R.STEEL]) == int(cost[R.STEEL]), "the pad's own steel comes back, the rocket's does not")
		t.check(_said(s, "scrapped"), "and the player is told")

func test_pad_destroyed(t) -> void:
	var s = _town(3)
	var c = s.colony
	_give(s)
	var b := _pad(s)
	_cmd(s, Commands.space_rocket(s.tick, int(b.id), true))
	_run(s, 1500, func() -> bool: return false)
	s._rel_siege_fall(0, s.players[0], b)
	t.check(_pad(s).is_empty() and _said(s, "launch pad with the rocket on it"), "the pad falls and the news names the rocket")
	_run(s, 900, func() -> bool: return false)
	for r in Defs.RES_COUNT:
		t.check(int(c.stock_reserved[r]) == 0, "no %s stays reserved for it" % Defs.RES_NAMES[r])
	for a in c.agents:
		t.check(int(a.b) != int(b.id) and int(a.task.get("b", 0)) != int(b.id), "nobody still works there")

func test_pad_lost_worker(t) -> void:
	var s = _town(2)
	_give(s)
	var b := _pad(s)
	_cmd(s, Commands.space_rocket(s.tick, int(b.id), true))
	var working := func() -> bool:
		for a in s.colony.agents:
			if a.task.get("k", "") == "craft" and a.task.get("w", false):
				return true
		return false
	t.check(_run(s, 6000, working) >= 0, "somebody is at work")
	s.colony.set_workers(int(b.id), 0)
	for w in WHOLE:
		t.check(_held(s, w[0]) + _inside(b, w[0]) == int(w[1]) + int(w[2]), "%s: a bundle put down is not lost" % Defs.RES_NAMES[w[0]])

## The count of all goods (sim/space/census.gd) sees the bundle a pad worker has in his hands. Only what is built into the
## rocket is not in it: that is counted here by hand.
func test_pad_census_sees_a_bundle_in_work(t) -> void:
	var s = _town(2)
	var pad: Dictionary = Census.of_sim(s)        # what the buildings themselves were built from is counted too
	_give(s)
	var b := _pad(s)
	var working := func() -> bool:
		for a in s.colony.agents:
			if a.task.get("k", "") == "craft" and a.task.get("w", false):
				return true
		return false
	var all := func(built: Callable, when: String) -> void:
		var d: Dictionary = Census.of_sim(s)
		for w in WHOLE:
			var k := "good " + String(Defs.RES_IDS[w[0]])
			var n := int(d.get(k, 0)) - int(pad.get(k, 0)) + int(built.call(w[0]))
			t.check(n == int(w[1]) + int(w[2]), "%s, %s: %d of %d" % [when, Defs.RES_NAMES[w[0]], n, int(w[1]) + int(w[2])])
	var now := func(r: int) -> int: return _inside(b, r)
	all.call(now, "before the order")
	_cmd(s, Commands.space_rocket(s.tick, int(b.id), true))
	all.call(now, "ordered")
	t.check(_run(s, 6000, working) >= 0, "setup: somebody is at work")
	t.check(WHOLE.all(func(w): return _inside(b, w[0]) == 0), "setup: nothing is built in yet")
	all.call(now, "at work")
	t.check(_run(s, 6000, func() -> bool: return int(b.rk.n) + int(b.rk.s) > 0) >= 0, "setup: a bundle is built in")
	all.call(now, "one built in")
	t.check(_run(s, 6000, working) >= 0, "setup: at work again")
	all.call(now, "at work again")
	var built := {}
	for w in WHOLE:
		built[w[0]] = _inside(b, w[0])
	_cmd(s, Commands.space_rocket(s.tick, int(b.id), false))
	t.check(not b.has("rk"), "setup: the rocket is stopped")
	all.call(func(r: int) -> int: return int(built[r]), "stopped")

# --- Leaving and coming down ---------------------------------------------------------------------------------------------------

func test_pad_take_and_put(t) -> void:
	var s = _town(0)
	var b := _pad(s)
	t.check(Pad.take(s, b) == "There is no rocket on this pad.", "empty pad")
	_to(s, 2, 3)
	t.check(Pad.take(s, b) == "The rocket is not built yet." and Pad.can_put(s, b) == "There is already a rocket on this pad.", "half built")
	t.check(Pad.put(s, b) != "" and int(b.rk.s) == 2, "nothing lands on it")
	_to(s, 4, 11)
	t.check(Pad.take(s, b) == "The rocket is not full of fuel yet.", "not full")
	_to(s, 5)
	t.check(Pad.take(s, b) == "" and not b.has("rk"), "a ready rocket leaves")
	t.check(Pad.can_put(s, b) == "" and Pad.put(s, b) == "" and Pad.state(b) == 2 and Pad.fuel_in(b) == 0, "one comes down with an empty tank")
	b.erase("rk")
	b.done = false
	t.check(Pad.put(s, b) == "The launch pad is not finished yet." and Pad.of(s, 0).is_empty(), "not on a building site")
	b.done = true
	t.check(Pad.put(s, s.colony.buildings[0]) == "That is not a launch pad.", "not on another building")
	t.check(Pad.take(s, b.duplicate(true)) == "That launch pad is gone.", "a copy of the row is not the pad")

# --- Saves and hashes --------------------------------------------------------------------------------------------------------------

func test_pad_save_every_state(t) -> void:
	for st: Array in [[-1, 0], [0, 0], [1, 4], [2, 7], [3, 1], [4, 0], [4, 9], [5, 0]]:
		var s = _town(3)
		_give(s)
		var b := _pad(s)
		if int(st[0]) >= 0:
			_to(s, st[0], st[1])
		_run(s, 1000, func() -> bool: return false)
		var txt: String = SaveSystem.to_json(s, 1)
		t.check(txt.contains("\"rk\"") == b.has("rk"), "the save names a rocket only when there is one")
		var s2 = Sim.new()
		t.check(SaveSystem.from_json(txt, s2) == "", "state %s: the save loads" % [st])
		t.check(s2.state_hash() == s.state_hash(), "state %s: the loaded world hashes the same" % [st])
		t.check(JSON.stringify(s2.to_dict(), "", true) == JSON.stringify(s.to_dict(), "", true), "state %s: and saves the same" % [st])
		for i in 1200:
			s.step()
			s2.step()
		t.check(s2.state_hash() == s.state_hash(), "state %s: still the same 1200 ticks on" % [st])
		t.check(Pad.state(_pad(s2)) == Pad.state(b), "state %s: same rocket" % [st])

func test_pad_two_machines(t) -> void:
	var a = _town()
	var b = _town()
	for s in [a, b]:
		_give(s)
	var bad := 0
	for i in 9000:
		for s in [a, b]:
			var id := int(_pad(s).id)
			if i == 10 or i == 5000:
				s.enqueue(Commands.space_rocket(s.tick, id, true))
			elif i == 4000:
				s.enqueue(Commands.space_rocket(s.tick, id, false))
			s.step()
		if i % 100 == 0 and a.state_hash() != b.state_hash():
			bad += 1
	t.check(bad == 0, "two machines agree all the way (%d checks off)" % bad)

func test_pad_absent_leaves_no_trace(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	for i in 300:
		s.step()
	var txt := JSON.stringify(s.to_dict())
	t.check(not txt.contains("\"rk\"") and not txt.contains("rocketry") and not txt.contains("launch_pad"), "a world without a pad never names one")
	t.check(Pad.of(s, 0).is_empty(), "no pads")
