extends RefCounted
## Local weather (lane sun-l3, plan 3a-3c): seeded drifting storm systems you can see coming, seasons, and effects by
## difficulty. Integers only (tests/test_weather.gd scans this file): it feeds hashed lockstep state.
## Usage: const Weather = preload("res://sim/weather.gd"); Weather.move_pct_at(sim, tx, ty).
##
## Model. Stateless systems: every (epoch, spawn cell) pair hashes to "a system or not" plus its birth tick, origin,
## radius, life, level and velocity (wind belts by latitude); its kind comes from Biomes.STORM at the spawn point,
## folded to RAIN / SNOW / FOG / GALE / SAND / HEAT (weather_defs.gd), with the season at birth. The live list is
## rebuilt only when the epoch changes (and cold after a load / join); every REFRESH ticks the 80 x 40 env table
## (one byte per 256 x 256 tiles: kind | level << 3 | wind dir << 5) is stamped from the systems' positions at the
## ALIGNED tick (tick - tick % REFRESH), so a cold rebuild after a load gives the same table as the host's last one.
## The sim reads only the table (and eta, a pure function of it). Nothing here is hashed or saved: the hashed weather
## state is sim.weather_on / wx_pending / wx_since / wx_cal / wx_force and each colony's drought_days / rain_s.
## Every query answers "clear, no effect" while sim.weather_on is false (flag off = today's game, bit for bit).

const Defs = preload("res://sim/defs.gd")
const WD = preload("res://sim/weather_defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")

const CLEAR := 0
const RAIN := 1
const SNOW := 2
const FOG := 3
const GALE := 4
const HEAT := 5
const SAND := 6

## System record (State.sys, stride S_N): origin in SUB at birth, velocity in SUB per tick, ticks, tiles.
const S_X := 0
const S_Y := 1
const S_VX := 2
const S_VY := 3
const S_BORN := 4
const S_DIE := 5
const S_R := 6
const S_KIND := 7
const S_LEVEL := 8
const S_DIR := 9
const S_N := 10
## View record (live(sim), stride V_N): the systems alive at the table's tick, position in SUB at that tick.
const V_X := 0
const V_Y := 1
const V_R := 2
const V_KIND := 3
const V_LEVEL := 4
const V_VX := 5
const V_VY := 6
const V_DIE := 7
const V_N := 8
## Forced system (sim.wx_force, hashed, stride F_N): the /weather <kind> cheat with the flag on. Still, tile coords.
const F_KIND := 0
const F_LEVEL := 1
const F_X := 2
const F_Y := 3
const F_BORN := 4
const F_DIE := 5
const F_N := 6
const NO_CALL := 1 << 62   # _call_tick: no shelter call due
const STALE := -(1 << 40)  # sim.wx_at: no table (never within WD.REFRESH ticks of a real tick)

## Wind direction bits (byte bits 5..7): 0 E, 1 SE, 2 S, 3 SW, 4 W, 5 NW, 6 N, 7 NE (y grows south). The way the
## weather moves TO (east = blowing eastward).
## Bench hook (tools/ only): a microsecond clock, e.g. func(): return Time.get_ticks_usec(). Empty = no timing: the
## sim never reads a clock (the no-float / no-clock scans), so build_us / stamp_us stay 0 outside a bench.
static var us_clock := Callable()
static var _gen_seq := 0   # stamp ids (equality only: never hashed, never changes an answer)
static var eager := false  # tests / bench: fill the whole table at every stamp (same answers as the lazy cells)

const DIR_DX := [1, 1, 0, -1, -1, -1, 0, 1]
const DIR_DY := [0, 1, 1, 1, 0, -1, -1, -1]
const DIR_NAMES := ["east", "southeast", "south", "southwest", "west", "northwest", "north", "northeast"]

## Derived caches on sim.wxs (never hashed or saved; rebuilt cold after a load).
class State:
	var epoch := -1                       # epoch the system list was built for
	var sys := PackedInt32Array()         # S_N ints per system (natural only; forced ones live in sim.wx_force)
	var at := -1                          # aligned tick the table was stamped for (-1 = stale)
	var tab := PackedByteArray()          # TAB_W x TAB_H env bytes
	var view := PackedInt32Array()        # V_N ints per system alive at `at` (forced ones included)
	var eta := {}                         # incoming() cache for `at`: key -> Vector4i
	var row0 := PackedInt32Array()        # row index of `sys` (per list build): row j's systems are
	var rowi := PackedInt32Array()        #   rowi[row0[j] .. row0[j + 1]) (S_N offsets, list order), every row a
	                                      #   system can touch over its whole life
	var lz := PackedInt32Array()          # table cells worked out one by one for `at`: byte | 256 (0 = not yet)
	var tab_at := -1                      # tick `tab` was filled for (the whole table: army, render, tests)
	var view_at := -1                     # tick `view` was built for
	var gen := 0                          # this stamp's id (unique in the process; colony caches compare it)
	var build_us := 0                     # last list rebuild / stamp cost (bench report only)
	var stamp_us := 0

# ---------------------------------------------------------------- hashing ----

