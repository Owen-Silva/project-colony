extends RefCounted
## Lane navy-n12 (2026-12-17): the navy / air part of one friend in the server soak (tools/qa/server_soak.gd owns it
## for p0 and p1 when --navy_at is given). Every order goes through the network command path (sim.enqueue ->
## Lockstep); it only READS sim state (placement checks, unit rows, ports, lines, vessels, events).
##   navy_at        p0 (the admin) turns sandbox + instant build on for colonies 0 and 1 (WORLD cheats); each player
##                  then places 2 docks, a harbour and 2 airports (Commands.place, spots found by placement_error_for)
##   ports built    each player tries real recruits (patrol_boat, landing_craft, destroyer at a dock; fighter, bomber,
##                  air_transport, scout_plane at an airport) and logs the refusals; opens a barge line dock<->dock
##                  (route planned with WaterRoute) and a cargo-plane line airport<->airport, then adds a vessel to each
##   navy_at+100    the admin spawns each player's fleet (one ship per squad) on its dock water and its planes on its
##                  airport (army_spawn: the recruit path is refused, Finding 1)
##   every 45 s     ship orders: warships sail a planned route between the two docks / return to base; the landing
##                  craft UNLOAD_AT a beach by the other dock (no riders: Finding 2) / return to base
##   every 30 s     plane orders: go, scout, patrol, strike, home, base in turn (refusals counted per op)
##   front_at       (= --army_at) the admin spawns militia, warships and planes of BOTH players a few tiles apart by
##                  player 1's home and dock; each side orders its own to engage the other's centroid every 30 s
## Prints (cumulative per process; the judge takes each process's last line and sums):
##   NAVY cnt role= proc= k=v ...           every window and at the end
##   NAVY pvp t= tick= war= d01= d10= ...   (p0) the PvP state every window: why fights do or do not happen
##   NAVY dump role= tag= tick= rows=...    (p0) every ship / plane row before the restart and after the load
##   NAVY leave|attach role= at_sea= airborne=   ships sailing / planes in the air when p1 drops and comes back
##   NAVY ev role= t= <what>                placements, refusals (first 3 of each), lines, spawns

const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const Ships = preload("res://sim/army/ship.gd")
const Craft = preload("res://tools/qa/navy_soak_craft.gd")
const AirR = preload("res://sim/army/air.gd")
const Vehicles = preload("res://sim/army/vehicles.gd")
const Outp = preload("res://sim/outposts.gd")

const AIR_OPS := ["go", "scout", "patrol", "strike", "home", "base"]
const SHIP_CLS := ["patrol_boat", "landing_craft", "destroyer"]
const PLANE_CLS := ["fighter", "bomber", "scout_plane"]   # 3 berths per airport; spread over both (spawn_planes parks)
## Named goods: an "all goods" line (res []) never withdraws from storage (cargo.gd take / avail), and both ends are
## stock-side with empty buffers, so its vessel slept forever (smoke2: freight 0). The sandbox keeps these topped up.
const BOAT_RES := [Defs.Res.PLANKS, Defs.Res.STONE]
const AIR_RES := [Defs.Res.BREAD, Defs.Res.CLOTH]   # a cargo plane carries light goods only (DT.LIGHT)
const WANT := {"dock": 2, "harbour": 1, "airport": 2}
const TRIES := {"dock": 4, "harbour": 2, "airport": 4}   # placement scans per kind (each is up to ~2k checks)
const NAVY_TECH := ["boatbuilding", "seafaring", "aviation", "naval_yards", "shipbuilding_heavy", "radar_aa"]
const SEND_GAP := 1.5          # seconds between two queued navy commands (a refusal event is pinned on the last one)
const FLEET_DELAY := 100.0     # navy_at + this: the admin's army_spawn fleet (after the recruit tries)

var ev: Callable               # host's _ev(String)
var role := "p0"
var navy_at := -1.0
var front_at := -1.0

var proc := 0
var cheats_for := {}           # pid -> true (admin: sandbox + instant sent)
var placed := {}               # kind -> tries
var next_place := 0.0
var recruit_q := false
var recruit_check := -1.0
var recruit_done := false
var fleet_for := {}            # pid -> true (admin)
var front_done := false
var line_sent := {}            # "boat" / "air" -> true
var vessel_sent := {}          # "boat" / "air" -> true
var q: Array = []              # [cmd, tag]
var next_send := 0.0
var last_tag := ""
var last_tag_t := -99.0
var sent := {}
var refused := {}
var logged := {}
var seen: Array = []           # the events ring as last seen (to find new entries)
var next_ev_scan := 0.0
var next_ship := 0.0
var ship_step := 0
var next_air := 0.0
var air_step := 0
var fwd_sqs := {}              # p0 squads first seen on the forward airfield -> true (they only intercept)
var fwd_icpt := {}             # forward sq -> [target tile, now] of its last intercept order
var next_icpt := 0.0
var chase_u := -1               # p1 plane row the forward squads chase home (-1 none)
var chase_t0 := 0.0
var chase_said := 0
var icpt_said := 0
var next_front := 0.0
var next_sample := 0.0
var plan = null                # one WaterRoute planner at a time
var plan_cb: Callable
var plan_started := 0.0
var cnt := {"ships_recruited": 0, "planes_recruited": 0, "freight_boat": 0, "freight_air": 0, "refuels": 0,
	"casualties_p0": 0, "casualties_p1": 0, "planes_shot_down": 0, "planes_lost": 0, "ships_sunk": 0, "ships_hit": 0,
	"ships_spawned": 0, "planes_spawned": 0, "front_fights": 0}
var vst := {}                  # vessel id -> last st
var fuel_seen := {}            # row -> fuel (my planes)
var rows := {}                 # (p0) row -> [kind, faction, mover, airborne]
var hit_rows := {}
var fwd_stage := 0             # (p0) forward airfield: 0 tp, 1 outpost, 2 airport, 3 find it, 4 up, 9 gave up
var fwd_try := 0
var fwd_air_try := 0
var fwd_t := 0.0
var next_fwd := 0.0
var fwd_op := Vector2i(-1, -1)
var fwd_port := {}
var fwd_spawned := 0           # fresh fighters the admin spawned on the forward airport (FWD_SPAWN_MAX)
var riders := {}               # landing craft squad -> [land squad ids] it boarded (walked back to the home dock to re-board)
var n_evlog := 0
var vst_logged := {}           # "id:st" -> true (each vessel state logged once)
var craft = null               # navy_soak_craft.gd: parts -> real recruits (own colony)

func _init(p_ev: Callable, p_role: String, p_navy_at: float, p_front_at: float) -> void:
	ev = p_ev
	role = p_role
	navy_at = p_navy_at
	front_at = p_front_at
	proc = OS.get_process_id()

func _say(what: String) -> void:
	ev.call("NAVY " + what)

func _once(key: String, what: String, n: int = 3) -> void:
	var k := int(logged.get(key, 0))
	if k < n:
		logged[key] = k + 1
		_say(what)

## Once per frame while attached (server_soak._script).
func tick(s, me: int, now: float) -> void:
	if navy_at < 0.0 or now < navy_at or s.army == null:   # sim.transport stays null until the first port is built (our job)
		return
	_plan_step()
	if now >= next_ev_scan:
		next_ev_scan = now + 0.5
		_scan_events(s, me, now)
	if not q.is_empty() and now >= next_send:
		next_send = now + SEND_GAP
		var it: Array = q.pop_front()
		var cmd: Dictionary = it[0]
		cmd["tick"] = s.tick
		s.enqueue(cmd)
		last_tag = String(it[1])
		last_tag_t = now
		sent[last_tag] = int(sent.get(last_tag, 0)) + 1
	if me == 0:
		_admin(s, now)
	if me > 1:
		return
	var c = s.players[me].colony
	if not bool(c.sandbox):
		return
	if now >= next_place:
		next_place = now + (3.0 if _place_ports(s, me) else 30.0)
	var ports := _ports(s, me)
	if not recruit_q and not ports[DT.P_DOCK].is_empty() and not ports[DT.P_AIRPORT].is_empty():
		recruit_q = true
		var dock: Dictionary = ports[DT.P_DOCK][0]
		var air: Dictionary = ports[DT.P_AIRPORT][0]
		for cls in SHIP_CLS:
			q.append([Commands.recruit(s.tick, int(dock.bid), cls, 1), "recruit:" + cls])
		for cls in PLANE_CLS:
			q.append([Commands.recruit(s.tick, int(air.bid), cls, 1), "recruit:" + cls])
		recruit_check = now + 30.0
	if recruit_check > 0.0 and now >= recruit_check and not recruit_done:
		recruit_done = true
		var n := _mine(s, me)
		_say("recruit check role=%s ships=%d planes=%d based=%d (before any army_spawn)" % [role, n.ships, n.planes, n.based])
	if craft == null:
		craft = Craft.new(_say, role)
	q.append_array(craft.step(s, me, now, ports))
	cnt.ships_recruited = craft.ships()
	cnt.planes_recruited = craft.planes()
	_freight(s, me, ports, now)
	if now >= next_sample:
		next_sample = now + 1.0
		_sample(s, me)
	if now >= navy_at + FLEET_DELAY + 20.0 and now >= next_ship:
		next_ship = now + 45.0
		_ship_orders(s, me, ports)
		ship_step += 1
	if now >= navy_at + FLEET_DELAY + 30.0 and now >= next_air:
		next_air = now + 30.0
		_air_orders(s, me, ports, now)
		air_step += 1
	if me == 0 and not fwd_port.is_empty() and now >= next_icpt:
		next_icpt = now + (0.25 if chase_u >= 0 else 1.0)     # smoke20: a raid lasts a few seconds; smoke21: a chase 0.25 s
		_fwd_intercept(s, now)
	if front_at > 0.0 and now >= front_at + 20.0 and now >= next_front:
		next_front = now + 30.0
		_front_orders(s, me)
	if me == 0 and front_at > 0.0 and now >= front_at + 40.0 and now >= next_fwd and fwd_stage != 9:
		next_fwd = now + (45.0 if fwd_stage == 4 else 4.0)
		_forward(s, ports, now)

