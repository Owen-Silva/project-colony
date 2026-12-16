extends RefCounted
## v0.2.3 outposts glue (lane v023-outglue): roads and bridges on an own claim (sim/industry.gd road(),
## sim/bridges.gd _span_error, both Outposts.in_land), the Outpost row locked until Boatbuilding (tech.kind_unlocked,
## ui/contract.gd locked_text) with its "Claims the land within N tiles of it" text, porter loads credited to the
## outpost's owner in citizen mode, and a porter's load still reaching home after its outpost is removed. The world is
## the out-colony layout (tests/test_outposts_work.gd): a grass corridor east of the crate to a claim OP_DX tiles out.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Outp = preload("res://sim/outposts.gd")
const Industry = preload("res://sim/industry.gd")
const Bridges = preload("res://sim/bridges.gd")
const Contract = preload("res://ui/contract.gd")
const T = Defs.Terrain
const R = Defs.Res

const SEED := 4242
const OP_DX := 110                       # the outpost's x offset from the crate (claim: OP_DX +- 42, all outside home)
const STORE_SPOTS := [Vector2i(-8, -10), Vector2i(-10, 6), Vector2i(4, -12), Vector2i(-14, -4), Vector2i(6, 10)]

# --- helpers ---------------------------------------------------------------------------------------

static func paint(w, x0: int, y0: int, x1: int, y1: int, terr: int) -> void:
	for y: int in range(y0, y1 + 1):
		for x: int in range(x0, x1 + 1):
			w.tile(Defs.wrap_x(x), y)   # load the chunk first: set_tile only edits cached chunks
			if not w.blocked.has(Defs.tkey(Defs.wrap_x(x), y)):   # never paint under a building
				w.set_tile(Defs.wrap_x(x), y, terr)

static func _w(x: int, y: int) -> Vector2i:
	return Vector2i(Defs.wrap_x(x), y)

## A fresh game (citizens as `cit`): the grass corridor, a finished storage by home and a finished outpost OP_DX tiles
## east. Returns [sim, colony, home, outpost id].
static func _far(cit := false) -> Array:
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = cit
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = was
	s.step()
	var c = s.players[0].colony
	var h: Vector2i = c.home
	var w = s.world
	paint(w, h.x + 2, h.y - 4, h.x + OP_DX + 30, h.y + 4, T.GRASS)
	paint(w, h.x + OP_DX - 24, h.y - 24, h.x + OP_DX + 30, h.y + 24, T.GRASS)
	for off in STORE_SPOTS:
		var p := _w(h.x + off.x, h.y + off.y)
		var id: int = c.place("storage", p.x, p.y)
		if id > 0:
			c.debug_complete(id)
			break
	var op: int = c.place_checked(Outp.KIND, Defs.wrap_x(h.x + OP_DX), h.y)
	if op > 0:
		c.debug_complete(op)
	return [s, c, h, op]

static func _live(c, op: int) -> bool:
	return op > 0 and Outp.outpost_at(c, c.center(c.building(op))) == op

static func _until(s, max_ticks: int, f: Callable) -> int:
	for i in max_ticks:
		s.step()
		if f.call():
			return i + 1
	return -1

static func _hands(c, r: int) -> int:
	var n := 0
	for a in c.agents:
		if int(a.carry) == r:
			n += int(a.amt)
	return n

# --- 1. roads and bridges on claim land -------------------------------------------------------------

func test_outposts_glue_road_on_claim(t) -> void:
	var f := _far()
	var c = f[1]
	var h: Vector2i = f[2]
	var op: int = f[3]
	t.check(_live(c, op), "no outpost / claim: op %d" % op)
	if not _live(c, op):
		return
	c.tech.done["roads"] = true
	c.stock[R.STONE] += 50
	var inside := _w(h.x + OP_DX - 20, h.y)          # 20 tiles from the outpost, 90 from the crate: claim, not home
	t.check(Defs.tile_dist(inside, h) > Defs.COLONY_RADIUS, "the claim tile is outside the home square")
	t.check(Outp.in_land(c, inside), "the claim tile is in_land")
	var e: String = Industry.road(c, inside.x, inside.y, inside.x, inside.y)
	t.check(e == "", "a road on the claim was refused: '%s'" % e)
	t.check(c.roads.has(Defs.tkey(inside.x, inside.y)), "the claim road tile was not laid")
	var outside := _w(h.x + OP_DX + Defs.OUTPOST_R + 8, h.y)   # past the claim's edge
	t.check(not Outp.in_land(c, outside), "the tile past the claim is not in_land")
	var e2: String = Industry.road(c, outside.x, outside.y, outside.x, outside.y)
	t.check(e2 == Outp.E_TOO_FAR, "a road past the claim: '%s', want '%s'" % [e2, Outp.E_TOO_FAR])
	t.check(not c.roads.has(Defs.tkey(outside.x, outside.y)), "a road tile was laid past the claim")
	# Home roads still work as before.
	var hm := _w(h.x + 6, h.y)
	t.check(Industry.road(c, hm.x, hm.y, hm.x, hm.y) == "", "a home road tile was refused")

