## PROBE navy-slow (bench-only, removed before merge): accumulated usec per slot while `on`.
static var on := false
static var acc := PackedInt64Array()
static var cmd := {}
static func pa(i: int, t0: int) -> int:
	var n := Time.get_ticks_usec()
	if acc.size() < 40: acc.resize(40)
	acc[i] += n - t0
	return n
static var cur := ""
