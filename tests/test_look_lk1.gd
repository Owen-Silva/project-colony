extends RefCounted
## Look-lk1: homes and town services age through three era stages (Art.stage_of_era(Tech.era_of)) and homes come in
## seeded variants picked by a stable hash of their tile (Art.variant_of). View only: no sim or save state.
## Auto-discovered by tests/run_tests.gd. Writes nothing to disk.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Art = preload("res://game/art/art.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const CJ = preload("res://game/art/recipes/civic_jobs.gd")
const MC = preload("res://game/art/recipes/modern_civ.gd")
const HM = preload("res://game/art/recipes/housing_marks.gd")
const ColonyView = preload("res://game/colony_view.gd")
const Tech = preload("res://sim/tech.gd")

const SEED := 20261205   # game/art/art.gd ART_SEED

static var _set = null

## Just enough colony for Tech.era_of (colony.get("tech").era()).
class FakeColony extends RefCounted:
	var tech = Tech.new()

static func _art():
	if _set == null:
		var t0 := Time.get_ticks_msec()
		_set = ArtSet.new()
		B.build(_set, SEED)
		CJ.build(_set, SEED)
		MC.build(_set, SEED)
		print("    look-lk1: buildings + civic jobs + modern civ built in %d ms" % (Time.get_ticks_msec() - t0))
	return _set

static func _home_name(kind: String, stage: int, v: int) -> String:
	return "building/" + kind + Art.STAGE_SUFFIX[stage] + (Art.VARIANT_SEP + str(v) if v > 0 else "")

static func _count_in(im: Image, r: Rect2i, ramps: Array) -> int:
	var want := {}
	for ramp: Array in ramps:
		for c: Color in ramp:
			want[c.to_rgba32() | 0xff] = true
	var n := 0
	for y in range(maxi(0, r.position.y), mini(im.get_height(), r.end.y)):
		for x in range(maxi(0, r.position.x), mini(im.get_width(), r.end.x)):
			var c := im.get_pixel(x, y)
			if c.a > 0.5 and want.has(c.to_rgba32() | 0xff):
				n += 1
	return n

## The art constants the view reads match the recipe's.
func test_look_lk1_constants_agree(t) -> void:
	t.check(Art.TOWN_SUFFIX == B.TOWN_SUFFIX and Art.VARIANT_SEP == B.VARIANT_SEP, "suffix constants agree")
	t.check(Art.STAGE_SUFFIX == ["", Art.TOWN_SUFFIX, Art.MODERN_SUFFIX], "stage suffixes are base / .t / .m")
	for k: String in B.HOME_KINDS:
		t.check(int(Art.VARIANTS.get(k, 0)) == B.HOME_VARIANTS, "%s: Art.VARIANTS matches the recipe" % k)
		t.check(Art.AGED.has(k), "%s is an aged kind" % k)

## The cached-tone roof painter draws exactly what _shingles draws (roof shapes the homes use, several ramps).
func test_look_lk1_cached_shingles_match(t) -> void:
	var cases := [
		[72, 98, [17, 12, 55, 12, 70, 63, 2, 63], 2, 5, 6, SEED],
		[72, 98, [16, 10, 56, 10, 70, 61, 2, 61], 2, 5, 6, SEED + 3],
		[104, 141, [24, 14, 80, 14, 101, 83, 3, 83], 2, 6, 7, SEED + 5],
	]
	for c: Array in cases:
		for ramp: Array in [P.ROOF, P.SLATE, P.CLOTH_TEAL]:
			var a := Px.img(c[0], c[1])
			var b := Px.img(c[0], c[1])
			B._shingles(a, B._pv(c[2]), ramp, c[3], c[4], c[5], c[6])
			B._shingles_c(b, B._pv(c[2]), ramp, c[3], c[4], c[5], c[6])
			t.check(a.get_data() == b.get_data(), "cached shingles match _shingles (%dx%d seed %d)" % [c[0], c[1], c[6]])
			var again := Px.img(c[0], c[1])
			B._shingles_c(again, B._pv(c[2]), ramp, c[3], c[4], c[5], c[6])
			t.check(again.get_data() == b.get_data(), "cached shingles repeat exactly")

