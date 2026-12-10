extends "res://tools/qa/creature_prof.gd"
## Lane mp-creatures4: which multiplayer creature helpers cost a one-player tick. The creature A/B soak
## (tools/qa/creature_prof.gd, same args and output) plus a function probe: every EVERY-th tick, after the timed step
## (outside its timing), each suspect is timed on the live one-player state, REP calls per call site, two ways:
##   mp  = the multiplayer helper (what d9608b45 ran at N=1: _scan_players, _far, _target_ok, _retarget,
##         _target_pos, _nearest_hero for fleeing grazers, _nearest_home for stalkers at dawn)
##   one = its single-hero twin (e987d01b's code, the *1 functions step() now runs at N=1; inline for flee / dawn;
##         far = step()'s inline despawn check, hero tile and home read once a tick)
## times the call sites that tick has (all creatures for far; hunting stalkers for target_ok / target_pos; the
## stalkers due a retarget; fleeing grazers; leaving stalkers). Prints per run, per suspect:
##   "FNPROF side=.. seed=.. what=<suspect> calls_per_tick=.. mp_us_per_tick=.. one_us_per_tick=.. delta_us_per_tick=.."
##   then "FNPROF ... what=total ..." and "FNPROF ... samples=<n> mismatches=<n>" (mp and one answers that differed:
##   must be 0). Both columns include the same loop overhead per call. Lane tree only (needs the *1 functions).
## The probe only reads state (_scan_players / _agent rewrite derived caches; _retarget's c.tg is put back), so the
## end hash must equal the plain run's.
## <godot> --headless --path . -s tools/qa/creature_fnprof.gd -- --mode=sim --seed=2 --days=10 --prof=1 --side=lane

const Defs = preload("res://sim/defs.gd")
const _EVERY := 11
const _REP := 16
const _WHAT := ["scan", "far", "target_ok", "target_pos", "retarget", "flee", "dawn"]

var _fp_n := 0
var _fp_bad := 0
var _fp := {}         # what -> [calls, mp usec x REP, one usec x REP]

func _step_once(s) -> Array:
	var r: Array = super(s)
	if int(s.tick) % _EVERY == 0 and s.players.size() == 1 and s.players[0].present:
		_probe(s)
	return r

func _add(what: String, calls: int, mp: int, one: int) -> void:
	var v: Array = _fp.get(what, [0, 0, 0])
	v[0] += calls
	v[1] += mp
	v[2] += one
	_fp[what] = v

