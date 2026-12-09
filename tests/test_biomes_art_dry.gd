extends RefCounted
## Lane bio-art-dry: the dry start biomes of game/art/recipes/biomes_dry.gd (savanna, desert, badlands).
## The contract (DRY-LANES-SPEC): build / panels / grounds / variants / build_variant, the foliage / ground /
## water / fixed channels, palette purity, sizes, the required names, and a digest lock on the approved sample
## images. A biome whose <KEY>_GROUNDS is missing or empty is "not migrated": the channel-name, count and
## required-name checks skip it; purity, disjointness, sizes and the digest lock always apply.

const D = preload("res://game/art/recipes/biomes_dry.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const P = preload("res://game/art/palette.gd")

const SEED := 4242

## The ff87d8e sample images (variant 0), under their spec names. "name#i" = anim frame i; "ground:<name>" = the
## 64x64 ground image (the "ground/<name>" entries are its 32x32 tile sprite).
const LOCK := {
	"bio/desert/cactus/0": "18d8fccd4b12e6d86c92014e05589e25",
	"bio/desert/cactus/0.shadow": "7fe80ec3cc15b911c324451512b7258e",
	"bio/desert/cactus/1": "6461547ff792ed8e832defeda09bbd52",
	"bio/desert/cactus/1.shadow": "7fe80ec3cc15b911c324451512b7258e",
	"bio/desert/cactus/2": "8b93d091c524041ce2f652404fc363ea",
	"bio/desert/cactus/2.shadow": "42f6759a5f432a0c283b8f72214f5221",
	"bio/desert/camel/graze#0": "721b09e22439795bccb7e605b87a8b0a",
	"bio/desert/camel/graze#1": "f4a2bc742f1d945f51ce69af326cbe5a",
	"bio/desert/camel/graze#2": "721b09e22439795bccb7e605b87a8b0a",
	"bio/desert/camel/graze#3": "540abcfd4006dd295dc27114ea9673e4",
	"bio/desert/camel/idle#0": "3e486292cb2a5674903e66f69f142cae",
	"bio/desert/camel/idle#1": "5033cac272978013ca4a1503ce889e3d",
	"bio/desert/camel/idle#2": "c4f3f85f702a2cee1d4b5bd5ddd63497",
	"bio/desert/camel/idle#3": "7e64e0dc7294dcd68f2f06a9a7fc40d5",
	"bio/desert/deposit/copper/0": "c5b89134fbe7d18a47beeb821cb45257",
	"bio/desert/deposit/copper/0.shadow": "990768494c7db0f48e629d7bf29ce9eb",
	"bio/desert/palm/0": "75e8da65aa17f75d8dc903890d75155d",
	"bio/desert/palm/0.shadow": "ed68bc65467ead000f447752c97c4d67",
	"bio/desert/palm/1": "11c1993d4fea69276b14039bb47f122b",
	"bio/desert/palm/1.shadow": "ed68bc65467ead000f447752c97c4d67",
	"bio/desert/scorpion/idle#0": "ab401e23c426b3f8ba11610e2676742b",
	"bio/desert/scorpion/idle#1": "e19731f80efff633d3e634eb0f11fb4f",
	"bio/savanna/acacia/0": "9475cfdd8961ddfff97f8048122f4be9",
	"bio/savanna/acacia/0.shadow": "0c81306be3d7624479d87e62b054eee4",
	"bio/savanna/acacia/1": "e33899c233488fcf51f01fa855e8f467",
	"bio/savanna/acacia/1.shadow": "12256eba43b652e3504a56325152c73c",
	"bio/savanna/fire#0": "77ce2f6d681c2cb5473b4f79968c587e",
	"bio/savanna/fire#1": "b27002e8a0b3805d81f85391636f27a9",
	"bio/savanna/fire#2": "97f231eeec7209375c50d83764cb8b25",
	"bio/savanna/fire#3": "3c8feef400618ec28f2a9777020894dd",
	"bio/savanna/deposit/iron/0": "f0986e17dbfec0586d732b2f12bea88d",
	"bio/savanna/deposit/iron/0.shadow": "990768494c7db0f48e629d7bf29ce9eb",
	"bio/savanna/termite": "d3cacbfab6dd5d472124ddc00409aa0d",
	"bio/savanna/termite.shadow": "709329417491e4f5a98ee1a3ee32e0b2",
	"bio/savanna/tuft/0": "b488c189f1c220d4d1382eed5e6d4e6d",
	"bio/savanna/tuft/1": "087e69d711f0006fc3b08b7cf6493ce8",
	"bio/savanna/tuft/2": "61d6a594a2c0bb4fe9fe915dbe897784",
	"bio/savanna/zebra/graze#0": "401b5133572b778c3a5af1cfc8ef26da",
	"bio/savanna/zebra/graze#1": "a3db39e0807477752d39f2e2a8436110",
	"bio/savanna/zebra/graze#2": "84807ed52ce69e43958a5a55993893eb",
	"bio/savanna/zebra/graze#3": "a3db39e0807477752d39f2e2a8436110",
	"bio/savanna/zebra/idle#0": "8bbcc5fc70daca255dddfb941438a054",
	"bio/savanna/zebra/idle#1": "8bbcc5fc70daca255dddfb941438a054",
	"bio/savanna/zebra/idle#2": "c742a72aad72dbf3f3eb38e8e5655f86",
	"bio/savanna/zebra/idle#3": "d4af3dc4bb4b9ffd26dd60a21fea8f93",
	"ground/desert_cliff": "5d90b2c677bcad3b5270c045ad043ad4",
	"ground/desert_dune": "27235cf24381234d61f4cdd7b142439d",
	"ground/desert_mesa": "2e227bf2ca1e52ec5704df150247b44d",
	"ground/desert_pan": "ee4fea5688b093bf0ca593ca2f7e64da",
	"ground/savanna_ash": "633ae98c0b9ead5ee57ee982330e9ab6",
	"ground/savanna_bed": "dc8fcec443877a7ffb5d6c5a1de45c6c",
	"ground/savanna_earth": "f8e3ceaea5ccabc62da3c1fbc279d297",
	"ground/savanna_grass": "6da91bcafaae21c5dadf516416923521",
	"ground:savanna_grass": "99c0806160d50df1ae160c5bc0fdd4d7",
	"ground:savanna_earth": "ce473d86c5afd2e87e635f61283f4062",
	"ground:savanna_bed": "d99d8ed6234bf14514ebef0339d6ca40",
	"ground:savanna_ash": "51967a98e82073944897c089405d20e9",
	"ground:desert_dune": "ed7435b586d11eb85edf2107d07dab71",
	"ground:desert_pan": "cb3761b369f4bd7d652e625c653f9b33",
	"ground:desert_mesa": "753124a41842046c523248eac582851a",
	"ground:desert_cliff": "8371bca8806afe3f2f4da8a7ea091ee3",
}

## Spec renames: new name prefix -> the sample's name (looked up when the new name isn't there yet).
const RENAMED := {
	"bio/savanna/deposit/iron/0": "bio/savanna/ironstone",
	"bio/desert/deposit/copper/0": "bio/desert/copper",
	"bio/desert/scorpion/idle": "bio/desert/scorpion",
}

## Required names once migrated (DRY-LANES-SPEC "Required names"). Sprites/anims are under "bio/<key>/".
const REQUIRED := {
	"savanna": {
		"grounds": ["savanna_grass", "savanna_earth", "savanna_bed", "savanna_ash", "savanna_rock",
			"savanna_coast", "savanna_water"],
		"kinds": [0, 1, 2, 3, 4],
		"names": ["acacia/0", "acacia/1", "tuft/0", "tuft/1", "tuft/2", "baobab/0", "baobab/1", "bush/berries",
			"bush/picked", "termite", "boulder/0", "boulder/1", "deposit/iron/0", "deposit/iron/1",
			"sorghum/young", "sorghum/ripe", "zebra/idle", "zebra/graze", "zebra/walk", "hyena/idle", "hyena/walk",
			"fire", "fireline"],
		"panel": true,
	},
	"desert": {
		"grounds": ["desert_dune", "desert_pan", "desert_mesa", "desert_cliff", "desert_oasis", "desert_reg",
			"desert_coast", "desert_water"],
		"kinds": [0, 1, 2, 3, 4, 5],
		"names": ["palm/0", "palm/1", "cactus/0", "cactus/1", "cactus/2", "shrub/0", "shrub/1", "boulder/0",
			"boulder/1", "deposit/copper/0", "deposit/copper/1", "deposit/iron/0", "date/young", "date/ripe",
			"camel/idle", "camel/graze", "camel/walk", "scorpion/idle", "scorpion/walk", "haze"],
		"panel": true,
	},
	"badlands": {
		"grounds": ["badlands_clay", "badlands_scrub", "badlands_talus", "badlands_coast", "badlands_water",
			"badlands_wash", "badlands_mesa", "badlands_cliff"],
		"kinds": [0, 1, 2, 3, 4, 5],
		"names": ["juniper/0", "juniper/1", "sage/0", "sage/1", "yucca/0", "yucca/1", "hoodoo/0", "hoodoo/1",
			"deposit/copper/0", "deposit/copper/1", "deposit/iron/0", "deposit/coal/0", "beans/young", "beans/ripe",
			"pronghorn/idle", "pronghorn/graze", "pronghorn/walk", "coyote/idle", "coyote/walk", "flood"],
		"panel": true,
	},
}

func _dry(pick: Dictionary = {}):
	var s = ArtSet.new()
	D.build(s, Art.ART_SEED + SEED, pick)
	return s

func _one(key: String, pal: int):
	var s = ArtSet.new()
	D.build_variant(s, Art.ART_SEED + SEED, D.id_of(key), pal)
	return s

func _migrated(key: String) -> bool:
	return not D.grounds(D.id_of(key)).is_empty()

## Does sprite / ground image `n` belong to biome `key`?
func _owns(key: String, n: String) -> bool:
	return n.begins_with("bio/%s/" % key) or n.begins_with("ground/%s_" % key)

func _k(c: Color) -> int:
	return Color(c.r, c.g, c.b, 1.0).to_rgba32()

func _hex(c: Color) -> String:
	return c.to_html(c.a < 1.0)

## {name: Image} of every sprite and ground image of `key` (ground images as "ground:<name>").
func _images_of(s, key: String) -> Dictionary:
	var out := {}
	for n: String in s.images:
		if _owns(key, n):
			out[n] = s.images[n]
	for i in s.ground_names.size():
		if (s.ground_names[i] as String).begins_with(key + "_"):
			out["ground:" + s.ground_names[i]] = s.ground_images[i]
	return out

## Every tone of every ramp named in a list of ramp names, as rgba32 keys.
func _tones(names: Array) -> Dictionary:
	var out := {}
	for r: String in names:
		for c: Color in D.ramp(r):
			out[_k(c)] = r
	return out

## Every colour the variants of `key` can swap in.
func _variant_tones(key: String) -> Dictionary:
	var out := {}
	var vs: Dictionary = D.variant_table()[key]
	for ch: String in vs:
		for v: Dictionary in vs[ch]:
			for r: String in v:
				if r.begins_with("_"):
					continue
				for c: Color in (v[r] if v[r] is Array else [v[r]]):
					out[_k(c)] = true
	return out

## Image `n` of set `s` by spec name, falling back to the sample's pre-rename name.
func _locked(s, n: String) -> Image:
	if n.begins_with("ground:"):
		var i: int = s.ground_layer(n.substr(7))
		return s.ground_images[i] if i >= 0 else null
	if s.images.has(n):
		return s.images[n]
	for nu: String in RENAMED:
		if n.begins_with(nu) and (n.length() == nu.length() or n[nu.length()] in ["#", "."]):
			var old: String = RENAMED[nu] + n.substr(nu.length())
			return s.images.get(old)
	return null

# --- Determinism and identity ----------------------------------------------------------------------

func test_dry_builds_and_is_stable(t) -> void:
	var a = _dry()
	var b = _dry()
	t.check(a.images.size() > 0, "the dry biomes add sprites")
	var bad: Array = []
	for n: String in a.images:
		if not b.images.has(n) or Px.digest(a.images[n]) != Px.digest(b.images[n]):
			bad.append(n)
	t.check(bad.is_empty(), "same seed, same pixels; differ: %s" % [bad.slice(0, 6)])

func test_dry_variant_zero_is_identity(t) -> void:
	for b: String in D.BIOMES:
		t.check(D.variant_map(b, {}).is_empty(), "%s: no pick, no swap" % b)
		var zero := {}
		for ch: String in D.CHANNEL_NAMES:
			zero[ch] = 0
		t.check(D.variant_map(b, {b: zero}).is_empty(), "%s: all-zero pick, no swap" % b)
	var base = _dry()
	for key: String in D.BIOMES:
		var one = _one(key, 0)
		for n: String in one.images:
			t.check(base.images.has(n) and Px.digest(one.images[n]) == Px.digest(base.images[n]),
				"%s: build_variant(pal 0) %s == build()" % [key, n])

func test_dry_digest_lock(t) -> void:
	var s = _dry()
	var missing: Array = []
	var changed: Array = []
	for n: String in LOCK:
		var im := _locked(s, n)
		if im == null:
			missing.append(n)
		elif Px.digest(im) != LOCK[n]:
			changed.append(n)
	t.check(missing.is_empty(), "approved sample images missing: %s" % [missing.slice(0, 8)])
	t.check(changed.is_empty(), "approved sample images changed pixels: %s" % [changed.slice(0, 8)])

# --- Contract shape ----------------------------------------------------------------------------------

func test_dry_contract_shape(t) -> void:
	var fns := {}
	for m: Dictionary in (load(D.PATH) as GDScript).get_script_method_list():
		fns[m["name"]] = true
	for f: String in ["build", "panels", "grounds", "variants", "build_variant"]:
		t.check(fns.has(f), "biomes_dry has %s()" % f)
	t.check(D.key_of(0) == "" and D.grounds(0).is_empty(), "a non-dry id is no dry biome")
	for key: String in D.BIOMES:
		var b := D.id_of(key)
		t.check(b >= 0 and D.key_of(b) == key, "%s: id round-trips" % key)
		var n := D.variants(b)
		t.check(n.keys().size() == D.PAL_CHANNELS.size(), "%s: variants() gives the pal channels" % key)
		if not _migrated(key):
			continue
		t.check(D.channels()[key].keys().size() == D.CHANNEL_NAMES.size(), "%s: channels are exactly %s" % [key, D.CHANNEL_NAMES])
		for ch: String in D.CHANNEL_NAMES:
			t.check(D.channels()[key].has(ch), "%s: channel %s" % [key, ch])
			t.check(D.variant_table()[key].has(ch), "%s: variants for %s" % [key, ch])
		t.check(D.variant_table()[key].keys().size() == D.CHANNEL_NAMES.size(), "%s: no extra variant channels" % key)
		t.check(D.variant_table()[key].get("fixed", []) == [{}], "%s: fixed has only variant 0" % key)
		for ch: String in D.PAL_CHANNELS:
			t.check(int(n[ch]) >= 3 and int(n[ch]) <= 4, "%s: %s has 3-4 looks (has %d)" % [key, ch, n[ch]])
		var g := D.grounds(b)
		var s = _dry()
		for kind: int in g:
			var e = g[kind]
			t.check(e is Array and e.size() == 5 and e[0] is String and e[4] is Color,
				"%s: GROUNDS[%d] = [layer, priority, spread, wobble, edge Color]" % [key, kind])
			if e is Array and e.size() > 0 and e[0] is String:
				t.check(s.ground_layer(e[0]) >= 0 and (e[0] as String).begins_with(key + "_"),
					"%s: GROUNDS[%d] layer %s is one of its grounds" % [key, kind, e[0]])

func test_dry_build_variant_is_a_recolor(t) -> void:
	for key: String in D.BIOMES:
		var b := D.id_of(key)
		var n := D.variants(b)
		var base = _one(key, 0)
		for ci in D.PAL_CHANNELS.size():
			var ch: String = D.PAL_CHANNELS[ci]
			for i in range(1, int(n[ch])):
				var v = _one(key, i << (2 * ci))
				var m := D.variant_map(key, {key: {ch: i}})
				t.check(not m.is_empty(), "%s %s/%d swaps something" % [key, ch, i])
				var bad: Array = []
				for nm: String in base.images:
					if not v.images.has(nm) or Px.digest(v.images[nm]) != Px.digest(D.recolor(base.images[nm], m)):
						bad.append(nm)
				for gi in base.ground_names.size():
					var gn: String = base.ground_names[gi]
					var vi: int = v.ground_layer(gn)
					if vi < 0 or Px.digest(v.ground_images[vi]) != Px.digest(D.recolor(base.ground_images[gi], m)):
						bad.append("ground:" + gn)
				t.check(bad.is_empty(), "%s %s/%d == recolor(base); differ: %s" % [key, ch, i, bad.slice(0, 6)])

func test_dry_pick_touches_only_its_biome(t) -> void:
	var base = _dry()
	for key: String in D.BIOMES:
		var n := D.variants(D.id_of(key))
		var want := {}
		for ch: String in D.PAL_CHANNELS:
			want[ch] = int(n[ch]) - 1
		var s = _dry({key: want})
		var bad: Array = []
		for nm: String in base.images:
			if not _owns(key, nm) and (not s.images.has(nm) or Px.digest(s.images[nm]) != Px.digest(base.images[nm])):
				bad.append(nm)
		t.check(bad.is_empty(), "a %s pick leaves other biomes alone; changed: %s" % [key, bad.slice(0, 6)])

# --- Channels and variants -------------------------------------------------------------------------

func test_dry_channels_are_disjoint(t) -> void:
	for key: String in D.BIOMES:
		var chs: Dictionary = D.channels()[key]
		var seen_ramp := {}
		var seen_tone := {}
		for ch: String in chs:
			for r: String in chs[ch]:
				t.check(not D.ramp(r).is_empty(), "%s: channel %s names ramp %s, which is a const" % [key, ch, r])
				t.check(not seen_ramp.has(r), "%s: ramp %s sits in %s and %s" % [key, r, seen_ramp.get(r, ""), ch])
				seen_ramp[r] = ch
				for c: Color in D.ramp(r):
					var k := _k(c)
					t.check(seen_tone.get(k, ch) == ch, "%s: tone %s (%s) in channels %s and %s" % [key, _hex(c), r, seen_tone.get(k, ""), ch])
					seen_tone[k] = ch
		for c: Color in D.shared_colours(key):
			t.check(not seen_tone.has(_k(c)), "%s: shared tone %s is also in channel %s" % [key, _hex(c), seen_tone.get(_k(c), "")])

func test_dry_variant_tones_fit(t) -> void:
	for key: String in D.BIOMES:
		var chs: Dictionary = D.channels()[key]
		var vs: Dictionary = D.variant_table()[key]
		for ch: String in vs:
			var list: Array = vs[ch]
			t.check(not list.is_empty() and list[0] == {}, "%s: %s variant 0 is {}" % [key, ch])
			for i in range(1, list.size()):
				var v: Dictionary = list[i]
				t.check(v.get("_name", "") is String and v.get("_name", "") != "", "%s: %s/%d has a _name" % [key, ch, i])
				var to := {}
				for r: String in v:
					if r.begins_with("_"):
						continue
					t.check(chs.get(ch, []).has(r), "%s: %s/%d swaps %s, a ramp of that channel" % [key, ch, i, r])
					var a := D.ramp(r)
					var rep: Array = v[r] if v[r] is Array else [v[r]]
					t.check(rep.size() == a.size(), "%s: %s/%d %s has %d tones, ramp has %d" % [key, ch, i, r, rep.size(), a.size()])
					for k in mini(a.size(), rep.size()):
						var src := _k(a[k])
						t.check(not to.has(src) or to[src] == rep[k],
							"%s: %s/%d tone %s gets two replacements (%s)" % [key, ch, i, _hex(a[k]), r])
						to[src] = rep[k]
				# ramps sharing a tone with a swapped ramp must be swapped with it
				for r: String in chs.get(ch, []):
					if v.has(r):
						continue
					for c: Color in D.ramp(r):
						t.check(not to.has(_k(c)), "%s: %s/%d swaps tone %s, which %s shares but isn't swapped" % [key, ch, i, _hex(c), r])

# --- Pixels and sizes ------------------------------------------------------------------------------

func test_dry_palette_purity(t) -> void:
	var s = _dry()
	for key: String in D.BIOMES:
		var ok := {}
		for ch: String in D.channels()[key]:
			ok.merge(_tones(D.channels()[key][ch]))
		ok.merge(_variant_tones(key))
		for c: Color in D.shared_colours(key):
			ok[_k(c)] = true
		var bad: Array = []
		var ims := _images_of(s, key)
		for nm: String in ims:
			var im: Image = ims[nm]
			var shadow := nm.ends_with(".shadow")
			var hit := ""
			for y in im.get_height():
				for x in im.get_width():
					var c := im.get_pixel(x, y)
					if shadow:
						if c.a8 > 0 and (absi(c.r8 - P.SHADOW.r8) > 2 or absi(c.g8 - P.SHADOW.g8) > 2 or absi(c.b8 - P.SHADOW.b8) > 2):
							hit = "%s at %d,%d" % [_hex(c), x, y]
					elif c.a8 == 255 and not ok.has(_k(c)):
						hit = "%s at %d,%d" % [_hex(c), x, y]
					if hit != "":
						break
				if hit != "":
					break
			if hit != "":
				bad.append("%s %s" % [nm, hit])
		t.check(bad.is_empty(), "%s: off-palette pixels (%d images): %s" % [key, bad.size(), bad.slice(0, 6)])

func test_dry_sizes(t) -> void:
	var s = _dry()
	for i in s.ground_names.size():
		var gn: String = s.ground_names[i]
		var im: Image = s.ground_images[i]
		t.check(im.get_width() == 64 and im.get_height() == 64, "ground %s is 64x64 (is %dx%d)" % [gn, im.get_width(), im.get_height()])
	for nm: String in s.images:
		if nm.begins_with("bio/") and (nm.ends_with("/young") or nm.ends_with("/ripe")):
			t.check((s.images[nm] as Image).get_width() == 32, "crop %s is 32 wide" % nm)
	for an: String in s.anims:
		if an.begins_with("bio/") and an.ends_with("/walk"):
			t.check((s.anims[an]["frames"] as Array).size() == 6, "walk %s has 6 frames" % an)

func test_dry_required_names(t) -> void:
	var s = _dry()
	var ids := {}
	for p: Dictionary in D.panels():
		ids[p.get("id", "")] = true
	for key: String in D.BIOMES:
		if not _migrated(key):
			continue
		var req: Dictionary = REQUIRED[key]
		var g := D.grounds(D.id_of(key))
		for kind: int in req["kinds"]:
			t.check(g.has(kind), "%s: GROUNDS has kind %d" % [key, kind])
		var miss: Array = []
		for gn: String in req["grounds"]:
			if s.ground_layer(gn) < 0:
				miss.append(gn)
		for nm: String in req["names"]:
			if not s.has("bio/%s/%s" % [key, nm]):
				miss.append(nm)
		t.check(miss.is_empty(), "%s: required names missing: %s" % [key, miss])
		t.check(not req["panel"] or ids.has(key), "%s: panels() has its panel" % key)
