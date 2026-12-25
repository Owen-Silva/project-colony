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
## --start=town (lane lockstep-xplat2, the big colony): Sim.new + new_game(seed) + sim/sandbox.gd setup_new(sim, "town",
## true) (the developed, chartered town, ~36-41 people, economy running; the replay does the same: fixture "start"),
## driven by two tests/lockstep_bot.gd players (slots 0 and 1) that both act on the sim every tick (turn = sim tick)
## through s.enqueue, so every command they make is recorded. No balance player. Pause/unpause from the bots is only a
## recorded flag here: Sim.step() never reads `paused` (net/lockstep.gd skips stepping while paused; this plain step
## loop keeps stepping, and the replay does exactly the same).
## Dawn check (both starts): a "call drop" is a tick where colony.night_call was on before step() and off after (dawn,
## or a storm's end); the next DAWN_WIN ticks count as that drop's window. REC dawn lines give pop at the drop and
## the exact idle-budget hits in the window (count copy only, else na); REC dawns sums the drops at pop >= 40.
## godot --headless --path . -s tools/lockstep_record.gd -- --seed=11 --minutes=150 --every=1800 \
##     --out=/abs/path/lockstep_xplat.json.gz [--start=town]
## Cloud: MODE=record bash tools/cloud_lockstep_xplat.sh (see its header).

