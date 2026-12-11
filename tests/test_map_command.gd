extends RefCounted
## v0.2.1 map-command lane: SCOUT and BLOCKADE orders (sim/army/orders_army.gd), PATROL / GUARD through the same
## command path. Validation, ownership, the scout sweep and its fog reveal, a blockade that keeps hostiles off its
## line and lifts when the squad leaves, a patrol loop, determinism and save/load.

const Core = preload("res://tests/test_army_core.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const OA = preload("res://sim/army/orders_army.gd")
const CA = preload("res://sim/army/commands_army.gd")
const Commands = preload("res://sim/commands.gd")
const Sim = preload("res://sim/sim.gd")

const BX := Core.BX
const BY := Core.BY

## An arena army that runs its own orders (a.tick drives orders.tick, as in the Sim).
static func _arena_o():
	var a = Core._arena()
	a.orders = OA.new()
	return a

static func _run(a, ticks: int) -> void:
	for i in ticks:
		a.tick(null)

static func _key(tx: int, ty: int) -> int:
	return ty * Defs.WORLD_W + posmod(tx, Defs.WORLD_W)

# --- validation / ownership ---------------------------------------------------------------------------------

func test_mapcmd_validate(t) -> void:
	t.check(OA.OPS.has("scout") and OA.OPS.has("blockade"), "scout / blockade not in OPS")
	t.check(OA.KIND_NAMES[OA.Kind.SCOUT] == "scout" and OA.KIND_NAMES[OA.Kind.BLOCKADE] == "blockade", "KIND_NAMES out of step with Kind")
	t.check(OA.Kind.GUARD == 6 and OA.Kind.SCOUT == 7 and OA.Kind.BLOCKADE == 8, "existing Kind values moved")
	t.check(CA.ORDER_OPS.find("fire_area") == 9 and CA.ORDER_OPS.find("scout") == 10, "ORDER_OPS not appended at the end")
	t.check(OA.validate(OA.order(0, [0], "scout", 10, 10, false, 8)) == "", "scout refused")
	t.check(OA.validate(OA.order(0, [0], "scout")) == "no destination", "scout without a spot accepted")
	t.check(OA.validate(OA.order(0, [0], "scout", 10, 10, false, OA.SCOUT_R_MAX + 1)) == "bad scout radius", "huge scout radius accepted")
	t.check(OA.validate(OA.order(0, [0], "scout", 10, 10, false, -1)) == "bad scout radius", "negative scout radius accepted")
	t.check(OA.validate(OA.order(0, [0], "blockade", 10, 10, false, 0, 14, 10)) == "", "blockade line refused")
	t.check(OA.validate(OA.order(0, [0], "blockade", 10, 10)) == "", "clicked blockade refused")
	t.check(OA.validate(OA.order(0, [0], "blockade")) == "no destination", "blockade without a spot accepted")
	t.check(OA.validate(OA.order(0, [0], "blockade", 10, 10, false, 0, 12, -1)) == "bad destination", "blockade with a bad end accepted")
	t.check(OA.validate(OA.order(0, [], "scout", 10, 10)) == "no squads selected", "empty selection accepted")
	# the whole command path (commands.gd -> commands_army.gd) knows the new ops
	var c: Dictionary = Commands.army_order(5, [1, 2], "scout", 30, 40, false, 12)
	t.check(CA.validate(c) == "", "validate refused scout: %s" % CA.validate(c))
	var c2: Dictionary = Commands.army_order(5, [1], "blockade", 30, 40, false, 0, 36, 40)
	t.check(CA.validate(c2) == "", "validate refused blockade: %s" % CA.validate(c2))
	t.check(CA.validate(CA.army_order(0, [1], "scout")) == "no destination", "CA accepted a scout with no spot")
	for op in ["patrol", "guard"]:
		t.check(CA.validate(Commands.army_order(5, [1], op, 30, 40)) == "", "%s refused" % op)

func test_mapcmd_ownership(t) -> void:
	var a = _arena_o()
	var o = a.orders
	var m: int = Core._squad_of(a, AD.Faction.PLAYER, "militia", 4, BX - 6, BY)
	var ox: int = a.squads.ox[m]
	for cmd in [OA.order(0, [m], "scout", BX, BY, false, 6), OA.order(0, [m], "blockade", BX, BY - 3, false, 0, BX, BY + 3),
			OA.order(0, [m], "patrol", BX + 4, BY), OA.order(0, [m], "guard", BX + 4, BY)]:
		t.check(o.apply_order(a, cmd, 1) == "not your squad", "player 1 ordered player 0's squad (%s)" % cmd.op)
	t.check(o.queue_len(m) == 0 and a.squads.ox[m] == ox, "a refused order still changed the squad")
	t.check(o.apply_order(a, OA.order(0, [m], "scout", BX, BY, false, 6), 0) == "", "owner's scout refused")
	t.check(o.head_kind(m) == OA.Kind.SCOUT, "scout not running (head %d)" % o.head_kind(m))

# --- scout --------------------------------------------------------------------------------------------------

func test_mapcmd_scout_pattern(t) -> void:
	t.check(OA.scout_n(10) == 10 and OA.scout_n(OA.SCOUT_R_MAX) == 18, "sweep sizes %d %d" % [OA.scout_n(10), OA.scout_n(OA.SCOUT_R_MAX)])
	t.check(OA.scout_point(100, 200, 10, 0) == Vector2i(100, 200) and OA.scout_point(100, 200, 10, 9) == Vector2i(100, 200),
		"sweep must start and end in the middle")
	t.check(OA.scout_point(100, 200, 10, 1) == Vector2i(110, 200), "first ring point should be due east: %s" % str(OA.scout_point(100, 200, 10, 1)))
	t.check(OA.scout_point(100, 200, 10, 3) == Vector2i(100, 210), "third ring point should be due south")
	t.check(OA.scout_point(100, 200, 30, 1) == Vector2i(115, 200) and OA.scout_point(100, 200, 30, 9) == Vector2i(130, 200),
		"big sweep: inner ring at r / 2 first, then the outer ring")
	t.check(OA.scout_point(Defs.WORLD_W - 2, 200, 10, 1).x == 8, "sweep points must wrap east-west")

func test_mapcmd_scout_sweeps_then_holds(t) -> void:
	var a = _arena_o()
	var o = a.orders
	var m: int = Core._squad_of(a, AD.Faction.PLAYER, "militia", 4, BX - 2, BY, 2)
	t.check(o.apply_order(a, OA.order(0, [m], "scout", BX, BY, false, 6), 0) == "", "scout refused")
	var seen := {}
	var last := -1
	var mono := true
	for i in 800:
		_run(a, OA.CHECK_EVERY)
		if o.head_kind(m) != OA.Kind.SCOUT:
			break
		var wi: int = o.q[o._rec(m, 0) + OA.F_TGT]
		if wi < last:
			mono = false
		last = wi
		seen[wi] = true
		if o.ph[m] == 1:
			break
	t.check(mono, "sweep waypoint index went backwards")
	t.check(o.head_kind(m) == OA.Kind.SCOUT and o.ph[m] == 1, "scout never finished its sweep (head %d ph %d wp %d)" % [o.head_kind(m), o.ph[m], last])
	t.check(seen.size() >= 6, "sweep visited only %d waypoints" % seen.size())
	t.check(a.squads.op[m] == AD.Op.HOLD and a.squads.post_x[m] == BX * AD.SUB + AD.SUB / 2, "a finished scout should hold the middle")
	# a queued order takes over from the standing scout
	t.check(o.apply_order(a, OA.order(0, [m], "move", BX - 5, BY, true), 0) == "", "queued move refused")
	_run(a, 2 * OA.CHECK_EVERY)
	t.check(o.head_kind(m) == OA.Kind.MOVE, "standing scout did not yield to a queued move")

func test_mapcmd_scout_reveals_fog(t) -> void:
	var s = Sim.new()
	s.new_game(Core.SEED)
	var ax: int = posmod(s.hero_x / Defs.SUB + 160, Defs.WORLD_W)
	var ay: int = s.hero_y / Defs.SUB
	Core._paint(s.world, ax, ay, 24)
	var ex = s.players[0].explore
	t.check(not ex.is_explored(ax + 6, ay), "test spot already explored")
	s.enqueue(CA.army_spawn(0, "militia", AD.Faction.PLAYER, ax, ay, 3))
	Core._run_to(s, 40)
	# v0.2.0 army vision (lane world-fog): my own units see ARMY_VISION tiles round themselves, scout order or not;
	# the scout order is what carries that sight out to the ring (ax + 20 stays fogged until the sweep)
	t.check(ex.is_explored(ax + 6, ay), "army vision: idle soldiers did not reveal round themselves")
	var sq := -1
	for i in s.army.squads.n:
		if s.army.squads.is_live(i) and int(s.army.squads.faction[i]) == AD.Faction.PLAYER:
			sq = i
	t.check(sq >= 0, "no squad spawned")
	if sq < 0:
		return
	t.check(not ex.is_explored(ax + 20, ay), "ring spot already explored")
	var c: Dictionary = Commands.army_order(s.tick, [sq], "scout", ax, ay, false, 14)
	c["by"] = 0
	s.enqueue(c)
	Core._run_to(s, s.tick + 3 * OA.CHECK_EVERY)
	t.check(ex.is_explored(ax + 6, ay), "scouting squad revealed nothing round it")
	t.check(s.army.orders.head_kind(sq) == OA.Kind.SCOUT, "scout order not running in the Sim")
	# the east ring waypoint is ax + 14 (reached within SCOUT_ARRIVE_R): ax + 20 is in sight from there, not from the middle
	for i in 40:
		Core._run_to(s, s.tick + 100)
		if ex.is_explored(ax + 20, ay):
			break
	var cs: Vector2i = s.army.orders._centre(s.army, sq)
	t.check(ex.is_explored(ax + 20, ay), "sweep did not reveal the ring (east edge; head %d wp %d centre %d,%d vs %d,%d)" % [
		s.army.orders.head_kind(sq), s.army.orders.q[s.army.orders._rec(sq, 0) + OA.F_TGT], cs.x / Defs.SUB, cs.y / Defs.SUB, ax, ay])

# --- blockade -----------------------------------------------------------------------------------------------

func test_mapcmd_blockade_blocks_then_lifts(t) -> void:
	var a = _arena_o()
	var o = a.orders
	var m: int = Core._squad_of(a, AD.Faction.PLAYER, "militia", 6, BX - 8, BY - 1, 2)
	t.check(o.apply_order(a, OA.order(0, [m], "blockade", BX, BY - 5, false, 0, BX, BY + 5), 0) == "", "blockade refused")
	var e: PackedInt32Array = o.blockade_of(m)
	t.check(e.size() == 4 and e[0] == BX and e[2] == BX and absi(e[3] - e[1]) == 10,
		"blockade ends %s" % str(e))
	t.check(not o.blk_on, "line closed before the squad reached it")
	for i in 60:
		_run(a, 40)
		if o.blk_on:
			break
	t.check(o.blk_on and o.ph[m] == 1, "squad never manned its line")
	t.check(o.blk.has(_key(BX, BY)), "middle of the line not blocked")
	# a free line tile (nobody standing on it), a bandit beside it
	var free := -1
	for k in o.blk:
		if int(a.occ.get(k, 0)) == 0:
			free = k
			break
	t.check(free >= 0, "every line tile is occupied")
	if free < 0:
		return
	var ftx: int = free % Defs.WORLD_W
	var fty: int = free / Defs.WORLD_W
	var b: int = Core._put(a, "bandit_thug", AD.Faction.BANDIT, ftx + 1, fty)
	var nx: int = ftx * AD.SUB + AD.SUB / 2
	var ny: int = fty * AD.SUB + AD.SUB / 2
	t.check(not a._enter(b, nx, ny), "a hostile stepped onto a manned blockade line")
	var p: int = Core._put(a, "militia", AD.Faction.PLAYER, ftx - 1, fty)
	t.check(a._enter(p, nx, ny), "the blockade's own side was kept off its line")
	a._enter(p, (ftx - 1) * AD.SUB + AD.SUB / 2, ny)     # step back off the line
	# the squad leaves: the line lifts
	t.check(o.apply_order(a, OA.order(0, [m], "move", BX - 12, BY), 0) == "", "move refused")
	_run(a, 1)
	t.check(not o.blk_on and o.blk.is_empty(), "blockade still up after the squad left")
	t.check(a._enter(b, nx, ny), "hostile still kept off the lifted line")

func test_mapcmd_blockade_lifts_when_wiped(t) -> void:
	var a = _arena_o()
	var o = a.orders
	var m: int = Core._squad_of(a, AD.Faction.PLAYER, "militia", 3, BX, BY - 1, 1)
	Core._squad_of(a, AD.Faction.PLAYER, "militia", 1, BX + 15, BY + 15, 1)   # a bystander: army.tick skips everything at live == 0
	t.check(o.apply_order(a, OA.order(0, [m], "blockade", BX, BY), 0) == "", "clicked blockade refused")
	t.check(o.blockade_of(m).size() == 4, "clicked blockade has no line")
	for i in 60:
		_run(a, 40)
		if o.blk_on:
			break
	t.check(o.blk_on, "clicked blockade never manned")
	t.check(o.blk.size() >= 2 * OA.BLOCKADE_HALF_DEFAULT + 1, "clicked line only %d tiles" % o.blk.size())
	for u in a.squads.members[m].duplicate():
		a.kill(u)
	_run(a, 2 * OA.CHECK_EVERY + 1)
	t.check(not o.blk_on, "blockade still up after its squad was wiped")

func test_mapcmd_line_tiles(t) -> void:
	var out := PackedInt32Array()
	OA.line_tiles(10, 10, 14, 14, out)
	var cells := {}
	for i in range(0, out.size(), 2):
		cells[Vector2i(out[i], out[i + 1])] = true
	t.check(cells.has(Vector2i(10, 10)) and cells.has(Vector2i(14, 14)), "diagonal line misses an end")
	# 4-connected: every step to the next diagonal tile has a side tile, so nothing crosses at a corner
	for i in 4:
		var c := Vector2i(10 + i, 10 + i)
		t.check(cells.has(c + Vector2i(1, 0)) or cells.has(c + Vector2i(0, 1)), "corner gap after %s" % str(c))
	out.clear()
	OA.line_tiles(Defs.WORLD_W - 2, 5, 2, 5, out)
	t.check(out.size() == 10 and out[0] == Defs.WORLD_W - 2 and out[8] == 2, "wrapped line %s" % str(out))

# --- patrol / guard -----------------------------------------------------------------------------------------

func test_mapcmd_patrol_loops(t) -> void:
	var a = _arena_o()
	var o = a.orders
	var m: int = Core._squad_of(a, AD.Faction.PLAYER, "militia", 4, BX - 6, BY, 2)
	# the map's patrol tool: the first point replaces, the rest are queued
	t.check(o.apply_order(a, OA.order(0, [m], "patrol", BX, BY - 6), 0) == "", "patrol refused")
	t.check(o.apply_order(a, OA.order(0, [m], "patrol", BX + 6, BY, true), 0) == "", "queued patrol point refused")
	var n0: int = o.queue_len(m)
	t.check(n0 == 3, "patrol of 2 clicks should queue 3 points (got %d)" % n0)
	var heads := {}
	for i in 40:
		_run(a, 100)
		heads[o.q[o._rec(m, 0) + OA.F_X] * 100000 + o.q[o._rec(m, 0) + OA.F_Y]] = true
	t.check(o.queue_len(m) == n0 and o.head_kind(m) == OA.Kind.PATROL, "patrol stopped looping (len %d head %d)" % [o.queue_len(m), o.head_kind(m)])
	t.check(heads.size() >= 3, "patrol visited %d points" % heads.size())
	t.check(o.apply_order(a, OA.order(0, [m], "guard", BX, BY), 0) == "", "guard refused")
	t.check(o.head_kind(m) == OA.Kind.GUARD and a.squads.post_r[m] > 0, "guard not posted")

# --- determinism / save -------------------------------------------------------------------------------------

static func _orders_game(a) -> Array:
	var o = a.orders
	var s1: int = Core._squad_of(a, AD.Faction.PLAYER, "militia", 5, BX - 8, BY, 2)
	var s2: int = Core._squad_of(a, AD.Faction.PLAYER, "militia", 4, BX + 8, BY, 2)
	var s3: int = Core._squad_of(a, AD.Faction.PLAYER, "militia", 3, BX, BY + 8, 3)
	var bz: int = Core._squad_of(a, AD.Faction.BANDIT, "bandit_thug", 3, BX + 14, BY - 10, 3)
	var r := []
	r.append(o.apply_order(a, OA.order(0, [s1], "scout", BX - 4, BY - 4, false, 7), 0))
	r.append(o.apply_order(a, OA.order(0, [s2], "blockade", BX + 6, BY - 4, false, 0, BX + 6, BY + 4), 0))
	r.append(o.apply_order(a, OA.order(0, [s3], "patrol", BX - 6, BY + 8), 0))
	r.append(o.apply_order(a, OA.order(0, [s3], "patrol", BX + 4, BY + 10, true), 0))
	a.squads.stance[bz] = AD.Stance.AGGRESSIVE
	a.set_order(bz, AD.Op.ENGAGE, BX - 10, BY)
	return r

func test_mapcmd_same_commands_same_hash(t) -> void:
	var a = _arena_o()
	var b = _arena_o()
	var ra: Array = _orders_game(a)
	var rb: Array = _orders_game(b)
	t.check(ra == ["", "", "", ""] and rb == ra, "orders refused: %s" % str(ra))
	for step in [97, 300, 600, 900]:
		_run(a, step)
		_run(b, step)
		t.check(a.canonical() == b.canonical(), "army hash differs at tick %d" % a.clock)
		t.check(a.orders.canonical() == b.orders.canonical(), "orders hash differs at tick %d" % a.clock)
		t.check(a.orders.blk == b.orders.blk, "blockade tiles differ at tick %d" % a.clock)
	# save / load mid-game: the copy carries on identically (the blockade is rebuilt from the saved queue)
	var d: Dictionary = JSON.parse_string(JSON.stringify(a.orders.to_dict()))
	var o2 = OA.new()
	o2.from_dict(d)
	t.check(o2.canonical() == a.orders.canonical(), "orders save/load changed the hash")
	o2.tick(a, a.now + 1)
	t.check(o2.blk == a.orders.blk, "loaded blockade tiles differ (%d vs %d)" % [o2.blk.size(), a.orders.blk.size()])

func test_mapcmd_peace_unchanged(t) -> void:
	var a = _arena_o()
	var o = a.orders
	var m: int = Core._squad_of(a, AD.Faction.PLAYER, "militia", 4, BX - 6, BY, 2)
	o.apply_order(a, OA.order(0, [m], "move", BX + 4, BY), 0)
	_run(a, 300)
	t.check(not o.blk_on and o.blk.is_empty() and not o._blk_any, "a move order touched the blockade set")
