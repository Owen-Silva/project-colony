extends SceneTree
## Planets through the world generator (sim/world_gen.gd with sim/space/planet_params.gd settings), headless:
##   godot --headless --path . -s tools/space_worldgen_probe.gd -- sheet|land|bench [args]
## sheet: 12 planets as plain colour maps, one pixel per chunk (space_out/planets.png, legend in the log).
## land [first system count]: a start spot on every landable body of a few galaxies ("SPACELAND" lines).
## fair [first system count] [old]: the away planets' landing (sim/space/landing.gd) on the same bodies, checked with
##   this file's own walk; with "old" also the home planet's rule on each ("SPACEFAIR" lines).
## bench: chunk time. Runs in an older tree too (no settings there); cloud_space_worldgen.sh compares the two.

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const World = preload("res://sim/world.gd")
const Sim = preload("res://sim/sim.gd")
const Player = preload("res://sim/player.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Params = preload("res://sim/space/planet_params.gd")
const Galaxy = preload("res://sim/space/galaxy.gd")
const T = Defs.Terrain
const B = Biomes.B
const SET := [B.TEMPERATE, B.TAIGA, B.DESERT, B.JUNGLE, B.SWAMP, B.TUNDRA]

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	match a[0] if a.size() > 0 else "":
		"sheet": _sheet()
		"land": _land(int(a[1]) if a.size() > 1 else 14)
		"fair": _fair(int(a[1]) if a.size() > 1 else 14, a.has("old"))
		"bench": _bench()
		_: print("sheet, land, fair or bench")
	quit()

static func make(biomes: Array, o: Dictionary = {}) -> Dictionary:
	var p := Params.neutral(PackedByteArray(biomes))
	for k in o:
		p[k] = o[k]
	return p

# --- contact sheet ---------------------------------------------------------------------------------------------

const COL := {T.ROCK: 0x8a8378, T.SAND: 0xe2d29a, T.WATER: 0x3a78b8, T.MOUNTAIN: 0x5b5550, T.ICE: 0xf2f7fb}

func _sheet() -> void:
	var g := Galaxy.new(777, 100)
	var rows := [["home settings", 77, make(SET)], ["warmth +2", 77, make(SET, {"warmth": 2})],
		["warmth -2", 77, make(SET, {"warmth": -2})], ["dry", 77, make(SET, {"moist": -1})],
		["wet", 77, make(SET, {"moist": 1})], ["little water", 77, make(SET, {"water": -1})],
		["a lot of water", 77, make(SET, {"water": 1})], ["wet, watery, dense", 77, make(SET, {"moist": 1, "water": 1, "flora": 6})]]
	for want in [Galaxy.Kind.MIXED, Galaxy.Kind.OCEAN, Galaxy.Kind.LAVA, Galaxy.Kind.ICE]:
		for sys in range(1, 100):
			var hit := false
			for id in g.body_ids(sys):
				var b: Dictionary = g.body(id)
				if b.kind == want and not Params.is_neutral(b.params):
					rows.append(["galaxy body %d, %s" % [id, Galaxy.KIND_TEXT[want]], b.seed, b.params])
					hit = true
					break
			if hit:
				break
	var pw := Defs.WORLD_WIDTH_CHUNKS
	var ph := Defs.WORLD_HEIGHT_CHUNKS
	var out := Image.create(3 * pw + 20, 4 * ph + 30, false, Image.FORMAT_RGB8)
	for i in rows.size():
		var gen = WorldGen.new.callv([rows[i][1], 2, PackedByteArray(), rows[i][2]])
		var tc := PackedInt32Array()
		tc.resize(Defs.TERRAIN_COUNT)
		for y in ph:
			for x in pw:
				var t: int = gen.terrain_at(x * 32 + 16, y * 32 + 16)
				tc[t] += 1
				var c := Color.hex((COL.get(t, 0) << 8) | 255)
				if not COL.has(t):
					c = Color.hex((Biomes.map_rgb(gen.biome_at(x * 32 + 16, y * 32 + 16)) << 8) | 255)
					if t == T.FOREST:
						c = c.darkened(0.35)
				out.set_pixel((i % 3) * (pw + 10) + x, (i / 3) * (ph + 10) + y, c)
		var n := pw * ph
		print("SPACESHEET row %d col %d: %s | %s | water %d%% forest %d%% sand %d%% ice %d%%" % [i / 3 + 1, i % 3 + 1, rows[i][0],
			", ".join(Params.lines(rows[i][2]).slice(0, 7).map(func(l): return "%s %s" % l)),
			100 * tc[T.WATER] / n, 100 * tc[T.FOREST] / n, 100 * tc[T.SAND] / n, 100 * tc[T.ICE] / n])
	DirAccess.make_dir_recursive_absolute("res://space_out")
	print("SPACESHEET saved %s" % error_string(out.save_png("res://space_out/planets.png")))

# --- start spots -----------------------------------------------------------------------------------------------

const WALK_WATER := 64        # steps from the spot to the water's edge
const FLOOD := 9000
const NEAR := 24              # candidate rings of 16 tiles round a start point

## [area reached, steps to water or -1] on foot from (x, y).
func _walk(w, x: int, y: int) -> Array:
	var seen := {Defs.tkey(x, y): true}
	var q := [Vector3i(x, y, 0)]
	var i := 0
	var wet := -1
	while i < q.size() and q.size() < FLOOD:
		var p: Vector3i = q[i]
		i += 1
		if wet >= 0 and q.size() >= Defs.LANDING_MIN_AREA:
			break
		for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nx := posmod(p.x + o.x, Defs.WORLD_W)
			var ny: int = p.y + o.y
			if ny < 0 or ny >= Defs.WORLD_H or seen.has(Defs.tkey(nx, ny)):
				continue
			seen[Defs.tkey(nx, ny)] = true
			var t: int = w.tile(nx, ny)
			if t == T.WATER:
				if wet < 0:
					wet = p.z
			elif Defs.PASSABLE[t]:
				q.append(Vector3i(nx, ny, p.z + 1))
	return [q.size(), wet]

func _wood(w, x: int, y: int) -> int:
	var r: int = Defs.LANDING_FOREST_RADIUS - Defs.LANDING_CRATE_SLACK
	var n := 0
	for oy in range(-r, r + 1):
		for ox in range(-r, r + 1):
			if w.tile(posmod(x + ox, Defs.WORLD_W), clampi(y + oy, 0, Defs.WORLD_H - 1)) == T.FOREST:
				n += 1
	return n

## "" when the tile is a start spot (clear 3 x 3, wood, room, water), else what is missing first.
func _spot(s, x: int, y: int) -> String:
	if not s._clear3(x, y):
		return "clear ground"
	if _wood(s.world, x, y) < Defs.LANDING_FOREST_MIN:
		return "wood"
	var a := _walk(s.world, x, y)
	if a[0] < Defs.LANDING_MIN_AREA:
		return "room"
	return "" if a[1] >= 0 and a[1] <= WALK_WATER else "water"

func _land(systems: int) -> void:
	var n := 0
	var fails := []
	var game_bad := []
	var kinds := {}
	var worst := 0
	var missing := {}
	for gs in [1, 777, 4242]:
		var gal := Galaxy.new(gs, 100)
		for sys in range(1, systems + 1):
			for id in gal.body_ids(sys):
				var b: Dictionary = gal.body(id)
				if not b.landable:
					continue
				n += 1
				var t0 := Time.get_ticks_msec()
				var s = Sim.new()
				s.world = World.new.callv([b.seed, 2, PackedByteArray(), b.params])
				var g = s.world.gen
				var st: Vector2i = Player.land_point(b.seed, 0, g)
				var starts: Array = [st]
				starts.append_array(g.coast_starts(st.x, st.y, 6, 900, 1280, 3))
				var found := Vector2i(-1, -1)
				var ring := 0
				var why := {}
				for r in NEAR + 1:
					for c in starts:
						for oy in range(-r, r + 1):
							for ox in range(-r, r + 1, 1 if r == 0 or absi(oy) == r else 2 * r):
								var x := posmod(c.x + ox * 16, Defs.WORLD_W)
								var y: int = clampi(c.y + oy * 16, 2, Defs.WORLD_H - 3)
								var m := _spot(s, x, y)
								if m == "":
									found = Vector2i(x, y)
									break
								why[m] = why.get(m, 0) + 1
							if found.x >= 0:
								break
						if found.x >= 0:
							break
					if found.x >= 0:
						ring = r
						break
				var kt: String = Galaxy.KIND_TEXT[b.kind]
				var k: Array = kinds.get(kt, [0, 0, 0, 0])
				k[0] += 1
				worst = maxi(worst, ring * 16)
				if found.x < 0:
					k[1] += 1
					fails.append("%d:%d" % [gs, id])
				# what the game's landing rule (Sim._ocean_landing) does here
				var mild := false
				for bi in b.params.biomes:
					mild = mild or not Biomes.LAND_HARSH.has(bi)
				var l: Vector2i = s._ocean_landing(st.x, st.y, false)
				var gm := _spot(s, l.x, l.y)
				if gm != "":
					k[2] += 1
					game_bad.append("%d:%d %s" % [gs, id, gm])
				if not mild:
					k[3] += 1
				kinds[kt] = k
				print("SPACELAND %d:%d %s set %s w%d m%d s%d | %s | game rule: %s | %d ms" % [gs, id, kt, Params.biome_text(b.params),
					b.params.warmth, b.params.moist, b.params.water,
					"spot %d tiles from the start" % (ring * 16) if found.x >= 0 else "NO SPOT %s" % [why],
					"ok" if gm == "" else "lacks " + gm, Time.get_ticks_msec() - t0])
	for kt in kinds:
		print("SPACELAND KIND %s: %d bodies, %d without a spot, %d where the game rule misses (%d harsh only)" % [kt, kinds[kt][0], kinds[kt][1], kinds[kt][2], kinds[kt][3]])
	print("SPACELAND SUMMARY %d landable bodies, %d without a start spot (%.1f%%) %s | farthest %d tiles | game landing rule misses on %d (%.1f%%)" % [
		n, fails.size(), 100.0 * fails.size() / n, fails, worst, game_bad.size(), 100.0 * game_bad.size() / n])

# --- the landing rule on away planets ----------------------------------------------------------------------------

## The home planet's landing rule (Sim._ocean_landing, a first landing with no chosen spot) run on any planet.
static func home_rule(s, sx: int, sy: int) -> Vector2i:
	var g = s.world.gen
	var fb := Vector2i(-1, -1)
	for st in g.coast_starts(sx, sy, 6, 900, 1280, 3):
		var c: Vector2i = s.find_landing(st.x, st.y)
		var lab: int = g.land_label(c.x, c.y)
		if lab < 0 or lab != g.land_label(st.x, st.y) or not s._land_ring_same(g, c, lab):
			continue
		if fb.x < 0:
			fb = c
		var cd: int = g.coast_dist(c.x, c.y, 7)
		if cd >= 0 and cd <= s.OCEAN_COAST_MAX:
			return c
	return fb if fb.x >= 0 else s.find_landing(sx, sy)

## What a landing at p lacks: [musts, shoulds], checked with this file's walk (not the rule's own).
func _lacks(s, p: Vector2i) -> Array:
	var w = s.world
	if p.x < 0:
		return [["spot"], []]
	var must := []
	for k in 25:
		if not w.passable(p.x + k % 5 - 2, p.y + k / 5 - 2):
			must.append("clear 5x5")
			break
	var lab: int = w.gen.land_label(p.x, p.y)
	if lab < 0 or not s._land_ring_same(w.gen, p, lab):
		must.append("one land")
	var a := _walk(w, p.x, p.y)
	if a[0] < Defs.LANDING_MIN_AREA:
		must.append("room")
	var should := []
	if a[1] < 0 or a[1] > WALK_WATER:
		should.append("water")
	if _wood(w, p.x, p.y) < Defs.LANDING_FOREST_MIN:
		should.append("wood")
	return [must, should]

func _fair(systems: int, old: bool) -> void:
	var Landing = load("res://sim/space/landing.gd")
	var tot := {}                 # "old water" / "new wood" / ... -> bodies
	var kinds := {}               # kind -> [bodies, old misses, new must misses, new should misses]
	var times := []
	var looked := 0
	var home_like := 0
	var spots := ""
	for gs in [1, 777, 4242]:
		var gal := Galaxy.new(gs, 100)
		for sys in range(1, systems + 1):
			for id in gal.body_ids(sys):
				var b: Dictionary = gal.body(id)
				if not b.landable:
					continue
				var s = Sim.new()
				s.world = World.new.callv([b.seed, 2, PackedByteArray(), b.params])
				var st: Vector2i = Player.land_point(b.seed, 0, s.world.gen)
				var t0 := Time.get_ticks_usec()
				var f: Dictionary = Landing.find(s.world, st.x, st.y)
				var ms := (Time.get_ticks_usec() - t0) / 1000
				var p: Vector2i = f.spot
				var bad := _lacks(s, p)
				var r: Dictionary = Landing.report(s, p.x, p.y, null)
				if s._ocean_landing(st.x, st.y, false) != p or not Landing.is_away(s.world.gen):
					home_like += 1
				var kt: String = Galaxy.KIND_TEXT[b.kind]
				var k: Array = kinds.get(kt, [0, 0, 0, 0])
				k[0] += 1
				k[2] += 0 if bad[0].is_empty() else 1
				k[3] += 0 if bad[1].is_empty() else 1
				for m in bad[0] + bad[1]:
					tot["new " + m] = tot.get("new " + m, 0) + 1
				if not r.ok:
					tot["new report says no"] = tot.get("new report says no", 0) + 1
				if f.harsh > f.mildest:
					tot["new not the mildest"] = tot.get("new not the mildest", 0) + 1
				var ot := ""
				if old:
					var mild := false
					for bi in b.params.biomes:
						mild = mild or not Biomes.LAND_HARSH.has(bi)
					var ob := [["not run (harsh biomes only)"], []]
					var oh := -1
					if mild:
						t0 = Time.get_ticks_usec()
						var l := home_rule(s, st.x, st.y)
						ob = _lacks(s, l)
						oh = Landing.harshness(s.world.gen, l.x, l.y)
					for m in ob[0] + ob[1]:
						tot["old " + m] = tot.get("old " + m, 0) + 1
					k[1] += 0 if (ob[0] + ob[1]).is_empty() else 1
					ot = " | old lacks %s harsh %d" % [ob[0] + ob[1], oh]
				kinds[kt] = k
				times.append(ms)
				looked = maxi(looked, f.looked)
				spots += "%d:%d %d %d;" % [gs, id, p.x, p.y]
				print("SPACEFAIR %d:%d %s set %s w%d m%d s%d | %s water %d wood %d harsh %d mildest %d | lacks %s %s%s | looked %d, %d ms | %s" % [
					gs, id, kt, Params.biome_text(b.params), b.params.warmth, b.params.moist, b.params.water, p, f.water, f.wood,
					f.harsh, f.mildest, bad[0], bad[1], ot, f.looked, ms, r.why])
	for kt in kinds:
		print("SPACEFAIR KIND %s: %d bodies, old rule misses %s, new misses a must on %d, a should on %d" % [
			kt, kinds[kt][0], str(kinds[kt][1]) if old else "(not run)", kinds[kt][2], kinds[kt][3]])
	times.sort()
	print("SPACEFAIR TOTALS %s" % [tot])
	print("SPACEFAIR SUMMARY %d bodies | find: worst %d ms, median %d ms, most tiles looked at %d | game not using it on %d | spots %s" % [
		times.size(), times[-1], times[times.size() / 2], looked, home_like, spots.md5_text()])

# --- chunk time ------------------------------------------------------------------------------------------------

func _bench() -> void:
	var sets := [["wide", PackedByteArray([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10])], ["six", PackedByteArray(SET)]]
	var rows := []
	for q in sets:
		rows.append(["plain-" + q[0], WorldGen.new(77, 2, q[1])])
	if WorldGen.new(1, 2).get("params") != null:
		for q in [["warmwet", {"warmth": 1, "moist": 1}], ["watery", {"water": 1, "flora": 4}], ["drycold", {"warmth": -1, "moist": -1, "water": -1, "flora": 6}]]:
			rows.append(["set-" + q[0], WorldGen.new.callv([77, 2, PackedByteArray(), make(SET, q[1])])])
	var chunks := []
	for i in 160:
		chunks.append(Vector2i((i * 37 + 101) % Defs.WORLD_WIDTH_CHUNKS, 20 + (i * 53 + 7) % (Defs.WORLD_HEIGHT_CHUNKS - 40)))
	# "land": chunks that are inland at every water setting (8000 = OC_WATER_STEP), so all rows generate the same ground.
	# "mix": anywhere on the planet; a world with less water has more land chunks, which cost more than sea in any world.
	var land := []
	var k := 0
	while land.size() < 160 and k < 20000:
		var v := Vector2i((k * 37 + 101) % Defs.WORLD_WIDTH_CHUNKS, 20 + (k * 53 + 7) % (Defs.WORLD_HEIGHT_CHUNKS - 40))
		k += 1
		var i: int = v.x * Defs.CHUNK_SIZE / WorldGen.OC_G
		var j: int = v.y * Defs.CHUNK_SIZE / WorldGen.OC_G
		var lo := 1 << 30
		for o in 4:
			lo = mini(lo, rows[0][1]._onode(i + (o & 1), j + (o >> 1)))
		if lo >= WorldGen.OC_CORE + 8000:
			land.append(v)
	print("SPACEBENCH-CHUNKS mix %d land %d" % [chunks.size(), land.size()])
	for part in [["mix", chunks], ["land", land]]:
		for row in rows:
			var best := 1 << 60
			for r in 6:
				var t0 := Time.get_ticks_usec()
				for v in part[1]:
					row[1].generate_chunk2(v.x, v.y)
				best = mini(best, Time.get_ticks_usec() - t0)
			print("SPACEBENCH %s:%s %.4f" % [part[0], row[0], best / 1000.0 / maxi(1, part[1].size())])
