extends RefCounted
## Bench only (--bench-sprites, game/bench.gd; lane sprite-spikes): where the "sprites" part of a frame goes. The frame
## is cut into pieces by mark(): everything since the last mark counts for the piece named. ColonyView.probe and
## LevelsView.probe are null in the game, so a normal frame pays one null test per piece.
## Linux: also the main thread's own CPU time over the whole part (/proc/thread-self/schedstat). A frame whose wall time
## jumps while its CPU time does not was not working, it was waiting for a core.

const SCHED := "/proc/thread-self/schedstat"
const JUMP := [1000, 2000, 4000]     # us: a piece this long in one frame counts as a jump

var on := false                      # recording (after the bench's warm-up)
var rows: Array = []                 # one per frame: {"f": frame, "all": us, "cpu": us (-1 = unknown), "note": {}, "p": {piece: us}}
var _p := {}
var _t := 0
var _t0 := 0
var _c0 := -1
var _n0 := {}
var _sched := OS.get_name() == "Linux"

func start(view) -> void:
	_p = {}
	_n0 = _counts(view)
	_c0 = _cpu()
	_t0 = Time.get_ticks_usec()
	_t = _t0

func mark(piece: String) -> void:
	var now := Time.get_ticks_usec()
	_p[piece] = int(_p.get(piece, 0)) + now - _t
	_t = Time.get_ticks_usec()

func stop(view) -> void:
	if not on:
		return
	var all := Time.get_ticks_usec() - _t0
	var c := _cpu()
	var n := _counts(view)
	var note := {}
	for k in n:
		if n[k] != _n0[k]:
			note[k] = n[k] - _n0[k]
	rows.append({"f": Engine.get_process_frames(), "tick": int(view.sim.tick), "all": all,
			"cpu": c - _c0 if c >= 0 and _c0 >= 0 else -1, "note": note, "p": _p})

## This thread's time on a core so far (us), -1 where the system does not say.
func _cpu() -> int:
	if not _sched:
		return -1
	var f := FileAccess.open(SCHED, FileAccess.READ)
	if f == null:
		_sched = false
		return -1
	return int(f.get_buffer(64).get_string_from_ascii().get_slice(" ", 0).to_int() / 1000)

## What the pieces count up themselves: which of these moved in a frame says what set a jump off.
func _counts(view) -> Dictionary:
	var lv = view.levels_view
	return {"feet": view._foot_gen, "bld": view._bld.size(), "ags": view._ags.size(), "crs": view._crs.size(),
			"shadow": lv.shade.rebuilds, "adopted": lv.atlas.adopted if lv.atlas != null else 0, "cut": lv.fade.cut_count,
			"wires": view.industry.wire_rebuilds if view.industry != null else 0,
			"fx": view.industry._fx.size() if view.industry != null else 0,
			"itick": view.industry._tick if view.industry != null else 0}

static func pct(sorted: Array, q: float) -> int:
	return int(sorted[clampi(int(q * sorted.size()), 0, sorted.size() - 1)]) if not sorted.is_empty() else 0

func _line(name: String, v: Array) -> String:
	var s := v.duplicate()
	s.sort()
	var sum := 0
	for x in s:
		sum += int(x)
	var over := PackedStringArray()
	for j: int in JUMP:
		over.append(str(s.size() - s.bsearch(j, false)))
	return "SPRITES piece %s us: mean=%d p50=%d p90=%d p99=%d p99.9=%d max=%d frames_over_1/2/4ms=%s" % [name, sum / maxi(1, s.size()),
			pct(s, 0.5), pct(s, 0.9), pct(s, 0.99), pct(s, 0.999), s[-1] if not s.is_empty() else 0, "/".join(over)]

func report() -> void:
	var n := rows.size()
	print("SPRITES frames=%d" % n)
	if n == 0:
		return
	var by := {}
	for r in rows:
		for k in r.p:
			if not by.has(k):
				by[k] = []
			by[k].append(r.p[k])
	print(_line("ALL", rows.map(func(r): return r.all)))
	print(_line("ALLCPU", rows.map(func(r): return r.cpu)))
	# The jumps, by what they were: at least half of the time on a core = work, less = the thread waited for a core.
	var jump := rows.filter(func(r): return r.all >= JUMP[-1])
	var work := jump.filter(func(r): return r.cpu >= 0 and r.cpu * 2 >= r.all).size()
	var wait := jump.filter(func(r): return r.cpu >= 0 and r.cpu * 2 < r.all).size()
	print("SPRITES jumps over %d us: %d of %d frames, work=%d waited=%d unknown=%d" % [JUMP[-1], jump.size(), n, work, wait,
			jump.size() - work - wait])
	var names := by.keys()
	names.sort_custom(func(a, b): return by[a].max() > by[b].max())
	for k in names:
		print(_line(k, by[k]))
	var worst := range(n)
	worst.sort_custom(func(a, b): return rows[a].all > rows[b].all)
	for j in mini(25, n):
		var r: Dictionary = rows[worst[j]]
		var big := {}
		for k in r.p:
			if r.p[k] >= 100:
				big[k] = r.p[k]
		print("SPRITES worst #%d frame=%d tick=%d all=%d cpu=%d pieces=%s moved=%s" % [j + 1, worst[j], r.tick, r.all, r.cpu,
				JSON.stringify(big), JSON.stringify(r.note)])