## 31-bit integer mix (the same shape as WorldGen._mix; kept local so this file preloads nothing heavy).
static func _mix(s: int, salt: int) -> int:
	var h := (s ^ (salt * 0x9E3779B1)) & 0xffffffff
	h = ((h ^ (h >> 16)) * 0x45d9f3b) & 0xffffffff
	h = ((h ^ (h >> 16)) * 0x45d9f3b) & 0xffffffff
	return (h ^ (h >> 16)) & 0x7fffffff

static func _pick(r: Array, h: int) -> int:
	return int(r[0]) + h % (int(r[1]) - int(r[0]) + 1)

static func _st(sim) -> State:
	if sim.wxs == null:
		sim.wxs = State.new()
	return sim.wxs

static func on(sim) -> bool:
	return sim != null and sim.weather_on

# ---------------------------------------------------------------- seasons ----

## Season at planet day `day` and tile row ty: 0 spring, 1 summer, 2 autumn, 3 winter (hemispheres opposite).
static func season_at(day: int, ty: int) -> int:
	return posmod(day / WD.SEASON_DAYS + (2 if ty > Defs.WORLD_H / 2 else 0), 4)

## The acting planet calendar's season at row ty.
static func season(sim, ty: int) -> int:
	return season_at(int(sim.day), ty)

## The planet day a tick falls in, on the weather calendar anchored when the weather came on (sim.wx_cal).
static func day_of(sim, t: int) -> int:
	return maxi(0, t + int(sim.wx_cal)) / Defs.DAY_TICKS

# ---------------------------------------------------------------- systems ----

static func dir_of(vx: int, vy: int) -> int:
	if vx == 0 and vy == 0:
		return 0
	var ax := absi(vx)
	var ay := absi(vy)
	if ay * 1000 <= ax * 414:
		return 0 if vx > 0 else 4
	if ax * 1000 <= ay * 414:
		return 2 if vy > 0 else 6
	if vx > 0:
		return 1 if vy > 0 else 7
	return 3 if vy > 0 else 5

## Kind at a spawn point: Biomes.STORM of the climate biome there, folded, then the season.
static func _kind(sim, ox: int, oy: int, sea: int, hk: int) -> int:
	var tb := 2
	var b: int = Biomes.B.TEMPERATE
	var cl = null
	if sim.world != null and sim.world.gen != null:
		cl = sim.world.gen.climate
	if cl != null:
		var cm: int = cl.corner(ox & ~7, oy & ~7)
		tb = clampi(((cm >> 16) * 6) >> 16, 0, 5)                 # = Climate._tb
		var mb := clampi((cm & 0xffff) >> 14, 0, 3)               # = Climate._mb
		b = cl.luts[tb * 4 + mb]
	else:   # gen 1: one temperate biome; the latitude alone says how cold
		tb = clampi((Defs.WORLD_H - absi(2 * oy - Defs.WORLD_H)) * 36 / (10 * Defs.WORLD_H), 0, 5)
		if tb == 0:
			b = Biomes.B.TUNDRA
	var sn: String = Biomes.STORM[b] if b < Biomes.STORM.size() else ""
	var k: int = WD.STORM_CLASS.get(sn, WD.DEFAULT_KIND)
	if k == HEAT:
		var keep := WD.DROUGHT_KEEP_PERMIL * (WD.DROUGHT_SUMMER_PCT if sea == WD.SUMMER else 100) / 100
		if hk % 1000 >= keep:
			k = GALE
	elif k == RAIN:
		if sea == WD.WINTER and tb <= WD.WINTER_SNOW_TB:
			k = SNOW
		elif sea == WD.AUTUMN and (hk >> 10) % 1000 < WD.AUTUMN_FOG_PERMIL:
			k = FOG
	return k

## The system (epoch e, spawn cell c), appended to `out` when it exists and is still alive at t0.
static func _spawn(sim, seed_s: int, e: int, c: int, t0: int, out: PackedInt32Array) -> void:
	var h := _mix(_mix(seed_s, e + 1), c + 1)
	var h1 := _mix(h, 1)
	var born := e * WD.EPOCH + h1 % WD.EPOCH
	var h2 := _mix(h, 2)
	var ox := (c % WD.GEN_COLS) * WD.GEN_CELL + h2 % WD.GEN_CELL
	var oy := (c / WD.GEN_COLS) * WD.GEN_CELL + (h2 >> 10) % WD.GEN_CELL
	var sea := season_at(day_of(sim, born), oy)
	var p := WD.P_SPAWN_PERMIL
	if sea == WD.SUMMER:
		p = p * WD.SUMMER_SPAWN_PCT / 100
	if sim.pl_storm != 100:   # lane planet-rules: a calm or stormy planet. How many, never how long or how strong
		p = p * sim.pl_storm / 100
	if h % 1000 >= p:
		return
	var h3 := _mix(h, 3)
	var h4 := _mix(h, 4)
	var kind := _kind(sim, ox, oy, sea, _mix(h, 6))
	var heat := kind == HEAT
	var life := _pick(WD.HEAT_LIFE if heat else WD.LIFE, h4)
	if born + life <= t0:
		return
	var r := _pick(WD.HEAT_RADIUS if heat else WD.RADIUS, h3 >> 4)
	var level := 1 + h3 % WD.LEVELS
	var lat := absi(oy - Defs.WORLD_H / 2)
	var hv := _mix(h, 5)
	var vx := 0
	var vy := 0
	if lat < WD.TROPIC_BAND:
		vx = _pick(WD.TROPIC_VX, hv)
	elif lat >= WD.POLAR_BAND:
		vx = _pick(WD.POLAR_VX, hv)
	else:
		vx = _pick(WD.MID_VX, hv)
		vy = _pick(WD.MID_VY, hv >> 12)
	if heat:
		vx = WD.HEAT_SPEED * signi(vx)
		vy = 0
	out.append(ox * Defs.SUB)
	out.append(oy * Defs.SUB)
	out.append(vx)
	out.append(vy)
	out.append(born)
	out.append(born + life)
	out.append(r)
	out.append(kind)
	out.append(level)
	out.append(dir_of(vx, vy))

