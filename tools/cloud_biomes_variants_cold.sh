#!/usr/bin/env bash
# Lane bio-art-cold, one cloud run (cloudtest, Linux + xvfb + llvmpipe): the cold start biomes' proof sheets
# (tools/biomes_variants_cold.gd: regions at 2x/1x beside temperate, every curated variant in the real shader,
# the whole panel at 1x, grounds tiled at 1x and 2x, every sprite and animation frame, variant sprite rows)
# into shots/cold/.
# Optional: COLD_ONLY=tundra (or taiga, highlands, steppe; comma list) renders just those biomes.
# cloudtest --committed --display --timeout 20 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_biomes_variants_cold.sh"
# Digest mode: COLD_DIGESTS=<sha> (needs --fetch-depth 0) builds biomes_cold.gd at <sha> and at HEAD (the test's
# ArtSet + W.build(s, ART_SEED + 4242)), writes shots/cold/digests_{base,head}.txt ("name md5" per image, frame,
# shadow and 32x32 ground swatch; "ground:<name>" = the 64x64 ground) and prints every base name that is missing
# or changed at HEAD. Renders no shots.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/cold
if [ -n "${COLD_DIGESTS:-}" ]; then
	cat > _cold_digests.gd <<'GD'
extends SceneTree

func _init() -> void:
	var W = load("res://game/art/recipes/biomes_cold.gd")
	var Px = load("res://game/art/px.gd")
	var s = load("res://game/art/art_set.gd").new()
	W.build(s, 20261205 + 4242)
	var mine := ["bio/taiga/", "bio/tundra/", "bio/highlands/", "bio/steppe/", "ground/taiga_", "ground/tundra_", "ground/highlands_", "ground/steppe_"]
	var out: Array = []
	for n: String in s.images:
		for m: String in mine:
			if n.begins_with(m):
				out.append("%s %s" % [n, Px.digest(s.images[n])])
				break
	for i in s.ground_names.size():
		var g: String = s.ground_names[i]
		if g.begins_with("taiga_") or g.begins_with("tundra_") or g.begins_with("highlands_") or g.begins_with("steppe_"):
			out.append("ground:%s %s" % [g, Px.digest(s.ground_images[i])])
	out.sort()
	var f := FileAccess.open(OS.get_cmdline_user_args()[0], FileAccess.WRITE)
	for l: String in out:
		f.store_line(l)
	f.close()
	print("COLD DIGESTS wrote %d" % out.size())
	quit()
GD
	git worktree add --detach /tmp/coldbase "$COLD_DIGESTS" >/dev/null 2>&1 || { echo "COLD DIGESTS cannot check out $COLD_DIGESTS"; exit 1; }
	cp _cold_digests.gd /tmp/coldbase/
	OUT=$PWD/shots/cold
	(cd /tmp/coldbase && $G --headless --path . --import >/dev/null 2>&1; $G --headless --path . -s _cold_digests.gd -- "$OUT/digests_base.txt" 2>&1 | grep -E "COLD|SCRIPT ERROR")
	$G --headless --path . --import >/dev/null 2>&1
	$G --headless --path . -s _cold_digests.gd -- "$OUT/digests_head.txt" 2>&1 | grep -E "COLD|SCRIPT ERROR"
	rm -f _cold_digests.gd
	awk 'NR==FNR { h[$1] = $2; nh++; next }
		{ nb++; if (!($1 in h)) { nm++; print "COLD DIGEST missing " $1 } else if (h[$1] != $2) { nc++; print "COLD DIGEST changed " $1 } else ns++ }
		END { printf "COLD DIGESTS base %d head %d identical %d changed %d missing %d\n", nb, nh, ns, nc, nm }' \
		"$OUT/digests_head.txt" "$OUT/digests_base.txt"
	exit 0
fi
$G --headless --path . --import >/dev/null 2>&1
ONLY=""
if [ -n "${COLD_ONLY:-}" ]; then ONLY="--only=$COLD_ONLY"; fi
$G --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/biomes_variants_cold.gd --no-title -- --out=shots/cold $ONLY 2>&1 | grep -E "COLD|SCRIPT ERROR" | head -120
