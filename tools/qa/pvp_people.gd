extends SceneTree
## tools/qa/cloud_pvp_trees.sh: plays the recorded war and writes to_dict().players as text, one file per tick, for
## every tick --from..--to and every 900th after it. Checks nothing itself.  -- --fixture=<res://...> --out=<folder>
const R = preload("res://tools/lockstep_replay.gd")
const Sim = preload("res://sim/sim.gd")

func _initialize() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1]
	var fx: Dictionary = R.load_fixture(args.fixture)
	var from := int(args.from)
	var to := int(args.to)
	var s = Sim.new()
	s.new_game(int(fx.seed))
	var ci := 0
	for i in int(fx.ticks):
		while ci < fx.cmds.size() and int(fx.cmds[ci][0]) == s.tick:
			s.enqueue_net(fx.cmds[ci][1])
			ci += 1
		s.step()
		if s.tick % 64 == 0:
			s.events.clear()
			s.event_to.clear()
		if s.tick >= from and (s.tick <= to or s.tick % 900 == 0):
			var f := FileAccess.open("%s/%d.json" % [args.out, s.tick], FileAccess.WRITE)
			f.store_string(JSON.stringify(s.to_dict()["players"], "", true, true))
			f.close()
	print("PEOPLE end tick=%d hash=%d" % [s.tick, s.state_hash()])
	quit(0)