# --- admin (p0) --------------------------------------------------------------------------------------------------

func _admin(s, now: float) -> void:
	for pid in mini(2, s.players.size()):
		if not bool(s.players[pid].present):
			continue
		if not cheats_for.has(pid):
			cheats_for[pid] = true
			s.enqueue(Commands.cheat(s.tick, "sandbox", ["on"], pid))
			s.enqueue(Commands.cheat(s.tick, "instant", ["on"], pid))
			for id in NAVY_TECH:   # the sandbox's unlock_all skips TRANSPORT_NODES / NAVY_NODES (Finding: sandbox locks docks)
				s.enqueue(Commands.cheat(s.tick, "unlock_tech", [id], pid))
			_say("ev role=%s t=%.1f sandbox + instant on for pid %d" % [role, now, pid])
		if now >= navy_at + FLEET_DELAY and not fleet_for.has(pid):
			var ports := _ports(s, pid)
			if not ports[DT.P_DOCK].is_empty() and not ports[DT.P_AIRPORT].is_empty():
				fleet_for[pid] = true
				_spawn_fleet(s, pid, ports, now)
	if front_at > 0.0 and now >= front_at and not front_done and s.players.size() > 1:
		front_done = true
		_spawn_front(s, now)

func _spawn_fleet(s, pid: int, ports: Dictionary, now: float) -> void:
	var fac := AD.player_faction(pid)
	var los = s.army.los
	var berth: Vector2i = ports[DT.P_DOCK][0].berth
	var ns := 0
	for i in SHIP_CLS.size():
		var w: Vector2i = Ships.find_water(los, berth.x + i * 2, berth.y, 10)
		if w.x < 0:
			continue
		s.enqueue(CA.army_spawn(s.tick, SHIP_CLS[i], fac, w.x, w.y, 1, -2))
		ns += 1
		if SHIP_CLS[i] == "landing_craft":   # riders on the shore beside it, for ship_board (Ships.BOARD_R)
			var sh := _beach(los, w)
			if sh.x >= 0 and Defs.tile_dist(sh, w) <= 2:
				s.enqueue(CA.army_spawn(s.tick, "militia", fac, sh.x, sh.y, 4, -2))
				_say("ev role=%s t=%.1f 4 riders for pid %d's landing craft at %s (craft %s)" % [role, now, pid, str(sh), str(w)])
			else:
				_say("ev role=%s t=%.1f no shore within 2 of pid %d's landing craft %s (got %s)" % [role, now, pid, str(w), str(sh)])
	var land: Vector2i = ports[DT.P_AIRPORT][0].land
	for i in PLANE_CLS.size():
		var ap: Vector2i = ports[DT.P_AIRPORT][i % ports[DT.P_AIRPORT].size()].land
		s.enqueue(CA.army_spawn(s.tick, PLANE_CLS[i], fac, ap.x, ap.y, 1, -2))
	cnt.ships_spawned += ns
	cnt.planes_spawned += PLANE_CLS.size()
	_say("ev role=%s t=%.1f fleet spawned for pid %d: %d ships by dock %s, %d planes on airport %s" % [role, now, pid, ns,
		str(berth), PLANE_CLS.size(), str(land)])

## Militia, warships and planes of players 0 and 1 a few tiles apart by player 1's home and dock: a real fight once
## relations.can_damage allows it (the per-window NAVY pvp line says whether it does).
func _spawn_front(s, now: float) -> void:
	var los = s.army.los
	var h: Vector2i = s.players[1].colony.home
	var f := _land_near(los, h + Vector2i(7, 5))
	var g := _land_near(los, f + Vector2i(3, 0))
	var f0 := AD.player_faction(0)
	var f1 := AD.player_faction(1)
	if f.x >= 0 and g.x >= 0:
		s.enqueue(CA.army_spawn(s.tick, "militia", f0, f.x, f.y, 8, -2))
		s.enqueue(CA.army_spawn(s.tick, "militia", f1, g.x, g.y, 8, -2))
		# smoke6: casualties_p1=0. The front is by p1's home, where p1 also has its fleet, its landing craft riders and
		# its planes, so p0's 8 militia lost 4 at once and p1 lost none. p0 gets a second squad of 8.
		var f2 := _land_near(los, f + Vector2i(0, 3))
		if f2.x >= 0:
			s.enqueue(CA.army_spawn(s.tick, "militia", f0, f2.x, f2.y, 8, -2))
	var ports := _ports(s, 1)
	var nw := 0
	if not ports[DT.P_DOCK].is_empty():
		var b: Vector2i = ports[DT.P_DOCK][0].berth
		var w0: Vector2i = Ships.find_water(los, b.x + 3, b.y, 10)
		var w1: Vector2i = Ships.find_water(los, b.x + 5, b.y, 10)
		if w0.x >= 0 and w1.x >= 0:
			for k in ["destroyer", "patrol_boat"]:
				s.enqueue(CA.army_spawn(s.tick, k, f0, w0.x, w0.y, 1, -2))
				s.enqueue(CA.army_spawn(s.tick, k, f1, w1.x, w1.y, 1, -2))
			nw = 4
	_say("ev role=%s t=%.1f front spawned at %s / %s (land) and %d warships by pid 1's dock" % [role, now, str(f), str(g), nw])

static func _land_near(los, p: Vector2i) -> Vector2i:
	for r in 12:
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var x := posmod(p.x + dx, Defs.WORLD_W)
				var y := p.y + dy
				if y > 2 and y < Defs.WORLD_H - 3 and los.tile(x, y) != Defs.Terrain.WATER and los.walkable(x, y, 0):
					return Vector2i(x, y)
	return Vector2i(-1, -1)

# --- forward airfield (p0) ---------------------------------------------------------------------------------------

## planes_shot_down was 0 in smoke0-7. Only F_AA rows hit a plane: p0's front destroyer is F_SPLASH, so it fires a
## shell at where a fast plane was (it lands flight ticks later), and p0's fighters sit ~730 tiles from the front, too
## far for a there-and-back sortie (fuelmax 600). So p0 opens a forward airfield with real commands: the hero is
## teleported (cheat tp, the sandbox is on) to explore the spot, an outpost goes down about FWD_FROM_P1 tiles short of
## p1's home and an airport in its claim (Outposts.ALLOWED), within a one-way "base" hop of p0's home airport. p0's F_AA
## plane squads then re-base there, and their patrols go for p1's planes in the air first.
const FWD_FROM_P1 := [90, 120, 150, 200]   # smoke17: at 200 a fresh fighter had ~120 tiles of fuel to loiter
const FWD_READY_FUEL := 480                # a forward squad this full (of fighter fuelmax 600) is "ready" to launch
const FWD_SIDE := [0, 50, -50]
const FWD_RAID_R := 14        # a p1 plane holding (or flying) this near the forward field is a raid: launch on it
const FWD_CHASE_R := 40       # smoke21: a p1 plane this near the field and heading away from it gets chased
const FWD_CHASE_LEAD := 8     # tiles ahead of the chased plane, along its way home, for the hold point
const FWD_CHASE_MAX := 20.0   # seconds; then the chase gives up
const FWD_FAR := false        # smoke17/20: far intercepts at p1's hold points (113-150 tiles) never killed; off
const FWD_SPAWN_MAX := 8      # fresh fighters on the forward airport, one a round while a berth is free
const FWD_MAX_BASE := 1 << 20  # was 550 (a one-way "base" hop); d640cf7e spawns fresh fighters there, so no limit

