extends RefCounted
## Army arena scenarios (stage 5, lane A1): static builders shared by tools/army_arena.gd and the tests.
## Each tactical scenario pits side A (faction PLAYER, 0) against side B (faction BANDIT, 1) on a painted arena
## (grass box ringed by water, which blocks movement but neither sight nor elevation) and checks that the
## SMALLER force wins because of tactics, except "control" (equal kinds, equal ground: the bigger side wins).
## Deterministic: no floats, no RNG; every run of a scenario gives the same result.
##
## API (stable; tests/test_army_core.gd may call it):
##   names() -> PackedStringArray                every tactical scenario, in run order
##   run(name, lod, max_ticks = 0) -> Dictionary build + run to the end. lod = AD.Lod.HOT or AD.Lod.WARM
##       -> {name, lod, winner, expect, ok, up: [a, b], alive: [a, b], initial: [a, b], ticks, note, walls_broken}
##       winner 0 = side A, 1 = side B, -1 = draw (timeout with equal surviving fractions)
##   build(name, lod) -> Dictionary              {army, world, walls, expect, max_ticks, events, initial, note}
##   run_ctx(ctx, max_ticks = 0, offset = 0)     run a built scenario (same result dict as run); `offset` starts the
##                                               army clock there, so the think / morale / warm slices run in another phase
##   sweep(name, lod, n = OFFSETS) -> Dictionary the scenario at start offsets 0..n-1 (one run is chaotic: a slice phase
##       can flip a close fight) -> {name, lod, expect, n, wins: [a, b, draw], ok (expected side won every run),
##       winner (side that won most runs), mean10: [a, b] (mean alive x 10), down10: [a, b] (mean downed or dead x 10),
##       initial, runs: [result per offset]}
##   lod_close_mean(hot_sweep, warm_sweep) -> bool THE LOD METRIC: same majority winner, and the MEAN alive per side over
##       the offsets within max(1, initial x 15 / 100) of each other (single runs differ by chance, means must not)
##   count_up(army) -> PackedInt32Array          [side A, side B] units standing (not downed, routed or dead)
##   count_sides(army) -> PackedInt32Array      [standing A, standing B, alive A, alive B] (alive: not downed/dead)
##   lod_close(hot, warm) -> bool                one run each: same winner, survivors (alive) per side within 15 % of
##                                               its initial size (at least 1 unit); a report line, lod_close_mean decides
##   hit_table() -> Dictionary                   static pair check: fewest hits any attacker kind needs to drop
##       any defender kind with every bonus stacked {min_hits, min_pair, min_back_pct, back_pair}
##   make_world(seed) -> World ; paint(world, x0, y0, w, h, terrain) ; arena(world, cx, cy, hw, hh)
##   squad(army, fac, kind, n, cx, cy, cols, spacing, back, face) -> squad id (tile coords; rows go `back` in y)
##   build_perf(units, giant) -> Dictionary      {army, world, groups, centers}: battle groups of 100 (50 vs 50,
##       mixed melee + archers) 100 tiles apart, army.focus on the first FOCUS_MAX; giant = one blob
## ArenaWalls: the walls hook (ARMY_CONTRACT section 6) over a Dictionary of pieces; place(tx, ty, kind, owner).

const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const ArmyScript = preload("res://sim/army/army.gd")
const WorldScript = preload("res://sim/world.gd")
const T = Defs.Terrain

const AX := 1000          # arena centre (tiles)
const AY := 5000
const SIDE_A := AD.Faction.PLAYER
const SIDE_B := AD.Faction.BANDIT
const N_FACE := 6         # Los octants: 0 E, 2 S, 4 W, 6 N
const S_FACE := 2

static var trace := 0     # > 0: run_ctx prints a state line every `trace` ticks (debugging)
static var trace_squads := true   # trace lines also show each squad's casualty / shock penalty and leader
const ANVIL_N := 6        # flank / flank_front: men in the holding line (tight); the hammer is 3 more
const HAMMER_T := 30      # flank / flank_front: the 3 are sent in as the lines meet, so they land while the anvil
                          # still holds (sent at 90 they arrived after the 6 had fallen: a late reserve, not a flank)
const OFFSETS := 8        # sweep(): start-tick offsets 0..7 (the think slice is 8 ticks)

