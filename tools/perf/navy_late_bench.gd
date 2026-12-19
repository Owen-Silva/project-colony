extends SceneTree
## Lane navy-perf (measurement only, never part of the game): where a long navy + air game's sim tick goes.
## A single-process copy of the N12 server soak's world (tools/qa/navy_soak_*.gd on lane/navy-n12): seed 424242
## (the soak's coastal pick), PLAYERS players landed at tick 0; with --navy=1 players 0 and 1 get sandbox + instant +
## the navy techs, place 2 docks, a harbour and 2 airports, open a barge line dock<->dock and a cargo-plane line
## airport<->airport (one vessel each), get a fleet (patrol boat, landing craft + 4 riders, destroyer) and 4 planes
## (fighter, bomber, air transport, scout), and players 0 and 1 get the soak's front (8 + 8 militia, 2 fighters vs
## 2 bombers, 2 + 2 warships by player 1's dock). Orders on the soak's cadence (~94 ticks per soak second): ships
## every SHIP_EVERY ticks (sail between the docks / unload / home), planes every AIR_EVERY (go, scout, patrol, strike,
## home, base), the front every FRONT_EVERY. Every command goes through Sim.enqueue with "by" (the network path).
## With --navy=0 the same players and ticks, nothing of the above (the soak's no-navy baseline).
## Per window of WIN ticks it prints one line with the avg usec per tick of every timed part (Sim.prof, Sim.prof_x,
## army.aprof: see sim/sim.gd and sim/army/army.gd) and the state hash (base and lane must print the same hashes).
##   godot --headless --path . -s tools/perf/navy_late_bench.gd -- [--navy=1] [--days=8] [--win=9000] [--tag=x]
## Lines: "NLB <tag> setup ...", "NLB <tag> win=<k> tick= day= pop= bld= rows= planes= ships= vessels= tick_us= ...
## hash=<h>", then "NLB <tag> fifth first->last ..." (medians of the first and last fifth of the windows).

const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Ships = preload("res://sim/army/ship.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")

const SEED := 424242
const AIR_OPS := ["go", "scout", "patrol", "strike", "home", "base"]
const SHIP_CLS := ["patrol_boat", "landing_craft", "destroyer"]
const PLANE_CLS := ["fighter", "bomber", "air_transport", "scout_plane"]
const WANT := {"dock": 2, "harbour": 1, "airport": 2}
const NAVY_TECH := ["boatbuilding", "seafaring", "aviation", "naval_yards", "shipbuilding_heavy", "radar_aa"]
const SHIP_EVERY := 4200
const AIR_EVERY := 2800
const FRONT_EVERY := 2800
const NAVY_PIDS := 2
const P_NAMES := ["cmd", "cre_ref", "hero", "clock", "army_blk", "colony", "rest"]
const X_NAMES := ["army", "def", "explore", "civs", "letters", "transport", "sleep"]
const A_NAMES := ["a_ord", "a_veh", "a_lists", "a_hot", "a_close", "a_warm", "a_air", "a_sq"]

var tag := "x"
var s
var ship_step := {}
var air_step := {}
var riders := {}