func _forward(s, ports: Dictionary, now: float) -> void:
	var aps: Array = ports[DT.P_AIRPORT]
	if aps.is_empty() or s.players.size() < 2 or now < fwd_t:
		return
	var src: Vector2i = aps[0].berth
	var h1: Vector2i = s.players[1].colony.home
	if fwd_stage == 4:
		# smoke12: fighters re-based there land with ~24 fuel and never refuel (an outpost airport refuels from the
		# outpost's store, and nothing a claim may hold makes FUEL). So the admin spawns fresh, full fighters on it
		# (army_spawn parks a plane on the nearest own airport with a free berth: only spawn when that is this one).
		if fwd_spawned >= FWD_SPAWN_MAX:
			fwd_stage = 9
			return
		var fl: Vector2i = fwd_port.land
		var fac := AD.player_faction(0)
		# smoke15: army.sim is bound only inside tick / apply (sim.gd nulls it after: no RefCounted cycle), so from
		# here plane_airport saw no port registry and returned {} every round. Bind it for this read, as sim.gd does.
		var was_sim = s.army.sim
		s.army.sim = s
		var pa: Dictionary = s.army.plane_airport(fac, fl.x, fl.y, 1)
		s.army.sim = was_sim
		if pa.is_empty() or Vector2i(pa.berth) != Vector2i(fwd_port.berth):
			# smoke14: this fired every round with nothing based there. Say what plane_airport picked and how the
			# forward airport's own berths count (taken incl. freight / cap / military based / still a port of p0).
			var fid := int(fwd_port.id)
			var tr = s.transport
			var live: Dictionary = tr.ports.get(fid, {}) if tr != null else {}
			_once("fwdfull", "ev role=%s forward airfield: no free berth on it, no fresh fighter this round (picked %s; port %d live=%s pid=%s taken=%d cap=%s based=%d refusal='%s')" % [
				role, "none" if pa.is_empty() else "%d@%s" % [int(pa.id), str(pa.berth)], fid, str(not live.is_empty()),
				str(live.get("pid", "-")), tr.berths_taken(s, fid) if tr != null else -1, str(live.get("berths", "-")),
				AirR.based_at(s.army, fid), AirR.berth_refusal(s.army, live, 1) if not live.is_empty() else "gone"], 3)
			return
		s.enqueue(CA.army_spawn(s.tick, "fighter", fac, fl.x, fl.y, 1, -2))
		fwd_spawned += 1
		_say("ev role=%s forward airfield: fresh fighter %d spawned on it (%d tiles from p1's home)" % [role, fwd_spawned,
			Vessel.leg_len(fwd_port.berth, h1)])
		return
	if fwd_stage == 0:
		var n := FWD_FROM_P1.size() * FWD_SIDE.size()
		if fwd_try >= n:
			fwd_stage = 9
			_say("ev role=%s forward airfield: gave up after %d spots" % [role, n])
			return
		var dist := int(FWD_FROM_P1[fwd_try % FWD_FROM_P1.size()])
		var side := int(FWD_SIDE[fwd_try / FWD_FROM_P1.size()])
		var dx := Defs.wrap_dx(src.x, h1.x)
		var dy := src.y - h1.y
		var l := float(maxi(1, maxi(absi(dx), absi(dy))))
		var tx := posmod(h1.x + int(round(dx * dist / l - dy * side / l)), Defs.WORLD_W)
		var ty := clampi(h1.y + int(round(dy * dist / l + dx * side / l)), 8, Defs.WORLD_H - 9)
		fwd_op = Vector2i(tx, ty)
		s.enqueue(Commands.cheat(s.tick, "tp", [tx, ty], 0))
		_say("ev role=%s forward airfield try %d: hero tp to %s (%d tiles short of p1's home %s, side %d; %d from home airport %s)" % [
			role, fwd_try + 1, str(fwd_op), dist, str(h1), side, Vessel.leg_len(src, fwd_op), str(src)])
		fwd_try += 1
		fwd_stage = 1
		fwd_t = now + 4.0
		return
	if fwd_stage == 1:
		var why := {}
		var got := _fwd_scan(s, "outpost", fwd_op, 0, 30, aps, why)
		if got.x < 0:
			_say("ev role=%s forward airfield: no outpost spot by %s: %s" % [role, str(fwd_op), str(why)])
			fwd_stage = 0
			return
		# smoke19: the tp point 90 tiles short of p1 was water, the outpost spot 18 tiles off; the hero swam, the sim
		# refuses "place" while swimming (SWIM_NO_BUILD), and every airport spot then read "too far from the colony".
		# Stand the hero on the spot first (a land tile: placement passed), place it next round.
		var hr = s.players[0].hero
		var ht := Vector2i(hr.x / Defs.SUB, hr.y / Defs.SUB)
		if s.world.tile(ht.x, ht.y) == Defs.Terrain.WATER:
			s.enqueue(Commands.cheat(s.tick, "tp", [got.x, got.y], 0))
			_say("ev role=%s forward airfield: hero swimming at %s, tp to the outpost spot %s first" % [role, str(ht), str(got)])
			fwd_op = got
			fwd_t = now + 4.0
			return
		s.enqueue(Commands.place(s.tick, "outpost", got.x, got.y))
		_say("ev role=%s forward airfield: outpost placed at %s (%d tiles from home airport)" % [role, str(got),
			Vessel.leg_len(src, got)])
		fwd_op = got
		fwd_stage = 2
		fwd_t = now + 4.0
		return
	if fwd_stage == 2:
		var why2 := {}
		var spot := _fwd_scan(s, "airport", fwd_op, 3, 40, aps, why2)
		if spot.x < 0:
			fwd_air_try += 1
			var col0 = s.players[0].colony
			var has_op: bool = Outp.outpost_at(col0, fwd_op) >= 0
			_say("ev role=%s forward airfield: no airport spot by outpost %s (try %d, its claim there=%s): %s" % [role,
				str(fwd_op), fwd_air_try, str(has_op), str(why2)])
			if not has_op and fwd_air_try >= 2:
				# the outpost never took (refused place): go on to the next spot
				fwd_air_try = 0
				fwd_stage = 0
				return
			if fwd_air_try >= 5:
				fwd_stage = 9
			return
		s.enqueue(Commands.place(s.tick, "airport", spot.x, spot.y))
		_say("ev role=%s forward airfield: airport placed at %s (%d tiles from home airport)" % [role, str(spot), Vessel.leg_len(src, spot)])
		fwd_stage = 3
		fwd_t = now + 4.0
		return
	if fwd_stage == 3:
		for p in aps:
			if Vessel.leg_len(p.land, fwd_op) <= 48:
				fwd_port = p
				fwd_stage = 4
				_say("ev role=%s forward airfield up: airport %d berth %s, %d tiles from home airport, %d from p1's home" % [
					role, int(p.id), str(p.berth), Vessel.leg_len(src, p.berth), Vessel.leg_len(p.berth, h1)])
				return
		fwd_air_try += 1
		if fwd_air_try % 4 == 0:
			# smoke11: "placed" (enqueued) at t=528, no port 32 s later and no refusal event. Say what p0 really
			# has by the outpost (kind:id:x,y:done) and why the spot is refused now, then place it again.
			var near: Array = []
			for b in s.players[0].colony.buildings:
				if String(b.kind) in ["outpost", "airport"] and Vessel.leg_len(Vector2i(int(b.x), int(b.y)), fwd_op) <= 48:
					near.append("%s:%d:%d,%d:%s" % [String(b.kind), int(b.id), int(b.x), int(b.y), str(bool(b.done))])
			var why3 := {}
			var again := _fwd_scan(s, "airport", fwd_op, 3, 40, aps, why3)
			_say("ev role=%s forward airfield: no port by %s yet (round %d); p0 buildings there %s; next airport spot %s refusals %s" % [
				role, str(fwd_op), fwd_air_try, str(near), str(again), str(why3)])
			if fwd_air_try >= 12:
				fwd_stage = 9
				_say("ev role=%s forward airfield: the airport by %s never showed up in the port list" % [role, str(fwd_op)])
			elif again.x >= 0:
				s.enqueue(Commands.place(s.tick, "airport", again.x, again.y))
				_say("ev role=%s forward airfield: airport placed again at %s" % [role, str(again)])

## The first spot (rings out from c, d0..d1) where kind may go for p0, within FWD_MAX_BASE of every home airport in
## srcs (a fighter may be parked on either); why counts the refusals.
func _fwd_scan(s, kind: String, c: Vector2i, d0: int, d1: int, srcs: Array, why: Dictionary) -> Vector2i:
	for d in range(d0, d1 + 1):
		for dy in range(-d, d + 1):
			for dx in range(-d, d + 1):
				if maxi(absi(dx), absi(dy)) != d or (dx + dy) % 2 != 0:
					continue
				var p := Vector2i(posmod(c.x + dx, Defs.WORLD_W), c.y + dy)
				var far := false
				for sp in srcs:
					far = far or Vessel.leg_len(sp.berth, p) > FWD_MAX_BASE
				if far:
					why["far"] = int(why.get("far", 0)) + 1
					continue
				var e: String = s.placement_error_for(kind, p.x, p.y, 0)
				if e == "":
					return p
				why[e] = int(why.get(e, 0)) + 1
	return Vector2i(-1, -1)

# --- ports and freight -------------------------------------------------------------------------------------------

static func _ports(s, pid: int) -> Dictionary:
	var out := {DT.P_DOCK: [], DT.P_HARBOUR: [], DT.P_AIRPORT: []}
	if s.transport == null:
		return out
	for p in s.transport.ports_of(pid):
		if out.has(int(p.kind)):
			out[int(p.kind)].append(p)
	return out

