## Lane navy-slow (bench-only): load a world save and step its sim headless, printing per-window us/tick, the
## probe slots (sim/probe_acc.gd) and the lockstep hash, so base and fix trees can be compared on the same state.
## godot --headless --path . -s tools/perf/save_tick_bench.gd -- --save=<world.json> [--ticks=6000] [--win=600]
##   [--tag=x] [--present=keep|all]
extends SceneTree

const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const PF = preload("res://sim/pathfind.gd")

func _initialize() -> void:
	var path := ""
	var ticks := 6000
	var win := 600
	var tag := "x"
	var present := "keep"
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"save": path = kv[1]
			"ticks": ticks = int(kv[1])
			"win": win = int(kv[1])
			"tag": tag = kv[1]
			"present": present = kv[1]
	var s = Sim.new()
	var err: String = SaveSystem.load_file(path, s)
	if err != "":
		print("STB %s BAD load %s" % [tag, err])
		quit(1)
		return
	HostColony.jobs_after_load(s, true)
	s.paused = false
	if present == "all":
		for p in s.players:
			if not bool(p.present):
				s.set_present(int(p.pid), true)
	var on := PackedStringArray()
	for p in s.players:
		on.append("%d:%s" % [int(p.pid), "on" if bool(p.present) else "off"])
	var pa = null
	if ResourceLoader.exists("res://sim/probe_acc.gd"):
		pa = load("res://sim/probe_acc.gd")
		pa.on = true
	print("STB %s setup tick=%d day=%.2f players=%d present=%s hash=%d" % [tag, int(s.tick), float(s.tick) / Defs.DAY_TICKS, s.players.size(), ",".join(on), Lockstep.state_hash(s)])
	var t_all := 0
	var done := 0
	while done < ticks:
		var n := mini(win, ticks - done)
		if pa != null:
			pa.acc.fill(0)
			pa.cmd.clear()
		var pc := [PF.calls, PF.fails, PF.expanded_total, PF.usec_total, PF.proved, PF.oracle_usec]
		var a := Time.get_ticks_usec()
		var worst := 0
		for i in n:
			var b := Time.get_ticks_usec()
			s.step()
			worst = maxi(worst, Time.get_ticks_usec() - b)
		var dt := Time.get_ticks_usec() - a
		t_all += dt
		done += n
		var sl := PackedStringArray()
		if pa != null:
			for i in pa.acc.size():
				if pa.acc[i] > 0:
					sl.append("%d:%d" % [i, pa.acc[i] if (i == 32 or i >= 34) else pa.acc[i] / n])   # 32, 34..39 = raw counts
		if pa != null:
			var ks: Array = []
			for k in pa.cmd:
				if str(k).begins_with("p"):
					ks.append([int(pa.cmd[k]), str(k), int(pa.cmd.get("#" + str(k), 0))])
			ks.sort()
			ks.reverse()
			var top := PackedStringArray()
			for e in ks.slice(0, 10):
				top.append("%s=%d/%d" % [e[1], e[0] / n, e[2]])
			print("STB %s agents tick=%d %s max=%s %s" % [tag, int(s.tick), " ".join(top), str(pa.cmd.get("!max", 0)), str(pa.cmd.get("!maxk", ""))])
		print("STB %s pf tick=%d calls=%d fails=%d expanded=%d usec=%d proved=%d oracle_us=%d" % [tag, int(s.tick), PF.calls - pc[0], PF.fails - pc[1], PF.expanded_total - pc[2], PF.usec_total - pc[3], PF.proved - pc[4], PF.oracle_usec - pc[5]])
		print("STB %s win tick=%d day=%.2f us_tick=%d max_us=%d hash=%d gh=%d slots=%s" % [tag, int(s.tick), float(s.tick) / Defs.DAY_TICKS, dt / n, worst, Lockstep.state_hash(s), _game_hash(s), ",".join(sl)])
	print("STB %s done ticks=%d us_tick=%d hash=%d" % [tag, done, t_all / maxi(1, done), Lockstep.state_hash(s)])
	quit(0)

## perf-late probe: the whole saved state minus the delivered-freight log (transport.freight / ftrim), so a log-only change
## can be shown to leave every other bit of the game the same.
static func _game_hash(s) -> int:
	var d: Dictionary = s.to_dict()
	if typeof(d.get("transport")) == TYPE_DICTIONARY:
		var t: Dictionary = d["transport"]
		t.erase("freight")
		t.erase("ftrim")
	return JSON.stringify(d).hash()
