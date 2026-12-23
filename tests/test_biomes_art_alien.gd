extends RefCounted
## Strange biomes art (game/art/recipes/biomes_alien_a.gd: fungal, crystal; biomes_alien_b.gd: rust, salt, barren;
## biomes_alien_c.gd: bone, coral; biomes_alien_d.gd: amber, titan; biomes_alien_e.gd: floatstone,
## geyser; biomes_alien_f.gd: gloam, caustic).
## Auto-discovered by tests/run_tests.gd. Same checks as test_biomes_art_cold.gd: same pixels twice, sizes,
## production targets, sim names, every pixel from the biome's ramps, curated variants, the bake's contract. Then the
## game's side: each biome fills every object class with its own sprites, its stones hold still in the wind and shed
## no leaves, and no Earth sprite is touched by either rule. Earth's pixels against the base commit are proved by
## tools/cloud_alien_proof.sh (needs both trees).
const A = preload("res://game/art/recipes/biomes_alien_a.gd")
const B2 = preload("res://game/art/recipes/biomes_alien_b.gd")
const C2 = preload("res://game/art/recipes/biomes_alien_c.gd")
const D2 = preload("res://game/art/recipes/biomes_alien_d.gd")
const E2 = preload("res://game/art/recipes/biomes_alien_e.gd")
const F2 = preload("res://game/art/recipes/biomes_alien_f.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const BreakFx = preload("res://game/break_fx.gd")
const ObjectLayer = preload("res://game/object_layer.gd")
const Hub = preload("res://game/art/recipes/biomes_sample.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const RECIPES := [A, B2, C2, D2, E2, F2]
const PATHS := ["res://game/art/recipes/biomes_alien_a.gd", "res://game/art/recipes/biomes_alien_b.gd",
	"res://game/art/recipes/biomes_alien_c.gd", "res://game/art/recipes/biomes_alien_d.gd",
	"res://game/art/recipes/biomes_alien_e.gd", "res://game/art/recipes/biomes_alien_f.gd"]
const SEED := 20261205 + 4242
const MAX_SPRITE := 192            # px, either side
const MIN_VARIANT_GAP := 0.05      # mean RGB distance between two variants of one channel
const EARTH := 14                  # biome ids 0..13

static func _build(W):
	var s = ArtSet.new()
	W.build(s, SEED)
	return s

static func _names(W, s, biome: String) -> Array:
	var out: Array = []
	for n: String in s.images:
		if W.owns(biome, n):
			out.append(n)
	out.sort()
	return out

static func _grounds(W, s, biome: String) -> Array:
	var out: Array = []
	for i in s.ground_names.size():
		if W.owns(biome, s.ground_names[i]):
			out.append(i)
	return out

static func _lum(c: Color) -> float:
	return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b

func test_alien_art_deterministic(t) -> void:
	for W in RECIPES:
		var a = _build(W)
		var b = _build(W)
		var na: Array = a.images.keys()
		na.sort()
		var nb: Array = b.images.keys()
		nb.sort()
		t.check(na == nb and not na.is_empty(), "alien art: sprite name sets differ between builds")
		var bad: Array = []
		for n: String in na:
			if b.images.has(n) and Px.digest(a.images[n]) != Px.digest(b.images[n]):
				bad.append(n)
		for i in a.ground_images.size():
			if Px.digest(a.ground_images[i]) != Px.digest(b.ground_images[i]):
				bad.append("ground layer " + a.ground_names[i])
		t.check(bad.is_empty(), "alien art: same seed drew different pixels: %s" % ", ".join(bad.slice(0, 8)))

func test_alien_art_sizes(t) -> void:
	for W in RECIPES:
		var s = _build(W)
		for i in s.ground_images.size():
			var g: Image = s.ground_images[i]
			t.check(g.get_size() == Vector2i(64, 64), "ground %s is %s (want 64x64)" % [s.ground_names[i], g.get_size()])
		for n: String in s.images:
			var im: Image = s.images[n]
			var o: Vector2i = s.origins[n]
			t.check(im.get_width() <= MAX_SPRITE and im.get_height() <= MAX_SPRITE, "%s is %s (max %d)" % [n, im.get_size(), MAX_SPRITE])
			t.check(o.x >= 0 and o.y >= 0 and o.x < im.get_width() and o.y < im.get_height(), "%s origin %s outside %s" % [n, o, im.get_size()])

## No strange "tree" hides more than home's: at most as wide and as tall as the biggest Earth biome tree, and no
## more opaque pixels than the fullest one.
func test_alien_trees_hide_no_more_than_home(t) -> void:
	var maxs := Vector2i.ZERO
	var fill := 0
	for r in Bake.recipes():
		for b in EARTH:
			if Bake.recipe_for(b) != r[1]:
				continue
			var s = ArtSet.new()
			r[1].build_variant(s, SEED, b, 0)
			var sp := Bake.slot_species(s, Biomes.key(b), {"tree": [], "boulder": [], "tuft": [], "flower": [], "stump": [], "bush": []})
			for n: String in sp.tree:
				var u: Rect2i = (s.images[n] as Image).get_used_rect()
				maxs = Vector2i(maxi(maxs.x, u.size.x), maxi(maxs.y, u.size.y))
				fill = maxi(fill, _opaque(s.images[n]))
	t.check(maxs.x > 0, "no Earth biome tree found to compare with")
	for W in RECIPES:
		var s = _build(W)
		for n: String in s.images:
			if not n.contains("/tree_") or n.ends_with(".shadow"):
				continue
			var u: Rect2i = (s.images[n] as Image).get_used_rect()
			t.check(u.size.x <= maxs.x and u.size.y <= maxs.y, "%s is %s, bigger than any Earth tree (%s)" % [n, u.size, maxs])
			t.check(_opaque(s.images[n]) <= fill, "%s covers %d px, more than any Earth tree (%d)" % [n, _opaque(s.images[n]), fill])

static func _opaque(im: Image) -> int:
	var c := 0
	for y in im.get_height():
		for x in im.get_width():
			if im.get_pixel(x, y).a > 0.5:
				c += 1
	return c

## 6 to 8 grounds, 2 to 4 tree shapes with 2 variants each, 3 or more boulders, tufts and flowers, the bush both ways.
func test_alien_targets(t) -> void:
	for W in RECIPES:
		var s = _build(W)
		for biome: String in W.BIOMES:
			var gs := _grounds(W, s, biome)
			t.check(gs.size() >= 6 and gs.size() <= 8, "%s: %d ground materials (want 6-8)" % [biome, gs.size()])
			var shapes := {}
			var count := {"boulder": 0, "tuft": 0, "flower": 0}
			for n: String in _names(W, s, biome):
				if n.ends_with(".shadow"):
					continue
				var seg := Bake.species_word(n, biome, true)
				if seg.ends_with(Bake.LOW):                          # the knee-high tiles are no shape of their own
					continue
				if seg.begins_with("tree_"):
					shapes[seg] = int(shapes.get(seg, 0)) + 1
				elif count.has(seg):
					count[seg] += 1
			t.check(shapes.size() >= 2 and shapes.size() <= 4, "%s: tree shapes %s (want 2-4)" % [biome, shapes.keys()])
			for k: String in shapes:
				t.check(shapes[k] >= 2, "%s: %s has %d variants (want 2)" % [biome, k, shapes[k]])
			for k: String in count:
				t.check(count[k] >= 3, "%s: %d %s sprites (want 3)" % [biome, count[k], k])
			for k: String in ["berries", "picked"]:
				t.check(s.images.has("bio/%s/bush/%s" % [biome, k]), "%s: no bush/%s" % [biome, k])

func test_alien_sim_names(t) -> void:
	var seen: Array = []
	for W in RECIPES:
		for b: int in W.IDS:
			seen.append(b)
			t.check(W.IDS[b] == Biomes.key(b), "IDS[%d] = %s but Biomes.key = %s" % [b, W.IDS[b], Biomes.key(b)])
			t.check(Bake.recipe_for(b) == W, "%s: the bake does not find its recipe" % W.IDS[b])
			t.check(b >= EARTH, "%s has an Earth biome's id" % W.IDS[b])
	seen.sort()
	t.check(seen == [14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26], "strange biomes drawn here: %s" % [seen])

func test_alien_art_palette_only(t) -> void:
	for W in RECIPES:
		var s = _build(W)
		for biome: String in W.BIOMES:
			var pal: Dictionary = W.palette(biome)
			var off := {}       # rgb24 -> [count, first sprite]
			var ims: Array = []
			for n: String in _names(W, s, biome):
				ims.append([n, s.images[n]])
			for i in _grounds(W, s, biome):
				ims.append(["layer " + s.ground_names[i], s.ground_images[i]])
			for e: Array in ims:
				var im: Image = e[1]
				if im.get_format() != Image.FORMAT_RGBA8:
					im = im.duplicate()
					im.convert(Image.FORMAT_RGBA8)
				var d := im.get_data()
				for i in range(0, d.size(), 4):
					if d[i + 3] == 0:
						continue
					var k := (d[i] << 16) | (d[i + 1] << 8) | d[i + 2]
					if not pal.has(k):
						if off.has(k):
							off[k][0] += 1
						else:
							off[k] = [1, e[0]]
			var lines: Array = []
			for k: int in off:
				lines.append("#%06x x%d in %s" % [k, off[k][0], off[k][1]])
			t.check(off.is_empty(), "%s: %d colours not in its ramps: %s" % [biome, off.size(), "; ".join(lines.slice(0, 6))])

func test_alien_variants_curated(t) -> void:
	for W in RECIPES:
		for biome: String in W.BIOMES:
			_curated(t, W, biome)

func _curated(t, W, biome: String) -> void:
	var r: Dictionary = W.ramps(biome)
	var owner := {}         # rgb24 -> the one place that draws it
	for e in r.get("fixed", []):
		for c: Color in ([e] if e is Color else e):
			owner[W.rgb24(c)] = "fixed"
	for ch: String in W.CHANNELS:
		var vs: Array = r.get(ch, [])
		t.check(vs.size() == 3, "%s/%s: %d variants (want 3)" % [biome, ch, vs.size()])
		if vs.is_empty():
			continue
		var base: Dictionary = vs[0]
		t.check(base.size() > 1, "%s/%s: variant 0 lists no ramps" % [biome, ch])
		for v in vs.size():
			var e: Dictionary = vs[v]
			t.check(e.has("name"), "%s/%s/%d has no name" % [biome, ch, v])
			for k: String in base:
				if k == "name":
					continue
				t.check(e.has(k) and (e[k] as Array).size() == (base[k] as Array).size(),
					"%s/%s/%s: ramp %s missing or a different length" % [biome, ch, e.get("name", v), k])
				if not e.has(k):
					continue
				var ramp: Array = e[k]
				for i in range(1, ramp.size()):
					t.check(_lum(ramp[i]) >= _lum(ramp[i - 1]) - 0.01,
						"%s/%s/%s: ramp %s not dark -> light at tone %d" % [biome, ch, e.get("name", v), k, i])
		for a in vs.size():
			for b in range(a + 1, vs.size()):
				var sum := 0.0
				var n := 0
				for k: String in base:
					if k == "name" or not vs[a].has(k) or not vs[b].has(k):
						continue
					for i in mini((vs[a][k] as Array).size(), (vs[b][k] as Array).size()):
						var ca: Color = vs[a][k][i]
						var cb: Color = vs[b][k][i]
						sum += Vector3(ca.r - cb.r, ca.g - cb.g, ca.b - cb.b).length()
						n += 1
				var gap := sum / maxi(n, 1)
				t.check(gap >= MIN_VARIANT_GAP, "%s/%s: variants %s and %s look alike (gap %.3f)" % [biome, ch,
					vs[a].get("name", a), vs[b].get("name", b), gap])
		# a colour lives in ONE place: no other ramp, channel or the fixed list draws it, so a recolour is unambiguous
		for k: String in base:
			if k == "name":
				continue
			for c: Color in base[k]:
				var key: int = W.rgb24(c)
				t.check(not owner.has(key), "%s: colour #%06x in %s and %s" % [biome, key, owner.get(key, ""), ch + "/" + k])
				owner[key] = ch + "/" + k

func test_alien_panels_valid(t) -> void:
	var main = Art.get_set()
	var B = Hub.build_set(PATHS, false)          # the hub's own list (home's review sheet) does not name these two files,
	for W in RECIPES:                            # so its set holds only the plain terrain; the game finds them by itself
		t.check(Bake.recipes().any(func(r: Array) -> bool: return r[1] == W), "%s: the game does not find it" % W.resource_path)
		W.build(B, SEED)
	for W in RECIPES:
		for p: Dictionary in W.panels():
			var w := Hub.check(p, B, main)
			t.check(w.is_empty(), "panel %s: %s" % [p.get("id", "?"), "; ".join(w)])

## BIOMES_CONTRACT.md section 8, and the kinds a planet asks for: grounds(b) covers open, forest, rock, shore, water
## and high ground; build_variant(pal 0) is build()'s pixels; the last palette recolours the sprites.
func test_alien_contract_interface(t) -> void:
	for W in RECIPES:
		var s = _build(W)
		for b: int in W.IDS:
			var k: String = W.IDS[b]
			var gr: Dictionary = W.grounds(b)
			for kind in 6:
				t.check(gr.has(kind), "%s grounds: no row for kind %d" % [k, kind])
			for kind in gr:
				var row: Array = gr[kind]
				t.check(int(kind) >= 0 and int(kind) <= 7, "%s grounds: kind %s out of Biomes.Kind" % [k, kind])
				t.check(row.size() == 5 and row[4] is Color, "%s grounds[%s]: want [layer, prio, spread, wobble, Color]" % [k, kind])
				t.check(s.ground_layer(String(row[0])) >= 0, "%s grounds[%s]: no ground '%s'" % [k, kind, row[0]])
			var v: Dictionary = W.variants(b)
			for ch: String in W.CHANNELS:
				t.check(int(v.get(ch, -1)) == W.variant_count(k, ch), "%s variants()[%s] != ramp table" % [k, ch])
			var a = ArtSet.new()
			W.build_variant(a, SEED, b, 0)
			var names := _names(W, s, k)
			t.check(_names(W, a, k) == names, "%s build_variant(0): name set differs from build()" % k)
			var c = ArtSet.new()
			W.build_variant(c, SEED, b, 2 | (2 << 2) | (2 << 4))
			var changed := 0
			for n: String in names:
				if a.images.has(n) and Px.digest(a.images[n]) != Px.digest(s.images[n]):
					t.check(false, "%s build_variant(0): %s differs from build()" % [k, n])
					break
				if c.images.has(n) and Px.digest(c.images[n]) != Px.digest(s.images[n]):
					changed += 1
			t.check(changed > 0, "%s: the last palette changed nothing" % k)

## In the game: on a planet with only this biome every object class is the biome's own art (no home tree among the
## crystals), and every ground kind has its own layer.
func test_alien_planet_species(t) -> void:
	for W in RECIPES:
		for b: int in W.IDS:
			var k: String = W.IDS[b]
			var p = Bake.planet(PackedByteArray([b]))
			var row: int = p.row_of[b]
			t.check(row > 0 and p.baked[row], "%s: no baked row" % k)
			var sp: Dictionary = p.species[row]
			for c: String in ["tree", "boulder", "stump", "tuft", "flower", "bush"]:
				t.check(not (sp[c] as Array).is_empty(), "%s: no %s" % [k, c])
				for n: String in sp[c]:
					t.check(n.begins_with("bio/%s/" % k), "%s: %s is drawn as %s" % [k, c, n])
	Bake.reset()

## Every name the object layer can ask for on a strange planet (each tile of the 128 x 128 wood mix, and every list) is
## in the packed art set with a picture in it: a missing one would be a hole in the world, as _put draws nothing.
func test_alien_every_word_has_a_picture(t) -> void:
	for W in RECIPES:
		for b: int in W.IDS:
			var k: String = W.IDS[b]
			var p = Bake.planet(PackedByteArray([b]))
			var set = Art.get_set()
			var sp: Dictionary = p.species[p.row_of[b]]
			var ask := {}
			var n := 1 << Bake.WOOD_BITS
			for y in n:
				for x in n:
					ask[Bake.tree_at(sp, x, y, Px.hash3(x, y, 99))] = true
			t.check(sp.has("wood") and (sp.wood as Array).size() == 5, "%s: its wood has no classes" % k)
			for l: Array in sp.get("wood", []):
				t.check(not l.is_empty(), "%s: an empty class in its wood" % k)
				for w: String in l:
					ask[w] = true
			for c: String in ["tree", "bush", "boulder", "stump", "tuft", "flower"]:
				t.check(sp.has(c) and not (sp[c] as Array).is_empty(), "%s: no %s" % [k, c])
				for w: String in sp.get(c, []):
					ask[w] = true
			t.check((sp.bush as Array).size() == 2, "%s: bush needs berries and picked, has %s" % [k, sp.bush])
			var ol = ObjectLayer.new()
			ol.art = set
			ol._sync_planet()
			for w: String in ask:
				t.check(set.regions.has(w) and set.origins.has(w), "%s asks for %s: not in the art set" % [k, w])
				t.check(ol._spr.has(w), "%s asks for %s: the object layer does not know it" % [k, w])
				t.check(set.images.has(w) and set.images[w].get_used_rect().has_area(), "%s asks for %s: an empty picture" % [k, w])
				if set.regions.has(w):
					t.check(Rect2i(set.regions[w]).size == set.images[w].get_size(), "%s: %s is packed at the wrong size" % [k, w])
			print("ALIENWORDS %s: %d names, all drawn" % [k, ask.size()])
			ol.free()
	Bake.reset()

## A strange wood is composed: a leading kind on about 65 of 100 tiles, a second in clumps on about 25, a rare one on
## 10 or less and never two of those side by side, one tile in six knee high; every class has a sprite to show.
func test_alien_woods_composed(t) -> void:
	var mix := Bake.wood_mix()
	var n := 1 << Bake.WOOD_BITS
	var cnt := [0, 0, 0, 0, 0]
	var joined := 0
	for y in n:
		for x in n:
			var c := mix[y * n + x]
			cnt[c] += 1
			var kind := c / 2
			if mix[y * n + (x + 1) % n] / 2 == kind and kind == 1:
				joined += 1
			if c == Bake.WOOD_RARE:
				for d: Vector2i in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(-1, 1)]:
					t.check(mix[posmod(y + d.y, n) * n + posmod(x + d.x, n)] != Bake.WOOD_RARE, "two rare trees touch at %d,%d" % [x, y])
	var tot := float(n * n)
	var second: float = cnt[Bake.WOOD_SECOND] + cnt[Bake.WOOD_SECOND_LOW]
	var lead: float = (cnt[Bake.WOOD_LEAD] + cnt[Bake.WOOD_LEAD_LOW]) / tot
	var low: float = (cnt[Bake.WOOD_LEAD_LOW] + cnt[Bake.WOOD_SECOND_LOW]) / tot
	t.check(lead > 0.6 and lead < 0.72, "leading kind on %.2f of the tiles" % lead)
	t.check(second / tot > 0.2 and second / tot < 0.3, "second kind on %.2f of the tiles" % (second / tot))
	t.check(cnt[Bake.WOOD_RARE] / tot <= 0.1, "rare kind on %.2f of the tiles" % (cnt[Bake.WOOD_RARE] / tot))
	t.check(low > 0.13 and low < 0.19, "%.2f of the tiles are low" % low)
	t.check(joined / second > 0.6, "the second kind is scattered, not in clumps (%.2f)" % (joined / second))
	for W in RECIPES:
		var s = _build(W)
		for b: int in W.IDS:
			var k: String = W.IDS[b]
			var trees: Array = _names(W, s, k).filter(func(q: String) -> bool: return q.contains("/tree_") and not q.ends_with(".shadow"))
			var cl := Bake.wood_classes(k, trees)
			var placed := {}
			for c in 5:
				t.check(cl.size() == 5 and not (cl[c] as Array).is_empty(), "%s: no sprite for wood class %d" % [k, c])
				for q: String in cl[c]:
					placed[q] = true
					var low_c := c == Bake.WOOD_LEAD_LOW or c == Bake.WOOD_SECOND_LOW
					var u: Rect2i = (s.images[q] as Image).get_used_rect()
					t.check(q.contains(Bake.LOW) == low_c, "%s stands in wood class %d" % [q, c])
					t.check(not low_c or u.size.y <= 30, "%s is not knee high: %s" % [q, u.size])
			for q: String in trees:
				t.check(placed.has(q), "%s is baked but never placed" % q)

## Stone holds still in the wind and sheds no leaves; mushrooms and iron shed none either. No Earth sprite, base or
## biome, is on either list.
func test_alien_stone_and_leaves(t) -> void:
	for k: String in ["crystal/tree_spire0", "crystal/tuft1", "barren/tree_stack1", "barren/tuft2", "salt/tree_pillar0", "rust/tree_pipe1",
			"bone/tree_rib0", "bone/tree_shell1", "coral/tree_fan0", "coral/tree_tube1", "coral/tree_horn0", "amber/tree_lump0",
			"geyser/tree_terrace0", "geyser/tree_terrace_low1", "geyser/tree_vent2"]:
		t.check(Bake.is_stone("bio/" + k), "bio/%s should hold still" % k)
	for k: String in ["bio/fungal/tree_cap0", "bio/salt/tree_hung0", "bio/salt/tuft0", "bio/rust/tree_iron0", "bio/bone/tree_thorn0", "bio/amber/tree_weep0",
			"bio/titan/tree_blade0", "bio/titan/tuft0", "bio/floatstone/tree_isle0", "bio/floatstone/tree_stack0", "bio/geyser/tree_rime0", "bio/gloam/tree_parasol0", "bio/gloam/tree_lamp0", "bio/caustic/tree_snag0", "bio/caustic/tree_pitcher0", "tree/0", "tuft/1", "bush/berries"]:
		t.check(not Bake.is_stone(k), "%s should sway" % k)
	var fx = BreakFx.new()
	fx.S_LEAF = 1
	fx.S_NEEDLE = 2
	for W in [A, B2, C2, E2]:         # amber, titan, gloam, caustic and the floating trees have real leaves to shed
		var s = _build(W)
		for n: String in s.images:
			if n.contains("/tree_") and not n.ends_with(".shadow") and not n.begins_with("bio/floatstone/"):
				t.check(fx._leaves(n) == -1, "%s sheds leaves" % n)
	var earth := 0
	for b in range(1, EARTH):
		var p = Bake.planet(PackedByteArray([b]))
		for sp: Dictionary in p.species:
			for c: String in ["tree", "tuft", "bush", "boulder", "flower"]:
				for n: String in sp.get(c, []):
					earth += 1
					t.check(not Bake.is_stone(n), "%s (Earth) would stop swaying" % n)
					t.check(not (n.get_slice("/", 1) in BreakFx.BARE_BIOMES), "%s (Earth) would shed nothing" % n)
	t.check(earth > 100, "only %d Earth sprites looked at" % earth)
	fx.free()
	Bake.reset()

## object_layer.gd: a landing on a crystal planet lists its stones as still; back home the list is empty.
func test_alien_object_layer_still(t) -> void:
	Bake.planet(PackedByteArray([15]))
	var ol = ObjectLayer.new()
	ol.art = Art.get_set()
	ol._sync_planet()
	t.check(ol._still.has("bio/crystal/tree_spire0") and ol._still.has("bio/crystal/tuft0"), "crystal stones would sway")
	Bake.planet(PackedByteArray([1]))
	ol._sync_planet()
	t.check(ol._still.is_empty(), "taiga: %s would stop swaying" % [ol._still.keys().slice(0, 4)])
	ol.free()
	Bake.reset()