## Returns true when the round was skipped because the hero is in the water (the sim refuses "place" while
## swimming: smoke10 lost every dock/airport try that way); the hero is sent home and the caller retries soon.
func _place_ports(s, me: int) -> bool:
	var hr = s.players[me].hero
	var ht := Vector2i(hr.x / Defs.SUB, hr.y / Defs.SUB)
	if s.world.tile(ht.x, ht.y) == Defs.Terrain.WATER:
		var h0: Vector2i = s.players[me].colony.home
		s.enqueue(Commands.cheat(s.tick, "tp", [h0.x, h0.y], me))
		_once("swimtp", "ev role=%s hero swimming at %s before placing ports; tp home %s, placing next round" % [role, str(ht), str(h0)], 4)
		return true
	var ports := _ports(s, me)
	var have := {"dock": ports[DT.P_DOCK].size(), "harbour": ports[DT.P_HARBOUR].size(), "airport": ports[DT.P_AIRPORT].size()}
	var avoid: Array = []
	for k in ports:
		for p in ports[k]:
			avoid.append(p.land)
	var home: Vector2i = s.players[me].colony.home
	for kind in ["dock", "airport", "harbour", "dock", "airport"]:
		if int(have[kind]) >= int(WANT[kind]):
			continue
		var tries := int(placed.get(kind, 0))
		if tries >= int(TRIES[kind]):
			continue
		placed[kind] = tries + 1
		var why := "no spot"
		var got := Vector2i(-1, -1)
		var n := 0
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
					n += 1
					var e: String = s.placement_error_for(kind, x, y, me)
					if e == "":
						got = Vector2i(x, y)
						break
					why = e
				if got.x >= 0:
					break
			if got.x >= 0:
				break
		if got.x >= 0:
			s.enqueue(Commands.place(s.tick, kind, got.x, got.y))
			avoid.append(got)
			have[kind] = int(have[kind]) + 1
			_once("place:" + kind, "ev role=%s place %s at %s (try %d, %d spots checked)" % [role, kind, str(got), tries + 1, n], 4)
		else:
			_once("noplace:" + kind, "ev role=%s no %s spot (try %d, %d spots): %s" % [role, kind, tries + 1, n, why], 4)
	return false

func _freight(s, me: int, ports: Dictionary, now: float) -> void:
	var tr = s.transport
	if tr == null:
		return
	var docks: Array = ports[DT.P_DOCK] + ports[DT.P_HARBOUR]
	if docks.size() >= 2 and not line_sent.has("boat") and plan == null:
		line_sent["boat"] = true
		var a: Dictionary = docks[0]
		var b: Dictionary = docks[1]
		_plan(s, a.berth, b.berth, false, int(DT.VESSELS[DT.V_BARGE].range), func(pts: Array, why):
			if pts.size() < 2:
				_say("ev role=%s barge route %s -> %s not found: %s" % [role, str(a.berth), str(b.berth), str(why)])
				return
			q.append([Commands.line(0, int(a.id), int(b.id), DT.V_BARGE, BOAT_RES, 2, CA.pts_json(pts), 1), "line:boat"])
			_say("ev role=%s barge line %d -> %d queued (%d points)" % [role, int(a.id), int(b.id), pts.size()]))
	if ports[DT.P_AIRPORT].size() >= 2 and not line_sent.has("air"):
		line_sent["air"] = true
		var a2: Dictionary = ports[DT.P_AIRPORT][0]
		var b2: Dictionary = ports[DT.P_AIRPORT][1]
		q.append([Commands.line(0, int(a2.id), int(b2.id), DT.V_CARGO_PLANE, AIR_RES, 2, [], 1), "line:air"])
		_say("ev role=%s cargo-plane line %d -> %d queued" % [role, int(a2.id), int(b2.id)])
	for l in tr.lines_of(me):
		var key := "air" if int(l.v) == DT.V_CARGO_PLANE else "boat"
		if not vessel_sent.has(key):
			vessel_sent[key] = true
			q.append([Commands.vessel(0, int(l.id)), "vessel:" + key])
			_say("ev role=%s line %d (%s) is open: state=%d; adding a vessel" % [role, int(l.id), key, int(l.state)])
	for v in tr.vessels_of(me):
		var id := int(v.id)
		var st := int(v.st)
		var was := int(vst.get(id, -1))
		if was != st and not vst_logged.has("%d:%d" % [id, st]) and vst_logged.size() < 40:
			vst_logged["%d:%d" % [id, st]] = true
			_say("ev role=%s vessel %d (kind %d, line %d) %s -> %s" % [role, id, int(v.kind), int(v.get("line", -1)),
				"new" if was < 0 else Vessel.ST_NAMES[was], Vessel.ST_NAMES[st]])
		if was == Vessel.ST_SAILING and st == Vessel.ST_UNLOADING:
			if int(v.kind) == DT.V_CARGO_PLANE or int(v.kind) == DT.V_PASSENGER_PLANE:
				cnt.freight_air += 1
			else:
				cnt.freight_boat += 1
		vst[id] = st

# --- orders ------------------------------------------------------------------------------------------------------

## My live squads by what leads them: {"ship": [[sq, lc?, tile]], "plane": [[sq, tile]], "land": [[sq, tile]]}.
static func _squads(s, me: int) -> Dictionary:
	var a = s.army
	var fac := AD.player_faction(me)
	var out := {"ship": [], "plane": [], "land": [], "kid": {}}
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
			var kid := String(AD.UNITS[a.kind[u]].id)
			out.ship.append([sq, kid == "landing_craft", t])     # _nearest reads the LAST element as the tile
			out.kid[sq] = kid
		elif m == AD.Mover.FLY:
			out.plane.append([sq, t])
		else:
			out.land.append([sq, t])
	return out

## planes_shot_down was 0 in smoke0-5: no plane ever died. Only F_AA rows hit a plane; the only F_AA row of p0 near
## p1's planes is p0's front destroyer, and p0's ship rounds sailed it home (~750 tiles) right after the front spawn.
## Now p0's front destroyer holds at the front, and p1's patrol / strike planes go for an enemy F_AA unit first.
const FRONT_HOLD_R := 80

func _ship_orders(s, me: int, ports: Dictionary) -> void:
	var docks: Array = ports[DT.P_DOCK] + ports[DT.P_HARBOUR]
	if docks.is_empty():
		return
	var los = s.army.los
	var sqs: Dictionary = _squads(s, me)
	# Landing craft first, every one of them: the warship loop below stops at the first route it plans, so a recruited
	# patrol boat with a lower unit row than the craft cut every round short (300-min soak: unloads=0, p0's craft
	# never left its berth, p1's lay at its dock with its riders aboard).
	for it in sqs.ship:
		if bool(it[1]):
			_lc_round(s, me, int(it[0]), it[2], sqs, docks)
	for it in sqs.ship:
		if bool(it[1]):
			continue
		var sq := int(it[0])
		var at: Vector2i = it[2]
		if me == 0 and String(sqs.kid.get(sq, "")) == "destroyer" and Defs.tile_dist(at, s.players[1].colony.home) < FRONT_HOLD_R:
			_once("aahold%d" % sq, "ev role=%s front destroyer squad %d holds at %s as AA cover (no ship orders)" % [role, sq, str(at)])
			continue
		var phase := (ship_step + sq) % 2
		if phase == 1:
			q.append([CA.return_to_base(0, sq, []), "ship:home"])
			continue
		var dst: Dictionary = docks[(ship_step / 2 + sq) % docks.size()]
		var w: Vector2i = Ships.find_water(los, dst.berth.x + 2, dst.berth.y + 2, 10)
		if w.x < 0 or plan != null or Defs.tile_dist(w, at) < 4:
			continue
		_plan(s, at, w, true, WaterRoute.SHIP_RANGE, func(pts: Array, why):
			if pts.size() < 2:
				_once("noroute", "ev role=%s ship route %s -> %s not found: %s" % [role, str(at), str(w), str(why)])
				return
			q.append([CA.ship_order(0, sq, pts), "ship:sail"]))
		break      # one planner at a time: the next squads plan on the next round

## Landing craft rounds (one step per 45 s ship round): gather -> board -> unload -> home -> gather.
## Smoke3-5: boards=0, every ship_board refused "no idle troops within 2 tiles": the 4 riders were spawned on a beach
## 2 tiles off the craft, so the squad's outer members stood 3 off (a WHOLE squad must be within Ships.BOARD_R), and
## the old (ship_step + sq) % 3 cycle could sail the craft off (unload) before it ever boarded. Now the riders are
## walked onto the shore tile next to the craft first, and the board goes out only once every member is in reach
## (re-sent moves otherwise; after 3 rounds the board is sent anyway, so a refusal is logged).
var lc_stage := {}             # landing craft squad -> "gather" / "board" / "unload" / "home"
var lc_wait := {}              # landing craft squad -> board rounds spent waiting for the riders
var tight := {}                # rider squads already set to the TIGHT formation
var lc_moves := {}             # landing craft squad -> inshore hops asked this cycle

