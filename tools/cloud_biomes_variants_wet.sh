#!/usr/bin/env bash
# Lane bio-art-wet, one cloud run (cloudtest, Linux + xvfb + llvmpipe): the wet start biomes' proof sheets
# (tools/biomes_variants_wet.gd: regions at 2x/1x beside temperate, every curated variant in the real shader,
# the whole panel at 1x, grounds tiled at 1x and 2x, every sprite and animation frame, variant sprite rows)
# into shots/wet/.
# Optional: WET_ONLY=jungle (or swamp, bamboo; comma list) renders just those biomes.
# cloudtest --committed --display --timeout 20 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_biomes_variants_wet.sh"
# Digest mode: WET_DIGESTS=<sha> (needs --fetch-depth 0) builds biomes_wet.gd at <sha> and at HEAD (the test's
# ArtSet + W.build(s, ART_SEED + 4242)), writes shots/wet/digests_{base,head}.txt ("name md5" per image, frame,
# shadow and 32x32 ground swatch; "ground:<name>" = the 64x64 ground) and prints every base name that is missing
# or changed at HEAD. Renders no shots.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/wet
if [ -n "${WET_DIGESTS:-}" ]; then
	cat > _wet_digests.gd <<'GD'
extends SceneTree

func _init() -> void:
	var W = load("res://game/art/recipes/biomes_wet.gd")
	var Px = load("res://game/art/px.gd")
	var s = load("res://game/art/art_set.gd").new()
	W.build(s, 20261205 + 4242)
	var mine := ["bio/jungle/", "bio/swamp/", "bio/bamboo/", "ground/jungle_", "ground/swamp_", "ground/bamboo_"]
	var out: Array = []
	for n: String in s.images:
		for m: String in mine:
			if n.begins_with(m):
				out.append("%s %s" % [n, Px.digest(s.images[n])])
				break
	for i in s.ground_names.size():
		var g: String = s.ground_names[i]
		if g.begins_with("jungle_") or g.begins_with("swamp_") or g.begins_with("bamboo_"):
			out.append("ground:%s %s" % [g, Px.digest(s.ground_images[i])])
	out.sort()
	var f := FileAccess.open(OS.get_cmdline_user_args()[0], FileAccess.WRITE)
	for l: String in out:
		f.store_line(l)
	f.close()
	print("WET DIGESTS wrote %d" % out.size())
	quit()
GD
	git worktree add --detach /tmp/wetbase "$WET_DIGESTS" >/dev/null 2>&1 || { echo "WET DIGESTS cannot check out $WET_DIGESTS"; exit 1; }
	cp _wet_digests.gd /tmp/wetbase/
	OUT=$PWD/shots/wet
	(cd /tmp/wetbase && $G --headless --path . --import >/dev/null 2>&1; $G --headless --path . -s _wet_digests.gd -- "$OUT/digests_base.txt" 2>&1 | grep -E "WET|SCRIPT ERROR")
	$G --headless --path . --import >/dev/null 2>&1
	$G --headless --path . -s _wet_digests.gd -- "$OUT/digests_head.txt" 2>&1 | grep -E "WET|SCRIPT ERROR"
	rm -f _wet_digests.gd
	awk 'NR==FNR { h[$1] = $2; nh++; next }
		{ nb++; if (!($1 in h)) { nm++; print "WET DIGEST missing " $1 } else if (h[$1] != $2) { nc++; print "WET DIGEST changed " $1 } else ns++ }
		END { printf "WET DIGESTS base %d head %d identical %d changed %d missing %d\n", nb, nh, ns, nc, nm }' \
		"$OUT/digests_head.txt" "$OUT/digests_base.txt"
	exit 0
fi
$G --headless --path . --import >/dev/null 2>&1
ONLY=""
if [ -n "${WET_ONLY:-}" ]; then ONLY="--only=$WET_ONLY"; fi
$G --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/biomes_variants_wet.gd --no-title -- --out=shots/wet $ONLY 2>&1 | grep -E "WET|SCRIPT ERROR" | head -120
