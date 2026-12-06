extends RefCounted
## Lane hudfix2 (12-05): the road tool test (test_s3b_hud.gd scene_test_s3b_road_tool_lays_and_removes) ran on a
## random seed and its tile pick only checked passable + unblocked, so on some seeds it chose a tree / bush /
## boulder tile ("clear the tree first") and failed. Now: a fixed seed (ROAD_SEED) and a pick that checks the
## road tool's own ground rule. This file checks the pick on 24 seeds: every pair it returns, the road tool
## accepts (rule unlocked, stone in stock). The old pick fails it on the seeds where it lands on cover.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const S3bHud = preload("res://tests/test_s3b_hud.gd")
const SEEDS := 24

func scene_test_hudfix2_road_pick_is_clear(t) -> void:
	var m = t._new_main()
	var helper = S3bHud.new()
	var bad: Array = []
	var found := 0
	for sd in range(1, SEEDS + 1):
		m.start_new_game(sd, Defs.Difficulty.CHILL)
		m.sim.enqueue(Commands.cheat(m.sim.tick, "unlock_tech", ["all"]))
		for i in 3:
			m._process(0.05)
		m.sim.colony.stock[Defs.Res.STONE] = 10
		var tiles: Array = helper._road_tiles(m.sim)
		if tiles.is_empty():
			continue
		found += 1
		for p: Vector2i in tiles:
			var err: String = m.road_error(p)
			if err != "":
				bad.append("seed %d %s: %s" % [sd, p, err])
	t.check(bad.is_empty(), "road pick refused by the road tool: %s" % [bad])
	t.check(found >= SEEDS / 2, "the pick found tiles on only %d of %d seeds" % [found, SEEDS])
	m.queue_free()