const NAMES := ["ridge", "brace", "flank", "flank_front", "ambush", "gap", "control", "weak3", "militia12"]

static func names() -> PackedStringArray:
	return PackedStringArray(NAMES)

# --- Walls hook ----------------------------------------------------------------------------------------

class ArenaWalls extends RefCounted:
	const AD = preload("res://sim/army/army_defs.gd")
	const Defs = preload("res://sim/defs.gd")
	var pieces := {}        # tile key -> [kind (String), hp milli, owner faction]
	var broken := 0

	func place(tx: int, ty: int, kind: String, owner: int) -> void:
		assert(AD.STRUCTS.has(kind))
		pieces[Defs.tkey(tx, ty)] = [kind, int(AD.STRUCTS[kind].hp) * AD.MILLI, owner]

	func piece_at(tx: int, ty: int) -> int:
		var k := Defs.tkey(tx, ty)
		return k if pieces.has(k) else -1

	func blocks_move(tx: int, ty: int, fac: int) -> bool:
		var p = pieces.get(Defs.tkey(tx, ty))
		if p == null:
			return false
		return not (p[0] == "gate" and int(p[2]) == fac)

	func blocks_los(tx: int, ty: int) -> bool:
		var p = pieces.get(Defs.tkey(tx, ty))
		return p != null and bool(AD.STRUCTS[p[0]].los)

	func cover_at(tx: int, ty: int) -> int:
		var p = pieces.get(Defs.tkey(tx, ty))
		return 0 if p == null else int(AD.STRUCTS[p[0]].cover)

	func elev_at(tx: int, ty: int) -> int:
		var p = pieces.get(Defs.tkey(tx, ty))
		return 0 if p == null else int(AD.STRUCTS[p[0]].elev)

	func armour_at(tx: int, ty: int) -> int:
		var p = pieces.get(Defs.tkey(tx, ty))
		return 0 if p == null else int(AD.STRUCTS[p[0]].arm)

	func hpmax_at(tx: int, ty: int) -> int:
		var p = pieces.get(Defs.tkey(tx, ty))
		return 0 if p == null else int(AD.STRUCTS[p[0]].hp) * AD.MILLI

	func damage(tx: int, ty: int, milli: int) -> void:
		var k := Defs.tkey(tx, ty)
		var p = pieces.get(k)
		if p == null or milli <= 0:
			return
		p[1] = int(p[1]) - milli
		if int(p[1]) <= 0:
			pieces.erase(k)
			broken += 1

	func hp_at(tx: int, ty: int) -> int:
		var p = pieces.get(Defs.tkey(tx, ty))
		return 0 if p == null else int(p[1])

# --- Terrain helpers -----------------------------------------------------------------------------------

static func make_world(seed: int = 77):
	return WorldScript.new(seed)

## Paint a w x h tile box (top-left x0, y0) with terrain t.
static func paint(world, x0: int, y0: int, w: int, h: int, t: int) -> void:
	for yy in range(y0, y0 + h):
		for xx in range(x0, x0 + w):
			world.set_tile(xx, yy, t)

## Grass box of half-size hw x hh around (cx, cy), ringed by 2 tiles of water; then every chunk it touches is
## generated so no chunk generation happens inside a timed tick.
static func arena(world, cx: int, cy: int, hw: int, hh: int) -> void:
	paint(world, cx - hw - 2, cy - hh - 2, 2 * hw + 5, 2 * hh + 5, T.WATER)
	paint(world, cx - hw, cy - hh, 2 * hw + 1, 2 * hh + 1, T.GRASS)
	pregen(world, cx - hw - 2, cy - hh - 2, 2 * hw + 5, 2 * hh + 5)

static func pregen(world, x0: int, y0: int, w: int, h: int) -> void:
	var cs := Defs.CHUNK_SIZE
	for cy in range(floori(float(y0) / cs), floori(float(y0 + h) / cs) + 1):
		for cx in range(floori(float(x0) / cs), floori(float(x0 + w) / cs) + 1):
			world.get_chunk(cx, cy)

# --- Units --------------------------------------------------------------------------------------------

