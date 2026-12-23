extends SceneTree
## Strange biomes, two proofs in numbers (tools/cloud_alien_proof.sh runs them; no window needed):
##   --digests=<file>  every Earth look the bake makes: the home world's set, then a planet of each Earth biome (ids
##                     1-13, palette 0 and the last one): each image, ground, shadow, material row, look and species
##                     list as one "name md5" line. Runs on the base tree too: every script is load()ed.
##   --cost            what baking a planet of one strange biome costs beside taiga (median of 5 each), as
##                     "ALIEN COST <key> <ms> x<ratio>", then "ALIEN COST OK|BAD worst x<ratio> (limit 1.30)".

const EARTH := 14
const STRANGE := [14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26]
const TAIGA := 5
const LIMIT := 1.3
const ROUNDS := 5

func _init() -> void:
	var out := ""
	var cost := false
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--digests="):
			out = a.trim_prefix("--digests=")
		elif a == "--cost":
			cost = true
	var Bake = load("res://game/art/biome_bake.gd")
	if out != "":
		_digests(Bake, out)
	if cost:
		_cost(Bake)
	quit()

func _digests(Bake, path: String) -> void:
	var Art = load("res://game/art/art.gd")
	var Px = load("res://game/art/px.gd")
	var lines: Array = []
	for b in EARTH:
		for pal: int in ([0] if b == 0 else [0, 2 | (2 << 2) | (2 << 4)]):
			var p = Bake.planet(PackedByteArray([b]), PackedByteArray([pal]))
			var aset = Art.get_set()
			var pre := "b%d.p%d" % [b, pal]
			for n: String in aset.images:
				lines.append("%s %s@%s %s" % [pre, n, str(aset.origins.get(n, "")).replace(" ", ""), Px.digest(aset.images[n])])
			for i in aset.ground_names.size():
				lines.append("%s ground:%s %s" % [pre, aset.ground_names[i], Px.digest(aset.ground_images[i])])
			lines.append("%s rows %s" % [pre, str(p.rows).md5_text()])
			lines.append("%s species %s" % [pre, str(p.species).md5_text()])
			lines.append("%s looks %s" % [pre, str(p.extras).md5_text()])
	lines.sort()
	var f := FileAccess.open(path, FileAccess.WRITE)
	for l: String in lines:
		f.store_line(l)
	f.close()
	print("ALIEN DIGESTS wrote %d" % lines.size())

func _cost(Bake) -> void:
	var ms := {}
	for r in ROUNDS + 1:                  # the first round warms the script and glyph caches and is thrown away
		for b: int in [TAIGA] + STRANGE:
			Bake.reset()
			var p = Bake.planet(PackedByteArray([b]))
			if r > 0:
				if not ms.has(b):
					ms[b] = []
				ms[b].append([float(p.ms[p.keys[1]]), float(p.ms.total)])
	var base := _median(ms[TAIGA], 0)
	var base_all := _median(ms[TAIGA], 1)
	print("ALIEN COST taiga draw %.1f ms, whole landing bake %.1f ms" % [base, base_all])
	var worst := 0.0
	for b: int in STRANGE:
		var d := _median(ms[b], 0)
		var w := _median(ms[b], 1)
		worst = maxf(worst, w / base_all)
		print("ALIEN COST %d draw %.1f ms x%.2f, whole landing bake %.1f ms x%.2f" % [b, d, d / base, w, w / base_all])
	print("ALIEN COST %s worst x%.2f (limit %.2f)" % ["OK" if worst <= LIMIT else "BAD", worst, LIMIT])

func _median(l: Array, col: int) -> float:
	var v: Array = []
	for e: Array in l:
		v.append(e[col])
	v.sort()
	return v[v.size() / 2]
