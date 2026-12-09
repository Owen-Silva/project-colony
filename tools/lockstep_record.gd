extends SceneTree
## Lane lockstep-xplat: records a command stream for tools/lockstep_replay.gd. Runs the scripted balance player
## (tests/test_balance.gd Player, Chill: it acts on the sim only through s.enqueue) headless for MINUTES game minutes
## on SEED and records every command with the tick it was enqueued at, through Sim.net_out (the lockstep hook: while
## it is set, enqueue hands the command to it; we record it and queue it with enqueue_net, unchanged). The commands
## the player queues in its constructor (the tick-0 difficulty command) are taken from the queue as tick-0 entries.
## Writes {"seed", "difficulty", "ticks", "every", "cmds": [[tick, cmd], ...], "hashes": [[tick, hash], ...],
## "parts": [[tick, {name: hash}], ...], "end": {...}} as JSON (gzip when --out ends in .gz).
## The recorder's own hashes come from int commands (never JSON round-tripped): replay vs recorder = the JSON check.
## Prints REC lines: REC end seed=S ticks=N cmds=C hash=H pop=P idle_free_ticks=F idle_budget_hits=K|na ms=...
## (idle counts: see tools/lockstep_replay.gd header)
## godot --headless --path . -s tools/lockstep_record.gd -- --seed=11 --minutes=150 --every=1800 \
##     --out=/abs/path/lockstep_xplat.json.gz
## Cloud: MODE=record bash tools/cloud_lockstep_xplat.sh (see its header).

const TB = preload("res://tests/test_balance.gd")
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const R = preload("res://tools/lockstep_replay.gd")

func _initialize() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var sd := int(args.get("seed", "11"))
	var minutes := float(args.get("minutes", "150"))
	var every := int(args.get("every", "1800"))
	var out: String = args.get("out", "user://lockstep_xplat.json.gz")
	var ticks := int(minutes * 1800.0)
	var t0 := Time.get_ticks_msec()
	var p = TB.Player.new(sd, Defs.Difficulty.CHILL)
	var s = p.s
	var rec: Array = []
	for c in s._queue:               # queued in Player._init before the hook could be set (tick-0 difficulty)
		rec.append([s.tick, c.duplicate(true)])
	s.net_out = func(c: Dictionary) -> void:
		rec.append([s.tick, c.duplicate(true)])
		s.enqueue_net(c)
	var colony_scr: Object = load("res://sim/colony.gd")
	var exact_on: bool = colony_scr.get("idle_hits_dbg") != null
	var last_dbg := int(colony_scr.get("idle_hits_dbg")) if exact_on else 0
	var hits := 0
	var hits_exact := 0
	var first_hit := -1
	var pop_max := 0
	var hashes: Array = []
	var part_rows: Array = []
	for i in ticks:
		if i % TB.THINK_TICKS == 0:
			p._think()
		Pathfind.fail_log.clear()
		p._hero()
		Pathfind.fail_log.clear()
		s.step()
		if R.idle_free(s) > 0:
			hits += 1
		if exact_on:
			var v := int(colony_scr.get("idle_hits_dbg"))
			if v != last_dbg:
				hits_exact += 1
				last_dbg = v
				if first_hit < 0:
					first_hit = s.tick
		if s.tick % 64 == 0:
			s.events.clear()
		p._note()
		if s.tick % every == 0:
			var h: int = s.state_hash()
			hashes.append([s.tick, h])
			var pd := {}
			for pr in R.parts(s):
				pd[pr[0]] = pr[1]
			part_rows.append([s.tick, pd])
			pop_max = maxi(pop_max, s.colony.population())
			if s.tick % (every * 10) == 0:
				print("REC tick=%d hash=%d pop=%d cmds=%d idle_free_ticks=%d idle_budget_hits=%s" % [s.tick, h,
					s.colony.population(), rec.size(), hits, str(hits_exact) if exact_on else "na"])
	var end := {"tick": s.tick, "hash": s.state_hash(), "pop": s.colony.population(), "pop_max": pop_max,
		"idle_free_ticks": hits, "idle_budget_hits": hits_exact if exact_on else null,
		"first_exact_hit": first_hit if exact_on else null}
	var doc := {"seed": sd, "difficulty": Defs.Difficulty.CHILL, "ticks": ticks, "every": every, "cmds": rec,
		"hashes": hashes, "parts": part_rows, "end": end,
		"made_by": "tools/lockstep_record.gd (balance player, Chill)", "engine": Engine.get_version_info().string,
		"os": OS.get_name(), "arch": Engine.get_architecture_name()}
	var text := JSON.stringify(doc)
	var ok := false
	if out.ends_with(".gz"):
		var f := FileAccess.open(out, FileAccess.WRITE)
		if f != null:
			f.store_buffer(text.to_utf8_buffer().compress(FileAccess.COMPRESSION_GZIP))
			f.close()
			ok = true
	else:
		var f := FileAccess.open(out, FileAccess.WRITE)
		if f != null:
			f.store_string(text)
			f.close()
			ok = true
	var types := {}
	for r in rec:
		types[r[1].get("type", "?")] = types.get(r[1].get("type", "?"), 0) + 1
	print("REC types %s" % JSON.stringify(types, "", true))
	print("REC end seed=%d ticks=%d cmds=%d hash=%d pop=%d pop_max=%d idle_free_ticks=%d idle_budget_hits=%s first_exact_hit=%s json_bytes=%d out=%s written=%s ms=%d" % [
		sd, s.tick, rec.size(), end.hash, end.pop, pop_max, hits, str(hits_exact) if exact_on else "na",
		str(first_hit) if exact_on else "na", text.length(), out, ok, Time.get_ticks_msec() - t0])
	quit(0 if ok else 1)
