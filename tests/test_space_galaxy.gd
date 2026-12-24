extends RefCounted
## Space, part 1: the galaxy generator (sim/space/). Golden digests (same on Linux and Windows; the body ones were first
## worked out by a separate Python copy of the rules), any-order answers, ids, counts, names, the home planet, params
## rules and the no-float scan. SPACESTAT lines: the body-kind mix, repeated looks and the speed.

const Galaxy = preload("res://sim/space/galaxy.gd")
const Params = preload("res://sim/space/planet_params.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Climate = preload("res://sim/biomes/climate.gd")
const Names = preload("res://sim/names.gd")
const B = Biomes.B
const Kind = Galaxy.Kind

## [seed, size, digest(), map_digest()]
const GOLD := [
	[1, 100, 298845250, 4002350735],
	[777, 100, 2155013235, 755224507],
	[123456789, 250, 1630311466, 3416508861],
]
const PLAN_MIX := [25, 10, 8, 7, 5, 30, 15]        # % per Kind, research/biomes-planets.md 2.5

func test_galaxy_golden(t) -> void:
	for row in GOLD:
		var g := Galaxy.new(row[0], row[1])
		var d := g.digest()
		var m := g.map_digest()
		print("SPACESTAT digest seed=%d size=%d bodies=%d map=%d" % [row[0], row[1], d, m])
		t.check(d == row[2], "body digest of seed %d: %d, pinned %d" % [row[0], d, row[2]])
		t.check(m == row[3], "map digest of seed %d: %d, pinned %d" % [row[0], m, row[3]])

func test_galaxy_any_order(t) -> void:
	var a := Galaxy.new(4242, 100)
	var ids: Array = []
	for sys in 100:
		ids.append_array(Array(a.body_ids(sys)))
	var want := {}
	for id in ids:
		want[id] = [var_to_str(a.body(id)), a.body_name(id)]
	# A second galaxy asked backwards with a stride, names and places first, so its memos fill and empty differently.
	var b := Galaxy.new(4242, 100)
	var pos := b.system_pos(63)
	var bad := 0
	var n := ids.size()
	for i in n:
		var id: int = ids[(n - 1 - i * 389 % n + n) % n]
		if var_to_str(b.body(id)) != want[id][0] or b.body_name(id) != want[id][1]:
			bad += 1
		if b._sys.size() > Galaxy.SYS_MEMO or b._bodies.size() > Galaxy.BODY_MEMO:
			bad += 1
	t.check(bad == 0, "%d of %d bodies differ when asked in another order" % [bad, n])
	t.check(pos == a.system_pos(63), "a system's place does not depend on what was asked first")
	t.check(n > Galaxy.BODY_MEMO, "the memo overflowed on the way (%d bodies)" % n)
	# What orbits a star does not depend on the galaxy's size.
	var small := Galaxy.new(4242, 40)
	var same := true
	for sys in 40:
		for id in small.body_ids(sys):
			same = same and var_to_str(small.body(id)) == want[id][0]
	t.check(same, "systems 0-39 are the same bodies at 40 and 100 systems")
	t.check(Galaxy.new(4243, 100).digest() != a.digest(), "another seed is another galaxy")

func test_galaxy_ids_and_counts(t) -> void:
	var bad: Array = []
	var fewest := 1 << 30
	var most := 0
	for sd in range(1, 21):
		var g := Galaxy.new(sd, 100)
		var count := 0
		var seeds := {}
		for sys in 100:
			var s := g.system(sys)
			var lo := 6 if sys == 0 else 1
			var hi := 10 if sys == 0 else 12
			if s.planets < lo or s.planets > hi or s.bodies > Galaxy.SLOTS:
				bad.append("seed %d system %d: %d planets %d bodies" % [sd, sys, s.planets, s.bodies])
			var orbits := {}
			for id in g.body_ids(sys):
				count += 1
				var d := g.body(id)
				if Galaxy.body_id(Galaxy.system_of(id), Galaxy.slot_of(id)) != id or d.id != id or d.system != sys:
					bad.append("id %d" % id)
				if Params.problem(d.params) != "":
					bad.append("seed %d body %d params: %s" % [sd, id, Params.problem(d.params)])
				if seeds.has(d.seed) or d.seed < 0:
					bad.append("seed %d body %d shares a surface seed" % [sd, id])
				seeds[d.seed] = true
				if d.parent < 0:
					orbits[d.orbit] = true
					var mids := g.moon_ids(id)
					if mids.size() != d.moons:
						bad.append("moon count of %d" % id)
					for m in mids:
						if g.body(m).parent != id or g.body(m).size >= d.size:
							bad.append("moon %d of %d" % [m, id])
				if d.landable == d.params.biomes.is_empty():
					bad.append("surface of %d" % id)
			if orbits.size() != s.planets:
				bad.append("orbits of system %d" % sys)
		fewest = mini(fewest, count)
		most = maxi(most, count)
	t.check(bad.is_empty(), "%d broken, first: %s" % [bad.size(), bad.slice(0, 5)])
	print("SPACESTAT bodies per 100-system galaxy, seeds 1-20: %d to %d" % [fewest, most])
	var g := Galaxy.new(9, 40)
	t.check(g.body(-1).is_empty() and g.body(40 * 32).is_empty() and g.body(31).is_empty() and g.system(40).is_empty()
		and g.system(-1).is_empty() and g.body_name(-5) == "" and g.system_name(40) == ""
		and g.body_ids(99).is_empty(), "ids nothing has get empty answers")

func test_galaxy_home_planet(t) -> void:
	for sd in [1, 7, 777, 123456789, 2147483647, 5000000000, 0]:
		var g := Galaxy.new(sd, 100)
		var d := g.body(0)
		t.check(d.seed == sd and Params.is_neutral(d.params) and d.kind == Kind.MIXED and d.parent == -1 and d.landable,
			"seed %d: body 0 is the home planet, on the world seed, neutral" % sd)
		t.check(d.params.biomes == Climate.roll_start_set_wide(sd), "seed %d: its biomes are the game's own roll" % sd)
		t.check(g.body_name(0) == Names.planet_name(sd) and g.body_name(0, "Haven") == "Haven", "home name")
		var twin := false
		for sys in 100:
			for id in g.body_ids(sys):
				twin = twin or (id != 0 and g.body(id).seed == sd)
		t.check(not twin, "seed %d: no other body has the home planet's surface seed" % sd)

func test_galaxy_names(t) -> void:
	var clashes := 0
	var ugly := 0
	for sd in range(1, 21):
		var g := Galaxy.new(sd, 250)
		var used := {Names.planet_name(sd): true}
		for sys in 250:
			var n := g.system_name(sys)
			clashes += 1 if used.has(n) else 0
			used[n] = true
			ugly += 0 if Names.is_pronounceable(n) and Names.is_clean(n) else 1
	t.check(clashes == 0 and ugly == 0, "seeds 1-20 at 250 systems: %d name clashes, %d bad names" % [clashes, ugly])
	var g := Galaxy.new(5, 100)
	var seen := {}
	var twice := 0
	for sys in 100:
		for id in g.body_ids(sys):
			var n := g.body_name(id)
			twice += 1 if seen.has(n) else 0
			seen[n] = true
	t.check(twice == 0, "%d bodies share a name in one galaxy" % twice)

func test_galaxy_places(t) -> void:
	for n in Galaxy.SIZES:
		var g := Galaxy.new(3, n)
		var near := 1 << 60
		var far := 0
		for i in n:
			var p := g.system_pos(i)
			far = maxi(far, p.x * p.x + p.y * p.y)
			for j in i:
				var d := g.system_pos(j) - p
				near = mini(near, d.x * d.x + d.y * d.y)
		var room := Galaxy.isqrt(near)
		print("SPACESTAT places size=%d radius=%d closest pair=%d" % [n, g.radius(), room])
		t.check(room >= Galaxy.MIN_GAP / 2, "%d systems: the closest pair is %d apart" % [n, room])
		t.check(Galaxy.isqrt(far) <= g.radius() + 300, "%d systems: all inside the disc" % n)
	t.check(Galaxy.isin(0) == 0 and Galaxy.isin(64) == 4096 and Galaxy.isin(128) == 0 and Galaxy.isin(192) == -4096
		and Galaxy.isin(-64) == -4096 and Galaxy.isin(32) == Galaxy.isin(96), "sine table corners")

func test_planet_params_text(t) -> void:
	var home := Params.neutral(PackedByteArray([B.TEMPERATE, B.DESERT]))
	t.check(Params.problem(home) == "" and Params.is_neutral(home), "neutral params are valid")
	t.check(Params.biome_text(home) == "Temperate, Desert", Params.biome_text(home))
	var labels := {}
	var bad := 0
	var g := Galaxy.new(11, 100)
	for sys in 100:
		for id in g.body_ids(sys):
			var rows := Params.lines(g.body(id).params)
			for r in rows:
				labels[r[0]] = true
				# (Air may be 50 letters: the toxic one names the held towns too, and the card wraps it)
				bad += 1 if r[1] == "" or (r[1].length() > (50 if r[0] == "Air" else 32) and r[0] != "Biomes") else 0
			bad += 0 if rows.size() == (10 if g.body(id).landable else 8) else 1
	t.check(bad == 0 and labels.size() == 11, "every field has one short line (%d bad, %d labels)" % [bad, labels.size()])
	var over := home.duplicate()
	over.mods = 3 << 2
	t.check(Params.problem(over) != "", "an unknown sun value is refused")
	over = home.duplicate()
	over.erase("sky")
	t.check(Params.problem(over) == "fields", "a missing field is refused")

## Prints the numbers the plan asks for. Only the mix is a gate (5 points either way): the look target is reported as is.
func test_galaxy_mix_and_looks(t) -> void:
	var kinds := PackedInt32Array()
	kinds.resize(7)
	var worst := PackedInt32Array()
	var worst_living := PackedInt32Array()
	var worst_open := PackedInt32Array()       # living, without the ice and lava worlds' fixed landing biome
	var over := PackedInt32Array()
	for sd in range(1, 21):
		var g := Galaxy.new(sd, 100)
		var looks := {}
		for sys in 100:
			for id in g.body_ids(sys):
				if id == 0:
					continue
				var d := g.body(id)
				kinds[d.kind] += 1
				if not d.landable:
					continue
				var p: Dictionary = d.params
				var tint: int = 0 if d.kind == Kind.BARREN else p.pal[0] & 3
				var k: int = p.biomes[0] * 64 + tint * 16 + Biomes.mod_get(p.mods, Biomes.Mod.SUNS) * 4 \
					+ Biomes.mod_get(p.mods, Biomes.Mod.MOONS)
				looks[k] = looks.get(k, 0) + 1
		var a := 0
		var l := 0
		var o := 0
		var n := 0
		for k in looks:
			var b: int = k / 64
			a = maxi(a, looks[k])
			if b != B.BARREN:
				l = maxi(l, looks[k])
				n += 1 if looks[k] > 3 else 0
				if b != B.TUNDRA and b != B.VOLCANIC:
					o = maxi(o, looks[k])
		worst.append(a)
		worst_living.append(l)
		worst_open.append(o)
		over.append(n)
	var total := 0
	for v in kinds:
		total += v
	var off := 0
	for i in 7:
		var pm := kinds[i] * 1000 / total
		off = maxi(off, absi(pm - PLAN_MIX[i] * 10))
		print("SPACESTAT mix %s %d.%d%% plan %d%%" % [Galaxy.KIND_TEXT[i], pm / 10, pm % 10, PLAN_MIX[i]])
	print("SPACESTAT most-repeated look per seed 1-20, target 3")
	print("SPACESTAT   barren worlds counted   %s" % [worst])
	print("SPACESTAT   without barren          %s" % [worst_living])
	print("SPACESTAT   without ice, lava too   %s" % [worst_open])
	print("SPACESTAT   looks seen over 3 times %s (barren not counted)" % [over])
	t.check(off <= 50, "body mix is within 5 points of the plan (worst %d.%d)" % [off / 10, off % 10])

func test_galaxy_speed(t) -> void:
	var g := Galaxy.new(31, 100)
	var ids: Array = []
	for sys in 100:
		ids.append_array(Array(g.body_ids(sys)))
	g = Galaxy.new(31, 100)
	var t0 := Time.get_ticks_usec()
	for sys in 100:
		for id in g.body_ids(sys):
			g.body(id)
	var list := Time.get_ticks_usec() - t0
	# Worst case: the body's system is not remembered either.
	t0 = Time.get_ticks_usec()
	for id in ids:
		g._sys.clear()
		g._bodies.clear()
		g.body(id)
	var cold := Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	g.system_pos(0)
	var place := Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	g.system_name(0)
	var name_us := Time.get_ticks_usec() - t0
	var n := ids.size()
	print("SPACESTAT speed: %d bodies listed in %.2f ms = %.4f ms each; one body from nothing %.4f ms; places %.2f ms; names %.2f ms"
		% [n, list / 1000.0, list / 1000.0 / n, cold / 1000.0 / n, place / 1000.0, name_us / 1000.0])
	# The target is 0.1 ms; the gate leaves room for a busy runner.
	t.check(list / 1000.0 / n < 0.3, "describing a body takes %.4f ms" % (list / 1000.0 / n))

## No floats, RNG or wall clock in sim/space (the sim/biomes scan). Strings and comments are stripped first.
func test_space_no_float(t) -> void:
	var banned := RegEx.new()
	banned.compile("\\b(float|randf|randi|randf_range|randi_range|randomize|RandomNumberGenerator|Time|OS|sqrt|pow|exp|sin|cos|tan|lerp|lerpf|INF|NAN|PI|TAU|Vector2|Vector3|snapped|floor|ceil|round|fmod|fposmod)\\b")
	var flit := RegEx.new()
	flit.compile("(?<![\\w.])(\\d+\\.\\d*|\\.\\d+)(e[+-]?\\d+)?(?![\\w.])|\\b\\d+e[+-]?\\d+\\b")
	var strs := RegEx.new()
	strs.compile("\"(\\\\.|[^\"\\\\])*\"")
	var files := 0
	var hits: Array = []
	for f in DirAccess.get_files_at("res://sim/space"):
		if not f.ends_with(".gd"):
			continue
		files += 1
		var ln := 0
		for line in FileAccess.get_file_as_string("res://sim/space/" + f).split("\n"):
			ln += 1
			var code := strs.sub(line, "\"\"", true).get_slice("#", 0)
			var m := banned.search(code)
			if m == null:
				m = flit.search(code)
			if m != null:
				hits.append("%s:%d %s" % [f, ln, m.get_string()])
	t.check(files >= 2 and hits.is_empty(), "no float/RNG/clock in %d sim/space files: %s" % [files, hits])
	t.check(banned.search("var x: float = 1") != null and flit.search("var y := 0.5") != null
		and banned.search("randi()") != null, "scanner self-check")