## Systems for epoch e (alive at or after its first tick), in (epoch, cell) order. Incremental after the previous
## epoch (survivors keep their order, then epoch e's spawns): the same list as a cold build.
static func _build(sim, st: State, e: int) -> void:
	var seed_s: int = (int(sim.seed) ^ WD.SALT) & 0xffffffff
	var t0 := e * WD.EPOCH
	var out := PackedInt32Array()
	if st.epoch >= 0 and e == st.epoch + 1:
		var s := st.sys
		var o := 0
		while o < s.size():
			if s[o + S_DIE] > t0:
				for f in S_N:
					out.append(s[o + f])
			o += S_N
		for c in WD.GEN_COLS * WD.GEN_ROWS:
			_spawn(sim, seed_s, e, c, t0, out)
	else:
		for ee in range(maxi(e - WD.HEAT_LOOKBACK, 0), e + 1):
			for c in WD.GEN_COLS * WD.GEN_ROWS:
				_spawn(sim, seed_s, ee, c, t0, out)
	st.sys = out
	st.epoch = e
	_index(st)

## Row index of the list: each system under every table row its disc can touch from birth to death (y drifts by
## vy only, so a few rows each). Cells and eta scans read one row's systems, in list order, not the whole list.
static func _index(st: State) -> void:
	var s := st.sys
	var n := s.size() / S_N
	var lo := PackedInt32Array()
	lo.resize(n)
	var hi := PackedInt32Array()
	hi.resize(n)
	var cnt := PackedInt32Array()
	cnt.resize(WD.TAB_H + 1)
	cnt.fill(0)
	for q in n:
		var o := q * S_N
		var y0 := s[o + S_Y]
		var y1 := y0 + s[o + S_VY] * (s[o + S_DIE] - s[o + S_BORN])
		var r := s[o + S_R]
		var ya := clampi(mini(y0, y1), 0, Defs.WORLD_H_SUB - 1) >> 8
		var yb := clampi(maxi(y0, y1), 0, Defs.WORLD_H_SUB - 1) >> 8
		var j0 := maxi((ya - r) >> WD.TAB_CELL_SHIFT, 0)
		var j1 := mini((yb + r) >> WD.TAB_CELL_SHIFT, WD.TAB_H - 1)
		lo[q] = j0
		hi[q] = j1
		for j in range(j0, j1 + 1):
			cnt[j + 1] += 1
	for j in WD.TAB_H:
		cnt[j + 1] += cnt[j]
	var idx := PackedInt32Array()
	idx.resize(cnt[WD.TAB_H])
	var pos := cnt.duplicate()
	for q in n:
		for j in range(lo[q], hi[q] + 1):
			idx[pos[j]] = q * S_N
			pos[j] += 1
	st.row0 = cnt
	st.rowi = idx

## Stamp one disc (centre tile cx, cy; radius r tiles) into the table: every cell the disc touches. Higher
## level wins, then higher kind; a tie keeps the first (list order is deterministic). `over`: a forced system (the
## cheat) overwrites whatever is there, so "/weather clear" holds a clear sky.
static func _put(tab: PackedByteArray, cx: int, cy: int, r: int, b: int, over: bool = false) -> void:
	var key := b & 31
	var j0 := maxi((cy - r) >> WD.TAB_CELL_SHIFT, 0)
	var j1 := mini((cy + r) >> WD.TAB_CELL_SHIFT, WD.TAB_H - 1)
	var i0 := (cx - r) >> WD.TAB_CELL_SHIFT
	var i1 := (cx + r) >> WD.TAB_CELL_SHIFT
	var r2 := r * r
	for j in range(j0, j1 + 1):
		var y0 := j << WD.TAB_CELL_SHIFT
		var dy := maxi(maxi(y0 - cy, cy - y0 - 255), 0)
		var dy2 := dy * dy
		if dy2 > r2:
			continue
		var row := j * WD.TAB_W
		for i in range(i0, i1 + 1):
			var x0 := i << WD.TAB_CELL_SHIFT
			var dx := maxi(maxi(x0 - cx, cx - x0 - 255), 0)
			if dx * dx + dy2 > r2:
				continue
			var k := row + posmod(i, WD.TAB_W)
			if over or key > (tab[k] & 31):
				tab[k] = b

