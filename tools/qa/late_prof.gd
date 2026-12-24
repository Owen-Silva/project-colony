extends SceneTree
## lane late-prof (measuring only): what a big, late 6-player world costs per sim step. In process, no network, as
## fast as the machine goes. Citizens on, jobs off, Chill: the settings a new shared world gets (sun and weather off).
##   godot --headless --path . --script res://tools/qa/late_prof.gd -- mode=long out=DIR fam=40,35,30,25,20,15
##       days=32 wall=150 samples=5,15,30          play on, print one line a day, save the world at the sample days
##   ... -- mode=window save=DIR/save_d5.json ticks=9000 wall=20 label=d5 out=DIR [inst=1] [weather=1]
##       reload a save and play on; inst=1 (only on a checkout patched by late_prof_patch.py) adds function times
## "A step" is Sim.step() alone. The script's own orders (builds, walks, wars) are given between steps, untimed; the
## per-turn desync hashing a shared world does (lockstep _record, 1 turn = 1 step at 1x) is timed apart.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const DevCity = preload("res://sim/dev_city.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Acc = preload("res://tools/qa/late_prof_acc.gd")

const DAY := Defs.DAY_TICKS
const SEED := 20261222
const KINDS := ["house", "farm", "house", "woodcutter", "house", "quarry", "house", "sawmill", "house", "storage",
	"house", "forager"]
const BUCKETS := ["commands", "creatures.refresh", "heroes", "clock+weather", "creatures+army", "colonies", "rest"]

var a := {}
var out_dir := "."
var inst := false
var names: Array = []
var placed := 0
var asked := 0

func _arg(k: String, d: String) -> String:
	return String(a.get(k, d))

func _init() -> void:
	for x in OS.get_cmdline_user_args():
		var kv := String(x).split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else "1"
	out_dir = _arg("out", "lp_out")
	DirAccess.make_dir_recursive_absolute(out_dir)
	if _arg("mode", "long") == "long":
		_long()
	else:
		_window()
	quit(0)

# --- The world --------------------------------------------------------------------------------------------------

func _mem() -> String:
	var rss := 0
	var peak := 0
	var f := FileAccess.open("/proc/self/status", FileAccess.READ)
	if f != null:
		for i in 80:
			var ln := f.get_line()
			if ln.begins_with("VmRSS:"):
				rss = int(ln.get_slice(":", 1).strip_edges().get_slice(" ", 0))
			elif ln.begins_with("VmHWM:"):
				peak = int(ln.get_slice(":", 1).strip_edges().get_slice(" ", 0))
	return "rss=%dMB peak_rss=%dMB godot_static=%dMB" % [rss / 1024, peak / 1024, OS.get_static_memory_usage() / 1048576]

func _counts(s) -> String:
	var pop: Array = []
	var bld := 0
	var agents := 0
	for p in s.players:
		pop.append(p.colony.population())
		bld += p.colony.buildings.size()
		agents += p.colony.agents.size()
	var alive := 0
	var civs := 0
	if s.civs != null and s.civs.life != null:
		for cid in s.civs.life.ids:
			civs += 1
			if s.civs.life.civ[cid].alive:
				alive += 1
	var wars := 0
	if s.diplo != null:
		for k in s.diplo.rows:
			if int(s.diplo.rows[k][Diplo.WAR]) == 1:
				wars += 1
	var units := 0
	var mine := 0    # units of the players' own factions (the militia of _raid_each_other)
	if s.army != null:
		var facs: Array = []
		for pid in s.players.size():
			facs.append(AD.player_faction(pid))
		for q in s.army.snapshot().get("squads", []):
			units += int(q.get("n", 0))
			if facs.has(int(q.get("faction", -1))):
				mine += int(q.get("n", 0))
	return "pop=%s buildings=%d agents=%d civs_alive=%d/%d civ_wars=%d marching=%d soldiers=%d (players' %d) creatures=%d" % [
		str(pop), bld, agents, alive, civs, wars, s.civ_war.rows.size() if s.civ_war != null else 0, units, mine,
		s.creatures.list.size()]

