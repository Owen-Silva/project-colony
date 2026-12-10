extends SceneTree
## Lane lockstep: what multiplayer costs at 2 and at 6 colonies. Plays the balance player MINUTES game minutes
## (headless), then adds colonies (Sim.add_player) up to 2, lets the world run SETTLE game minutes, measures; then
## (same world, continued) up to 6, settles, measures again. Per colony count:
##   the join round trip exactly as net/lockstep.gd _round_trip (SaveSystem.to_json -> Sim.new -> from_json): best and
##   median of REPS reps, the save's size raw / zstd (what net/session.gd sends a joiner);
##   the sliced per-turn hash: a host-only Lockstep (no pacing, one turn per advance) runs TURNS turns and ls.hash_us
##   (that turn's slice + pulse hashing) is read after every turn: mean, p99, max; plus the full Lockstep.state_hash
##   median for comparison.
## One line per count: "COST n=<N> colonies=<players> round_trip_ms=... save_kb=... zstd_kb=... hash_us_mean=...
## hash_us_max=... full_hash_us=... turns=...", extras on "cost-extra" lines, last "COST VERDICT ok|BAD".
## godot --headless --path . -s tools/lockstep_cost.gd [-- --seed=11 --minutes=150 --settle=5 --turns=3000 --reps=5]