## A squad of n `kind` for faction fac, rows of `cols` centred on tile (cx, cy), `spacing` tiles apart; each
## new row goes `back` tiles further in y (+1 south, -1 north). Every member faces `face` (Los octant).
static func squad(a, fac: int, kind: String, n: int, cx: int, cy: int, cols: int, spacing: int, back: int, face: int) -> int:
	var sq: int = a.squads.create(fac)
	for i in n:
		var c := i % cols
		var r := i / cols
		var tx := cx + (c * 2 - (cols - 1)) * spacing / 2
		var ty := cy + r * spacing * back
		var u: int = a.spawn(kind, fac, tx * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq)
		a.face[u] = face
	return sq

static func order(a, sq: int, op: int, tx: int, ty: int, stance: int, form: int = AD.Form.LINE) -> void:
	a.squads.stance[sq] = stance
	a.squads.form[sq] = form
	a.set_order(sq, op, tx, ty)

static func count_up(a) -> PackedInt32Array:
	var c := count_sides(a)
	return PackedInt32Array([c[0], c[1]])

## [standing A, standing B, alive A, alive B]: standing = not downed, routing or dead; alive = not downed or dead
## (routers count: they live and rally).
static func count_sides(a) -> PackedInt32Array:
	var out := PackedInt32Array([0, 0, 0, 0])
	for u in a.n:
		var st: int = a.state[u]
		if st == AD.St.FREE or st == AD.St.DOWNED:
			continue
		var f: int = a.faction[u]
		if f != SIDE_A and f != SIDE_B:
			continue
		var i := 0 if f == SIDE_A else 1
		out[2 + i] += 1
		if st != AD.St.ROUT:
			out[i] += 1
	return out

static func _new_army(lod: int):
	var a = ArmyScript.new()
	var w = make_world(77)
	a.attach_world(w)
	a.lod_force = lod
	return [a, w]

# --- Scenarios ----------------------------------------------------------------------------------------

