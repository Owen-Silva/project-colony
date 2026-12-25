extends "res://tools/qa/towers_long.gd"
## What the whole step costs in a big town whose own coal stations burn (tools/qa/cloud_coal_town_step.sh runs both sides).
##   --at=20,60 --save=/dir/name   plays towers_long's town and writes the world as the game saves it on those days
##   --load=<file> --out=<file>    loads such a world and plays --hours=24 more without any order; the first hour is not
##                                 counted. --out gets one line per step: tick, usec of the step, then the colony's parts
##                                 (once-a-second block, buildings and power, colonists, whole colony step)
## Lines: "CS SAVED", "CS TOWN" (people and coal stations before and after), "CS DONE hash=".

var opt := {}


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=")
		if kv.size() == 2:
			opt[kv[0]] = kv[1]
	if opt.has("load"):
		quit(_time())
	else:
		super()


func _report() -> void:
	super()
	var day := int(s.tick) / Defs.DAY_TICKS
	if not String(opt.get("at", "")).split(",").has(str(day)):
		return
	var f := FileAccess.open("%s_d%d.json" % [opt.save, day], FileAccess.WRITE)
	f.store_string(JSON.stringify(s.to_dict()))
	f.close()
	say("CS SAVED %s_d%d tick=%d hash=%d" % [opt.save, day, int(s.tick), s.state_hash()])


func _town(when: String) -> void:
	var st: Array = []
	for b in c.buildings:
		if b.done and b.kind == "coal_generator" and int(b.get("own", 0)) == 0:
			var net: int = c.power.net_of(int(b.id))
			var row := "id%d net=%d crew=%d fuel=%d coal=%d" % [int(b.id), net, int(b.workers), int(b.get("fuel", 0)), int(b.inp[R.COAL])]
			for n in c.power.networks:
				if int(n.id) == net:
					row += " ask=%d of %d" % [int(n.demand), int(n.supply)]
			st.append(row)
	say("CS TOWN %s tick=%d people=%d colonists=%d buildings=%d wires=%d coal=%d own_stations=%d [%s]" % [when, int(s.tick),
		c.econ.households.pop_total(), int(c.population()), c.buildings.size(), c.power._g_nodes.size(), int(c.econ_stock(R.COAL)),
		st.size(), "; ".join(st)])


func _time() -> int:
	s = Sim.new()
	s.from_dict(JSON.parse_string(FileAccess.get_file_as_string(String(opt["load"]))))
	c = s.colony
	Colony.prof_on = true
	_town("before")
	var out := FileAccess.open(String(opt.out), FileAccess.WRITE)
	var rows: PackedStringArray = []
	for h in int(opt.get("hours", "24")) + 1:
		for i in HOUR:
			var u := Time.get_ticks_usec()
			s.step()
			u = Time.get_ticks_usec() - u
			if h > 0:
				rows.append("%d %d %d %d %d %d" % [int(s.tick), u, Colony.prof[0], Colony.prof[1], Colony.prof[2], Colony.prof[3]])
		s.events.clear()
		Pathfind.fail_log.clear()
	out.store_string("\n".join(rows) + "\n")
	out.close()
	_town("after")
	say("CS DONE steps=%d hash=%d" % [rows.size(), s.state_hash()])
	return 0
