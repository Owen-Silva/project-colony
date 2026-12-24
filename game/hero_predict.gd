extends RefCounted
## Own-hero prediction (lane v021-mp-lag): VIEW ONLY. In multiplayer my commands run a few turns after I make them
## (the lockstep input delay, net/MP_CONTRACT.md "Input delay"), so the sim's hero starts and stops late. This draws
## MY hero where it will be once every input I have already sent (or queued) has run: a copy of the hero is stepped
## forward with the sim's own integer movement rule (Sim._move_hero / _move_axis / hero_swim_free, replicated here and
## reading the sim's map read-only), over the turns my pending inputs still have to wait.
##
## Nothing here writes to the sim, the world or the lockstep: the sim and its state hash never see the delay or this
## file. When the sim's real result differs from the forecast (a creature, a storm starting, an unstick teleport, a
## late carried input), the jump is folded into a correction that fades over CORR_TAU seconds; a big one snaps.
## Single player has no Lockstep.current(), so offset() is zero and nothing changes.

const Defs = preload("res://sim/defs.gd")
const Hauling = preload("res://sim/hauling.gd")
const MeView = preload("res://game/me_view.gd")
const PlanetRules = preload("res://sim/space/planet_rules.gd")

const CORR_TAU := 0.08            # seconds: a correction fades by e each CORR_TAU
const CORR_SNAP_SUB := 4 * 256    # a correction over 4 tiles snaps (respawn, unstick teleport)
const MAX_TURNS := 40             # forecast cap (turns); the horizon is ~delay + buffered turns, well under this
const H_DROP_TURNS := 10          # client: the forecast window shrinks by one turn after this many turns too long

var moving := false               # the predicted hero moved on its last forecast tick (drives the walk pose)
var pos_sub := Vector2i.ZERO      # the predicted hero's sub position after the forecast (wet check)
var active := false               # the last offset() call predicted (false = drew the sim's hero as is)

var _corr := Vector2.ZERO         # correction (sub units), added to the lead and fading to zero
var _last_lead := Vector2.ZERO    # last frame's raw lead (forecast minus the sim's drawn position, sub units)
var _h := -1                      # forecast window: turns after the next turn to run (see _window)
var _h_turn := -1
var _h_low := 0

## Pixel offset to add to the sim's interpolated draw position of hero `pid`. sub_per_px = Defs.SUB / Defs.TILE_PX.
##
## The forecast ends a steady number of turns after the next turn to run (_window), so it advances on the same clock
## as the sim's drawing (alpha) and never saw-tooths with the client's bundle arrivals. The lead (forecast minus the
## sim's drawn position) may change only as fast as the two heroes move apart; anything faster (a mispredict, the
## window changing, a press landing inside the window) goes into a correction that fades over CORR_TAU.
func offset(sim, ls, pid: int, alpha: float, dt: float, sub_per_px: float) -> Vector2:
	active = false
	moving = false
	if sim == null or ls == null or _body(sim, ls) < 0 or String(ls.stopped) != "" or pid < 0 or pid >= sim.players.size() \
			or not MeView.present(sim, pid) or MeView.hero_down(sim, pid) > 0:
		_reset()
		return Vector2.ZERO
	var cx := MeView.hero_x(sim, pid)
	var cy := MeView.hero_y(sim, pid)
	var cpx := MeView.prev_x(sim, pid)
	var cpy := MeView.prev_y(sim, pid)
	# The sim's drawn position, as main.gd draws it (prev unwrapped next to cur, so the world seam never jumps).
	var shown := Vector2(cx - _wrap_dx(cx - cpx) * (1.0 - alpha), lerpf(cpy, cy, alpha))
	var st := _forecast(sim, ls, pid, cx, cy, _window(ls))
	pos_sub = Vector2i(st[0], st[1])
	moving = st[0] != st[2] or st[1] != st[3]
	# The forecast drawn the same way, unwrapped next to the sim's.
	var raw := Vector2(st[0] - _wrap_dx(st[0] - st[2]) * (1.0 - alpha), lerpf(st[3], st[1], alpha))
	raw.x = shown.x + _wrap_dx(raw.x - shown.x)
	var lead := raw - shown
	# How fast the lead can honestly change: both heroes' last-tick speeds at the sim's tick rate, plus half a tick.
	var ticks: int = int(sim.speed) if not sim.paused else 0
	var v := Vector2(_wrap_dx(st[0] - st[2]), st[1] - st[3]).length() + Vector2(_wrap_dx(cx - cpx), cy - cpy).length()
	var lim := v * (maxf(dt, 0.0) * Defs.TICK_RATE * maxi(ticks, 1) * 1.25 + 0.5) + 2.0
	var d := lead - _last_lead
	if d.length() > lim:
		_corr -= d - d.limit_length(lim)
	_last_lead = lead
	if dt > 0.0:
		_corr *= exp(-dt / CORR_TAU)
	if _corr.length() > CORR_SNAP_SUB or _corr.length() < 0.5:
		_corr = Vector2.ZERO
	active = true
	return (lead + _corr) / sub_per_px