func _make(fams: Array):
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(SEED & 0x7fffffff, -1, -1, Sim.GEN_GAME)
	s.enqueue(Commands.set_difficulty(0, 1))
	for i in 3:
		s.step()
	for i in range(1, fams.size()):
		if s.add_player("Friend%d" % i, "", i) == null:
			print("LP no landing site for player %d" % i)
		for j in 3:
			s.step()
	for pid in s.players.size():
		var t0 := Time.get_ticks_msec()
		var p = s.players[pid]
		if p != s._act:
			s._enter_player(p)
		var r: Dictionary = DevCity.setup_new(s, int(fams[pid]), true)
		print("LP town pid=%d families=%d people=%s placed=%s missed=%d econ_days=%s charter='%s' ms=%d" % [pid,
			int(fams[pid]), str(r.get("people", 0)), str(r.get("placed", 0)), (r.get("missed", []) as Array).size(),
			str(r.get("econ_days", 0)), str(r.get("charter", "")), Time.get_ticks_msec() - t0])
	if s._acting != 0:
		s._leave_player()
	else:
		s._flush_hero()
	s.speed = 1
	return s

# --- The players and the wars (a pure function of the state and the tick, so a reload replays it) ----------------

func _send(s, pid: int, cmd: Dictionary) -> void:
	cmd["by"] = pid
	asked += 1
	s.enqueue(cmd)

func _spot(s, pid: int, kind: String, near: Vector2i, salt: int) -> Vector2i:
	for r in range(4, 46, 2):
		for i in 24:
			var ang := TAU * float((i + salt) % 24) / 24.0
			var p := near + Vector2i(roundi(r * cos(ang)), roundi(r * sin(ang)))
			if s.placement_error_for(kind, p.x, p.y, pid) == "":
				return p
	return Vector2i(-1, -1)

func _drive(s) -> void:
	var t: int = s.tick
	for pid in s.players.size():
		var c = s.players[pid].colony
		var home: Vector2i = c.home
		var k: int = t + pid * 137
		if k % 600 == 0:
			var dirs := [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]
			var d: Vector2i = dirs[(k / 600 + pid) % 4]
			_send(s, pid, Commands.move(t, d.x, d.y, "walk"))
		elif k % 600 == 90:
			_send(s, pid, Commands.move(t, 0, 0))
		if k % 2400 == 60:
			var kind: String = KINDS[(k / 2400 + pid) % KINDS.size()]
			_send(s, pid, Commands.cheat(t, "give", ["logs", 60], pid))
			_send(s, pid, Commands.cheat(t, "give", ["stone", 30], pid))
			_send(s, pid, Commands.cheat(t, "give", ["planks", 30], pid))
			var spot := _spot(s, pid, kind, home, (k / 2400) * 5)
			if spot.x >= 0:
				placed += 1
				_send(s, pid, Commands.place(t, kind, spot.x, spot.y))
		if k % 3000 == 900:
			var n := 0
			for b in c.buildings:
				if bool(b.get("done", false)) and int(Defs.BUILDINGS.get(String(b.kind), {}).get("cap", 0)) > 0 \
						and int(b.workers) == 0:
					_send(s, pid, Commands.set_workers(t, int(b.id), 2))
					n += 1
					if n >= 3:
						break
		if k % 4500 == 2000:
			var hx: Vector2i = s.hero_tile_for(pid)
			_send(s, pid, Commands.gather(t, hx.x + 2, hx.y + 1))
	if t >= 2 * DAY + 600 and t % DAY == 600:
		_wars(s)
	if t >= 2 * DAY + 600 and t % (DAY / 2) == 4200:
		_raid_each_other(s)