## Does the disc (centre tile cx, cy; radius r tiles) reach table cell (i, j)? Exactly the cells _put writes.
static func _covers(cx: int, cy: int, r: int, i: int, j: int) -> bool:
	if j < maxi((cy - r) >> WD.TAB_CELL_SHIFT, 0) or j > mini((cy + r) >> WD.TAB_CELL_SHIFT, WD.TAB_H - 1):
		return false
	var y0 := j << WD.TAB_CELL_SHIFT
	var dy := maxi(maxi(y0 - cy, cy - y0 - 255), 0)
	var dy2 := dy * dy
	var r2 := r * r
	if dy2 > r2:
		return false
	var i0 := (cx - r) >> WD.TAB_CELL_SHIFT
	var i1 := (cx + r) >> WD.TAB_CELL_SHIFT
	var ii := i0 + posmod(i - i0, WD.TAB_W)
	while ii <= i1:
		var x0 := ii << WD.TAB_CELL_SHIFT
		var dx := maxi(maxi(x0 - cx, cx - x0 - 255), 0)
		if dx * dx + dy2 <= r2:
			return true
		ii += WD.TAB_W
	return false

## One table cell at the stamp's tick, as _fill would write it: row j's natural systems in list order (higher
## level, then kind, wins; a tie keeps the first), then the forced ones (last wins).
static func _cell(sim, st: State, i: int, j: int) -> int:
	var a := st.at
	var s := st.sys
	var rowi := st.rowi
	var v := 0
	for q in range(st.row0[j], st.row0[j + 1]):
		var o := rowi[q]
		var born := s[o + S_BORN]
		if born > a or s[o + S_DIE] <= a:
			continue
		var dt := a - born
		var cx := posmod(s[o + S_X] + s[o + S_VX] * dt, Defs.WORLD_W_SUB) >> 8
		var cy := clampi(s[o + S_Y] + s[o + S_VY] * dt, 0, Defs.WORLD_H_SUB - 1) >> 8
		if _covers(cx, cy, s[o + S_R], i, j):
			var b := s[o + S_KIND] | (s[o + S_LEVEL] << 3) | (s[o + S_DIR] << 5)
			if (b & 31) > (v & 31):
				v = b
	var f: PackedInt32Array = sim.wx_force
	var p := 0
	while p < f.size():
		if f[p + F_BORN] <= a and f[p + F_DIE] > a and _covers(f[p + F_X], f[p + F_Y], WD.FORCE_RADIUS, i, j):
			v = f[p + F_KIND] | (f[p + F_LEVEL] << 3)
		p += F_N
	return v

## New stamp for st.at: the cells, the whole table, the view and the eta cache go stale (worked out when asked).
static func _stamp(st: State) -> void:
	if st.lz.size() != WD.TAB_W * WD.TAB_H:
		st.lz.resize(WD.TAB_W * WD.TAB_H)
	st.lz.fill(0)
	st.tab_at = -1
	st.view_at = -1
	st.eta.clear()
	_gen_seq += 1
	st.gen = _gen_seq

## The whole table for st.at (the army reads it per unit; render and tests read it too).
static func _fill(sim, st: State) -> void:
	var a := st.at
	var tab := st.tab
	if tab.size() != WD.TAB_W * WD.TAB_H:
		tab.resize(WD.TAB_W * WD.TAB_H)
	tab.fill(0)
	var s := st.sys
	var o := 0
	while o < s.size():
		var born := s[o + S_BORN]
		if born <= a and s[o + S_DIE] > a:
			var dt := a - born
			var xs := posmod(s[o + S_X] + s[o + S_VX] * dt, Defs.WORLD_W_SUB)
			var ys := clampi(s[o + S_Y] + s[o + S_VY] * dt, 0, Defs.WORLD_H_SUB - 1)
			_put(tab, xs >> 8, ys >> 8, s[o + S_R], s[o + S_KIND] | (s[o + S_LEVEL] << 3) | (s[o + S_DIR] << 5))
		o += S_N
	var f: PackedInt32Array = sim.wx_force
	o = 0
	while o < f.size():
		if f[o + F_BORN] <= a and f[o + F_DIE] > a:
			_put(tab, f[o + F_X], f[o + F_Y], WD.FORCE_RADIUS, f[o + F_KIND] | (f[o + F_LEVEL] << 3), true)
		o += F_N
	st.tab = tab
	st.tab_at = a

## The live view for st.at (render / HUD).
static func _view(sim, st: State) -> void:
	var a := st.at
	var s := st.sys
	var f: PackedInt32Array = sim.wx_force
	var view := PackedInt32Array()
	view.resize((s.size() / S_N + f.size() / F_N) * V_N)   # one allocation; cut to the systems alive below
	var w := 0
	var o := 0
	while o < s.size():
		var born := s[o + S_BORN]
		if born <= a and s[o + S_DIE] > a:
			var dt := a - born
			view[w] = posmod(s[o + S_X] + s[o + S_VX] * dt, Defs.WORLD_W_SUB)
			view[w + 1] = clampi(s[o + S_Y] + s[o + S_VY] * dt, 0, Defs.WORLD_H_SUB - 1)
			view[w + 2] = s[o + S_R]
			view[w + 3] = s[o + S_KIND]
			view[w + 4] = s[o + S_LEVEL]
			view[w + 5] = s[o + S_VX]
			view[w + 6] = s[o + S_VY]
			view[w + 7] = s[o + S_DIE]
			w += V_N
		o += S_N
	o = 0
	while o < f.size():
		if f[o + F_BORN] <= a and f[o + F_DIE] > a:
			view[w] = f[o + F_X] * Defs.SUB
			view[w + 1] = f[o + F_Y] * Defs.SUB
			view[w + 2] = WD.FORCE_RADIUS
			view[w + 3] = f[o + F_KIND]
			view[w + 4] = f[o + F_LEVEL]
			view[w + 5] = 0
			view[w + 6] = 0
			view[w + 7] = f[o + F_DIE]
			w += V_N
		o += F_N
	view.resize(w)
	st.view = view
	st.view_at = a

