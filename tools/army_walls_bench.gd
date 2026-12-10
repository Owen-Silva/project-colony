extends SceneTree
## Army walls bake bench (lane army-art): times the recipe ALONE over the 100 pieces the atlas bakes
## (2 kinds x 16 masks x 2 stages, 4 gates, 16 tower masks x 2 stages), best of --reps runs, per piece type.
## With --b=<script> it times a second recipe too and compares every piece's digest (refactor = 0 differ).
##   <godot> --headless --path . -s tools/army_walls_bench.gd -- --a=res://game/art/recipes/army_walls.gd [--b=...] [--reps=5]
## Prints "ARMY WALLS bench <tag>: walls X ms, gates Y ms, towers Z ms, total T ms" and "ARMY WALLS bench differ: N".

const Px = preload("res://game/art/px.gd")

func _initialize() -> void:
	var a := "res://game/art/recipes/army_walls.gd"
	var b := ""
	var reps := 5
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--a="): a = arg.substr(4)
		elif arg.begins_with("--b="): b = arg.substr(4)
		elif arg.begins_with("--reps="): reps = int(arg.substr(7))
	var da := _bench("a", a, reps)
	if b != "":
		var db := _bench("b", b, reps)
		var differ := 0
		for k: String in da:
			if not db.has(k) or db[k] != da[k]:
				differ += 1
				if differ <= 12: print("ARMY WALLS bench differs: " + k)
		print("ARMY WALLS bench differ: %d of %d" % [differ, da.size()])
	quit(0)

func _bench(tag: String, path: String, reps: int) -> Dictionary:
	var S = load(path)
	if S == null or not (S as GDScript).can_instantiate():
		print("ARMY WALLS bench ERROR: %s failed to compile" % path)
		return {}
	var best := [1e9, 1e9, 1e9]
	var digests := {}
	for r in reps:
		var t := [0.0, 0.0, 0.0]
		var t0 := Time.get_ticks_usec()
		for k: String in ["stone_wall", "palisade"]:
			for st in 2:
				for mask in 16:
					var im: Image = S.wall(k, mask, st)
					if r == 0: digests["%s m%d s%d" % [k, mask, st]] = Px.digest(im)
		t[0] = (Time.get_ticks_usec() - t0) / 1000.0
		t0 = Time.get_ticks_usec()
		for g in 4:
			var im: Image = S.gate(g >> 1, (g & 1) == 1)
			if r == 0: digests["gate %d"  % g] = Px.digest(im)
		t[1] = (Time.get_ticks_usec() - t0) / 1000.0
		t0 = Time.get_ticks_usec()
		for st in 2:
			for mask in 16:
				var im: Image = S.tower(mask, st)
				if r == 0: digests["tower m%d s%d" % [mask, st]] = Px.digest(im)
		t[2] = (Time.get_ticks_usec() - t0) / 1000.0
		for i in 3:
			best[i] = minf(best[i], t[i])
	print("ARMY WALLS bench %s (%s): walls %.1f ms, gates %.1f ms, towers %.1f ms, total %.1f ms (best of %d; first rep hashes too)"
		% [tag, path.get_file(), best[0], best[1], best[2], best[0] + best[1] + best[2], reps])
	return digests