func _initialize() -> void:
	var navy := 1
	var days := 8
	var win := 9000
	var np := 6
	for a in OS.get_cmdline_user_args():
		var t := String(a)
		if t.begins_with("--navy="): navy = int(t.substr(7))
		elif t.begins_with("--days="): days = int(t.substr(7))
		elif t.begins_with("--win="): win = int(t.substr(6))
		elif t.begins_with("--players="): np = int(t.substr(10))
		elif t.begins_with("--tag="): tag = t.substr(6)
	var t0 := Time.get_ticks_msec()
	s = Sim.new()
	s.new_game(SEED, -1, -1, Sim.GEN_GAME)
	for i in np - 1:
		if s.add_player("P%d" % (i + 1), "Free Folk", (i + 1) % 6) == null:
			print("NLB %s no landing for player %d" % [tag, i + 1])
	if navy == 1:
		_navy_setup()
	print("NLB %s setup navy=%d players=%d ports=%s rows=%d setup_ms=%d tick=%d" % [tag, navy, s.players.size(),
		str(_port_counts()), int(s.army.live) if s.army != null else 0, Time.get_ticks_msec() - t0, int(s.tick)])
	var total: int = days * Defs.DAY_TICKS
	var nwin: int = total / win
	var rows: Array = []   # per window: [tick_us, p.., x.., a..]
	Sim.prof_on = true
	var acc := PackedInt64Array()
	acc.resize(1 + P_NAMES.size() + X_NAMES.size() + A_NAMES.size())
	for w in nwin:
		acc.fill(0)
		var worst := 0
		if s.army != null:
			s.army.profile = true
			s.army.aprof.fill(0)
		for k in win:
			if navy == 1:
				_orders()
			var u := Time.get_ticks_usec()
			s.step()
			var dt := Time.get_ticks_usec() - u
			acc[0] += dt
			worst = maxi(worst, dt)
			for i in P_NAMES.size():
				acc[1 + i] += Sim.prof[i]
			for i in X_NAMES.size():
				acc[1 + P_NAMES.size() + i] += Sim.prof_x[i]
		if s.army != null:
			for i in A_NAMES.size():
				acc[1 + P_NAMES.size() + X_NAMES.size() + i] = s.army.aprof[i]
		var avg := PackedInt64Array()
		for v in acc:
			avg.append(v / win)
		rows.append(avg)
		var names: Array = ["tick_us"] + P_NAMES + X_NAMES + A_NAMES
		var parts := ""
		for i in names.size():
			parts += " %s=%d" % [names[i], avg[i]]
		print("NLB %s win=%d tick=%d day=%.2f pop=%d bld=%d rows=%d planes=%d ships=%d vessels=%d worst_us=%d%s hash=%d" % [
			tag, w, int(s.tick), float(s.tick) / Defs.DAY_TICKS, _pop(), _bld(), int(s.army.live) if s.army != null else 0,
			_count_mover(AD.Mover.FLY), _count_mover(AD.Mover.SHIP), s.transport.vessels.size() if s.transport != null else 0,
			worst, parts, int(s.state_hash())])
	Sim.prof_on = false
	var f := maxi(1, nwin / 5)
	var names2: Array = ["tick_us"] + P_NAMES + X_NAMES + A_NAMES
	var line := ""
	for i in names2.size():
		var a: Array = []
		var b: Array = []
		for k in f:
			a.append(int(rows[k][i]))
			b.append(int(rows[nwin - 1 - k][i]))
		a.sort()
		b.sort()
		line += " %s=%d->%d" % [names2[i], a[a.size() / 2], b[b.size() / 2]]
	print("NLB %s fifth first->last%s final_hash=%d" % [tag, line, int(s.state_hash())])
	if s.army != null and "rprof" in s.army and s.army.rprof.size() == 70:
		var tot := nwin * win
		var tn := ["pick", "order_goal", "slot_goal", "og_slot", "ship_sail", "ship_step", "step", "dry_goal", "s_wp", "s_wpmove", "s_vmove", "s_request"]
		for k in tn.size():
			if s.army.tcnt[k] > 0:
				print("NLB %s part=%s us_per_ktick=%d calls_per_tick=%.3f ns_per_call=%d" % [tag, tn[k], s.army.tprof[k] * 1000 / tot,
					float(s.army.tcnt[k]) / tot, s.army.tprof[k] * 1000 / s.army.tcnt[k]])
		for k in 70:
			if s.army.rcnt[k] > 0:
				print("NLB %s hotrow mover=%d state=%s think=%d us_per_ktick=%d rows_per_tick=%.2f ns_per_row=%d" % [tag, k / 14,
					AD.STATE_NAMES[(k / 2) % 7], k % 2, s.army.rprof[k] * 1000 / tot, float(s.army.rcnt[k]) / tot,
					s.army.rprof[k] * 1000 / s.army.rcnt[k]])
	if s.army != null and "dgc" in s.army:
		var g: Array = s.army.dgc
		print("NLB %s dry_goal hit=%d found=%d miss_land=%d miss_noland=%d sum_r_found=%d stamp_changed=%d" % [tag, g[0], g[1], g[2], g[3], g[4], g[5]])
	quit(0)

# --- setup -------------------------------------------------------------------------------------------------------

func _cmd(cmd: Dictionary, by: int) -> void:
	cmd["tick"] = s.tick
	if by >= 0:
		cmd["by"] = by
	s.enqueue(cmd)

func _steps(n: int) -> void:
	for i in n:
		s.step()