## Rebuild the derived caches for the current aligned tick (no-op when already current, or while the flag is off).
## The sim calls it at the top of every weather tick and after a load; safe to call cold at any tick.
static func refresh(sim) -> void:
	if sim == null or not sim.weather_on:
		return
	var st := _st(sim)
	var a: int = sim.tick - posmod(sim.tick, WD.REFRESH)
	if a == st.at:
		return
	var clk := us_clock.is_valid()
	var t0: int = us_clock.call() if clk else 0
	var e := a / WD.EPOCH
	if e != st.epoch:
		_build(sim, st, e)
		var t1: int = us_clock.call() if clk else 0
		st.build_us = t1 - t0
		t0 = t1
	st.at = a
	_stamp(st)
	if eager:   # the old way: sim.wx_at / wx_gen stay stale, so nothing is held between ticks either
		_fill(sim, st)
		sim.wx_at = STALE
		sim.wx_gen = -1
	else:
		sim.wx_at = a
		sim.wx_gen = st.gen
		sim.wx_day = sim.day
	st.stamp_us = (us_clock.call() if clk else 0) - t0

## Mark the table stale (the forced list changed); the next refresh() restamps the same aligned tick.
static func invalidate(sim) -> void:
	if sim != null and sim.wxs != null:
		sim.wxs.at = -1
		sim.wx_at = STALE
		sim.wx_gen = -1

## Drop forced systems that have ended (the sim calls it on aligned ticks, before refresh). Hashed state.
static func prune_force(sim) -> void:
	var f: PackedInt32Array = sim.wx_force
	if f.is_empty():
		return
	var out := PackedInt32Array()
	var o := 0
	while o < f.size():
		if f[o + F_DIE] > sim.tick:
			for k in F_N:
				out.append(f[o + k])
		o += F_N
	sim.wx_force = out

## Add a forced system of `kind` (level `level`, -1 = FORCE_LEVEL) on tile (tx, ty) for `ticks`; the oldest goes
## past FORCE_MAX. Born at the current aligned tick, so it is in the table at once (not at the next refresh).
static func force(sim, kind: int, tx: int, ty: int, ticks: int, level: int = -1) -> void:
	var f: PackedInt32Array = sim.wx_force
	while f.size() >= WD.FORCE_MAX * F_N:
		f = f.slice(F_N)
	f.append(kind)
	f.append(level if level >= 0 else WD.FORCE_LEVEL)
	f.append(posmod(tx, Defs.WORLD_W))
	f.append(clampi(ty, 0, Defs.WORLD_H - 1))
	f.append(int(sim.tick) - posmod(int(sim.tick), WD.REFRESH))
	f.append(int(sim.tick) + maxi(ticks, 1))
	sim.wx_force = f
	invalidate(sim)
	refresh(sim)

static func clear_force(sim) -> void:
	sim.wx_force = PackedInt32Array()
	invalidate(sim)
	refresh(sim)

# ---------------------------------------------------------------- queries ----

## Packed cell at a tile: kind | level << 3 | wind_dir << 5. 0 (clear, calm) while the flag is off.
static func cell_at(sim, tx: int, ty: int) -> int:
	if sim == null or not sim.weather_on or sim.wxs == null:
		return 0
	var st: State = sim.wxs
	if st.at < 0:
		return 0
	var j := clampi(ty >> WD.TAB_CELL_SHIFT, 0, WD.TAB_H - 1)
	var i := posmod(tx, Defs.WORLD_W) >> WD.TAB_CELL_SHIFT
	var k := j * WD.TAB_W + i
	if st.tab_at == st.at:
		return st.tab[k]
	var v := st.lz[k]
	if v == 0:
		v = _cell(sim, st, i, j) | 256
		st.lz[k] = v
	return v & 255

static func kind_at(sim, tx: int, ty: int) -> int:
	return cell_at(sim, tx, ty) & 7

## 0 = none .. 3 = severe.
static func level_at(sim, tx: int, ty: int) -> int:
	return (cell_at(sim, tx, ty) >> 3) & 3

static func dir_at(sim, tx: int, ty: int) -> int:
	return (cell_at(sim, tx, ty) >> 5) & 7

## A storm (colony.storm_now; Hard: shelter call and Defs.STORM_DMG): heavy rain, snow, gale or sand.
static func stormy(b: int) -> bool:
	var k := b & 7
	return ((b >> 3) & 3) >= WD.STORM_LEVEL and (k == RAIN or k == SNOW or k == GALE or k == SAND)

## Movement percent for an env byte (every difficulty: rain and snow slow by level).
static func move_pct_b(b: int) -> int:
	var k := b & 7
	return WD.SLOW_PCT[(b >> 3) & 3] if k == RAIN or k == SNOW else 100