## From day 3: each player meets the nearest civ on their land and is at war with it (set straight into the diplomacy
## rows, grudge at the top so it does not cool at once); from there civ_war marches as in the game.
func _wars(s) -> void:
	if s.diplo == null:
		_send(s, 0, Commands.diplo_offer(s.tick, int(s.civs.life.ids[0]), [{"k": Diplo.KINDS[0], "s": 0, "n": 0}], 10))
		return
	var made := 0
	for pid in s.players.size():
		var col = s.players[pid].colony
		var have := false
		for key in s.diplo.rows:
			if int(key) % 8 == pid and int(s.diplo.rows[key][Diplo.WAR]) == 1:
				have = true
		if have:
			continue
		var best := -1
		var bd := 1 << 30
		for cid in s.civs.life.ids:
			if not s.civs.life.civ[cid].alive or not s.civ_war._reachable(s, cid, pid):
				continue
			var c = s.civs.life.civ[cid]
			var d := int(absi(Defs.wrap_dx(c.x, col.home.x)) + absi(int(c.y) - col.home.y))
			if d < bd:
				bd = d
				best = cid
		if best < 0:
			continue
		var p = s.players[pid]
		if p != s._act:
			s._enter_player(p)
		if p.trade != null:
			p.trade.meet(s, best, "explored")
		var w: Array = s.diplo._row(s, best, pid)
		w[Diplo.GRUDGE] = 1000
		w[Diplo.ST] = -100
		w[Diplo.WAR] = 1
		made += 1
	if s._acting != 0:
		s._leave_player()
	s.diplo._after(s, s.tick)
	if made > 0:
		print("LP wars: tick %d, %d new civ wars" % [s.tick, made])

## PvP: militia for every other colony, sent at the next colony's home; next half day more of them.
func _raid_each_other(s) -> void:
	var n: int = s.players.size()
	var turn: int = s.tick / (DAY / 2)
	for pid in n:
		if pid % 2 != turn % 2:
			continue
		var fac := AD.player_faction(pid)
		var h: Vector2i = s.players[pid].colony.home
		var mine: Array = []
		var alive := 0
		if s.army != null:
			for q in s.army.snapshot().get("squads", []):
				if int(q.get("faction", -1)) == fac and int(q.get("n", 0)) > 0:
					mine.append(int(q.get("id", -1)))
					alive += int(q.get("n", 0))
		if alive < 24:    # a WORLD command: only the host's is admitted, so no "by" (the faction says whose men)
			s.enqueue(CA.army_spawn(s.tick, "militia", fac, h.x + 4, h.y + 4, 12, -2))
		if not mine.is_empty():
			var tgt: Vector2i = s.players[(pid + 1) % n].colony.home
			_send(s, pid, Commands.army_order(s.tick, mine, "engage", tgt.x, tgt.y))

# --- Timing -----------------------------------------------------------------------------------------------------

static func _pct(v: PackedInt64Array, f: float) -> float:
	return v[mini(v.size() - 1, int(v.size() * f))] / 1000.0 if v.size() > 0 else 0.0

static func _stats(v: PackedInt64Array) -> String:
	if v.is_empty():
		return "n=0"
	var s := v.duplicate()
	s.sort()
	var sum := 0
	var over := 0
	var over11 := 0
	for x in s:
		sum += x
		over += 1 if x > 33333 else 0
		over11 += 1 if x > 11111 else 0
	return "n=%d avg=%.2fms p50=%.2f p95=%.2f p99=%.2f max=%.1f over33ms=%d over11ms=%d" % [s.size(),
		sum / 1000.0 / s.size(), _pct(s, 0.5), _pct(s, 0.95), _pct(s, 0.99), s[s.size() - 1] / 1000.0, over, over11]

func _phase(t: int) -> String:
	return "tick=%d day=%d in_day=%d mod750=%d mod300=%d mod30=%d" % [t, t / DAY + 1, t % DAY, t % 750, t % 300, t % 30]

func _keep(top: Array, n: int, us: int, text: Callable) -> void:
	if top.size() < n or us > int(top[top.size() - 1][0]):
		top.append([us, text.call()])
		top.sort_custom(func(x, y): return int(x[0]) > int(y[0]))
		if top.size() > n:
			top.pop_back()