func _navy_setup() -> void:
	for pid in NAVY_PIDS:
		_cmd(Commands.cheat(0, "sandbox", ["on"], pid), -1)
		_cmd(Commands.cheat(0, "instant", ["on"], pid), -1)
		for id in NAVY_TECH:
			_cmd(Commands.cheat(0, "unlock_tech", [id], pid), -1)
	_steps(30)
	for round in 3:
		for pid in NAVY_PIDS:
			_place_ports(pid)
		_steps(60)
	for pid in NAVY_PIDS:
		var ports := _ports(pid)
		var docks: Array = ports[DT.P_DOCK] + ports[DT.P_HARBOUR]
		if docks.size() >= 2:
			var a: Dictionary = docks[0]
			var b: Dictionary = docks[1]
			var p = WaterRoute.plan(s.world, a.berth, b.berth, false, int(DT.VESSELS[DT.V_BARGE].range))
			if p.done and p.result.size() >= 2:
				_cmd(Commands.line(0, int(a.id), int(b.id), DT.V_BARGE, [], 2, CA.pts_json(p.result), 1), pid)
			else:
				print("NLB %s pid %d barge route not found: %s" % [tag, pid, str(p.reason)])
		if ports[DT.P_AIRPORT].size() >= 2:
			_cmd(Commands.line(0, int(ports[DT.P_AIRPORT][0].id), int(ports[DT.P_AIRPORT][1].id), DT.V_CARGO_PLANE, [], 2, [], 1), pid)
	_steps(30)
	if s.transport != null:
		for pid in NAVY_PIDS:
			for l in s.transport.lines_of(pid):
				_cmd(Commands.vessel(0, int(l.id)), pid)
	_steps(30)
	for pid in NAVY_PIDS:
		var ports := _ports(pid)
		if not ports[DT.P_DOCK].is_empty() and not ports[DT.P_AIRPORT].is_empty():
			_spawn_fleet(pid, ports)
	_spawn_front()
	_steps(30)

func _port_counts() -> Array:
	var out: Array = []
	for pid in NAVY_PIDS:
		var p := _ports(pid)
		out.append([p[DT.P_DOCK].size(), p[DT.P_HARBOUR].size(), p[DT.P_AIRPORT].size()])
	return out

func _ports(pid: int) -> Dictionary:
	var out := {DT.P_DOCK: [], DT.P_HARBOUR: [], DT.P_AIRPORT: []}
	if s.transport == null:
		return out
	for p in s.transport.ports_of(pid):
		if out.has(int(p.kind)):
			out[int(p.kind)].append(p)
	return out

func _place_ports(me: int) -> void:
	var ports := _ports(me)
	var have := {"dock": ports[DT.P_DOCK].size(), "harbour": ports[DT.P_HARBOUR].size(), "airport": ports[DT.P_AIRPORT].size()}
	var avoid: Array = []
	for k in ports:
		for p in ports[k]:
			avoid.append(p.land)
	var home: Vector2i = s.players[me].colony.home
	for kind in ["dock", "airport", "harbour", "dock", "airport"]:
		if int(have[kind]) >= int(WANT[kind]):
			continue
		var got := Vector2i(-1, -1)
		for d in range(2, 34):
			for dy in range(-d, d + 1):
				for dx in range(-d, d + 1):
					if maxi(absi(dx), absi(dy)) != d or (dx + dy) % 2 != 0:
						continue
					var x := posmod(home.x + dx, Defs.WORLD_W)
					var y := home.y + dy
					var near := false
					for a in avoid:
						if Defs.tile_dist(a, Vector2i(x, y)) < 10:
							near = true
							break
					if near:
						continue
					if s.placement_error_for(kind, x, y, me) == "":
						got = Vector2i(x, y)
						break
				if got.x >= 0:
					break
			if got.x >= 0:
				break
		if got.x >= 0:
			_cmd(Commands.place(0, kind, got.x, got.y), me)
			avoid.append(got)
			have[kind] = int(have[kind]) + 1

func _spawn_fleet(pid: int, ports: Dictionary) -> void:
	var fac := AD.player_faction(pid)
	var los = s.army.los
	var berth: Vector2i = ports[DT.P_DOCK][0].berth
	for i in SHIP_CLS.size():
		var w: Vector2i = Ships.find_water(los, berth.x + i * 2, berth.y, 10)
		if w.x < 0:
			continue
		_cmd(CA.army_spawn(0, SHIP_CLS[i], fac, w.x, w.y, 1, -2), -1)
		if SHIP_CLS[i] == "landing_craft":
			var sh := _beach(los, w)
			if sh.x >= 0 and Defs.tile_dist(sh, w) <= 2:
				_cmd(CA.army_spawn(0, "militia", fac, sh.x, sh.y, 4, -2), -1)
	var land: Vector2i = ports[DT.P_AIRPORT][0].land
	for i in PLANE_CLS.size():
		_cmd(CA.army_spawn(0, PLANE_CLS[i], fac, land.x + i, land.y, 1, -2), -1)

