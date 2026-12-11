extends SceneTree
## L17 item 7: era timing. The stage 3 progression player (tools/qa/progress.gd PP) plays a new world with the
## whole tech tree queued, the v0.2.1 modern nodes too, and this records the game day each era is first reached
## (Tech.era(): 1 = firearms, 2 = automatic_weapons or motor_vehicles). Measure only: nothing in sim/ is touched.
## The plan's estimates (research/army-modern.md): era 1 at 2-3 h of play (day 12-18), era 2 at 4-6 h (day 25-35).
##   godot --headless --path . -s tools/l17_era.gd -- --seed=7 [--diff=chill] [--cap_days=45] [--wall=50] [--out=l17_out]
## Prints one line: L17ERA seed=.. diff=.. era1_day=.. era2_day=.. end=.. day=.. tech=a/b  (-1 = not reached)

const P = preload("res://tools/qa/progress.gd")
const Defs = preload("res://sim/defs.gd")
const Tech = preload("res://sim/tech.gd")
const Commands = preload("res://sim/commands.gd")

const MINUTE := 1800

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return def

func _init() -> void:
	var sd := int(_arg("seed", "7"))
	var dn := _arg("diff", "chill").to_lower()
	var diff: int = Defs.Difficulty.CHILL
	if dn == "hard":
		diff = Defs.Difficulty.HARD
	elif dn == "peaceful":
		diff = Defs.Difficulty.PEACEFUL
	var out := _arg("out", "l17_out")
	if not out.is_absolute_path():
		out = ProjectSettings.globalize_path("res://" + out)
	DirAccess.make_dir_recursive_absolute(out)
	var p := EraPlayer.new(sd, diff)
	p.dname = dn
	p.out_dir = out
	p.cap_ticks = int(_arg("cap_days", "45")) * Defs.DAY_TICKS
	p.stuck_ticks = 15 * MINUTE
	p.give_up_ticks = p.cap_ticks          # timing run: only the cap (or era 2) ends it; PP's stuck metric ignores research
	p.det_ticks = 0                      # no determinism mirror: this is a timing run
	p.hold_ticks = 3 * MINUTE
	p.wall_ms = int(_arg("wall", "50")) * 60 * 1000
	p.trace_min = 0
	p.save_at = 0
	p.go()
	var e1 := p.era_day(1)
	var e2 := p.era_day(2)
	print("L17ERA seed=%d diff=%s era1_day=%s era2_day=%s end=%s day=%.1f tech=%d/%d modern_queued_day=%s" % [
		sd, dn, _d(e1), _d(e2), p.end_why, p.s.tick / float(Defs.DAY_TICKS), p.s.colony.tech.done.size(),
		Tech.NODES.size(), _d(p.modern_tick)])
	var f := FileAccess.open(out.path_join("l17_era_s%d_%s.json" % [sd, dn]), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"seed": sd, "diff": dn, "era1_tick": p.era_tick[1], "era2_tick": p.era_tick[2],
			"end": p.end_why, "end_tick": p.s.tick, "tech_done": p.s.colony.tech.done.keys()}, "  "))
	quit(0)

func _d(t: int) -> String:
	return "-1" if t < 0 else "%.1f" % (t / float(Defs.DAY_TICKS))

class EraPlayer extends P.PP:
	var era_tick := [0, -1, -1]
	var modern_tick := -1

	func _init(sd: int, diff: int) -> void:
		super(sd, diff)

	func era_day(e: int) -> int:
		return int(era_tick[e])

	func _minute() -> void:
		super._minute()
		var t = s.colony.tech
		# Once the player has queued the v0.2.0 tree, queue the modern nodes after it (PP leaves them out on purpose).
		if tree_queued and modern_tick < 0:
			modern_tick = s.tick
			for i in range(Tech.BASE_NODE_COUNT, Tech.NODES.size()):
				var nid := String(Tech.NODES[i].id)
				if not t.done.has(nid) and t.current != nid and not t.queue.has(nid):
					s.enqueue(Commands.research_queue(s.tick, nid, "add"))
			print("L17ERA-QUEUE seed=%d modern nodes %d..%d at day %.1f" % [seed_v, Tech.BASE_NODE_COUNT,
				Tech.NODES.size() - 1, s.tick / float(Defs.DAY_TICKS)])
		var e: int = t.era()
		for k in range(1, 3):
			if e >= k and int(era_tick[k]) < 0:
				era_tick[k] = s.tick
				print("L17ERA-HIT seed=%d era=%d day=%.1f" % [seed_v, k, s.tick / float(Defs.DAY_TICKS)])
		# PP ends at "complete" once the v0.2.0 tree is done; this run goes on to era 2 (or the cap / wall / stuck).
		if end_why == "complete" and e < 2:
			end_why = ""
		elif e >= 2 and (end_why == "" or end_why == "complete"):
			end_why = "era2"