const TB = preload("res://tests/test_balance.gd")
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const R = preload("res://tools/lockstep_replay.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Bot = preload("res://tests/lockstep_bot.gd")

const DAWN_WIN := 300            # ticks after a shelter-call drop that count as its window
const BIG_POP := 40              # the dawn redesign's "big colony" (NOTES "Dawn redesign")

func _initialize() -> void:
	# A recording starts in a world with the shared clock and the old storms, whatever a new world of the game starts with.
	Sim.sun_new_worlds = false
	Sim.weather_new_worlds = false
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
	var start: String = String(args.get("start", "survival"))
	var town := start == "town"
	var cit_town := start == "cit_town"     # lane charter-handover: citizens town, charter signed at --charter_at
	var charter_at := int(args.get("charter_at", str(ticks / 2)))
	var p = null
	var s
	var bots: Array = []
	var rec: Array = []
	if town:                         # exactly what the replay does for "start": "town"
		s = Sim.new()
		s.new_game(sd)
		Sandbox.setup_new(s, "town", true)
		bots = [Bot.new(0), Bot.new(1)]
	elif cit_town:
		s = R.cit_town_start(sd)
	else:
		p = TB.Player.new(sd, Defs.Difficulty.CHILL)
		s = p.s
		for c in s._queue:           # queued in Player._init before the hook could be set (tick-0 difficulty)
			rec.append([s.tick, c.duplicate(true)])
	var pop_start: int = s.colony.population()
	var pop_min := pop_start
	var drops: Array = []            # [{tick, day, pop, kind, hits}]
	var win_end := -1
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
		if cit_town:
			if s.tick == charter_at:
				s.net_out.call({"type": "econ_charter", "tick": s.tick})
		elif town:
			for b in bots:
				b.act(s, s.tick)
		else:
			if i % TB.THINK_TICKS == 0:
				p._think()
			Pathfind.fail_log.clear()
			p._hero()
			Pathfind.fail_log.clear()
		var call_before: bool = s.colony.night_call
		s.step()
		if call_before and not s.colony.night_call:
			drops.append({"tick": s.tick, "day": s.day, "pop": s.colony.population(),
				"kind": "dawn" if s.day_time < DAWN_WIN else "storm_end", "hits": 0})
			win_end = s.tick + DAWN_WIN
		if R.idle_free(s) > 0:
			hits += 1
		if exact_on:
			var v := int(colony_scr.get("idle_hits_dbg"))
			if v != last_dbg:
				hits_exact += 1
				last_dbg = v
				if first_hit < 0:
					first_hit = s.tick
				if s.tick <= win_end:
					drops[-1]["hits"] = int(drops[-1]["hits"]) + 1
		if s.tick % 64 == 0:
			s.events.clear()
			s.event_to.clear()   # (Sim.event: the parallel recipient list)
			if town or cit_town:
				Pathfind.fail_log.clear()
		if p != null:
			p._note()
		if s.tick % every == 0:
			var h: int = s.state_hash()
			hashes.append([s.tick, h])
			var pd := {}
			for pr in R.parts(s):
				pd[pr[0]] = pr[1]
			part_rows.append([s.tick, pd])
			pop_max = maxi(pop_max, s.colony.population())
			pop_min = mini(pop_min, s.colony.population())
			if s.tick % (every * 10) == 0:
				print("REC tick=%d hash=%d pop=%d cmds=%d idle_free_ticks=%d idle_budget_hits=%s" % [s.tick, h,
					s.colony.population(), rec.size(), hits, str(hits_exact) if exact_on else "na"])
	var end := {"tick": s.tick, "hash": s.state_hash(), "pop": s.colony.population(), "pop_max": pop_max,
		"idle_free_ticks": hits, "idle_budget_hits": hits_exact if exact_on else null,
		"first_exact_hit": first_hit if exact_on else null, "pop_start": pop_start, "pop_min": pop_min}
	var big := {"drops": 0, "dawns": 0, "with_hits": 0, "hits": 0}   # call drops at pop >= BIG_POP
	for d in drops:
		if int(d["pop"]) >= BIG_POP:
			big["drops"] = int(big["drops"]) + 1
			big["dawns"] = int(big["dawns"]) + (1 if d["kind"] == "dawn" else 0)
			big["with_hits"] = int(big["with_hits"]) + (1 if int(d["hits"]) > 0 else 0)
			big["hits"] = int(big["hits"]) + int(d["hits"])
	end["big_pop_drops"] = big
	if cit_town:
		var e = s.colony.econ
		end["charter_at"] = charter_at
		end["chartered"] = e != null and e.chartered()
		end["handover_firms"] = e.handover_firms().size() if e != null else 0
		end["cit_chartered"] = s.colony.cit_host != null and s.colony.cit_host.cit.chartered
		print("REC charter at=%d chartered=%s handover_firms=%d cit_chartered=%s" % [charter_at, str(end["chartered"]),
			int(end["handover_firms"]), str(end["cit_chartered"])])
	var doc := {"seed": sd, "start": start, "difficulty": Defs.Difficulty.CHILL, "ticks": ticks, "every": every,
		"cmds": rec, "hashes": hashes, "parts": part_rows, "end": end, "drops": drops,
		"made_by": "tools/lockstep_record.gd (%s)" % ("sandbox town, 2 lockstep bots" if town else ("citizens sandbox town, charter signed at tick %d" % charter_at if cit_town else "balance player, Chill")),
		"engine": Engine.get_version_info().string,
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
	for d in drops:
		print("REC dawn tick=%d day=%d kind=%s pop=%d idle_budget_hits=%s" % [d["tick"], d["day"], d["kind"], d["pop"],
			str(d["hits"]) if exact_on else "na"])
	print("REC dawns start=%s drops=%d pop_start=%d pop_min=%d pop_max=%d at_pop%d: drops=%d dawns=%d with_hits=%s hits=%s" % [
		start, drops.size(), pop_start, pop_min, pop_max, BIG_POP, big["drops"], big["dawns"],
		str(big["with_hits"]) if exact_on else "na", str(big["hits"]) if exact_on else "na"])
	print("REC end start=%s seed=%d ticks=%d cmds=%d hash=%d pop=%d pop_max=%d idle_free_ticks=%d idle_budget_hits=%s first_exact_hit=%s json_bytes=%d out=%s written=%s ms=%d" % [
		start, sd, s.tick, rec.size(), end.hash, end.pop, pop_max, hits, str(hits_exact) if exact_on else "na",
		str(first_hit) if exact_on else "na", text.length(), out, ok, Time.get_ticks_msec() - t0])
	quit(0 if ok else 1)
