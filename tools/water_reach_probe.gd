extends SceneTree
## Lane v023-water (MEASURE ONLY, reads the world, changes no game code): can a friend's ships reach another
## friend's colony, and at what port radius would they?
##
## Per seed: player 0 lands as Sim.new_game does (gen 1 or 2, survival or town start), players 1..3 join through
## Sim.add_player (Player.pick_landing, as the server's player_join does), the transport techs are unlocked by the host
## cheat (as tools/transport_xplat_fixture.gd does). Then, per home:
##   harbour / dock spots up to RMAX tiles from home: every top-left whose footprint passes the sim's own per-tile rules
##   (passable, not blocked, not a deck, not AI-owned), Colony.transport_site (shore / open water / berth) and
##   Colony._enclosed / _cut_off. Within COLONY_RADIUS the spot is ALSO checked with Sim.placement_error_for (the real
##   check); any disagreement is printed (SELFCHECK line). need_r = the farthest footprint tile from home (the rule
##   colony.gd placement_error applies with COLONY_RADIUS).
##   Spots are kept per water body (WaterRoute.component_of) and R bucket (RS): K_LAKE per lake id, one per CELL x CELL
##   cell of the berth for big bodies (BIG_BODY ids all compare equal, so the planner has to decide).
## Per pair of players: ship (harbour spots, WaterRoute.plan deep, DT ship range, then TLines.check_route) and barge
## (dock + harbour spots, plan not deep, barge range) at each R in RS: the smallest R with a route. Spot pairs on two
## different lake ids are not planned (WaterRoute COMP: different ids -> R_NO_WATER); one such pair per player pair is
## planned to show the planner's own reason.
## Landing alternative (player 1 joining next to player 0 only): ring candidates 300-600 round player 0 (LAND_ANGLES2
## angles x 4 rings), Player's own cheap filters (latitude, shared landmass, AI clearance), Player._land_site's tests,
## _land_players_ok, then harbour spots within COLONY_RADIUS of the site and a ship route to one of player 0's
## harbour spots within COLONY_RADIUS.
##
## Args: --gen=1|2 --start=survival|town --seeds=1,2,.. (or --seeds=1-40) --players=4 --budget_s=1200
## Output: SEED / HOME / PAIR / LANDFIX / SELFCHECK lines, then WATER SUMMARY lines.

