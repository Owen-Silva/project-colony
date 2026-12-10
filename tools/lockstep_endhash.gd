extends SceneTree
## Lane lockstep perf A/B companion (tools/cloud_lockstep_perf.sh): the end-state hash of a fixed single-player run,
## printed identically by both trees so the A/B also says whether the lane changed single-player behaviour. Uses only
## API both trees have: Sim.new(), new_game(77), Bench.build_colony(s, 12) (game/bench.gd), step(), state_hash().
## ENDHASH_SIDE=<lane|base> ENDHASH_TICKS=<n, default 3000> godot --headless --path . -s tools/lockstep_endhash.gd
## Prints: LOCKSTEP ENDHASH side=<side> tick=<t> hash=<h>

const Sim = preload("res://sim/sim.gd")
const Bench = preload("res://game/bench.gd")

func _init() -> void:
	var side := OS.get_environment("ENDHASH_SIDE")
	if side == "":
		side = "lane"
	var ticks := int(OS.get_environment("ENDHASH_TICKS")) if OS.get_environment("ENDHASH_TICKS") != "" else 3000
	var s = Sim.new()
	s.new_game(77)
	Bench.build_colony(s, 12)
	for i in ticks:
		s.step()
	print("LOCKSTEP ENDHASH side=%s tick=%d hash=%s" % [side, int(s.tick), str(s.state_hash())])
	quit(0)
