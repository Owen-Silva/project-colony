extends SceneTree
## Lane v023-k: generates the transport lockstep fixture (recorder schema of tools/lockstep_record.gd, so
## tools/lockstep_replay.gd and tools/cloud_lockstep_xplat.sh replay it). A scripted bot reads the world and sends
## commands the way lockstep peers do: each command is stamped with the tick it lands on, recorded as [tick, cmd] and
## enqueued with enqueue_net before step().
##
## Pass 1 (probe, per seed): town start; the host unlocks boatbuilding / seafaring / aviation and gives the line costs
## + plane fuel; player 0 places two harbours joined by a ship route (WaterRoute.plan) and two airports; player 1 joins
## (SYS player_join), gets sandbox + instant + the transport tech (host cheats with pid 1) and places a harbour reachable
## by ship from player 0's first harbour, and an airport; player 0 opens a ship line (2 ships) and a cargo-plane line,
## then sends player 1 a ship letter with a logs gift and a plane letter with a wool gift. A step that cannot be done on
## the seed drops the seed. The probing (placement checks, route planning) only reads the world.
## No natural seed tried so far (1-30, town and cit_town) joins the two colonies by water: landings are 300-600 tiles
## apart and harbours must sit within COLONY_RADIUS of home. Then player 1 still gets a harbour and the ship letter is
## still sent on the straight line between the two berths; the sim refuses it (the refusal is recorded and replayed) and
## the doc says "ship_letter": "refused: ...". A seed where the letter is delivered scores higher and wins.
## Pass 2 (clean): a fresh Sim replays the recorded stream exactly as tools/lockstep_replay.gd does (JSON round-tripped
## commands, events cleared every 64 ticks), records hashes + per-part hashes every `every` ticks and the facts (ports,
## lines, vessels under way, freight, fuel burned, letters by mode and state, migrant ships, "arrived by ship" events).
## Migrant groups come by ship on their own (families -> Transport.migrant_ship): no command forces one, so the seed
## search prefers a seed where one landed and says so in "facts".
##   godot --headless --path . -s tools/transport_xplat_fixture.gd -- [--seeds=11,3,14 --start=town|cit_town
##       --ticks=72000 --every=1800 --full=3 --out=path(.json|.json.gz)]
##   -> tools/fixtures/lockstep_xplat_transport.json (cloud: write to xplat_out/, copy into tools/fixtures/ to commit)