func _spawn_front() -> void:
	if s.players.size() < 2:
		return
	var los = s.army.los
	var h: Vector2i = s.players[1].colony.home
	var f := _land_near(los, h + Vector2i(7, 5))
	var g := _land_near(los, f + Vector2i(3, 0))
	var f0 := AD.player_faction(0)
	var f1 := AD.player_faction(1)
	if f.x >= 0 and g.x >= 0:
		_cmd(CA.army_spawn(0, "militia", f0, f.x, f.y, 8, -2), -1)
		_cmd(CA.army_spawn(0, "militia", f1, g.x, g.y, 8, -2), -1)
		_cmd(CA.army_spawn(0, "fighter", f0, f.x, f.y + 3, 2, -2), -1)
		_cmd(CA.army_spawn(0, "bomber", f1, g.x, g.y + 3, 2, -2), -1)
	var ports := _ports(1)
	if not ports[DT.P_DOCK].is_empty():
		var b: Vector2i = ports[DT.P_DOCK][0].berth
		var w0: Vector2i = Ships.find_water(los, b.x + 3, b.y, 10)
		var w1: Vector2i = Ships.find_water(los, b.x + 5, b.y, 10)
		if w0.x >= 0 and w1.x >= 0:
			for k in ["destroyer", "patrol_boat"]:
				_cmd(CA.army_spawn(0, k, f0, w0.x, w0.y, 1, -2), -1)
				_cmd(CA.army_spawn(0, k, f1, w1.x, w1.y, 1, -2), -1)

static func _land_near(los, p: Vector2i) -> Vector2i:
	for r in range(0, 12):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var x := posmod(p.x + dx, Defs.WORLD_W)
				var y := p.y + dy
				if los.tile(x, y) != Defs.Terrain.WATER and los.walkable(x, y, 0):
					return Vector2i(x, y)
	return Vector2i(-1, -1)

static func _beach(los, p: Vector2i) -> Vector2i:
	for r in range(1, 10):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var x := posmod(p.x + dx, Defs.WORLD_W)
				var y := p.y + dy
				if los.tile(x, y) == Defs.Terrain.WATER or not los.walkable(x, y, 0):
					continue
				for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					if Ships.sail_ok(los, x + o.x, y + o.y):
						return Vector2i(x, y)
	return Vector2i(-1, -1)

# --- orders (the soak driver's, on a tick cadence) ----------------------------------------------------------------

func _orders() -> void:
	var t: int = s.tick
	for me in NAVY_PIDS:
		if t % SHIP_EVERY == me * 97:
			_ship_orders(me)
		if t % AIR_EVERY == 1000 + me * 97:
			_air_orders(me)
		if t % FRONT_EVERY == 2000 + me * 97:
			_front_orders(me)

func _squads(me: int) -> Dictionary:
	var a = s.army
	var fac := AD.player_faction(me)
	var out := {"ship": [], "plane": [], "land": []}
	var seen_sq := {}
	for u in a.n:
		var st: int = a.state[u]
		if st == AD.St.FREE or st == AD.St.DOWNED or a.faction[u] != fac:
			continue
		var sq: int = a.squad[u]
		if sq < 0 or seen_sq.has(sq):
			continue
		seen_sq[sq] = true
		var t := Vector2i(a.x[u] >> 8, a.y[u] >> 8)
		var m: int = a.mover[u]
		if m == AD.Mover.SHIP:
			out.ship.append([sq, String(AD.UNITS[a.kind[u]].id) == "landing_craft", t])
		elif m == AD.Mover.FLY:
			out.plane.append([sq, t])
		else:
			out.land.append([sq, t])
	return out

