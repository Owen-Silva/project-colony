extends RefCounted
## Wet start biomes art (game/art/recipes/biomes_wet.gd: jungle, swamp, bamboo grove). Auto-discovered by
## tests/run_tests.gd. Builds the recipe file alone (no atlas pack), so it stays well under a second per build.
## Checks: Px.digest stability, sizes, production targets per biome, every pixel from the biome's ramps,
## and the curated ramp variants (shape, dark -> light, visibly different, unambiguous remap).

const W = preload("res://game/art/recipes/biomes_wet.gd")
const Hub = preload("res://game/art/recipes/biomes_sample.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const SEED := 20261205 + 4242
const MAX_SPRITE := 192            # px, either side (the giant trees are 150)
const MIN_VARIANT_GAP := 0.05      # mean RGB distance between two variants of one channel

static func _build():
	var s = ArtSet.new()
	W.build(s, SEED)
	return s

static func _names(s, biome: String) -> Array:
	var out: Array = []
	for n: String in s.images:
		if W.owns(biome, n):
			out.append(n)
	out.sort()
	return out

static func _grounds(s, biome: String) -> Array:
	var out: Array = []
	for i in s.ground_names.size():
		if W.owns(biome, s.ground_names[i]):
			out.append(i)
	return out

static func _lum(c: Color) -> float:
	return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b

func test_wet_art_deterministic(t) -> void:
	var a = _build()
	var b = _build()
	var na: Array = a.images.keys()
	na.sort()
	var nb: Array = b.images.keys()
	nb.sort()
	t.check(na == nb, "wet art: sprite name sets differ between builds")
	var bad: Array = []
	for n: String in na:
		if b.images.has(n) and Px.digest(a.images[n]) != Px.digest(b.images[n]):
			bad.append(n)
	for i in a.ground_images.size():
		if Px.digest(a.ground_images[i]) != Px.digest(b.ground_images[i]):
			bad.append("ground layer " + a.ground_names[i])
	t.check(bad.is_empty(), "wet art: same seed drew different pixels: %s" % ", ".join(bad.slice(0, 8)))
	t.check(a.anims.keys() == b.anims.keys(), "wet art: anim sets differ between builds")

func test_wet_art_sizes(t) -> void:
	var s = _build()
	for i in s.ground_images.size():
		var g: Image = s.ground_images[i]
		t.check(g.get_size() == Vector2i(64, 64), "ground %s is %s (want 64x64)" % [s.ground_names[i], g.get_size()])
	for n: String in s.images:
		var im: Image = s.images[n]
		var o: Vector2i = s.origins[n]
		t.check(im.get_width() <= MAX_SPRITE and im.get_height() <= MAX_SPRITE, "%s is %s (max %d)" % [n, im.get_size(), MAX_SPRITE])
		t.check(o.x >= 0 and o.y >= 0 and o.x < im.get_width() and o.y < im.get_height(), "%s origin %s outside %s" % [n, o, im.get_size()])
	for a: String in s.anims:
		var fr: PackedStringArray = s.anims[a]["frames"]
		for f in fr:
			t.check(s.images[f].get_size() == s.images[fr[0]].get_size(), "%s: frame %s size differs from frame 0" % [a, f])
		if a.ends_with("/walk"):
			t.check(fr.size() >= 6, "%s has %d frames (walk cycles have 6)" % [a, fr.size()])

## Production targets (research doc 5.1): 6-8 grounds, flora, a deposit, crop stages, a grazer and a predator
## with walk frames, an FX. Kinds are matched by name so the art can grow without editing this test.
static func _targets(t, s, biome: String, need: Array) -> void:
	var gs := _grounds(s, biome)
	t.check(gs.size() >= 6 and gs.size() <= 8, "%s: %d ground materials (want 6-8)" % [biome, gs.size()])
	var walks := 0
	for a: String in s.anims:
		if W.owns(biome, a) and a.ends_with("/walk"):
			walks += 1
	t.check(walks >= 2, "%s: %d walk cycles (want a grazer and a predator)" % [biome, walks])
	var names := _names(s, biome)
	for k: String in need:
		var hit := false
		for n: String in names:
			if n.contains(k):
				hit = true
				break
		t.check(hit, "%s: no sprite named like '%s'" % [biome, k])

func test_wet_jungle_targets(t) -> void:
	_targets(t, _build(), "jungle", ["beach", "tree", "fern", "banana", "cocoa", "rock", "tapir/walk", "panther/walk", "rain"])

func test_wet_swamp_targets(t) -> void:
	_targets(t, _build(), "swamp", ["willow", "mangrove", "reeds", "lily", "rice", "peat", "capybara/walk", "croc/walk", "fog"])

func test_wet_bamboo_targets(t) -> void:
	_targets(t, _build(), "bamboo", ["bamboo", "stump", "regrow", "lantern", "tea", "panda/walk", "tiger/walk", "mist"])

func test_wet_art_palette_only(t) -> void:
	var s = _build()
	for biome: String in W.BIOMES:
		var pal := W.palette(biome)
		var off := {}       # rgb24 -> [count, first sprite]
		var ims: Array = []
		for n: String in _names(s, biome):
			ims.append([n, s.images[n]])
		for i in _grounds(s, biome):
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

func test_wet_variants_curated(t) -> void:
	for biome: String in W.BIOMES:
		var r := W.ramps(biome)
		var fixed := {}
		for e in r.get("fixed", []):
			for c: Color in ([e] if e is Color else e):
				fixed[W.rgb24(c)] = true
		for ch: String in W.CHANNELS:
			var vs: Array = r.get(ch, [])
			t.check(vs.size() >= 3 and vs.size() <= 4, "%s/%s: %d variants (want 3-4)" % [biome, ch, vs.size()])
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
			# every pair of variants visibly different (mean tone distance)
			for a in vs.size():
				for b in range(a + 1, vs.size()):
					var sum := 0.0
					var n := 0
					for k: String in base:
						if k == "name" or not vs[a].has(k) or not vs[b].has(k):
							continue
						for i in (base[k] as Array).size():
							var ca: Color = vs[a][k][i]
							var cb: Color = vs[b][k][i]
							sum += Vector3(ca.r - cb.r, ca.g - cb.g, ca.b - cb.b).length()
							n += 1
					var gap := sum / maxi(n, 1)
					t.check(gap >= MIN_VARIANT_GAP, "%s/%s: variants %s and %s look alike (gap %.3f)" % [biome, ch,
						vs[a].get("name", a), vs[b].get("name", b), gap])
			# unambiguous remap: a base colour maps to ONE target per variant, and fixed colours never move
			for v in range(1, vs.size()):
				var seen := {}
				for k: String in base:
					if k == "name" or not vs[v].has(k):
						continue
					for i in (base[k] as Array).size():
						var src := W.rgb24(base[k][i])
						var dst := W.rgb24(vs[v][k][i])
						t.check(not seen.has(src) or seen[src] == dst, "%s/%s/%s: colour #%06x maps to two targets" % [biome, ch, vs[v].get("name", v), src])
						seen[src] = dst
						t.check(not fixed.has(src) or src == dst, "%s/%s/%s: fixed colour #%06x would be recoloured" % [biome, ch, vs[v].get("name", v), src])
		# a colour may belong to one channel only (else two channels fight over it)
		var owner := {}
		for ch: String in W.CHANNELS:
			var vs: Array = r.get(ch, [])
			if vs.is_empty():
				continue
			for k: String in vs[0]:
				if k == "name":
					continue
				for c: Color in vs[0][k]:
					var key := W.rgb24(c)
					t.check(not owner.has(key) or owner[key] == ch, "%s: colour #%06x in channels %s and %s" % [biome, key, owner.get(key, ""), ch])
					owner[key] = ch

func test_wet_recolour_roundtrip(t) -> void:
	var s = _build()
	for biome: String in W.BIOMES:
		var names := _names(s, biome)
		if names.is_empty():
			continue
		var im: Image = s.images[names[0]]
		t.check(Px.digest(W.recolour(im, W.variant_map(biome, {}))) == Px.digest(im), "%s: variant 0 recolour changed pixels" % biome)
		for ch: String in W.CHANNELS:
			var m := W.variant_map(biome, {ch: W.variant_count(biome, ch) - 1})
			t.check(W.variant_count(biome, ch) < 2 or not m.is_empty(), "%s/%s: last variant maps no colours" % [biome, ch])

func test_wet_panels_valid(t) -> void:
	var B = Hub.build_set(["res://game/art/recipes/biomes_wet.gd"], false)
	var main = Art.get_set()
	for p: Dictionary in W.panels():
		var w := Hub.check(p, B, main)
		t.check(w.is_empty(), "panel %s: %s" % [p.get("id", "?"), "; ".join(w)])

## BIOMES_CONTRACT.md section 8: grounds(b) rows point at real grounds, variants(b) matches the ramp table,
## build_variant(pal 0) is build()'s pixels exactly and a non-zero pal recolours inside the biome's palette.
func test_wet_contract_interface(t) -> void:
	var s = _build()
	for b: int in W.IDS:
		var k: String = W.IDS[b]
		var gr: Dictionary = W.grounds(b)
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
		var names := _names(s, k)
		t.check(_names(a, k) == names, "%s build_variant(0): name set differs from build()" % k)
		for n: String in names:
			if a.images.has(n) and Px.digest(a.images[n]) != Px.digest(s.images[n]):
				t.check(false, "%s build_variant(0): %s differs from build()" % [k, n])
				break
		var hi := 0
		for ch: String in W.CHANNELS:
			hi |= (maxi(W.variant_count(k, ch), 1) - 1) << (2 * W.CHANNELS.find(ch))
		if hi == 0:
			continue
		var c = ArtSet.new()
		W.build_variant(c, SEED, b, hi)
		var changed := 0
		for n: String in names:
			if c.images.has(n) and Px.digest(c.images[n]) != Px.digest(s.images[n]):
				changed += 1
		t.check(changed > 0, "%s build_variant(pal %d) changed nothing" % [k, hi])

# --- Digest lock --------------------------------------------------------------------------------------

## The approved sample (3ac559f, Owen: "all those biomes look good") at variant 0: md5 (Px.digest) of every wet
## image, frame ("name#i"), shadow and 32x32 ground swatch; "ground:<name>" = the 64x64 ground image. Production
## work grows around these; none may change a pixel. Regenerate only on Owen's say-so, via
## WET_DIGESTS=<sha> bash tools/cloud_biomes_variants_wet.sh (cloudtest --fetch-depth 0).
const LOCK := {
	"bio/jungle/banana_ripe": "39af1e7fb92740a6f41c13b5c265711b",
	"bio/jungle/banana_young": "48c3f8fb124e1ec47d1004b2c8f0cb69",
	"bio/jungle/fern0": "797d3964a15c3a97f1e719bd3a44e271",
	"bio/jungle/fern1": "ad43366312710014b5ca072430b265af",
	"bio/jungle/macaw#0": "2bfb786a1f0bfef6dcb3b83317615f43",
	"bio/jungle/macaw#1": "ed9f2503f7d52cefb4a4c151026b8a10",
	"bio/jungle/macaw#2": "2bfb786a1f0bfef6dcb3b83317615f43",
	"bio/jungle/macaw#3": "3997ac4c8b6eaf1240b3235dc35c28f2",
	"bio/jungle/rock": "e3657b0ef3afc094f9f65b3693ed8d9b",
	"bio/jungle/rock.shadow": "7075d6c701843496776b214aa8542423",
	"bio/jungle/tree0": "7946aafbd1ee794eddf96934e14c03df",
	"bio/jungle/tree0.shadow": "6b8c12cd3e0bfab3026d580e3a3b140c",
	"bio/jungle/tree1": "1004745ce0f2cc238f0f0437db62330b",
	"bio/jungle/tree1.shadow": "225d6b26d0c88f3cee988e8c2f69ce35",
	"bio/jungle/tree2": "9af7fcc6c2df22ccf0cd8d78f92933c4",
	"bio/jungle/tree2.shadow": "07eed77f28d74c5b5fba992b203757a7",
	"bio/jungle/tree3": "996f7d5dce4a9fb40fd78d6004756c25",
	"bio/jungle/tree3.shadow": "6b65154cf1cd74a261a1819f31b81236",
	"bio/swamp/bog_iron": "ab297c3e88c183e1a97be62e44fcefe3",
	"bio/swamp/bog_iron.shadow": "0cb2d15b7c1fe227b494e16489a9279e",
	"bio/swamp/cattail": "95198106c0a6679dc3c0dd3fedb36658",
	"bio/swamp/croc": "84bd54da1ad883d8d5d82ff03d10083e",
	"bio/swamp/croc.shadow": "1cf910d058b901d087369ec5806d9519",
	"bio/swamp/croc_swim": "76683461f16f4065cf7f1dcf40f63204",
	"bio/swamp/fog0": "dc66539a18ddee876981b803beb7d5bd",
	"bio/swamp/fog1": "a3631e92b7af674a59001f06a2f988eb",
	"bio/swamp/frog": "263152204bfdb2aece52868bea9a6cb3",
	"bio/swamp/lily0": "d38fe05491c59a7b8fa907adf2f8c3db",
	"bio/swamp/lily1": "63d78864b076c8c0f828b276fc5c8da5",
	"bio/swamp/lily2": "413ff0052f8086151a164d11b1004b8e",
	"bio/swamp/mangrove": "14bfc38dee520946c5f2d81be765751e",
	"bio/swamp/mangrove.shadow": "3a6589238ffe349f1495df0a504f72b8",
	"bio/swamp/reeds0": "8d2db3d2bb095d36b2303e21bd37e0a8",
	"bio/swamp/reeds1": "844eb92cc5f5a9feb6b390533c8eebb2",
	"bio/swamp/rice_ripe": "fd815293b850075c80590ba192539fd7",
	"bio/swamp/rice_young": "4a7a839bc85e68e72bccfdfef396c0a9",
	"bio/swamp/willow": "792283943ac16a6d79120fe5937e9906",
	"bio/swamp/willow.shadow": "62221fbbf376893919ef154f5f6fe2b1",
	"ground/jungle_moss": "2785025f2cf3062923fb0dd8a08959e9",
	"ground/jungle_soil": "c22492bb47a0cf25344a14845364920f",
	"ground/jungle_water": "9d3092b583ecae5010192e368cfce1b5",
	"ground/swamp_marsh": "5dd475d870a26e7c548cae07ac7c0807",
	"ground/swamp_mud": "43585aa24c82ba4afa3a7716ad283421",
	"ground/swamp_paddy": "fd13c4ac3eaa428f89934f0c0edd7fd0",
	"ground/swamp_water": "5ff3e5a8900782b61539cc4eb28a309f",
	"ground:jungle_moss": "dfc784120420b3ecd53243ea61163798",
	"ground:jungle_soil": "8821f697990e1b18f8a4b1ffe00c5a2d",
	"ground:jungle_water": "66198be38b83a7ee8b92123d09ed00af",
	"ground:swamp_marsh": "d072bf250f36b1b7f09ce994be5b0276",
	"ground:swamp_mud": "2e5d572f2a4230b7da1506142b48fe0f",
	"ground:swamp_paddy": "bcb1dd3195ce92813bd3d662235e5297",
	"ground:swamp_water": "4999f71b1ee526683fcb766f4337f75f",
}

func test_wet_digest_lock(t) -> void:
	var s = _build()
	var missing: Array = []
	var changed: Array = []
	for n: String in LOCK:
		var im: Image = null
		if n.begins_with("ground:"):
			var i: int = s.ground_layer(n.substr(7))
			if i >= 0:
				im = s.ground_images[i]
		elif s.images.has(n):
			im = s.images[n]
		if im == null:
			missing.append(n)
		elif Px.digest(im) != LOCK[n]:
			changed.append(n)
	t.check(LOCK.size() == 52, "lock holds the 52 sample images")
	t.check(missing.is_empty(), "approved sample images missing: %s" % [missing.slice(0, 8)])
	t.check(changed.is_empty(), "approved sample images changed pixels: %s" % [changed.slice(0, 8)])