func _buckets() -> String:
	var out: Array = []
	for i in BUCKETS.size():
		if Sim.prof[i] >= 1000:
			out.append("%s=%.1f" % [BUCKETS[i], Sim.prof[i] / 1000.0])
	return " ".join(out) + " (ms)"

# --- Sample: what a save and a join cost here -------------------------------------------------------------------

func _sample(s, tag: String, keep_file: bool) -> void:
	var t0 := Time.get_ticks_usec()
	var text := SaveSystem.to_json(s, 0)
	var t1 := Time.get_ticks_usec()
	var raw := text.to_utf8_buffer()
	var z := raw.compress(FileAccess.COMPRESSION_ZSTD)
	var t2 := Time.get_ticks_usec()
	if keep_file:
		var f := FileAccess.open(out_dir + "/save_%s.json" % tag, FileAccess.WRITE)
		f.store_string(text)
		f.close()
	var t3 := Time.get_ticks_usec()
	var s2 = Sim.new()
	var err := SaveSystem.from_json(text, s2)
	var t4 := Time.get_ticks_usec()
	var h1 := Lockstep.state_hash(s)
	var t5 := Time.get_ticks_usec()
	var h2 := Lockstep.state_hash(s2) if err == "" else 0
	print("LP sample %s: save_json=%dKB zstd=%dKB to_json=%.0fms utf8+zstd=%.0fms file_write=%.0fms from_json=%.0fms state_hash=%.0fms reload_%s err='%s'" % [
		tag, raw.size() / 1024, z.size() / 1024, (t1 - t0) / 1000.0, (t2 - t1) / 1000.0, (t3 - t2) / 1000.0,
		(t4 - t3) / 1000.0, (t5 - t4) / 1000.0, "same_hash" if h1 == h2 else "HASH_DIFFERS", err])
	print("LP sample %s counts: %s" % [tag, _counts(s)])
	var d: Dictionary = s.to_dict()
	var parts: Array = []
	for k in d:
		parts.append([JSON.stringify(d[k]).length(), String(k)])
	parts.sort_custom(func(x, y): return int(x[0]) > int(y[0]))
	var line: Array = []
	for i in mini(10, parts.size()):
		line.append("%s=%dKB" % [parts[i][1], int(parts[i][0]) / 1024])
	print("LP sample %s biggest save keys: %s" % [tag, " ".join(line)])
	print("LP sample %s mem (a second world loaded beside the first): %s" % [tag, _mem()])

# --- Long run ---------------------------------------------------------------------------------------------------

