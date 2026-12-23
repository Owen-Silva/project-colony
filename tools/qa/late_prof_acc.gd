extends RefCounted
## lane late-prof: self time per function. tools/qa/late_prof_patch.py (cloud checkout only) wraps sim/**.gd with
## enter(fid) / leave(fid). Off (on = false) the calls return at once. Single thread (sim/ starts none).
const MAXF := 6000
static var on := false
static var self_us: Array = []
static var incl_us: Array = []
static var calls: Array = []
static var kids: Array = []      # instrumented calls made directly by the function (their wrapper cost sits in its self)
static var tick_self: Array = []
static var seen: Array = []
static var touched: Array = []
static var st_t0: Array = []
static var st_child: Array = []
static var st_kids: Array = []
static var depth := 0

static func reset() -> void:
	for a in [self_us, incl_us, calls, kids, tick_self, seen]:
		a.resize(MAXF)
		a.fill(0)
	for a in [st_t0, st_child, st_kids]:
		a.resize(1024)
		a.fill(0)
	touched.clear()
	depth = 0

static func enter(_fid: int) -> void:
	if not on:
		return
	var d := depth
	st_child[d] = 0
	st_kids[d] = 0
	depth = d + 1
	st_t0[d] = Time.get_ticks_usec()

static func leave(fid: int) -> void:
	if not on:
		return
	var now := Time.get_ticks_usec()
	var d := depth - 1
	depth = d
	var dt: int = now - int(st_t0[d])
	var s: int = dt - int(st_child[d])
	self_us[fid] += s
	incl_us[fid] += dt
	calls[fid] += 1
	kids[fid] += st_kids[d]
	if seen[fid] == 0:
		seen[fid] = 1
		touched.append(fid)
	tick_self[fid] += s
	if d > 0:
		st_child[d - 1] += dt
		st_kids[d - 1] += 1

static func end_tick() -> void:
	for f in touched:
		tick_self[f] = 0
		seen[f] = 0
	touched.clear()

static func _cal_inner() -> void:
	pass

static func _cal() -> void:
	enter(0)
	_cal_inner()
	leave(0)

## [usec a leaf call records as its own time, usec it adds to the caller beyond that].
static func calibrate(n: int = 200000) -> Array:
	reset()
	on = true
	var t0 := Time.get_ticks_usec()
	for i in n:
		pass
	var empty := Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	for i in n:
		_cal()
	var total := Time.get_ticks_usec() - t0 - empty
	on = false
	var c_in := float(self_us[0]) / n
	reset()
	return [c_in, maxf(0.0, float(total) / n - c_in)]
