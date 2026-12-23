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

## The crew's places at the default pay were counted in the host's last step; the order raises the pay, the public
## food carries fewer places now. The host must not hire by the old count.
func test_mirror_crew_pay_after_a_count(t) -> void:
	var h = FT._load(FT._families(""))
	h.colony.deposit_goods(Defs.Res.FOOD, 400)
	var ho = h.colony.cit_host
	var warm := false
	for i in 4000:
		h.step()
		if int(ho._bank_tick2[0]) == int(h.colony.tick) and int(ho._bank2[0]) > int(h.colony.cit.gov.crew_slots) \
				and h.colony.cit.crew_ids().size() < int(ho._bank2[0]):
			warm = true
			break
	print("  [mirror] crew places counted in a step: %s at tick %d, count %d, crew %d" % [warm, h.tick, int(ho._bank2[0]),
		h.colony.cit.crew_ids().size()])
	var l = FT._load(SaveSystem.to_json(h, 1))
	Walk.seat(l)
	_both(h, l, [{"type": "cit_crew", "slots": maxi(1, h.colony.cit.crew_ids().size()), "pay": 20}])
	var parted := _on(h, l)
	t.check(parted == "", "MIRROR crew pay after a count: %s" % parted)

## The same with the count put there by hand (what any family's review in the last step does), so the case does not
## hang on how often families ask.
func test_mirror_crew_places_counted(t) -> void:
	for charter in [false, true]:
		var h = FT._load(FT._families(Sandbox.START_TOWN if charter else ""))
		if not charter:
			h.colony.deposit_goods(Defs.Res.FOOD, 400)
		for i in 40:
			h.step()
		Look.on = Look.STEP      # a step asked, at its own clock
		h.colony.cit.crew_places()
		if h.has_method("_forget_tick"):
			h._forget_tick()             # the end of a step does this since the repair
		Look.on = Look.LOOK
		var l = FT._load(SaveSystem.to_json(h, 1))
		Walk.seat(l)
		var cmds: Array = []
		if charter:
			for x in h.colony.buildings:
				if int(x.get("own", 0)) == 0 and x.done and int(Defs.bdef(x.kind).get("cap", 0)) > 0:
					cmds.append(Commands.deconstruct(0, int(x.id)))
		cmds.append({"type": "cit_crew", "slots": 1 if charter else maxi(1, h.colony.cit.crew_ids().size()), "pay": DC.CREW_PAY_DEFAULT if charter else 20})
		print("  [mirror] charter %s places %d crew %d" % [charter, h.colony.cit.crew_places(), h.colony.cit.crew_ids().size()])
		_both(h, l, cmds)
		var parted := _on(h, l)
		t.check(parted == "", "MIRROR crew places counted, charter %s: %s" % [charter, parted])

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
