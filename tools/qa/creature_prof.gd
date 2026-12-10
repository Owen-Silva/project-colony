extends "res://tools/qa/soak.gd"
## Lane creature-perf: the soak (tools/qa/soak.gd, same args; use --mode=sim --prof=1) plus a per-tick probe of the
## creature step. Prints at the end, per run:
##   "CPROF side=<side> seed=<n> ticks=<n> worst_ms=.. p99_ms=.. mean_ms=.. hash=<end hash>"
##   "CPROF over1 side=.. n=<creature-step ticks over 1 ms> herd=<spawn ticks> herd_worst_ms=.. herd_over1=<n>"
##   then one "CSPAWN" line per spawn tick (Creatures' spawn timer ran out: herd / stalker spawning) whose creature
##   step took > 0.5 ms, and one "CSLOW" line per tick > 5 ms with the creature step's share. Fields: tick, step_ms
##   (whole Sim.step), cr_ms (Sim.prof[4]: creatures.step + army.tick), reach (herd reach checks run) reach_ms,
##   gen (chunks generated), pf (Pathfind.find calls) pf_ms exp (nodes), orc_ms (Pathfind.oracle_usec), relab.
##   "CPROF crmean side=.. seed=.. cr_mean_us=.. refresh_mean_us=.." (mean Sim.prof[4] = creatures.step + army.tick,
##   mean Sim.prof[1] = creatures.refresh; lane mp-creatures4: the creature step's own share of the mean tick).
## Extra arg: --side=<name> (label only). Works on main's tree too (only reads fields main has).
## <godot> --headless --path . -s tools/qa/creature_prof.gd -- --mode=sim --seed=2 --days=10 --prof=1 --side=lane

const _CR = preload("res://sim/creatures.gd")
const _PF = preload("res://sim/pathfind.gd")
const _SIM = preload("res://sim/sim.gd")

var _side := "?"
var _dts := PackedInt32Array()
var _spawn_rows: Array = []
var _slow_rows: Array = []
var _herd_n := 0
var _herd_worst := 0
var _herd_over1 := 0
var _cr_over1 := 0
var _other_rows: Array = []      # [cr usec, row]: non-spawn ticks whose creature step took > 1 ms (lane: the warm-ups)
var _other_over05 := 0
var _cr_sum := 0
var _rf_sum := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--side="):
			_side = a.substr(7)
	super()

func _step_once(s) -> Array:
	var due: bool = int(s.creatures.spawn_timer) <= 1
	var t := int(s.tick)
	var c0 := [_CR.reach_checks, _CR.reach_usec, s.world.gen_count, _PF.calls, _PF.usec_total, _PF.expanded_total,
		_PF.oracle_usec, _PF.relabels]
	var r: Array = super(s)
	var dt: int = r[0]
	_dts.append(dt)
	var cr: int = _SIM.prof[4]
	_cr_sum += cr
	_rf_sum += int(_SIM.prof[1])
	if cr > 1000:
		_cr_over1 += 1
	var row := "tick=%d step_ms=%.2f cr_ms=%.2f reach=%d reach_ms=%.2f gen=%d pf=%d pf_ms=%.2f exp=%d orc_ms=%.2f relab=%d" % [
		t, dt / 1000.0, cr / 1000.0, _CR.reach_checks - c0[0], (_CR.reach_usec - c0[1]) / 1000.0,
		s.world.gen_count - c0[2], _PF.calls - c0[3], (_PF.usec_total - c0[4]) / 1000.0, _PF.expanded_total - c0[5],
		(_PF.oracle_usec - c0[6]) / 1000.0, _PF.relabels - c0[7]]
	if due:
		_herd_n += 1
		_herd_worst = maxi(_herd_worst, cr)
		if cr > 1000:
			_herd_over1 += 1
		if cr > 500:
			_spawn_rows.append(row)
	else:
		if cr > 500:
			_other_over05 += 1
		if cr > 1000:
			_other_rows.append([cr, row])
	if dt > 5000:
		_slow_rows.append(row)
	return r

func _finish() -> void:
	var srt := _dts.duplicate()
	srt.sort()
	var n := srt.size()
	var sum := 0
	for v in srt:
		sum += v
	if n > 0:
		print("CPROF side=%s seed=%d ticks=%d worst_ms=%.2f p99_ms=%.3f mean_ms=%.4f hash=%d" % [_side, int(cfg.seed), n,
			srt[n - 1] / 1000.0, srt[mini(n - 1, n * 99 / 100)] / 1000.0, float(sum) / n / 1000.0, end_hash])
	if n > 0:
		print("CPROF crmean side=%s seed=%d cr_mean_us=%.3f refresh_mean_us=%.3f" % [_side, int(cfg.seed),
			float(_cr_sum) / n, float(_rf_sum) / n])
	print("CPROF over1 side=%s seed=%d n=%d herd=%d herd_worst_ms=%.2f herd_over1=%d" % [_side, int(cfg.seed), _cr_over1,
		_herd_n, _herd_worst / 1000.0, _herd_over1])
	print("CPROF other side=%s seed=%d over05=%d over1=%d" % [_side, int(cfg.seed), _other_over05, _other_rows.size()])
	_other_rows.sort_custom(func(a, b): return int(a[0]) > int(b[0]))
	for i in mini(10, _other_rows.size()):
		print("COTHER side=%s seed=%d %s" % [_side, int(cfg.seed), _other_rows[i][1]])
	for row in _spawn_rows:
		print("CSPAWN side=%s seed=%d %s" % [_side, int(cfg.seed), row])
	for row in _slow_rows:
		print("CSLOW side=%s seed=%d %s" % [_side, int(cfg.seed), row])
	super()
