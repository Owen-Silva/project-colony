extends RefCounted
## navy-n5b (briefs/navy-n5b.md): warship sim fixes found in the N5 review. Pure sim tests, no nodes.
## 2. A ship squad home at an OUTPOST dock / harbour refuels from that outpost's store; a home port from the colony.
## 3. A ship squad in port (within NAVY_HOME_R of an own finished dock / harbour) is topped up on every supply pass.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Outposts = preload("res://sim/outposts.gd")
const NC = preload("res://tests/test_navy_cmds.gd")
const OP = preload("res://tests/test_outposts_port.gd")
const TH = preload("res://tests/test_transport_hooks.gd")
const R = Defs.Res

# --- 2. outpost refuel ------------------------------------------------------------------------------------------

func test_navy_fix_port_fuel_source(t) -> void:
	var b := NC._boat_at_c()
	var s = b[0]
	var c = b[1]
	var ob: int = b[4]
	var u: int = b[5]
	var sq: int = b[6]
	if u < 0:
		t.check(false, "a patrol boat recruited at the claim dock C: %s" % [s.events])
		return
	var a = s.army
	var ida := -1
	for p in s.transport.ports_of(0):
		if int(p.get("ob", 0)) == 0 and ida < 0:
			ida = int(p.id)
	t.check(ida > 0, "the home dock A is a port (%d)" % ida)
	var bc: Vector2i = s.transport.port(int(b[3])).berth
	a.sim = s
	t.check(a._navy_port_ob(0, bc) == ob, "C's berth: the outpost's store (%d, ob %d)" % [a._navy_port_ob(0, bc), ob])
	if ida > 0:
		var ba: Vector2i = s.transport.port(ida).berth
		t.check(a._navy_port_ob(0, ba) == 0, "A's berth: a home port (%d)" % a._navy_port_ob(0, ba))
	t.check(a._navy_port_ob(0, Vector2i(bc.x, bc.y + 40)) == -1, "40 tiles off: no port")
	t.check(a._navy_port_ob(1, bc) == -1, "another player's view: not their port")
	# a part tank at C: the outpost's store pays, the colony's stays put
	t.check(NC._home_fuel(c, 30) == 30, "30 FUEL at home")
	var f0 := NC._fuel(c)
	var o0 := OP._store(c, ob, R.FUEL)
	if not a.supply.has_squad(sq):
		a.supply.add_squad(sq, s.tick)
	t.check(not a.supply.is_away(sq), "the boat's squad is home")
	a.fuel[u] = a.fuelmax[u] - 250
	a.supply.top_up_units(a, sq, s.tick, ob)
	t.check(a.fuel[u] == a.fuelmax[u], "tank full (%d / %d)" % [a.fuel[u], a.fuelmax[u]])
	t.check(OP._store(c, ob, R.FUEL) == o0 - 3, "3 FUEL out of the outpost's store (%d -> %d)" % [o0, OP._store(c, ob, R.FUEL)])
	t.check(NC._fuel(c) == f0, "the colony's stores untouched (%d -> %d)" % [f0, NC._fuel(c)])
	# an empty outpost store: no fuel, and the colony does not stand in
	Outposts.store_take(c, ob, R.FUEL, 1000)
	a.fuel[u] = 0
	a.supply.top_up_units(a, sq, s.tick, ob)
	t.check(a.fuel[u] == 0 and NC._fuel(c) == f0, "empty store: tank stays empty, colony untouched (%d, %d)" % [a.fuel[u], NC._fuel(c)])
	# ob 0 (a home port): the colony's stock, as before
	a.supply.top_up_units(a, sq, s.tick, 0)
	t.check(a.fuel[u] == a.fuelmax[u] and NC._fuel(c) < f0, "home port: the colony pays (%d -> %d)" % [f0, NC._fuel(c)])
	a.sim = null

# --- 3. refuel while in port ------------------------------------------------------------------------------------

## A ship squad that sits in port (no trip out and back) is topped up on the supply pass: at the outpost dock C from
## the outpost's store; once the store runs dry it waits, and fills when FUEL comes in.
func test_navy_fix_refuel_in_port(t) -> void:
	var b := NC._boat_at_c()
	var s = b[0]
	var c = b[1]
	var ob: int = b[4]
	var u: int = b[5]
	var sq: int = b[6]
	if u < 0:
		t.check(false, "a patrol boat recruited at the claim dock C: %s" % [s.events])
		return
	var a = s.army
	TH.run(s, 2 * AD.MORALE_TICKS)
	t.check(a.supply.has_squad(sq) and not a.supply.is_away(sq), "the boat's squad is tracked and home")
	t.check(NC._home_fuel(c, 30) == 30, "30 FUEL at home")
	var f0 := NC._fuel(c)
	var o0 := OP._store(c, ob, R.FUEL)
	a.fuel[u] = a.fuelmax[u] - 250
	TH.run(s, AD.MORALE_TICKS + 1)
	t.check(a.fuel[u] == a.fuelmax[u], "topped up in port (%d / %d)" % [a.fuel[u], a.fuelmax[u]])
	t.check(OP._store(c, ob, R.FUEL) == o0 - 3, "from the outpost's store (%d -> %d)" % [o0, OP._store(c, ob, R.FUEL)])
	t.check(NC._fuel(c) == f0, "the colony's stores untouched (%d -> %d)" % [f0, NC._fuel(c)])
	# a dry store: it waits in port, then fills when FUEL arrives
	Outposts.store_take(c, ob, R.FUEL, 1000)
	a.fuel[u] = 100
	TH.run(s, AD.MORALE_TICKS + 1)
	t.check(a.fuel[u] == 100 and NC._fuel(c) == f0, "a dry store: no fuel, the colony does not stand in (%d)" % a.fuel[u])
	Outposts.store_add(c, ob, R.FUEL, 10)
	TH.run(s, AD.MORALE_TICKS + 1)
	t.check(a.fuel[u] == a.fuelmax[u], "FUEL came in: filled on the next pass (%d / %d)" % [a.fuel[u], a.fuelmax[u]])
	t.check(not a.supply.is_away(sq), "still home all along")
