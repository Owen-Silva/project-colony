extends SceneTree
## Lane civlife: hash proof that civs.player_trade() changes nothing (run on the tree before and after; compare).
## godot --headless --path . -s tools/civlife_trade_hash.gd   (env COLONY_HASH_SEEDS "77,4242,9001", COLONY_HASH_TICKS 40000)
## Per seed, two runs of the full Sim with a primed trade (as test_trade_deterministic_full_sim): "barter" (no econ)
## and "coin" (an econ adapter stub, the civ at tech 3, so _civ_coin moves wealth too). Prints per run:
## "HASH seed= mode= deals= state= life= trade=" (sim.state_hash, hash of civs.life.to_save(), hash of trade.canonical()).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const R = Defs.Res

class EconStub extends RefCounted:
	var cash := 50000
	var fx = FxStub.new()
	func trade_ready() -> bool:
		return true
	func trade_cash() -> int:
		return cash
	func trade_settle(_key: String, imp: int, exp: int, _memo: String) -> void:
		cash += exp - imp

class FxStub extends RefCounted:
	func convert(mills: int, _key: String) -> int:
		return mills

func _init() -> void:
	var seeds_s := OS.get_environment("COLONY_HASH_SEEDS")
	var ticks_s := OS.get_environment("COLONY_HASH_TICKS")
	var ticks := int(ticks_s) if ticks_s != "" else 40000
	for p in (seeds_s if seeds_s != "" else "77,4242,9001").split(","):
		for mode in ["barter", "coin"]:
			_run(int(p), mode, ticks)
	quit(0)

func _run(sd: int, mode: String, ticks: int) -> void:
	var s = Sim.new()
	s.new_game(sd)
	var tr = s.trade
	var cid := -1
	var bd := 1 << 30
	for id in s.civs.civ_ids():
		var d: int = tr.dist_of(id)
		if d >= 0 and d < bd and s.civs.life.civ[id].alive:
			bd = d
			cid = id
	tr.meet(s, cid, "explored")
	tr.far_ticks = 1
	var c = s.civs.life.civ[cid]
	c.food = maxi(int(c.need), 1000) * 20
	c.goods = 0
	c.wealth = 1000000
	if mode == "coin":
		c.tech = 3
		tr.econ_stub = EconStub.new()
	s.colony.stock[R.LOGS] = 150
	s.colony.stock[R.FOOD] = 20
	s.colony.stock[R.STONE] = 10
	tr._check_at[cid] = s.tick + 5
	tr._update_due()
	for i in ticks:
		s.step()
	var how := []
	for d in tr.deals:
		how.append(String(d.how))
	print("HASH seed=%d mode=%s civ=%d deals=%d %s state=%d life=%d trade=%d food=%d goods=%d wealth=%d" % [
		sd, mode, cid, tr.deals.size(), ",".join(how), s.state_hash(), JSON.stringify(s.civs.life.to_save(), "", true).hash(),
		JSON.stringify(tr.canonical(), "", true).hash(), c.food, c.goods, c.wealth])