static func build(name: String, lod: int) -> Dictionary:
	var aw: Array = _new_army(lod)
	var a = aw[0]
	var w = aw[1]
	var c := {"name": name, "army": a, "world": w, "walls": null, "expect": 0, "max_ticks": 3600, "events": [], "note": ""}
	match name:
		"ridge":
			# (b)+(c): 10 archers on a rock ridge (high ground) behind a palisade vs 20 swordsmen on open ground.
			arena(w, AX, AY, 15, 24)
			paint(w, AX - 15, AY - 24, 31, 17, T.ROCK)          # rows -24..-8 are the ridge
			var wl := ArenaWalls.new()
			for xx in range(AX - 15, AX + 16):
				wl.place(xx, AY - 8, "palisade", SIDE_A)
			a.set_walls(wl)
			c.walls = wl
			var arch := squad(a, SIDE_A, "archer", 10, AX, AY - 10, 5, 2, -1, S_FACE)
			order(a, arch, AD.Op.HOLD, -1, -1, AD.Stance.DEFENSIVE)
			var s1 := squad(a, SIDE_B, "swordsman", 10, AX - 5, AY + 14, 10, 1, 1, N_FACE)
			var s2 := squad(a, SIDE_B, "swordsman", 10, AX + 6, AY + 14, 10, 1, 1, N_FACE)
			order(a, s1, AD.Op.ENGAGE, AX - 3, AY - 12, AD.Stance.AGGRESSIVE)
			order(a, s2, AD.Op.ENGAGE, AX + 3, AY - 12, AD.Stance.AGGRESSIVE)
			c.expect = 0
			c.note = "10 archers, ridge + palisade, vs 20 swordsmen"
		"brace":
			# (a)+(e): 8 spear militia, braced in tight formation holding, vs 12 riders charging.
			arena(w, AX, AY, 20, 24)
			var sp := squad(a, SIDE_A, "militia", 8, AX, AY, 4, 1, 1, N_FACE)
			order(a, sp, AD.Op.HOLD, -1, -1, AD.Stance.DEFENSIVE, AD.Form.TIGHT)
			var r1 := squad(a, SIDE_B, "rider", 12, AX, AY - 18, 6, 2, -1, S_FACE)
			order(a, r1, AD.Op.ENGAGE, AX, AY, AD.Stance.AGGRESSIVE)
			c.expect = 0
			c.note = "8 braced spears vs 12 riders"
		"flank":
			# (d)+(j)+(e): 12 swordsmen attack ANVIL_N (6) holding in tight order (the anvil); 3 more hit their rear (the hammer).
			arena(w, AX, AY, 20, 26)
			var m := squad(a, SIDE_A, "swordsman", 12, AX, AY, 12, 1, 1, N_FACE)
			order(a, m, AD.Op.ENGAGE, AX, AY - 3, AD.Stance.AGGRESSIVE)
			var f1 := squad(a, SIDE_B, "swordsman", ANVIL_N, AX, AY - 4, ANVIL_N, 1, -1, S_FACE)
			order(a, f1, AD.Op.HOLD, -1, -1, AD.Stance.DEFENSIVE, AD.Form.TIGHT)     # the anvil: pins them
			var f2 := squad(a, SIDE_B, "swordsman", 3, AX, AY + 7, 3, 1, 1, N_FACE)    # the hammer
			order(a, f2, AD.Op.HOLD, -1, -1, AD.Stance.HOLD_FIRE)
			# the hammer moves once the anvil has pinned them (3 s in), so it lands on their backs, not their front
			c.events = [[HAMMER_T, func(ar) -> void:
				ar.squads.stance[f2] = AD.Stance.AGGRESSIVE
				ar.set_order(f2, AD.Op.ENGAGE, AX, AY - 2)]]
			c.expect = 1
			c.note = "12 swordsmen vs %d front (tight, holding) + 3 rear" % ANVIL_N
		"flank_front":
			# Control for "flank": the same 3 join the anvil's FRONT (extending its line) at the same moment. No blow
			# lands from behind, so it is 12 against 11 head on and the bigger side wins: the flank, not the extra
			# three men, decides "flank".
			arena(w, AX, AY, 20, 26)
			var m := squad(a, SIDE_A, "swordsman", 12, AX, AY, 12, 1, 1, N_FACE)
			order(a, m, AD.Op.ENGAGE, AX, AY - 3, AD.Stance.AGGRESSIVE)
			var f1 := squad(a, SIDE_B, "swordsman", ANVIL_N, AX, AY - 4, ANVIL_N, 1, -1, S_FACE)
			order(a, f1, AD.Op.HOLD, -1, -1, AD.Stance.DEFENSIVE, AD.Form.TIGHT)
			var f2 := squad(a, SIDE_B, "swordsman", 3, AX + 5, AY - 4, 3, 1, -1, S_FACE)   # beside the anvil, same row
			order(a, f2, AD.Op.HOLD, -1, -1, AD.Stance.HOLD_FIRE)
			c.events = [[HAMMER_T, func(ar) -> void:
				ar.squads.stance[f2] = AD.Stance.AGGRESSIVE
				ar.set_order(f2, AD.Op.ENGAGE, AX + 5, AY - 1)]]
			c.expect = 0
			c.note = "12 swordsmen vs %d front (tight, holding) + 3 more at the front" % ANVIL_N
		"ambush":
			# (g): 8 archers hidden in a forest edge vs 12 swordsmen marching past.
			arena(w, AX, AY, 30, 16)
			paint(w, AX - 14, AY - 14, 29, 9, T.FOREST)       # rows -14..-6
			var ar := squad(a, SIDE_A, "archer", 8, AX, AY - 6, 8, 1, -1, S_FACE)
			order(a, ar, AD.Op.HOLD, -1, -1, AD.Stance.DEFENSIVE)
			var col := squad(a, SIDE_B, "swordsman", 12, AX - 24, AY + 2, 3, 1, 1, 0)
			order(a, col, AD.Op.ENGAGE, AX + 28, AY + 2, AD.Stance.AGGRESSIVE, AD.Form.COLUMN)
			c.expect = 0
			c.note = "8 hidden archers vs 12 marching swordsmen"
		"gap":
			# (f)+(c): a stone wall with a 1-tile gap held by 2 guards, 4 archers on the wall, vs 18 thugs.
			arena(w, AX, AY, 16, 22)
			var wl := ArenaWalls.new()
			for xx in range(AX - 16, AX + 17):
				if xx != AX:
					wl.place(xx, AY, "stone_wall", SIDE_A)
			a.set_walls(wl)
			c.walls = wl
			# the guards plug the gap from inside (only one attacker at a time can stand in it); the archers stand
			# against the wall (shooting over the parapet) clear of the gap
			var g: int = a.squads.create(SIDE_A)
			for gx in [AX, AX - 1]:
				var gu: int = a.spawn("guard", SIDE_A, gx * AD.SUB + AD.SUB / 2, (AY + 1) * AD.SUB + AD.SUB / 2, g)
				a.face[gu] = N_FACE
			order(a, g, AD.Op.HOLD, -1, -1, AD.Stance.DEFENSIVE)
			var ar2: int = a.squads.create(SIDE_A)
			for xx in [AX - 3, AX - 2, AX + 2, AX + 3]:
				var u: int = a.spawn("archer", SIDE_A, xx * AD.SUB + AD.SUB / 2, (AY + 1) * AD.SUB + AD.SUB / 2, ar2)
				a.face[u] = N_FACE
			order(a, ar2, AD.Op.HOLD, -1, -1, AD.Stance.DEFENSIVE)
			for k in 2:
				var t := squad(a, SIDE_B, "bandit_thug", 9, AX - 4 + k * 8, AY - 14, 3, 1, -1, S_FACE)
				order(a, t, AD.Op.ENGAGE, AX, AY + 2, AD.Stance.AGGRESSIVE)
			# a 1-tile gap holds one man: count the standing men in it every tick (sweep_check: never more than 1)
			var gk := Defs.tkey(AX, AY)
			c.watch = func(ar, st: Dictionary) -> void:
				var k := 0
				for u in ar.n:
					var s0: int = ar.state[u]
					if s0 != AD.St.FREE and s0 != AD.St.DOWNED and ar.tk[u] == gk:
						k += 1
				if k > int(st.get("gap_max", 0)):
					st.gap_max = k
			c.expect = 0
			c.note = "2 guards + 4 archers at a wall gap vs 18 thugs"
		"control":
			# Control: equal kinds, equal ground, open field: the bigger side wins.
			arena(w, AX, AY, 20, 20)
			var ca := squad(a, SIDE_A, "swordsman", 12, AX, AY + 4, 6, 1, 1, N_FACE)
			order(a, ca, AD.Op.ENGAGE, AX, AY - 4, AD.Stance.AGGRESSIVE)
			var cb := squad(a, SIDE_B, "swordsman", 10, AX, AY - 4, 5, 1, -1, S_FACE)
			order(a, cb, AD.Op.ENGAGE, AX, AY + 4, AD.Stance.AGGRESSIVE)
			c.expect = 0
			c.note = "12 vs 10 swordsmen, open ground"
		"weak3":
			# Three weak units beat one strong one when the sums say so (3 thugs vs 1 guard).
			arena(w, AX, AY, 12, 12)
			var wa := squad(a, SIDE_A, "guard", 1, AX, AY + 3, 1, 1, 1, N_FACE)
			order(a, wa, AD.Op.ENGAGE, AX, AY - 3, AD.Stance.AGGRESSIVE)
			var wb := squad(a, SIDE_B, "bandit_thug", 3, AX, AY - 3, 3, 1, -1, S_FACE)
			order(a, wb, AD.Op.ENGAGE, AX, AY + 3, AD.Stance.AGGRESSIVE)
			c.expect = 1
			c.note = "1 guard vs 3 thugs"
		"militia12":
			# Sanity (model 5.3): 12 militia beat 8 bandit thugs with a few downed.
			arena(w, AX, AY, 20, 20)
			var ma := squad(a, SIDE_A, "militia", 12, AX, AY + 4, 6, 1, 1, N_FACE)
			order(a, ma, AD.Op.ENGAGE, AX, AY - 4, AD.Stance.AGGRESSIVE)
			var mb := squad(a, SIDE_B, "bandit_thug", 8, AX, AY - 4, 4, 1, -1, S_FACE)
			order(a, mb, AD.Op.ENGAGE, AX, AY + 4, AD.Stance.AGGRESSIVE)
			c.expect = 0
			c.note = "12 militia vs 8 thugs"
		_:
			push_error("army_scenarios: unknown scenario %s" % name)
	c.initial = count_up(a)
	return c

