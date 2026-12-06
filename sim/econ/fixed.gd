extends RefCounted
## Integer fixed-point helpers for the economy (model section 2). No floats anywhere in sim/econ.
## Money is int mills, rates are basis points (10000 = 100 %). GDScript int is 64-bit and `/` truncates toward 0,
## so every rounding rule is spelled out here once and unit-tested (tests/test_econ_core.gd).

const BP := 10000
const HALF_BP := 5000

## x * bp / 10000, rounded half away from zero. x is money or a quantity, bp a rate (never money x money).
static func mulbp(x: int, bp: int) -> int:
	var p := x * bp
	if p >= 0:
		return (p + HALF_BP) / BP
	return (p - HALF_BP) / BP

## a / b rounded half away from zero. b == 0 returns 0 (callers guard; never a crash in the sim).
static func divr(a: int, b: int) -> int:
	if b == 0:
		return 0
	var neg := (a < 0) != (b < 0)
	var aa := absi(a)
	var bb := absi(b)
	var q := (2 * aa + bb) / (2 * bb)
	return -q if neg else q

## a / b rounded toward negative infinity (floor), for bucket/index math. b > 0.
static func divf(a: int, b: int) -> int:
	if b == 0:
		return 0
	var q := a / b
	if (a % b != 0) and ((a < 0) != (b < 0)):
		q -= 1
	return q

## a * b / c rounded half away from zero. Caller keeps |a * b| under 2^62 (money x qty or money x bp only).
static func muldiv(a: int, b: int, c: int) -> int:
	return divr(a * b, c)

## part / whole in basis points, rounded; whole <= 0 gives 0.
static func ratio_bp(part: int, whole: int) -> int:
	if whole <= 0:
		return 0
	return divr(part * BP, whole)

## Exponential moving average: prev + k * (x - prev), k in bp (10000 = jump straight to x).
static func ema(prev: int, x: int, k_bp: int) -> int:
	return prev + mulbp(x - prev, k_bp)

## Move x toward target by at most max_step_bp of |x| (at least 1 when they differ), never past the target.
static func step_toward(x: int, target: int, max_step_bp: int) -> int:
	if x == target:
		return x
	var step: int = maxi(1, mulbp(absi(x), max_step_bp))
	if target > x:
		return mini(target, x + step)
	return maxi(target, x - step)

## Integer square root (floor) of n >= 0; negative n gives 0.
static func isqrt(n: int) -> int:
	if n <= 0:
		return 0
	var x := n
	var y := (x + 1) / 2
	while y < x:
		x = y
		y = (x + n / x) / 2
	return x

## Deterministic 31-bit hash of (a, b) in a namespace (DE.NS_*). Same family as world_gen's integer hash,
## so engine upgrades never change it. Used for firm traits and names: fixed at creation, never time-varying.
static func hash3(a: int, b: int, ns: int) -> int:
	var h := (a * 374761393 + b * 668265263 + ns * 2246822519 + 0x27d4eb2f) & 0xffffffff
	h = ((h ^ (h >> 15)) * 0x2c1b3c6d) & 0xffffffff
	h = ((h ^ (h >> 12)) * 0x297a2d39) & 0xffffffff
	h = ((h ^ (h >> 15)) * 0x45d9f3b) & 0xffffffff
	return (h ^ (h >> 16)) & 0x7fffffff

## hash3 mapped into [lo, hi] inclusive.
static func hash_range(a: int, b: int, ns: int, lo: int, hi: int) -> int:
	if hi <= lo:
		return lo
	return lo + hash3(a, b, ns) % (hi - lo + 1)

## Split `total` units over `weights` proportionally: floors first, then the remainder one by one to the largest
## fractional parts, ties to the lower index (model 11.3 rule 2). Sum of the result == total when any weight > 0.
static func alloc_largest_remainder(total: int, weights: PackedInt64Array) -> PackedInt64Array:
	var n := weights.size()
	var out := PackedInt64Array()
	out.resize(n)
	out.fill(0)
	var wsum := 0
	for w in weights:
		if w > 0:
			wsum += w
	if wsum <= 0 or total <= 0:
		return out
	var rem := PackedInt64Array()
	rem.resize(n)
	var given := 0
	for i in n:
		var w: int = weights[i] if weights[i] > 0 else 0
		var p := total * w
		out[i] = p / wsum
		rem[i] = p % wsum
		given += out[i]
	var left := total - given
	if left <= 0:
		return out
	# The `left` largest remainders get one unit more, ties to the lower index. sum(rem) == left * wsum and every
	# rem < wsum, so at least left + 1 remainders are positive: the cut-off thr (the left-th largest) is > 0 and a
	# zero weight (rem 0) never qualifies. Native sort of a copy + one pass: no per-element script callbacks.
	var srt := rem.duplicate()
	srt.sort()
	var thr: int = srt[n - left]
	var at_thr: int = left - (n - srt.bsearch(thr, false))   # units left for remainders equal to thr
	for i in n:
		var r: int = rem[i]
		if r > thr:
			out[i] += 1
		elif r == thr and at_thr > 0:
			out[i] += 1
			at_thr -= 1
	return out

## A PackedInt64Array of n zeros.
static func zeros(n: int) -> PackedInt64Array:
	var a := PackedInt64Array()
	a.resize(n)
	a.fill(0)
	return a

## A PackedInt64Array of n copies of v.
static func filled(n: int, v: int) -> PackedInt64Array:
	var a := PackedInt64Array()
	a.resize(n)
	a.fill(v)
	return a

## Save helpers: packed -> plain Array (JSON), and back (ints recast; JSON numbers come back as doubles).
static func unpack(p: PackedInt64Array) -> Array:
	return Array(p)

static func pack(a, n: int = -1) -> PackedInt64Array:
	var out := PackedInt64Array()
	if typeof(a) == TYPE_ARRAY or typeof(a) == TYPE_PACKED_INT64_ARRAY or typeof(a) == TYPE_PACKED_INT32_ARRAY:
		for v in a:
			out.append(int(v))
	if n >= 0:
		var old := out.size()
		out.resize(n)
		for i in range(old, n):
			out[i] = 0
	return out

## Recursively recast JSON doubles to int (econ state holds no real floats).
static func ints(v):
	match typeof(v):
		TYPE_FLOAT:
			return int(v)
		TYPE_ARRAY:
			var out: Array = []
			for e in v:
				out.append(ints(e))
			return out
		TYPE_DICTIONARY:
			var out := {}
			for k in v:
				out[k] = ints(v[k])
			return out
	return v

## Sum of a packed array.
static func sum(p: PackedInt64Array) -> int:
	var s := 0
	for v in p:
		s += v
	return s