## Drop the blend state (prediction off: not multiplayer, hero down or absent, game stopped). The lead restarts at
## zero, so turning back on blends in too.
func _reset() -> void:
	_corr = Vector2.ZERO
	_last_lead = Vector2.ZERO
	_h = -1

## Turns after ls.turn the forecast runs through. The host sends right after each turn it runs, so its horizon is the
## delay, steady. A client sends when bundles arrive, so its horizon wobbles with network jitter: follow it up at
## once (an input is never forecast later than it will run) and down by one turn only after H_DROP_TURNS turns.
func _window(ls) -> int:
	var hz: int = int(ls.horizon())
	if bool(ls.is_host) or _h < 0:
		_h = hz
		_h_turn = int(ls.turn)
		_h_low = 0
		return _h
	if hz >= _h:
		_h = hz
		_h_low = 0
	elif int(ls.turn) != _h_turn:
		_h_low += int(ls.turn) - _h_turn
		if _h_low >= H_DROP_TURNS:
			_h -= 1
			_h_low = 0
	_h_turn = int(ls.turn)
	return _h

static func _wrap_dx(d: float) -> float:
	var w := float(Defs.WORLD_W_SUB)
	return fposmod(d + w * 0.5, w) - w * 0.5

## Which planet of the session's game `sim` is (0 = home), -1 = none of them.
static func _body(sim, ls) -> int:
	if ls.sim == sim:
		return 0
	var u = ls.get("uni")
	return u.id_of(sim) if u != null else -1