func _lc_round(s, me: int, sq: int, at: Vector2i, sqs: Dictionary, docks: Array) -> void:
	var a = s.army
	var los = a.los
	var st: String = lc_stage.get(sq, "gather")
	var land_ids := {}
	for l in sqs.land:
		land_ids[int(l[0])] = l[1]
	if riders.has(sq):          # drop rider squads that are gone (killed / merged)
		var keep: Array = []
		for r in riders[sq]:
			if land_ids.has(int(r)) or _riding(a, int(r)):
				keep.append(int(r))
		riders[sq] = keep
		if keep.is_empty():
			riders.erase(sq)
	match st:
		"gather", "board":
			if not riders.has(sq):
				var near: Array = []
				for l in sqs.land:
					if Defs.tile_dist(l[1], at) <= 8 and not _rider_elsewhere(int(l[0]), sq):
						near.append(int(l[0]))
				if near.is_empty():
					_once("noriders%d" % sq, "ev role=%s landing craft sq %d at %s: no own land squad within 8 tiles" % [role, sq, str(at)])
					lc_stage[sq] = "gather"
					return
				riders[sq] = near
			var spot := _beach(los, at)
			# smoke8: the craft lay 2 tiles off its beach, so even a TIGHT 4-man squad on the beach had a member 3 tiles
			# out (BOARD_R=2) and both boards were refused. Bring the craft in next to the beach first.
			if spot.x >= 0 and Defs.tile_dist(spot, at) > 1 and int(lc_moves.get(sq, 0)) < 3:
				var w := _inshore(los, spot, at)
				if w.x >= 0:
					lc_moves[sq] = int(lc_moves.get(sq, 0)) + 1
					q.append([CA.ship_order(0, sq, [at, w]), "lc:inshore"])
					_once("inshore%d" % sq, "ev role=%s landing craft sq %d at %s sails in to %s beside beach %s" % [
						role, sq, str(at), str(w), str(spot)], 4)
					if not riders[sq].is_empty():
						q.append([Commands.army_order(0, riders[sq], "move", spot.x, spot.y), "riders:gather"])
					lc_stage[sq] = "gather"
					return
			var far := _riders_out_of_reach(a, riders[sq], at)
			if st == "board" and (far == 0 or int(lc_wait.get(sq, 0)) >= 3):
				q.append([CA.ship_board(0, sq), "ship:board"])
				_say("ev role=%s landing craft sq %d at %s: board (riders %s, %d members out of reach; spot %s; members %s)" % [
					role, sq, str(at), str(riders[sq]), far, str(spot), _rider_tiles(a, riders[sq])])
				lc_wait[sq] = 0
				lc_stage[sq] = "unload"
				return
			if spot.x >= 0 and far > 0:
				for r in riders[sq]:       # smoke6: a 4-man LINE (spacing 2) spans 7 tiles, never all within BOARD_R=2
					if not tight.has(int(r)):
						tight[int(r)] = true
						q.append([CA.squad_set(0, int(r), "formation", AD.Form.TIGHT), "riders:tight"])
				q.append([Commands.army_order(0, riders[sq], "move", spot.x, spot.y), "riders:gather"])
			if st == "board":
				lc_wait[sq] = int(lc_wait.get(sq, 0)) + 1
			lc_stage[sq] = "board"
		"unload":
			var dst: Dictionary = docks[0]
			for d in docks:             # the beach by the dock farthest from the craft (not the one it boarded at)
				if Defs.tile_dist(d.berth, at) > Defs.tile_dist(dst.berth, at):
					dst = d
			var beach := _beach(los, dst.berth)
			if beach.x >= 0:
				q.append([CA.unload_at(0, sq, beach.x, beach.y, []), "ship:unload"])
			else:
				_once("nobeach", "ev role=%s no beach by %s" % [role, str(dst.berth)])
			lc_stage[sq] = "home"
		"home":
			q.append([CA.return_to_base(0, sq, []), "ship:home"])
			lc_stage[sq] = "gather"
			lc_moves[sq] = 0

static func _riding(a, sq: int) -> bool:
	if sq < 0 or not a.squads.is_live(sq):
		return false
	for u in a.squads.members[sq]:
		if a.ships.riding.has(u):
			return true
	return false

func _rider_elsewhere(land_sq: int, lc_sq: int) -> bool:
	for k in riders:
		if int(k) != lc_sq and int(land_sq) in riders[k]:
			return true
	return false

## "tile:state" of every member of the rider squads (board diagnostics).
static func _rider_tiles(a, rs: Array) -> String:
	var out: Array = []
	for r in rs:
		if not a.squads.is_live(int(r)):
			continue
		for u in a.squads.members[int(r)]:
			out.append("%d,%d:%d" % [a.x[u] >> 8, a.y[u] >> 8, a.state[u]])
	return " ".join(out)

## Members of the rider squads standing more than Ships.BOARD_R from the craft (riding ones count as in reach).
static func _riders_out_of_reach(a, rs: Array, at: Vector2i) -> int:
	var far := 0
	for r in rs:
		if not a.squads.is_live(int(r)):
			continue
		for u in a.squads.members[int(r)]:
			if a.state[u] == AD.St.FREE or a.state[u] == AD.St.DOWNED or a.ships.riding.has(u):
				continue
			if Defs.tile_dist(Vector2i(a.x[u] >> 8, a.y[u] >> 8), at) > Ships.BOARD_R:
				far += 1
	return far

## The sailable tile next to (Chebyshev 1) beach tile b that is nearest the craft at p; (-1, -1) none.
static func _inshore(los, b: Vector2i, p: Vector2i) -> Vector2i:
	var best := Vector2i(-1, -1)
	var bd := 1 << 30
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var w := Vector2i(posmod(b.x + dx, Defs.WORLD_W), b.y + dy)
			if (dx == 0 and dy == 0) or not Ships.sail_ok(los, w.x, w.y):
				continue
			var d := Defs.tile_dist(w, p)
			if d < bd:
				bd = d
				best = w
	return best

## smoke21: the raid on the field came (p1 sq 11-13 up t=695, p0 [17, 27, 28] up t=698) and hit all three p1 planes
## hard enough to break them off (t=880: "too badly hit to fly a sortie"), yet none died: a broken plane turns for home
## at full speed (Air: morale < WAVER -> _turn_home) and a "go" hold point only covers COVER_R 10 tiles round it, so it
## was out of reach within a second, and the p1 planes never flew again. Chase: the weakest p1 plane within
## FWD_CHASE_R of the field whose goal is away from the field gets every forward squad with the fuel, the hold point
## re-aimed FWD_CHASE_LEAD tiles ahead of it along its way every 0.25 s (sent straight, not via q), until it is down or
## has landed. True while a chase runs (the raid and far logic wait).
func _fwd_chase(s, sqs: Dictionary, foes: Array, now: float) -> bool:
	var a = s.army
	var fb: Vector2i = fwd_port.berth
	var ch := []
	for f in foes:
		if int(f[3]) == chase_u:
			ch = f
			break
	if ch.is_empty():
		for f in foes:
			if Vessel.leg_len(fb, f[0]) <= FWD_RAID_R or Vessel.leg_len(fb, f[2]) > FWD_CHASE_R:
				continue
			if ch.is_empty() or int(f[1]) < int(ch[1]):
				ch = f
	if not ch.is_empty() and int(ch[3]) == chase_u and now - chase_t0 > FWD_CHASE_MAX:
		ch = []
	if ch.is_empty():
		if chase_u >= 0:
			var down: bool = chase_u >= a.n or a.state[chase_u] == AD.St.FREE or a.state[chase_u] == AD.St.DOWNED
			if chase_said < 40:
				chase_said += 1
				_say("ev role=%s chase of p1 plane %d ends after %.1f s: %s" % [role, chase_u, now - chase_t0,
					"it is down" if down else ("gave up" if now - chase_t0 > FWD_CHASE_MAX else "it landed or left")])
			chase_u = -1
			for sq in fwd_sqs:
				if sqs.has(sq) and bool(sqs[sq][3]):
					s.enqueue(CA.air_order(s.tick, sq, "home"))
					sent["air:chase_home"] = int(sent.get("air:chase_home", 0)) + 1
		return false
	var cu: int = int(ch[3])
	var here: Vector2i = ch[2]
	var hx: int = Defs.wrap_delta_sub(a.gx[cu], a.x[cu])
	var hy: int = a.gy[cu] - a.y[cu]
	var hl := sqrt(float(hx) * float(hx) + float(hy) * float(hy)) / 256.0
	var lead: Vector2i = ch[0]
	if hl > FWD_CHASE_LEAD:
		lead = Vector2i(posmod(here.x + roundi(hx / 256.0 / hl * FWD_CHASE_LEAD), Defs.WORLD_W),
			here.y + roundi(hy / 256.0 / hl * FWD_CHASE_LEAD))
	var went: Array = []
	for sq in fwd_sqs:
		if not sqs.has(sq):
			continue
		var need: int = (Vessel.leg_len(sqs[sq][0], lead) + Vessel.leg_len(lead, fb) + AirR.RESERVE + 20) * Vehicles.BURN_AIR
		if int(sqs[sq][1]) < need:
			continue
		s.enqueue(CA.air_order(s.tick, sq, "go", lead.x, lead.y))
		sent["air:chase"] = int(sent.get("air:chase", 0)) + 1
		went.append(sq)
	if went.is_empty():
		return false
	if cu != chase_u:
		chase_u = cu
		chase_t0 = now
		if chase_said < 40:
			chase_said += 1
			_say("ev role=%s forward squads %s chase p1 plane %d home: at %s (%d from the field), its goal %s, hp %d" % [
				role, str(went), cu, str(here), Vessel.leg_len(fb, here), str(ch[0]), int(ch[1])])
	return true