const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const TLines = preload("res://sim/transport/lines.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const Player = preload("res://sim/player.gd")
const R = preload("res://tools/lockstep_replay.gd")

const T_JOIN := 300
const T_END := 400
const MAX_ROUTES := 48     # ship routes planned per search
const P1_ROUTES := 120     # ship routes planned from the first harbour to player 1's harbour spots
const PER_SPOT := 6        # of them from one first-harbour spot
const PAIR_MIN := 24       # tiles between player 0's two harbour berths
const PAIR_SPOTS := 400    # harbour spots (sea first, nearest first) paired for player 0
const P1_NAME := "Sam"
const SHIP_GIFT := ["logs", 30]
const PLANE_GIFT := ["wool", 20]

var s
var rec: Array = []
var start := "town"
var fail := ""
var plan_reason := 0   # WaterRoute R_* of the last failed _plan
var lay := {}          # pass-1 layout: h1, h2, a1, a2 (Vector2i top-left), ship pts, letter pts

func _initialize() -> void:
	# A recording starts in a world with the shared clock and the old storms, whatever a new world of the game starts with.
	Sim.sun_new_worlds = false
	Sim.weather_new_worlds = false
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	start = String(args.get("start", "town"))
	var ticks := int(args.get("ticks", "72000"))
	var every := int(args.get("every", "1800"))
	var full := int(args.get("full", "3"))
	var out := String(args.get("out", "res://tools/fixtures/lockstep_xplat_transport.json"))
	var seeds: Array = []
	for t in String(args.get("seeds", "11,3,14,5,7,21,2,9,13,17,4,8,1,6,10,12,15,16,18,19,20,22,23,24,25,26,27,28,29,30")).split(","):
		seeds.append(int(t))
	var best := {}
	var best_sc := -1
	var runs := 0
	for sd in seeds:
		if runs >= full:
			break
		rec = []
		lay = {}
		fail = ""
		var t0 := Time.get_ticks_msec()
		if not _probe(int(sd)):
			print("GEN seed=%d start=%s dropped at tick %d: %s (%d ms)" % [sd, start, s.tick, fail, Time.get_ticks_msec() - t0])
			continue
		print("GEN seed=%d probe ok cmds=%d layout=%s (%d ms)" % [sd, rec.size(), _lay_line(), Time.get_ticks_msec() - t0])
		runs += 1
		var run := _clean(int(sd), ticks, every)
		var f: Dictionary = run["facts"]
		var core := _core_ok(f)
		print("GEN seed=%d facts %s core=%s migrants=%s (%d ms)" % [sd, JSON.stringify(f), str(core),
			str(int(f.ship_landings) > 0), Time.get_ticks_msec() - t0])
		if not core:
			continue
		var doc := _doc(int(sd), ticks, every, run)
		var sc := _score(f)
		if best.is_empty() or sc > best_sc:
			best = doc
			best_sc = sc
		if sc == 3:
			break
	if best.is_empty():
		print("GEN FAILED: no seed covered ports + lines + plane letter + ship letter (delivered, or refused with no shared water)")
		quit(1)
		return
	print("GEN chosen seed=%d score=%d ship_letter=%s migrants_by_ship=%s end=%s" % [int(best["seed"]), best_sc,
		String(best["ship_letter"]), str(int(best["facts"].ship_landings) > 0), JSON.stringify(best["end"])])
	quit(0 if _write(out, best) else 1)

# --- pass 1: probe ----------------------------------------------------------------------------------------------------

func _new_sim(sd: int):
	var q
	if start == "cit_town":
		q = R.cit_town_start(sd)
	else:
		q = Sim.new()
		q.new_game(sd)
	if start == "town":
		Sandbox.setup_new(q, "town", true)
	return q

func _send(cmd: Dictionary, by: int) -> void:
	cmd["tick"] = s.tick
	cmd["by"] = by
	rec.append([s.tick, cmd.duplicate(true)])
	s.enqueue_net(cmd)

func _probe(sd: int) -> bool:
	s = _new_sim(sd)
	while s.tick < T_END:
		_act(s.tick)
		if fail != "":
			return false
		s.step()
		if s.tick % 64 == 0:
			s.events.clear()
			s.event_to.clear()
			Pathfind.fail_log.clear()
	return _check_end()

func _act(t: int) -> void:
	if t == 0:
		for id in ["boatbuilding", "seafaring", "aviation"]:
			_send(Commands.cheat(0, "unlock_tech", [id]), -1)
		for g in [["planks", 300], ["iron", 100], ["cloth", 60], ["steel", 60], ["parts", 40], ["engine", 4],
				["fuel", 100], ["logs", 80], ["wool", 40]]:
			_send(Commands.cheat(0, "give", [g[0], g[1]]), -1)
	elif t == 2:
		if not _pick_pair():
			return
		_send(Commands.place(0, "harbour", lay.h1.x, lay.h1.y), 0)
	elif t == 3:
		var h1 := _port(0, DT.P_HARBOUR)
		if h1.is_empty():
			fail = "harbour 1 did not become a port"
			return
		if h1.berth != lay.h1b:
			var pts := _plan(h1.berth, lay.h2b, true)
			if pts.is_empty() or TLines.check_route(s.world, _water(), DT.V_SHIP, pts) != TLines.R_OK:
				fail = "harbour 1 berth moved to %s and no route from it" % str(h1.berth)
				return
			lay["ship"] = pts
		var e: String = s.placement_error_for("harbour", lay.h2.x, lay.h2.y, 0)
		if e != "":
			fail = "second harbour no longer fits: " + e
			return
		_send(Commands.place(0, "harbour", lay.h2.x, lay.h2.y), 0)
	elif t == 4 or t == 5:
		var home: Vector2i = s.players[0].colony.home
		var from: Vector2i = home if t == 4 else lay["a1"]
		var spot := _runway(0, from, 12 if t == 4 else 30)
		if spot.x < 0:
			fail = "no airport spot for player 0"
			return
		lay["a1" if t == 4 else "a2"] = spot
		_send(Commands.place(0, "airport", spot.x, spot.y), 0)
	elif t == 6:
		var n_h := 0
		var n_a := 0
		for p in s.transport.ports_of(0):
			n_h += 1 if int(p.kind) == DT.P_HARBOUR else 0
			n_a += 1 if int(p.kind) == DT.P_AIRPORT else 0
		if n_h != 2 or n_a != 2:
			fail = "player 0 ports harbours=%d airports=%d" % [n_h, n_a]
	elif t == T_JOIN:
		_send(Commands.player_join(0, 1, P1_NAME, "Free Folk", 1), -1)
	elif t == T_JOIN + 1:
		if s.players.size() != 2:
			fail = "player 1 did not join"
			return
		_send(Commands.cheat(0, "sandbox", ["on"], 1), -1)
		_send(Commands.cheat(0, "instant", ["on"], 1), -1)
		for id in ["boatbuilding", "seafaring", "aviation"]:
			_send(Commands.cheat(0, "unlock_tech", [id], 1), -1)
	elif t == T_JOIN + 3:
		var h1 := _port(0, DT.P_HARBOUR)       # a ship letter leaves from the sender's first harbour (transport._letter)
		var spots := _spots(1)
		var hb: Vector2i = h1.berth
		spots.sort_custom(func(u, v): return Vessel.leg_len(u[1], hb) < Vessel.leg_len(v[1], hb))
		var seen := {}
		var tries := 0
		var why := {}
		for sp in spots:
			if seen.has(sp[1]) or tries >= P1_ROUTES:
				continue
			seen[sp[1]] = true
			tries += 1
			var pts := _plan(h1.berth, sp[1], true)
			if pts.is_empty():
				why["plan%d" % plan_reason] = int(why.get("plan%d" % plan_reason, 0)) + 1
				continue
			var rc := TLines.check_route(s.world, _water(), DT.V_SHIP, pts)
			if rc != TLines.R_OK:
				why["check%d" % rc] = int(why.get("check%d" % rc, 0)) + 1
				continue
			lay["p1h"] = sp[0]
			lay["letter"] = pts
			_send(Commands.place(0, "harbour", sp[0].x, sp[0].y), 1)
			return
		# No water joins the two colonies on this seed (landings are 300-600 tiles apart, harbours sit within
		# COLONY_RADIUS of home): player 1 still gets a harbour (the spot nearest player 0's berth) and player 0 still
		# sends the ship letter at T_JOIN + 20, which the sim refuses (a recorded refusal, the same on every OS).
		var h0: Vector2i = s.players[0].colony.home
		var hm: Vector2i = s.players[1].colony.home
		lay["no_sea"] = ("no player 1 harbour reachable by ship from player 0's first harbour (%d spots, %d routes " \
			+ "tried, why %s; homes %s %s apart %d, aim %s, first berth %s body %d)") % [spots.size(), tries,
			JSON.stringify(why), str(h0), str(hm), Vessel.leg_len(h0, hm), str(lay.get("aim", Vector2i(-1, -1))), str(hb),
			WaterRoute.component_of(s.world, hb)]
		print("GEN note: " + String(lay.no_sea))
		if spots.is_empty():
			fail = "no harbour spot for player 1"
			return
		lay["p1h"] = spots[0][0]
		lay["letter"] = [hb, spots[0][1]]
		_send(Commands.place(0, "harbour", spots[0][0].x, spots[0][0].y), 1)
	elif t == T_JOIN + 4:
		var spot := _runway(1, s.players[1].colony.home, 12)
		if spot.x < 0:
			fail = "no airport spot for player 1"
			return
		lay["p1a"] = spot
		_send(Commands.place(0, "airport", spot.x, spot.y), 1)
	elif t == T_JOIN + 10:
		var h1 := _port(0, DT.P_HARBOUR)
		var h2 := _port(0, DT.P_HARBOUR, 1)
		var pts: Array = lay["ship"]
		_send(Commands.line(0, int(h1.id), int(h2.id), DT.V_SHIP, [Defs.res_index("logs"), Defs.res_index("stone"),
			Defs.res_index("food")], 2, _wire(pts), 2), 0)
	elif t == T_JOIN + 11:
		var a1 := _port(0, DT.P_AIRPORT)
		var a2 := _port(0, DT.P_AIRPORT, 1)
		_send(Commands.line(0, int(a1.id), int(a2.id), DT.V_CARGO_PLANE, [Defs.res_index("wool"),
			Defs.res_index("bread")], 2, [], 1), 0)
	elif t == T_JOIN + 12:
		if s.transport.lines_of(0).size() != 2:
			fail = "lines open=%d (reason %d)" % [s.transport.lines_of(0).size(), int(s.transport.last_reason)]
	elif t == T_JOIN + 20:
		var pts: Array = lay["letter"]
		if lay.has("no_sea"):   # the two first harbours' real berths, on waters that do not join
			if _port(1, DT.P_HARBOUR).is_empty():
				fail = "player 1 harbour did not become a port"
				return
			pts = [_port(0, DT.P_HARBOUR).berth, _port(1, DT.P_HARBOUR).berth]
			lay["letter"] = pts
		var rc: int = s.transport.ship_letter_ok(s, 0, 1, DT.M_SHIP, int(SHIP_GIFT[1]), pts)
		if lay.has("no_sea"):
			lay["ship_refused"] = rc
			if rc == TLines.R_OK:
				fail = "ship letter between unjoined waters was not refused"
				return
		elif rc != TLines.R_OK:
			fail = "ship letter refused (reason %d)" % rc
			return
		_send(Commands.letter(0, 1, "Logs by sea, for your new harbour.", SHIP_GIFT[0], SHIP_GIFT[1], "", DT.M_SHIP,
			_wire(pts)), 0)
	elif t == T_JOIN + 30:
		var rc: int = s.transport.ship_letter_ok(s, 0, 1, DT.M_PLANE, int(PLANE_GIFT[1]), [])
		if rc != TLines.R_OK:
			fail = "plane letter refused (reason %d)" % rc
			return
		_send(Commands.letter(0, 1, "Wool by air.", PLANE_GIFT[0], PLANE_GIFT[1], "", DT.M_PLANE), 0)

func _wire(pts: Array) -> Array:
	var o: Array = []
	for q in pts:
		o.append([int(q.x), int(q.y)])
	return o

func _check_end() -> bool:
	if s.letters == null:
		fail = "no letters"
		return false
	var modes := {}
	for l in s.letters.letters:
		modes[int(l.get("mode", 0))] = true
	if (not modes.has(DT.M_SHIP) and not lay.has("no_sea")) or not modes.has(DT.M_PLANE):
		fail = "letters sent by mode %s" % str(modes.keys())
		return false
	return true

## The n-th (by id) port of player pid of kind k, {} when none.
func _port(pid: int, k: int, nth := 0) -> Dictionary:
	var i := 0
	if s.transport == null:
		return {}
	for p in s.transport.ports_of(pid):
		if int(p.kind) == k:
			if i == nth:
				return p
			i += 1
	return {}

## Player 0's two harbours: a pair of harbour spots on one water body, at least PAIR_MIN tiles apart, joined by a
## ship route that passes the sim's check. Sets lay.h1/h1b/h2/h2b/ship; false (and fail) when none is found.
func _pick_pair() -> bool:
	var spots := _spots(0).slice(0, PAIR_SPOTS)
	# player 1 lands where Player.pick_landing says (it reads players, world, civs and seed only); the ship letter
	# leaves from player 0's first harbour, so try first-harbour spots on the sea facing that landing first
	var aim: Vector2i = Player.pick_landing(s, 1)
	lay["aim"] = aim
	var firsts := spots.duplicate()
	if aim.x >= 0:
		firsts.sort_custom(func(u, v):
			var bu := 0 if int(u[2]) == WaterRoute.BIG_BODY else 1
			var bv := 0 if int(v[2]) == WaterRoute.BIG_BODY else 1
			if bu != bv:
				return bu < bv
			return Vessel.leg_len(u[1], aim) < Vessel.leg_len(v[1], aim))
	var tries := 0
	var seen := {}
	for a in firsts:
		var per := 0
		for b in spots:
			if tries >= MAX_ROUTES or per >= PER_SPOT:
				break
			if int(b[2]) != int(a[2]) or Vessel.leg_len(a[1], b[1]) < PAIR_MIN:
				continue
			if absi(Defs.wrap_dx(b[0].x, a[0].x)) < 6 and absi(b[0].y - a[0].y) < 6:
				continue
			var key := "%s|%s" % [str(a[1]), str(b[1])]
			if seen.has(key):
				continue
			seen[key] = true
			tries += 1
			per += 1
			var pts := _plan(a[1], b[1], true)
			if pts.is_empty() or TLines.check_route(s.world, _water(), DT.V_SHIP, pts) != TLines.R_OK:
				continue
			lay["h1"] = a[0]
			lay["h1b"] = a[1]
			lay["h2"] = b[0]
			lay["h2b"] = b[1]
			lay["ship"] = pts
			return true
	fail = "no two harbours on one water joined by a ship route (%d spots, %d routes tried)" % [spots.size(), tries]
	return false

## Every harbour spot of player pid within building reach of its home: [[top-left, berth, water body], ...], spots
## on a big body (the sea) first, nearest first within each group.
func _spots(pid: int) -> Array:
	var all := _harbour_spots(pid, s.players[pid].colony.home, Defs.COLONY_RADIUS + 4, 1 << 20, Vector2i(-1, -1))
	var big: Array = []
	var small: Array = []
	for sp in all:
		var b: int = WaterRoute.component_of(s.world, sp[1])
		sp.append(b)
		if b == WaterRoute.BIG_BODY:
			big.append(sp)
		else:
			small.append(sp)
	return big + small

## The water validator the sim checks routes with; before the first port exists there is no Transport yet, so the
## same script it would load.
func _water():
	return s.transport.water if s.transport != null else WaterRoute

func _plan(a: Vector2i, b: Vector2i, deep: bool) -> Array:
	var vd := DT.vdef(DT.V_SHIP if deep else DT.V_BARGE)
	var p = WaterRoute.plan(s.world, a, b, deep, int(vd.get("range", 3000)))
	if not p.done or p.result.size() < 2:
		plan_reason = int(p.reason)
		return []
	return p.result

## Up to `want` harbour spots of player pid, nearest `center` first: [[top-left, berth], ...]. `away` (x >= 0): skip
## spots whose berth is the same tile.
func _harbour_spots(pid: int, center: Vector2i, rmax: int, want: int, away: Vector2i, rmin := 3) -> Array:
	var out: Array = []
	var c = s.players[pid].colony
	var sz: Vector2i = Defs.bdef("harbour").size
	for r in range(rmin, rmax + 1):
		for p in _ring(center, r):
			if not _near_water(p, sz):
				continue
			if s.placement_error_for("harbour", p.x, p.y, pid) != "":
				continue
			var ts: Dictionary = c.transport_site("harbour", p.x, p.y)
			if String(ts.e) != "" or ts.berth == away:
				continue
			out.append([p, ts.berth])
			if out.size() >= want:
				return out
	return out

func _runway(pid: int, center: Vector2i, rmin: int) -> Vector2i:
	for r in range(rmin, rmin + 120):
		for p in _ring(center, r):
			if s.placement_error_for("airport", p.x, p.y, pid) == "":
				return p
	return Vector2i(-1, -1)

func _ring(c: Vector2i, r: int) -> Array:
	var out: Array = []
	for dx in range(-r, r + 1):
		out.append(Vector2i(posmod(c.x + dx, Defs.WORLD_W), c.y - r))
		out.append(Vector2i(posmod(c.x + dx, Defs.WORLD_W), c.y + r))
	for dy in range(-r + 1, r):
		out.append(Vector2i(posmod(c.x - r, Defs.WORLD_W), c.y + dy))
		out.append(Vector2i(posmod(c.x + r, Defs.WORLD_W), c.y + dy))
	var keep: Array = []
	for p in out:
		if p.y >= 2 and p.y < Defs.WORLD_H - 16:
			keep.append(p)
	return keep

func _near_water(p: Vector2i, sz: Vector2i) -> bool:
	var w = s.world
	var W := Defs.Terrain.WATER
	return w.tile(p.x + sz.x / 2, p.y - 1) == W or w.tile(p.x + sz.x / 2, p.y + sz.y) == W \
		or w.tile(p.x - 1, p.y + sz.y / 2) == W or w.tile(p.x + sz.x, p.y + sz.y / 2) == W

func _lay_line() -> String:
	var o: PackedStringArray = []
	for k in ["h1", "h2", "a1", "a2", "p1h", "p1a"]:
		if lay.has(k):
			o.append("%s=%s" % [k, str(lay[k])])
	o.append("ship_pts=%d" % (lay["ship"] as Array).size())
	o.append("letter_pts=%d" % (lay["letter"] as Array).size())
	if lay.has("no_sea"):
		o.append("ship_letter_refused=%d" % int(lay.get("ship_refused", -1)))
	return " ".join(o)

# --- pass 2: clean replay ---------------------------------------------------------------------------------------------

func _clean(sd: int, ticks: int, every: int) -> Dictionary:
	var cmds: Array = JSON.parse_string(JSON.stringify(rec))
	s = _new_sim(sd)
	var hashes: Array = []
	var part_rows: Array = []
	var f := {"sailing_max": 0, "flying_max": 0, "ship_landings": 0, "ship_landing_tick": -1, "arrivals_seen": 0,
		"coming_by_ship": 0}
	var seen_arr := {}
	var ci := 0
	for i in ticks:
		while ci < cmds.size() and int(cmds[ci][0]) == s.tick:
			s.enqueue_net(cmds[ci][1])
			ci += 1
		s.step()
		if s.transport != null:
			var sail := 0
			var fly := 0
			for id in s.transport.vessels:
				var v: Dictionary = s.transport.vessels[id]
				if int(v.st) == Vessel.ST_SAILING:
					if int(v.kind) == DT.V_SHIP:
						sail += 1
					elif int(v.kind) == DT.V_CARGO_PLANE:
						fly += 1
			f.sailing_max = maxi(int(f.sailing_max), sail)
			f.flying_max = maxi(int(f.flying_max), fly)
			for a in s.transport.arrivals:
				if not seen_arr.has(int(a.id)):
					seen_arr[int(a.id)] = true
					f.arrivals_seen = int(f.arrivals_seen) + 1
		if s.tick % 64 == 0 or i == ticks - 1:
			for e in s.events:
				var m := String(e)
				if m.ends_with("arrived by ship."):
					f.ship_landings = int(f.ship_landings) + 1
					if int(f.ship_landing_tick) < 0:
						f.ship_landing_tick = s.tick
				elif m.contains("coming by ship"):
					f.coming_by_ship = int(f.coming_by_ship) + 1
		if s.tick % 64 == 0:
			s.events.clear()
			s.event_to.clear()
			Pathfind.fail_log.clear()
		if s.tick % every == 0:
			var h: int = s.state_hash()
			hashes.append([s.tick, h])
			var pd := {}
			for pr in R.parts(s):
				pd[pr[0]] = pr[1]
			part_rows.append([s.tick, pd])
			if s.tick % (every * 10) == 0:
				print("GEN tick=%d hash=%d landings=%d" % [s.tick, h, int(f.ship_landings)])
	_end_facts(f)
	return {"hashes": hashes, "parts": part_rows, "facts": f, "end": {"tick": s.tick, "hash": s.state_hash()}}

func _end_facts(f: Dictionary) -> void:
	var tr = s.transport
	var ports := {}
	if tr != null:
		for id in tr.ports:
			var p: Dictionary = tr.ports[id]
			var key := "p%d_%s" % [int(p.pid), ["", "dock", "harbour", "airport"][int(p.kind)]]
			ports[key] = int(ports.get(key, 0)) + 1
	f["ports"] = ports
	f["lines"] = tr.lines.size() if tr != null else 0
	f["vessels"] = tr.vessels.size() if tr != null else 0
	f["fseq"] = int(tr.fseq) if tr != null else 0
	f["burned"] = int(tr.burned) if tr != null else 0
	var lt: Array = []
	if s.letters != null:
		for l in s.letters.letters:
			lt.append([int(l.get("mode", 0)), String(l.state), int(l.res), int(l.n)])
	f["letters"] = lt
	var mig: Array = []
	for p in s.players:
		mig.append(int(p.families.migrants_total) if p.families != null else -1)
	f["migrants_total"] = mig
	f["players"] = s.players.size()

func _core_ok(f: Dictionary) -> bool:
	var pr: Dictionary = f.ports
	if int(pr.get("p0_harbour", 0)) != 2 or int(pr.get("p0_airport", 0)) != 2 or int(pr.get("p1_harbour", 0)) != 1 \
			or int(pr.get("p1_airport", 0)) != 1:
		return false
	if int(f.lines) != 2 or int(f.sailing_max) < 1 or int(f.flying_max) < 1:
		return false
	var ship_ok := false
	var plane_ok := false
	for l in f.letters:
		if String(l[1]) == "delivered":
			ship_ok = ship_ok or int(l[0]) == DT.M_SHIP
			plane_ok = plane_ok or int(l[0]) == DT.M_PLANE
	return (ship_ok or lay.has("no_sea")) and plane_ok

## Seed preference: a delivered cross-player ship letter (2) beats a migrant ship landing (1).
func _score(f: Dictionary) -> int:
	return (0 if lay.has("no_sea") else 2) + (1 if int(f.ship_landings) > 0 else 0)

func _doc(sd: int, ticks: int, every: int, run: Dictionary) -> Dictionary:
	var types := {}
	for r in rec:
		var ty := String(r[1].get("type", "?"))
		types[ty] = int(types.get(ty, 0)) + 1
	print("GEN types %s" % JSON.stringify(types, "", true))
	return {"seed": sd, "start": start, "ticks": ticks, "every": every, "cmds": rec, "hashes": run["hashes"],
		"parts": run["parts"], "end": run["end"], "facts": run["facts"], "layout": _lay_line(),
		"ship_letter": ("refused: " + String(lay.no_sea)) if lay.has("no_sea") else "delivered",
		"made_by": "tools/transport_xplat_fixture.gd", "engine": Engine.get_version_info().string, "os": OS.get_name(),
		"arch": Engine.get_architecture_name()}

func _write(out: String, doc: Dictionary) -> bool:
	var text := JSON.stringify(doc)
	var f := FileAccess.open(out, FileAccess.WRITE)
	if f == null:
		print("GEN error: cannot write ", out)
		return false
	if out.ends_with(".gz"):
		f.store_buffer(text.to_utf8_buffer().compress(FileAccess.COMPRESSION_GZIP))
	else:
		f.store_string(text)
	f.close()
	print("GEN wrote %s bytes=%d" % [out, text.length()])
	return true
