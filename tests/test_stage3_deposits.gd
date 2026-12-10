extends RefCounted
## Stage 3: the ore-deposit layer (iron ore + coal), generated from the seed in a separate layer
## over the terrain. Terrain must be byte-identical to before deposits existed (goldens below).

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const World = preload("res://sim/world.gd")
const Sim = preload("res://sim/sim.gd")

const GOLDEN_CHUNKS := [Vector2i(0, 160), Vector2i(639, 160), Vector2i(5, 100), Vector2i(300, 40)]
## FNV-1a (32-bit) of generate_chunk bytes, computed on the generator BEFORE deposits were added.
const GOLDEN := {
	1: [895099428, 2516261977, 3722144405, 3977705336],
	77: [3134449401, 1176960129, 150574821, 1538897326],
	424242: [3713814541, 436913265, 517622762, 385507025],
}
const OK_TERRAIN := [Defs.Terrain.GRASS, Defs.Terrain.FOREST, Defs.Terrain.ROCK,
	Defs.Terrain.BUSH, Defs.Terrain.BOULDER]
const CW := Defs.WORLD_W / Defs.DEPOSIT_CELL

static func _fnv(b: PackedByteArray) -> int:
	var h := 2166136261
	for v in b:
		h = ((h ^ v) * 16777619) & 0xffffffff
	return h

func test_deposits_terrain_unchanged(t) -> void:
	for s in GOLDEN:
		var g = WorldGen.new(s)
		for i in GOLDEN_CHUNKS.size():
			var c: Vector2i = GOLDEN_CHUNKS[i]
			var h := _fnv(g.generate_chunk(c.x, c.y))
			t.check(h == GOLDEN[s][i], "seed %d chunk %s terrain hash %d != golden %d" % [s, c, h, GOLDEN[s][i]])
	# terrain_at agrees with generate_chunk on a sample (deposits never touch either)
	var g2 = WorldGen.new(77)
	var b: PackedByteArray = g2.generate_chunk(5, 100)
	var bad := 0
	for i in range(0, b.size(), 7):
		var x := 5 * Defs.CHUNK_SIZE + i % Defs.CHUNK_SIZE
		var y := 100 * Defs.CHUNK_SIZE + i / Defs.CHUNK_SIZE
		if g2.terrain_at(x, y) != b[i]:
			bad += 1
	t.check(bad == 0, "terrain_at disagrees with generate_chunk on %d tiles" % bad)

static func _sig(d: Dictionary) -> String:
	return "%d/%d/%d,%d/%d/%s" % [d.id, d.kind, d.cx, d.cy, d.amount, str(d.tiles)]

func test_deposits_deterministic(t) -> void:
	var a = World.new(4242)
	var b = World.new(4242)
	var x0 := 9000
	var y0 := 5000
	var diff := 0
	var found := 0
	for y in range(y0, y0 + 128):
		for x in range(x0, x0 + 128):
			var ka: int = a.deposit_at(x, y)
			if ka != b.deposit_at(x, y) or a.deposit_id_at(x, y) != b.deposit_id_at(x, y):
				diff += 1
			if ka != Defs.Deposit.NONE:
				found += 1
	t.check(diff == 0, "two worlds of one seed disagree on %d tiles" % diff)
	t.check(found > 0, "no deposit tiles in a 128x128 area (seed 4242)")
	var ra: Array = a.deposits_in_rect(x0, y0, 128, 128)
	var rb: Array = b.deposits_in_rect(x0, y0, 128, 128)
	t.check(ra.size() == rb.size() and ra.size() > 0, "rect sizes %d vs %d" % [ra.size(), rb.size()])
	for i in mini(ra.size(), rb.size()):
		t.check(_sig(ra[i]) == _sig(rb[i]), "rect deposit %d differs" % i)
	# a different seed gives a different layout
	var c = World.new(4243)
	var rc: Array = c.deposits_in_rect(x0, y0, 128, 128)
	var same := ra.size() == rc.size()
	if same:
		for i in ra.size():
			if _sig(ra[i]) != _sig(rc[i]):
				same = false
	t.check(not same, "seed 4243 has the same deposits as 4242")

