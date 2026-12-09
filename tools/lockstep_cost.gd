extends SceneTree
## Lane lockstep: what multiplayer costs on a big colony. Plays the balance player MINUTES game minutes (headless),
## then times what lockstep adds: the desync hash (net/lockstep.gd state_hash, every HASH_EVERY turns), the join
## round trip (save -> JSON -> load) and the save's size raw / zstd (what a joiner downloads), and a turn run through
## the lockstep engine vs a plain Sim.step at the same speed.
## godot --headless --path . -s tools/lockstep_cost.gd [-- --seed=11 --minutes=150]

const Defs = preload("res://sim/defs.gd")
const TB = preload("res://tests/test_balance.gd")
const Lockstep = preload("res://net/lockstep.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Sim = preload("res://sim/sim.gd")

func _initialize() -> void:
	var sd := 11
	var minutes := 150
	for a in OS.get_cmdline_user_args():
		if String(a).begins_with("--seed="):
			sd = int(String(a).substr(7))
		elif String(a).begins_with("--minutes="):
			minutes = int(String(a).substr(10))
	var p = TB.Player.new(sd, Defs.Difficulty.CHILL)
	var s = p.s
	var ticks := minutes * 60 * Defs.TICK_RATE
	var t0 := Time.get_ticks_msec()
	for i in ticks:
		if i % TB.THINK_TICKS == 0:
			p._think()
		p._hero()
		s.step()
		if s.tick % 64 == 0:
			s.events.clear()
			s.event_to.clear()   # (Sim.event: the parallel recipient list)
	print("COST played seed %d, %d game min in %d ms: day %d pop %d buildings %d" % [sd, minutes, Time.get_ticks_msec() - t0,
		s.day, s.colony.population(), s.colony.buildings.size()])
	# Hash cost (best and worst of 20).
	var hs := PackedInt32Array()
	var h := 0
	for i in 20:
		var u := Time.get_ticks_usec()
		h = Lockstep.state_hash(s)
		hs.append(Time.get_ticks_usec() - u)
	hs.sort()
	var hs2 := PackedInt32Array()
	for i in 20:
		var u := Time.get_ticks_usec()
		s.state_hash()
		hs2.append(Time.get_ticks_usec() - u)
	hs2.sort()
	print("COST hash: lockstep %d us median (%d..%d), sim.state_hash alone %d us median; every %d turns = %.2f%% of a 1x second" % [
		hs[10], hs[0], hs[19], hs2[10], Lockstep.HASH_EVERY, 100.0 * hs[10] / 1e6 / (Lockstep.HASH_EVERY / 30.0)])
	# Round trip + sizes.
	var u0 := Time.get_ticks_usec()
	var text := SaveSystem.to_json(s, 1)
	var u1 := Time.get_ticks_usec()
	var s2 = Sim.new()
	var err := SaveSystem.from_json(text, s2)
	var u2 := Time.get_ticks_usec()
	var raw := text.to_utf8_buffer()
	var z := raw.compress(FileAccess.COMPRESSION_ZSTD)
	print("COST round trip: to_json %d ms, from_json %d ms (%s); save %d KB, zstd %d KB" % [(u1 - u0) / 1000, (u2 - u1) / 1000,
		"ok" if err == "" else err, raw.size() / 1024, z.size() / 1024])
	print("COST reload same hash: %s" % (Lockstep.state_hash(s2) == Lockstep.state_hash(s)))
	# Continue both copies 3000 ticks: does a loaded copy play on like the original? (single-player save/load parity;
	# multiplayer does not depend on it: every machine re-loads at a join)
	for i in 3000:
		s.step()
		s2.step()
	print("COST loaded copy plays on the same after 3000 ticks: %s" % (Lockstep.state_hash(s2) == Lockstep.state_hash(s)))
	# Turn cost through the engine vs plain steps (host alone, no network): 1800 turns each at the current speed.
	var ls = Lockstep.new()
	ls.pace = false
	ls.turns_per_advance = 1
	ls.start_host(s2, "x")
	var a0 := Time.get_ticks_usec()
	var ticks0: int = s2.tick
	for i in 1800:
		ls.advance(0.0)
	var a1 := Time.get_ticks_usec()
	var n_ticks: int = s2.tick - ticks0
	var b0 := Time.get_ticks_usec()
	for i in n_ticks:
		s.step()
	var b1 := Time.get_ticks_usec()
	print("COST %d ticks: through lockstep %d ms (incl. %d hashes), plain steps %d ms" % [n_ticks, (a1 - a0) / 1000,
		1800 / Lockstep.HASH_EVERY, (b1 - b0) / 1000])
	quit(0)