func test_outposts_glue_bridge_on_claim(t) -> void:
	var f := _far()
	var s = f[0]
	var c = f[1]
	var h: Vector2i = f[2]
	var op: int = f[3]
	t.check(_live(c, op), "no outpost / claim: op %d" % op)
	if not _live(c, op):
		return
	var w = s.world
	# A 3-wide stream across the corridor 20 tiles west of the outpost (in the claim) ...
	paint(w, h.x + OP_DX - 20, h.y - 2, h.x + OP_DX - 18, h.y + 2, T.WATER)
	var e: String = Bridges.error(c, "bridge_wood", h.x + OP_DX - 23, h.y, h.x + OP_DX - 15, h.y)
	t.check(e == "", "a footbridge on the claim was refused: '%s'" % e)
	var id: int = Bridges.place(c, "bridge_wood", h.x + OP_DX - 23, h.y, h.x + OP_DX - 15, h.y)
	t.check(id > 0, "the claim footbridge site was not placed")
	# ... and one past the claim's edge: refused with the same words as before.
	var x0: int = h.x + OP_DX + Defs.OUTPOST_R + 6
	paint(w, x0 - 4, h.y - 2, x0 + 6, h.y + 2, T.GRASS)
	paint(w, x0, h.y - 2, x0 + 1, h.y + 2, T.WATER)
	var e2: String = Bridges.error(c, "bridge_wood", x0 - 3, h.y, x0 + 4, h.y)
	t.check(e2 == Outp.E_TOO_FAR, "a footbridge past the claim: '%s', want '%s'" % [e2, Outp.E_TOO_FAR])

# --- 2 + 8. the Outpost row: locked until Logistics (Owen 12-16; was Boatbuilding); its claim text ------------------------------

