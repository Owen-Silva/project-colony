extends SceneTree
## QA night Q3 (lane qa1-progress): can a sensible player progress through stages 1, 2 and 3 from a NEW world?
## Headless. The world starts on the title's own path (Sim.new_game + set_difficulty at tick 0, as main.gd
## start_new_game), so civs, families, trade and hauling all run. The scripted good player is tests/test_stage3_pacing.gd
## S3Player (on tests/test_balance.gd Player): it plays with the sim's own commands only (place, set_workers, research,
## rules, hero moves). On top this runner:
##   - records the game minute (and pop, hunger, deaths, stock) of every milestone (MS lines);
##   - queues the WHOLE tech tree once the player has queued its own stage 3 research (after its picks);
##   - lays one road with the sim's road command between a storage and the iron mine once the player's own plan is
##     done and Roads is researched, and checks the tiles are paved and stone was paid;
##   - stuck detection: no new milestone or newly finished building KIND (research nodes and points count only after
##     the first part) for --stuck game min = STUCK
##     (settlers and more of the same buildings are not stage progress: seed 7 grew to 20 people while stage 3 sat), with a
##     concrete WHY (what the player wanted next and what it was short of, storage, idle colonists, open sites and what
##     they wait for, unreachable buildings, research state, recent sim events); keeps going until --give_up min
##     stuck in a row, the colony dies, everything is done, or --cap;
##   - determinism: a second Sim from the same seed is fed the very same commands tick by tick up to --det game min,
##     state_hash compared every 150 ticks;
##   - save/load: at the first tick with power on and the machine shop staffed and powered, SaveSystem.to_json ->
##     from_json into a second Sim, which then gets the same commands for --hold game min (hash every 10 ticks);
##     plus a semantic compare (to_dict through JSON) right after the load and at the end.
## One "PROGRESS seed=.. diff=.. milestones=[id@min,...] stuck=[...] end=..." line per run; progress_s<seed>_<diff>.json
## in --out (rewritten every 10 game min, so a killed run keeps its partial result).
## godot --headless --path . -s tools/qa/progress.gd -- --seeds=1,7,11 --diff=chill|hard|peaceful --cap=180
##   [--out=qa_out] [--stuck=15] [--give_up=60] [--det=20] [--hold=3] [--wall=<real s>] [--trace=10]
##   [--save_at=<game min>: force the save/load check at that minute instead of at power on]
## Cloud: tools/qa/cloud_progress.sh.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Tech = preload("res://sim/tech.gd")
const Industry = preload("res://sim/industry.gd")
const S3 = preload("res://tests/test_stage3_pacing.gd")
const TB = preload("res://tests/test_balance.gd")
const R = Defs.Res

const MIN := 1800
const BASE_MS := ["planks", "settler", "house", "stage2_bld", "research_pts", "bread", "cloth", "stage3", "ore", "coal",
	"iron", "power_on", "shop_built", "part", "rule", "road"]
## "First stage 2 building": the first finished production-chain or stage 2 building (houses are their own milestone).
const STAGE2 := ["farm", "ranch", "mill", "bakery", "weaver", "mason", "stone_house", "warehouse"]
## state_array() element names (sim.gd); elements past these are the optional orders / ground / families / trade.
const SA_NAMES := ["seed", "tick", "hero_x", "hero_y", "prev_x", "prev_y", "move_dx", "move_dy", "paused", "speed",
	"rng.state", "queue.size", "difficulty", "hero_gather", "hero_work", "colony.canonical", "world.diffs", "day_time",
	"day", "storm_t", "storm_next", "hero_hp", "hero_down", "hero_calm", "hero_cold", "hero_cd", "hero_swing",
	"hero_guard", "hero_stuck", "attack_on", "attack_id", "game_over", "creatures", "explored.size", "gait", "pack",
	"explore"]

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return def