func _long() -> void:
	var fams: Array = []
	for x in _arg("fam", "40,35,30,25,20,15").split(","):
		fams.append(int(x))
	var days := int(_arg("days", "32"))
	var wall := float(_arg("wall", "150")) * 60000.0
	var samples: Array = []
	for x in _arg("samples", "5,15,30").split(","):
		samples.append(int(x))
	var t_start := Time.get_ticks_msec()
	var s = _make(fams)
	print("LP world made in %d ms: %s" % [Time.get_ticks_msec() - t_start, _counts(s)])
	print("LP mem at start: %s" % _mem())
	t_start = Time.get_ticks_msec()
	Sim.prof_on = true
	var top: Array = []
	var day_us := PackedInt64Array()
	var hash_us := PackedInt64Array()
	var sum_b := PackedInt64Array([0, 0, 0, 0, 0, 0, 0])
	var first_tick: int = s.tick
	while s.tick < days * DAY and Time.get_ticks_msec() - t_start < wall:
		_drive(s)
		var tick: int = s.tick
		var t0 := Time.get_ticks_usec()
		s.step()
		var dt := Time.get_ticks_usec() - t0
		t0 = Time.get_ticks_usec()
		var nm := Lockstep.slice_pick(s, tick)
		Lockstep.slice_hash(s, nm)
		Lockstep.pulse(s)
		var hu := Time.get_ticks_usec() - t0
		day_us.append(dt)
		hash_us.append(hu)
		for i in 7:
			sum_b[i] += Sim.prof[i]
		if tick - first_tick > 30:
			_keep(top, 30, dt, func(): return "%s %s" % [_phase(tick), _buckets()])
		if hu > 20000:
			print("LP slow turn hash %.1fms slice=%s tick=%d" % [hu / 1000.0, nm, tick])
		if s.paused:
			s.paused = false
		var day: int = s.tick / DAY + 1
		if s.tick % DAY == DAY - 1500 and samples.has(day):
			Sim.prof_on = false
			_sample(s, "d%d" % day, true)
			Sim.prof_on = true
		if s.tick % DAY == 0 or (s.tick - first_tick) % 4500 == 0:
			var full: bool = s.tick % DAY == 0
			var b: Array = []
			for i in 7:
				b.append("%s=%.2f" % [BUCKETS[i], sum_b[i] / 1000.0 / maxi(1, day_us.size())])
			print("LP %s %d (tick %d, wall %.1f min) step: %s" % ["day" if full else "part", s.tick / DAY + (0 if full else 1),
				s.tick, (Time.get_ticks_msec() - t_start) / 60000.0, _stats(day_us)])
			if full:
				print("LP day %d buckets avg ms: %s" % [s.tick / DAY, " ".join(b)])
				print("LP day %d turn hash: %s" % [s.tick / DAY, _stats(hash_us)])
				print("LP day %d counts: %s orders=%d placed=%d" % [s.tick / DAY, _counts(s), asked, placed])
				print("LP day %d %s" % [s.tick / DAY, _mem()])
				day_us = PackedInt64Array()
				hash_us = PackedInt64Array()
				sum_b.fill(0)
	print("LP long run end: tick=%d day=%.2f wall=%.1fmin part-day step: %s" % [s.tick, float(s.tick) / DAY,
		(Time.get_ticks_msec() - t_start) / 60000.0, _stats(day_us)])
	Sim.prof_on = false
	_sample(s, "last", true)
	print("LP the 30 longest steps of the long run (Sim.prof buckets):")
	for e in top:
		print("LP worst %.1fms %s" % [int(e[0]) / 1000.0, e[1]])
	print("LP state_hash end %d" % Lockstep.state_hash(s))

# --- Window: reload a save, play on -----------------------------------------------------------------------------

func _window() -> void:
	var label := _arg("label", "w")
	inst = _arg("inst", "0") == "1"
	var ticks := int(_arg("ticks", "9000"))
	var wall := float(_arg("wall", "30")) * 60000.0
	var text := FileAccess.get_file_as_string(_arg("save", ""))
	if text == "":
		print("LP window %s: no save at %s" % [label, _arg("save", "")])
		return
	var s = Sim.new()
	var err := SaveSystem.from_json(text, s)
	if err != "":
		print("LP window %s: load failed: %s" % [label, err])
		return
	if _arg("weather", "0") == "1":
		s.enqueue(Commands.cheat(s.tick, "weather", ["on"], 0))
	var tag := "%s %s" % [label, "probed" if inst else "plain"]
	print("LP window %s: from tick %d, %s" % [tag, s.tick, _counts(s)])
	var cal := [0.0, 0.0]
	if inst:
		names = JSON.parse_string(FileAccess.get_file_as_string("res://tools/qa/late_prof_names.json"))
		cal = Acc.calibrate()
		print("LP window %s: probe cost per call: inside %.3fus, outside %.3fus" % [tag, cal[0], cal[1]])
	var us := PackedInt64Array()
	var hash_us := PackedInt64Array()
	var top: Array = []
	var first: int = s.tick
	var t_start := Time.get_ticks_msec()
	var hashes: Array = []
	while s.tick - first < ticks and Time.get_ticks_msec() - t_start < wall:
		_drive(s)
		var tick: int = s.tick
		Acc.on = inst
		var t0 := Time.get_ticks_usec()
		s.step()
		var dt := Time.get_ticks_usec() - t0
		Acc.on = false
		t0 = Time.get_ticks_usec()
		Lockstep.slice_hash(s, Lockstep.slice_pick(s, tick))
		Lockstep.pulse(s)
		hash_us.append(Time.get_ticks_usec() - t0)
		us.append(dt)
		if inst:
			_keep(top, 10, dt, _tick_text.bind(tick))
			Acc.end_tick()
		else:
			_keep(top, 10, dt, func(): return _phase(tick))
		if s.paused:
			s.paused = false
		if (s.tick - first) % 1500 == 0 or s.tick - first == ticks:
			var h := Lockstep.state_hash(s)
			hashes.append([s.tick - first, h])
			print("LP hash %s +%d %d | %s" % [label, s.tick - first, h, "probed" if inst else "plain"])
	print("LP window %s: %d ticks, step: %s" % [tag, us.size(), _stats(us)])
	print("LP window %s: turn hash: %s" % [tag, _stats(hash_us)])
	print("LP window %s: end %s | %s" % [tag, _counts(s), _mem()])
	for e in top:
		print("LP window %s worst %.1fms %s" % [tag, int(e[0]) / 1000.0, e[1]])
	if inst:
		_table(tag, us, cal)

