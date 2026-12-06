extends RefCounted
## Lane perf5 diagnosis only (temporary): cumulative usec per instrumented function, read by tools/perf5_bench.gd.
static var on := false
static var acc := PackedInt64Array()

static func add(i: int, v: int) -> void:
	if acc.size() < 40:
		acc.resize(40)
	acc[i] += v