func _init() -> void:
	var seeds: Array = []
	for x in _arg("seeds", "7").split(","):
		if x.strip_edges() != "":
			seeds.append(int(x))
	var dn := _arg("diff", "chill").to_lower()
	var diff: int = Defs.Difficulty.CHILL
	if dn == "hard":
		diff = Defs.Difficulty.HARD
	elif dn == "peaceful":
		diff = Defs.Difficulty.PEACEFUL
	var out := _arg("out", "qa_out")
	if not out.is_absolute_path():
		out = ProjectSettings.globalize_path("res://" + out)
	DirAccess.make_dir_recursive_absolute(out)
	for sd in seeds:
		var p = PP.new(sd, diff)
		p.dname = dn
		p.out_dir = out
		p.cap_ticks = int(_arg("cap", "180")) * MIN
		p.stuck_ticks = int(_arg("stuck", "15")) * MIN
		p.give_up_ticks = int(_arg("give_up", "60")) * MIN
		p.det_ticks = int(_arg("det", "20")) * MIN
		p.hold_ticks = int(_arg("hold", "3")) * MIN
		p.wall_ms = int(_arg("wall", "0")) * 1000
		p.trace_min = int(_arg("trace", "10"))
		p.save_at = int(_arg("save_at", "0")) * MIN
		p.go()
	quit(0)

# --- The progression player ----------------------------------------------------------------------