## Every home kind has stage 0 and stage 1, each in every variant, with a shadow, a night window band and the base
## sprite's canvas and origin.
func test_look_lk1_home_stages_and_variants_exist(t) -> void:
	var s = _art()
	for k: String in B.HOME_KINDS:
		var base := "building/" + k
		for stage in 2:
			for v in B.HOME_VARIANTS:
				var n := _home_name(k, stage, v)
				t.check(s.has(n) and s.has(n + ".shadow"), "%s and its shadow exist" % n)
				if not s.has(n):
					continue
				t.check(s.size(n) == s.size(base) and s.origin(n) == s.origin(base), "%s keeps the base canvas %s and origin %s" % [n, s.size(base), s.origin(base)])
				var w: Rect2i = s.windows.get(n, Rect2i())
				t.check(w.size.x > 0 and w.size.y > 0, "%s has a night window band (%s)" % [n, w])
				t.check(Rect2i(Vector2i.ZERO, s.size(n)).encloses(Rect2i(w.position + s.origin(n), w.size)) or w.size == Vector2i.ZERO,
					"%s window band sits inside the canvas" % n)
		t.check(s.has(base + Art.MODERN_SUFFIX), "%s keeps its modern look" % k)

## Variants are real variety: every variant of a stage draws different pixels, and the stages differ.
func test_look_lk1_variants_and_stages_differ(t) -> void:
	var s = _art()
	for k: String in B.HOME_KINDS:
		var seen := {}
		for stage in 2:
			for v in B.HOME_VARIANTS:
				var n := _home_name(k, stage, v)
				if not s.has(n):
					continue
				var d: String = Px.digest(s.images[n])
				t.check(not seen.has(d), "%s draws its own pixels (same as %s)" % [n, seen.get(d, "-")])
				seen[d] = n
		var m := "building/" + k + Art.MODERN_SUFFIX
		t.check(not seen.has(Px.digest(s.images[m])), "%s differs from the older stages" % m)