## Step a copy of hero `pid` over turns ls.turn .. ls.turn + win with my pending inputs: [x, y, prev_x, prev_y] (sub).
## Each turn first applies my due "move" commands (the sim applies commands, then steps), then sim.speed ticks.
func _forecast(sim, ls, pid: int, x0: int, y0: int, win: int) -> Array:
	var x := x0
	var y := y0
	var px := MeView.prev_x(sim, pid)
	var py := MeView.prev_y(sim, pid)
	var dx: int
	var dy: int
	var gait: String
	if pid == 0:
		dx = int(sim.move_dx); dy = int(sim.move_dy); gait = String(sim.gait)
	else:
		var h = sim.players[pid].hero
		dx = int(h.move_dx); dy = int(h.move_dy); gait = String(h.gait)
	var pend: Array = ls.my_pending()
	var body := _body(sim, ls)
	var first: int = int(ls.turn)
	var turns := mini(win + 1, MAX_TURNS)
	if sim.paused or turns <= 0:
		# Paused: no ticks run, so the hero stays (a "move" still changes intent, which shows once unpaused).
		return [x, y, px, py]
	var ticks: int = int(sim.speed)   # lane sun-l2: a shared world never skips the night (no sleep vote)
	# Per-forecast constants (they can change inside the window; a wrong guess is a correction, never a desync).
	var col = MeView.colony(sim, pid)
	var roads: Dictionary = col.roads if col != null else {}
	# lane sun-l2: the storm slow is the colony's own move_pct (sim._tick_* sets it per colony every tick; it equals
	# STORM_SPEED_PCT exactly while sim.storm_t > 0 today, and stays right once weather is per place). Never the
	# global sim.storm_t, which stays 0 once weather is on (a wrong slow = a visible rubber-band every storm).
	var move_pct: int = int(col.move_pct) if col != null else 100
	var cold: bool = MeView.hero_cold(sim, pid) > 0
	var pack: Dictionary = MeView.pack(sim, pid)
	var pack_pct: int = 100 if pack.is_empty() else Hauling.hero_pct(pack)
	var walk: int = sim.pl_walk        # lane planet-rules: gravity
	var world = sim.world
	var pi := 0
	for k in turns:
		var t := first + k
		while pi < pend.size() and (int(pend[pi][0]) <= t or k == turns - 1):   # later ones: the last turn
			for cmd in pend[pi][1]:
				if int(cmd.get("body", 0)) != body:
					continue   # SPACE: for another planet
				if String(cmd.get("type", "")) == "move":
					dx = clampi(int(cmd.get("dx", 0)), -1, 1)
					dy = clampi(int(cmd.get("dy", 0)), -1, 1)
					gait = String(cmd.get("gait", "walk"))
					if not Defs.HERO_GAIT_PCT.has(gait):
						gait = "walk"
			pi += 1
		for i in ticks:
			px = x
			py = y
			if dx == 0 and dy == 0:
				continue
			# Sim._move_hero, same integer math in the same order.
			var v: int = Defs.HERO_SPEED if (dx == 0 or dy == 0) else Defs.HERO_SPEED_DIAG
			v = v * int(Defs.HERO_GAIT_PCT[gait]) / 100
			if walk != 100:
				v = PlanetRules.part(v, walk)
			if not roads.is_empty() and roads.has(Defs.tkey(x / Defs.SUB, y / Defs.SUB)):
				v = v * Defs.ROAD_SPEED_PCT / 100
			if move_pct != 100:
				v = v * move_pct / 100
			if cold:
				v = v * Defs.HERO_COLD_SLOW_PCT / 100
			if pack_pct != 100:
				v = v * pack_pct / 100
			if world.tile(x >> 8, y >> 8) == Defs.Terrain.WATER:
				v = v * Defs.SWIM_SPEED_PCT / 100
			if dx != 0:
				var r := _axis(world, x, y, dx * v, 0)
				x = r.x; y = r.y
			if dy != 0:
				var r := _axis(world, x, y, 0, dy * v)
				x = r.x; y = r.y
	return [x, y, px, py]

## Sim._move_axis + _set_hero on a copy: as far as possible along one axis without overlapping a blocked tile.
static func _axis(world, x: int, y: int, ax: int, ay: int) -> Vector2i:
	var amount := absi(ax + ay)
	var sx := signi(ax)
	var sy := signi(ay)
	var tx := x + ax
	var ty := y + ay
	if _free(world, x, y) and not _free(world, tx, ty):
		var lo := 0
		var hi := amount
		while hi - lo > 1:
			var mid := (lo + hi) / 2
			if _free(world, x + sx * mid, y + sy * mid):
				lo = mid
			else:
				hi = mid
		tx = x + sx * lo
		ty = y + sy * lo
	return Vector2i(posmod(tx, Defs.WORLD_W_SUB), clampi(ty, 0, Defs.WORLD_H_SUB - 1))

static func _fdiv(a: int, b: int) -> int:
	return (a - posmod(a, b)) / b

## Sim.hero_swim_free, read-only: the hero box at (x, y) overlaps no tile that is impassable and not open water.
static func _free(world, x: int, y: int) -> bool:
	var h := Defs.HERO_HALF
	var tx0 := _fdiv(x - h, Defs.SUB)
	var tx1 := _fdiv(x + h - 1, Defs.SUB)
	var ty0 := _fdiv(y - h, Defs.SUB)
	var ty1 := _fdiv(y + h - 1, Defs.SUB)
	for ty in range(ty0, ty1 + 1):
		for tx in range(tx0, tx1 + 1):
			if not world.passable(tx, ty) and (world.tile(tx, ty) != Defs.Terrain.WATER or world.blocked.has(Defs.tkey(tx, ty))):
				return false
	return true