const Defs = preload("res://sim/defs.gd")
const TB = preload("res://tests/test_balance.gd")
const Lockstep = preload("res://net/lockstep.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Sim = preload("res://sim/sim.gd")

const NAMES := ["Sam", "Ada", "Bo", "Cy", "Di"]
const CIVS := ["Free Folk", "Riverfolk", "Hill Clans", "Marsh Kin", "Sea Wardens"]

var p          # TB.Player
var s          # its Sim
var bad: Array = []

func _arg(name: String, def: int) -> int:
	for a in OS.get_cmdline_user_args():
		if String(a).begins_with("--" + name + "="):
			return int(String(a).substr(name.length() + 3))
	return def

func _play(ticks: int) -> void:
	for i in ticks:
		if i % TB.THINK_TICKS == 0:
			p._think()
		p._hero()
		s.step()
		if s.tick % 64 == 0:
			s.events.clear()
			s.event_to.clear()   # (Sim.event: the parallel recipient list)

func _add_up_to(n: int) -> void:
	while s.players.size() < n:
		var k: int = s.players.size()
		var nm: String = NAMES[(k - 1) % NAMES.size()]
		var civ: String = CIVS[(k - 1) % CIVS.size()]
		var np = s.add_player(nm, civ, k)
		var how := "pick_landing"
		if np == null:
			# As tests/test_mp_core.gd _duo: land explicitly ~400 tiles further east per extra colony.
			var h: Vector2i = s.players[0].colony.home
			var at: Vector2i = s.find_landing(posmod(h.x + 400 * k, Defs.WORLD_W), h.y)
			np = s.add_player(nm, civ, k, at)
			how = "fallback at %s" % at
		if np == null:
			bad.append("add_player %d returned null" % k)
			print("cost-extra add_player %d FAILED (pick_landing and fallback)" % k)
			return
		print("cost-extra added pid %d %s (%s) via %s, home %s, pop %d" % [k, nm, civ, how, np.colony.home,
			np.colony.population()])

func _median(a: Array) -> float:
	var b := a.duplicate()
	b.sort()
	return float(b[b.size() / 2])

func _measure(n: int, turns: int, reps: int) -> void:
	var colonies: int = s.players.size()
	if colonies != n:
		bad.append("n=%d: players %d" % [n, colonies])
	var pops: Array = []
	for q in s.players:
		pops.append(q.colony.population() if q.colony != null else -1)
	print("cost-extra n=%d players=%d tick %d day %d pops %s" % [n, colonies, s.tick, s.day, pops])
	# (1) Join round trip, as Lockstep._round_trip.
	var tj: Array = []
	var fj: Array = []
	var tot: Array = []
	var text := ""
	var err := ""
	var s2 = null
	for r in reps:
		var u0 := Time.get_ticks_usec()
		text = SaveSystem.to_json(s, 1)
		var u1 := Time.get_ticks_usec()
		s2 = Sim.new()
		err = SaveSystem.from_json(text, s2)
		var u2 := Time.get_ticks_usec()
		tj.append((u1 - u0) / 1000.0)
		fj.append((u2 - u1) / 1000.0)
		tot.append((u2 - u0) / 1000.0)
		if err != "":
			bad.append("n=%d: from_json: %s" % [n, err])
			break
	var raw := text.to_utf8_buffer()
	var z := raw.compress(FileAccess.COMPRESSION_ZSTD)
	var same := "n/a"
	var loaded_players := -1
	if err == "" and s2 != null:
		same = str(Lockstep.state_hash(s2) == Lockstep.state_hash(s))
		loaded_players = s2.players.size()
		if loaded_players != colonies:
			bad.append("n=%d: loaded players %d" % [n, loaded_players])
	tot.sort()
	print("cost-extra n=%d round trip best %.0f ms, median %.0f ms over %d reps; load %s; loaded players %d; reload same hash %s" % [
		n, tot[0], _median(tot), tot.size(), "ok" if err == "" else err, loaded_players, same])
	# Full hash for comparison (median of reps).
	var fh: Array = []
	for r in reps:
		var u := Time.get_ticks_usec()
		Lockstep.state_hash(s)
		fh.append(Time.get_ticks_usec() - u)
	# (2) Sliced per-turn hash through a host-only Lockstep.
	var ls = Lockstep.new()
	ls.pace = false
	ls.turns_per_advance = 1
	ls.start_host(s, "x", 0)
	var hu := PackedInt32Array()
	var turn_us := PackedInt32Array()
	var t0: int = s.tick
	for i in turns:
		var a0 := Time.get_ticks_usec()
		ls.advance(0.0)
		turn_us.append(Time.get_ticks_usec() - a0)
		hu.append(ls.hash_us)
		if s.tick % 64 == 0:
			s.events.clear()
			s.event_to.clear()
	if ls.sim != s:
		bad.append("n=%d: lockstep replaced the sim (no join expected)" % n)
	if ls.stopped != "":
		bad.append("n=%d: lockstep stopped: %s" % [n, ls.stopped])
	var ran: int = ls.turns_run
	ls.stop()
	var sum := 0
	for v in hu:
		sum += v
	var mean := float(sum) / maxi(1, hu.size())
	var hs := hu.duplicate()
	hs.sort()
	var p99: int = hs[mini(hs.size() - 1, int(hs.size() * 0.99))] if hs.size() > 0 else 0
	var tsum := 0
	for v in turn_us:
		tsum += v
	var ts := turn_us.duplicate()
	ts.sort()
	if ran != turns:
		bad.append("n=%d: ran %d of %d turns" % [n, ran, turns])
	print("cost-extra n=%d hash_us p99 %d, ls.hash_us_max %d; slices per cycle %d; turn (advance) us mean %.0f p99 %d max %d; ticks %d; paused %s" % [
		n, p99, ls.hash_us_max, Lockstep.slice_names(s).size(), float(tsum) / maxi(1, ts.size()),
		ts[mini(ts.size() - 1, int(ts.size() * 0.99))], ts[ts.size() - 1], s.tick - t0, s.paused])
	print("COST n=%d colonies=%d round_trip_ms=%.0f (to_json %.0f + from_json %.0f) save_kb=%d zstd_kb=%d hash_us_mean=%.1f hash_us_max=%d full_hash_us=%.0f turns=%d" % [
		n, colonies, _median(tot), _median(tj), _median(fj), raw.size() / 1024, z.size() / 1024, mean,
		hs[hs.size() - 1] if hs.size() > 0 else 0, _median(fh), ran])

func _initialize() -> void:
	var sd := _arg("seed", 11)
	var minutes := _arg("minutes", 150)
	var settle := _arg("settle", 5)
	var turns := _arg("turns", 3000)
	var reps := _arg("reps", 5)
	p = TB.Player.new(sd, Defs.Difficulty.CHILL)
	s = p.s
	var t0 := Time.get_ticks_msec()
	_play(minutes * 60 * Defs.TICK_RATE)
	print("cost-extra played seed %d, %d game min in %d ms: day %d pop %d buildings %d players %d" % [sd, minutes,
		Time.get_ticks_msec() - t0, s.day, s.colony.population(), s.colony.buildings.size(), s.players.size()])
	for n in [2, 6]:
		_add_up_to(n)
		var t1 := Time.get_ticks_msec()
		_play(settle * 60 * Defs.TICK_RATE)
		print("cost-extra n=%d settled %d game min in %d ms" % [n, settle, Time.get_ticks_msec() - t1])
		_measure(n, turns, reps)
	if bad.is_empty():
		print("COST VERDICT ok")
	else:
		print("COST VERDICT BAD: %s" % "; ".join(PackedStringArray(bad)))
	quit(0 if bad.is_empty() else 1)