## A dry walkable tile 4-next to sailable water, near tile p.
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

## smoke16: a fresh forward fighter flew the rotating ops (patrol at p1's ground units, which picks no plane), came
## back with ~15 fuel and could never refuel there. So the forward squads only intercept: every 5 s, the nearest
## airborne p1 plane within reach gets a "go" (an F_AA plane on OP_GO attacks planes within Air.COVER_R of its point);
## with no plane up they wait on the ground with a full tank. _air_orders leaves these squads alone.
func _fwd_intercept(s, now: float) -> void:
	# smoke17: single intercepts 204-247 tiles out found nothing to shoot (fuel burns per tile: ~120 tiles of loiter,
	# and the order aimed where the p1 plane WAS). Now: aim at the p1 plane's goal (where it holds; Air._victim_ok
	# measures from our goal, COVER_R 10), pick the weakest one, and launch every full forward fighter together.
	var a = s.army
	var mf := AD.player_faction(0)
	var ef := AD.player_faction(1)
	var fb: Vector2i = fwd_port.berth
	var sqs := {}                # sq -> [tile, min fuel, F_AA, airborne]
	var foes: Array = []         # [goal tile, milli-hp, now tile] of airborne p1 planes
	for u in a.n:
		if a.state[u] == AD.St.FREE or a.state[u] == AD.St.DOWNED:
			continue
		var t := Vector2i(a.x[u] >> 8, a.y[u] >> 8)
		var up: bool = (a.flags[u] & AD.F_AIRBORNE) != 0
		if a.faction[u] == ef and up:
			foes.append([Vector2i(posmod(a.gx[u] >> 8, Defs.WORLD_W), a.gy[u] >> 8), int(a.hp[u]), t, u])
			continue
		if a.faction[u] != mf or a.mover[u] != AD.Mover.FLY or a.squad[u] < 0:
			continue
		var sq: int = a.squad[u]
		if not sqs.has(sq):
			sqs[sq] = [t, int(a.fuel[u]), false, false]
		sqs[sq][1] = mini(int(sqs[sq][1]), int(a.fuel[u]))
		sqs[sq][2] = bool(sqs[sq][2]) or (a.flags[u] & AD.F_AA) != 0
		sqs[sq][3] = bool(sqs[sq][3]) or up
	for sq in sqs:
		if not fwd_sqs.has(sq) and Vessel.leg_len(sqs[sq][0], fb) <= 2 and bool(sqs[sq][2]):
			fwd_sqs[sq] = true
			_say("ev role=%s forward squad %d (fuel %d) waits on the forward airfield to intercept" % [role, sq, int(sqs[sq][1])])
	if _fwd_chase(s, sqs, foes, now):
		return
	if foes.is_empty():
		return
	# smoke20: fighters fly ~0.77 tile a tick and burn 1 fuel a tile even while holding: 600 fuel is ~780 ticks up.
	# 148 tiles out left ~360 ticks over the target and the wave came back spent to a field that never refuels. So
	# fight over the field instead: p1's strike now goes for parked p0 planes (the field), and every forward squad
	# with the fuel holds over the raider's point (Air._victim_ok: planes within COVER_R of our goal).
	var raid := []
	for f in foes:
		var dg := Vessel.leg_len(fb, f[0])
		if dg <= FWD_RAID_R or Vessel.leg_len(fb, f[2]) <= FWD_RAID_R:
			if raid.is_empty() or dg < Vessel.leg_len(fb, raid[0]):
				raid = f
	if not raid.is_empty():
		var rp: Vector2i = raid[0] if Vessel.leg_len(fb, raid[0]) <= FWD_RAID_R else fb
		var rsent: Array = []
		for sq in fwd_sqs:
			if not sqs.has(sq):
				continue
			var need: int = (Vessel.leg_len(sqs[sq][0], rp) + Vessel.leg_len(rp, fb) + AirR.RESERVE + 40) * Vehicles.BURN_AIR
			if int(sqs[sq][1]) < need:
				continue
			var last: Array = fwd_icpt.get(sq, [])
			if not last.is_empty() and Vessel.leg_len(last[0], rp) <= 4 and now - float(last[1]) < 10.0:
				continue
			fwd_icpt[sq] = [rp, now]
			q.append([CA.air_order(0, sq, "go", rp.x, rp.y), "air:go"])
			rsent.append(sq)
		if not rsent.is_empty() and icpt_said < 24:
			icpt_said += 1
			_say("ev role=%s forward squads %s up on a raid: go to %s (raider at %s, its goal %s, hp %d, %d p1 planes up)" % [
				role, str(rsent), str(rp), str(raid[2]), str(raid[0]), int(raid[1]), foes.size()])
		return
	if not FWD_FAR:
		return
	var ready: Array = []        # full forward squads on the ground
	var flying: Array = []       # forward squads in the air with fuel left
	for sq in fwd_sqs:
		if not sqs.has(sq):
			continue
		if not bool(sqs[sq][3]) and int(sqs[sq][1]) >= FWD_READY_FUEL:
			ready.append(sq)
		elif bool(sqs[sq][3]):
			flying.append(sq)
	var all_in := fwd_stage == 9 or fwd_sqs.size() >= 3
	if flying.is_empty() and (ready.is_empty() or (not all_in and ready.size() < 3)):
		return
	# the weakest p1 plane whose hold point is within a full fighter's reach of the field (then the nearest)
	var reach := int((FWD_READY_FUEL / Vehicles.BURN_AIR - AirR.RESERVE) * 0.45)
	var best := []
	for f in foes:
		var d := Vessel.leg_len(fb, f[0])
		if d > reach:
			continue
		if best.is_empty() or int(f[1]) < int(best[1]) or (int(f[1]) == int(best[1]) and d < Vessel.leg_len(fb, best[0])):
			best = f
	if best.is_empty():
		if icpt_said < 12:
			icpt_said += 1
			_say("ev role=%s forward: %d p1 planes up, no hold point within reach %d of the field (nearest goal %d)" % [role,
				foes.size(), reach, Vessel.leg_len(fb, foes[0][0])])
		return
	var tgt: Vector2i = best[0]
	var sent: Array = []
	for sq in ready + flying:
		var here: Vector2i = sqs[sq][0]
		if sq in flying:
			var r := int((int(sqs[sq][1]) / Vehicles.BURN_AIR - AirR.RESERVE - Vessel.leg_len(tgt, fb)) * 0.9)
			if Vessel.leg_len(here, tgt) > r:
				continue           # not enough fuel to get there and back: leave it to come home
		var last: Array = fwd_icpt.get(sq, [])
		if not last.is_empty() and Vessel.leg_len(last[0], tgt) <= 4 and now - float(last[1]) < 15.0:
			continue
		fwd_icpt[sq] = [tgt, now]
		q.append([CA.air_order(0, sq, "go", tgt.x, tgt.y), "air:go"])
		sent.append(sq)
	if not sent.is_empty() and icpt_said < 16:
		icpt_said += 1
		_say("ev role=%s forward squads %s intercept: go to p1 plane's hold point %s (%d from the field, plane at %s, hp %d, %d up)" % [
			role, str(sent), str(tgt), Vessel.leg_len(fb, tgt), str(best[2]), int(best[1]), foes.size()])

## 300-min soak: planes_shot_down=0. p1's planes flew at the front destroyer's AA seconds after the front spawned, a
## minute before p0's forward fighters stood on their field. All four came home at 14-36 % hp, and a plane under 40 %
## is refused every sortie until an engineer mends it, so p1 never flew again. Now p1's planes stay parked from the
## front spawn until FWD_READY enemy planes are parked near p1's home (the forward field), at most FWD_WAIT_S, and while
## one is parked there both patrol and strike raid it instead of the destroyer.
const FWD_WAIT_S := 300.0
const FWD_READY := 3          # p0 gets one fresh fighter there every 45 s
const FWD_NEAR := 260         # tiles from p1's home: FWD_FROM_P1 is at most 200; p0's own airport is far beyond