func test_deposits_wrap(t) -> void:
	var w = World.new(77)
	var g = w.gen
	var W := Defs.WORLD_W
	# every tile in a band around the seam agrees from all three laps
	var bad := 0
	for y in range(4800, 5100):
		for x in range(-40, 40):
			var k: int = w.deposit_at(x, y)
			if k != w.deposit_at(x + W, y) or k != w.deposit_at(x - W, y):
				bad += 1
			if w.deposit_id_at(x, y) != w.deposit_id_at(x + W, y):
				bad += 1
	t.check(bad == 0, "deposit layer disagrees across the seam on %d tiles" % bad)
	# deposit_cell wraps its column
	for ccy in range(300, 340):
		t.check(_sig_or_none(g.deposit_cell(-1, ccy)) == _sig_or_none(g.deposit_cell(CW - 1, ccy)), "cell -1 != last column at row %d" % ccy)
		t.check(_sig_or_none(g.deposit_cell(CW, ccy)) == _sig_or_none(g.deposit_cell(0, ccy)), "cell CW != column 0 at row %d" % ccy)
	# one deposit in the last column and one in column 0 (same cell row band), seen from both sides
	var last := {}
	var first := {}
	for ccy in range(150, 500):
		if last.is_empty():
			last = g.deposit_cell(CW - 1, ccy)
		if first.is_empty():
			first = g.deposit_cell(0, ccy)
		if not last.is_empty() and not first.is_empty():
			break
	t.check(not last.is_empty() and not first.is_empty(), "no deposit found in the seam columns")
	if last.is_empty() or first.is_empty():
		return
	for d in [last, first]:
		for p in d.tiles:
			var px: int = p.x
			var py: int = p.y
			t.check(w.deposit_id_at(px, py) == d.id and w.deposit_id_at(px - W, py) == d.id and w.deposit_id_at(px + W, py) == d.id,
				"deposit %d tile %s not found from every lap" % [d.id, p])
	# a rect straddling the seam, given from either side, finds both
	var ya: int = mini(last.cy, first.cy) - 4
	var yb: int = maxi(last.cy, first.cy) + 4
	for rx in [-32, W - 32, -32 - W]:
		var ids := {}
		for d in w.deposits_in_rect(rx, ya, 64, yb - ya + 1):
			t.check(not ids.has(d.id), "deposit %d listed twice in rect at x=%d" % [d.id, rx])
			ids[d.id] = true
		t.check(ids.has(last.id) and ids.has(first.id), "seam rect at x=%d misses a seam deposit (%d, %d)" % [rx, last.id, first.id])
	# a rect wider than the world lists each deposit once
	var wide: Array = w.deposits_in_rect(-100, 5000, W + 300, 16)
	var seen := {}
	var dup := 0
	for d in wide:
		if seen.has(d.id):
			dup += 1
		seen[d.id] = true
	t.check(dup == 0 and wide.size() > 0, "wide rect: %d deposits, %d duplicates" % [wide.size(), dup])

static func _sig_or_none(d: Dictionary) -> String:
	return "none" if d.is_empty() else _sig(d)

