extends RefCounted
## Lane net-fix A1: a command's numbers never size a loop unchecked. Industry.road_run (road, road_remove, wall,
## wall_remove, trap, trap_remove) built every tile of the run before it cut the list to ROAD_RUN_MAX, so one command
## with a huge y2 held every PC in the game for minutes. A row off the map now gives no run.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Industry = preload("res://sim/industry.gd")

const HUGE := 1000000000

func test_road_run_off_map_is_empty(t) -> void:
	var t0 := Time.get_ticks_msec()
	for y2: int in [HUGE, -HUGE, -1, Defs.WORLD_H, -999999]:
		t.check(Industry.road_run(5, 10, 5, y2).is_empty(), "y2 %d gives no run" % y2)
		t.check(Industry.road_run(5, y2, 5, 10).is_empty(), "y %d gives no run" % y2)
	t.check(Industry.road_run(5, HUGE, 9, HUGE).is_empty(), "both rows off the map: no run")
	t.check(Time.get_ticks_msec() - t0 < 200, "refused at once, not after building the run")

func test_road_run_on_map_unchanged(t) -> void:
	t.check(Industry.road_run(5, 10, 5, 10) == [Vector2i(5, 10)], "one tile")
	t.check(Industry.road_run(5, 10, 7, 12) == [Vector2i(5, 10), Vector2i(6, 10), Vector2i(7, 10), Vector2i(7, 11),
			Vector2i(7, 12)], "an L: along x, then along y")
	t.check(Industry.road_run(Defs.WORLD_W - 1, 3, 1, 3) == [Vector2i(Defs.WORLD_W - 1, 3), Vector2i(0, 3),
			Vector2i(1, 3)], "wraps east")
	t.check(Industry.road_run(0, 0, 0, Defs.WORLD_H - 1).size() == Industry.ROAD_RUN_MAX, "the first and last rows count, still cut")
	t.check(Industry.road_run(HUGE, 4, HUGE, 4).size() == 1, "x wraps, so a huge x is one tile")

## The six commands that lay or lift a run, as a client could send them: the tick they land on stays short.
func test_run_commands_with_huge_rows(t) -> void:
	var s = Sim.new()
	s.new_game(515)
	var h: Vector2i = s.colony.home
	s.colony.tech.unlock_all(true)   # so every one of them gets as far as its run
	for ty: String in ["road", "road_remove", "wall", "wall_remove", "trap", "trap_remove"]:
		for y2: int in [HUGE, -HUGE]:
			var c := {"type": ty, "tick": s.tick, "x": h.x, "y": h.y, "x2": h.x, "y2": y2}
			if ty == "wall":
				c["kind"] = "palisade"
			s.enqueue(c)
	var t0 := Time.get_ticks_msec()
	s.step()
	s.step()
	var ms := Time.get_ticks_msec() - t0
	t.check(ms < 3000, "12 huge runs in one tick took %d ms" % ms)
