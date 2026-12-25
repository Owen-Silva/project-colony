extends SceneTree
## Lane fs-perf: headless big-town bench for the friends-server build. Grows a fixed-seed multiplayer world (BT_PLAYERS
## colonies, BT_POP colonists in total, spread evenly) with a plain bot-style town each (storages, farms, foragers,
## woodcutters, a quarry, a sawmill, campfires and enough houses for everyone), then steps it through one day and night
## and prints the per-tick cost of day ticks, dusk ticks and night ticks (grouped into lockstep turns at the top speed,
## TURN_STEPS ticks a turn), plus the modelled wall time of the whole night at that speed. Lane sun-l2: the v021 sleep
## vote (30 ticks a turn) is retired, a shared world never skips the night, so 3x is the most a night turn steps.
## Runs on any tree that has the multiplayer sim (base and head of an A/B: tools/cloud_bigtown_bench.sh).
##   godot --headless --path . -s tools/bigtown_bench.gd      env: BT_POP (300) BT_PLAYERS (4) BT_SEED (77)
##     BT_WARM (1800 ticks after setup, unmeasured) BT_PROF=1 (Sim.prof / Colony.prof parts, per tick; adds timing cost)
## Lines (judge by these):
##   BT setup pop= players= bld= setup_ms=
##   BT day   n= avg_us= p95_us= max_us=       (from the end of warm-up to the dusk call)
##   BT dusk  n= avg_us= p95_us= max_us=       (the dusk call to nightfall: everyone walks home)
##   BT night n= avg_us= p95_us= max_us= turn_avg_ms= turn_p95_ms= turn_max_ms= sim_ms=   (nightfall to dawn)
##   BT skip  wall_s= floor_s= slow_turns=     (the night at 3x; lockstep model: turn k may start at k/30 s or when
##                                              turn k-1 ended, whichever is later; floor = turns/30 s, no lag)
##   BT slices n= avg_us= max_us= max= pulse_us=  (lockstep per-turn record cost: slice_hash per slice, pulse)
##   BT charter hall= why= chartered=         (BT_CHARTER=1: the first town has signed, its colony key `econ` is there)
##   BT walls n=                                (BT_WALLS=<pieces>: that many wall pieces around the towns; 0 = none)
##   BT family <slices of one kind> n= first_us= us= slice=   (the dearest slice: its first hash, and its best of 9)
##   BT spike us= tick= m30= m150= day_time= [phases | branches]  (the SPIKE_K slowest day ticks)
##   BT end   pop= tick= hash=                 (same seed = same hash; base and head must print the same hash)
##   BT prof  <phase>=us/tick ...              (BT_PROF=1 only)

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")

const TURN_STEPS := 3            # sim ticks per lockstep turn at the top speed (3x); lane sun-l2: was the vote's 30
const TURN_US := 1000000.0 / 30.0
const SPIKE_K := 6
const SIM_PARTS := ["cmds", "cr_refresh", "heroes", "clock", "cr_army", "colonies", "rest"]
const COL_PARTS := ["sec_block", "s3", "agents", "col_total"]

var prof := false
var sim_acc := PackedInt64Array([0, 0, 0, 0, 0, 0, 0])
var col_acc := PackedInt64Array([0, 0, 0, 0])
var prof_n := 0