func _ship_orders(me: int) -> void:
	var ports := _ports(me)
	var docks: Array = ports[DT.P_DOCK] + ports[DT.P_HARBOUR]
	if docks.is_empty() or s.army == null:
		return
	var step: int = int(ship_step.get(me, 0))
	ship_step[me] = step + 1
	var los = s.army.los
	var sqs: Dictionary = _squads(me)
	var planned := false
	for it in sqs.ship:
		var sq := int(it[0])
		var lc := bool(it[1])
		var at: Vector2i = it[2]
		var phase := (step + sq) % (3 if lc else 2)
		if lc and phase == 0:
			var near: Array = []
			for l in sqs.land:
				if Defs.tile_dist(l[1], at) <= 2:
					near.append(int(l[0]))
			if not near.is_empty():
				riders[sq] = near
			_cmd(CA.ship_board(0, sq), me)
			continue
		if phase == (2 if lc else 1):
			_cmd(CA.return_to_base(0, sq, []), me)
			if lc and riders.has(sq):
				var hb := _beach(los, docks[0].berth)
				if hb.x >= 0:
					_cmd(Commands.army_order(0, riders[sq], "move", hb.x, hb.y), me)
			continue
		var dst: Dictionary = docks[(step / 2 + sq) % docks.size()]
		if lc:
			var beach := _beach(los, dst.berth)
			if beach.x >= 0:
				_cmd(CA.unload_at(0, sq, beach.x, beach.y, []), me)
			continue
		var w: Vector2i = Ships.find_water(los, dst.berth.x + 2, dst.berth.y + 2, 10)
		if w.x < 0 or planned or Defs.tile_dist(w, at) < 4:
			continue
		planned = true   # one planner per round, as the soak
		var p = WaterRoute.plan(s.world, at, w, true, WaterRoute.SHIP_RANGE)
		if p.done and p.result.size() >= 2:
			_cmd(CA.ship_order(0, sq, p.result), me)

func _air_orders(me: int) -> void:
	if s.army == null:
		return
	var sqs: Dictionary = _squads(me)
	if sqs.plane.is_empty():
		return
	var step: int = int(air_step.get(me, 0))
	air_step[me] = step + 1
	var ports := _ports(me)
	var op: String = AIR_OPS[step % AIR_OPS.size()]
	var other := 1 - me
	var tgt: Vector2i = s.players[other].colony.home if other < s.players.size() else s.players[me].colony.home + Vector2i(20, 0)
	if op == "base" and not ports[DT.P_AIRPORT].is_empty():
		tgt = ports[DT.P_AIRPORT][step / AIR_OPS.size() % ports[DT.P_AIRPORT].size()].berth
	for it in sqs.plane:
		var sq := int(it[0])
		if op == "home":
			_cmd(CA.air_order(0, sq, op), me)
		else:
			_cmd(CA.air_order(0, sq, op, tgt.x, tgt.y), me)

func _front_orders(me: int) -> void:
	if s.players.size() < 2 or s.army == null:
		return
	var mine: Dictionary = _squads(me)
	var theirs: Dictionary = _squads(1 - me)
	var land: Array = []
	for it in mine.land:
		land.append(int(it[0]))
	if not land.is_empty() and not theirs.land.is_empty():
		var tgt := _nearest(mine.land[0][1], theirs.land)
		_cmd(Commands.army_order(0, land, "engage", tgt.x, tgt.y), me)
	if not theirs.ship.is_empty():
		for it in mine.ship:
			if not bool(it[1]):
				var ftgt := _nearest(it[2], theirs.ship)
				if Defs.tile_dist(ftgt, it[2]) <= 12 and Defs.tile_dist(ftgt, it[2]) >= 2:
					_cmd(CA.ship_order(0, int(it[0]), [it[2], ftgt]), me)

static func _nearest(from: Vector2i, items: Array) -> Vector2i:
	var best := Vector2i(-1, -1)
	var bd := 1 << 30
	for it in items:
		var t: Vector2i = it[it.size() - 1]
		var d: int = Defs.tile_dist(from, t)
		if d < bd:
			bd = d
			best = t
	return best

# --- counts -------------------------------------------------------------------------------------------------------

func _pop() -> int:
	var n := 0
	for p in s.players:
		n += int(p.colony.population())
	return n

func _bld() -> int:
	var n := 0
	for p in s.players:
		n += int(p.colony.buildings.size())
	return n

func _count_mover(m: int) -> int:
	var a = s.army
	if a == null:
		return 0
	var n := 0
	for u in a.n:
		if a.state[u] != AD.St.FREE and a.mover[u] == m:
			n += 1
	return n