func _probe(s) -> void:
	var cr = s.creatures
	_fp_n += 1
	var t0 := Time.get_ticks_usec()
	for i in _REP:
		cr._scan_players(s)
	_add("scan", 1, Time.get_ticks_usec() - t0, 0)
	var night: bool = s.is_night()
	var hunt: Array = []
	var due: Array = []
	var flee: Array = []
	var leave: Array = []
	for c in cr.list:
		if c.k == _CR.C.GRAZER:
			if c.s == "flee":
				flee.append(c)
		elif not night:
			leave.append(c)
		elif not cr.lit(_CR.tile_of(c)) and c.stun <= 0:
			hunt.append(c)
			if (int(s.tick) + int(c.id)) % 15 == 0 or not cr._target_ok1(s, c):
				due.append(c)
	var crs: Array = cr.list
	# far: every creature, every tick
	t0 = Time.get_ticks_usec()
	for i in _REP:
		for c in crs:
			cr._far(c)
	var a := Time.get_ticks_usec() - t0
	var sub: int = _CR.SUB
	var dd: int = Defs.CREATURE_DESPAWN
	var gone := false
	t0 = Time.get_ticks_usec()
	for i in _REP:
		var ht: Vector2i = s.hero_tile()           # one: step()'s inline check (hero tile + home read once a tick)
		var hm: Vector2i = s.colony.home
		for c in crs:
			var p := Vector2i(c.x / sub, c.y / sub)
			gone = Defs.tile_dist(p, ht) > dd and Defs.tile_dist(p, hm) > dd
	_add("far", crs.size(), a, Time.get_ticks_usec() - t0)
	for c in crs:
		var p := Vector2i(c.x / sub, c.y / sub)
		gone = Defs.tile_dist(p, s.hero_tile()) > dd and Defs.tile_dist(p, s.colony.home) > dd
		if cr._far(c) != gone:
			_fp_bad += 1
	# target_ok / target_pos: hunting stalkers
	t0 = Time.get_ticks_usec()
	for i in _REP:
		for c in hunt:
			cr._target_ok(s, c)
	a = Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	for i in _REP:
		for c in hunt:
			cr._target_ok1(s, c)
	_add("target_ok", hunt.size(), a, Time.get_ticks_usec() - t0)
	t0 = Time.get_ticks_usec()
	for i in _REP:
		for c in hunt:
			cr._target_pos(s, c)
	a = Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	for i in _REP:
		for c in hunt:
			cr._target_pos1(s, c)
	_add("target_pos", hunt.size(), a, Time.get_ticks_usec() - t0)
	for c in hunt:
		if cr._target_ok(s, c) != cr._target_ok1(s, c) or cr._target_pos(s, c) != cr._target_pos1(s, c):
			_fp_bad += 1
	# retarget: the stalkers due one (c.tg put back after each side)
	var tg0: Array = []
	for c in due:
		tg0.append(c.tg)
	t0 = Time.get_ticks_usec()
	for i in _REP:
		for c in due:
			cr._retarget(s, c)
	a = Time.get_ticks_usec() - t0
	var tg_mp: Array = []
	for j in due.size():
		tg_mp.append(due[j].tg)
		due[j].tg = tg0[j]
	t0 = Time.get_ticks_usec()
	for i in _REP:
		for c in due:
			cr._retarget1(s, c)
	_add("retarget", due.size(), a, Time.get_ticks_usec() - t0)
	for j in due.size():
		if due[j].tg != tg_mp[j]:
			_fp_bad += 1
		due[j].tg = tg0[j]
	# flee: the hero a fleeing grazer runs from (mp: nearest present hero; one: the hero)
	var v := Vector2i.ZERO
	t0 = Time.get_ticks_usec()
	for i in _REP:
		for c in flee:
			var hi: int = cr._nearest_hero(s, c.x, c.y, false)
			if hi >= 0:
				v = cr._hero_s[hi]
	a = Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	for i in _REP:
		for c in flee:
			v = Vector2i(s.hero_x, s.hero_y)
	_add("flee", flee.size(), a, Time.get_ticks_usec() - t0)
	for c in flee:
		var hi: int = cr._nearest_hero(s, c.x, c.y, false)
		if hi < 0 or cr._hero_s[hi] != Vector2i(s.hero_x, s.hero_y):
			_fp_bad += 1
	# dawn: the home a leaving stalker runs from (mp: nearest present home; one: the colony's)
	t0 = Time.get_ticks_usec()
	for i in _REP:
		for c in leave:
			var mi: int = cr._nearest_home(c.x, c.y)
			if mi >= 0:
				v = cr._home_s[mi]
	a = Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	for i in _REP:
		for c in leave:
			var h: Vector2i = s.colony.home
			v = Vector2i(h.x * sub + sub / 2, h.y * sub + sub / 2)
	_add("dawn", leave.size(), a, Time.get_ticks_usec() - t0)

func _finish() -> void:
	var n := maxi(1, _fp_n)
	var tm := 0.0
	var to := 0.0
	for what: String in _WHAT:
		var v: Array = _fp.get(what, [0, 0, 0])
		var mp := float(v[1]) / _REP / n
		var one := float(v[2]) / _REP / n
		tm += mp
		to += one
		print("FNPROF side=%s seed=%d what=%s calls_per_tick=%.3f mp_us_per_tick=%.4f one_us_per_tick=%.4f delta_us_per_tick=%.4f" % [
			_side, int(cfg.seed), what, float(v[0]) / n, mp, one, mp - one])
	print("FNPROF side=%s seed=%d what=total mp_us_per_tick=%.4f one_us_per_tick=%.4f delta_us_per_tick=%.4f" % [
		_side, int(cfg.seed), tm, to, tm - to])
	print("FNPROF side=%s seed=%d samples=%d mismatches=%d" % [_side, int(cfg.seed), _fp_n, _fp_bad])
	super()