func test_outposts_glue_row_locked(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var c = s.colony
	c.tech.done.erase("logistics")
	c.tech.done.erase("boatbuilding")
	t.check(not c.tech.kind_unlocked(Outp.KIND), "kind_unlocked('outpost') before Logistics")
	t.check(not Contract.is_unlocked(s, Outp.KIND), "the outpost row is unlocked before Logistics")
	var lt: String = Contract.locked_text(s, Outp.KIND)
	t.check(lt == "Needs the Logistics tech: porters carry goods home from far camps", "locked text '%s'" % lt)
	c.tech.done["logistics"] = true
	t.check(c.tech.kind_unlocked(Outp.KIND), "kind_unlocked('outpost') after Logistics, Boatbuilding not needed")
	t.check(not c.tech.kind_unlocked("dock"), "the dock still waits for Boatbuilding")
	t.check(Contract.is_unlocked(s, Outp.KIND), "the outpost row is still locked after Logistics")
	t.check(Contract.locked_text(s, Outp.KIND) == "", "locked text after: '%s'" % Contract.locked_text(s, Outp.KIND))
	var desc := ""
	for e in Contract.catalog_transport():
		if String(e.id) == Outp.KIND:
			desc = String(e.desc)
	var want := "Claims the land within %d tiles of it." % Defs.OUTPOST_R
	t.check(desc.ends_with(want), "outpost desc '%s' does not end with '%s'" % [desc, want])

# --- 5. citizen mode: porter goods go to the outpost's owner -----------------------------------------

func test_outposts_glue_porter_credits_owner(t) -> void:
	var f := _far(true)
	var c = f[1]
	var op: int = f[3]
	t.check(c.cit != null, "citizens are on")
	t.check(_live(c, op), "no outpost / claim: op %d" % op)
	if c.cit == null or not _live(c, op):
		return
	var hid := 0
	for a in c.agents:
		hid = int(c.cit.household_of(int(a.id)))
		if hid > 0:
			break
	t.check(hid > 0, "no living household")
	if hid <= 0:
		return
	var b: Dictionary = c.building(op)
	b["own"] = hid
	Outp.store_add(c, op, R.STONE, 40)
	var a: Dictionary = c.agents[0]
	var own0: int = c.cit.held(hid, R.STONE)
	var pub0: int = c.cit.public_stock(R.STONE)
	a.carry = -1
	a.amt = 0
	a.task = {"k": "haul", "s": "src", "from": op, "to": 0, "r": R.STONE, "n": 10, "osrc": op}
	c.storage_incoming += 10
	c._pickup(a)
	t.check(int(a.amt) == 10 and int(a.carry) == R.STONE, "the porter took %d stone" % int(a.amt))
	t.check(int(a.get("co", -1)) == hid, "the load's owner is %d, want the outpost's owner %d" % [int(a.get("co", -1)), hid])
	c._deliver(a)
	var own1: int = c.cit.held(hid, R.STONE)
	var pub1: int = c.cit.public_stock(R.STONE)
	t.check(own1 > own0, "the owner's stone did not grow (%d -> %d)" % [own0, own1])
	t.check((own1 - own0) + (pub1 - pub0) == 10, "owner +%d and public +%d, want 10 in all" % [own1 - own0, pub1 - pub0])
	# A public outpost (no owner) still lands as the public's.
	b.erase("own")
	var a2: Dictionary = c.agents[1] if c.agents.size() > 1 else a
	a2.carry = -1
	a2.amt = 0
	a2.task = {"k": "haul", "s": "src", "from": op, "to": 0, "r": R.STONE, "n": 10, "osrc": op}
	c.storage_incoming += 10
	var own2: int = c.cit.held(hid, R.STONE)
	var pub2: int = c.cit.public_stock(R.STONE)
	c._pickup(a2)
	c._deliver(a2)
	t.check(c.cit.held(hid, R.STONE) == own2, "a public outpost's load went to a household")
	t.check(c.cit.public_stock(R.STONE) == pub2 + 10, "a public outpost's load: public +%d, want 10" % (c.cit.public_stock(R.STONE) - pub2))

# --- 6. a porter's load survives the outpost's removal -----------------------------------------------

func test_outposts_glue_load_survives_removal(t) -> void:
	var f := _far()
	var s = f[0]
	var c = f[1]
	var op: int = f[3]
	t.check(_live(c, op), "no outpost / claim: op %d" % op)
	if not _live(c, op):
		return
	Outp.store_add(c, op, R.STONE, 30)
	c.set_workers(op, 2)
	var n := _until(s, 6000, func():
		for a in c.agents:
			if int(a.b) == op and int(a.carry) == R.STONE and int(a.amt) > 0 and String(a.task.get("s", "")) == "dst":
				return true
		return false)
	t.check(n > 0, "no porter picked a load up in 6000 ticks")
	if n <= 0:
		return
	var carried := _hands(c, R.STONE)
	var refund: int = int(Defs.cost_of(c.building(op))[R.STONE]) * Defs.DECONSTRUCT_REFUND_PCT / 100
	var stone0: int = c.stock[R.STONE]
	var e: String = c.deconstruct(op)
	t.check(e == "", "the outpost could not be removed: '%s'" % e)
	if e != "":
		return
	t.check(c.building(op) == null, "the outpost is still there")
	var m := _until(s, 9000, func(): return _hands(c, R.STONE) == 0)
	t.check(m > 0, "%d stone still in hand 9000 ticks after the removal" % _hands(c, R.STONE))
	var got: int = int(c.stock[R.STONE]) - stone0 - refund
	t.check(got == carried, "home stone +%d (past the %d refund) after the removal, want the %d carried" % [got, refund, carried])
	t.check(c.storage_incoming >= 0, "storage_incoming went negative: %d" % c.storage_incoming)

## Item 7: the outpost ghost's claim ring no longer loads game/build_mode.gd every _draw frame: one guarded load
## into a cached member, and the static helpers it calls still exist.
func test_outposts_glue_ghost_no_load_per_draw(t) -> void:
	var src := FileAccess.get_file_as_string("res://game/map_view.gd")
	t.check(src != "", "could not read game/map_view.gd")
	t.check(src.count('load("res://game/build_mode.gd")') == 1, "map_view.gd loads build_mode.gd %d times, want 1" % src.count('load("res://game/build_mode.gd")'))
	t.check(src.contains("if _bm_script == null:"), "the build_mode.gd load in map_view.gd is not guarded by the cache")
	var bm = load("res://game/build_mode.gd")
	t.check(bm.outpost_r() == Defs.OUTPOST_R, "build_mode.outpost_r() = %d, want %d" % [bm.outpost_r(), Defs.OUTPOST_R])