static func run(name: String, lod: int, max_ticks: int = 0) -> Dictionary:
	return run_ctx(build(name, lod), max_ticks)

## Tick until one side has nobody standing (checked once a second) or the limit; events fire at their tick.
static func run_ctx(c: Dictionary, max_ticks: int = 0, offset: int = 0) -> Dictionary:
	var a = c.army
	a.clock = offset
	var limit: int = max_ticks if max_ticks > 0 else int(c.max_ticks)
	var ev: Array = c.events
	var ei := 0
	var t := 0
	var up := count_up(a)
	var stats := {}
	var watch = c.get("watch")
	while t < limit:
		while ei < ev.size() and int(ev[ei][0]) <= t:
			(ev[ei][1] as Callable).call(a)
			ei += 1
		a.tick(null)
		t += 1
		if watch != null:
			(watch as Callable).call(a, stats)
		if trace > 0 and t % trace == 0:
			print(trace_line(a, t))
		if t % 30 == 0:
			up = count_up(a)
			if up[0] == 0 or up[1] == 0:
				break
	var init: PackedInt32Array = c.initial
	var sides := count_sides(a)
	var winner := -1
	if up[0] == 0 and up[1] > 0:
		winner = 1
	elif up[1] == 0 and up[0] > 0:
		winner = 0
	else:
		var fa := up[0] * 1000 / maxi(1, init[0])
		var fb := up[1] * 1000 / maxi(1, init[1])
		winner = 0 if fa > fb else (1 if fb > fa else -1)
	return {"name": c.name, "lod": a.lod_force, "winner": winner, "expect": c.expect, "ok": winner == int(c.expect),
		"up": [up[0], up[1]], "alive": [sides[2], sides[3]], "initial": [init[0], init[1]], "ticks": t, "note": c.note,
		"walls_broken": c.walls.broken if c.walls != null else 0, "offset": offset, "stats": stats}