func _init() -> void:
	var pop := _env_int("BT_POP", 300)
	var np := _env_int("BT_PLAYERS", 4)
	var seed_ := _env_int("BT_SEED", 77)
	var warm := _env_int("BT_WARM", 1800)
	prof = OS.get_environment("BT_PROF") == "1"
	var t0 := Time.get_ticks_msec()
	var s = Sim.new()
	s.new_game(seed_)
	for i in np - 1:
		if s.add_player("P%d" % (i + 1), "Free Folk", (i + 1) % 6) == null:
			print("BT no landing for player %d" % (i + 1))
			quit(1)
			return
	var bld := 0
	for pid in np:
		var want: int = pop / np + (1 if pid < pop % np else 0)
		bld += _build_town(s.players[pid].colony, want)
	_walls(s, _env_int("BT_WALLS", 0))
	if _env_int("BT_CHARTER", 0) == 1:
		_charter(s)
	var have := 0
	for p in s.players:
		have += int(p.colony.population())
	print("BT setup pop=%d players=%d bld=%d setup_ms=%d day_time=%d" % [have, np, bld, Time.get_ticks_msec() - t0, s.day_time])
	for i in warm:
		s.step()
	if _env_int("BT_CLOSED", 0) == 1:   # lane closed-in: what one colonist shut in costs, and nothing else
		load("res://tools/qa/closed_cost.gd").new().run(s)
		quit()
		return
	if prof:
		Sim.prof_on = true
		Colony.prof_on = true
		_xp_reset()
	var dusk_at: int = Defs.NIGHT_START - Defs.DUSK_CALL
	var day := PackedInt64Array()
	var dusk := PackedInt64Array()
	var spikes: Array = []   # the SPIKE_K slowest day ticks: [us, tick, day_time, sim prof parts, colony xprof delta]
	var has_xp: bool = (load("res://sim/colony.gd") as Script).get_script_constant_map().has("XP_NAMES")
	while s.day_time < Defs.NIGHT_START:
		var tk: int = s.tick
		var dtm: int = s.day_time
		var xp0 = (load("res://sim/colony.gd") as Script).get("xp").duplicate() if prof and has_xp else null
		var u := Time.get_ticks_usec()
		s.step()
		var dt := Time.get_ticks_usec() - u
		if s.day_time <= dusk_at:
			day.append(dt)
			if spikes.size() < SPIKE_K or dt > spikes[spikes.size() - 1][0]:
				var xd = null
				if xp0 != null:
					var xp1: PackedInt64Array = (load("res://sim/colony.gd") as Script).get("xp")
					xd = PackedInt64Array()
					xd.resize(xp1.size())
					for j in xp1.size():
						xd[j] = xp1[j] - xp0[j]
				spikes.append([dt, tk, dtm, Sim.prof.duplicate() if prof else null, xd])
				spikes.sort_custom(func(x, y): return x[0] > y[0])
				if spikes.size() > SPIKE_K:
					spikes.resize(SPIKE_K)
		else:
			dusk.append(dt)
		_acc()
	_line("day", day)
	_line("dusk", dusk)
	_spikes(spikes)
	_prof_line("day")
	# Night: lockstep at the top speed steps TURN_STEPS ticks a turn until dawn (day_time wraps to 0).
	var night := PackedInt64Array()
	var turns := PackedInt64Array()
	var wall := 0.0
	var k := 0
	var slow := 0
	var cur := 0
	var n_in := 0
	var start_day: int = s.day
	while s.day == start_day:
		var u := Time.get_ticks_usec()
		s.step()
		var dt := Time.get_ticks_usec() - u
		night.append(dt)
		_acc()
		cur += dt
		n_in += 1
		if n_in == TURN_STEPS or s.day != start_day:
			turns.append(cur)
			wall = maxf(wall, k * TURN_US) + cur
			if cur > TURN_US:
				slow += 1
			k += 1
			cur = 0
			n_in = 0
	var tsum := 0
	for v in turns:
		tsum += v
	var ts := turns.duplicate()
	ts.sort()
	print("BT night n=%d %s turn_avg_ms=%.2f turn_p95_ms=%.2f turn_max_ms=%.2f sim_ms=%d" % [night.size(), _stats(night),
		tsum / 1000.0 / maxi(1, turns.size()), ts[int(ts.size() * 0.95)] / 1000.0, ts[ts.size() - 1] / 1000.0, tsum / 1000])
	print("BT skip wall_s=%.2f floor_s=%.2f slow_turns=%d turns=%d" % [wall / 1e6, k * TURN_US / 1e6, slow, k])
	_prof_line("night")
	have = 0
	for p in s.players:
		have += int(p.colony.population())
	_slices(s)
	print("BT end pop=%d tick=%d hash=%d" % [have, s.tick, s.state_hash()])
	quit(0)

