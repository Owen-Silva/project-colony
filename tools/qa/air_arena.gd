extends SceneTree
## lane navy-n12 (Job B): the air arena repro. Headless, deterministic, one Sim per scenario (the world of
## tests/test_air.gd air_arena for player 0, plus player 1 founded 100-130 tiles away with its own finished airport).
## Every order is a real command (Sim.enqueue + apply_due, "by" = the ordering pid), the path the soak driver uses.
## Set-up only (never during a fight): tech (p1 gets what p0 has, so the eras match), finished airports, the berth
## count, protection days ended for both colonies (relations cols K_PROT_UNTIL; the soak gets there by playing 2+ days),
## and planes, ships and militia spawned with army_spawn (a plane spawn parks on an own airport berth: navy-n14).
##   godot --headless --path . -s tools/qa/air_arena.gd [-- --only=s2]
## Lines:
##   ARENA_SET <name> ...           the set-up of a scenario (positions, distances, pvp state)
##   ARENA_T <name> t=<tick> ...    a sample every SAMPLE ticks (target hp / morale, attacker fuel / morale / phase / target)
##   ARENA <name> result=killed@N|alive reason=<...> first_target=<t> first_shot=<t> shots=<n> hits=<n>
##       dmg_per_hit=<min/avg/max hp> hp=<start->end> fuel=<start->end> ...  (one per scenario, the verdict)
##   ARENA DONE scenarios=<n> kills=<n>

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CA = preload("res://sim/army/commands_army.gd")
const Commands = preload("res://sim/commands.gd")
const Air = preload("res://sim/army/air.gd")
const Rel = preload("res://sim/army/relations.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Walls = preload("res://sim/army/walls.gd")
const TA = preload("res://tests/test_air.gd")
const T = Defs.Terrain
const R = Defs.Res

const SAMPLE := 30
const MAX_FIGHT := 1500
const P1_OFFS := [Vector2i(0, 110), Vector2i(40, 100), Vector2i(-40, 100), Vector2i(0, -110), Vector2i(60, 80),
	Vector2i(-60, 80), Vector2i(0, 130), Vector2i(90, 60)]

var kills := 0
var nsc := 0
var hp_over := {}         # navy-af: --hp=fighter:240,bomber:450 sets those kinds' hp at spawn (a tuning sweep, one run)
var seed_v := 727272      # navy-af: --seed=N plays the scenarios on another world (TA.air_arena)

func _init() -> void:
	var only := ""
	for a in OS.get_cmdline_user_args():
		if String(a).begins_with("--only="):
			only = String(a).substr(7)
		elif String(a).begins_with("--seed="):
			seed_v = int(String(a).substr(7))
		elif String(a).begins_with("--hp="):
			for kv in String(a).substr(5).split(",", false):
				var pr := String(kv).split(":")
				if pr.size() == 2:
					hp_over[pr[0]] = int(pr[1])
	print("ARENA_SET run seed=%d hp_over=%s" % [seed_v, str(hp_over)])
	var t0 := Time.get_ticks_msec()
	for sc in ["s1_duel", "s1b_duel_hurt_foe", "s1c_duel_head_on", "s2_three_vs_bomber", "s3_patrol_vs_strike",
			"s4a_destroyer_vs_holding_fighter", "s4b_aagun_vs_holding_fighter", "s4c_destroyer_aagun_vs_bomber",
			"s5_chase_shaken_home"]:
		if only != "" and not String(sc).begins_with(only):
			continue
		call("_" + String(sc))
		nsc += 1
	print("ARENA DONE scenarios=%d kills=%d wall_ms=%d" % [nsc, kills, Time.get_ticks_msec() - t0])
	quit()

# --- World ---------------------------------------------------------------------------------------------------------

## One command through Sim.enqueue + apply_due (the soak's path). Returns the "Can't ..." refusals heard, "" = none.
func _cmd(s, cmd: Dictionary, by: int) -> String:
	s.events.clear()
	cmd["tick"] = s.tick
	if by != 0:
		cmd["by"] = by
	s.enqueue(cmd)
	s.apply_due()
	var out := ""
	for i in s.events.size():
		var e := String(s.events[i])
		if e.begins_with("Can't"):
			out += e + " "
	return out.strip_edges()

func _ring_find(s, p: Vector2i, rmax: int, want_water: bool) -> Vector2i:
	for r in rmax:
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var x := posmod(p.x + dx, Defs.WORLD_W)
				var y := p.y + dy
				if y < 2 or y >= Defs.WORLD_H - 2:
					continue
				var wet: bool = int(s.army.los.tile(x, y)) == T.WATER
				if wet == want_water:
					return Vector2i(x, y)
	return Vector2i(-1, -1)

func _land(s, p: Vector2i) -> Vector2i:
	return _ring_find(s, p, 12, false)

func _water(s, p: Vector2i) -> Vector2i:
	return _ring_find(s, p, 20, true)

## {s, c0, c1, h0, h1, port0, port1, berth0, berth1} or {} (with an ARENA ... setup_failed line).
func _world(name: String) -> Dictionary:
	var d := TA.air_arena(seed_v)
	var s = d[0]
	var c0 = d[1]
	var h0: Vector2i = d[2]
	var port0 := int(d[3])
	if port0 == 0:
		print("ARENA %s result=setup_failed reason=no p0 home airport" % name)
		return {}
	var p1 = null
	for off in P1_OFFS:
		var spot := _land(s, h0 + Vector2i(off))
		if spot.x < 0:
			continue
		p1 = s.add_player("Arena P1", String(s.players[0].civ), 1, spot)
		if p1 != null:
			break
	if p1 == null:
		print("ARENA %s result=setup_failed reason=no landing for p1" % name)
		return {}
	var c1 = p1.colony
	var h1: Vector2i = c1.home
	# p1 researches what p0 has (set-up): the same era, so combat.gd _era_ok (253) is not what the arena measures
	for id in c0.tech.done.keys():
		c1.tech.unlock(String(id))
	var era0: int = int(c0.tech.era())
	var era1: int = int(c1.tech.era())
	var bid1 := 0
	for r in range(8, 40, 2):
		for k in 16:
			var ang := TAU * k / 16.0
			var x := posmod(h1.x + int(round(cos(ang) * r)), Defs.WORLD_W)
			var y := h1.y + int(round(sin(ang) * r))
			bid1 = int(c1.place_checked("airport", x, y))
			if bid1 > 0:
				break
		if bid1 > 0:
			break
	if bid1 <= 0:
		print("ARENA %s result=setup_failed reason=no p1 airport spot round %s" % [name, str(h1)])
		return {}
	c1.debug_complete(bid1)
	s.step()
	var port1: int = int(s.transport.port_of_building(bid1))
	if port1 == 0:
		print("ARENA %s result=setup_failed reason=p1 airport %d has no port" % [name, bid1])
		return {}
	s.transport.port(port0).berths = 20
	s.transport.port(port1).berths = 20
	for pid in 2:
		s.relations.cols[pid * Rel.K_N + Rel.K_PROT_UNTIL] = 0
	s.relations.armed_at = 0
	s.step()
	var b0: Vector2i = s.transport.port(port0).berth
	var b1: Vector2i = s.transport.port(port1).berth
	var w := {"s": s, "c0": c0, "c1": c1, "h0": h0, "h1": h1, "port0": port0, "port1": port1, "berth0": b0, "berth1": b1}
	var r = s.relations
	print("ARENA_SET %s world h0=%s h1=%s berth0=%s berth1=%s berth_dist=%d era0=%d era1=%d war=%s d01=%s d10=%s diff=%d" % [
		name, str(h0), str(h1), str(b0), str(b1), Vessel.leg_len(b0, b1), era0, era1,
		str(r.war(s.tick)), str(r.can_damage(0, 1, s.tick)), str(r.can_damage(1, 0, s.tick)), int(r.difficulty)])
	return w

func _live_rows(s, kind: String, fac: int) -> Array:
	var out: Array = []
	var a = s.army
	var k: int = AD.kind_index(kind)
	for u in int(a.n):
		if a.state[u] != AD.St.FREE and a.state[u] != AD.St.DOWNED and a.kind[u] == k and a.faction[u] == fac:
			out.append(u)
	return out

## army_spawn n of `kind` for pid at tile p (planes park on that pid's nearest airport). The new rows, ascending.
func _spawn(w: Dictionary, kind: String, pid: int, p: Vector2i, n: int = 1) -> Array:
	var s = w.s
	var fac: int = AD.player_faction(pid)
	var before := _live_rows(s, kind, fac)
	var e := _cmd(s, CA.army_spawn(s.tick, kind, fac, p.x, p.y, n, -2), 0)
	s.step()
	var out: Array = []
	for u in _live_rows(s, kind, fac):
		if not (u in before):
			out.append(u)
	if out.size() != n:
		print("ARENA_SET spawn %s x%d pid %d at %s got %d rows %s" % [kind, n, pid, str(p), out.size(), e])
	if hp_over.has(kind):
		for u in out:
			s.army.hpmax[u] = int(hp_over[kind]) * AD.MILLI
			s.army.hp[u] = s.army.hpmax[u]
	return out

## navy-af: knock row u down to pct % of its hp (the crew's nerve follows on its next scan: morale.gd air_morale).
func _hurt(s, u: int, pct: int) -> void:
	s.army.hp[u] = int(s.army.hpmax[u]) * pct / 100

func _order(w: Dictionary, pid: int, u: int, op: String, p: Vector2i) -> String:
	var s = w.s
	var sq: int = s.army.squad[u]
	return _cmd(s, CA.air_order(s.tick, sq, op, p.x, p.y), pid)

func _tile(s, u: int) -> Vector2i:
	return Vector2i(int(s.army.x[u]) >> 8, int(s.army.y[u]) >> 8)

func _phase(s, u: int) -> int:
	return int(s.army.vwp[u]) >> 4

func _op(s, u: int) -> int:
	return int(s.army.vwp[u]) & 15

func _dist(a: Vector2i, b: Vector2i) -> int:
	return int(Vessel.leg_len(a, b))

## The tile `dist` tiles from `from` toward `to` (a straight line, x wraps).
func _toward(from: Vector2i, to: Vector2i, dist: int) -> Vector2i:
	var dx: int = Defs.wrap_dx(to.x, from.x)
	var dy := to.y - from.y
	var m := maxi(absi(dx), absi(dy))
	if m == 0:
		return from
	return Vector2i(posmod(from.x + dx * dist / m, Defs.WORLD_W), from.y + dy * dist / m)

func _step_until(s, k: int, cond: Callable) -> int:
	for i in k:
		if cond.call():
			return i
		s.step()
	return k if cond.call() else -1

func _wait_station(s, rows: Array, k: int) -> int:
	return _step_until(s, k, func():
		for u in rows:
			if s.army.state[u] == AD.St.FREE or _phase(s, u) != Air.PH_STATION:
				return false
		return true)

# --- The fight recorder ----------------------------------------------------------------------------------------------

## Steps the sim up to `max_t` ticks watching attackers `att` and targets `tgt` (rows); returns the record.
func _fight(name: String, w: Dictionary, att: Array, tgt: Array, max_t: int) -> Dictionary:
	var s = w.s
	var a = s.army
	var t0: int = s.tick
	var hp_prev := {}
	var kinds := {}
	for v in tgt:
		hp_prev[v] = int(a.hp[v])
		kinds[v] = int(a.kind[v])
	var fired_prev := {}
	for u in att:
		fired_prev[u] = int(a.fired[u])
	var u_first: int = att[0]
	var rec := {"first_target": -1, "first_shot": -1, "first_hit": -1, "shots": 0, "hits": 0, "dmg": [],
		"killed": -1, "hp0": int(a.hp[tgt[0]]) / 1000, "hp_end": -1,
		"fuel0": int(a.fuel[u_first]) if int(a.fuelmax[u_first]) > 0 else -1, "fuel_end": -1,
		"news": [], "targeted_by": {}, "fuel_low_home": -1, "ammo_home": -1, "tgt_home": -1,
		"min_dist": 1 << 30, "tgt_broke": -1, "att_broke": -1, "tgt_morale_min": 10000, "att_morale_min": 10000,
		"ticks": max_t}
	for i in max_t:
		s.step()
		var now: int = s.tick - t0
		for e in s.events:
			var es := String(e)
			if (es.contains("fuel") or es.contains("breaks off") or es.contains("shot down") or es.contains("crash")
					or es.contains("too badly hit")) and (rec.news as Array).size() < 8:
				(rec.news as Array).append("%d:%s" % [now, es])
		# targets
		var alive := 0
		for v in tgt:
			if int(hp_prev[v]) < 0:
				continue
			var gone: bool = a.state[v] == AD.St.FREE or a.state[v] == AD.St.DOWNED or int(a.kind[v]) != int(kinds[v])
			if gone:
				if int(rec.killed) < 0:
					rec.killed = now
				hp_prev[v] = -1
				continue
			alive += 1
			var hv: int = a.hp[v]
			if hv < int(hp_prev[v]):
				rec.hits = int(rec.hits) + 1
				(rec.dmg as Array).append(int(hp_prev[v]) - hv)
				if int(rec.first_hit) < 0:
					rec.first_hit = now
			hp_prev[v] = hv
			if int(a.vwp[v]) == 0 and int(rec.tgt_home) < 0 and (int(a.flags[v]) & AD.F_AIRBORNE) == 0:
				rec.tgt_home = now
			rec.tgt_morale_min = mini(int(rec.tgt_morale_min), int(a.morale[v]))
			if int(rec.tgt_broke) < 0 and int(a.fuelmax[v]) > 0 and int(a.morale[v]) < AD.WAVER \
					and _phase(s, v) == Air.PH_BACK:
				rec.tgt_broke = now
		# attackers
		for u in att:
			if a.state[u] == AD.St.FREE:
				continue
			var fu: int = a.fired[u]
			if fu != int(fired_prev[u]):
				fired_prev[u] = fu
				rec.shots = int(rec.shots) + 1
				if int(rec.first_shot) < 0:
					rec.first_shot = now
			var tv: int = a.target[u]
			if tv >= 0 and tv in tgt and not (u in tgt):
				if int(rec.first_target) < 0:
					rec.first_target = now
				(rec.targeted_by as Dictionary)[u] = true
			for v in tgt:
				if int(hp_prev[v]) >= 0 and v != u:
					var dd := _dist(_tile(s, u), _tile(s, v))
					if dd < int(rec.min_dist):
						rec.min_dist = dd
			if int(a.fuelmax[u]) > 0 and _phase(s, u) == Air.PH_BACK and int(rec.fuel_low_home) < 0 \
					and int(a.morale[u]) >= AD.WAVER and int(a.fuel[u]) < 200:
				rec.fuel_low_home = now
			if int(a.ammomax[u]) > 0 and int(a.ammo[u]) <= 0 and int(rec.ammo_home) < 0:
				rec.ammo_home = now
			if not (u in tgt):
				rec.att_morale_min = mini(int(rec.att_morale_min), int(a.morale[u]))
				if int(rec.att_broke) < 0 and int(a.fuelmax[u]) > 0 and int(a.morale[u]) < AD.WAVER \
						and _phase(s, u) == Air.PH_BACK:
					rec.att_broke = now
		if now % SAMPLE == 0 and now <= 60 * SAMPLE:
			var v0: int = tgt[0]
			var line := "t=%d" % now
			if int(hp_prev[v0]) >= 0:
				line += " tgt_hp=%d tgt_mor=%d tgt_at=%s tgt_op=%d/%d" % [int(a.hp[v0]) / 1000, int(a.morale[v0]),
					str(_tile(s, v0)), _op(s, v0), _phase(s, v0)]
			else:
				line += " tgt=down"
			for u in att:
				if a.state[u] == AD.St.FREE or u == v0:
					if u == v0:
						line += " fuel=%d" % int(a.fuel[u])
					continue
				line += " | u%d at=%s fuel=%d mor=%d op=%d/%d tgt=%d ammo=%d d=%d" % [u, str(_tile(s, u)), int(a.fuel[u]),
					int(a.morale[u]), _op(s, u), _phase(s, u), int(a.target[u]), int(a.ammo[u]),
					_dist(_tile(s, u), _tile(s, v0)) if int(hp_prev[v0]) >= 0 else -1]
			print("ARENA_T %s %s" % [name, line])
		if alive == 0:
			rec.ticks = now
			break
		# every attacker parked and every target parked: nothing more will happen
		var any_up := false
		for u in att:
			if a.state[u] != AD.St.FREE and (int(a.vwp[u]) != 0 or int(a.mover[u]) != AD.Mover.FLY):
				any_up = true
		for v in tgt:
			if int(hp_prev[v]) >= 0 and int(a.vwp[v]) != 0:
				any_up = true
		if not any_up and now > 60:
			rec.ticks = now
			break
	for v in tgt:
		if int(hp_prev[v]) >= 0:
			rec.hp_end = int(a.hp[v]) / 1000
	if a.state[u_first] != AD.St.FREE and int(a.fuelmax[u_first]) > 0:
		rec.fuel_end = int(a.fuel[u_first])
	return rec

func _verdict(name: String, rec: Dictionary, why_never: String, extra: String = "") -> void:
	var dm: Array = rec.dmg
	var mn := 0
	var mx := 0
	var sum := 0
	for x in dm:
		var xi := int(x)
		mn = xi if mn == 0 or xi < mn else mn
		mx = maxi(mx, xi)
		sum += xi
	var avg: int = sum / dm.size() if dm.size() > 0 else 0
	var res := ""
	var reason := ""
	if int(rec.killed) >= 0:
		res = "killed@%d" % int(rec.killed)
		reason = "-"
		kills += 1
	else:
		res = "alive"
		if int(rec.tgt_broke) >= 0:
			reason = "target_shaken_broke_off@%d(morale<WAVER=%d; air.gd _check, morale.gd air_morale)" % [
				int(rec.tgt_broke), AD.WAVER]
		elif int(rec.att_broke) >= 0:
			reason = "attacker_shaken_broke_off@%d(air.gd _check, morale.gd air_morale)" % int(rec.att_broke)
		elif int(rec.first_target) < 0 and int(rec.shots) == 0:
			reason = "never_targeted(%s)" % why_never
		elif int(rec.shots) == 0:
			reason = "never_in_range(min_dist=%d tiles; air.gd _engage chase)" % int(rec.min_dist)
		elif int(rec.hits) == 0:
			reason = "blows_land_nothing(shots=%d; combat.gd strike gates, _pvp_lands)" % \
				int(rec.shots)
		elif int(rec.fuel_low_home) >= 0:
			reason = "out_of_fuel(turned_home@%d; air.gd _check bingo)" % int(rec.fuel_low_home)
		elif int(rec.ammo_home) >= 0:
			reason = "out_of_ammo@%d" % int(rec.ammo_home)
		elif int(rec.tgt_home) >= 0:
			reason = "target_outran(landed_home@%d; air.gd _victim_ok)" % int(rec.tgt_home)
		else:
			reason = "lost_target_or_time_up(ticks=%d; air.gd _victim_ok)" % int(rec.ticks)
	print(("ARENA %s result=%s reason=%s first_target=%d first_shot=%d first_hit=%d shots=%d hits=%d dmg_per_hit=%d/%d/%d"
		+ " hp=%d->%d fuel=%d->%d min_dist=%d ticks=%d mor_min=%d/%d targeted_by=%s news=%s %s") % [
		name, res, reason, int(rec.first_target), int(rec.first_shot), int(rec.first_hit), int(rec.shots), int(rec.hits),
		mn / 1000, avg / 1000, mx / 1000, int(rec.hp0), int(rec.hp_end), int(rec.fuel0), int(rec.fuel_end),
		int(rec.min_dist), int(rec.ticks), int(rec.tgt_morale_min), int(rec.att_morale_min),
		str((rec.targeted_by as Dictionary).keys()), str(rec.news), extra])

# --- Scenarios ---------------------------------------------------------------------------------------------------------

## 1: one p0 fighter vs one p1 fighter, both airborne and holding 20 tiles apart, then p0's ordered "go" at the foe.
func _s1_duel() -> void:
	var n := "s1_duel"
	var w := _world(n)
	if w.is_empty():
		return
	var s = w.s
	var b0: Vector2i = w.berth0
	var b1: Vector2i = w.berth1
	var m := _toward(b0, b1, _dist(b0, b1) / 2)
	var p := _toward(m, b0, 20)
	var fa := _spawn(w, "fighter", 0, b0)
	var fb := _spawn(w, "fighter", 1, b1)
	if fa.is_empty() or fb.is_empty():
		print("ARENA %s result=setup_failed reason=spawn p0=%d p1=%d" % [n, fa.size(), fb.size()])
		return
	var ua: int = fa[0]
	var ub: int = fb[0]
	var e1 := _order(w, 1, ub, "go", m)
	var e0 := _order(w, 0, ua, "go", p)
	var k := _wait_station(s, [ua, ub], 600)
	print("ARENA_SET %s meet=%s hold0=%s sep=%d orders='%s|%s' both_on_station_after=%d fuel0=%d fuel1=%d" % [n, str(m),
		str(p), _dist(_tile(s, ua), _tile(s, ub)), e0, e1, k, int(s.army.fuel[ua]), int(s.army.fuel[ub])])
	var e := _order(w, 0, ua, "go", _tile(s, ub))
	if e != "":
		print("ARENA_SET %s attack order refused: %s" % [n, e])
	var rec := _fight(n, w, [ua], [ub], MAX_FIGHT)
	_verdict(n, rec, "attacker never picked it: air.gd _pick within COVER_R of its go point",
		"attacker_hp_left=%d" % (int(s.army.hp[ua]) / 1000 if s.army.state[ua] != AD.St.FREE else -1))

## 1b (navy-af): s1 with the foe already hit (half its hp): the duel is lopsided, the hurt one should fall or run.
func _s1b_duel_hurt_foe() -> void:
	_duel("s1b_duel_hurt_foe", 50, false)

## 1c (navy-af): both fighters are ordered "go" at each other's tile (head on), neither hurt.
func _s1c_duel_head_on() -> void:
	_duel("s1c_duel_head_on", 100, true)

func _duel(n: String, foe_pct: int, both: bool) -> void:
	var w := _world(n)
	if w.is_empty():
		return
	var s = w.s
	var b0: Vector2i = w.berth0
	var b1: Vector2i = w.berth1
	var m := _toward(b0, b1, _dist(b0, b1) / 2)
	var p := _toward(m, b0, 20)
	var fa := _spawn(w, "fighter", 0, b0)
	var fb := _spawn(w, "fighter", 1, b1)
	if fa.is_empty() or fb.is_empty():
		print("ARENA %s result=setup_failed reason=spawn p0=%d p1=%d" % [n, fa.size(), fb.size()])
		return
	var ua: int = fa[0]
	var ub: int = fb[0]
	_order(w, 1, ub, "go", m)
	_order(w, 0, ua, "go", p)
	var k := _wait_station(s, [ua, ub], 600)
	if foe_pct < 100:
		_hurt(s, ub, foe_pct)
	# head-on: both are sent at the same point halfway between them (two "go"s at each other's tile only swap places)
	var mid := _toward(_tile(s, ua), _tile(s, ub), _dist(_tile(s, ua), _tile(s, ub)) / 2)
	var e := _order(w, 0, ua, "go", mid if both else _tile(s, ub))
	var e2 := _order(w, 1, ub, "go", mid) if both else ""
	print("ARENA_SET %s sep=%d on_station_after=%d foe_hp_pct=%d head_on=%s orders='%s|%s'" % [n,
		_dist(_tile(s, ua), _tile(s, ub)), k, foe_pct, str(both), e, e2])
	var rec := _fight(n, w, [ua], [ub], MAX_FIGHT)
	_verdict(n, rec, "attacker never picked it: air.gd _pick", "attacker_hp_left=%d attacker_broke=%d" % [
		int(s.army.hp[ua]) / 1000 if s.army.state[ua] != AD.St.FREE else -1, int(rec.att_broke)])

## 5 (navy-af): a p1 fighter badly hit (30% hp, nerve gone) breaks off home from its hold; a fresh p0 fighter holding
## 15 tiles off is ordered "go" at it: the chaser should shoot it down on the way home.
func _s5_chase_shaken_home() -> void:
	var n := "s5_chase_shaken_home"
	var w := _world(n)
	if w.is_empty():
		return
	var s = w.s
	var b0: Vector2i = w.berth0
	var b1: Vector2i = w.berth1
	var m := _toward(b0, b1, _dist(b0, b1) / 2)
	var p := _toward(m, b0, 15)
	var fa := _spawn(w, "fighter", 0, b0)
	var fb := _spawn(w, "fighter", 1, b1)
	if fa.is_empty() or fb.is_empty():
		print("ARENA %s result=setup_failed reason=spawn p0=%d p1=%d" % [n, fa.size(), fb.size()])
		return
	var ua: int = fa[0]
	var ub: int = fb[0]
	_order(w, 1, ub, "go", m)
	_order(w, 0, ua, "go", p)
	var k := _wait_station(s, [ua, ub], 600)
	var e := _order(w, 0, ua, "go", _tile(s, ub))
	var lk := _step_until(s, 300, func(): return int(s.army.target[ua]) == ub)    # the chaser has it locked
	_hurt(s, ub, 30)
	s.army.morale[ub] = AD.WAVER - 500
	var j := _step_until(s, 40, func(): return _op(s, ub) == Air.OP_HOME or _phase(s, ub) == Air.PH_BACK)
	print("ARENA_SET %s sep=%d on_station_after=%d locked_after=%d foe_turned_home_after=%d op=%d phase=%d order='%s'" % [
		n, _dist(_tile(s, ua), _tile(s, ub)), k, lk, j, _op(s, ub), _phase(s, ub), e])
	var rec := _fight(n, w, [ua], [ub], MAX_FIGHT)
	_verdict(n, rec, "the chaser never picked the fleeing plane: air.gd _pick / _victim_ok", "foe_was_home_bound=%s" % str(j >= 0))

## 2: three p0 fighters holding a point; a p1 bomber flies a strike past it at p0 militia 15 tiles beyond.
func _s2_three_vs_bomber() -> void:
	_bomber_run("s2_three_vs_bomber", "go", 3)

## 3: one p0 fighter on PATROL over the point (no order at the bomber); the same strike flies over it.
func _s3_patrol_vs_strike() -> void:
	_bomber_run("s3_patrol_vs_strike", "patrol", 1)

func _bomber_run(n: String, op: String, nf: int) -> void:
	var w := _world(n)
	if w.is_empty():
		return
	var s = w.s
	var b0: Vector2i = w.berth0
	var b1: Vector2i = w.berth1
	var q := _land(s, _toward(b0, b1, 12))      # p0's militia, 12 tiles out from p0's field toward p1
	if q.x < 0:
		print("ARENA %s result=setup_failed reason=no land for the militia" % n)
		return
	var p := _toward(q, b1, 15)                 # the hold / patrol point: on the bomber's line, 15 tiles before q
	var fs := _spawn(w, "fighter", 0, b0, nf)
	var bm := _spawn(w, "bomber", 1, b1)
	var mil := _spawn(w, "militia", 0, q, 4)
	if fs.size() != nf or bm.is_empty():
		print("ARENA %s result=setup_failed reason=spawn fighters=%d bomber=%d" % [n, fs.size(), bm.size()])
		return
	var ub: int = bm[0]
	var u0: int = fs[0]
	var e0 := _order(w, 0, u0, op, p)
	var k := -1
	if op == "go":
		k = _wait_station(s, fs, 400)
	else:
		k = _step_until(s, 400, func(): return _dist(_tile(s, u0), p) <= 2)
	var e1 := _order(w, 1, ub, "strike", q)
	print(("ARENA_SET %s militia=%s(%d) point=%s fighters=%s op=%s ready_after=%d bomber_from=%s bomber_to_point=%d"
		+ " point_to_q=%d orders='%s|%s'") % [n, str(q), mil.size(), str(p), str(fs), op, k, str(b1), _dist(b1, p),
		_dist(p, q), e0, e1])
	var rec := _fight(n, w, fs, [ub], MAX_FIGHT)
	var why := "the patrol never picked it: air.gd tick patrol _engage, _pick_disc COVER_R round the plane" \
		if op == "patrol" else "bomber never inside COVER_R of the hold point on a scan tick: air.gd _pick"
	var mil_left := 0
	for u in mil:
		mil_left += 1 if s.army.state[u] != AD.St.FREE and s.army.state[u] != AD.St.DOWNED else 0
	_verdict(n, rec, why, "militia_left=%d/%d" % [mil_left, mil.size()])

## 4a: a p0 destroyer at sea; a p1 fighter holds ("go") over a point 2 tiles from it.
func _s4a_destroyer_vs_holding_fighter() -> void:
	var n := "s4a_destroyer_vs_holding_fighter"
	var w := _world(n)
	if w.is_empty():
		return
	var s = w.s
	var h0: Vector2i = w.h0
	var wt := _water(s, h0 + Vector2i(13, 10))
	var ds := _spawn(w, "destroyer", 0, wt)
	var fb := _spawn(w, "fighter", 1, w.berth1)
	if ds.is_empty() or fb.is_empty():
		print("ARENA %s result=setup_failed reason=spawn destroyer=%d fighter=%d at %s" % [n, ds.size(), fb.size(), str(wt)])
		return
	var ud: int = ds[0]
	var uf: int = fb[0]
	var pt := _tile(s, ud) + Vector2i(0, 2)
	var e := _order(w, 1, uf, "go", pt)
	print("ARENA_SET %s destroyer=%s(row %d rng=%d tiles) fighter_point=%s order='%s'" % [n, str(_tile(s, ud)), ud,
		int(s.army.rng[ud]) / AD.SUB, str(pt), e])
	var rec := _fight(n, w, [ud], [uf], MAX_FIGHT)
	_verdict(n, rec, "the destroyer's AA never fired (air.gd _aa: AA_R, HOS, ready, rounds)",
		"destroyer_ammo=%d" % int(s.army.ammo[ud]))

## 4b: a p0 AA gun (wall command "aa_gun", + a radar post) by p0's home; a p1 fighter holds over a point 2 tiles off.
func _s4b_aagun_vs_holding_fighter() -> void:
	var n := "s4b_aagun_vs_holding_fighter"
	var w := _world(n)
	if w.is_empty():
		return
	var s = w.s
	var g := _place_aa(w, n)
	if g.x < 0:
		return
	var fb := _spawn(w, "fighter", 1, w.berth1)
	if fb.is_empty():
		print("ARENA %s result=setup_failed reason=spawn fighter" % n)
		return
	var uf: int = fb[0]
	var pt := g + Vector2i(2, 0)
	var e := _order(w, 1, uf, "go", pt)
	print("ARENA_SET %s aa_gun=%s fighter_point=%s order='%s'" % [n, str(g), str(pt), e])
	# the gun has no army row: the fighter is watched as both sides (its fuel, and the hits the gun lands on it)
	var rec := _fight(n, w, [uf], [uf], MAX_FIGHT)
	rec.first_target = rec.first_hit
	rec.shots = rec.hits
	_verdict(n, rec, "the AA gun never landed a hit (defences.gd:120 GUN_CLS, GUN_AA row; radar reach 107)",
		"note=gun_shots_counted_as_hits")

## 4c: destroyer + AA gun + militia by p0's home; a p1 bomber strikes the militia (flies in, bombs, flies home).
func _s4c_destroyer_aagun_vs_bomber() -> void:
	var n := "s4c_destroyer_aagun_vs_bomber"
	var w := _world(n)
	if w.is_empty():
		return
	var s = w.s
	var h0: Vector2i = w.h0
	var g := _place_aa(w, n)
	var wt := _water(s, h0 + Vector2i(13, 10))
	var ds := _spawn(w, "destroyer", 0, wt)
	var q := _land(s, _tile(s, ds[0]) + Vector2i(4, 0)) if not ds.is_empty() else Vector2i(-1, -1)
	if ds.is_empty() or q.x < 0:
		print("ARENA %s result=setup_failed reason=destroyer=%d militia_spot=%s" % [n, ds.size(), str(q)])
		return
	var mil := _spawn(w, "militia", 0, q, 4)
	var bm := _spawn(w, "bomber", 1, w.berth1)
	if bm.is_empty():
		print("ARENA %s result=setup_failed reason=spawn bomber" % n)
		return
	var ud: int = ds[0]
	var ub: int = bm[0]
	var e := _order(w, 1, ub, "strike", q)
	print("ARENA_SET %s destroyer=%s aa_gun=%s militia=%s(%d) order='%s' bomber_dist=%d" % [n, str(_tile(s, ud)), str(g),
		str(q), mil.size(), e, _dist(w.berth1, q)])
	var rec := _fight(n, w, [ud], [ub], MAX_FIGHT)
	var mil_left := 0
	for u in mil:
		mil_left += 1 if s.army.state[u] != AD.St.FREE and s.army.state[u] != AD.St.DOWNED else 0
	_verdict(n, rec, "neither the destroyer nor the gun hit the bomber (shots counts the destroyer only)",
		"militia_left=%d/%d" % [mil_left, mil.size()])

## The AA gun + a radar post placed by p0's own wall command near its home. Returns the gun tile or (-1, -1).
func _place_aa(w: Dictionary, n: String) -> Vector2i:
	var s = w.s
	var h0: Vector2i = w.h0
	var c0 = w.c0
	# navy-af: pay what the two pieces really cost (Defs.BUILDINGS_ARMY: iron, parts and STEEL), x5 for retries
	for piece in ["aa_gun", "radar_post"]:
		var cost: Array = Defs.BUILDINGS_ARMY[piece].cost
		for i in cost.size():
			c0.stock[i] += int(cost[i]) * 5
	var gun := Vector2i(-1, -1)
	var last := ""
	for off in [Vector2i(-6, 6), Vector2i(6, 6), Vector2i(-6, -6), Vector2i(6, -6), Vector2i(0, 8), Vector2i(-8, 0),
			Vector2i(8, 0), Vector2i(0, -8), Vector2i(-10, 4), Vector2i(4, 10)]:
		var t := _land(s, h0 + Vector2i(off))
		if t.x < 0:
			continue
		last = _cmd(s, Commands.wall(s.tick, t.x, t.y, t.x, t.y, "aa_gun"), 0)
		if int(c0.walls.kind_at(t.x, t.y)) == Walls.AA_GUN:
			gun = t
			break
	if gun.x < 0:
		print("ARENA %s result=setup_failed reason=no aa_gun placed (last: %s)" % [n, last])
		return gun
	var radar := "no radar"
	for off in [Vector2i(-2, 0), Vector2i(2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
		var t: Vector2i = gun + Vector2i(off)
		var e := _cmd(s, Commands.wall(s.tick, t.x, t.y, t.x, t.y, "radar_post"), 0)
		if int(c0.walls.kind_at(t.x, t.y)) == Walls.RADAR:
			radar = "radar at %s" % str(t)
			break
		radar = "no radar (%s)" % e
	s.step()
	print("ARENA_SET %s aa_gun placed %s (%s)" % [n, str(gun), radar])
	return gun