## The scenario at start offsets 0..n-1 (see the header): wins per side, mean alive and mean downed per side.
static func sweep(name: String, lod: int, n: int = OFFSETS) -> Dictionary:
	var wins := [0, 0, 0]
	var sum := [0, 0]
	var runs := []
	var r := {}
	for o in n:
		r = run_ctx(build(name, lod), 0, o)
		runs.append(r)
		var w := int(r.winner)
		wins[w if w >= 0 else 2] += 1
		sum[0] += int(r.alive[0])
		sum[1] += int(r.alive[1])
	var init: Array = r.initial
	var ex := int(r.expect)
	var nn := maxi(1, n)
	var sw := {"name": name, "lod": lod, "expect": ex, "n": n, "wins": wins, "ok": wins[ex] == n,
		"winner": 0 if wins[0] > wins[1] else (1 if wins[1] > wins[0] else -1),
		"mean10": [sum[0] * 10 / nn, sum[1] * 10 / nn],
		"down10": [(int(init[0]) * n - sum[0]) * 10 / nn, (int(init[1]) * n - sum[1]) * 10 / nn],
		"initial": init, "runs": runs}
	sw.why = sweep_check(sw)
	if sw.why != "":
		sw.ok = false
	return sw

## A scenario's own rule over its sweep beyond "the expected side won every run": "" = passes, else the reason.
##   gap: never more than one man in the 1-tile gap at once (a gap holds one); militia12: the militia lose 4-5
##   (model 5.3; mean downed or dead over the offsets); flank / flank_front: the hammer decides clearly (the winner
##   keeps at least CLEAR_PCT % of its men standing on average, so the result is no knife edge).
const CLEAR_PCT := 40
static func sweep_check(sw: Dictionary) -> String:
	var why := ""
	match String(sw.name):
		"gap":
			var most := 0
			for q in sw.runs:
				most = maxi(most, int(q.stats.get("gap_max", 0)))
			if most > 1:
				why = "the gap held %d men at once (one fits)" % most
		"militia12":
			var d: int = sw.down10[0]
			if d < 40 or d > 50:
				why = "militia lost %d.%d (model: 4-5)" % [d / 10, d % 10]
		"flank", "flank_front":
			var ex := int(sw.expect)
			var up := 0
			for q in sw.runs:
				up += int(q.up[ex])
			var need: int = int(sw.initial[ex]) * CLEAR_PCT * int(sw.n)
			if up * 100 < need:
				why = "no clear win: %s kept %d.%d of %d standing (need %d %%)" % ["A" if ex == 0 else "B", up * 10 / maxi(1, sw.n) / 10,
					up * 10 / maxi(1, sw.n) % 10, int(sw.initial[ex]), CLEAR_PCT]
	return why

