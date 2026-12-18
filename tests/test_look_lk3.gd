extends RefCounted
## Look-lk3: terrain ground recipes (recipes/terrain.gd) redrawn clean and bright. View only: no sim or save state.
## Auto-discovered by tests/run_tests.gd. Writes nothing to disk.

const P = preload("res://game/art/palette.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const T = preload("res://game/art/recipes/terrain.gd")

const SEED := 20261205   # game/art/art.gd ART_SEED

static func _grounds(seed: int) -> Dictionary:
	var s = ArtSet.new()
	T.build(s, seed)
	var out := {}
	for i in s.ground_names.size():
		out[s.ground_names[i]] = s.ground_images[i]
	return out

static func _key(c: Color) -> int:
	return c.to_rgba32() | 0xff

## Share of horizontally adjacent pixel pairs that differ (wrapping): the busier the texture, the higher.
static func _busy(im: Image) -> float:
	var n := 0
	for y in im.get_height():
		for x in im.get_width():
			if _key(im.get_pixel(x, y)) != _key(im.get_pixel((x + 1) % im.get_width(), y)):
				n += 1
	return float(n) / float(im.get_width() * im.get_height())

func test_look_lk3_same_pixels_from_same_seed(t) -> void:
	var a := _grounds(SEED)
	var b := _grounds(SEED)
	var c := _grounds(SEED + 1)
	t.check(a.keys() == b.keys() and a.has("grass") and a.has("rock") and a.has("water"), "ground names / order stable")
	for g: String in a:
		var ia: Image = a[g]
		var ib: Image = b[g]
		t.check(ia.get_size() == Vector2i(64, 64), "%s ground is 64x64 (got %s)" % [g, ia.get_size()])
		t.check(ia.get_data() == ib.get_data(), "%s ground: same seed, same pixels" % g)
	for g: String in ["grass", "rock", "water"]:
		t.check((a[g] as Image).get_data() != (c[g] as Image).get_data(), "%s ground: another seed draws another texture" % g)

func test_look_lk3_ramps(t) -> void:
	t.check(P.LAWN.size() == 5, "LAWN has 5 tones")
	for i in range(1, P.LAWN.size()):
		t.check(P.LAWN[i].get_luminance() > P.LAWN[i - 1].get_luminance(), "LAWN tone %d lighter than %d" % [i, i - 1])
	t.check(P.TEAL.size() == 5, "TEAL has 5 tones")
	for i in range(1, P.TEAL.size()):
		t.check(P.TEAL[i].get_luminance() > P.TEAL[i - 1].get_luminance(), "TEAL tone %d lighter than %d" % [i, i - 1])
	# cooler than the old GRASS ramp tone for tone (the warm day grade pushes it back to a clean green)
	for i in 5:
		t.check(P.LAWN[i].b / maxf(P.LAWN[i].r, 0.01) > P.GRASS[i].b / maxf(P.GRASS[i].r, 0.01), "LAWN %d cooler than GRASS %d" % [i, i])

func test_look_lk3_grounds_are_clean(t) -> void:
	var g := _grounds(SEED)
	# a few strong tones: grass only LAWN + flower colours, rock only STONE tones
	var allow := {}
	for c: Color in P.LAWN + P.FLOWER:
		allow[_key(c)] = true
	var stray := 0
	var im: Image = g["grass"]
	for y in 64:
		for x in 64:
			if not allow.has(_key(im.get_pixel(x, y))):
				stray += 1
	t.check(stray == 0, "grass ground uses LAWN / FLOWER tones only (%d stray px)" % stray)
	allow.clear()
	for c: Color in P.STONE:
		allow[_key(c)] = true
	stray = 0
	im = g["rock"]
	for y in 64:
		for x in 64:
			if not allow.has(_key(im.get_pixel(x, y))):
				stray += 1
	t.check(stray == 0, "rock ground uses STONE tones only (%d stray px)" % stray)
	# no noise mush: the old lawn changed tone at ~45% of neighbouring pixels (a 2x2 clump every 5 px)
	var busy := _busy(g["grass"])
	print("    look-lk3: grass busy %.3f, rock busy %.3f" % [busy, _busy(g["rock"])])
	t.check(busy < 0.3, "grass ground is calm: %.3f of neighbour pairs differ (< 0.3)" % busy)

func test_look_lk3_water_is_flat_teal(t) -> void:
	# Tiny Swords water: the base texture is the TEAL body with broad patches and no marks (the shader draws the rest)
	var im: Image = _grounds(SEED)["water"]
	var ok := {}
	for c: Color in P.TEAL:
		ok[_key(c)] = true
	var stray := 0
	var used := {}
	for y in im.get_height():
		for x in im.get_width():
			var k := _key(im.get_pixel(x, y))
			used[k] = true
			if not ok.has(k):
				stray += 1
	t.check(stray == 0, "water ground uses TEAL tones only (%d stray px)" % stray)
	t.check(used.size() <= 3, "water ground is a few flat tones (%d)" % used.size())
	var busy := _busy(im)
	print("    look-lk3: water busy %.3f" % busy)
	t.check(busy < 0.12, "water ground is calm: %.3f of neighbour pairs differ (< 0.12)" % busy)