## Sight percent for an env byte at difficulty d (Hard only; 100 elsewhere).
static func sight_pct_b(b: int, d: int) -> int:
	if not WD.SIGHT[d]:
		return 100
	var k := b & 7
	if k == RAIN:
		return WD.RAIN_SIGHT_PCT[(b >> 3) & 3]
	if k == FOG:
		return WD.FOG_SIGHT_PCT
	if k == SAND:
		return WD.SAND_SIGHT_PCT
	return 100

## Ranged hit cut (bp) for an env byte at difficulty d (Hard only).
static func hit_bp_b(b: int, d: int) -> int:
	if not WD.SIGHT[d]:
		return 0
	var k := b & 7
	if k == RAIN:
		return WD.RAIN_HIT_BP[(b >> 3) & 3]
	if k == FOG:
		return WD.FOG_HIT_BP
	return 0

## Movement speed percent at a tile (100 = normal).
static func move_pct_at(sim, tx: int, ty: int) -> int:
	return move_pct_b(cell_at(sim, tx, ty))

## Sight percent at a tile (100 = normal), at the world's difficulty.
static func sight_pct_at(sim, tx: int, ty: int) -> int:
	if not on(sim):
		return 100
	return sight_pct_b(cell_at(sim, tx, ty), int(sim.difficulty))

## Does the weather at this tile chill like the night cold? (Hard: inside a SNOW system.)
static func cold_at(sim, tx: int, ty: int) -> bool:
	if not on(sim):
		return false
	return WD.SNOW_COLD[int(sim.difficulty)] and kind_at(sim, tx, ty) == SNOW

## Does the weather at this tile send colonists to shelter? (Hard: a storm here or due within Defs.STORM_CALL.)
static func shelter_at(sim, tx: int, ty: int) -> bool:
	if not on(sim) or not WD.SHELTER[int(sim.difficulty)]:
		return false
	if stormy(cell_at(sim, tx, ty)):
		return true
	var e := storm_eta(sim, tx, ty)
	return e >= 0 and e <= Defs.STORM_CALL

## Ticks until any weather reaches this tile's cell (0 = here now; -1 = none within WD.WARN).
static func eta(sim, tx: int, ty: int) -> int:
	return incoming(sim, tx, ty, false).x

## The same for a storm (stormy(): heavy rain / snow / gale / sand).
static func storm_eta(sim, tx: int, ty: int) -> int:
	return incoming(sim, tx, ty, true).x

## The soonest system to reach this tile's cell within WD.WARN: Vector4i(eta ticks, kind, level, wind dir), or
## Vector4i(-1, 0, 0, 0). Ties: the stronger. Cached per aligned tick (pure function of the table's tick).
static func incoming(sim, tx: int, ty: int, storm_only: bool = false) -> Vector4i:
	if not on(sim) or sim.wxs == null or sim.wxs.at < 0:
		return Vector4i(-1, 0, 0, 0)
	var st: State = sim.wxs
	var x := posmod(tx, Defs.WORLD_W)
	var y := clampi(ty, 0, Defs.WORLD_H - 1)
	var key := ((x * 16384 + y) << 1) | (1 if storm_only else 0)
	var v: Vector4i
	if st.eta.has(key):
		v = st.eta[key]
	else:
		v = _scan(sim, st, x, y, storm_only)
		st.eta[key] = v
	if v.x < 0:
		return v
	return Vector4i(maxi(0, v.x - (int(sim.tick) - st.at)), v.y, v.z, v.w)

## Does the disc (centre tile cx, cy; radius r) touch table cell (ci, cj)? Wrap-aware in x.
static func _touches(cx: int, cy: int, r: int, ci: int, cj: int) -> bool:
	var x0 := ci << WD.TAB_CELL_SHIFT
	var y0 := cj << WD.TAB_CELL_SHIFT
	var d := posmod(cx - x0, Defs.WORLD_W)
	var dx := 0 if d <= 255 else mini(d - 255, Defs.WORLD_W - d)
	var dy := maxi(maxi(y0 - cy, cy - y0 - 255), 0)
	return dx * dx + dy * dy <= r * r