class PP extends S3.S3Player:
	var dname := "chill"
	var out_dir := ""
	var cap_ticks := 180 * MIN
	var stuck_ticks := 15 * MIN
	var give_up_ticks := 60 * MIN
	var det_ticks := 20 * MIN
	var hold_ticks := 3 * MIN
	var wall_ms := 0
	var trace_min := 10
	var save_at := 0             # > 0: do the save/load round trip at this tick whatever runs (smoke runs)
	var t_start := 0
	var ms := {}                 # milestone id -> tick
	var ms_order: Array = []
	var snaps := {}              # milestone id -> snapshot
	var tree_queued := false
	var tree_tick := -1
	var stuck: Array = []        # {from, detected, to, why}
	var stuck_open := -1
	var last_prog := 0
	var best: Array = [0, 0, 0]      # milestones, research points, distinct finished building kinds
	var ev_log: Array = []       # recent unique sim events "min text"
	var ev_seen := {}
	var ev_seen_n := 0
	var ev_bad: Array = []       # deaths / can't / unreachable events (kept, first 40)
	var road := {}               # state: "" | pending | done | failed
	var road_tries := 0
	var road_next := 0
	var mir = null               # the mirror Sim (determinism or save/load), fed the same commands
	var mir_kind := ""
	var mir_mark := 0
	var mir_until := 0
	var mir_every := 30
	var det := {}
	var saveload := {}
	var end_why := ""

	func _init(sd: int, diff: int) -> void:
		super(sd, diff)

	func go() -> void:
		t_start = Time.get_ticks_msec()
		print("RUN seed=%d diff=%s cap=%d stuck=%d det=%d hold=%d" % [seed_v, dname, cap_ticks / MIN, stuck_ticks / MIN,
			det_ticks / MIN, hold_ticks / MIN])
		if det_ticks > 0:
			mir = Sim.new()
			mir.new_game(seed_v)      # the player's set_difficulty (tick 0) is in s's queue: the mirror copies it
			mir_kind = "det"
			mir_mark = 0
			mir_until = det_ticks
			mir_every = 150
			det = {"until_min": det_ticks / MIN, "ok": true, "checks": 0}
		while end_why == "":
			run(MIN, "")
			_minute()
		_finish()

	# --- Hooks into Player.run: _think, _hero, s.step(), _note ---

	func _hero() -> void:
		super._hero()
		if mir != null:
			var q: Array = s._queue
			for i in range(mir_mark, q.size()):
				mir.enqueue(q[i].duplicate(true))
			mir_mark = q.size()

	func _note() -> void:
		super._note()
		if mir != null:
			mir.step()
			if s.tick % 64 == 0:
				mir.events.clear()     # run() clears s.events on the same ticks
			if s.tick % mir_every == 0 or s.tick >= mir_until:
				_mir_compare()
		if mir != null:
			mir_mark = s._queue.size()
		_scan_events()
		if road.get("state", "") == "pending" and s.tick > int(road.tick):
			_road_eval()
		if s.tick % 30 == 0:
			_check()

	# --- Milestones ---

	func _ms(id: String) -> void:
		if ms.has(id):
			return
		ms[id] = s.tick
		ms_order.append(id)
		var sn := _snap()
		snaps[id] = sn
		print("MS seed=%d diff=%s %s@%.1f pop=%d hunger=%d deaths=%d idle=%d free=%d stock=%s" % [seed_v, dname, id,
			s.tick / 1800.0, sn.pop, sn.hunger, sn.deaths, sn.idle, sn.free, JSON.stringify(sn.stock)])

	func _snap() -> Dictionary:
		var c = s.colony
		return {"min": snappedf(s.tick / 1800.0, 0.1), "pop": c.population(), "hunger": int(c.hunger), "deaths": deaths,
			"idle": c.idle_count(), "free": c.capacity() - c.stock_total(), "stock": _stock_d()}

	func _stock_d() -> Dictionary:
		var d := {}
		var st: Array = s.colony.stock
		for r in st.size():
			if int(st[r]) != 0:
				d[Defs.RES_NAMES[r]] = int(st[r])
		return d

	func _check() -> void:
		var c = s.colony
		var pr: Array = c.produced
		if int(pr[R.PLANKS]) > 0:
			_ms("planks")
		if c.population() > Defs.START_COLONISTS:
			_ms("settler")
		for b in c.buildings:
			if not b.done:
				continue
			if b.kind == "house":
				_ms("house")
			elif STAGE2.has(b.kind):
				_ms("stage2_bld")
			elif b.kind == "machine_shop":
				_ms("shop_built")
			if not ms.has("rule") and (int(b.get("target", 0)) > 0 or int(b.get("restock", 0)) > 0 \
					or int(b.get("prio", 1)) != 1):
				_ms("rule")
		if bool(c.auto_assign):
			_ms("rule")
		if not ms.has("research_pts"):
			for id in c.tech.points:
				if int(c.tech.points[id]) > 0:
					_ms("research_pts")
			if not c.tech.done.is_empty():
				_ms("research_pts")
		if int(pr[R.BREAD]) > 0:
			_ms("bread")
		if int(pr[R.CLOTH]) > 0:
			_ms("cloth")
		if not c.tech.done.is_empty():
			_ms("stage3")
			for id in c.tech.done:
				_ms("tech:" + str(id))
		if int(pr[R.IRON_ORE]) > 0:
			_ms("ore")
		if int(pr[R.COAL]) > 0:
			_ms("coal")
		if int(pr[R.IRON]) > 0:
			_ms("iron")
		if not ms.has("power_on"):
			for n in c.power.networks:
				if int(n.supply) > 0:
					_ms("power_on")
		if int(pr[R.PARTS]) > 0:
			_ms("part")
		# The whole tech tree, after the player's own stage 3 picks (S3Player queues them when it places its hut).
		if queued and not tree_queued:
			tree_queued = true
			tree_tick = s.tick
			# v0.2.1: the v0.2.0 tree only (BASE_NODE_COUNT); the modern military nodes are optional, so pacing stays
			# comparable with v0.2.0 runs
			for i in Tech.BASE_NODE_COUNT:   # skip what is done, current or queued already (else "Can't queue that" events)
				var nid := String(Tech.NODES[i].id)
				if not c.tech.done.has(nid) and c.tech.current != nid and not c.tech.queue.has(nid):
					s.enqueue(Commands.research_queue(s.tick, nid, "add"))
			print("TREE seed=%d diff=%s queued all %d nodes at %.1f" % [seed_v, dname, Tech.BASE_NODE_COUNT, s.tick / 1800.0])
		# Save/load round trip: power on and the machine shop staffed and powered.
		if saveload.is_empty() and mir == null and save_at > 0 and s.tick >= save_at:
			_start_saveload()
		if saveload.is_empty() and mir == null and ms.has("power_on"):
			var shop = c.building(ids3.get("shop", 0))
			if shop != null and shop.done and int(shop.workers) > 0 and int(shop.get("pw", 0)) > 0:
				_start_saveload()

	# --- Once a game minute: stuck detection, road, timeline, end conditions ---

	func _minute() -> void:
		var c = s.colony
		var kinds := {}
		for b in c.buildings:
			if b.done:
				kinds[b.kind] = true
		var pts := 0
		for id in c.tech.done:
			pts += c.tech.cost(id)
		for id in c.tech.points:
			pts += int(c.tech.points[id])
		# Until the player's own plan reaches its first part, research alone is not progress: the whole tree is
		# queued, so points keep coming while the stage 3 chain itself can sit (seed 7 Chill).
		var base_n := 0
		for id in ms_order:
			base_n += int(not String(id).begins_with("tech:"))
		var now: Array = [base_n if not ms.has("part") else ms_order.size(), pts if ms.has("part") else 0, kinds.size()]
		var moved := false
		for i in now.size():
			if int(now[i]) > int(best[i]):
				moved = true
				best[i] = now[i]
		if moved:
			last_prog = s.tick
			if stuck_open >= 0:
				stuck[stuck_open]["to"] = snappedf(s.tick / 1800.0, 0.1)
				print("UNSTUCK seed=%d diff=%s at %.1f (stuck from %.1f)" % [seed_v, dname, s.tick / 1800.0, stuck[stuck_open]["from"]])
				stuck_open = -1
		elif stuck_open < 0 and s.tick - last_prog >= stuck_ticks:
			var why := _why()
			stuck.append({"from": snappedf(last_prog / 1800.0, 0.1), "detected": snappedf(s.tick / 1800.0, 0.1), "to": null,
				"why": why})
			stuck_open = stuck.size() - 1
			print("STUCK seed=%d diff=%s from=%.1f why=%s" % [seed_v, dname, last_prog / 1800.0, JSON.stringify(why)])
		elif stuck_open >= 0 and (s.tick - last_prog) % (20 * MIN) == 0:
			stuck[stuck_open]["why_later"] = _why()
			print("STILL-STUCK seed=%d diff=%s at %.1f why=%s" % [seed_v, dname, s.tick / 1800.0, JSON.stringify(stuck[stuck_open].why_later)])
		_road_try()
		if trace_min > 0 and s.tick % (trace_min * MIN) == 0:
			_timeline()
			_write(_result())
		var all_done: bool = c.tech.base_done() >= Tech.BASE_NODE_COUNT   # v0.2.1: the v0.2.0 tree, not the modern nodes
		for id in BASE_MS:
			if not ms.has(id) and not (id == "road" and road.get("state", "") == "failed"):
				all_done = false
		if all_done:
			end_why = "complete"
		elif s.tick >= cap_ticks:
			end_why = "cap"
		elif bool(s.game_over):
			end_why = "game_over"
		elif c.population() == 0:
			end_why = "colony_dead"
		elif stuck_open >= 0 and s.tick - last_prog >= give_up_ticks:
			end_why = "stuck"
		elif wall_ms > 0 and Time.get_ticks_msec() - t_start > wall_ms:
			end_why = "wall"

	func _timeline() -> void:
		var c = s.colony
		var sites := 0
		for b in c.buildings:
			sites += int(not b.done)
		print("TL seed=%d diff=%s t=%.0f pop=%d/%d hunger=%d deaths=%d idle=%d free=%d meals=%d sites=%d tech=%s(%d) done=%d/%d mode=%s stock=%s cpu=%ds" % [
			seed_v, dname, s.tick / 1800.0, c.population(), c.housing_capacity(), int(c.hunger), deaths, c.idle_count(),
			c.capacity() - c.stock_total(), c.food_meals(), sites, c.tech.current, c.tech.progress(c.tech.current) if c.tech.current != "" else 0,
			c.tech.done.size(), Tech.NODES.size(), mode, JSON.stringify(_stock_d()), (Time.get_ticks_msec() - t_start) / 1000])

	## What the colony is waiting on, in concrete terms.
	func _why() -> Dictionary:
		var c = s.colony
		var w := {"min": snappedf(s.tick / 1800.0, 0.1)}
		for i in TB.PLAN.size():
			if not ids.has(i):
				w["plan_next"] = TB.PLAN[i][0]
				w["plan_next_short"] = _short(TB.PLAN[i][0])
				break
		if first.has("cloth"):
			for e in S3.PLAN3:
				if not ids3.has(e[0]):
					w["plan3_next"] = e[1]
					w["plan3_locked"] = not c.tech.kind_unlocked(e[1])
					w["plan3_short"] = _short(e[1])
					break
		else:
			w["stage3_gate"] = "no cloth yet: the player starts stage 3 after the first cloth"
		w["stock"] = _stock_d()
		w["storage_free"] = c.capacity() - c.stock_total()
		w["capacity"] = c.capacity()
		w["pop"] = c.population()
		w["housing"] = c.housing_capacity()
		w["idle"] = c.idle_count()
		w["hunger"] = int(c.hunger)
		w["meals"] = c.food_meals()
		w["player_mode"] = mode
		w["hero_down"] = int(s.hero_down)
		var sites: Array = []
		var unreach: Array = []
		var prod: Array = []
		var unstaffed: Array = []
		for b in c.buildings:
			var st: String = c.building_status(b)
			if st == "unreachable":
				unreach.append("%s#%d@%d,%d" % [b.kind, b.id, b.x, b.y])
			if not b.done:
				var cost: Array = Defs.bdef(b.kind).cost
				var miss := {}
				for r in cost.size():
					var got: int = int(b.delivered[r]) if r < b.delivered.size() else 0
					if int(cost[r]) - got > 0:
						miss[Defs.RES_NAMES[r]] = int(cost[r]) - got
				sites.append("%s#%d@%d,%d missing=%s%s" % [b.kind, b.id, b.x, b.y, JSON.stringify(miss),
					" (all delivered, building)" if miss.is_empty() else ""])
				continue
			if int(Defs.bdef(b.kind).get("cap", 0)) > 0:
				if st != "":
					prod.append("%s#%d w%d %s" % [b.kind, b.id, int(b.workers), st])
				elif int(b.workers) == 0:
					unstaffed.append("%s#%d" % [b.kind, b.id])
		w["sites"] = sites
		w["unreachable"] = unreach
		w["producer_status"] = prod
		w["unstaffed"] = unstaffed
		var s3: Array = []
		for e in S3.PLAN3:
			var pb = c.building(ids3.get(e[0], 0))
			if pb == null:
				s3.append("%s:unplaced" % e[0])
			else:
				s3.append("%s#%d:%s w%d %s" % [e[0], pb.id, "done" if pb.done else "site", int(pb.workers), c.building_status(pb)])
		w["s3"] = s3
		if w.has("plan3_next"):
			for e in S3.PLAN3:
				if not ids3.has(e[0]):
					w["plan3_spot"] = str(_where(e[0], e[1]))
					break
		var pk: Array = []
		for i in parked:
			var pb = c.building(ids.get(i, 0))
			pk.append("%s=%s" % [TB.PLAN[i][0] if pb == null else "%s#%d w%d" % [pb.kind, pb.id, int(pb.workers)], str(parked[i])])
		w["parked"] = pk
		w["hand_parked"] = hand_parked.keys()
		var t = c.tech
		var huts: Array = []
		for b in c.buildings:
			if b.kind == "research_hut":
				huts.append("hut#%d %s w%d %s" % [b.id, "done" if b.done else "site", int(b.workers), c.building_status(b)])
		w["research"] = {"current": t.current, "progress": t.progress(t.current) if t.current != "" else 0,
			"cost": t.cost(t.current) if t.current != "" else 0, "queue": t.queue.slice(0, 10), "done": t.done.size(), "huts": huts}
		w["events"] = ev_log.slice(maxi(0, ev_log.size() - 10))
		return w

	## Resources short for one building of this kind right now ({} = affordable).
	func _short(kind: String) -> Dictionary:
		var cost: Array = Defs.bdef(kind).cost
		var st: Array = s.colony.stock
		var d := {}
		for r in cost.size():
			if int(cost[r]) > int(st[r]):
				d[Defs.RES_NAMES[r]] = int(cost[r]) - int(st[r])
		return d

	func _scan_events() -> void:
		var ev: Array = s.events
		if ev.size() < ev_seen_n:
			ev_seen_n = 0
		for i in range(ev_seen_n, ev.size()):
			var line := str(ev[i])
			if ev_seen.has(line):
				continue
			if ev_seen.size() > 4000:
				ev_seen.clear()
			ev_seen[line] = true
			var row := "%.1f %s" % [s.tick / 1800.0, line]
			ev_log.append(row)
			if ev_log.size() > 60:
				ev_log.pop_front()
			var low := line.to_lower()
			if ev_bad.size() < 40 and (low.contains("died") or low.contains("dead") or low.contains("starv") \
					or low.contains("can't") or low.contains("unreachable") or low.contains("killed")):
				ev_bad.append(row)
		ev_seen_n = ev.size()

	# --- Road: the sim's road command between a storage and the iron mine ---

	func _road_try() -> void:
		var stt: String = road.get("state", "")
		if stt != "" or s.tick < road_next:
			return
		var c = s.colony
		if not c.tech.rule_unlocked("roads") or not ms.has("part"):
			return
		for e in S3.PLAN3:
			var pb = c.building(ids3.get(e[0], 0))
			if pb == null or not pb.done:
				return
		var mine = c.building(ids3.get("mine_iron", 0))
		var store = null
		var bd := 1 << 30
		for b in c.buildings:
			if b.done and int(Defs.bdef(b.kind).get("store", 0)) > 0:
				var d := Defs.tile_dist(Vector2i(b.x, b.y), Vector2i(mine.x, mine.y))
				if d < bd:
					bd = d
					store = b
		if store == null:
			return
		var best_run: Array = []
		var best_bad := 1 << 30
		var best_len := 1 << 30
		var tried := 0
		for a in _sides(store):
			for z in _sides(mine):
				for flip in [false, true]:
					var p0: Vector2i = z if flip else a
					var p1: Vector2i = a if flip else z
					var run_t: Array = Industry.road_run(p0.x, p0.y, p1.x, p1.y)
					var bad := 0
					for p in run_t:
						if not c.roads.has(Defs.tkey(p.x, p.y)) and not _road_ok(p):
							bad += 1
					tried += 1
					if bad < best_bad or (bad == best_bad and run_t.size() < best_len):
						best_bad = bad
						best_len = run_t.size()
						best_run = [p0.x, p0.y, p1.x, p1.y]
		var stone0: int = int(c.stock[R.STONE]) + int(c.stock[R.CUT_STONE])
		road = {"state": "pending", "tick": s.tick, "min": snappedf(s.tick / 1800.0, 0.1), "run": best_run,
			"tiles": best_len, "blocked_tiles": best_bad, "stone0": stone0, "roads0": c.roads.size(),
			"from": "%s#%d" % [store.kind, store.id], "to": "mine#%d" % mine.id, "try": road_tries + 1}
		s.enqueue(Commands.road(s.tick, best_run[0], best_run[1], best_run[2], best_run[3]))
		print("ROAD seed=%d diff=%s try=%d at %.1f %s -> %s run=%s tiles=%d not_pavable=%d stone=%d" % [seed_v, dname,
			road_tries + 1, s.tick / 1800.0, road["from"], road["to"], best_run, best_len, best_bad, stone0])

	func _road_ok(p: Vector2i) -> bool:
		var c = s.colony
		return Industry.road_ground(s.world, p.x, p.y) and not s.world.blocked.has(Defs.tkey(p.x, p.y)) \
			and Defs.tile_dist(p, c.home) <= Defs.COLONY_RADIUS

	## The tile just outside the middle of each side of a footprint.
	func _sides(b) -> Array:
		var sz: Vector2i = Defs.bdef(b.kind).size
		var x: int = int(b.x)
		var y: int = int(b.y)
		return [Vector2i(x + sz.x / 2, y - 1), Vector2i(x + sz.x / 2, y + sz.y), Vector2i(x - 1, y + sz.y / 2),
			Vector2i(x + sz.x, y + sz.y / 2)]

	func _road_eval() -> void:
		var c = s.colony
		var r: Array = road["run"]
		var run_t: Array = Industry.road_run(r[0], r[1], r[2], r[3])
		var paved := 0
		for p in run_t:
			paved += int(c.roads.has(Defs.tkey(p.x, p.y)))
		var laid: int = c.roads.size() - int(road.roads0)
		var paid: int = int(road.stone0) - (int(c.stock[R.STONE]) + int(c.stock[R.CUT_STONE]))
		road["laid"] = laid
		road["paved_on_run"] = paved
		road["stone_paid_approx"] = paid
		road["paid_ok"] = paid >= laid * Defs.ROAD_COST
		var evs: Array = []
		for row in ev_log:
			if String(row).contains("road"):
				evs.append(row)
		road["events"] = evs
		road_tries += 1
		if laid > 0:
			road["state"] = "done"
			_ms("road")
		elif road_tries >= 3:
			road["state"] = "failed"
		else:
			road["state"] = ""
			road_next = s.tick + 2 * MIN
		print("ROAD-RESULT seed=%d diff=%s %s laid=%d paved_on_run=%d/%d stone_paid~%d events=%s" % [seed_v, dname,
			road.state, laid, paved, run_t.size(), paid, evs])

	# --- Mirror sims: determinism and save/load ---

	func _start_saveload() -> void:
		var text: String = SaveSystem.to_json(s, 1)
		var b = Sim.new()
		var err: String = SaveSystem.from_json(text, b)
		saveload = {"tick": s.tick, "min": snappedf(s.tick / 1800.0, 0.1), "bytes": text.length(), "load_error": err,
			"hold_min": hold_ticks / MIN, "checks": 0, "ok": true}
		if err != "":
			saveload["ok"] = false
			print("SAVELOAD seed=%d diff=%s LOAD ERROR %s" % [seed_v, dname, err])
			return
		var ha: int = s.state_hash()
		var hb: int = b.state_hash()
		saveload["hash_equal_after_load"] = ha == hb
		if ha != hb:
			saveload["after_load_diff"] = _diff_desc(s.state_array(), b.state_array())
		saveload["dict_diff_after_load"] = _dict_diff(s.to_dict(), b.to_dict())
		print("SAVELOAD seed=%d diff=%s start at %.1f bytes=%d hash_equal=%s dict_diff=%s %s" % [seed_v, dname,
			s.tick / 1800.0, text.length(), ha == hb, saveload.dict_diff_after_load, saveload.get("after_load_diff", "")])
		mir = b
		mir_kind = "saveload"
		mir_mark = s._queue.size()   # the queue's pending commands are in the save already
		mir_until = s.tick + hold_ticks
		mir_every = 10

	func _mir_compare() -> void:
		var res: Dictionary = det if mir_kind == "det" else saveload
		res["checks"] = int(res.get("checks", 0)) + 1
		var ha: int = s.state_hash()
		var hb: int = mir.state_hash()
		if ha == hb:
			res["last_equal_tick"] = s.tick
		elif not res.has("first_diff_tick"):
			res["ok"] = false
			res["first_diff_tick"] = s.tick
			res["first_diff_min"] = snappedf(s.tick / 1800.0, 0.01)
			res["first_diff_after_equal_tick"] = res.get("last_equal_tick", -1)
			res["first_diff"] = _diff_desc(s.state_array(), mir.state_array())
			print("%s seed=%d diff=%s HASH DIFF at tick %d (%.2f min; last equal %s): %s" % [mir_kind.to_upper(), seed_v,
				dname, s.tick, s.tick / 1800.0, res.first_diff_after_equal_tick, res.first_diff])
		if s.tick >= mir_until:
			res["end_tick"] = s.tick
			res["hash_equal_at_end"] = ha == hb
			res["dict_diff_at_end"] = _dict_diff(s.to_dict(), mir.to_dict())
			print("%s seed=%d diff=%s %s ticks %s..%d checks=%d hash_equal_at_end=%s dict_diff_at_end=%s" % [
				mir_kind.to_upper(), seed_v, dname, "OK" if res.ok else "DIFF", res.get("tick", 0), s.tick, res.checks,
				ha == hb, res.dict_diff_at_end])
			mir = null

	func _diff_desc(a: Array, b: Array) -> String:
		var out: Array = []
		if a.size() != b.size():
			out.append("size %d vs %d" % [a.size(), b.size()])
		for i in mini(a.size(), b.size()):
			if hash(a[i]) == hash(b[i]):
				continue
			var nm: String = SA_NAMES[i] if i < SA_NAMES.size() else "optional[%d]" % (i - SA_NAMES.size())
			var sa: String = a[i] if a[i] is String else str(a[i])
			var sb: String = b[i] if b[i] is String else str(b[i])
			out.append("%s %s" % [nm, _str_diff(sa, sb)])
			if out.size() >= 4:
				break
		return " | ".join(out)

	static func _str_diff(a: String, b: String) -> String:
		var n := mini(a.length(), b.length())
		var i := 0
		while i < n and a.unicode_at(i) == b.unicode_at(i):
			i += 1
		var k := maxi(0, i - 80)
		return "@%d (len %d/%d): A[...%s] B[...%s]" % [i, a.length(), b.length(), a.substr(k, 200), b.substr(k, 200)]

	## Top-level keys (and colony keys) whose JSON differs after both sides go through JSON (int/float-neutral).
	static func _dict_diff(d1: Dictionary, d2: Dictionary) -> Array:
		var out: Array = []
		var n1 = JSON.parse_string(JSON.stringify(d1))
		var n2 = JSON.parse_string(JSON.stringify(d2))
		for k in n1:
			if k == "colony" and n2.get(k) is Dictionary:
				for k2 in n1[k]:
					if JSON.stringify(n1[k][k2], "", true) != JSON.stringify(n2[k].get(k2), "", true):
						out.append("colony." + str(k2))
				for k2 in n2[k]:
					if not n1[k].has(k2):
						out.append("colony." + str(k2) + "(only after)")
			elif JSON.stringify(n1[k], "", true) != JSON.stringify(n2.get(k), "", true):
				out.append(str(k))
		for k in n2:
			if not n1.has(k):
				out.append(str(k) + "(only after)")
		return out

	# --- Output ---

	func _result() -> Dictionary:
		var c = s.colony
		var mins := {}
		for id in ms_order:
			mins[id] = snappedf(int(ms[id]) / 1800.0, 0.1)
		var nodes_done: Array = []
		var nodes_never: Array = []
		for n in Tech.NODES:
			if c.tech.done.has(n.id):
				nodes_done.append(n.id)
			else:
				nodes_never.append(n.id)
		var f := {}
		for k in first:
			f[k] = snappedf(int(first[k]) / 1800.0, 0.1)
		return {"seed": seed_v, "diff": dname, "end": end_why if end_why != "" else "running",
			"end_min": snappedf(s.tick / 1800.0, 0.1), "cap_min": cap_ticks / MIN, "milestones": mins, "order": ms_order,
			"never": BASE_MS.filter(func(x): return not ms.has(x)), "snaps": snaps, "stuck": stuck,
			"tech_done": nodes_done, "tech_never": nodes_never, "tech_current": c.tech.current, "tech_queue": c.tech.queue,
			"tree_queued_min": snappedf(tree_tick / 1800.0, 0.1) if tree_tick >= 0 else null,
			"road": road, "determinism": det, "saveload": saveload, "deaths": deaths, "hunger_max": hunger_max,
			"pop": c.population(), "player_first": f, "stores_built": stores, "rebuilt": rebuilt, "cancelled": cancelled,
			"events_bad": ev_bad, "events_tail": ev_log.slice(maxi(0, ev_log.size() - 25)), "end_state": _snap(),
			"cpu_s": (Time.get_ticks_msec() - t_start) / 1000}

	func _write(d: Dictionary) -> void:
		var f := FileAccess.open(out_dir.path_join("progress_s%d_%s.json" % [seed_v, dname]), FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(d, "  "))
			f.close()

	func _finish() -> void:
		if mir != null:
			var res: Dictionary = det if mir_kind == "det" else saveload
			res["unfinished_at_tick"] = s.tick
			mir = null
		var d := _result()
		if stuck_open >= 0:
			stuck[stuck_open]["to"] = "end"
		_write(d)
		var ml: Array = []
		for id in ms_order:
			ml.append("%s@%.1f" % [id, int(ms[id]) / 1800.0])
		var sl: Array = []
		for w in stuck:
			var wy: Dictionary = w.why
			var short := "next=%s%s" % [wy.get("plan3_next", wy.get("plan_next", "?")),
				JSON.stringify(wy.get("plan3_short", wy.get("plan_next_short", {})))]
			sl.append("%s-%s:%s" % [w["from"], w["to"], short])
		var dt: String = "off" if det.is_empty() else ("ok" if det.ok and det.has("end_tick") else ("DIFF@%s" % det.get("first_diff_min", "?") if not det.ok else "unfinished"))
		var sv: String = "never" if saveload.is_empty() else ("ok" if saveload.ok and saveload.has("end_tick") else ("DIFF@%s" % saveload.get("first_diff_min", saveload.get("load_error", "?")) if not saveload.ok else "unfinished"))
		print("PROGRESS seed=%d diff=%s milestones=[%s] never=%s stuck=[%s] end=%s@%.1f tech=%d/%d det=%s saveload=%s deaths=%d hunger_max=%d pop=%d cpu=%ds" % [
			seed_v, dname, ",".join(ml), d.never, "; ".join(sl), d.end, s.tick / 1800.0, d.tech_done.size(), Tech.NODES.size(),
			dt, sv, deaths, hunger_max, s.colony.population(), d.cpu_s])