## Lockstep's per-turn record (net/lockstep.gd _record): one slice hash a turn (in turn order) + the pulse. Times every
## slice once (read only: hashes, no sim change) and the pulse; a turn pays one slice + one pulse on top of its ticks.
func _slices(s) -> void:
	var L: Script = load("res://net/lockstep.gd")
	var names: Array = L.slice_names(s)
	var tot := 0
	var worst := ""
	var worst_us := 0
	var big: Array = []
	var fam := {}            # kind of slice -> [n, first us, best us, name]
	for nm in names:
		var t0 := Time.get_ticks_usec()
		L.slice_hash(s, nm)
		var dt := Time.get_ticks_usec() - t0
		tot += dt
		if dt > worst_us:
			worst_us = dt
			worst = nm
		if dt >= 500:
			big.append("%s=%d" % [nm, dt])
		var least := dt
		for i in 8:
			t0 = Time.get_ticks_usec()
			L.slice_hash(s, nm)
			least = mini(least, Time.get_ticks_usec() - t0)
		var ps: PackedStringArray = nm.split(":")
		var f: String = nm if ps[0] == "w" else ("p" if ps.size() == 1 else ps[1])
		var e: Array = fam.get_or_add(f, [0, 0, 0, ""])
		e[0] += 1
		e[1] = maxi(e[1], dt)
		if least > e[2]:
			e[2] = least
			e[3] = nm
	var fs: Array = fam.keys()
	fs.sort_custom(func(x, y): return fam[x][2] > fam[y][2])
	for f in fs:
		print("BT family %s n=%d first_us=%d us=%d slice=%s" % [f, fam[f][0], fam[f][1], fam[f][2], fam[f][3]])
	var t1 := Time.get_ticks_usec()
	for i in 100:
		L.pulse(s)
	var pulse_us := (Time.get_ticks_usec() - t1) / 100.0
	print("BT slices n=%d avg_us=%.0f max_us=%d max=%s pulse_us=%.1f big: %s" % [names.size(), tot / float(maxi(1, names.size())), worst_us, worst, pulse_us, " ".join(big)])

## The first town gets its hall and signs the charter, so that the slices have an `econ` to hash.
func _charter(s) -> void:
	var c = s.colony
	c.tech.unlock("civics")
	var at: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
	var hid: int = c.place_checked(Charter.KIND, at.x, at.y)
	if hid != 0:
		c.debug_complete(hid)
	print("BT charter hall=%d why='%s' chartered=%s" % [hid, Sandbox.charter(s), Charter.chartered(c)])

## `want` wall pieces, the same number around each town: rings from 12 tiles out, where a piece may stand.
func _walls(s, want: int) -> void:
	if want <= 0:
		return
	var n := 0
	for p in s.players:
		var c = p.colony
		var left: int = want / s.players.size()
		for off: Vector2i in c._rings(48):
			if left <= 0:
				break
			var d := maxi(absi(off.x), absi(off.y))
			if d < 12 or d % 3 != 0:
				continue
			if c.walls.place(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y, 0, 0, p.pid) == "":
				left -= 1
				n += 1
	print("BT walls n=%d" % n)

## The slowest day ticks: which tick (mod 30 / mod 150 / day_time) and, with BT_PROF=1, the Sim phases (us) and the
## colony branches that ran on it (us/calls, all colonies).
func _spikes(sp: Array) -> void:
	for e in sp:
		var o := "BT spike us=%d tick=%d m30=%d m150=%d day_time=%d" % [e[0], e[1], e[1] % 30, e[1] % 150, e[2]]
		if e[3] != null:
			for i in SIM_PARTS.size():
				o += " %s=%d" % [SIM_PARTS[i], e[3][i]]
		if e[4] != null:
			var names: Array = (load("res://sim/colony.gd") as Script).get_script_constant_map()["XP_NAMES"]
			o += " |"
			for i in names.size():
				if e[4][i * 2] > 0 and e[4][i * 2 + 1] >= 50:
					o += " %s=%d/%d" % [names[i], e[4][i * 2 + 1], e[4][i * 2]]
		print(o)

func _xp_reset() -> void:
	var cs: Script = load("res://sim/colony.gd")
	if cs.get_script_constant_map().has("XP_NAMES"):
		var z := PackedInt64Array()
		z.resize(cs.get_script_constant_map()["XP_NAMES"].size() * 2)
		cs.set("xp", z)

func _env_int(k: String, d: int) -> int:
	var v := OS.get_environment(k)
	return int(v) if v != "" else d