const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const TLines = preload("res://sim/transport/lines.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const Player = preload("res://sim/player.gd")
const CD = preload("res://sim/civs/civ_defs.gd")

const RS := [64, 96, 128, 160, 200, 256]
const RMAX := 256
const PAD := 8
const K_LAKE := 2
const CELL := 64
const PLANS_PER_PAIR := 20
const LAND_ANGLES2 := 48
const LF_PLANS_PER_CAND := 8   # ship plans per landing candidate (spot pairs nearest-R first)
const LAKE_FLOOD_CAP := 20000
const DEEP_MAX := 2400
const FAIL_CAP := 60      # full checks that may fail per (body, R bucket) before that bucket is given up (logged)

var s
var gen := 2
var start := "survival"
var W := Defs.Terrain.WATER

# mask of the scan square round the current centre
var m_side := 0
var m_r := 0
var m_x0 := 0
var m_y0 := 0
var mask := PackedByteArray()

var self_agree := 0
var self_bad := 0
var self_lines := 0
var lf_r := 64           # --landfix_r: port radius for the landing alternative ("both" when > 64)
var lf_only := false     # --landfix_only=1: skip joins / homes / pairs, measure the landing alternative only
var lf_tests := 32       # --landfix_tests: _land_site tests per seed (bounded sample)
var lf_plans := 40       # --landfix_plans: ship plans per seed

func _initialize() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	gen = int(args.get("gen", "2"))
	start = String(args.get("start", "survival"))
	var nplayers := int(args.get("players", "4"))
	var budget_ms := int(args.get("budget_s", "1200")) * 1000
	lf_r = int(args.get("landfix_r", "64"))
	lf_only = String(args.get("landfix_only", "0")) == "1"
	lf_tests = int(args.get("landfix_tests", "32"))
	lf_plans = int(args.get("landfix_plans", "40"))
	var seeds: Array = []
	var sarg := String(args.get("seeds", "1-40"))
	if sarg.contains("-"):
		var ab := sarg.split("-")
		for i in range(int(ab[0]), int(ab[1]) + 1):
			seeds.append(i)
	else:
		for t in sarg.split(","):
			seeds.append(int(t))
	var tag := "gen=%d start=%s" % [gen, start] + (" lf_r=%d" % lf_r if lf_only else "")
	var lf_best: Array = []    # per seed: smallest R with a connected candidate (9999 none, -1 no p0 harbour)
	var t_all := Time.get_ticks_msec()
	var pairs: Array = []      # [ship_r, barge_r, dist]  (r = 9999 none)
	var homes_h: Array = []    # harbour min need_r per home
	var homes_d: Array = []
	var landfix := [0, 0]      # seeds where p0 has a harbour within 64 / where a connected candidate exists
	var landfix_c := [0, 0]    # candidates rules-ok / connected
	var nseeds := 0
	var ms_seed: Array = []
	for sd in seeds:
		if Time.get_ticks_msec() - t_all > budget_ms:
			print("BUDGET stop before seed %d (%d ms)" % [sd, Time.get_ticks_msec() - t_all])
			break
		var t0 := Time.get_ticks_msec()
		var r := _seed(int(sd), nplayers, tag)
		if r.is_empty():
			continue
		nseeds += 1
		pairs.append_array(r.pairs)
		homes_h.append_array(r.hmin)
		homes_d.append_array(r.dmin)
		lf_best.append(int(r.lf[3]) if int(r.lf[0]) > 0 else -1)
		if int(r.lf[0]) > 0:
			landfix[0] += 1
			if int(r.lf[2]) > 0:
				landfix[1] += 1
		landfix_c[0] += int(r.lf[1])
		landfix_c[1] += int(r.lf[2])
		ms_seed.append(Time.get_ticks_msec() - t0)
	if not lf_only:
		_summary(tag, nseeds, pairs, homes_h, homes_d, landfix, landfix_c, ms_seed)
	var ll := "WATER LANDFIX %s seeds=%d p0_harbour_within_r=%d" % [tag, nseeds, landfix[0]]
	for R in RS:
		if R > lf_r:
			break
		var k := 0
		for v in lf_best:
			k += 1 if v >= 0 and v <= R else 0
		ll += " landing_fix_possible_%d=%s" % [R, _pct(k, nseeds)]
	ll += " cands_rules_ok=%d connected=%d" % [landfix_c[0], landfix_c[1]]
	print(ll)
	print("SELFCHECK %s agree=%d disagree=%d" % [tag, self_agree, self_bad])
	print("DONE %s %d ms" % [tag, Time.get_ticks_msec() - t_all])
	quit(0)

func _summary(tag: String, nseeds: int, pairs: Array, hmin: Array, dmin: Array, lf: Array, lfc: Array, ms: Array) -> void:
	var n := pairs.size()
	var line := "WATER SUMMARY %s seeds=%d pairs=%d" % [tag, nseeds, n]
	for R in RS:
		var k := 0
		for p in pairs:
			k += 1 if int(p[0]) <= R else 0
		line += " ship_ok_%d=%s" % [R, _pct(k, n)]
	for R in RS:
		var k := 0
		for p in pairs:
			k += 1 if int(p[1]) <= R else 0
		line += " barge_ok_%d=%s" % [R, _pct(k, n)]
	line += " landing_fix_possible=%s (of all seeds; %d of %d seeds with a p0 harbour<=64)" % [_pct(lf[1], nseeds), lf[1], lf[0]]
	print(line)
	var hl := "WATER HOMES %s homes=%d" % [tag, hmin.size()]
	for R in RS:
		var k := 0
		for v in hmin:
			k += 1 if int(v) <= R else 0
		hl += " harbour_%d=%s" % [R, _pct(k, hmin.size())]
	for R in RS:
		var k := 0
		for v in dmin:
			k += 1 if int(v) <= R else 0
		hl += " dock_%d=%s" % [R, _pct(k, dmin.size())]
	print(hl)
	var ds: Array = []
	var over := [0, 0]
	for p in pairs:
		ds.append(int(p[2]))
		over[0] += 1 if int(p[2]) > 1500 else 0
		over[1] += 1 if int(p[2]) > 3000 else 0
	ds.sort()
	var med: int = ds[ds.size() / 2] if not ds.is_empty() else -1
	var mx: int = ds[ds.size() - 1] if not ds.is_empty() else -1
	var mn: int = ds[0] if not ds.is_empty() else -1
	print("WATER DIST %s pair_dist min=%d med=%d max=%d over1500(plane range)=%s over3000(ship range)=%s" % [tag, mn, med, mx,
		_pct(over[0], n), _pct(over[1], n)])
	ms.sort()
	var tot := 0
	for v in ms:
		tot += int(v)
	print("WATER COST %s ms_per_seed avg=%d med=%d max=%d landfix_cands rules_ok=%d connected=%d" % [tag,
		tot / maxi(1, ms.size()), int(ms[ms.size() / 2]) if not ms.is_empty() else -1,
		int(ms[ms.size() - 1]) if not ms.is_empty() else -1, lfc[0], lfc[1]])

func _pct(a: int, b: int) -> String:
	return "%d%%" % (100 * a / b) if b > 0 else "-"

# --- one seed ---------------------------------------------------------------------------------------------------------

func _seed(sd: int, nplayers: int, tag: String) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	s = Sim.new()
	s.new_game(sd, -1, -1, gen)
	if start == "town":
		Sandbox.setup_new(s, "town", true)
	var modes: Array = ["-"]
	if lf_only:
		nplayers = 1
	for p in range(1, nplayers):
		var pl = s.add_player("P%d" % p, "Free Folk", p)
		if pl == null:
			print("SEED %s seed=%d player %d did not land" % [tag, sd, p])
			break
		modes.append(Player.last_land_mode)
	for pid in s.players.size():
		for id in ["boatbuilding", "seafaring"]:
			var cmd: Dictionary = Commands.cheat(s.tick, "unlock_tech", [id], pid)
			cmd["tick"] = s.tick
			cmd["by"] = -1
			s.enqueue_net(cmd)
	s.step()
	s.step()
	var t_join := Time.get_ticks_msec() - t0
	var n: int = s.players.size()
	var spots: Array = []      # pid -> {"h": recs, "d": recs}
	var hmin: Array = []
	var dmin: Array = []
	var t1 := Time.get_ticks_msec()
	for pid in n:
		var home: Vector2i = s.players[pid].colony.home
		var c = s.players[pid].colony
		_mask(home, RMAX + PAD)
		var hs := _scan("harbour", home, RMAX, c, pid)
		var ds := _scan("dock", home, RMAX, c, pid) if not lf_only else {"recs": [], "minr": 9999, "keys": 0, "capped": 0, "cands": 0}
		var wf := "" if lf_only else _water_facts(home)
		spots.append({"h": hs.recs, "d": ds.recs + hs.recs})
		hmin.append(int(hs.minr))
		dmin.append(mini(int(ds.minr), int(hs.minr)))
		print("HOME %s seed=%d pid=%d home=%s mode=%s harbour_min_r=%s dock_min_r=%s harbour_bodies=%d dock_bodies=%d cands=%d/%d capped=%d/%d %s" % [tag, sd,
			pid, str(home), modes[pid] if pid < modes.size() else "?", _rs(int(hs.minr)), _rs(int(ds.minr)), int(hs.keys),
			int(ds.keys), int(hs.cands), int(ds.cands), int(hs.capped), int(ds.capped), wf])
	var t_scan := Time.get_ticks_msec() - t1
	if lf_only:
		var lfo := _landfix(sd, tag, spots[0].h)
		print("SEED %s seed=%d ms scan=%d total=%d" % [tag, sd, t_scan, Time.get_ticks_msec() - t0])
		return {"pairs": [], "hmin": hmin, "dmin": dmin, "lf": lfo}
	var t2 := Time.get_ticks_msec()
	var out_pairs: Array = []
	for a in n:
		for b in range(a + 1, n):
			var ha: Vector2i = s.players[a].colony.home
			var hb: Vector2i = s.players[b].colony.home
			var dist := Defs.tile_dist(ha, hb)
			var sh := _pair(spots[a].h, spots[b].h, true)
			var ba := _pair(spots[a].d, spots[b].d, false)
			out_pairs.append([int(sh.r), int(ba.r), dist])
			print("PAIR %s seed=%d a=%d b=%d dist=%d ship_r=%s ship_why=%s ship_plans=%d ship_body=%s near_a=%s near_b=%s barge_r=%s barge_why=%s barge_plans=%d" % [
				tag, sd, a, b, dist, _rs(int(sh.r)), String(sh.why), int(sh.plans), String(sh.body), _rs(int(sh.na)),
				_rs(int(sh.nb)), _rs(int(ba.r)), String(ba.why), int(ba.plans)])
	var t_pairs := Time.get_ticks_msec() - t2
	var t3 := Time.get_ticks_msec()
	var lf := _landfix(sd, tag, spots[0].h)
	var t_lf := Time.get_ticks_msec() - t3
	print("SEED %s seed=%d players=%d ms join=%d scan=%d pairs=%d landfix=%d total=%d" % [tag, sd, n, t_join, t_scan,
		t_pairs, t_lf, Time.get_ticks_msec() - t0])
	return {"pairs": out_pairs, "hmin": hmin, "dmin": dmin, "lf": lf}

func _rs(r: int) -> String:
	return "none" if r >= 9999 else str(r)

func _bucket(need: int) -> int:
	for R in RS:
		if need <= R:
			return R
	return 9999

# --- scan mask --------------------------------------------------------------------------------------------------------

## Water mask of the square of radius rr round c (1 = WATER), read chunk rows straight from the world.
func _mask(c: Vector2i, rr: int) -> void:
	m_r = rr
	m_side = 2 * rr + 1
	m_x0 = c.x - rr
	m_y0 = c.y - rr
	mask = PackedByteArray()
	mask.resize(m_side * m_side)
	var n := Defs.CHUNK_SIZE
	for ly in m_side:
		var y := m_y0 + ly
		if y < 0 or y >= Defs.WORLD_H:
			continue
		var lx := 0
		while lx < m_side:
			var wx := posmod(m_x0 + lx, Defs.WORLD_W)
			var ch = s.world.get_chunk(wx / n, y / n)
			var row := (y % n) * n
			var off := wx % n
			var cnt := mini(n - off, m_side - lx)
			var base := ly * m_side + lx
			for i in cnt:
				if ch[row + off + i] == W:
					mask[base + i] = 1
			lx += cnt

func _mw(lx: int, ly: int) -> bool:
	if lx < 0 or ly < 0 or lx >= m_side or ly >= m_side:
		return s.world.tile(m_x0 + lx, m_y0 + ly) == W
	return mask[ly * m_side + lx] == 1

## Spots of `kind` round centre (the mask's centre) up to rmax: {"recs": [[need_r, berth, comp, tl, key]], "minr",
## "keys"}. `c` = the colony whose _enclosed / _cut_off / transport_site are asked; pid >= 0: placement_error_for
## cross-check within COLONY_RADIUS.
func _scan(kind: String, centre: Vector2i, rmax: int, c, pid: int) -> Dictionary:
	var sz: Vector2i = Defs.bdef(kind).size
	var cands: Array = []
	var lo := m_r - rmax
	var hi := m_r + rmax - 1
	for ly in range(lo, hi - sz.y + 2):
		for lx in range(lo, hi - sz.x + 2):
			# cheap: the middle tile of some side is water (needed for a whole water side), the corner is land
			if mask[ly * m_side + lx] == 1:
				continue
			if not (_mw(lx + sz.x / 2, ly - 1) or _mw(lx + sz.x / 2, ly + sz.y) or _mw(lx - 1, ly + sz.y / 2) \
					or _mw(lx + sz.x, ly + sz.y / 2)):
				continue
			var need := maxi(maxi(absi(lx - m_r), absi(lx + sz.x - 1 - m_r)), maxi(absi(ly - m_r), absi(ly + sz.y - 1 - m_r)))
			if need > rmax:
				continue
			cands.append(Vector3i(need, ly, lx))
	cands.sort()
	var quota := {}
	var fails := {}
	var capped := 0
	var recs: Array = []
	var minr := 9999
	var keys := {}
	for cv: Vector3i in cands:
		var lx := cv.z
		var ly := cv.y
		var side := _water_side(lx, ly, sz)
		if side < 0:
			continue
		var bl := _berth_local(lx, ly, sz, side)
		var berth := Vector2i(posmod(m_x0 + bl.x, Defs.WORLD_W), m_y0 + bl.y)
		var comp: int = WaterRoute.component_of(s.world, berth)
		var key := ("B%d_%d" % [berth.x / CELL, berth.y / CELL]) if comp == WaterRoute.BIG_BODY else "L%d" % comp
		var bk := _bucket(cv.x)
		var qk := "%s|%d" % [key, bk]
		var cap := 1 if comp == WaterRoute.BIG_BODY else K_LAKE
		var have := int(quota.get(qk, 0))
		var tl := Vector2i(posmod(m_x0 + lx, Defs.WORLD_W), m_y0 + ly)
		var check_real := pid >= 0 and cv.x <= Defs.COLONY_RADIUS
		if have >= cap and not (check_real and minr == 9999):
			continue
		if int(fails.get(qk, 0)) >= FAIL_CAP and not (check_real and minr == 9999):
			continue
		var e := _ok(kind, tl, c)
		if check_real:
			var e2: String = s.placement_error_for(kind, tl.x, tl.y, pid)
			if (e == "") == (e2 == ""):
				self_agree += 1
			else:
				self_bad += 1
				if self_lines < 12:
					self_lines += 1
					print("SELFCHECK diff kind=%s tl=%s pid=%d mine='%s' real='%s'" % [kind, str(tl), pid, e, e2])
		if e != "":
			fails[qk] = int(fails.get(qk, 0)) + 1
			capped += 1 if int(fails[qk]) == FAIL_CAP else 0
			continue
		minr = mini(minr, cv.x)
		if have >= cap:
			continue
		quota[qk] = have + 1
		keys[key] = true
		recs.append([cv.x, berth, comp, tl, key])
	return {"recs": recs, "minr": minr, "keys": keys.size(), "capped": capped, "cands": cands.size()}

## transport_site's side order: north, south, west, east; the first whose tiles are all water.
func _water_side(lx: int, ly: int, sz: Vector2i) -> int:
	for sd in 4:
		var all_w := true
		var cnt := sz.x if sd < 2 else sz.y
		for i in cnt:
			var t := _side_tile(lx, ly, sz, sd, i)
			if not _mw(t.x, t.y):
				all_w = false
				break
		if all_w:
			return sd
	return -1

func _side_tile(lx: int, ly: int, sz: Vector2i, sd: int, i: int) -> Vector2i:
	match sd:
		0: return Vector2i(lx + i, ly - 1)
		1: return Vector2i(lx + i, ly + sz.y)
		2: return Vector2i(lx - 1, ly + i)
		_: return Vector2i(lx + sz.x, ly + i)

func _berth_local(lx: int, ly: int, sz: Vector2i, sd: int) -> Vector2i:
	var cnt := sz.x if sd < 2 else sz.y
	return _side_tile(lx, ly, sz, sd, cnt / 2)

## The sim's placement rules for a port at top-left tl, minus the distance-from-home rule and the tech lock (both
## handled by the caller): colony.gd placement_error's per-tile loop, transport_site, _enclosed / _cut_off.
func _ok(kind: String, tl: Vector2i, c) -> String:
	var sz: Vector2i = Defs.bdef(kind).size
	var w = s.world
	for oy in sz.y:
		for ox in sz.x:
			var tx := tl.x + ox
			var ty := tl.y + oy
			if not Defs.is_passable(w.tile(tx, ty)):
				return "blocked by terrain"
			if w.blocked.has(Defs.tkey(tx, ty)):
				return "overlaps a building"
			if not w.decks.is_empty() and w.decks.has(Defs.tkey(tx, ty)):
				return "on a bridge"
			if s.civs != null and s.civs.owner_at(tx, ty) >= 0:
				return "belongs to a civ"
	var ts: Dictionary = c.transport_site(kind, tl.x, tl.y)
	if String(ts.e) != "":
		return String(ts.e)
	if c._enclosed(posmod(tl.x, Defs.WORLD_W), tl.y, sz) or c._cut_off(posmod(tl.x, Defs.WORLD_W), tl.y, sz):
		return "colonists can't reach it"
	return ""

# --- water facts ------------------------------------------------------------------------------------------------------

func _water_facts(home: Vector2i) -> String:
	var near := -1
	var near_t := Vector2i(-1, -1)
	var big := -1
	var comp_cache := {}
	for r in m_r + 1:
		if near >= 0 and big >= 0:
			break
		for t in _ring_local(r):
			if not _mw(t.x, t.y):
				continue
			var wt := Vector2i(posmod(m_x0 + t.x, Defs.WORLD_W), m_y0 + t.y)
			if near < 0:
				near = r
				near_t = wt
			if big < 0:
				var cp: int = WaterRoute.component_of(s.world, wt)
				if cp == WaterRoute.BIG_BODY:
					big = r
					break
		if r > RMAX:
			break
	var size := -1
	var kind := "-"
	if near_t.x >= 0:
		size = _flood_count(near_t)
		var cp: int = WaterRoute.component_of(s.world, near_t)
		kind = "big" if cp == WaterRoute.BIG_BODY else "lake"
		if gen >= 2 and s.world.gen.is_ocean(near_t.x, near_t.y):
			kind += "+ocean"
	var deep := _deep_dist(home)
	return "water_near=%d water_near_body=%s water_near_size=%s big_body_dist=%s deep_dist=%s" % [near, kind,
		(">=%d" % LAKE_FLOOD_CAP) if size >= LAKE_FLOOD_CAP else str(size), str(big) if big >= 0 else ">%d" % RMAX,
		str(deep) if deep >= 0 else (">%d" % DEEP_MAX if gen >= 2 else "n/a(gen1)")]

func _ring_local(r: int) -> Array:
	var out: Array = []
	var c := m_r
	if r == 0:
		return [Vector2i(c, c)]
	for d in range(-r, r + 1):
		out.append(Vector2i(c + d, c - r))
		out.append(Vector2i(c + d, c + r))
	for d in range(-r + 1, r):
		out.append(Vector2i(c - r, c + d))
		out.append(Vector2i(c + r, c + d))
	return out

## 4-way water tiles connected to t, counted up to LAKE_FLOOD_CAP (a size measure only; routing never uses it).
func _flood_count(t: Vector2i) -> int:
	var seen := {Defs.tkey(t.x, t.y): true}
	var q: Array = [t]
	var i := 0
	while i < q.size() and seen.size() < LAKE_FLOOD_CAP:
		var p: Vector2i = q[i]
		i += 1
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = p + d
			n.x = posmod(n.x, Defs.WORLD_W)
			if n.y < 0 or n.y >= Defs.WORLD_H:
				continue
			var k := Defs.tkey(n.x, n.y)
			if seen.has(k):
				continue
			if s.world.tile(n.x, n.y) == W:
				seen[k] = true
				q.append(n)
	return seen.size()

## Chebyshev distance to the nearest deep tile (WaterRoute.is_deep: gen 2 ocean below OC_DEEP; noise only, no chunk
## generation), sampled: rings every 4 tiles (sample every 4) to 256, then every 16 (sample every 16) to DEEP_MAX.
func _deep_dist(home: Vector2i) -> int:
	if gen < 2:
		return -1
	var r := 0
	while r <= DEEP_MAX:
		var st := 4 if r <= 256 else 16
		if r == 0:
			if WaterRoute.is_deep(s.world, home.x, home.y):
				return 0
		else:
			var d := -r
			while d <= r:
				for p in [Vector2i(home.x + d, home.y - r), Vector2i(home.x + d, home.y + r), Vector2i(home.x - r, home.y + d),
						Vector2i(home.x + r, home.y + d)]:
					if p.y >= 0 and p.y < Defs.WORLD_H and WaterRoute.is_deep(s.world, p.x, p.y):
						return r
				d += st
		r += st
	return -1

# --- routing ----------------------------------------------------------------------------------------------------------

## The smallest R in RS at which some spot of A and some spot of B (both need_r <= R) are joined by a route the sim
## accepts. {"r", "why", "plans", "body", "na", "nb"}.
func _pair(ra: Array, rb: Array, ship: bool, cap: int = PLANS_PER_PAIR) -> Dictionary:
	var vk := DT.V_SHIP if ship else DT.V_BARGE
	var rng := int(DT.vdef(vk).get("range", 3000))
	var out := {"r": 9999, "why": "no spots", "plans": 0, "body": "-", "na": 9999, "nb": 9999}
	if ra.is_empty() or rb.is_empty():
		out.why = "no spot a" if ra.is_empty() else "no spot b"
		return out
	var cand: Array = []
	var diff_only := true
	var overlap := 0
	var too_far := 0
	for i in ra.size():
		for j in rb.size():
			var a: Array = ra[i]
			var b: Array = rb[j]
			var ca := int(a[2])
			var cb := int(b[2])
			if ca != cb:
				continue
			diff_only = false
			if Vessel.leg_len(a[3], b[3]) < 4:
				overlap += 1      # footprints overlap (both players' best spot is the same shore): not buildable together
				continue
			if Vessel.leg_len(a[1], b[1]) > rng:
				too_far += 1      # a route is never shorter than the straight line: R_FAR without planning
				continue
			cand.append([maxi(int(a[0]), int(b[0])), Vessel.leg_len(a[1], b[1]), i, j])
	if cand.is_empty() and not diff_only:
		out.why = "shared body but straight line > range (%d) or overlap (%d)" % [too_far, overlap]
		return out
	if cand.is_empty():
		# no shared water id: the planner's COMP phase says R_NO_WATER; plan the nearest pair once to show it
		var a0: Array = ra[0]
		var b0: Array = rb[0]
		var p = WaterRoute.plan(s.world, a0[1], b0[1], ship, rng)
		out.plans = 1
		out.why = "no shared body (planner reason %d)" % int(p.reason) if not (p.done and p.result.size() >= 2) else "PLANNED?!"
		return out
	cand.sort()
	var failed := {}    # key pair -> fails
	var last := "-"
	for cv in cand:
		if int(out.plans) >= cap:
			last += " (plan cap)"
			break
		var a: Array = ra[int(cv[2])]
		var b: Array = rb[int(cv[3])]
		var kp := "%s|%s" % [String(a[4]), String(b[4])]
		if int(failed.get(kp, 0)) >= 2:
			continue
		out.plans = int(out.plans) + 1
		var p = WaterRoute.plan(s.world, a[1], b[1], ship, rng)
		var rc := -1
		if p.done and p.result.size() >= 2:
			rc = TLines.check_route(s.world, WaterRoute, vk, p.result)
			if rc == TLines.R_OK:
				out.r = _bucket(int(cv[0]))
				out.why = "ok len=%d" % WaterRoute.length_of(s.world, p.result)
				out.body = "big" if int(a[2]) == WaterRoute.BIG_BODY else "lake"
				out.na = int(a[0])
				out.nb = int(b[0])
				return out
			last = "check %d" % rc
		else:
			last = "plan %d" % int(p.reason)
			if int(p.reason) == WaterRoute.R_NO_WATER or int(p.reason) == WaterRoute.R_FAR:
				failed[kp] = 2
		failed[kp] = maxi(int(failed.get(kp, 0)), int(failed.get(kp, 0)) + 1)
	out.why = "failed (last %s; skipped far=%d overlap=%d)" % [last, too_far, overlap]
	return out

# --- landing alternative ----------------------------------------------------------------------------------------------

## [p0 has a harbour within COLONY_RADIUS (0/1), candidates that keep the landing rules, candidates joined by ship].
func _landfix(sd: int, tag: String, p0recs: Array) -> Array:
	var near0: Array = []
	for r in p0recs:
		if int(r[0]) <= lf_r:
			near0.append(r)
	if near0.is_empty():
		print("LANDFIX %s seed=%d p0_harbour64=no" % [tag, sd])
		return [0, 0, 0, 9999]
	var home0: Vector2i = s.players[0].colony.home
	var homes := [home0]
	var roads := [s.players[0].colony.roads]
	var ai := PackedInt32Array()
	var caps := PackedInt32Array()
	Player._land_ai(s.civs, ai, caps)
	var lat0: int = CD.LAT_MARGIN
	var lat1: int = Defs.WORLD_H - CD.LAT_MARGIN
	var cands: Array = []
	for r in range(Player.LAND_RING_MIN, Player.LAND_RING_MAX + 1, Player.LAND_RING_STEP):
		for i in LAND_ANGLES2:
			var t := (i * 8 * r) / LAND_ANGLES2
			var d: Vector2i = Player._land_square(t, r)
			var x := posmod(home0.x + d.x, Defs.WORLD_W)
			var y := home0.y + d.y
			if y < lat0 or y >= lat1:
				continue
			if not Player._land_same(s, x, y):
				continue
			if Player._land_short(x, y, ai) > 0:
				continue
			cands.append(Vector2i(x, y))
	# bounded sample: every k-th survivor, at most lf_tests site tests
	var stride := maxi(1, int(ceil(float(cands.size()) / lf_tests)))
	var best := 9999
	var ok_n := 0
	var harb_n := 0
	var conn_n := 0
	var plans := 0
	var c0 = s.players[0].colony
	var tested := 0
	var ci := 0
	while ci < cands.size():
		var cv: Vector2i = cands[ci]
		ci += stride
		tested += 1
		var got: Array = Player._land_site(s, cv.x, cv.y)
		var spot: Vector2i = got[0]
		if spot.x < 0 or Player._land_short(spot.x, spot.y, ai) > 0 or not Player._land_players_ok(spot, homes, roads) \
				or not Player._land_same(s, spot.x, spot.y):
			continue
		ok_n += 1
		_mask(spot, lf_r + PAD)
		var hs := _scan("harbour", spot, lf_r, c0, -1)
		if hs.recs.is_empty():
			continue
		harb_n += 1
		if plans >= lf_plans:
			continue
		var pr := _pair(near0, hs.recs, true, LF_PLANS_PER_CAND)
		plans += int(pr.plans)
		if int(pr.r) <= lf_r:
			conn_n += 1
			best = mini(best, int(pr.r))
	print("LANDFIX %s seed=%d p0_harbour64=yes ring_cands=%d site_tests=%d rules_ok=%d with_harbour64=%d connected=%d plans=%d best_r=%s" % [
		tag, sd, cands.size(), tested, ok_n, harb_n, conn_n, plans, _rs(best)])
	return [1, ok_n, conn_n, best]