## Debug picture of both sides: standing / routing / down-or-dead, mean morale, hp left, fighting, in reach.
static func trace_line(a, t: int) -> String:
	var out := "DBG t=%d" % t
	for f in [SIDE_A, SIDE_B]:
		var up := 0; var rout := 0; var mor := 0; var hp := 0; var fight := 0; var reach := 0; var brk := 0; var supp := 0; var flk := 0
		for u in a.n:
			if a.state[u] == AD.St.FREE or a.faction[u] != f or a.state[u] == AD.St.DOWNED:
				continue
			hp += a.hp[u] / AD.MILLI
			if a.state[u] == AD.St.ROUT:
				rout += 1
				continue
			up += 1
			if a.now - a.flank_t[u] <= AD.FLANK_MEMORY:
				flk += 1
			mor += a.morale[u]
			supp += a.supp[u]
			if a.state[u] == AD.St.FIGHT:
				fight += 1
			if a.stand[u] == 1:
				reach += 1
			if a.brk[u] >= 0:
				brk += 1
		var shock := 0
		var sqs := ""
		for sq in a.squads.n:
			if a.squads.alive[sq] != 0 and a.squads.faction[sq] == f:
				shock = maxi(shock, a.squads.shock[sq] + a.squads.cas[sq])
				if trace_squads:
					var ld: int = a.squads.leader[sq]
					sqs += " [sq%d cas=%d shock=%d ld=%d%s fr=%d sp=%d 2f=%d]" % [sq, a.squads.cas[sq], a.squads.shock[sq], ld, "" if ld < 0 else ("/st%d" % a.state[ld]),
						a.squads.front[sq], a.squads.span[sq], a.squads.flank[sq]]
		out += " | %s up=%d rout=%d hp=%d mor=%d supp=%d fight=%d reach=%d brk=%d pen=%d flk=%d" % ["A" if f == SIDE_A else "B",
			up, rout, hp, mor / maxi(1, up), supp / maxi(1, up), fight, reach, brk, shock, flk] + sqs
	return out

## THE LOD metric: same majority winner over the offsets and mean alive per side within max(1, initial x 15 %).
static func lod_close_mean(hot: Dictionary, warm: Dictionary) -> bool:
	if int(hot.winner) != int(warm.winner):
		return false
	for s in 2:
		var tol := maxi(1, int(hot.initial[s]) * 15 / 100)
		if absi(int(hot.mean10[s]) - int(warm.mean10[s])) > tol * 10:
			return false
	return true

static func lod_close(hot: Dictionary, warm: Dictionary) -> bool:
	if int(hot.winner) != int(warm.winner):
		return false
	for s in 2:
		var tol := maxi(1, int(hot.initial[s]) * 15 / 100)
		if absi(int(hot.alive[s]) - int(warm.alive[s])) > tol:
			return false
	return true

# --- Static checks ----------------------------------------------------------------------------------

## Every attacker kind vs every defender kind with every bonus stacked (max hit, ambush x charge): the fewest
## hits to drop the defender (must be >= 3: no one-shots), and with every malus stacked (min hit, worst counter,
## full armour) the smallest share of the attacker's raw damage that still lands (a weaker unit always hurts).
static func hit_table() -> Dictionary:
	const C = preload("res://sim/army/combat.gd")
	var min_hits := 1 << 30
	var min_pair := ""
	var min_back := 1 << 30
	var back_pair := ""
	for ka in AD.UNITS.size():
		var ra: Dictionary = AD.UNITS[ka]
		for kd in AD.UNITS.size():
			var rd: Dictionary = AD.UNITS[kd]
			var hpm := int(rd.hp) * AD.MILLI
			var best := C.damage_q(int(ra.dmg) * AD.MILLI, AD.HIT_MAX, AD.counter(int(ra.cls), int(rd.cls)),
				int(rd.arm) - int(ra.pen), 1000 * AD.AMBUSH_PCT / 100 * AD.CHARGE_PCT / 100, hpm)
			var per := maxi(1, best >> AD.FRAC_BITS)
			var hits := (hpm + per - 1) / per
			if hits < min_hits:
				min_hits = hits
				min_pair = "%s->%s" % [ra.id, rd.id]
			var worst := C.damage_q(int(ra.dmg) * AD.MILLI, AD.HIT_MIN, AD.counter(int(ra.cls), int(rd.cls)),
				int(rd.arm) - int(ra.pen), 1000, hpm)
			var pct := (worst >> AD.FRAC_BITS) * 1000 / (int(ra.dmg) * AD.MILLI)   # per mille of raw dmg
			if pct < min_back:
				min_back = pct
				back_pair = "%s->%s" % [ra.id, rd.id]
	return {"min_hits": min_hits, "min_pair": min_pair, "min_back_pml": min_back, "back_pair": back_pair}