func test_deposits_shape_and_amounts(t) -> void:
	for s in [1, 77, 424242]:
		var w = World.new(s)
		var g = w.gen
		var list: Array = w.deposits_in_rect(6000, 4000, 512, 512)
		t.check(list.size() > 10, "seed %d: only %d deposits in 512x512" % [s, list.size()])
		var kinds := {}
		for d in list:
			t.check(d.keys().size() == 6, "deposit dict has fields %s" % [d.keys()])
			var c := Defs.DEPOSIT_CELL
			var ccx: int = d.id % CW
			var ccy: int = d.id / CW
			var x0 := ccx * c
			var y0 := ccy * c
			kinds[d.kind] = true
			t.check(d.kind >= Defs.Deposit.IRON and d.kind <= Defs.Deposit.OIL, "kind %d" % d.kind)   # v0.2.1: + saltpeter, oil
			t.check(d.cx >= x0 and d.cx < x0 + c and d.cy >= y0 and d.cy < y0 + c, "centre outside cell")
			var lo: int = Defs.DEPOSIT_AMOUNT[d.kind]
			var hi: int = lo + Defs.DEPOSIT_AMOUNT_VAR[d.kind]
			t.check(d.amount >= lo and d.amount <= hi, "amount %d outside %d..%d" % [d.amount, lo, hi])
			t.check(d.tiles.size() >= 8, "deposit %d has %d tiles" % [d.id, d.tiles.size()])
			t.check(w.deposit(d.id) == d, "deposit(id) differs for %d" % d.id)
			var prev := -1
			for p in d.tiles:
				t.check(p.x >= x0 and p.x < x0 + c and p.y >= y0 and p.y < y0 + c, "deposit %d tile %s outside its cell" % [d.id, p])
				t.check(OK_TERRAIN.has(g.terrain_at(p.x, p.y)), "deposit %d tile %s on terrain %d" % [d.id, p, g.terrain_at(p.x, p.y)])
				t.check(w.deposit_at(p.x, p.y) == d.kind and w.deposit_id_at(p.x, p.y) == d.id, "lookup mismatch at %s" % p)
				var k := Defs.tkey(p.x, p.y)
				t.check(k > prev, "tiles not row-major")
				prev = k
		t.check(kinds.has(Defs.Deposit.IRON) and kinds.has(Defs.Deposit.COAL), "seed %d: iron and coal should occur, got %s" % [s, kinds.keys()])
	var w2 = World.new(1)
	t.check(w2.deposit(-1).is_empty() and w2.deposit(CW * (Defs.WORLD_H / Defs.DEPOSIT_CELL)).is_empty(), "out-of-range ids")
	t.check(w2.deposit_at(5, -1) == 0 and w2.deposit_id_at(5, Defs.WORLD_H) == -1, "outside the world")
	t.check(w2.deposits_in_rect(0, -200, 64, 100).is_empty(), "rect above the world")

## Nearest deposit tile of a kind (Chebyshev, wrapped) within `reach`, or -1.
static func _nearest(w, home: Vector2i, kind: int, reach: int) -> int:
	var best := -1
	for d in w.deposits_in_rect(home.x - reach, home.y - reach, 2 * reach + 1, 2 * reach + 1):
		if d.kind != kind:
			continue
		for p in d.tiles:
			var dist := Defs.tile_dist(home, p)
			if dist <= reach and (best < 0 or dist < best):
				best = dist
	return best

static func _stats(a: Array) -> String:
	var v: Array = a.filter(func(x): return x >= 0)
	v.sort()
	if v.is_empty():
		return "none"
	return "min %d / median %d / max %d (found %d/%d)" % [v[0], v[v.size() / 2], v[v.size() - 1], v.size(), a.size()]

func test_deposits_near_landing(t) -> void:
	var ok := 0
	var irons: Array = []
	var coals: Array = []
	var line := ""
	for s in range(1, 21):
		var sim = Sim.new()
		sim.new_game(s)
		var home: Vector2i = sim.colony.home
		var di := _nearest(sim.world, home, Defs.Deposit.IRON, 128)
		var dc := _nearest(sim.world, home, Defs.Deposit.COAL, 128)
		irons.append(di)
		coals.append(dc)
		line += " %d:%d/%d" % [s, di, dc]
		if di >= 0 and di <= 48 and dc >= 0 and dc <= 48:
			ok += 1
	print("  deposits near landing (seed:iron/coal, -1 = none within 128):", line)
	print("  nearest iron: %s; nearest coal: %s; seeds with both within 48: %d/20" % [_stats(irons), _stats(coals), ok])
	t.check(ok >= 19, "only %d/20 seeds have iron and coal within 48 tiles of home" % ok)

func test_deposits_rect_speed(t) -> void:
	var w = World.new(31337)
	var t0 := Time.get_ticks_usec()
	var list: Array = w.deposits_in_rect(7000, 4800, 256, 256)
	var cold := Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	var again: Array = w.deposits_in_rect(7000, 4800, 256, 256)
	var warm := Time.get_ticks_usec() - t0
	print("  deposits_in_rect 256x256: cold %.1f ms, warm %.2f ms, %d deposits" % [cold / 1000.0, warm / 1000.0, list.size()])
	t.check(list.size() == again.size() and list.size() > 0, "rect result")
	t.check(cold < 2000000, "cold rect took %d us" % cold)
