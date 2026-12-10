extends SceneTree
## Lane oceans measuring tool (gen 2): per seed (1-24) the land share (every 128 tiles between the polar margins),
## the landmass count and biggest, the landing's distance to the sea, and the 6-player game of tests/test_oceans.gd
## (mp_world) with AI settlement paths: every landing, camp and settlement on the landing's landmass and walkable
## from it (A*, rivers and lakes crossable, the sea a wall). Also the gen 2 world-gen cost of the landing (ms).
## headless: godot --headless --path . -s tools/oceans_sweep.gd  (cloud: tools/cloud_oceans_sweep.sh)
## Judge by "OCEANS SWEEP SUMMARY".

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Sim = preload("res://sim/sim.gd")
const TO = preload("res://tests/test_oceans.gd")

func _init() -> void:
	var t0 := Time.get_ticks_msec()
	var seeds := 24
	var env := OS.get_environment("OCEANS_SEEDS")
	if env != "":
		seeds = int(env)
	var fails := 0
	var lo := 100.0
	var hi := 0.0
	var shares: Array = []
	var far := 0
	var min_civs := 99
	var min_sets := 999
	var min_camps := 999
	var worst_exp := 0
	for sd in range(1, seeds + 1):
		var ts := Time.get_ticks_msec()
		var w = World.new(sd, 2)
		var r := TO.share(w.gen, 128)
		shares.append(r[0])
		lo = minf(lo, r[0])
		hi = maxf(hi, r[0])
		var tm := Time.get_ticks_msec()
		var m := TO.mp_world(sd, true, 3000000)
		var s = m[0]
		var g = s.world.gen
		var h: Vector2i = s.colony.home
		var cd: int = g.coast_dist(h.x, h.y, 7)
		far = maxi(far, cd)
		var c: Dictionary = m[2]
		min_civs = mini(min_civs, int(c.civs))
		min_sets = mini(min_sets, int(c.sets))
		min_camps = mini(min_camps, int(c.camps))
		worst_exp = maxi(worst_exp, int(m[3]))
		var bad: Array = m[1]
		var ok: bool = bad.is_empty() and int(c.players) == 6 and cd >= 0 and cd <= Sim.OCEAN_COAST_MAX \
			and r[0] >= TO.SHARE_LO and r[0] <= TO.SHARE_HI and r[2] >= TO.BIG_NODES
		if not ok:
			fails += 1
		print("OCEANS seed %d land %.1f%% masses %d biggest %d | landing %s mass %d (%d nodes) coast %d | %s | A* %d | %s | share %d ms, game %d ms%s" % [
			sd, r[0], r[1], r[2], h, g.home_land, g.land_size(g.home_land), cd, c, m[3], "ok" if ok else "FAIL",
			tm - ts, Time.get_ticks_msec() - tm, "" if bad.is_empty() else " | " + str(bad)])
	shares.sort()
	print("OCEANS SWEEP SUMMARY seeds %d fails %d | land %.1f / %.1f / %.1f %% (min / median / max) | farthest landing from the sea %d tiles (max %d) | min civs %d settlements %d camps %d | worst A* %d tiles | %d s" % [
		seeds, fails, lo, shares[shares.size() / 2], hi, far, Sim.OCEAN_COAST_MAX, min_civs, min_sets, min_camps,
		worst_exp, (Time.get_ticks_msec() - t0) / 1000])
	quit(0)