# --- Perf layout ------------------------------------------------------------------------------------------

## `units` soldiers in battle groups of 100 (50 vs 50: 70 % melee, 30 % archers), group centres 100 tiles apart
## along x, sides 4 tiles apart and engaging; army.focus on the first FOCUS_MAX groups (the rest run WARM).
## giant = one blob of units/2 vs units/2 (HOT_MAX_UNITS caps the hot detail).
static func build_perf(units: int, giant: bool) -> Dictionary:
	var a = ArmyScript.new()
	var w = make_world(91)
	a.attach_world(w)
	var centers: Array = []
	if giant:
		var side := units / 2
		var cols := 50
		var rows := (side + cols - 1) / cols
		var hh := rows + 12
		arena(w, AX, AY, cols / 2 + 20, hh + 8)
		_perf_side(a, SIDE_A, side, AX, AY + 2, cols, 1, AY - 2)
		_perf_side(a, SIDE_B, side, AX, AY - 2, cols, -1, AY + 2)
		centers.append(Vector2i(AX, AY))
	else:
		var groups := maxi(1, (units + 99) / 100)
		var left := units
		for g in groups:
			var gx := AX + g * 100
			var here := mini(100, left)
			left -= here
			arena(w, gx, AY, 30, 30)
			_perf_side(a, SIDE_A, here / 2, gx, AY + 2, 12, 1, AY - 2)
			_perf_side(a, SIDE_B, here - here / 2, gx, AY - 2, 12, -1, AY + 2)
			centers.append(Vector2i(gx, AY))
	var pts: Array = []
	for i in mini(AD.FOCUS_MAX, centers.size()):
		pts.append([centers[i].x, centers[i].y])
	a.apply_command({"type": "army_focus", "points": pts})
	return {"army": a, "world": w, "groups": centers.size(), "centers": centers}

## One side of a perf group: melee in front rows (cols wide), archers 3 rows behind, squads of <= 12.
static func _perf_side(a, fac: int, n: int, cx: int, cy: int, cols: int, back: int, ty: int) -> void:
	var melee := n * 7 / 10
	var arch := n - melee
	var face := S_FACE if back < 0 else N_FACE
	var placed := 0
	var row := 0
	var sq := -1
	var in_sq := 0
	for i in n:
		var is_arch := i >= melee
		if i == melee:
			row = (melee + cols - 1) / cols + 2
			placed = 0
			in_sq = AD.SQUAD_MAX
		if sq < 0 or in_sq >= AD.SQUAD_MAX:
			if sq >= 0:
				order(a, sq, AD.Op.ENGAGE, cx, ty, AD.Stance.AGGRESSIVE)
			sq = a.squads.create(fac)
			in_sq = 0
		var c := placed % cols
		var r := row + placed / cols
		var tx := cx + c - cols / 2
		var tyy := cy + r * back
		var u: int = a.spawn("archer" if is_arch else ("militia" if (i & 1) == 0 else "swordsman"), fac,
			tx * AD.SUB + AD.SUB / 2, tyy * AD.SUB + AD.SUB / 2, sq)
		a.face[u] = face
		placed += 1
		in_sq += 1
	if sq >= 0:
		order(a, sq, AD.Op.ENGAGE, cx, ty, AD.Stance.AGGRESSIVE)
