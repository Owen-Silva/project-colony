extends SceneTree
## Lane v022-bridges: colonist path cost A/B (base tree vs this one). Only uses APIs that predate v0.2.2 (Sim.new_game,
## World.tile / passable, Pathfind.find), so tools/cloud_bridges.sh copies it into the base checkout unchanged.
## One seeded world, 200 land pairs within 70 tiles of my home, 5 timed passes after a warm-up.
## Prints "PATHBENCH calls=N usec_med=X usec_min=Y usec_max=Z expanded=E found=F" (per-pass median of usec per call;
## expanded and found must match between the two trees: same search, same answers).
##   godot --headless --path . -s tools/bridges_path_bench.gd

const Defs = preload("res://sim/defs.gd")
const SimS = preload("res://sim/sim.gd")
const PF = preload("res://sim/pathfind.gd")

const SEED := 777
const PAIRS := 200
const PASSES := 5
const R := 70

func _initialize() -> void:
	var s = SimS.new()
	s.new_game(SEED)
	s.step()
	var h: Vector2i = s.players[0].colony.home
	var w = s.world
	for y in range(h.y - R - 8, h.y + R + 9, 8):
		for x in range(h.x - R - 8, h.x + R + 9, 8):
			if y >= 0 and y < Defs.WORLD_H:
				w.tile(Defs.wrap_x(x), y)
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var pairs: Array = []
	var tries := 0
	while pairs.size() < PAIRS and tries < 20000:
		tries += 1
		var a := Vector2i(Defs.wrap_x(h.x + rng.randi_range(-R, R)), clampi(h.y + rng.randi_range(-R, R), 0, Defs.WORLD_H - 1))
		var b := Vector2i(Defs.wrap_x(h.x + rng.randi_range(-R, R)), clampi(h.y + rng.randi_range(-R, R), 0, Defs.WORLD_H - 1))
		if w.passable(a.x, a.y) and w.passable(b.x, b.y):
			pairs.append([a, b])
	for i in mini(20, pairs.size()):
		PF.find(w, pairs[i][0], {Defs.tkey(pairs[i][1].x, pairs[i][1].y): true}, pairs[i][1])
	var per: Array = []
	var expanded := 0
	var found := 0
	for p in PASSES:
		var e0: int = PF.expanded_total
		var nf := 0
		var t0 := Time.get_ticks_usec()
		for pr in pairs:
			var b: Vector2i = pr[1]
			if PF.find(w, pr[0], {Defs.tkey(b.x, b.y): true}, b) != null:
				nf += 1
		per.append(float(Time.get_ticks_usec() - t0) / float(maxi(1, pairs.size())))
		expanded = PF.expanded_total - e0
		found = nf
	per.sort()
	print("PATHBENCH calls=%d usec_med=%.1f usec_min=%.1f usec_max=%.1f expanded=%d found=%d" % [pairs.size(),
		per[per.size() / 2], per[0], per[per.size() - 1], expanded, found])
	quit(0)
