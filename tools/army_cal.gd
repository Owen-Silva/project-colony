extends SceneTree
## Runner speed calibration for army perf numbers (stage 5, lane A1). A FIXED GDScript workload shaped like the
## army tick (packed int array reads and writes, integer maths, branches, small method calls; no engine calls,
## no allocation in the loop), timed best-of-7 so a noisy neighbour does not count. Cloud runners differ ~3x in
## speed: dividing a PERF number by this runner's CAL and multiplying by a reference CAL puts every run on one
## scale. Never change the workload: the reference numbers in tools/cloud_army_ab.sh depend on it.
##   godot --headless --path . -s tools/army_cal.gd
## Prints "CAL best=<ms> median=<ms> reps=7 sum=<checksum>".

const N := 4096
const ROUNDS := 400

var xs := PackedInt32Array()
var ys := PackedInt32Array()
var hp := PackedInt32Array()
var nxt := PackedInt32Array()

func _init() -> void:
	xs.resize(N)
	ys.resize(N)
	hp.resize(N)
	nxt.resize(N)
	var times: Array[float] = []
	var sum := 0
	for rep in 7:
		_reset()
		var t0 := Time.get_ticks_usec()
		sum = _work()
		times.append((Time.get_ticks_usec() - t0) / 1000.0)
	times.sort()
	print("CAL best=%.2fms median=%.2fms reps=7 sum=%d" % [times[0], times[3], sum])
	quit(0)

func _reset() -> void:
	var s := 12345
	for i in N:
		s = (s * 1103515245 + 12345) & 0x7fffffff
		xs[i] = s & 0xffff
		ys[i] = (s >> 8) & 0xffff
		hp[i] = 1000 + (s & 255)
		nxt[i] = (i * 37 + 11) % N

func _dist2(a: int, b: int) -> int:
	var dx := xs[a] - xs[b]
	var dy := ys[a] - ys[b]
	return dx * dx + dy * dy

func _work() -> int:
	var acc := 0
	for r in ROUNDS:
		for i in N:
			var j := nxt[i]
			var d2 := _dist2(i, j)
			if d2 < 0x10000000:
				hp[j] -= (d2 >> 20) & 7
				acc += hp[j]
			else:
				xs[i] = (xs[i] + 3) & 0xffff
			if (i & 15) == r & 15:
				nxt[i] = (j + r + 1) % N
	return acc
