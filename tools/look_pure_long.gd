extends SceneTree
## Lane look-pure, the long run: tests/look_town.gd for whole game days. One line at the end: "LOOKPURE GATE OK|BAD ...".
##   godot --headless --path . -s tools/look_pure_long.gd -- --days=6 --families=60 --seed=4242 [--old=1]
## --old=1 lets the reads use the step's own answers, as before the lane: the run must then end BAD (the check sees it).

const Town = preload("res://tests/look_town.gd")
const Defs = preload("res://sim/defs.gd")

func _init() -> void:
	var o := {"days": "6", "families": "60", "seed": "4242", "old": "0"}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=")
		if kv.size() == 2:
			o[kv[0]] = kv[1]
	var w = Town.new()
	var why: String = w.make(int(o.seed), int(o.families), true)
	if why != "":
		print("LOOKPURE GATE BAD no town: " + why)
		quit(1)
		return
	w.old_slots = o.old == "1"
	var ticks := int(float(o.days) * Defs.DAY_TICKS)
	var t0 := Time.get_ticks_msec()
	var done := 0
	while done < ticks and w.bad_at < 0:
		var n := mini(4500, ticks - done)
		w.run(n, 25)
		done += n
		print("LOOKPURE %d / %d ticks, %d s, step %.2f ms, look %.2f ms, hash %d" % [done, ticks,
			(Time.get_ticks_msec() - t0) / 1000, w.step_usec / 1000.0 / done, w.reads.usec / 1000.0 / done, w.plain.state_hash()])
	var broke := 0
	for g in w.reads.started:
		broke += w.reads.started[g] - int(w.reads.ended.get(g, 0))
	print("LOOKPURE at the line %d times | sent %s | landed %s" % [w.at_line, w.sent, w.changed])
	var ok: bool = w.bad_at < 0 and broke == 0 and w.reads.missing.is_empty()
	print("LOOKPURE GATE %s seed=%s days=%.2f reads=%d broke=%d missing=%s differ_at=%d %s" % ["OK" if ok else "BAD", o.seed,
		float(done) / Defs.DAY_TICKS, w.reads.calls.size(), broke, w.reads.missing.keys(), w.bad_at, "; ".join(w.bad_what)])
	quit(0 if ok else 1)
