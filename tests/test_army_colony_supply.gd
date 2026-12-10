extends RefCounted
## Lane army-colony-supply: supply H5, the colony side. With the Sim's Supply bound to the Defences (defences H8),
## a gun turret's restock is a supply request; an idle colonist of the turret's own colony claims it, carries ammo
## crates (iron) from storage and delivers rounds through supply.deliver. Colony.supply is a runtime ref (the Sim
## sets it; never saved or hashed). Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const Defences = preload("res://sim/army/defences.gd")
const Supply = preload("res://sim/army/supply.gd")
const Walls = preload("res://sim/army/walls.gd")
const AD = preload("res://sim/army/army_defs.gd")
const R = Defs.Res

const SEED := 424242

func _sim():
	var s = Sim.new()
	s.new_game(SEED)
	s.step()
	return s

## Free tiles near home with passable left / right neighbours (a turret the haulers can walk up to), `skip` first.
static func _free(c, skip: int) -> Vector2i:
	for off: Vector2i in Colony._rings(14):
		var x: int = posmod(c.home.x + off.x + 4, Defs.WORLD_W)
		var y: int = c.home.y + off.y
		if c.world.passable(x, y) and c.world.passable(x + 1, y) and c.world.passable(x - 1, y):
			if skip <= 0:
				return Vector2i(x, y)
			skip -= 1
	return Vector2i(-1, -1)

## A real colony (citizens off) with a Defences bound to a Supply and one full gun turret of its own.
## Returns [sim, colony, defences, supply, walls, turret tile].
func _turret_colony(bind_colony: bool = true) -> Array:
	var s = _sim()
	var c = s.colony
	c.cit = null
	var w = Walls.new()
	var d = Defences.new()
	var sp = Supply.new()
	d.set_walls(w)
	d.set_supply(sp)
	var at := _free(c, 0)
	w.place(at.x, at.y, Walls.TURRET, AD.player_faction(c.pid), c.pid)
	var err: String = d.add_turret(at.x, at.y, c.pid, c.tick, true)
	c.defences = d
	if bind_colony:
		c.supply = sp
	return [s, c, d, sp, w, at, err]

## Spends n rounds of turret key k (opens the restock request at or below half).
static func _drain(sp, k: int, n: int, now: int) -> void:
	for i in n:
		sp.fire(k, now)

func _sp_agent(c):
	for a in c.agents:
		if a.task.get("k", "") == "arm" and a.task.has("sp"):
			return a
	return null

func _wait_agent(s, c, steps: int):
	for i in steps:
		s.step()
		var a = _sp_agent(c)
		if a != null:
			return a
	return null

func test_army_colony_supply_constants_and_setup(t) -> void:
	t.check(Defs.ARMY_ROUNDS_PER_CRATE == Defences.ROUNDS_PER_AMMO, "one crate = Defences.ROUNDS_PER_AMMO rounds")
	t.check(Defs.ARMY_JOB_RES.has("ammo"), "the ammo job has a stock good")
	var r := _turret_colony()
	t.check(r[6] == "", "turret placed: %s" % r[6])
	var sp = r[3]
	var at: Vector2i = r[5]
	var k := Defences.tkey(at.x, at.y)
	t.check(sp.has_turret(k) and sp.turret_amount(k, "ammo") == Defences.T_CAP, "the bound supply tracks the turret, full")
	t.check(sp.find_request("ammo") == -1, "a full turret asks for nothing")

func test_army_colony_supply_hauls_ammo(t) -> void:
	var r := _turret_colony()
	var s = r[0]
	var c = r[1]
	var sp = r[3]
	var at: Vector2i = r[5]
	var k := Defences.tkey(at.x, at.y)
	_drain(sp, k, 160, c.tick)
	t.check(sp.turret_amount(k, "ammo") == 140 and sp.find_request("ammo") == k, "140/300 rounds: an open request")
	t.check(r[2].job_find(c.pid) == -1, "bound defences offer no turret job of their own (traps only)")
	c.stock[R.IRON] = 10
	c.stock_reserved[R.IRON] = 0
	var a = _wait_agent(s, c, 600)
	t.check(a != null, "an idle colonist takes the supply request")
	if a == null:
		return
	t.check(int(a.task.j) == k and int(a.task.r) == R.IRON, "job = that turret's key, carrying iron")
	t.check(int(a.task.n) == Defs.CARRY_MAX, "carries a full load (16 crates wanted, CARRY_MAX %d)" % Defs.CARRY_MAX)
	t.check(sp.claimed_by(k, "ammo") == int(a.id), "the request is claimed by that colonist")
	t.check(sp.find_request("ammo") == -1, "a claimed request is not offered twice")
	if a.task.s == "src":
		t.check(c.stock_reserved[R.IRON] == Defs.CARRY_MAX, "the crates are reserved in storage")
	for i in 6000:
		s.step()
		if sp.turret_amount(k, "ammo") > 140:
			break
	var got: int = sp.turret_amount(k, "ammo")
	t.check(got == 140 + Defs.CARRY_MAX * Defs.ARMY_ROUNDS_PER_CRATE, "delivered %d rounds (got %d)" % [Defs.CARRY_MAX * Defs.ARMY_ROUNDS_PER_CRATE, got])
	var held: int = a.amt if a.carry == R.IRON else 0
	t.check(c.stock[R.IRON] + held == 10 - Defs.CARRY_MAX, "exactly the delivered crates were spent")
	t.check(c.stock_reserved[R.IRON] == 0 and sp.claimed_by(k, "ammo") == -1, "no reservation or claim left behind")
	t.check(sp.find_request("ammo") == -1, "above half again: the request closed")