static func _wdx(a: int, b: int) -> int:
	return posmod(a - b + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2

static func _scan(sim, st: State, tx: int, ty: int, storm_only: bool) -> Vector4i:
	var a := st.at
	var ci := tx >> WD.TAB_CELL_SHIFT
	var cj := ty >> WD.TAB_CELL_SHIFT
	var best := -1
	var bkey := -1
	var out := Vector4i(-1, 0, 0, 0)
	var steps := WD.WARN / WD.ETA_STEP
	var s := st.sys
	var rowi := st.rowi
	var rj := clampi(cj, 0, WD.TAB_H - 1)   # a row off the map: the edge row's list holds every system that reaches it
	var q0 := st.row0[rj]
	var nat := st.row0[rj + 1] - q0   # only the systems that can ever touch row cj, in list order
	var f: PackedInt32Array = sim.wx_force
	for i in nat + f.size() / F_N:
		var x0: int
		var y0: int
		var vx := 0
		var vy := 0
		var born: int
		var die: int
		var r: int
		var b: int
		if i < nat:   # life and kind first: most systems are culled before their position is read
			var o := rowi[q0 + i]
			born = s[o + S_BORN]
			die = s[o + S_DIE]
			if die <= a or born > a + WD.WARN:
				continue
			b = s[o + S_KIND] | (s[o + S_LEVEL] << 3) | (s[o + S_DIR] << 5)
			if (b & 7) == CLEAR or (storm_only and not stormy(b)):
				continue
			x0 = s[o + S_X]
			y0 = s[o + S_Y]
			vx = s[o + S_VX]
			vy = s[o + S_VY]
			r = s[o + S_R]
		else:
			var o := (i - nat) * F_N
			born = f[o + F_BORN]
			die = f[o + F_DIE]
			if die <= a or born > a + WD.WARN:
				continue
			b = f[o + F_KIND] | (f[o + F_LEVEL] << 3)
			if (b & 7) == CLEAR or (storm_only and not stormy(b)):
				continue
			x0 = f[o + F_X] * Defs.SUB
			y0 = f[o + F_Y] * Defs.SUB
			r = WD.FORCE_RADIUS
		var t := maxi(a, born)
		var px := posmod(x0 + vx * (t - born), Defs.WORLD_W_SUB) >> 8
		var py := clampi(y0 + vy * (t - born), 0, Defs.WORLD_H_SUB - 1) >> 8
		var reach := r + 384 + (absi(vx) + absi(vy)) * WD.WARN / Defs.SUB
		if absi(_wdx(px, tx)) > reach or absi(py - ty) > reach:
			continue
		for k in steps + 1:
			var tk := a + k * WD.ETA_STEP
			if tk >= die or (best >= 0 and k * WD.ETA_STEP > best):
				break
			if tk < born:
				continue
			var cx := posmod(x0 + vx * (tk - born), Defs.WORLD_W_SUB) >> 8
			var cy := clampi(y0 + vy * (tk - born), 0, Defs.WORLD_H_SUB - 1) >> 8
			if _touches(cx, cy, r, ci, cj):
				var e := k * WD.ETA_STEP
				if best < 0 or e < best or (b & 31) > bkey:
					best = e
					bkey = b & 31
					out = Vector4i(e, b & 7, (b >> 3) & 3, (b >> 5) & 7)
				break
	return out

# ---------------------------------------------------------------- colonies ----
# Colony fields (colony.gd, set by the sim every tick while weather_on): wx_on, wx_cell (the env byte at home),
# wx_season; hashed counters drought_days, rain_s.

## Wind percent for a colony's wind-driven work (100 = normal). Hard: gales blow the turbines harder.
static func wind_pct(_sim, c) -> int:
	if c == null or not c.wx_on or not WD.GALE_ON[c.difficulty]:
		return 100
	var k: int = c.wx_cell & 7
	return WD.GALE_WIND_PCT[(c.wx_cell >> 3) & 3] if k == GALE or k == SAND else 100

## Lightning odds percent for a colony (100 = Defs.FIRE_STRIKE_PERMIL as is, 0 = none): under a level-3 RAIN, x2 in
## a drought. Flag off: today's rule (any storm).
static func bolt_pct(c) -> int:
	if not c.wx_on:
		return 100 if c.storm_now else 0
	if not WD.BOLT[c.difficulty] or (c.wx_cell & 7) != RAIN or ((c.wx_cell >> 3) & 3) < WD.BOLT_LEVEL:
		return 0
	return WD.BOLT_DROUGHT_PCT if c.drought_days >= WD.DROUGHT_ONSET_DAYS else 100

## Fire spread percent to the downwind neighbour (100 = as today). Hard, in a gale.
static func spread_pct(c) -> int:
	if not c.wx_on or not WD.GALE_ON[c.difficulty]:
		return 100
	var k: int = c.wx_cell & 7
	return WD.GALE_SPREAD_PCT if k == GALE or k == SAND else 100

## Is footprint o downwind of footprint b (wind dir at the colony's home)?
static func downwind(c, b: Dictionary, o: Dictionary) -> bool:
	var d: int = (c.wx_cell >> 5) & 7
	var dx := _wdx(int(o.x), int(b.x))
	var dy := int(o.y) - int(b.y)
	return dx * DIR_DX[d] + dy * DIR_DY[d] > 0

## Crop growth percent (100 = Defs.CROP_GROW_TICKS as is): drought (Chill / Hard) and seasons (Hard).
static func crop_pct(c) -> int:
	if not c.wx_on:
		return 100
	var d: int = c.difficulty
	var p := 100
	if c.drought_days >= WD.DROUGHT_ONSET_DAYS:
		p += WD.DROUGHT_CROP_PCT[d]
	if WD.SEASON_ON[d]:
		p += WD.SEASON_CROP_PCT[c.wx_season]
		if c.wx_season == WD.SPRING and c.rain_s > 0:
			p += WD.SPRING_RAIN_CROP_PCT
	return maxi(p, WD.CROP_PCT_MIN)

## Grow time for a crop planted now.
static func crop_ticks(c) -> int:
	var p := crop_pct(c)
	return Defs.CROP_GROW_TICKS if p == 100 else Defs.CROP_GROW_TICKS * 100 / p

## Colonist cold grace percent (Hard: x85 % in winter or in snow).
static func grace_pct(c) -> int:
	if not c.wx_on:
		return 100
	if c.wx_season == WD.WINTER or (c.wx_cell & 7) == SNOW:
		return WD.GRACE_PCT[c.difficulty]
	return 100

## The sim's per-tick hook for one colony (after the night / sun fields are set): its home's weather, storm, slow,
## Hard shelter call (a storm here or due within STORM_CALL) and Hard snow cold. `call`, `cold`: the night values.
static func apply_colony(sim, c, call: bool, cold: bool) -> void:
	var st: State = sim.wxs
	var hx: int = c.home.x
	var hy: int = c.home.y
	var hk := hx * 16384 + hy
	var key := int(sim.day) * 64 + int(c.difficulty) * 4 + (2 if c.rain_s > 0 else 0) + \
		(1 if c.drought_days >= WD.DROUGHT_ONSET_DAYS else 0)
	if st == null or st.at < 0 or c.wx_ap_gen != st.gen or c.wx_ap_home != hk or c.wx_ap_key != key:
		_apply_fields(sim, c, hx, hy)
		c.wx_ap_gen = st.gen if st != null and st.at >= 0 else -1
		c.wx_ap_home = hk
		c.wx_ap_key = key
	var o: int = c.wx_ap_out
	var storm := (o & 256) != 0
	c.storm_now = storm
	c.move_pct = o & 255
	if (o & 1024) != 0 and not call:   # Hard: the shelter call
		call = storm or int(sim.tick) >= _call_tick(sim, c, hx, hy)
	c.night_call = call
	c.cold_now = cold or (o & 512) != 0

## apply_colony's fields from the home cell, the season, the difficulty and the counters; cached on the colony per
## (stamp, home, day, difficulty, wet ground, drought) in wx_ap_*: wx_ap_out = move % | storm << 8 | snow cold << 9
## | shelter call on << 10.
static func _apply_fields(sim, c, hx: int, hy: int) -> void:
	var b := cell_at(sim, hx, hy)
	var d: int = c.difficulty
	var storm := stormy(b)
	c.wx_on = true
	c.wx_cell = b
	c.wx_season = season_at(int(sim.day), hy)
	c.grace_pct = grace_pct(c)
	c.crop_pct = crop_pct(c)
	c.wx_ap_out = move_pct_b(b) | (256 if storm else 0) | (512 if WD.SNOW_COLD[d] and (b & 7) == SNOW else 0) | \
		(1024 if WD.SHELTER[d] else 0)

## The first tick of colony c's Hard shelter call (a storm due within Defs.STORM_CALL at home), cached on the colony
## per table stamp and home: tick >= it  <=>  storm_eta(home) in [0, STORM_CALL] at that tick (eta falls one per tick
## within a stamp), without the eta lookup every tick. NO_CALL: no storm within WD.WARN.
static func _call_tick(sim, c, hx: int, hy: int) -> int:
	var st: State = sim.wxs
	if st == null or st.at < 0:
		return NO_CALL
	var hk := hx * 16384 + hy
	if c.wx_call_gen != st.gen or c.wx_call_home != hk:
		var e := storm_eta(sim, hx, hy)
		c.wx_call_gen = st.gen
		c.wx_call_home = hk
		c.wx_call_t = NO_CALL if e < 0 else int(sim.tick) + e - Defs.STORM_CALL
	return c.wx_call_t

## Hashed counters, after apply_colony: once a second the wet ground (rain_s), at each planet-day boundary the
## drought days (+1 under HEAT, else back to 0).
static func count_colony(sim, c) -> void:
	if posmod(int(sim.tick), Defs.TICK_RATE) == 0:
		var k: int = c.wx_cell & 7
		if k == RAIN or k == SNOW:
			c.rain_s = WD.RAIN_WET_S
		elif c.rain_s > 0:
			c.rain_s -= 1
	if int(sim.day_time) == 0:
		c.drought_days = c.drought_days + 1 if (c.wx_cell & 7) == HEAT else 0

# ---------------------------------------------------------------- views (L5 render, L6 HUD) ----

## The 80 x 40 env table (row-major, TAB_W per row); read-only. Empty while the flag is off.
static func table(sim) -> PackedByteArray:
	if not on(sim) or sim.wxs == null:
		return PackedByteArray()
	var st: State = sim.wxs
	if st.at >= 0 and st.tab_at != st.at:
		_fill(sim, st)
	return st.tab

## The systems alive at the table's tick, V_N ints each: x, y (SUB), radius (tiles), kind, level, vx, vy (SUB per
## tick), die tick. Read-only. Forced systems included (vx = vy = 0).
static func live(sim) -> PackedInt32Array:
	if not on(sim) or sim.wxs == null:
		return PackedInt32Array()
	var st: State = sim.wxs
	if st.at >= 0 and st.view_at != st.at:
		_view(sim, st)
	return st.view

## The tick the table / live view were built for (-1 none).
static func table_tick(sim) -> int:
	if not on(sim) or sim.wxs == null:
		return -1
	return sim.wxs.at

## Bench: the last list rebuild and stamp cost in microseconds.
static func cost_us(sim) -> Vector2i:
	if sim == null or sim.wxs == null:
		return Vector2i.ZERO
	return Vector2i(sim.wxs.build_us, sim.wxs.stamp_us)
