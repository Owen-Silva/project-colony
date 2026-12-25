extends RefCounted
## tick-730: what one sim tick costs, and which functions the time goes to. Runner only: tools/qa/t730/patch.py copies it to
## sim/t730.gd of a throwaway tree (tools/qa/cloud_tick730.sh). The game never loads it.
## env: T7_LAST = steps to run, T7_OUT = file for "simtick us" per step, T7_WANT = steps whose functions are printed (a,b,c)
static var on := false
static var ch := 0            # time spent in wrapped functions called by the one that runs now
static var d := {}            # function -> [calls, usec with its callees, usec of its own]
static var us := PackedStringArray()
static var want := {}
static var last := -1
static var done := false

static func add(k: String, dt: int, c: int) -> void:
	var e: Array = d.get_or_add(k, [0, 0, 0])
	e[0] += 1
	e[1] += dt
	e[2] += dt - ch
	ch = c + dt

static func pre(n: int) -> void:
	if last < 0:
		last = int(OS.get_environment("T7_LAST"))
		for w in OS.get_environment("T7_WANT").split(",", false):
			want[int(w)] = true
	if want.has(n):
		d = {}
		ch = 0
		on = true

static func post(sim, n: int, dt: int) -> bool:
	on = false
	if done:
		return true
	us.append("%d %d" % [sim.tick - 1, dt])
	if want.has(n):
		for by in [2, 1]:
			var ks := d.keys()
			ks.sort_custom(func(a, b): return d[a][by] > d[b][by])
			var o := "T7 step=%d simtick=%d us=%d %s:" % [n, sim.tick - 1, dt, "own" if by == 2 else "with callees"]
			for k in ks.slice(0, 16):
				o += " %s=%d/%d" % [k, d[k][by], d[k][0]]
			print(o)
	if n < last:
		return false
	done = true
	var f := FileAccess.open(OS.get_environment("T7_OUT"), FileAccess.WRITE)
	f.store_string("\n".join(us) + "\n")
	f.close()
	print("T7 end steps=%d simtick=%d hash=%d" % [us.size(), sim.tick, sim.state_hash()])
	return true