## Era -> stage, and the view's stage per era: era 0 base look, era 1 ".t", era 2+ ".m"; _age_gen bumps once a flip.
func test_look_lk1_stage_per_era(t) -> void:
	t.check([Art.stage_of_era(-1), Art.stage_of_era(0), Art.stage_of_era(1), Art.stage_of_era(2), Art.stage_of_era(5)] == [0, 0, 1, 2, 2], "stage_of_era clamps to 0..2")
	var s = _art()
	var cv = ColonyView.new()
	cv.art = s
	var c := FakeColony.new()
	var g0: int = cv._age_gen
	var house := {"id": 1, "kind": "house", "done": true, "x": 1, "y": 0}   # variant 1
	var stone := {"id": 2, "kind": "stone_house", "done": true, "x": 0, "y": 0}
	var site := {"id": 3, "kind": "house", "done": false, "x": 1, "y": 0}
	var farm := {"id": 4, "kind": "farm", "done": true, "x": 4, "y": 4}
	cv._set_age(-1, c)
	t.check(cv._age == 0 and cv._age_gen == g0, "era 0 is stage 0 (age %d, gen %d -> %d)" % [cv._age, g0, cv._age_gen])
	var k0: String = cv._sprite_key(house)
	t.check(s.has(k0) and k0.begins_with("building/house") and not k0.contains(Art.TOWN_SUFFIX) and not k0.contains(Art.MODERN_SUFFIX), "era 0 house draws stage 0 (%s)" % k0)
	t.check(cv._sprite_key(stone) == "building/stone_house" + Art.VARIANT_SEP + "3", "variant from the tile: stone_house at 0,0 is ~3 (%s)" % cv._sprite_key(stone))
	c.tech.unlock("firearms")
	t.check(Tech.era_of(c) == 1, "firearms is era 1")
	cv._set_age(-1, c)
	t.check(cv._age == 1 and cv._age_gen == g0 + 1, "era 1 is stage 1, one flip (age %d, gen %d)" % [cv._age, cv._age_gen])
	cv._set_age(-1, c)
	t.check(cv._age_gen == g0 + 1, "no flip while the era holds")
	var k1: String = cv._sprite_key(house)
	t.check(s.has(k1) and k1.begins_with("building/house" + Art.TOWN_SUFFIX), "era 1 house draws stage 1 (%s)" % k1)
	t.check(k0.get_slice(Art.VARIANT_SEP, 1) == k1.get_slice(Art.VARIANT_SEP, 1), "the tile keeps its variant across stages (%s, %s)" % [k0, k1])
	t.check(cv._sprite_key(site) == cv.building_sprite_name("house", false), "a house site stays a site")
	t.check(cv._sprite_key(farm) == cv.building_sprite_name("farm", true), "an un-aged kind keeps its look")
	for k: String in Art.AGED:
		var got: String = cv._sprite_key({"id": 9, "kind": k, "done": true, "x": 3, "y": 5})
		t.check(s.has(got), "%s at stage 1 draws a sprite the atlas has (%s)" % [k, got])
	c.tech.unlock_all(true)
	cv._set_age(-1, c)
	t.check(cv._age == 2 and cv._age_gen == g0 + 2, "era 2 is stage 2, one more flip (age %d, gen %d)" % [cv._age, cv._age_gen])
	t.check(cv._sprite_key(house).begins_with("building/house" + Art.MODERN_SUFFIX), "era 2 house draws the modern look (%s)" % cv._sprite_key(house))
	cv.free()

## The variant a tile picks is a pure function of the tile: stable, in range, spread over every variant.
func test_look_lk1_variant_stable_per_tile(t) -> void:
	var want := {Vector2i(0, 0): 3, Vector2i(1, 0): 1, Vector2i(0, 1): 0, Vector2i(17, 33): 0, Vector2i(120, 45): 0, Vector2i(511, 7): 2}
	for p: Vector2i in want:
		t.check(Art.variant_of("house", p.x, p.y) == want[p], "variant_of(house, %d, %d) == %d (hash unchanged, saves draw the same)" % [p.x, p.y, want[p]])
	var count := [0, 0, 0, 0]
	var bad := 0
	for x in 41:
		for y in 41:
			var v := Art.variant_of("stone_house", x, y)
			if v < 0 or v >= 4 or v != Art.variant_of("stone_house", x, y) or v != Art.variant_of("shelter", x, y):
				bad += 1
			else:
				count[v] += 1
	t.check(bad == 0, "variants stable and in range (%d bad)" % bad)
	t.check(count.min() >= 250, "every variant shows up (%s of 1681 tiles)" % [count])
	t.check(Art.variant_of("school", 3, 5) == 0 and Art.variant_of("farm", 3, 5) == 0, "one-look kinds pick variant 0")

## The housing crest's panel stays plain wall on every stage-0 home (the modern looks: tests/test_modern_civ.gd).
func test_look_lk1_crest_panel_plain_stage0(t) -> void:
	var s = _art()
	for k: String in HM.CREST_AT:
		for v in B.HOME_VARIANTS:
			var n := _home_name(k, 0, v)
			if not s.has(n):
				continue
			var top: Vector2i = s.origins[n] + HM.CREST_AT[k] - HM.CREST_ORIGIN
			var r := Rect2i(top, HM.CREST_SIZE)
			var busy := _count_in(s.images[n], r, [P.ICE, P.FIRE, P.CLOTH_TEAL, P.WOOD, P.ROOF])
			t.check(busy == 0, "%s crest panel %s is plain wall (%d glass/door/timber/brick px)" % [n, r, busy])
