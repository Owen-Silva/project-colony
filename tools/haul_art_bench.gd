extends SceneTree
## Lane perf5-art: build-time bench for game/art/haul_art.gd (headless, `-s`).
##   <godot> --headless --path . -s tools/haul_art_bench.gd [-- --rounds=7]
## Times every part of haul_art.build() (felled trees, trunk shadows, lumps, log piles, rock piles, carry,
## cart) for the lane recipe and, if tools/_perf5_base/haul_art_base.gd exists (an uncommitted copy of
## main's recipe), for the base too, INTERLEAVED round by round so shared-runner noise hits both alike.
## Prints median + best ms per part, a hash of every sprite each variant adds (name, size, origin, image
## bytes, anims) and a hash of the full Art.build(Art.ART_SEED, false) set. Cloud: tools/cloud_haul_art_bench.sh.

const Art = preload("res://game/art/art.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const LANE := "res://game/art/haul_art.gd"
const BASE := "res://tools/_perf5_base/haul_art_base.gd"
const PROF := "res://tools/_perf5_base/haul_art_prof.gd"
const PARTS := ["felled", "trunk_shadow", "lumps", "log_piles", "rock_piles", "carry", "cart", "build"]

func _init() -> void:
	var rounds := 7
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--rounds="):
			rounds = int(a.get_slice("=", 1))
	var variants := {"lane": load(LANE)}
	if ResourceLoader.exists(BASE):
		variants["base"] = load(BASE)
	var seed: int = Art.ART_SEED
	var times := {}
	for v in variants:
		times[v] = {}
		for p in PARTS:
			times[v][p] = []
	var order: Array = variants.keys()
	for r in rounds + 1:                    # round 0 = warm-up, not counted
		var ord := order.duplicate()
		if r % 2 == 1:
			ord.reverse()
		for v in ord:
			var res := _time_parts(variants[v], seed)
			if r == 0:
				continue
			for p in PARTS:
				times[v][p].append(res[p])
	for v in variants:
		var line := "HAULBENCH %s" % v
		for p in PARTS:
			var a: Array = times[v][p]
			a.sort()
			line += "  %s %.2f/%.2f" % [p, a[a.size() / 2], a[0]]
		print(line + "   (median/best ms, %d rounds)" % rounds)
	if variants.has("base"):
		var bm: Array = times["base"]["build"]
		var lm: Array = times["lane"]["build"]
		var b: float = bm[bm.size() / 2]
		var l: float = lm[lm.size() / 2]
		print("HAULBENCH build median base %.2f lane %.2f cut %.1f%%  best base %.2f lane %.2f" % [b, l, 100.0 * (b - l) / b, bm[0], lm[0]])
	_micro(variants["lane"])
	if ResourceLoader.exists(PROF):           # uncommitted instrumented copy of the lane recipe (inclusive ms per function)
		var PR = load(PROF)
		PR.build(ArtSet.new(), seed)
		PR.acc.clear()
		PR.calls.clear()
		var t := Time.get_ticks_usec()
		for r in 5:
			PR.build(ArtSet.new(), seed)
		var line := "HAULPROF build %.2f ms/build (instrumented)." % (_ms(t) / 5.0)
		var ks: Array = PR.acc.keys()
		ks.sort_custom(func(a, b): return PR.acc[a] > PR.acc[b])
		for k in ks:
			line += "  %s %.2f (x%d)" % [k, PR.acc[k] / 5.0, PR.calls[k] / 5]
		print(line)
		var big := Image.create(140, 150, false, Image.FORMAT_RGBA8)
		var small := Image.create(48, 60, false, Image.FORMAT_RGBA8)
		t = Time.get_ticks_usec()
		for k in 100:
			big.get_used_rect()
		var tb := _ms(t)
		t = Time.get_ticks_usec()
		for k in 100:
			small.get_used_rect()
		var ts := _ms(t)
		t = Time.get_ticks_usec()
		for k in 100:
			Image.create_empty(140, 150, false, Image.FORMAT_RGBA8)
		print("HAULPROF 100x used_rect 140x150 %.2f ms, 48x60 %.2f ms; 100x img(140,150) %.2f ms" % [tb, ts, _ms(t)])
	for v in variants:
		var s = ArtSet.new()
		variants[v].build(s, seed)
		print("HAULHASH %s sprites %d %s" % [v, s.images.size(), _set_hash(s)])
	var full = Art.build(seed, false)
	print("HAULHASH fullset sprites %d %s (haul_art %.1f ms, total %.1f ms)" % [full.images.size(), _set_hash(full),
		full.ms.get("haul_art", -1.0), full.ms.get("total", -1.0)])
	quit(0)

## One full build split into its parts (same calls and order as haul_art.build) + one plain build().
func _time_parts(H, seed: int) -> Dictionary:
	var out := {}
	var s = ArtSet.new()
	var t := Time.get_ticks_usec()
	var cache := {}
	for style in 3:
		for d: int in H.DRAWN:
			var f: Dictionary = H._felled(style, d, seed * 37 + style * 11 + d, cache)
			s.add("haul/trunk/%d/%d" % [style, d], f["img"], f["origin"])
	out["felled"] = _ms(t)
	t = Time.get_ticks_usec()
	for d in 8:
		var sh: Dictionary = H._trunk_shadow(d)
		s.add("haul/trunk_shadow/%d" % d, sh["img"], sh["origin"])
	out["trunk_shadow"] = _ms(t)
	t = Time.get_ticks_usec()
	var lumps := {}
	for res in ["stone", "ore", "coal"]:
		lumps[res] = H._lumps(res, seed)
	out["lumps"] = _ms(t)
	t = Time.get_ticks_usec()
	H._log_piles(s, seed)
	out["log_piles"] = _ms(t)
	t = Time.get_ticks_usec()
	H._rock_piles(s, lumps)
	out["rock_piles"] = _ms(t)
	t = Time.get_ticks_usec()
	H._carry(s, lumps)
	out["carry"] = _ms(t)
	t = Time.get_ticks_usec()
	H._cart(s, lumps)
	out["cart"] = _ms(t)
	var s2 = ArtSet.new()
	t = Time.get_ticks_usec()
	H.build(s2, seed)
	out["build"] = _ms(t)
	return out

## Sub-part costs inside the felled trees (lane only, best of 5): bark cylinder, cut face, crown
## clumps (uncached), crown placement, the outline/crop finish, on the felled-tree canvas.
func _micro(H) -> void:
	var P = load("res://game/art/palette.gd")
	var best := {"cyl": INF, "face": INF, "clumps": INF, "crown": INF, "finish": INF, "layer_at": INF}
	for r in 5:
		var c := Image.create(140, 150, false, Image.FORMAT_RGBA8)
		var t := Time.get_ticks_usec()
		for k in 15:
			H._cylinder(c, Vector2(36, 77), Vector2(0.8, 0.6).normalized(), 40.0, 5.3, 3.9, P.BARK, k)
		best["cyl"] = minf(best["cyl"], _ms(t))
		t = Time.get_ticks_usec()
		for k in 15:
			H._end_face(c, Vector2(36, 77), Vector2(0.8, 0.6).normalized(), 4.0, 5.5)
		best["face"] = minf(best["face"], _ms(t))
		t = Time.get_ticks_usec()
		for style in 3:
			for rr in [3, 4, 5, 6, 7]:
				for lvl in 3:
					H._clump_img(style, float(rr), lvl)
		best["clumps"] = minf(best["clumps"], _ms(t))
		var cache := {}
		t = Time.get_ticks_usec()
		for style in 3:
			for d: int in H.DRAWN:
				var dw: Vector2 = H._fall_dir(d)
				var ax: Vector2 = H._proj(dw)
				H._crown(c, style, Vector2(36, 82) + ax * 40.0, ax, H._proj(Vector2(-dw.y, dw.x)), 5, cache, 0.6)
		best["crown"] = minf(best["crown"], _ms(t))
		t = Time.get_ticks_usec()
		for k in 15:
			H._finish(c, Vector2i(36, 82))
		best["finish"] = minf(best["finish"], _ms(t))
		var L := Image.create(48, 60, false, Image.FORMAT_RGBA8)
		L.fill_rect(Rect2i(10, 10, 25, 8), Color.RED)
		var dst := Image.create(48, 60, false, Image.FORMAT_RGBA8)
		t = Time.get_ticks_usec()
		for k in 50:
			H._layer_at(dst, L, 0, 0)
		best["layer_at"] = minf(best["layer_at"], _ms(t))
	print("HAULMICRO lane best ms: 15x cylinder %.2f  15x end_face %.2f  45 clump_img %.2f  15x crown(cached) %.2f  15x finish %.2f  50x layer_at(25x8) %.2f" % [
		best["cyl"], best["face"], best["clumps"], best["crown"], best["finish"], best["layer_at"]])

func _ms(t: int) -> float:
	return (Time.get_ticks_usec() - t) / 1000.0

func _set_hash(s) -> String:
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	var names: Array = s.images.keys()
	names.sort()
	for n: String in names:
		var im: Image = s.images[n]
		var o: Vector2i = s.origins[n]
		hc.update(("%s|%d|%d|%d|%d|%d|" % [n, im.get_width(), im.get_height(), o.x, o.y, im.get_format()]).to_utf8_buffer())
		hc.update(im.get_data())
	var an: Array = s.anims.keys()
	an.sort()
	for n: String in an:
		hc.update(("%s|%s" % [n, var_to_str(s.anims[n])]).to_utf8_buffer())
	return hc.finish().hex_encode().substr(0, 16)