func _air_orders(s, me: int, ports: Dictionary, now: float) -> void:
	var a = s.army
	var mf := AD.player_faction(me)
	var op: String = AIR_OPS[air_step % AIR_OPS.size()]
	var aps: Array = ports[DT.P_AIRPORT]
	if aps.is_empty():
		return
	var sqs := {}                # sq -> [tile, min fuel, armed]
	var foes: Array = []         # enemy (other player's) unit tiles
	var aa_foes: Array = []      # enemy F_AA units on the ground / water (the front destroyer): fly over them first
	var air_foes: Array = []     # enemy planes in the air: an F_AA squad's patrol / strike goes for them first
	var parked_foes: Array = []  # enemy planes on the ground (p0's forward field): p1's strike raids them first
	for u in a.n:
		if a.state[u] == AD.St.FREE or a.state[u] == AD.St.DOWNED:
			continue
		var t := Vector2i(a.x[u] >> 8, a.y[u] >> 8)
		if a.faction[u] != mf:
			if a.faction[u] == AD.player_faction(1 - me):
				foes.append(t)
				if (a.flags[u] & AD.F_AA) != 0 and (a.flags[u] & AD.F_AIRBORNE) == 0:
					aa_foes.append(t)
				if (a.flags[u] & AD.F_AIRBORNE) != 0:
					air_foes.append(t)
				elif a.mover[u] == AD.Mover.FLY:
					parked_foes.append(t)
			continue
		if a.mover[u] != AD.Mover.FLY or a.squad[u] < 0:
			continue
		var sq: int = a.squad[u]
		if not sqs.has(sq):
			sqs[sq] = [t, int(a.fuel[u]), false, false]
		sqs[sq][1] = mini(int(sqs[sq][1]), int(a.fuel[u]))
		sqs[sq][2] = bool(sqs[sq][2]) or int(a.dmg[u]) > 0
		sqs[sq][3] = bool(sqs[sq][3]) or (a.flags[u] & AD.F_AA) != 0
	var near_parked: Array = []
	if me == 1:
		near_parked = parked_foes.filter(func(f): return Vessel.leg_len(s.players[1].colony.home, f) <= FWD_NEAR)
		if front_at > 0.0 and now >= front_at and now < front_at + FWD_WAIT_S and near_parked.size() < FWD_READY and op != "home" and op != "base":
			_once("fwdwait", "ev role=%s planes wait on the ground for p0's forward field (%d squads)" % [role, sqs.size()])
			return
	var k := 0
	for sq in sqs:
		k += 1
		var here: Vector2i = sqs[sq][0]
		if fwd_sqs.has(sq):
			continue              # forward squads only intercept (_fwd_intercept)
		if op == "home":
			q.append([CA.air_order(0, sq, op), "air:" + op])
			continue
		var fwd := me == 0 and not fwd_port.is_empty()
		if op == "base" and fwd and Vessel.leg_len(here, fwd_port.berth) <= 2:
			continue              # a fresh forward fighter stays on the forward airport (no fuel to fly home)
		if op == "base":
			if k > 1:
				continue          # one squad a round: the other airport has 3 berths
			var hps: Array = aps.filter(func(p): return not fwd or int(p.id) != int(fwd_port.id))
			if hps.is_empty():
				continue
			var bp: Vector2i = hps[air_step / AIR_OPS.size() % hps.size()].berth
			q.append([CA.air_order(0, sq, op, bp.x, bp.y), "air:" + op])
			continue
		if op == "strike" and not bool(sqs[sq][2]):
			continue              # scouts carry no weapons (Air.E_ARMS)
		# fuel for out + back to the nearest own airport + the reserve, with a margin (air.gd E_FUEL)
		var home_d := 1 << 30
		for p in aps:
			home_d = mini(home_d, Vessel.leg_len(here, p.berth))
		var r := int((int(sqs[sq][1]) / Vehicles.BURN_AIR - AirR.RESERVE - home_d) * 0.4)
		if r < 4:
			_once("nofuel%d" % sq, "ev role=%s plane squad %d low on fuel (%d): no %s" % [role, sq, int(sqs[sq][1]), op])
			continue
		var tgt := Vector2i(-1, -1)
		if op == "strike" or op == "patrol" or (op == "go" and bool(sqs[sq][3]) and not air_foes.is_empty()):
			var bd := r + 1
			if me == 1 and (op == "strike" or not near_parked.is_empty()):
				# smoke20: p1 struck p0's soldiers by its own home, far from p0's forward fighters; raid the field so
				# the fight is over it (p0's fighters launch on the raid: _fwd_intercept)
				for f in (parked_foes if near_parked.is_empty() else near_parked):
					var d := Vessel.leg_len(here, f)
					if d < bd:
						bd = d
						tgt = f
				if tgt.x >= 0:
					_once("raid%d" % sq, "ev role=%s plane squad %d raids parked p0 planes at %s (%d tiles, reach %d)" % [role,
						sq, str(tgt), bd, r], 4)
			if bool(sqs[sq][3]) and tgt.x < 0:
				for f in air_foes:
					var d := Vessel.leg_len(here, f)
					if d < bd:
						bd = d
						tgt = f
			for f in (aa_foes if tgt.x < 0 else []):
				var d := Vessel.leg_len(here, f)
				if d < bd:
					bd = d
					tgt = f
			if tgt.x < 0:
				for f in foes:
					var d := Vessel.leg_len(here, f)
					if d < bd:
						bd = d
						tgt = f
		if tgt.x < 0:
			var ang := float(air_step * 3 + sq) * 1.1
			var rr := mini(r, 40)
			tgt = Vector2i(posmod(here.x + int(cos(ang) * rr), Defs.WORLD_W), clampi(here.y + int(sin(ang) * rr), 2, Defs.WORLD_H - 3))
		else:
			_once("airfoe%d%s" % [sq, op], "ev role=%s plane squad %d %s at enemy %s (%d tiles, reach %d)" % [role, sq, op, str(tgt),
				Vessel.leg_len(here, tgt), r], 2)
		q.append([CA.air_order(0, sq, op, tgt.x, tgt.y), "air:" + op])

## Player 0's and 1's land squads engage the other side's nearest squad; their warships sail at the other's ships.
func _front_orders(s, me: int) -> void:
	if s.players.size() < 2:
		return
	var mine: Dictionary = _squads(s, me)
	var theirs: Dictionary = _squads(s, 1 - me)
	var land: Array = []
	var tgt := Vector2i(-1, -1)
	var rode := {}
	for sq in riders:
		for r in riders[sq]:
			rode[int(r)] = true
	var why := {"rode": 0, "near_lc": 0, "far": 0}
	var dmin := 1 << 30
	for it in mine.land:
		if theirs.land.is_empty():
			continue
		if rode.has(int(it[0])):
			why.rode += 1
			continue
		var near := false
		for sh in mine.ship:
			near = near or (bool(sh[1]) and Defs.tile_dist(sh[2], it[1]) <= 3)
		var t := _nearest(it[1], theirs.land)
		dmin = mini(dmin, Defs.tile_dist(t, it[1]))
		if near or Defs.tile_dist(t, it[1]) > 25:
			why["near_lc" if near else "far"] += 1
			continue        # a rider by its landing craft, or a squad across the water at home ("too much water to swim")
		land.append(int(it[0]))
		tgt = t
	# smoke6: one engage in 20 min and casualties_p1=0; this line says each round why squads were left out
	_say("ev role=%s front round: %d own land squads, %d theirs, engage %d (left out rode=%d near_lc=%d far=%d, nearest %d)" % [
		role, mine.land.size(), theirs.land.size(), land.size(), why.rode, why.near_lc, why.far, dmin if dmin < 1 << 30 else -1])
	if tgt.x >= 0:
		q.append([Commands.army_order(0, land, "engage", tgt.x, tgt.y), "front:engage"])
	var ftgt := Vector2i(-1, -1)
	if not theirs.ship.is_empty():
		for it in mine.ship:
			if not bool(it[1]):
				ftgt = _nearest(it[2], theirs.ship)
				if Defs.tile_dist(ftgt, it[2]) <= 12 and Defs.tile_dist(ftgt, it[2]) >= 2:
					q.append([CA.ship_order(0, int(it[0]), [it[2], ftgt]), "front:sail"])
	_once("front%d" % (int(sent.get("front:engage", 0)) / 10), "ev role=%s front: %d land squads -> %s, ships %d vs %d" % [
		role, land.size(), str(tgt), mine.ship.size(), theirs.ship.size()], 1)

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

# --- the planner (one WaterRoute at a time, a slice per frame) ---------------------------------------------------

func _plan(s, from: Vector2i, to: Vector2i, deep: bool, max_len: int, cb: Callable) -> void:
	plan = WaterRoute.new(s.world, from, to, deep, max_len)
	plan_cb = cb
	plan_started = Time.get_ticks_msec()

func _plan_step() -> void:
	if plan == null:
		return
	if plan.step(3000) or Time.get_ticks_msec() - plan_started > 60000:
		var p = plan
		plan = null
		plan_cb.call(p.result if p.done else [], p.reason if p.done else "timed out")

# --- events: refusals pinned on the last command sent ------------------------------------------------------------

