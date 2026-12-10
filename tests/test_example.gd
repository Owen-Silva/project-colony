extends RefCounted
## Example lane test file (auto-discovered by tests/run_tests.gd). Copy it as tests/test_<lane>.gd.
## Methods named test_* run headless before the scene tests; scene_test_* run from the first frame on (one file per frame)
## with the tree up (t.root). Each receives the runner `t`; report with t.check(cond, msg).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")

func test_example_new_game_has_colonists(t) -> void:
	var s = Sim.new(); s.new_game(424242)
	t.check(s.colony.population() == Defs.START_COLONISTS, "landing colonists: %d" % s.colony.population())
