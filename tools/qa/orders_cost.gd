extends SceneTree
## Lane orders-hard, item 1: what one costly player order costs the simulation, in a big natural world (seed 4242).
## The cap in net/lockstep.gd (COST, COST_PER_TURN) is chosen from these lines:
##   ORDERCOST <case> n=<runs> first=<ms> median=<ms> worst=<ms>
## Run: godot --headless --path . -s tools/qa/orders_cost.gd   (cloud: tools/qa/cloud_orders_cost.sh)

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Trade = preload("res://sim/trade.gd")
const Transport = preload("res://sim/transport/transport.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const CA = preload("res://sim/army/commands_army.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const AD = preload("res://sim/army/army_defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Sandbox = preload("res://sim/sandbox.gd")

const SEED := 4242
const REPS := 15
const STEP := 8                 # tiles between two looks of the coarse ocean scan
const LONG := 2900              # tiles of the long route (SHIP_RANGE is 3000)

var s
var far := Vector2i.ZERO        # start of the long ocean run
var fleet := -1                 # the squad of _ships

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	s = Sim.new()
	s.new_game(SEED)
	for i in 60:
		s.step()
	var pts := _ocean()
	if pts.is_empty():
		print("ORDERCOST no ocean run found")
		quit(1)
		return
	print("ORDERCOST ocean start=%s tiles=%d" % [far, WaterRoute.length_of(s.world, pts)])
	_validate(pts)
	_ships(pts)
	_line_and_trade(pts)
	_home_from_sea()
	_people()
	_soldiers()
	_drags()
	_land_use()
	print("ORDERCOST DONE")
	quit(0)

## The longest straight west to east ocean run a ship may sail, gone back and forth until the way is about LONG tiles:
## its waypoints, [] when there is no run of 200 tiles.
func _ocean() -> Array:
	var w = s.world
	var runs: Array = []                  # [length, x, y]
	for y in range(600, Defs.WORLD_H - 600, 32):
		var run := 0
		for i in Defs.WORLD_W / STEP + 1:
			if i < Defs.WORLD_W / STEP and w.terrain_peek(i * STEP, y) == Defs.Terrain.WATER:
				run += 1
				continue
			if run * STEP >= 232:
				runs.append([run * STEP, (i - run) * STEP, y])
			run = 0
	runs.sort_custom(func(p, q): return p[0] > q[0] if p[0] != q[0] else p[2] < q[2])
	print("ORDERCOST ocean runs=%d longest=%s" % [runs.size(), runs[0] if not runs.is_empty() else []])
	for r in runs.slice(0, 400):
		var n: int = mini(int(r[0]) - 32, LONG)
		var a := Vector2i(int(r[1]) + 16, int(r[2]))
		var b := Vector2i(a.x + n, a.y)
		if WaterRoute.validate(w, [a, b], true, WaterRoute.SHIP_RANGE) != 0:
			continue
		far = a
		var out: Array = [a]
		var legs: int = maxi(1, LONG / n)
		if legs % 2 == 0:
			legs -= 1                     # it ends at the far end
		for k in legs:
			out.append(b if k % 2 == 0 else a)
		print("ORDERCOST way of %d legs, %d tiles each" % [legs, n])
		return out
	return []

func _say(name: String, us: Array) -> void:
	var o := us.duplicate()
	o.sort()
	print("ORDERCOST %s n=%d first=%.2f median=%.2f worst=%.2f" % [name, us.size(), us[0] / 1000.0, o[o.size() / 2] / 1000.0,
		o[o.size() - 1] / 1000.0])

func _time(name: String, cmd: Dictionary, reps := REPS) -> void:
	var us: Array = []
	for i in reps:
		var c := cmd.duplicate(true)
		var t := Time.get_ticks_usec()
		s._apply(c)
		us.append(Time.get_ticks_usec() - t)
	_say(name, us)
	if not s.events.is_empty():
		print("ORDERCOST   says: %s" % s.events[s.events.size() - 1])

## The same kind of order to a new far target every time, `make` = its order for (x, y); then what the next steps take.
func _spread(name: String, make: Callable) -> void:
	var h: Vector2i = s.colony.home
	var us: Array = []
	for i in 24:
		var c: Dictionary = make.call(h.x + (300 + 25 * i) * (1 if i % 2 == 0 else -1), h.y + 37 * (i % 9 - 4))
		var t := Time.get_ticks_usec()
		s._apply(c)
		us.append(Time.get_ticks_usec() - t)
	_say(name, us)
	print("ORDERCOST %s 60 steps after: %.1f (worst %.1f)" % ([name] + _steps(60)))

## `pts` with a waypoint every `every` tiles.
func _dense(pts: Array, every: int) -> Array:
	var out: Array = []
	for i in pts.size() - 1:
		var d: int = signi(pts[i + 1].x - pts[i].x)
		for x in range(pts[i].x, pts[i + 1].x, every * d):
			out.append(Vector2i(x, pts[i].y))
	out.append(pts[pts.size() - 1])
	return out

func _validate(pts: Array) -> void:
	for d in [pts, _dense(pts, 3)]:
		var us: Array = []
		for i in REPS:
			var t := Time.get_ticks_usec()
			WaterRoute.validate(s.world, d, true, WaterRoute.SHIP_RANGE)
			us.append(Time.get_ticks_usec() - t)
		_say("validate_%dpts" % d.size(), us)

func _ships(pts: Array) -> void:
	var a = s.army
	var fac: int = AD.Faction.PLAYER
	var sq: int = a.squads.create(fac)
	var u: int = a.spawn_ship("destroyer", fac, pts[0].x, pts[0].y, sq)
	var lc: int = a.spawn_ship("landing_craft", fac, pts[0].x, pts[0].y + 3, sq)
	print("ORDERCOST ships %d %d squad %d" % [u, lc, sq])
	_time("ship_order_few_pts", Commands.ship_order(0, sq, pts))
	_time("ship_order_%dpts" % _dense(pts, 3).size(), Commands.ship_order(0, sq, _dense(pts, 3)))
	# a landing far away with no waypoints: the simulation plans the way itself
	var worst := 0
	var at := Vector2i.ZERO
	var us: Array = []
	for k in 24:
		var b := _shore(far + Vector2i(120 * (k - 8), 90 * (k % 7 - 3)), 40 + 20 * (k % 5))
		if b.x < 0:
			continue
		var t := Time.get_ticks_usec()
		s._apply(Commands.unload_at(0, sq, b.x, b.y, []))
		var d := Time.get_ticks_usec() - t
		us.append(d)
		if d > worst:
			worst = d
			at = b
	if not us.is_empty():
		_say("unload_at_planned", us)
		_time("unload_at_planned_worst", Commands.unload_at(0, sq, at.x, at.y, []), 5)
	fleet = sq

## The fleet goes home without clicked waypoints, with its harbour on 24 different coasts: the simulation plans the way.
func _home_from_sea() -> void:
	var ports: Array = s.transport.ports_of(int(s.trade.pid))
	var was: Array = ports.map(func(p): return p.berth)
	var us: Array = []
	var no := {}
	var bound = s.army.sim
	s.army.sim = s                   # as Sim._apply does around a ship order: the army reads the ports through it
	for k in 24:
		var b := _shore(far + Vector2i(120 * (k - 8), 90 * (k % 7 - 3)), 40 + 20 * (k % 5))
		if b.x < 0:
			continue
		for p in ports:
			p.berth = b
		var c := Commands.return_to_base(0, fleet, [])
		var t := Time.get_ticks_usec()
		var why: String = s.army.return_to_base(fleet, [])
		us.append(Time.get_ticks_usec() - t)
		no[why] = int(no.get(why, 0)) + 1
		s._apply(c)
	if us.is_empty():
		print("ORDERCOST return_to_base: no coast found")
	else:
		_say("return_to_base_planned", us)
		print("ORDERCOST   answers: %s" % no)
	s.army.sim = bound
	for i in ports.size():
		ports[i].berth = was[i]

## A land tile with water beside it near `c` (looking outward by `r`-tile steps), or (-1, -1).
func _shore(c: Vector2i, r: int) -> Vector2i:
	for k in range(1, 40):
		for dir in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var p: Vector2i = c + dir * (r * k)
			if p.y < 10 or p.y > Defs.WORLD_H - 10 or s.world.terrain_peek(p.x, p.y) == Defs.Terrain.WATER:
				continue
			for q in range(1, r + 1):
				var e: Vector2i = p - dir * q
				if s.world.terrain_peek(e.x, e.y) == Defs.Terrain.WATER:
					return Vector2i(posmod(p.x - dir.x * (q - 1), Defs.WORLD_W), p.y - dir.y * (q - 1))
	return Vector2i(-1, -1)

func _line_and_trade(pts: Array) -> void:
	if s.transport == null:
		s.transport = Transport.new()
	var pid: int = s.trade.pid
	var a: int = s.transport.add_port(s, pid, DT.P_HARBOUR, 9001, pts[0], pts[0], 0, false)
	var b: int = s.transport.add_port(s, pid, DT.P_HARBOUR, 9002, pts[pts.size() - 1], pts[pts.size() - 1], 0, false)
	# the colony cannot pay the ship: the whole route is checked first, so the same order costs the same every time
	_time("line_few_pts", Commands.line(0, a, b, 2, [], 2, CA.pts_json(pts)))
	_time("line_%dpts" % _dense(pts, 3).size(), Commands.line(0, a, b, 2, [], 2, CA.pts_json(_dense(pts, 3))))
	var cid := -1
	for c in s.civs.civ_ids():
		if s.civs.life.civ[c].alive:
			cid = c
			break
	s.trade.met[cid] = true
	var cap: Dictionary = s.civs.sets[int(s.civs.civs[cid].capital)]
	var was := [cap.x, cap.y]
	cap.x = pts[0].x
	cap.y = pts[0].y
	_time("trade_route_few_pts", Trade.cmd_route(cid, DT.M_SHIP, b, pts, false))
	_time("trade_route_%dpts" % _dense(pts, 3).size(), Trade.cmd_route(cid, DT.M_SHIP, b, _dense(pts, 3), false))
	cap.x = was[0]
	cap.y = was[1]

## What `n` steps take in ms: [whole, worst step].
func _steps(n: int) -> Array:
	var all := 0
	var worst := 0
	for i in n:
		var t := Time.get_ticks_usec()
		s.step()
		var d := Time.get_ticks_usec() - t
		all += d
		worst = maxi(worst, d)
	return [all / 1000.0, worst / 1000.0]

func _people() -> void:
	s.colony.add_colonists(200)
	_steps(60)
	var ids: Array = []
	for a in s.colony.agents:
		ids.append(int(a.id))
	var h: Vector2i = s.colony.home
	var base := _steps(60)
	_time("order_target_%dids" % ids.size(), Commands.order(0, "target", ids, h.x + 400, h.y + 100))
	var after := _steps(60)
	print("ORDERCOST order_target 60 steps: before %.1f (worst %.1f), after %.1f (worst %.1f)" % (base + after))
	_time("order_area", Commands.order(0, "area", ids, h.x - 60, h.y - 60, h.x + 60, h.y + 60), 5)
	after = _steps(60)
	print("ORDERCOST order_area 60 steps: %.1f (worst %.1f)" % after)
	_spread("order_far_targets", func(x, y): return Commands.order(0, "target", ids, x, y))
	_time("order_stop", Commands.order(0, "stop", ids))

func _soldiers() -> void:
	var a = s.army
	var ki := 0
	for i in AD.UNITS.size():
		if int(AD.UNITS[i].get("mover", 0)) == 0:
			ki = i
			break
	var h: Vector2i = s.colony.home
	var sqs: Array = []
	for q in 10:
		var sq: int = a.squads.create(AD.Faction.PLAYER)
		for j in 6:
			a.spawn(ki, AD.Faction.PLAYER, (h.x + 6 + j) * AD.SUB + AD.SUB / 2, (h.y + 6 + q) * AD.SUB + AD.SUB / 2, sq)
		sqs.append(sq)
	var base := _steps(60)
	_time("army_order_move_60", Commands.army_order(0, sqs, "move", h.x + 600, h.y + 200))
	var after := _steps(60)
	print("ORDERCOST army_order 60 steps: before %.1f (worst %.1f), after %.1f (worst %.1f)" % (base + after))
	_time("army_order_queued_60", Commands.army_order(0, sqs, "move", h.x + 500, h.y + 200, true))
	_spread("army_order_far_targets", func(x, y): return Commands.army_order(0, sqs, "move", x, y))
	_spread("army_order_far_queued", func(x, y): return Commands.army_order(0, sqs, "move", x, y, true))

## A drag that lays everything it can: `clear` takes it up again before each run and is not timed; `count` = what lies.
func _drag(name: String, cmd: Dictionary, clear: Callable, count: Callable) -> void:
	var us: Array = []
	var laid := 0
	for i in 5:
		clear.call()
		s.events.clear()
		var n: int = count.call()
		var c := cmd.duplicate(true)
		var t := Time.get_ticks_usec()
		s._apply(c)
		us.append(Time.get_ticks_usec() - t)
		laid = int(count.call()) - n
	_say(name, us)
	print("ORDERCOST   laid %d%s" % [laid, "" if s.events.is_empty() else ", says: %s" % s.events[s.events.size() - 1]])

## Land use, in a second world, with citizens: the whole square around the town, boxes in it, a strip a map high.
func _land_use() -> void:
	Sim.citizens_new_worlds = true
	s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	s.step()
	var h: Vector2i = s.colony.home
	var land = s.colony.cit.land
	var r: int = Defs.COLONY_RADIUS
	for b in [[r, r], [32, 32], [10, 10], [5, 5], [1, 1], [r, 1], [1, r], [Defs.WORLD_W, Defs.WORLD_H]]:
		for zone in ["homes", "open"]:
			var c := {"type": "cit_zone", "tick": 0, "pid": 0, "zone": zone, "x0": h.x - b[0], "y0": h.y - b[1], "x1": h.x + b[0], "y1": h.y + b[1]}
			var full := c.duplicate()
			full.zone = "farms"
			_drag("land_%s_%dx%d" % [zone, 2 * b[0] + 1, 2 * b[1] + 1], c, func():
				land._zones = {}
				if zone == "open":
					s._apply(full.duplicate()), func(): return land._zones.size())

## A sandbox colony with a charter (every technology, stock without end) on a cleared field: nothing stops a drag early.
func _drags() -> void:
	Sandbox.enable(s, true)
	print("ORDERCOST charter: '%s'" % Sandbox.charter(s))
	s.step()
	var h: Vector2i = s.colony.home
	var x: int = h.x - 64
	for dy in range(18, 34):
		for dx in 161:
			s.world.set_tile(posmod(x + dx, Defs.WORLD_W), h.y + dy, Defs.Terrain.GRASS)
	var roads := func(): return s.colony.roads.size()
	var traps := func(): return s.defences.r_key.size()
	for n in [40, 160, 2000]:
		var y: int = h.y + 20
		_time("wall_drag_%d" % n, Commands.wall(0, x, y, x + n, y, 0), 3)
		_time("wall_remove_%d" % n, Commands.wall_remove(0, x, y, x + n, y), 3)
		y = h.y + 24
		var off := Commands.road_remove(0, x, y, x + n, y)
		_drag("road_drag_%d" % n, Commands.road(0, x, y, x + n, y), func(): s._apply(off.duplicate()), roads)
		_time("road_remove_%d" % n, off, 3)
		y = h.y + 28
		var up := Commands.trap_remove(0, x, y, x + n, y)
		_drag("trap_drag_%d" % n, Commands.trap(0, x, y, x + n, y), func(): s._apply(up.duplicate()), traps)
		_time("trap_remove_%d" % n, up, 3)
	if s.colony.econ == null:
		print("ORDERCOST district: no charter, not measured")
		return
	var z = s.colony.econ.zoning
	var side := 63                 # 64 x 64 tiles = the most one box may hold (ZONE_PAINT_MAX, DISTRICT_MAX)
	_drag("district_64x64", CE.district_paint(0, h.x, h.y, h.x + side, h.y + side, true), func(): z._district = {},
		func(): return z._district.size())
	_time("district_off_64x64", CE.district_paint(0, h.x, h.y, h.x + side, h.y + side, false), 3)
	_drag("zone_64x64", CE.zone_paint(0, h.x, h.y, h.x + side, h.y + side, DE.Z_RES), func(): z._zone = {},
		func(): return z._zone.size())
	print("ORDERCOST 60 steps after the drags: %.1f (worst %.1f)" % _steps(60))
