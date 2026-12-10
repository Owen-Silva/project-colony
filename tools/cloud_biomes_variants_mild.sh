#!/usr/bin/env bash
# Lane bio-art-mild, one cloud run (cloudtest, Linux + xvfb + llvmpipe): the mild start biomes' proof sheets
# (tools/biomes_variants_mild.gd: regions at 2x/1x beside temperate, every curated variant in the real shader,
# the whole panel at 1x, grounds tiled at 1x and 2x, every sprite and animation frame, variant sprite rows)
# into shots/mild/.
# Optional: MILD_ONLY=volcanic (or autumn, blossom; comma list) renders just those biomes.
# Pass check: exits 1 unless the log ends with "MILD VARIANTS shots: N, errors: 0" (N > 0); prints "MILD VARIANTS OK"
# or "MILD VARIANTS BAD". Full log: shots/mild/mildshots.log.
# cloudtest --committed --display --timeout 20 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_biomes_variants_mild.sh"
# Digest mode: MILD_DIGESTS=<sha> (needs --fetch-depth 0) builds the biome sample set at <sha> and at HEAD
# (biomes_sample.gd build_set(): every FILES recipe at ART_SEED + 4242, so a base without biomes_mild.gd works), writes shots/mild/digests_{base,head}.txt ("name md5" per image, frame,
# shadow and 32x32 ground swatch; "ground:<name>" = the 64x64 ground) and prints every base name that is missing
# or changed at HEAD. Renders no shots.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/mild
if [ -n "${MILD_DIGESTS:-}" ]; then
	cat > _mild_digests.gd <<'GD'
extends SceneTree

func _init() -> void:
	var Px = load("res://game/art/px.gd")
	var s = load("res://game/art/recipes/biomes_sample.gd").build_set([], false)
	var mine := ["bio/volcanic/", "bio/autumn/", "bio/blossom/", "bio/alien/", "ground/volcanic_", "ground/autumn_",
		"ground/blossom_", "ground/alien_"]
	var out: Array = []
	for n: String in s.images:
		for m: String in mine:
			if n.begins_with(m):
				out.append("%s %s" % [n, Px.digest(s.images[n])])
				break
	for i in s.ground_names.size():
		var g: String = s.ground_names[i]
		if g.begins_with("volcanic_") or g.begins_with("autumn_") or g.begins_with("blossom_") or g.begins_with("alien_"):
			out.append("ground:%s %s" % [g, Px.digest(s.ground_images[i])])
	out.sort()
	var f := FileAccess.open(OS.get_cmdline_user_args()[0], FileAccess.WRITE)
	for l: String in out:
		f.store_line(l)
	f.close()
	print("MILD DIGESTS wrote %d" % out.size())
	quit()
GD
	git worktree add --detach /tmp/mildbase "$MILD_DIGESTS" >/dev/null 2>&1 || { echo "MILD DIGESTS cannot check out $MILD_DIGESTS"; exit 1; }
	cp _mild_digests.gd /tmp/mildbase/
	OUT=$PWD/shots/mild
	(cd /tmp/mildbase && timeout 600 $G --headless --path . --import >/dev/null 2>&1; timeout 600 $G --headless --path . -s _mild_digests.gd -- "$OUT/digests_base.txt" 2>&1 | grep --line-buffered -E "MILD|SCRIPT ERROR")
	$G --headless --path . --import >/dev/null 2>&1
	timeout 600 $G --headless --path . -s _mild_digests.gd -- "$OUT/digests_head.txt" 2>&1 | grep --line-buffered -E "MILD|SCRIPT ERROR"
	rm -f _mild_digests.gd
	awk 'NR==FNR { h[$1] = $2; nh++; next }
		{ nb++; if (!($1 in h)) { nm++; print "MILD DIGEST missing " $1 } else if (h[$1] != $2) { nc++; print "MILD DIGEST changed " $1 } else ns++ }
		END { printf "MILD DIGESTS base %d head %d identical %d changed %d missing %d\n", nb, nh, ns, nc, nm }' \
		"$OUT/digests_head.txt" "$OUT/digests_base.txt"
	exit 0
fi
$G --headless --path . --import >/dev/null 2>&1
ONLY=""
if [ -n "${MILD_ONLY:-}" ]; then ONLY="--only=$MILD_ONLY"; fi
LOG=shots/mild/mildshots.log
$G --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/biomes_variants_mild.gd --no-title -- --out=shots/mild $ONLY >"$LOG" 2>&1
echo "godot exit: $?"
grep -E "MILD|SCRIPT ERROR|^ERROR" "$LOG" | head -160
if ! grep -qE "^MILD VARIANTS shots: [1-9][0-9]*, errors: 0$" "$LOG"; then
	echo "MILD VARIANTS BAD (errors line missing, no shots, or errors > 0); last log lines:"
	tail -20 "$LOG"
	exit 1
fi
echo "MILD VARIANTS OK"
