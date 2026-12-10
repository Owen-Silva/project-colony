extends RefCounted
## Mild start biomes art (game/art/recipes/biomes_mild.gd: volcanic, autumn woods, blossom highland).
## Auto-discovered by tests/run_tests.gd (single file: COLONY_TEST_ONLY=test_biomes_art_mild). Builds the recipe
## file alone (no atlas pack). Checks: Px.digest stability, sizes / frames / origins, production targets per
## biome (the naming table of lane ART-START-4), every pixel from the biome's palette, the curated ramp variants
## (shape, dark -> light, visibly different, unambiguous remap), recolour round-trip, panels, the section 8
## contract interface and the digest LOCK of the approved volcanic sample.

const M = preload("res://game/art/recipes/biomes_mild.gd")
const Hub = preload("res://game/art/recipes/biomes_sample.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const SEED := 20261205 + 4242      # Art.ART_SEED + 4242, as biomes_sample.gd build_set() (the LOCK's seed)
const MAX_SPRITE := 192            # px, either side
const MIN_VARIANT_GAP := 0.05      # mean RGB distance between two variants of one channel

## Production names per biome (lane brief naming table): crop and deposits "bio/<b>/<x>/0..3", grazer and
## predator "bio/<b>/<animal>/idle" + "/walk" (+ "<anim>.shadow"), ambient FX anim.
const TARGETS := {
	"volcanic": {"crop": "wheat", "deposits": ["iron", "coal"], "grazer": "tortoise", "predator": "salamander",
		"fx": "bio/volcanic/ashfall"},
	"autumn": {"crop": "pumpkin", "deposits": ["coal", "iron"], "grazer": "deer", "predator": "lynx",
		"fx": "bio/autumn/leaves"},
	"blossom": {"crop": "wheat", "deposits": ["iron", "coal"], "grazer": "ibex", "predator": "leopard",
		"fx": "bio/blossom/petals"},
}

static func _build():
	var s = ArtSet.new()
	M.build(s, SEED)
	return s

static func _names(s, biome: String) -> Array:
	var out: Array = []
	for n: String in s.images:
		if M.owns(biome, n):
			out.append(n)
	out.sort()
	return out

static func _grounds(s, biome: String) -> Array:
	var out: Array = []
	for i in s.ground_names.size():
		if M.owns(biome, s.ground_names[i]):
			out.append(i)
	return out

static func _lum(c: Color) -> float:
	return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b

func test_mild_art_deterministic(t) -> void:
	var a = _build()
	var b = _build()
	var na: Array = a.images.keys()
	na.sort()
	var nb: Array = b.images.keys()
	nb.sort()
	t.check(na == nb, "mild art: sprite name sets differ between builds")
	var bad: Array = []
	for n: String in na:
		if b.images.has(n) and Px.digest(a.images[n]) != Px.digest(b.images[n]):
			bad.append(n)
	t.check(a.ground_names == b.ground_names, "mild art: ground layer lists differ between builds")
	for i in mini(a.ground_images.size(), b.ground_images.size()):
		if Px.digest(a.ground_images[i]) != Px.digest(b.ground_images[i]):
			bad.append("ground layer " + a.ground_names[i])
	t.check(bad.is_empty(), "mild art: same seed drew different pixels: %s" % ", ".join(bad.slice(0, 8)))
	var ka: Array = a.anims.keys()
	ka.sort()
	var kb: Array = b.anims.keys()
	kb.sort()
	t.check(ka == kb, "mild art: anim sets differ between builds")

func test_mild_art_sizes(t) -> void:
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
		t.check(fr.size() > 0, "%s has no frames" % a)
		for f in fr:
			t.check(s.images[f].get_size() == s.images[fr[0]].get_size(), "%s: frame %s size differs from frame 0" % [a, f])
		if a.ends_with("/walk"):
			t.check(fr.size() >= 6, "%s has %d frames (walk cycles have 6)" % [a, fr.size()])

## Production targets (research row 428 + the lane naming table): 6-8 grounds, crop 0..3, both deposits
## 0..3, grazer + predator idle and walk anims (walk >= 6 frames) with shadows, the FX anim, a panel.
static func _targets(t, s, biome: String) -> void:
	var want: Dictionary = TARGETS[biome]
	var gs := _grounds(s, biome)
	t.check(gs.size() >= 6 and gs.size() <= 8, "%s: %d ground materials (want 6-8)" % [biome, gs.size()])
	var miss: Array = []
	for k: String in [want["crop"]] + want["deposits"]:
		for i in 4:
			var n := "bio/%s/%s/%d" % [biome, k, i]
			if not s.images.has(n):
				miss.append(n)
	t.check(miss.is_empty(), "%s: missing stages %s" % [biome, ", ".join(miss)])
	for animal: String in [want["grazer"], want["predator"]]:
		for a: String in ["idle", "walk"]:
			var n := "bio/%s/%s/%s" % [biome, animal, a]
			t.check(s.anims.has(n), "%s: no anim '%s'" % [biome, n])
			t.check(s.images.has(n + ".shadow"), "%s: no shadow '%s.shadow'" % [biome, n])
			if s.anims.has(n):
				var fr: PackedStringArray = s.anims[n]["frames"]
				t.check(fr.size() >= (6 if a == "walk" else 2), "%s has %d frames" % [n, fr.size()])
				t.check(bool(s.anims[n]["loop"]), "%s does not loop" % n)
	t.check(s.anims.has(want["fx"]), "%s: no FX anim '%s'" % [biome, want["fx"]])
	var ids: Array = []
	for p: Dictionary in M.panels():
		ids.append(p.get("id", ""))
	t.check(ids.has(biome), "%s: panels() has no '%s' panel (still {})" % [biome, biome])

func test_mild_volcanic_targets(t) -> void:
	_targets(t, _build(), "volcanic")

func test_mild_autumn_targets(t) -> void:
	_targets(t, _build(), "autumn")

func test_mild_blossom_targets(t) -> void:
	_targets(t, _build(), "blossom")

func test_mild_art_palette_only(t) -> void:
	var s = _build()
	for biome: String in M.BIOMES:
		var pal := M.palette(biome)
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

func test_mild_variants_curated(t) -> void:
	for biome: String in M.BIOMES:
		var r := M.ramps(biome)
		var fixed := {}
		for e in r.get("fixed", []):
			for c: Color in ([e] if e is Color else e):
				fixed[M.rgb24(c)] = true
		for ch: String in M.CHANNELS:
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
						for i in mini((vs[a][k] as Array).size(), (vs[b][k] as Array).size()):
							var ca: Color = vs[a][k][i]
							var cb: Color = vs[b][k][i]
							sum += Vector3(ca.r - cb.r, ca.g - cb.g, ca.b - cb.b).length()
							n += 1
					var gap := sum / maxi(n, 1)
					t.check(gap >= MIN_VARIANT_GAP, "%s/%s: variants %s and %s look alike (gap %.3f)" % [biome, ch,
						vs[a].get("name", a), vs[b].get("name", b), gap])
			# unambiguous remap: no two base tones share an rgb, a base colour maps to ONE target per variant,
			# and fixed colours never move
			var base_seen := {}
			for k: String in base:
				if k == "name":
					continue
				for c: Color in base[k]:
					var key := M.rgb24(c)
					t.check(not base_seen.has(key), "%s/%s: base colour #%06x listed twice (%s and %s)" % [biome, ch, key, base_seen.get(key, ""), k])
					base_seen[key] = k
			for v in range(1, vs.size()):
				var seen := {}
				for k: String in base:
					if k == "name" or not vs[v].has(k):
						continue
					for i in mini((base[k] as Array).size(), (vs[v][k] as Array).size()):
						var src := M.rgb24(base[k][i])
						var dst := M.rgb24(vs[v][k][i])
						t.check(not seen.has(src) or seen[src] == dst, "%s/%s/%s: colour #%06x maps to two targets" % [biome, ch, vs[v].get("name", v), src])
						seen[src] = dst
						t.check(not fixed.has(src) or src == dst, "%s/%s/%s: fixed colour #%06x would be recoloured" % [biome, ch, vs[v].get("name", v), src])
		# a colour may belong to one channel only (else two channels fight over it), and never also to "fixed"
		var owner := {}
		for ch: String in M.CHANNELS:
			var vs: Array = r.get(ch, [])
			if vs.is_empty():
				continue
			for k: String in vs[0]:
				if k == "name":
					continue
				for c: Color in vs[0][k]:
					var key := M.rgb24(c)
					t.check(not owner.has(key) or owner[key] == ch, "%s: colour #%06x in channels %s and %s" % [biome, key, owner.get(key, ""), ch])
					t.check(not fixed.has(key), "%s: colour #%06x in channel %s and in fixed" % [biome, key, ch])
					owner[key] = ch

func test_mild_recolour_roundtrip(t) -> void:
	var s = _build()
	for biome: String in M.BIOMES:
		var names := _names(s, biome)
		if names.is_empty():
			continue
		var im: Image = s.images[names[0]]
		t.check(Px.digest(M.recolour(im, M.variant_map(biome, {}))) == Px.digest(im), "%s: variant 0 recolour changed pixels" % biome)
		for ch: String in M.CHANNELS:
			var m := M.variant_map(biome, {ch: M.variant_count(biome, ch) - 1})
			t.check(M.variant_count(biome, ch) < 2 or not m.is_empty(), "%s/%s: last variant maps no colours" % [biome, ch])

func test_mild_panels_valid(t) -> void:
	var B = Hub.build_set(["res://game/art/recipes/biomes_mild.gd"], false)
	var main = Art.get_set()
	for p: Dictionary in M.panels():
		var w := Hub.check(p, B, main)
		t.check(w.is_empty(), "panel %s: %s" % [p.get("id", "?"), "; ".join(w)])

## BIOMES_CONTRACT.md section 8: grounds(b) rows point at real grounds, variants(b) matches the ramp table,
## build_variant(pal 0) is build()'s pixels exactly and the max pal recolours something.
func test_mild_contract_interface(t) -> void:
	var s = _build()
	for b: int in M.IDS:
		var k: String = M.IDS[b]
		t.check(M.key(b) == k, "key(%d) != %s" % [b, k])
		var gr: Dictionary = M.grounds(b)
		t.check(not gr.is_empty(), "%s grounds(): no rows (want one per restyled Biomes.Kind)" % k)
		for kind in gr:
			var row: Array = gr[kind]
			t.check(int(kind) >= 0 and int(kind) <= 7, "%s grounds: kind %s out of Biomes.Kind" % [k, kind])
			t.check(row.size() == 5 and row[4] is Color, "%s grounds[%s]: want [layer, prio, spread, wobble, Color]" % [k, kind])
			if row.size() > 0:
				t.check(s.ground_layer(String(row[0])) >= 0, "%s grounds[%s]: no ground '%s'" % [k, kind, row[0]])
				t.check(M.owns(k, String(row[0])), "%s grounds[%s]: '%s' is not a %s_* layer" % [k, kind, row[0], k])
		var v: Dictionary = M.variants(b)
		for ch: String in M.CHANNELS:
			t.check(int(v.get(ch, -1)) == M.variant_count(k, ch), "%s variants()[%s] != ramp table" % [k, ch])
		var a = ArtSet.new()
		M.build_variant(a, SEED, b, 0)
		var names := _names(s, k)
		t.check(_names(a, k) == names, "%s build_variant(0): name set differs from build()" % k)
		for n: String in names:
			if a.images.has(n) and Px.digest(a.images[n]) != Px.digest(s.images[n]):
				t.check(false, "%s build_variant(0): %s differs from build()" % [k, n])
				break
		for i in _grounds(s, k):
			var li: int = a.ground_layer(s.ground_names[i])
			if li < 0 or Px.digest(a.ground_images[li]) != Px.digest(s.ground_images[i]):
				t.check(false, "%s build_variant(0): ground layer %s differs from build()" % [k, s.ground_names[i]])
				break
		var hi := 0
		for ch: String in M.CHANNELS:
			hi |= (maxi(M.variant_count(k, ch), 1) - 1) << (2 * M.CHANNELS.find(ch))
		if hi == 0:
			continue
		var c = ArtSet.new()
		M.build_variant(c, SEED, b, hi)
		var changed := 0
		for n: String in names:
			if c.images.has(n) and Px.digest(c.images[n]) != Px.digest(s.images[n]):
				changed += 1
		t.check(changed > 0, "%s build_variant(pal %d) changed nothing" % [k, hi])

# --- Digest lock --------------------------------------------------------------------------------------

## The approved volcanic sample (base cd333a26, then drawn by biomes_glow.gd) at variant 0: md5 (Px.digest) of
## every "bio/volcanic/..." image, frame ("name#i"), shadow and "ground/volcanic_*" 32x32 swatch; "ground:<name>"
## = the 64x64 ground image. Production work grows around these; none may change a pixel. Regenerate only on
## Owen's say-so, via MILD_DIGESTS=<sha> bash tools/cloud_biomes_variants_mild.sh (cloudtest --fetch-depth 0).
const LOCK := {
	"bio/volcanic/basalt/0": "da6c1e1396f32bd8b1c74327b29e974c",
	"bio/volcanic/basalt/0.shadow": "939c4acc938f0c704bd42f001077c933",
	"bio/volcanic/basalt/1": "a802e32fc52ac9d195d0bd71f68ebf73",
	"bio/volcanic/basalt/1.shadow": "9f3c9bdf0ec19df5db6f5b690dfab79b",
	"bio/volcanic/charred_tree/0": "d09bff5757f5db1117c7e044632dd28b",
	"bio/volcanic/charred_tree/0.shadow": "2e60bcf64e7415f59c6d070951ee78f5",
	"bio/volcanic/charred_tree/1": "ef1f4ce40611366fa014d81223655e57",
	"bio/volcanic/charred_tree/1.shadow": "2e60bcf64e7415f59c6d070951ee78f5",
	"bio/volcanic/crack/0": "cd3b9c0a40d144fd50137bda25069d1d",
	"bio/volcanic/crack/1": "1f92939fb043b80d0611a32fd6379393",
	"bio/volcanic/fire_lily/0": "138627b992a6e4285118af2d3e1f405c",
	"bio/volcanic/fire_lily/1": "943815bd1abee1427b9654c35c82c2ba",
	"bio/volcanic/obsidian": "6216717b931a0e4bc36681c4df2e55b7",
	"bio/volcanic/obsidian.shadow": "2e60bcf64e7415f59c6d070951ee78f5",
	"bio/volcanic/salamander#0": "c99cd4245a53e49e43f90c979ea22e6e",
	"bio/volcanic/salamander#1": "78e52251fc4086793da9189844fdb1ea",
	"bio/volcanic/salamander#2": "a96e10f331ab5ad676aef15be2ba849d",
	"bio/volcanic/salamander#3": "78e52251fc4086793da9189844fdb1ea",
	"bio/volcanic/salamander.shadow": "c399b08b5ece980ee99b7d94ff1659f3",
	"bio/volcanic/smoke/0": "59dee42bdbbbfd355a0d84a923bc54eb",
	"bio/volcanic/smoke/1": "9e94c1685ecb93a575f5970008e417b7",
	"bio/volcanic/smoke/2": "85476088658f345b72cffc40dca85834",
	"bio/volcanic/sulfur": "daebc49b83a568f44cc41d86723b9a54",
	"bio/volcanic/sulfur.shadow": "d843f68bbfa90a58bbfe20947888b81f",
	"bio/volcanic/tuft/0": "f4173b18e36445095241b72a1796b9da",
	"bio/volcanic/tuft/1": "3690c69acf22185713c164ab6edac3ee",
	"bio/volcanic/vent": "5628d2ddfb9c8d10ee02370fa2fed388",
	"bio/volcanic/vent.shadow": "0cb2d15b7c1fe227b494e16489a9279e",
	"ground/volcanic_ash": "2b9eb22ae0ea75bf4133b4c3d0d3a9e8",
	"ground/volcanic_basalt": "7a79476a1993c040a76a59f2258c7300",
	"ground/volcanic_cliff": "b9eb35bd4ad17dd91f582dd5d123069d",
	"ground/volcanic_crag": "986dd04ca445bc0693b5afb58e3a7a0e",
	"ground/volcanic_lava": "6ce671401335bbc4011079053fae0286",
	"ground/volcanic_scorch": "7e187dde56802d16e49434d531d6926c",
	"ground:volcanic_ash": "084c6d30caf235775b4711d49036a887",
	"ground:volcanic_basalt": "23ee0d89905e8a6a5f28d1377f1c5709",
	"ground:volcanic_cliff": "8872710ebf8f3f4a0a8d1fbdc126069a",
	"ground:volcanic_crag": "23d01bf60b122578d438cfe8909bc163",
	"ground:volcanic_lava": "97451cdb461e58f36eca06b6abdb09e4",
	"ground:volcanic_scorch": "45285e2a33f4b78970f72c91d8280a5e",
}
const LOCK_SIZE := 40

func test_mild_digest_lock(t) -> void:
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
	t.check(LOCK.size() == LOCK_SIZE, "lock holds the %d volcanic sample images" % LOCK_SIZE)
	t.check(missing.is_empty(), "approved volcanic sample images missing: %s" % [missing.slice(0, 8)])
	t.check(changed.is_empty(), "approved volcanic sample images changed pixels: %s" % [changed.slice(0, 8)])
