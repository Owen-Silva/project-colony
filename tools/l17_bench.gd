extends SceneTree
## v0.2.1 lane L17 bench (research/army-modern.md 9.3, army-plan.md 5). Measures, judges against the plan's budgets,
## never changes the sim. One "L17 <item> PASS|FAIL ..." line per judged item; raw numbers in l17_out/*.json.
##   godot --headless --path . -s tools/l17_bench.gd -- --mode=ladder [--units=400,1000,2000] [--ticks=900]
##       full Sim (60-person colony) + units/200 fights of 200 (militia/swordsman front, archers behind), ENGAGE.
##       Per rung: Sim.step and Army.tick mean / p99 / worst. Budget (army-plan 5): tick p99 < 33 ms, army p99 < 8 ms.
##   ... --mode=modern [--ticks=1800]
##       tools/l17_scenes.gd modern scene (200 infantry + 40 tanks + 20 artillery) firing for 60 s. Budget: army
##       share p99 < 8 ms. Also the 9.3 budget table asserted from the constants.
##   ... --mode=market [--days=10]
##       tools/l17_scenes.gd arms market scene (citizens Chill, 12 family shops, 8 open requests, 32 deals) for
##       --days game days (3x speed = 3 steps a frame: the same per-step cost, so it is run step by step). One
##       household review a shop every 60 ticks (round robin), timed with the market. Budgets: citizens + market
##       mean <= 0.10 ms and worst <= 0.40 ms a tick; the market slow tick (on phase) p99 < 0.02 ms.
##   ... --mode=oldsave --in=<v0.2.0 save json>
##       loads a save made at the v0.2.0 tag (tools/l17_compat.gd --mode=save), plays 600 ticks, saves and reloads.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Combat = preload("res://sim/army/combat.gd")
const Vehicles = preload("res://sim/army/vehicles.gd")
const MarketScr = preload("res://sim/army/arms_market.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Compat = preload("res://tools/l17_compat.gd")
const Scenes = preload("res://tools/l17_scenes.gd")

const TICK_BUDGET_US := 33000
const ARMY_BUDGET_US := 8000
const CIT_MEAN_US := 100.0
const CIT_WORST_US := 400
const SLOW_BUDGET_US := 20
const REVIEW_EVERY := 60

class TimedArmy extends "res://sim/army/army.gd":
	var acc_us := 0
	func tick(s) -> void:
		var t0 := Time.get_ticks_usec()
		super(s)
		acc_us += Time.get_ticks_usec() - t0

class TimedMarket extends "res://sim/army/arms_market.gd":
	var acc_us := 0
	var on := false
	var slow := PackedInt32Array()
	func slow_tick(t: int) -> void:
		var t0 := Time.get_ticks_usec()
		super(t)
		var d := Time.get_ticks_usec() - t0
		acc_us += d
		if on and t % SLOW_TICKS == SLOW_PHASE:
			slow.append(d)

var out := "l17_out"

func _init() -> void:
	var o := _opts()
	out = String(o.get("out", "l17_out"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://" + out) if not out.is_absolute_path() else out)
	var mode := String(o.get("mode", ""))
	match mode:
		"ladder":
			for u in String(o.get("units", "400,1000,2000")).split(","):
				_ladder(int(u), int(o.get("ticks", "900")))
		"modern":
			_consts()
			_modern(int(o.get("ticks", "1800")))
		"market":
			_market(int(o.get("days", "10")))
		"oldsave":
			_oldsave(String(o.get("in", "")))
		_:
			print("L17 bench FAIL unknown mode '%s'" % mode)
	quit(0)

func _opts() -> Dictionary:
	var d := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			d[kv[0]] = kv[1]
	return d

func _write(name: String, d: Dictionary) -> void:
	var f := FileAccess.open(out.path_join(name), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(d, "  "))
		f.close()

func _ms(us: float) -> String:
	return "%.3f" % (us / 1000.0)

func _pf(ok: bool) -> String:
	return "PASS" if ok else "FAIL"

# --- Ladder --------------------------------------------------------------------------------------------------

func _ladder(units: int, ticks: int) -> void:
	var fights := maxi(1, units / 200)
	var per := units / fights
	var s = Compat.colony60(77)
	var ta := TimedArmy.new()
	ta.attach(s)
	ta.sim = null
	s.army = ta
	for i in 600:
		s.step()
	var c = s.colony
	var as_scr = load("res://tools/army_scenarios.gd")
	var plan: Array = []
	var centers: Array = []
	for f in fights:
		var cx := posmod(int(c.home.x) + 160 + f * 130, Defs.WORLD_W)
		var cy := int(c.home.y)
		centers.append([cx, cy])
		as_scr.arena(s.world, cx, cy, 37, 26)
		for side in 2:
			var fac: int = AD.Faction.PLAYER if side == 0 else AD.Faction.BANDIT
			var n := per / 2 if side == 0 else per - per / 2
			var nsq := (n + 11) / 12
			var melee := (nsq * 7 + 9) / 10
			var left := n
			for i in nsq:
				var here := mini(12, left)
				left -= here
				var kind := "archer" if i >= melee else ("militia" if (i & 1) == 0 else "swordsman")
				var x0 := cx - 25 + (i % 10) * 5
				var y0 := cy + 3 + (i / 10) * 4 if side == 0 else cy - 6 - (i / 10) * 4
				s.enqueue({"type": "army_spawn", "tick": s.tick, "kind": kind, "faction": fac,
					"x": posmod(x0, Defs.WORLD_W), "y": y0, "n": here, "squad": -2})
				plan.append([cx, cy])
	s.enqueue({"type": "army_focus", "tick": s.tick, "points": centers.slice(0, AD.FOCUS_MAX)})
	s.step()
	for sq in plan.size():
		as_scr.order(ta, sq, AD.Op.ENGAGE, int(plan[sq][0]), int(plan[sq][1]), AD.Stance.AGGRESSIVE)
	for i in 59:
		s.step()
	var r := _timed(s, ta, ticks)
	var ok: bool = r.tick.p99 < TICK_BUDGET_US and r.army.p99 < ARMY_BUDGET_US
	var line := "L17 ladder-%d %s units=%d fights=%d live_end=%d tick mean/p99/worst=%s/%s/%s ms army mean/p99/worst=%s/%s/%s ms share=%.1f%% budget(tick p99<33, army p99<8)" % [
		units, _pf(ok), units, fights, ta.live, _ms(r.tick.mean), _ms(r.tick.p99), _ms(r.tick.worst),
		_ms(r.army.mean), _ms(r.army.p99), _ms(r.army.worst), r.share]
	print(line)
	r["units"] = units
	r["spawned_ok"] = plan.size() == ta.squads.n
	_write("ladder_%d.json" % units, r)

## Steps `ticks` times; Sim.step and army times per tick.
func _timed(s, ta, ticks: int) -> Dictionary:
	var tv := PackedInt32Array()
	var av := PackedInt32Array()
	tv.resize(ticks)
	av.resize(ticks)
	var peak_shells := 0
	for t in ticks:
		ta.acc_us = 0
		var t0 := Time.get_ticks_usec()
		s.step()
		tv[t] = Time.get_ticks_usec() - t0
		av[t] = ta.acc_us
		peak_shells = maxi(peak_shells, int(ta.shells_n))
	var ts := Compat.stats(tv)
	var ars := Compat.stats(av)
	return {"tick": ts, "army": ars, "share": 100.0 * ars.mean / maxf(1.0, ts.mean), "peak_shells": peak_shells,
		"live_end": int(ta.live)}

# --- Modern scene + constants ---------------------------------------------------------------------------------

func _consts() -> void:
	var rows := [
		["shells in flight", Combat.SHELLS_MAX == 512, "SHELLS_MAX=%d (512)" % Combat.SHELLS_MAX],
		["splash targets", AD.SPLASH_MAX == 8, "SPLASH_MAX=%d (8)" % AD.SPLASH_MAX],
		["splash radius", AD.SPLASH_R_MAX <= 2 * AD.SUB, "SPLASH_R_MAX=%d SUB=%d (<= 2 tiles)" % [AD.SPLASH_R_MAX, AD.SUB]],
		["indirect re-target", AD.RETARGET_TICKS >= 15, "RETARGET_TICKS=%d (no more often than every 15)" % AD.RETARGET_TICKS],
		["vehicle A*", Vehicles.PATHS_PER_TICK <= 4, "PATHS_PER_TICK=%d (<= 4)" % Vehicles.PATHS_PER_TICK],
		["fuel burn", Vehicles.BURN_WHEELED == 1 and Vehicles.BURN_TRACKED <= 2, "BURN wheeled=%d tracked=%d (one decrement a tile)" % [Vehicles.BURN_WHEELED, Vehicles.BURN_TRACKED]],
		["mg burst", _cd("machine_gunner") == 15, "machine_gunner cd=%d (one strike per 15-tick burst)" % _cd("machine_gunner")],
		["market slow tick", MarketScr.SLOW_TICKS == 30 and MarketScr.SLOW_PHASE % 30 > 12 and 750 % MarketScr.SLOW_TICKS == 0,
			"SLOW_TICKS=%d SLOW_PHASE=%d (30, off econ slots t%%750<=12)" % [MarketScr.SLOW_TICKS, MarketScr.SLOW_PHASE]],
		["market rows", MarketScr.OFFERS_MAX == 6 and MarketScr.REQUESTS_MAX == 8 and MarketScr.DEALS_MAX == 32,
			"OFFERS_MAX=%d REQUESTS_MAX=%d DEALS_MAX=%d (6/8/32)" % [MarketScr.OFFERS_MAX, MarketScr.REQUESTS_MAX, MarketScr.DEALS_MAX]],
	]
	for r in rows:
		print("L17 const-%s %s %s" % [String(r[0]).replace(" ", "-"), _pf(bool(r[1])), r[2]])

func _cd(kind: String) -> int:
	for row in AD.UNITS:
		if String(row.id) == kind:
			return int(row.cd)
	return -1

func _modern(ticks: int) -> void:
	var ta := TimedArmy.new()
	var m := Scenes.modern_sim(ta)
	var s = m.sim
	if int(m.spawned) != int(m.units):
		print("L17 modern FAIL spawned %d of %d units (%d squads)" % [m.spawned, m.units, ta.squads.n])
	var r := _timed(s, ta, ticks)
	var ok: bool = r.army.p99 < ARMY_BUDGET_US
	print("L17 modern %s units=%d live_end=%d ticks=%d army mean/p99/worst=%s/%s/%s ms tick mean/p99/worst=%s/%s/%s ms share=%.1f%% peak_shells=%d/%d budget(army p99<8)" % [
		_pf(ok), m.spawned, r.live_end, ticks, _ms(r.army.mean), _ms(r.army.p99), _ms(r.army.worst),
		_ms(r.tick.mean), _ms(r.tick.p99), _ms(r.tick.worst), r.share, r.peak_shells, Combat.SHELLS_MAX])
	print("L17 modern-shells %s peak=%d max=%d" % [_pf(r.peak_shells <= Combat.SHELLS_MAX), r.peak_shells, Combat.SHELLS_MAX])
	r["units"] = m.units
	r["spawned"] = m.spawned
	_write("modern.json", r)

# --- Arms market scene ----------------------------------------------------------------------------------------

func _market(days: int) -> void:
	HostColony.prof_on = true
	HostColony.prof_clock = Callable(Time, "get_ticks_usec")
	var tm := TimedMarket.new(null)
	var m := Scenes.market_sim(1, tm)
	var s = m.sim
	if String(m.why) != "":
		print("L17 market-setup FAIL %s" % m.why)
		return
	var shops: Array = m.shops
	print("L17 market-setup PASS shops=%d makers=%d offers=%d requests=%d deals=%d bids=%d pop=%d" % [shops.size(),
		tm.makers_n(), tm.offers_n(), tm.requests_n(), tm.deals_n(), tm.bids_n(), s.colony.population()])
	var ticks := days * Defs.DAY_TICKS
	var cit := PackedInt32Array()
	var mk := PackedInt32Array()
	var both := PackedInt32Array()
	cit.resize(ticks)
	mk.resize(ticks)
	both.resize(ticks)
	var low_deals := DEALS_LOW
	var refills := 0
	var rr := 0
	tm.on = true
	for t in ticks:
		tm.acc_us = 0
		HostColony.prof.fill(0)
		var tick: int = int(s.tick)
		if tick % REVIEW_EVERY == 0:       # one household review a shop every 60 ticks, round robin (timed)
			var t0 := Time.get_ticks_usec()
			tm.maker_review(int(shops[rr % shops.size()]))
			tm.acc_us += Time.get_ticks_usec() - t0
			rr += 1
		s.step()
		cit[t] = int(HostColony.prof[0])
		mk[t] = tm.acc_us
		both[t] = cit[t] + mk[t]
		if tick % Defs.DAY_TICKS == Defs.DAY_TICKS / 2:   # harness top-up, untimed: keep the scene at 32 + 8
			tm.on = false
			low_deals = mini(low_deals, tm.deals_n())
			refills += Scenes.fill(s, tm, shops)
			tm.on = true
	var sc := Compat.stats(cit)
	var sm := Compat.stats(mk)
	var sb := Compat.stats(both)
	var sl := Compat.stats(tm.slow)
	var ok_mean: bool = sb.mean <= CIT_MEAN_US
	var ok_worst: bool = sb.worst <= CIT_WORST_US
	print("L17 market-mean %s citizens+market mean=%s ms (<= 0.10) [citizens %s, market %s] pop=%d days=%d" % [
		_pf(ok_mean), _ms(sb.mean), _ms(sc.mean), _ms(sm.mean), s.colony.population(), days])
	print("L17 market-worst %s citizens+market worst=%s ms (<= 0.40) p99=%s [citizens worst %s p99 %s, market worst %s p99 %s]" % [
		_pf(ok_worst), _ms(sb.worst), _ms(sb.p99), _ms(sc.worst), _ms(sc.p99), _ms(sm.worst), _ms(sm.p99)])
	print("L17 market-slow %s slow tick mean/p99/worst=%s/%s/%s ms n=%d (p99 < 0.02) deals_end=%d low=%d refills=%d requests_end=%d" % [
		_pf(sl.p99 < SLOW_BUDGET_US), _ms(sl.mean), _ms(sl.p99), _ms(sl.worst), tm.slow.size(), tm.deals_n(), low_deals,
		refills, tm.requests_n()])
	_write("market.json", {"cit": sc, "market": sm, "both": sb, "slow": sl, "days": days, "pop": s.colony.population(),
		"deals_end": tm.deals_n(), "low_deals": low_deals, "refills": refills})

const DEALS_LOW := 1 << 30

# --- v0.2.0 save --------------------------------------------------------------------------------------------

func _oldsave(path: String) -> void:
	if not FileAccess.file_exists(path):
		print("L17 oldsave FAIL no save file at %s" % path)
		return
	var text := FileAccess.get_file_as_string(path)
	var meta = JSON.parse_string(FileAccess.get_file_as_string(path + ".meta.json"))
	var s = Sim.new()
	var err: String = SaveSystem.from_json(text, s)
	if err != "":
		print("L17 oldsave FAIL load error: %s" % err)
		return
	var c = s.colony
	var why := ""
	if meta is Dictionary:
		if int(s.tick) != int(meta.tick):
			why += " tick %d != %d" % [s.tick, int(meta.tick)]
		if c.population() != int(meta.pop):
			why += " pop %d != %d" % [c.population(), int(meta.pop)]
		if c.buildings.size() != int(meta.buildings):
			why += " buildings %d != %d" % [c.buildings.size(), int(meta.buildings)]
		if int(meta.army_live) >= 0 and int(s.army.live) != int(meta.army_live):
			why += " army %d != %d" % [s.army.live, int(meta.army_live)]
	for i in 600:
		s.step()
	var t2: String = SaveSystem.to_json(s, 1)
	var b = Sim.new()
	var e2: String = SaveSystem.from_json(t2, b)
	if e2 != "":
		why += " re-load error: %s" % e2
	elif b.state_hash() != s.state_hash():
		why += " re-save hash differs"
	print("L17 oldsave %s v0.2.0 save loaded tick=%d pop=%d buildings=%d army_live=%d, 600 ticks played, re-save round trip%s" % [
		_pf(why == ""), s.tick, c.population(), c.buildings.size(), s.army.live, why])
