extends RefCounted
## Cold start biomes art (game/art/recipes/biomes_cold.gd: taiga, tundra, highlands, steppe). Auto-discovered by
## tests/run_tests.gd. Builds the recipe file alone (no atlas pack), so it stays well under a second per build.
## Checks: Px.digest stability, sizes, production targets per biome, sim names (grazer, predator, crop, storm),
## every pixel from the biome's ramps, the curated ramp variants, and the approved tundra sample's digest lock.
const W = preload("res://game/art/recipes/biomes_cold.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Hub = preload("res://game/art/recipes/biomes_sample.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const SEED := 20261205 + 4242
const MAX_SPRITE := 192            # px, either side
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

func test_cold_art_deterministic(t) -> void:
	var a = _build()
	var b = _build()
	var na: Array = a.images.keys()
	na.sort()
	var nb: Array = b.images.keys()
	nb.sort()
	t.check(na == nb, "cold art: sprite name sets differ between builds")
	var bad: Array = []
	for n: String in na:
		if b.images.has(n) and Px.digest(a.images[n]) != Px.digest(b.images[n]):
			bad.append(n)
	for i in a.ground_images.size():
		if Px.digest(a.ground_images[i]) != Px.digest(b.ground_images[i]):
			bad.append("ground layer " + a.ground_names[i])
	t.check(bad.is_empty(), "cold art: same seed drew different pixels: %s" % ", ".join(bad.slice(0, 8)))
	t.check(a.anims.keys() == b.anims.keys(), "cold art: anim sets differ between builds")

func test_cold_art_sizes(t) -> void:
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

func test_cold_taiga_targets(t) -> void:
	_targets(t, _build(), "taiga", ["spruce", "larch", "birch", "potato/3", "iron", "coal", "elk/walk", "wolf/walk", "taiga/snow"])

func test_cold_tundra_targets(t) -> void:
	_targets(t, _build(), "tundra", ["pine", "cloudberry", "willow", "potato/3", "iron", "coal", "caribou/walk", "wolf/walk", "tundra/blizzard"])

func test_cold_highlands_targets(t) -> void:
	_targets(t, _build(), "highlands", ["heather", "juniper", "krummholz", "potato/3", "iron", "coal", "goat/walk", "snow_leopard/walk", "highlands/wind"])

func test_cold_steppe_targets(t) -> void:
	_targets(t, _build(), "steppe", ["feather", "poplar", "barley/3", "iron", "coal", "horse/walk", "wolf/walk", "steppe/wind"])

## The art speaks the sim's names (sim/biomes/biome_defs.gd): IDS[b] == Biomes.key(b), and per biome the grazer and
## predator have idle + walk anims, the first crop has stages, and the storm key has an ambient. The sim's generic
## "stalker" predator is drawn as the highlands snow leopard.
func test_cold_sim_names(t) -> void:
	var s = _build()
	for b: int in W.IDS:
		var k: String = W.IDS[b]
		t.check(k == Biomes.key(b), "IDS[%d] = %s but Biomes.key = %s" % [b, k, Biomes.key(b)])
		var pred: String = Biomes.PREDATOR[b]
		if pred == "stalker":
			pred = "snow_leopard"
		for animal: String in [Biomes.GRAZER[b], pred]:
			for mode: String in ["idle", "walk"]:
				var an := "bio/%s/%s/%s" % [k, animal, mode]
				t.check(s.anims.has(an), "%s: no anim %s" % [k, an])
		var crop: String = Biomes.CROP[b][0][0]
		for st in 4:
			var cn := "bio/%s/%s/%d" % [k, crop, st]
			t.check(s.images.has(cn), "%s: no crop stage %s" % [k, cn])
		var storm: String = Biomes.STORM[b]
		var hit := false
		for n: String in s.images:
			if n.begins_with("bio/%s/%s" % [k, storm]):
				hit = true
				break
		t.check(hit, "%s: no ambient named bio/%s/%s*" % [k, k, storm])

func test_cold_art_palette_only(t) -> void:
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

func test_cold_variants_curated(t) -> void:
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

func test_cold_recolour_roundtrip(t) -> void:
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

func test_cold_panels_valid(t) -> void:
	var B = Hub.build_set(["res://game/art/recipes/biomes_cold.gd"], false)
	var main = Art.get_set()
	for p: Dictionary in W.panels():
		var w := Hub.check(p, B, main)
		t.check(w.is_empty(), "panel %s: %s" % [p.get("id", "?"), "; ".join(w)])

## BIOMES_CONTRACT.md section 8: grounds(b) rows point at real grounds, variants(b) matches the ramp table,
## build_variant(pal 0) is build()'s pixels exactly and a non-zero pal recolours inside the biome's palette.
func test_cold_contract_interface(t) -> void:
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

## The approved sample (cd333a26: the tundra sample, Owen-approved) at variant 0: md5 (Px.digest) of every
## tundra image, frame ("name#i"), shadow and 32x32 ground swatch; "ground:<name>" = the 64x64 ground image.
## Production work grows around these; none may change a pixel. Regenerate only on Owen's say-so, via
## COLD_DIGESTS=<sha> bash tools/cloud_biomes_variants_cold.sh (cloudtest --fetch-depth 0).
const LOCK := {
	"bio/tundra/boulder0": "4ffe9b7538dcd530067e4cf3bea3dc45",
	"bio/tundra/boulder0.shadow": "c7d1233cbfe1ab3796c61fca33a4130a",
	"bio/tundra/boulder1": "ff9553f864fe5da1ab0d7e3375c1b993",
	"bio/tundra/boulder1.shadow": "264d21b10cab1fa277f7c5be92f6765b",
	"bio/tundra/caribou_graze": "1cdd845806407e39129c0906e22ed3cf",
	"bio/tundra/caribou_stand": "007a3f7f7ab5f2e8ab2fb058adb61a5a",
	"bio/tundra/cloudberry": "92152f65d2bb4ba558470ff0fbdf5dab",
	"bio/tundra/cloudberry.shadow": "6ab72ea534afacbf2278b633eaea5273",
	"bio/tundra/drift0": "039e9afe07ab6de5e4119cc2f1c9404e",
	"bio/tundra/drift1": "13fe3b8ff05de3cf49aeddc00949f018",
	"bio/tundra/drift2": "a2d28686f7244514d83546b1dc6e49ae",
	"bio/tundra/pine0": "d8fc5db02036f8d53a77f95df9655a42",
	"bio/tundra/pine0.shadow": "58876fc87a8681aad3dbada9fbd4295b",
	"bio/tundra/pine1": "44b1cc6d0077317469b0a90f940bd16d",
	"bio/tundra/pine1.shadow": "2563d39c26ccc2b52b5751eb779f791e",
	"bio/tundra/pine2": "156c86cced9cd2ad15e89e651adfae6d",
	"bio/tundra/pine2.shadow": "2e5b6f9a528b346ae0314eb56af63bb4",
	"bio/tundra/sedge0": "8e31e424830cfc73df752e2fbee425d1",
	"bio/tundra/sedge1": "7b462b002a7cc7e105281ffc7c859b7e",
	"bio/tundra/sedge2": "09e37017b75b9e2329885a3c31bda62e",
	"ground/tundra_highland": "82392fd05e6bf7c06ae4263514dd1af5",
	"ground/tundra_moss": "5c4f159edde955411f09cf51c9199797",
	"ground/tundra_snow": "6f6b03daebcef353bc84cd9978512903",
	"ground:tundra_highland": "491165aae031404946169786b4b82ec0",
	"ground:tundra_moss": "6eeca0ce3cbfcc2c4bd5f0014bad51f9",
	"ground:tundra_snow": "baa3dcb41d2b6146c85024ce0d056127",
}
const LOCK_N := 26

func test_cold_digest_lock(t) -> void:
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
	t.check(LOCK.size() == LOCK_N, "lock holds the %d sample images" % LOCK_N)
	t.check(missing.is_empty(), "approved sample images missing: %s" % [missing.slice(0, 8)])
	t.check(changed.is_empty(), "approved sample images changed pixels: %s" % [changed.slice(0, 8)])