func _acc() -> void:
	if not prof:
		return
	for i in sim_acc.size():
		sim_acc[i] += Sim.prof[i]
	for i in col_acc.size():
		col_acc[i] += Colony.prof[i]
	prof_n += 1

func _prof_line(tag: String) -> void:
	if not prof or prof_n == 0:
		return
	var out := "BT prof %s n=%d" % [tag, prof_n]
	for i in SIM_PARTS.size():
		out += " %s=%.1f" % [SIM_PARTS[i], sim_acc[i] / float(prof_n)]
	out += " | last_colony:"
	for i in COL_PARTS.size():
		out += " %s=%.1f" % [COL_PARTS[i], col_acc[i] / float(prof_n)]
	print(out)
	var cs: Script = load("res://sim/colony.gd")
	if cs.get_script_constant_map().has("XP_NAMES"):   # TEMP fs-perf: all colonies' agent-loop branches, us/tick (n = calls/tick)
		var names: Array = cs.get_script_constant_map()["XP_NAMES"]
		var xp: PackedInt64Array = cs.get("xp")
		var o2 := "BT xprof %s" % tag
		for i in names.size():
			if xp[i * 2] > 0:
				o2 += " %s=%.1fus/%.1fn" % [names[i], xp[i * 2 + 1] / float(prof_n), xp[i * 2] / float(prof_n)]
		print(o2)
		_xp_reset()
	sim_acc.fill(0)
	col_acc.fill(0)
	prof_n = 0

func _stats(a: PackedInt64Array) -> String:
	if a.is_empty():
		return "avg_us=0 p95_us=0 max_us=0"
	var sum := 0
	for v in a:
		sum += v
	var b := a.duplicate()
	b.sort()
	return "avg_us=%d p95_us=%d max_us=%d" % [sum / a.size(), b[int(b.size() * 0.95)], b[b.size() - 1]]

func _line(tag: String, a: PackedInt64Array) -> void:
	print("BT %s n=%d %s" % [tag, a.size(), _stats(a)])

## A plain town for `want` colonists around colony c's crate; returns the buildings placed. Fixed scan order (same seed =
## same town).
static func _build_town(c, want: int) -> int:
	var plan: Array = []
	var houses := (want + 5) / 6 + 1
	var farms := maxi(2, want / 14)
	for k in ["storage", "storage", "campfire", "campfire"]:
		plan.append(k)
	for i in farms:
		plan.append("farm")
	for i in maxi(1, want / 40):
		plan.append_array(["forager", "woodcutter", "storage"])
	plan.append_array(["quarry", "sawmill", "woodcutter"])
	for i in houses:
		plan.append("house")
	var n := 0
	for k in plan:
		if _place(c, k) > 0:
			n += 1
	for b in c.buildings:
		if b.done and int(Defs.bdef(b.kind).get("cap", 0)) > 0:
			c.set_workers(b.id, int(Defs.bdef(b.kind).cap))
	# Food and logs to start (a town this big has its stores filled); the rest is earned by the workers.
	c.stock[Defs.Res.FOOD] += want * 40
	c.stock[Defs.Res.LOGS] += 400
	c.stock[Defs.Res.STONE] += 200
	var short: int = want - int(c.population())
	if short > 0:
		c.add_colonists(short)
	short = want - int(c.population())
	if short > 0:
		for off: Vector2i in c._rings(30):
			if short <= 0:
				break
			var p := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
			if off == Vector2i.ZERO or not c.world.passable(p.x, p.y) or not c.crate_reach(p, 40):
				continue
			short -= c._add_colonist_at(p)
	return n

static func _place(c, kind: String) -> int:
	for off: Vector2i in c._rings(34):
		if maxi(absi(off.x), absi(off.y)) < 3 or posmod(off.x, 3) != 0 or posmod(off.y, 3) != 0:
			continue                      # a 3-tile grid: 2x2 buildings keep 1-tile lanes (no walled-in pockets)
		var x: int = posmod(c.home.x + off.x, Defs.WORLD_W)
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) == "":
			var id: int = c.place(kind, x, y)
			if id > 0:
				c.debug_complete(id)
				return id
	return 0
