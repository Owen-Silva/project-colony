extends RefCounted
## Settlement sites clear trees, bushes and boulders in world generation (lane civs, 2026-12-05).
## Called from sim/world_gen.gd only for chunks that a site overlaps (WorldGen.civ_sites, set once by
## sim/civs/civs.gd); every other chunk pays one dictionary lookup. Pure: the result depends only on the
## tile and the (fixed) site list, so a chunk regenerated after cache eviction is identical.
## The edge is ragged (0-2 tiles, hashed per tile) so a clearing looks cut, not stamped.

const Defs = preload("res://sim/defs.gd")
const T = Defs.Terrain

static func _cleared(t: int) -> bool:
	return t == T.FOREST or t == T.BUSH or t == T.BOULDER

static func _ihash(a: int, b: int, salt: int) -> int:
	var h := (a * 374761393 + b * 668265263 + salt) & 0xffffffff
	h = ((h ^ (h >> 15)) * 0x2c1b3c6d) & 0xffffffff
	h = ((h ^ (h >> 12)) * 0x297a2d39) & 0xffffffff
	return (h ^ (h >> 15)) & 0x7fffffff

## Inside a site (x wrapped)? sites = [[cx, cy, r], ...].
static func inside(x: int, y: int, sites: Array, salt: int) -> bool:
	for s in sites:
		var dx := Defs.wrap_dx(x, int(s[0]))
		var dy := y - int(s[1])
		var r: int = int(s[2]) - _ihash(x, y, salt) % 3
		if dx * dx + dy * dy <= r * r:
			return true
	return false

static func clear_tile(t: int, x: int, y: int, sites: Array, salt: int) -> int:
	if _cleared(t) and inside(posmod(x, Defs.WORLD_W), y, sites, salt):
		return T.GRASS
	return t

## Clear one generated chunk in place (x0, y0 = its top-left tile, x0 wrapped). Per row and site only
## the circle's span is visited; tiles inside r - 2 clear without hashing (the ragged edge is 0-2 tiles).
static func clear_chunk(out: PackedByteArray, x0: int, y0: int, sites: Array, salt: int) -> void:
	var n := Defs.CHUNK_SIZE
	for s in sites:
		var r: int = int(s[2])
		var rin := maxi(r - 2, 0)
		var dx0 := Defs.wrap_dx(x0, int(s[0]))          # chunk's left column relative to the site centre
		for ly in n:
			var dy := y0 + ly - int(s[1])
			if dy < -r or dy > r:
				continue
			var half := _isqrt(r * r - dy * dy)
			var inner := _isqrt(rin * rin - dy * dy) if absi(dy) <= rin else -1
			var lx0 := maxi(0, -half - dx0)
			var lx1 := mini(n - 1, half - dx0)
			var row := ly * n
			for lx in range(lx0, lx1 + 1):
				var i := row + lx
				if not _cleared(out[i]):
					continue
				var dx := dx0 + lx
				if absi(dx) <= inner or inside(x0 + lx, y0 + ly, [s], salt):
					out[i] = T.GRASS

static func _isqrt(v: int) -> int:
	if v <= 0:
		return 0
	var q := int(sqrt(float(v)))
	while q * q > v:
		q -= 1
	while (q + 1) * (q + 1) <= v:
		q += 1
	return q
