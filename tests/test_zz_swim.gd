extends RefCounted
## Temporary: what the soldiers do in the water between the beach and the town.
const L = preload("res://tests/test_civ_landing.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Landing = preload("res://sim/civs/civ_landing.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")

func test_zz_swim(t) -> void:
	var w := L._angry(t, CivWar.St.HERE)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var i: Dictionary = s.civ_war.host_info(cid)
	var h: Vector2i = L._home
	print("SAY beach %s town %s" % [i.sea.beach, h])
	for y in range(1080, 1104):
		var line := ""
		for x in range(h.x - 24, h.x + 25):
			line += "~" if s.world.terrain_peek(x, y) == Defs.Terrain.WATER else ("." if Landing._dry(s, x, y) else "#")
		print("SAY %d %s" % [y, line])
	var inw := {}
	for k in 24000:
		s.step()
		if not s.civ_war.rows.has(cid) or L._ph(s, cid) >= Landing.Ph.OUT:
			print("SAY phase %d at %d" % [L._ph(s, cid), k])
			break
		for u in s.civ_war._units(s, s.civ_war.rows[cid]):
			var a = s.army
			if a.ships.riding.has(u):
				continue
			var p := Vector2i(a.x[u] / AD.SUB, a.y[u] / AD.SUB)
			var wet: bool = s.world.terrain_peek(p.x, p.y) == Defs.Terrain.WATER
			if wet and not inw.has(u):
				inw[u] = [k, p, a.hp[u]]
			elif not wet and inw.has(u):
				print("SAY u%d ph%d wet %d ticks %s to %s hp %d to %d st %d" % [u, L._ph(s, cid), k - inw[u][0], inw[u][1], p, inw[u][2], a.hp[u], a.state[u]])
				inw.erase(u)
			elif wet and (k - int(inw[u][0])) % 200 == 199:
				print("SAY u%d still wet %d ticks at %s goal %d, %d hp %d st %d air %d" % [u, k - inw[u][0], p, a.gx[u] / AD.SUB, a.gy[u] / AD.SUB, a.hp[u], a.state[u], a.air[u]])
	print("SAY left %d still wet, soldiers %d" % [inw.size(), int(s.civ_war.rows[cid].soldiers) if s.civ_war.rows.has(cid) else -1])
	t.check(true, "looked")