func _scan_events(s, me: int, now: float) -> void:
	var cur: Array = s.events
	if cur.size() == seen.size() and (cur.is_empty() or (cur[cur.size() - 1] == seen[seen.size() - 1] and cur[0] == seen[0])):
		return
	var to: Array = s.event_to
	var k := mini(cur.size(), seen.size())
	while k > 0:
		var ok := true
		for i in k:
			if cur[i] != seen[seen.size() - k + i]:
				ok = false
				break
		if ok:
			break
		k -= 1
	for i in range(k, cur.size()):
		var who := int(to[i]) if i < to.size() else -1
		if who != me and who != -1:
			continue
		var m := String(cur[i])
		var recent := now - last_tag_t < 6.0
		if recent and n_evlog < 80 and not m.begins_with("Can't") and (last_tag.begins_with("vessel") or last_tag.begins_with("line")
				or last_tag.begins_with("craft") or last_tag.begins_with("ship:board")):
			n_evlog += 1
			_once("evl:" + m.left(48), "ev role=%s event after %s: %s" % [role, last_tag, m])
		var tr_no := recent and (last_tag.begins_with("vessel") or last_tag.begins_with("line")) and (m.begins_with("No ")
				or m.begins_with("Not ") or m.begins_with("That ") or m.begins_with("Pick ") or m.begins_with("Water ")
				or m.begins_with("Route ") or m.begins_with("Open sea") or m.begins_with("A cargo"))
		if tr_no or m.begins_with("Can't recruit") or m.begins_with("Can't order that") or m.contains("line") and m.begins_with("Can't"):
			var tag := last_tag if now - last_tag_t < 6.0 else "?"
			refused[tag] = int(refused.get(tag, 0)) + 1
			_once("ref:" + tag, "ev role=%s refused %s: %s" % [role, tag, m])
	seen = cur.duplicate()

# --- samples: casualties, hits, refuels --------------------------------------------------------------------------

func _sample(s, me: int) -> void:
	var a = s.army
	var mf := AD.player_faction(me)
	for u in a.n:
		if a.state[u] == AD.St.FREE or a.faction[u] != mf or a.mover[u] != AD.Mover.FLY:
			continue
		var f: int = a.fuel[u]
		if fuel_seen.has(u) and f > int(fuel_seen[u]):
			cnt.refuels += 1
		fuel_seen[u] = f
	if me != 0:
		return
	var f0 := AD.player_faction(0)
	var f1 := AD.player_faction(1)
	for u in a.n:
		var st: int = a.state[u]
		var live := st != AD.St.FREE and st != AD.St.DOWNED
		if rows.has(u):
			var r: Array = rows[u]
			if not live or a.kind[u] != int(r[0]) or a.faction[u] != int(r[1]):
				rows.erase(u)
				cnt["casualties_p0" if int(r[1]) == f0 else "casualties_p1"] += 1
				if int(r[2]) == AD.Mover.FLY:
					cnt["planes_shot_down" if bool(r[3]) else "planes_lost"] += 1
				elif int(r[2]) == AD.Mover.SHIP:
					cnt.ships_sunk += 1
				if not live:
					continue
		if not live:
			continue
		var fac: int = a.faction[u]
		if fac != f0 and fac != f1:
			continue
		rows[u] = [a.kind[u], fac, a.mover[u], (a.flags[u] & AD.F_AIRBORNE) != 0]
		if a.mover[u] == AD.Mover.SHIP and a.hp[u] < a.hpmax[u] and not hit_rows.has(u):
			hit_rows[u] = true
			cnt.ships_hit += 1
		if a.state[u] == AD.St.FIGHT:
			cnt.front_fights += 1

# --- the host's hooks --------------------------------------------------------------------------------------------

## My ships sailing and planes in the air (for the drop / rejoin lines).
static func _mine(s, me: int) -> Dictionary:
	var a = s.army
	var fac := AD.player_faction(me)
	var out := {"ships": 0, "at_sea": 0, "planes": 0, "airborne": 0, "based": 0}
	if a == null:
		return out
	for u in a.n:
		if a.state[u] == AD.St.FREE or a.faction[u] != fac:
			continue
		if a.mover[u] == AD.Mover.SHIP:
			out.ships += 1
			out.at_sea += 1 if a.state[u] == AD.St.MOVE else 0
		elif a.mover[u] == AD.Mover.FLY:
			out.planes += 1
			out.airborne += 1 if (a.flags[u] & AD.F_AIRBORNE) != 0 else 0
			out.based += 1 if a.base[u] != 0 else 0
	return out

## Rejoin counters (rejoin_while_flying / _at_sea) need the leave line to show a plane airborne and a ship under way.
## Smoke3-5: p1 left at t=300 with every plane parked and every ship at anchor (the 30 s / 45 s order rounds had
## ended), so both stayed 0. server_soak calls pre_leave from leave_at-30 on and holds the leave (up to a cap) until
## moving() says yes: this sends the next ship round now and turns the air round to "go" (planes take off).
var pre_next := 0.0

func pre_leave(s, me: int, now: float) -> void:
	if navy_at < 0.0 or s == null or s.army == null or me < 0 or now < pre_next:
		return
	pre_next = now + 25.0
	var m := _mine(s, me)
	if m.planes > 0 and m.airborne == 0:
		var r := air_step % AIR_OPS.size()
		if r != 0:
			air_step += AIR_OPS.size() - r
		next_air = now
	if m.ships > 0 and m.at_sea == 0:
		next_ship = now
	_say("ev role=%s pre_leave t=%.1f ships=%d at_sea=%d planes=%d airborne=%d air_op=%s" % [role, now, m.ships,
		m.at_sea, m.planes, m.airborne, AIR_OPS[air_step % AIR_OPS.size()]])

## True when every kind this player has is moving (a plane airborne, a ship at sea); a kind it has none of passes.
func moving(s, me: int) -> bool:
	if navy_at < 0.0 or s == null or s.army == null or me < 0:
		return true
	var m := _mine(s, me)
	return (m.planes == 0 or m.airborne > 0) and (m.ships == 0 or m.at_sea > 0)

func moving_line(s, me: int, what: String, now: float) -> void:
	if navy_at < 0.0 or s == null or me < 0:
		return
	var m := _mine(s, me)
	_say("%s role=%s t=%.1f tick=%d ships=%d at_sea=%d planes=%d airborne=%d based=%d" % [what, role, now, int(s.tick),
		m.ships, m.at_sea, m.planes, m.airborne, m.based])

## Ship / plane rows (any faction) in St.MOVE: the judge's restart_mid_flight_same needs one in the "ended" dump.
func rows_moving(s) -> int:
	if navy_at < 0.0 or s == null or s.army == null:
		return 0
	var a = s.army
	var n := 0
	for u in a.n:
		if a.state[u] == AD.St.MOVE and (a.mover[u] == AD.Mover.SHIP or a.mover[u] == AD.Mover.FLY):
			n += 1
	return n

## Every ship / plane row: u:kind:fac:x:y:fuel:hp:state:vwp (the judge compares the restart's two dumps).
func dump(s, tag: String) -> void:
	if navy_at < 0.0 or s == null or s.army == null:
		return
	var a = s.army
	var parts: PackedStringArray = []
	for u in a.n:
		if a.state[u] == AD.St.FREE or (a.mover[u] != AD.Mover.SHIP and a.mover[u] != AD.Mover.FLY):
			continue
		parts.append("%d:%s:%d:%d:%d:%d:%d:%d:%d" % [u, AD.UNITS[a.kind[u]].id, a.faction[u], a.x[u], a.y[u], a.fuel[u],
			a.hp[u], a.state[u], a.vwp[u]])
	_say("dump role=%s tag=%s tick=%d n=%d rows=%s" % [role, tag, int(s.tick), parts.size(), ";".join(parts)])

func pvp_line(s, now: float) -> void:
	if navy_at < 0.0 or s == null or s.relations == null or s.players.size() < 2:
		return
	var r = s.relations
	var t := int(s.tick)
	var a = s.army
	var fight := [0, 0]
	var f0 := AD.player_faction(0)
	var f1 := AD.player_faction(1)
	if a != null:
		for u in a.n:
			if a.state[u] == AD.St.FIGHT:
				if a.faction[u] == f0:
					fight[0] += 1
				elif a.faction[u] == f1:
					fight[1] += 1
	_say("pvp t=%.0f tick=%d war=%s d01=%s d10=%s prot0=%s prot1=%s sh0=%s sh1=%s fight0=%d fight1=%d online1=%s" % [now, t,
		str(r.war(t)), str(r.can_damage(0, 1, t)), str(r.can_damage(1, 0, t)), str(r.protected(0, t)), str(r.protected(1, t)),
		str(r.shielded(0, t)), str(r.shielded(1, t)), fight[0], fight[1], str(bool(s.players[1].present))])

func counters_line(now: float) -> void:
	if navy_at < 0.0:
		return
	var parts: PackedStringArray = []
	for k in cnt:
		parts.append("%s=%d" % [k, int(cnt[k])])
	var tags: Array = sent.keys()
	tags.sort()
	for tg in tags:
		parts.append("sent.%s=%d" % [tg, int(sent[tg])])
	var rt: Array = refused.keys()
	rt.sort()
	for tg in rt:
		parts.append("refused.%s=%d" % [tg, int(refused[tg])])
	_say("cnt role=%s proc=%d t=%.0f %s" % [role, proc, now, " ".join(parts)])
