extends SceneTree
## Lane coal-dry: the scripted town of tools/qa/bricks_town.gd, with rows about its coal, its iron ore and its power.
##   <godot> --headless --path . -s tools/qa/coal_town.gd -- --seed=2 --days=100 --raise=4 [--outpost=1] [--outcoal=1] [--wind=1]
## The rows only read: without --outcoal and --wind the town plays as in bricks_town.gd with the same arguments.
##   C  every ten days, per good: deposits on the home land (all, with something left, with a mine, free = the game takes a
##      mine there now) and what is left in them; the same for the land round it up to OUT_SEE tiles (seen = explored).
##   U  coal burnt in the last ten days by kind of building (own = the town's, firm = companies'), and what was dug.
##   P2 power in the last ten days: mean supply, demand and draw of the machines at work, generators by level, with fuel.
## --outcoal=1: once no coal place is left at home, an outpost at the nearest coal outside with up to two mines on it.
## --wind=1: from then on wind turbines instead of more generators.
const BT = preload("res://tools/qa/bricks_town.gd")
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Commands = preload("res://sim/commands.gd")
const Industry = preload("res://sim/industry.gd")
const Power = preload("res://sim/power.gd")
const Outp = preload("res://sim/outposts.gd")
const R = Defs.Res
const DAY := 18000
const MIN := 1800
const LAST_COAL := 300           # left in the home deposits he can still dig: from here he looks elsewhere
const BURNERS := ["coal_generator", "smelter", "steel_mill", "kiln", "cement_works", "glassworks", "powder_mill"]

