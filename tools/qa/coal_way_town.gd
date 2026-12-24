extends SceneTree
## Lane coal-way: the scripted town of tools/qa/bricks_town.gd with a state hash twice a day, for this tree and the one before
## it. "DAYH day hash": the note about coal is laid aside for the hash, so every line must be the same in both trees.
## "NOTE day full=" (new tree only): the real hash and the note. "SAID day text": what the town was told about coal.
##   <godot> --headless --path . -s tools/qa/coal_way_town.gd -- --seed=2 --days=60 --raise=4 --rock=1
const BT = preload("res://tools/qa/bricks_town.gd")
const Defs = preload("res://sim/defs.gd")
const DAY := 18000

class WayPlayer extends BT.TownPlayer:
	func _foundings() -> void:   # right after each step
		super._foundings()
		var c = s.colony
		for e in s.events:
			var t := String(e)
			if t.contains("Coal near home") or t.contains("no coal to dig") or t.contains("Iron ore near home") or t.contains("no iron ore to dig") or t.contains("deposit"):
				say("SAID day=%.2f %s" % [float(s.tick) / DAY, t])
		if int(s.tick) % (DAY / 2) != 0:
			return
		if "ways" in c:
			var was: Dictionary = c.ways
			if not was.is_empty():
				say("NOTE day=%.1f full=%d %s" % [float(s.tick) / DAY, s.state_hash(), was])
			c.ways = {}
			say("DAYH day=%.1f hash=%d" % [float(s.tick) / DAY, s.state_hash()])
			c.ways = was
		else:
			say("DAYH day=%.1f hash=%d" % [float(s.tick) / DAY, s.state_hash()])

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return def

func _initialize() -> void:
	var sd := int(_arg("seed", "1"))
	var p := WayPlayer.new(sd, Defs.Difficulty.CHILL)
	p.raising = clampi(int(_arg("raise", "3")), 3, 5)
	p.rock_on = _arg("rock", "0") == "1"
	p.out_on = _arg("outpost", "0") == "1"
	var end := p.play_chain(clampf(float(_arg("days", "60")), 0.1, 200.0), clampi(int(_arg("wall", "9000")), 10, 20000))
	p.say("HASH seed=%d day=%.1f hash=%d" % [sd, float(p.s.tick) / DAY, p.s.state_hash()])
	print("TOWN3 seed=%d end=%s %s real=%ds people=%d dead=%d %s" % [sd, end, p.clock4(p.s.tick), Time.get_ticks_msec() / 1000,
		p.s.colony.population(), p.deaths, "OK" if end == "days" else "BAD"])
	quit()