func test_army_colony_supply_needs_stock(t) -> void:
	var r := _turret_colony()
	var s = r[0]
	var c = r[1]
	var sp = r[3]
	var at: Vector2i = r[5]
	var k := Defences.tkey(at.x, at.y)
	_drain(sp, k, 200, c.tick)
	c.stock[R.IRON] = 0
	c.stock_reserved[R.IRON] = 0
	for i in 300:
		s.step()
	t.check(_sp_agent(c) == null and sp.claimed_by(k, "ammo") == -1, "no iron in storage: nobody claims the request")
	t.check(c.stock_reserved[R.IRON] == 0 and sp.find_request("ammo") == k, "nothing reserved, the request stays open")

func test_army_colony_supply_release_unclaims(t) -> void:
	var r := _turret_colony()
	var s = r[0]
	var c = r[1]
	var sp = r[3]
	var at: Vector2i = r[5]
	var k := Defences.tkey(at.x, at.y)
	_drain(sp, k, 160, c.tick)
	c.stock[R.IRON] = 10
	c.stock_reserved[R.IRON] = 0
	var a = _wait_agent(s, c, 600)
	t.check(a != null, "a colonist took the request")
	if a == null:
		return
	c._release(a)                          # death, recruit and a dropped job all come through _release
	t.check(sp.claimed_by(k, "ammo") == -1, "released: the claim is gone")
	t.check(c.stock_reserved[R.IRON] == 0, "released: no reservation left")
	var held: int = a.amt if a.carry == R.IRON else 0
	t.check(c.stock[R.IRON] + held == 10, "nothing lost: in storage or still in hand")
	t.check(sp.find_request("ammo") == k, "the request is open again")

func test_army_colony_supply_own_turrets_only(t) -> void:
	var r := _turret_colony()
	var s = r[0]
	var c = r[1]
	var d = r[2]
	var sp = r[3]
	var w = r[4]
	var at: Vector2i = r[5]
	var k := Defences.tkey(at.x, at.y)
	var other_pid: int = c.pid + 1
	var at2 := _free(c, 3)
	w.place(at2.x, at2.y, Walls.TURRET, AD.player_faction(other_pid), other_pid)
	t.check(d.add_turret(at2.x, at2.y, other_pid, c.tick, true) == "", "another player's turret placed")
	var k2 := Defences.tkey(at2.x, at2.y)
	_drain(sp, k2, 250, c.tick)
	c.stock[R.IRON] = 10
	c.stock_reserved[R.IRON] = 0
	t.check(sp.find_request("ammo") == k2, "the other player's turret is the most urgent request")
	for i in 300:
		s.step()
	t.check(_sp_agent(c) == null and sp.claimed_by(k2, "ammo") == -1, "nobody restocks another player's turret")
	t.check(c.stock_reserved[R.IRON] == 0, "nothing reserved for it")
	_drain(sp, k, 160, c.tick)
	t.check(sp.find_request("ammo") == k2, "still the other turret first sim-wide")
	var a = _wait_agent(s, c, 600)
	t.check(a != null and int(a.task.j) == k, "our own open request is found past the other player's")
	t.check(sp.claimed_by(k2, "ammo") == -1, "the other player's request stays unclaimed")

func test_army_colony_supply_unbound_is_idle(t) -> void:
	var r := _turret_colony(false)        # Defences bound to the Supply, but the colony has no supply ref
	var s = r[0]
	var c = r[1]
	var sp = r[3]
	var at: Vector2i = r[5]
	var k := Defences.tkey(at.x, at.y)
	_drain(sp, k, 200, c.tick)
	c.supply = null
	c.stock[R.IRON] = 10
	c.stock_reserved[R.IRON] = 0
	for i in 300:
		s.step()
	t.check(_sp_agent(c) == null and sp.claimed_by(k, "ammo") == -1, "no colony.supply: no supply hauling")
	t.check(c.stock_reserved[R.IRON] == 0, "no colony.supply: nothing reserved")
	var r2 := _turret_colony()             # bound, full turret: no request, nothing happens
	for i in 300:
		r2[0].step()
	t.check(_sp_agent(r2[1]) == null and r2[1].stock_reserved[R.IRON] == 0, "bound but nothing asked: no job, no reservation")
