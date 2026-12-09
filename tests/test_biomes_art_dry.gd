extends RefCounted
## Lane bio-art-dry: the dry start biomes of game/art/recipes/biomes_dry.gd (savanna, desert, badlands).

const D = preload("res://game/art/recipes/biomes_dry.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")

const SEED := 4242

func _set(pick: Dictionary = {}):
	var s = ArtSet.new()
	D.build(s, Art.ART_SEED + SEED, pick)
	return s

func test_dry_builds_and_is_stable(t) -> void:
	var a = _set()
	var b = _set()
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