class CoalPlayer extends BT.TownPlayer:
	var coal_out := false        # --outcoal
	var wind_on := false         # --wind
	var gone_at := -1            # tick he found no coal left at home
	var gone_look := 0
	var c_next := 0
	var o_next := 0
	var held := {}               # building id -> coal in it at the last step
	var burners: Array = []
	var burnt := {}              # kind -> coal used since the last row
	var burnt_all := {}
	var dug0 := 0
	var pw_n := 0
	var pw := [0, 0, 0, 0]       # sums of supply, demand, draw; most demand
	var pw_on := 0               # samples with a machine at work

	func _foundings() -> void:   # right after each step
		super._foundings()
		for b in burners:
			var now := int(b.inp[R.COAL])
			var id := int(b.id)
			var was := int(held.get(id, 0))
			if now < was:
				var k: String = b.kind if int(b.get("own", 0)) == 0 and not b.has("eo") else "firm_" + b.kind
				burnt[k] = int(burnt.get(k, 0)) + was - now
			if now != was:
				held[id] = now
		if int(s.tick) % 300 == 0:
			var c = s.colony
			var sum := 0
			var dem := 0
			for n in c.power.networks:
				sum += int(n.supply)
				dem += int(n.demand)
			var run: Dictionary = Industry.running(c)
			var draw := 0
			for b in c.buildings:
				if run.has(int(b.id)):
					draw += _draw4(b.kind, Levels.lv(b))
			pw_n += 1
			pw[0] += sum
			pw[1] += dem
			pw[2] += draw
			pw[3] = maxi(pw[3], dem)
			pw_on += int(draw > 0)

	func _rock_rows() -> void:   # each think
		super._rock_rows()
		var c = s.colony
		burners = []
		for b in c.buildings:
			if b.done and (BURNERS.has(b.kind) or int(b.inp[R.COAL]) > 0):
				burners.append(b)
				if not held.has(int(b.id)):
					held[int(b.id)] = int(b.inp[R.COAL])
		if int(s.tick) >= c_next and c.population() > 0:
			c_next = (int(s.tick) / (10 * DAY) + 1) * 10 * DAY
			coal_rows()

	func coal_rows() -> void:
		var c = s.colony
		var mines := {}
		for b in c.buildings:
			if b.kind == "mine":
				mines[int(b.get("dep", -1))] = true
		for dep in [Defs.Deposit.COAL, Defs.Deposit.IRON]:
			var h := [0, 0, 0, 0, 0, 0]          # all, with some left, mined, free, left, at first
			var o := [0, 0, 0, 0, 0]             # all, with some left, seen, left, left in seen
			var no := {}
			var near := 1 << 30
			for d in _deps(dep, BT.TownPlayer.OUT_SEE):
				var left: int = c.deposit_left(int(d.id))
				if _at_home(d):
					h[0] += 1
					h[5] += int(c.world.deposit(int(d.id)).amount)
					h[1] += int(left > 0)
					h[4] += left
					if left > 0 and mines.has(int(d.id)):
						h[2] += 1
					elif left > 0:
						var e := _mine_err(d)
						h[3] += int(e == "")
						if e != "":
							no[e.left(40)] = int(no.get(e.left(40), 0)) + 1
				else:
					o[0] += 1
					o[1] += int(left > 0)
					o[3] += left
					if left > 0:
						near = mini(near, Defs.tile_dist(c.home, d.tiles[0]))
					if left > 0 and s.explore.is_explored(int(d.tiles[0].x), int(d.tiles[0].y)):
						o[2] += 1
						o[4] += left
			var r: int = Defs.DEPOSIT_RES[dep]
			say("C seed=%d %s %s home[all=%d with=%d mined=%d free=%d left=%d of=%d no=%s] out[all=%d with=%d seen=%d left=%d seen_left=%d near=%d] store=%d made=%d people=%d" % [
				seed_v, clock4(s.tick), Defs.RES_NAMES[r], h[0], h[1], h[2], h[3], h[4], h[5], no, o[0], o[1], o[2], o[3], o[4],
				near if near < 1 << 30 else -1, _have(r), int(c.produced[r]), c.population()])
		var tot := 0
		for k in burnt:
			tot += int(burnt[k])
			burnt_all[k] = int(burnt_all.get(k, 0)) + int(burnt[k])
		say("U seed=%d %s coal_used=%d dug=%d by=%s ever=%s" % [seed_v, clock4(s.tick), tot, int(c.produced[R.COAL]) - dug0, burnt, burnt_all])
		dug0 = int(c.produced[R.COAL])
		burnt = {}
		var g := ""
		for b in c.buildings:
			if b.kind == "coal_generator":
				g += " %d:lv%d,%s,crew%d,fuel%d,coal%d" % [int(b.id), Levels.lv(b), "done" if b.done else "site", int(b.workers),
					int(b.get("fuel", 0)), int(b.inp[R.COAL])]
		var n := maxi(1, pw_n)
		say("P2 seed=%d %s supply=%d demand=%d draw=%d most=%d at_work=%d%% wind=%d gens%s" % [seed_v, clock4(s.tick), pw[0] / n, pw[1] / n,
			pw[2] / n, pw[3], 100 * pw_on / n, _count4("wind_turbine"), g])
		pw = [0, 0, 0, 0]
		pw_n = 0
		pw_on = 0

	func _deps(dep: int, r: int) -> Array:
		var h: Vector2i = s.colony.home
		return s.world.deposits_in_rect(h.x - r, h.y - r, 2 * r + 1, 2 * r + 1).filter(func(d): return int(d.kind) == dep and not d.tiles.is_empty())

	func _at_home(d: Dictionary) -> bool:
		var h: Vector2i = s.colony.home
		for t in d.tiles:
			if absi(Defs.wrap_dx(h.x, int(t.x))) <= Defs.COLONY_RADIUS and absi(int(t.y) - h.y) <= Defs.COLONY_RADIUS:
				return true
		return false

	func _mine_at(d: Dictionary) -> Vector2i:
		for t in d.tiles:
			for oy in [0, -1]:
				for ox in [0, -1]:
					var x := posmod(int(t.x) + ox, Defs.WORLD_W)
					if s.placement_error("mine", x, int(t.y) + oy) == "":
						return Vector2i(x, int(t.y) + oy)
		return Vector2i(-1, -1)

	func _mine_err(d: Dictionary) -> String:
		return "" if _mine_at(d).x >= 0 else s.placement_error("mine", int(d.tiles[0].x), int(d.tiles[0].y))

	# --- The way out ---

	func _outpost4() -> void:
		super._outpost4()
		if not (coal_out or wind_on):
			return
		var c = s.colony
		if gone_at < 0:
			if int(s.tick) < gone_look or not c.tech.kind_unlocked("mine"):
				return
			gone_look = int(s.tick) + DAY / 4
			var mines := {}
			for b in pubs:
				if b.kind == "mine":
					mines[int(b.get("dep", -1))] = true
			var left := 0
			for d in _deps(Defs.Deposit.COAL, Defs.COLONY_RADIUS):
				var n: int = c.deposit_left(int(d.id))
				if n > 0 and (mines.has(int(d.id)) or _mine_at(d).x >= 0):
					left += n
			if left > LAST_COAL:
				return
			gone_at = int(s.tick)
			mark("coal_warned", "left=%d store=%d" % [left, _have(R.COAL)])
		if wind_on and not c.tech.unlocked("wind_power") and c.tech.current != "wind_power" and not c.tech.queue.has("wind_power") and _may("tech wind", MIN):
			s.enqueue(Commands.research_queue(s.tick, "wind_power", "add"))
		if not coal_out:
			return
		_coal_row()
		if not _may("coal out", MIN):
			return
		var live := 0
		for b in pubs:
			if b.kind != "outpost":
				continue
			if not b.done:
				live += 1
				continue
			var o: Vector2i = c.center(b)
			var m := 0
			for q in pubs:
				if q.kind == "mine" and int(c.claim_op(q)) == int(b.id) and c.deposit_left(int(q.get("dep", -1))) > 0 and int(q.get("ore", -1)) == R.COAL:
					m += 1
					if q.done:
						mark("outpost_mine_done", "id=%d" % int(q.id))
			for d in _deps_at(o, Defs.OUTPOST_R):
				if m >= 2:
					break
				if c.deposit_left(int(d.id)) <= 0:
					continue
				var p := _mine_at(d)
				if p.x >= 0 and int(c.claim_op_at(p)) == int(b.id) and _may("outm %d" % int(d.id), 5 * MIN):
					s.enqueue(Commands.place(s.tick, "mine", p.x, p.y))
					m += 1
			live += m
		if live >= 2 or not _may("coal outpost", 5 * MIN):
			return
		var at := _coal_spot()
		if at.x >= 0:
			mark("coal_outpost_ordered", "at=%s dist=%d stone=%d" % [at, Defs.tile_dist(c.home, at), _have(R.STONE)])
			s.enqueue(Commands.place(s.tick, "outpost", at.x, at.y))

	func _deps_at(o: Vector2i, r: int) -> Array:
		return s.world.deposits_in_rect(o.x - r, o.y - r, 2 * r + 1, 2 * r + 1).filter(func(d): return int(d.kind) == Defs.Deposit.COAL and not d.tiles.is_empty())

	## The place for an outpost whose land has the nearest coal outside home; the hero walks to the nearest he has not seen.
	func _coal_spot() -> Vector2i:
		var c = s.colony
		var list: Array = []
		for d in _deps(Defs.Deposit.COAL, OUT_SEE):
			if c.deposit_left(int(d.id)) > 0 and not _at_home(d) and int(c.claim_op_at(d.tiles[0])) == 0:
				list.append([Defs.tile_dist(c.home, d.tiles[0]), int(d.id), d.tiles[0]])
		list.sort()
		var no := {}
		var dark := Vector2i(-1, -1)
		var tried := 0
		for e in list:
			var t: Vector2i = e[2]
			var why: String = s.placement_error("outpost", t.x, t.y)
			if why == Outp.E_UNEXPLORED:
				no[why] = int(no.get(why, 0)) + 1
				if dark.x < 0 and scouted.all(func(p): return Defs.tile_dist(p, t) > 24):
					dark = t
				continue
			if tried >= 8:
				break
			tried += 1
			for r in range(4, Defs.OUTPOST_R - 6, 6):
				for oy in range(-r, r + 1, 6):
					for ox in range(-r, r + 1, 6):
						if maxi(absi(ox), absi(oy)) <= r - 6 and r > 4:
							continue
						var p := Vector2i(posmod(t.x + ox, Defs.WORLD_W), t.y + oy)
						if p.y < 0 or p.y >= Defs.WORLD_H:
							continue
						why = s.placement_error("outpost", p.x, p.y)
						if why == "":
							return p
			no[why.left(40)] = int(no.get(why.left(40), 0)) + 1
		if dark.x >= 0 and scout.x < 0:
			scout = dark
			scout_till = int(s.tick) + 2 * MIN
			scouts += 1
		said["coal outpost"] = "%d deposits: %s scouts=%d given up=%d" % [list.size(), no, scouts, scouted.size()]
		return Vector2i(-1, -1)

	## Q row, twice a day: the outposts with their stores and porters, the mines on their land, coal at home.
	func _coal_row() -> void:
		if int(s.tick) < o_next:
			return
		o_next = int(s.tick) + DAY / 2
		var c = s.colony
		var line := ""
		for b in pubs:
			if b.kind == "outpost":
				line += " op%d[%s d%d coal%d all%d porters%d/%d]" % [int(b.id), "done" if b.done else "site %s" % [b.delivered.slice(0, 2)],
					Defs.tile_dist(c.home, c.center(b)), int(Outp.store_of(c, int(b.id)).get(R.COAL, 0)), c.op_stored(int(b.id)),
					int(b.workers), Levels.crew_max(b)]
			elif b.kind == "mine" and int(c.claim_op(b)) > 0:
				line += " m%d[%s ore%d left%d crew%d/%d]" % [int(b.id), "done" if b.done else "site", int(b.get("ore", -1)),
					c.deposit_left(int(b.get("dep", -1))), int(b.workers), Levels.crew_max(b)]
		say("Q seed=%d %s store=%d made=%d%s said=[%s]" % [seed_v, clock4(s.tick), _have(R.COAL), int(c.produced[R.COAL]), line,
			said.get("coal outpost", "")])

	# --- Wind ---

	func _power4() -> Vector2i:
		if not wind_on or gone_at < 0:
			return super._power4()
		var q := Vector2i.ZERO
		for b in pubs:
			q.x += _draw4(b.kind, Levels.lv(b))
			if b.kind == "wind_turbine" or (b.kind == "coal_generator" and int(b.get("fuel", 0)) > 0):
				q.y += Levels.power_gen(b.kind, Levels.lv(b))
		return q

	func _more_power() -> bool:
		if not wind_on or gone_at < 0:
			return super._more_power()
		return _count4("wind_turbine") < 40 and _open4("wind_turbine") < 2 and _put4("wind_turbine") == ""

	## A turbine stands where a pole already reaches.
	func _place_for(name: String, kind: String) -> Vector2i:
		if kind != "wind_turbine":
			return super._place_for(name, kind)
		var r: int = Power.reach_range(s.colony)
		for b in pubs:
			if b.kind != "power_pole" or not b.done:
				continue
			for oy in range(-r, r + 1):
				for ox in range(-r, r + 1):
					var x := posmod(int(b.x) + ox, Defs.WORLD_W)
					if s.placement_error(kind, x, int(b.y) + oy) == "":
						return Vector2i(x, int(b.y) + oy)
		return Vector2i(-1, -1)


func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return def

func _initialize() -> void:
	var sd := int(_arg("seed", "1"))
	var p := CoalPlayer.new(sd, Defs.Difficulty.CHILL)
	p.raising = clampi(int(_arg("raise", "3")), 3, 5)
	p.out_on = _arg("outpost", "0") == "1"
	p.coal_out = _arg("outcoal", "0") == "1"
	p.wind_on = _arg("wind", "0") == "1"
	var end := p.play_chain(clampf(float(_arg("days", "40")), 0.1, 200.0), clampi(int(_arg("wall", "9000")), 10, 20000))
	p._row()
	p.coal_rows()
	p.say("HASH seed=%d day=%.1f hash=%d" % [sd, float(p.s.tick) / DAY, p.s.state_hash()])
	p.say("END seed=%d %s why=%s" % [sd, end, p._why4()])
	print("TOWN3 seed=%d end=%s %s real=%ds people=%d dead=%d broke=%d stuck=%d %s ms=[%s] %s" % [sd, end, p.clock4(p.s.tick),
		Time.get_ticks_msec() / 1000, p.s.colony.population(), p.deaths, p.broke, p.stuck_n, p.levels(),
		",".join(p.ms_rows), "OK" if p.ms.has("level3") else "BAD"])
	quit(0)
