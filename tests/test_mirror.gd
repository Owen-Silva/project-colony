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
const FT = preload("res://tests/test_first_turn.gd")
const Walk = preload("res://tests/mirror_walk.gd")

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
static func _counted(h) -> int:
	Look.on = Look.STEP
	var n: int = h.colony.cit.crew_places()
	if h.has_method("_forget_tick"):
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

## A town with its charter: two new public camps, not staffed yet, count as crew places; the player takes them down and
## touches the crew panel in the same turn. The host must not hire people for camps that are gone.
func test_mirror_crew_after_a_camp_goes(t) -> void:
	var h = FT._load(FT._families(Sandbox.START_TOWN))
	var ids := [FT._built(h.colony, "forager"), FT._built(h.colony, "woodcutter")]
	h.colony.cit_host._psj_tick = -1
	var n := _counted(h)
	var crew: int = h.colony.cit.crew_ids().size()
	print("  [mirror] charter: crew %d, places %d, camps %s" % [crew, n, ids])
	t.check(n > crew and not ids.has(0), "the case is set up: crew %d, places %d" % [crew, n])
	var l = FT._load(SaveSystem.to_json(h, 1))
	Walk.seat(l)
	_both(h, l, [Commands.deconstruct(0, ids[0]), Commands.deconstruct(0, ids[1]),
		{"type": "cit_crew", "slots": 1, "pay": DC.CREW_PAY_DEFAULT}])
	var parted := _on(h, l)
	t.check(parted == "", "MIRROR crew after a camp goes: %s" % parted)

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