func _adj(f: int, cal: Array) -> float:
	return float(Acc.self_us[f]) - float(Acc.calls[f]) * cal[0] - float(Acc.kids[f]) * cal[1]

func _tick_text(tick: int) -> String:
	var v: Array = []
	for f in Acc.touched:
		v.append([int(Acc.tick_self[f]), f])
	v.sort_custom(func(x, y): return x[0] > y[0])
	var parts: Array = []
	for i in mini(8, v.size()):
		parts.append("%s=%.1f" % [names[v[i][1]], v[i][0] / 1000.0])
	return "%s :: %s" % [_phase(tick), " | ".join(parts)]

func _table(tag: String, us: PackedInt64Array, cal: Array) -> void:
	var n := maxi(1, us.size())
	var total := 0.0
	var rows: Array = []
	var files := {}
	for f in range(1, names.size()):
		if int(Acc.calls[f]) == 0:
			continue
		var v := maxf(0.0, _adj(f, cal))
		total += v
		rows.append([v, f])
		var file := String(names[f]).get_slice(":", 0)
		files[file] = float(files.get(file, 0.0)) + v
	rows.sort_custom(func(x, y): return x[0] > y[0])
	print("LP table %s: self time less probe cost, sum %.0f us/step (percent is of that sum)" % [tag, total / n])
	for i in mini(45, rows.size()):
		var f: int = rows[i][1]
		print("LP fn %s #%02d %8.1f us/step %5.1f%% calls/step=%9.2f incl=%8.1f %s" % [tag, i + 1, rows[i][0] / n,
			100.0 * rows[i][0] / maxf(1.0, total), float(Acc.calls[f]) / n, float(Acc.incl_us[f]) / n, names[f]])
	var fl: Array = []
	for k in files:
		fl.append([files[k], k])
	fl.sort_custom(func(x, y): return x[0] > y[0])
	for i in mini(20, fl.size()):
		print("LP file %s %8.1f us/step %5.1f%% %s" % [tag, fl[i][0] / n, 100.0 * fl[i][0] / maxf(1.0, total), fl[i][1]])
	var all: Array = []
	for f in range(1, names.size()):
		if int(Acc.calls[f]) > 0:
			all.append("%s\t%d\t%d\t%d\t%d" % [names[f], int(Acc.calls[f]), int(Acc.self_us[f]), int(Acc.incl_us[f]),
				int(Acc.kids[f])])
	var out := FileAccess.open(out_dir + "/fn_%s.tsv" % tag.replace(" ", "_"), FileAccess.WRITE)
	out.store_string("name\tcalls\tself_us\tincl_us\tkids\n" + "\n".join(all))
