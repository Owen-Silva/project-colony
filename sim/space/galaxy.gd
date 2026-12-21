extends RefCounted
## The galaxy: every star system, planet and moon, worked out from (seed, id). Nothing here is saved.
##   var g := Galaxy.new(world_seed, Galaxy.NORMAL)
##   g.system(7)        the star and what orbits it         g.body(7 * 32 + 2)   one planet or moon
##   g.system_pos(7)    where it sits on the map            g.system_name(7), g.body_name(id)
## Rules: integers only; no RNG, no clock, no dictionary order in a result. What a body is never depends on the galaxy's
## size (only the map positions do) nor on what was asked before: the memos are bounded and only save time.
## Body id = system * 32 + slot. Slots: the planets, then the moons (parent by parent). Slots run outward from the
## sun, except in the home system: slot 0 is the home planet, third from the sun, slots 1 and 2 are inside it.
## BODY 0 IS THE HOME PLANET: its surface seed is the world seed itself and its params are neutral. Every other surface
## seed is a bijection of the body id, so no two bodies share one and none has the home planet's.
## Changing any number here changes every galaxy: raise GAL_VER and keep the old rolls for old saves.
## Other civilisations' homes are not placed here.

const Names = preload("res://sim/names.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Climate = preload("res://sim/biomes/climate.gd")
const Params = preload("res://sim/space/planet_params.gd")
const B = Biomes.B
const Mod = Biomes.Mod

const GAL_VER := 1
const SMALL := 40
const NORMAL := 100
const LARGE := 250
const SIZES := [SMALL, NORMAL, LARGE]
const SLOTS := 32                    # ids per system: planets + moons never pass it
const HOME := 0

enum Star { RED, YELLOW, WHITE, BINARY }          # = the family index of Biomes.NATIVE_LIFE
enum Kind { MIXED, MONO, OCEAN, ICE, LAVA, BARREN, GAS }
enum Size { TINY, SMALL, MEDIUM, LARGE, GIANT }

const STAR_TEXT := ["Red dwarf", "Yellow star", "White star", "Twin stars"]
const KIND_TEXT := ["Living world", "Single-biome world", "Ocean world", "Ice world", "Lava world", "Barren world",
	"Gas giant"]
const SIZE_TEXT := ["Tiny", "Small", "Medium", "Large", "Giant"]

const M32 := 0xffffffff
const M31 := 0x7fffffff
## Weights. Rows of KIND_W and MOON_KIND_W: hot, mild, cold; columns = Kind.
const STAR_W := [33, 18, 17, 32]
const STAR_WARMTH := [46000, 56000, 62000, 58000]
const PLANETS_W := [10, 16, 19, 17, 13, 9, 6, 4, 2, 2, 1, 1]      # 1-12 planets
const DEPOSIT_W := [60, 20, 20]
const KIND_W := [
	[22, 12, 0, 0, 36, 18, 12],
	[40, 12, 14, 0, 4, 10, 20],
	[16, 8, 4, 27, 1, 11, 33],
]
const MOON_KIND_W := [
	[12, 8, 3, 0, 7, 70, 0],
	[18, 9, 6, 2, 2, 63, 0],
	[12, 7, 3, 13, 1, 64, 0],
]
const GAS_MOONS_W := [25, 31, 22, 13, 9]          # 0-4 moons
const ROCK_MOONS_W := [58, 25, 12, 5]             # 0-3 moons, medium and large planets
const FLORA_DENSITY_W := [50, 25, 25]
const DAY_W := [60, 20, 20]
const AIR_W := [70, 15, 15]
const WEATHER_W := [50, 25, 25]
const HOT := 52000                                # warmth 0-65535, the same scale as Biomes.CENTRE
const COLD := 22000
const ORBIT_STEP := 6500                          # warmth lost per orbit
const NATIVE_X := 4                               # how much likelier the system's native life is
## Warmth used for the biomes the climate rules place by height or hotspot (they have no centre of their own).
const OVERRIDE_WARMTH := {B.HIGHLANDS: 18000, B.VOLCANIC: 52000, B.BLOSSOM: 36000, B.FLOATSTONE: 34000, B.GEYSER: 8000}
const SUNS_OF_STAR := [2, 0, 0, 1]
const GRAVITY_OF_SIZE := [1, 1, 0, 2, 2]

## Map positions: units, the disc's radius = RADIUS_UNIT * isqrt(size), centre (0, 0).
const RADIUS_UNIT := 1000
const MIN_GAP := 900
const DIRS := 256
## sin of i * 90 / 64 degrees, times 4096.
const QUARTER := [
	0, 101, 201, 301, 401, 501, 601, 700, 799, 897, 995, 1092, 1189, 1285, 1380, 1474, 1567, 1660, 1751, 1842, 1931,
	2019, 2106, 2191, 2276, 2359, 2440, 2520, 2598, 2675, 2751, 2824, 2896, 2967, 3035, 3102, 3166, 3229, 3290, 3349,
	3406, 3461, 3513, 3564, 3612, 3659, 3703, 3745, 3784, 3822, 3857, 3889, 3920, 3948, 3973, 3996, 4017, 4036, 4052,
	4065, 4076, 4085, 4091, 4095, 4096]

const SYS_MEMO := 256
const BODY_MEMO := 512

var world_seed := 0
var size := NORMAL
var _g := 0                          # the galaxy's own hash
var _seed_key := 0
var _sys := {}
var _bodies := {}
var _pos: Array[Vector2i] = []       # built once, in index order
var _names := PackedStringArray()    # built once, in index order

func _init(p_seed: int, p_size: int = NORMAL) -> void:
	world_seed = p_seed
	size = clampi(p_size, 1, LARGE)
	_g = mix(p_seed & M32, ((p_seed >> 32) & M32) + 1)
	_seed_key = mix(_g, 9) & M31

# --- Ids -------------------------------------------------------------------------------------------------------------

static func body_id(sys: int, slot: int) -> int:
	return sys * SLOTS + slot

static func system_of(id: int) -> int:
	return id / SLOTS

static func slot_of(id: int) -> int:
	return id % SLOTS

func has_system(sys: int) -> bool:
	return sys >= 0 and sys < size

func has_body(id: int) -> bool:
	return id >= 0 and id < size * SLOTS and slot_of(id) < int(system(system_of(id)).bodies)

## Every body id of a system, planets first.
func body_ids(sys: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if has_system(sys):
		for k in int(system(sys).bodies):
			out.append(body_id(sys, k))
	return out

## The ids of a planet's moons.
func moon_ids(id: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var sys := system_of(id)
	if not has_body(id) or slot_of(id) >= int(system(sys).planets):
		return out
	var s := system(sys)
	var first: int = s.planets
	for k in slot_of(id):
		first += s.moons[k]
	for k in int(s.moons[slot_of(id)]):
		out.append(body_id(sys, first + k))
	return out

# --- Hashing ---------------------------------------------------------------------------------------------------------

static func mix(h: int, salt: int) -> int:
	return Names.hash32((h & M32) ^ Names.hash32(salt * 0x9E3779B1 + 0x51ed27))

## Index drawn from a weight table by a hash.
static func _pick(w: Array, r: int) -> int:
	var sum := 0
	for x in w:
		sum += x
	r %= sum
	for i in w.size():
		r -= w[i]
		if r < 0:
			return i
	return 0

## A bijection of 0..2^31-1. The bit above every body id keeps the home seed's place out of reach of the others.
func _surface_seed(id: int) -> int:
	var x := (id | 1 << 20) ^ _seed_key
	x = _scramble(x)
	# One spare id stands in for a body that would land on the home planet's seed.
	return x if x != world_seed & M32 else _scramble((1 << 21) ^ _seed_key)

static func _scramble(x: int) -> int:
	x ^= x >> 15
	x = x * 0x2c1b3c6d & M31
	x ^= x >> 12
	x = x * 0x297a2d39 & M31
	return x ^ (x >> 15)

# --- Systems ---------------------------------------------------------------------------------------------------------

## A star system (read-only): id, star (Star), pal_family 0-3, natives [biome ids], deposit 0-2, planets, bodies
## (planets + moons), and per planet slot: kinds, sizes, moons, rings. {} for an id outside the galaxy.
func system(sys: int) -> Dictionary:
	if _sys.has(sys):
		return _sys[sys]
	if not has_system(sys):
		return {}
	var h := mix(_g, 1000 + sys)
	var home := sys == 0
	var star: int = Star.YELLOW if home else _pick(STAR_W, mix(h, 1))
	var life: Array = Biomes.NATIVE_LIFE[star]
	var a := mix(h, 3) % 4
	var natives := PackedByteArray([life[a]])
	if mix(h, 4) % 2 == 1:
		natives.append(life[(a + 1 + mix(h, 5) % 3) % 4])
	var n := 6 + mix(h, 7) % 5 if home else 1 + _pick(PLANETS_W, mix(h, 7))
	var off := mix(h, 8) % 3
	var total := n
	var kinds := PackedByteArray()
	var sizes := PackedByteArray()
	var moons := PackedByteArray()
	var rings := PackedByteArray()
	for k in n:
		var b := mix(h, 100 + k)
		var orbit := orbit_of(sys, k)
		var kind: int = Kind.MIXED
		var sz: int = Size.MEDIUM
		var m := 1
		var ring := 0
		if not (home and k == 0):
			kind = _pick(KIND_W[_band(_warmth_at(h, star, off, orbit))], mix(b, 1))
			var q := mix(b, 2) % 100
			if kind == Kind.GAS:
				sz = Size.GIANT
				m = _pick(GAS_MOONS_W, mix(b, 3))
			else:
				if kind == Kind.BARREN:
					sz = Size.TINY if q < 30 else (Size.SMALL if q < 70 else Size.MEDIUM)
				else:
					sz = Size.SMALL if q < 27 else (Size.MEDIUM if q < 73 else Size.LARGE)
				m = _pick(ROCK_MOONS_W, mix(b, 3)) if sz >= Size.MEDIUM else 0
			var chance := 40 if kind == Kind.GAS else (18 if sz == Size.LARGE and orbit + off >= 3 else 4)
			ring = 1 if mix(b, 4) % 100 < chance else 0
		m = mini(m, SLOTS - total)
		total += m
		kinds.append(kind)
		sizes.append(sz)
		moons.append(m)
		rings.append(ring)
	var out := {
		"id": sys, "star": star, "pal_family": mix(h, 2) % 4, "natives": natives,
		"deposit": _pick(DEPOSIT_W, mix(h, 6)), "planets": n, "bodies": total,
		"kinds": kinds, "sizes": sizes, "moons": moons, "rings": rings, "hash": h, "off": off,
	}
	out.make_read_only()
	if _sys.size() >= SYS_MEMO:
		_sys.clear()
	_sys[sys] = out
	return out

## Place in line from the sun (0 = nearest) of a planet slot.
static func orbit_of(sys: int, slot: int) -> int:
	if sys == 0 and slot < 3:
		return 2 if slot == 0 else slot - 1
	return slot

static func _warmth_at(h: int, star: int, off: int, orbit: int) -> int:
	return clampi(STAR_WARMTH[star] - (orbit + off) * ORBIT_STEP + mix(h, 40 + orbit) % 9001 - 4500, 0, 65535)

static func _band(t: int) -> int:
	return 0 if t >= HOT else (1 if t >= COLD else 2)

# --- Bodies ----------------------------------------------------------------------------------------------------------

## One planet or moon (read-only): id, system, slot, kind (Kind), size (Size), orbit, parent (body id, -1 = a planet),
## moon (its place among the parent's moons), moons (how many it has), rings 0/1, temp 0-65535, landable,
## seed (its surface's world seed), params (PlanetParams). {} for an id nothing has.
func body(id: int) -> Dictionary:
	if _bodies.has(id):
		return _bodies[id]
	if not has_body(id):
		return {}
	var out := _describe(id)
	out.params.make_read_only()
	out.make_read_only()
	if _bodies.size() >= BODY_MEMO:
		_bodies.clear()
	_bodies[id] = out
	return out

func _describe(id: int) -> Dictionary:
	var sys := system_of(id)
	var slot := slot_of(id)
	var s := system(sys)
	var h: int = s.hash
	var off: int = s.off
	var star: int = s.star
	var b := mix(h, 100 + slot)
	var p := slot                    # the planet it is, or orbits
	var is_moon: bool = slot >= int(s.planets)
	var nth := 0
	if is_moon:
		nth = slot - int(s.planets)
		p = 0
		while nth >= s.moons[p]:
			nth -= s.moons[p]
			p += 1
	var orbit := orbit_of(sys, p)
	var t := _warmth_at(h, star, off, orbit)
	var kind: int = s.kinds[p]
	var sz: int = s.sizes[p]
	if is_moon:
		kind = _pick(MOON_KIND_W[_band(t)], mix(b, 1))
		sz = Size.TINY if mix(b, 2) % 100 < 60 or sz < Size.LARGE else Size.SMALL
	var out := {
		"id": id, "system": sys, "slot": slot, "kind": kind, "size": sz, "orbit": orbit,
		"parent": body_id(sys, p) if is_moon else -1, "moon": nth, "moons": 0 if is_moon else int(s.moons[p]),
		"rings": 0 if is_moon else int(s.rings[p]), "temp": t, "landable": kind != Kind.GAS,
	}
	if id == HOME:
		out["seed"] = world_seed
		out["params"] = Params.neutral(Climate.roll_start_set_wide(world_seed))
		return out
	out["seed"] = _surface_seed(id)
	var bare := kind == Kind.BARREN
	var moist := mix(b, 10) % 3 - 1
	var water := mix(b, 11) % 3 - 1
	match kind:
		Kind.OCEAN:
			moist = 1
			water = 1
		Kind.LAVA, Kind.BARREN:
			moist = -1
			water = -1
		Kind.ICE:
			water = -(mix(b, 11) % 2)
		Kind.GAS:
			moist = 0
			water = 0
	var flora := 0
	if not bare and kind != Kind.GAS:
		flora = Params.flora_pack(mix(b, 13) % 3, _pick(FLORA_DENSITY_W, mix(b, 14)))
	var biomes := _roll_biomes(kind, b, t, 32000 + moist * 20000, s.natives)
	var pal := PackedByteArray()
	for j in biomes.size():
		var q := mix(b, 60 + j)
		pal.append(Params.pal_pack(int(s.pal_family) if q % 100 < 60 else (q >> 8) % 4, (q >> 12) % 3, (q >> 16) % 4))
	var in_sky := 0
	if s.rings[p] == 1:
		in_sky = 3
	elif is_moon:
		in_sky = 1 if s.moons[p] < 4 else 2
	elif s.moons[p] > 0:
		in_sky = 1 if s.moons[p] < 3 else 2
	var dq := mix(b, 18)
	var lock := 50 if star == Star.RED and orbit + off <= 2 and not is_moon else 3
	var mods := 0
	mods = Biomes.mod_set(mods, Mod.DAY, _pick(DAY_W, mix(b, 15)))
	mods = Biomes.mod_set(mods, Mod.SUNS, SUNS_OF_STAR[star])
	mods = Biomes.mod_set(mods, Mod.MOONS, in_sky)
	mods = Biomes.mod_set(mods, Mod.GRAVITY, GRAVITY_OF_SIZE[sz])
	mods = Biomes.mod_set(mods, Mod.AIR, 1 if bare else _pick(AIR_W, mix(b, 16)))
	mods = Biomes.mod_set(mods, Mod.WEATHER, 1 if bare else _pick(WEATHER_W, mix(b, 17)))
	mods = Biomes.mod_set(mods, Mod.DEPOSITS, int(s.deposit) if dq % 100 < 60 else (dq >> 8) % 3)
	mods = Biomes.mod_set(mods, Mod.TIDAL, 1 if mix(b, 19) % 100 < lock else 0)
	out["params"] = {
		"biomes": biomes, "pal": pal, "sky": mix(mix(h, 100 + p), 12) % Params.SKY_COUNT, "flora": flora,
		"warmth": -2 if t < 9000 else (-1 if t < 20000 else (0 if t < 46000 else (1 if t < 56000 else 2))),
		"moist": moist, "water": water, "mods": mods,
	}
	return out

## The biome set, landing biome first. Themed worlds have fixed sets; the rest draw without repeats from every biome
## but BARREN, nearest climate and native life likeliest. The first two of a longer set always have a climate of their
## own, so the climate map has somewhere to put them.
static func _roll_biomes(kind: int, b: int, t: int, m: int, natives: PackedByteArray) -> PackedByteArray:
	match kind:
		Kind.GAS:
			return PackedByteArray()
		Kind.BARREN:
			return PackedByteArray([B.BARREN])
		Kind.LAVA:
			return PackedByteArray([B.VOLCANIC])
		Kind.ICE:
			return PackedByteArray([B.TUNDRA, B.GEYSER]) if mix(b, 20) % 2 == 1 else PackedByteArray([B.TUNDRA])
	var count := 1
	if kind == Kind.OCEAN:
		count = 1 + mix(b, 21) % 3
	elif kind == Kind.MIXED:
		count = 3 + mix(b, 21) % 5
	var w := PackedInt32Array()
	var climate := PackedInt32Array()          # the same weights, 0 for a biome without a climate centre
	var sum := 0
	var climate_sum := 0
	for i in range(B.BARREN):
		var c: Array = Biomes.CENTRE[i]
		var own: bool = c[0] >= 0
		var dt := absi((c[0] if own else OVERRIDE_WARMTH[i]) - t)
		var dm := absi(c[1] - m) if own else 12000
		var v := maxi(2, 30 - (2 * dt + dm) / 3500)
		if natives.has(i):
			v *= NATIVE_X
		w.append(v)
		sum += v
		climate.append(v if own else 0)
		climate_sum += v if own else 0
	var out := PackedByteArray()
	for j in count:
		var limited := kind != Kind.MONO and j < 2
		var from := climate if limited else w
		var r := mix(b, 22 + j) % (climate_sum if limited else sum)
		var z := 0
		while r >= from[z]:
			r -= from[z]
			z += 1
		out.append(z)
		sum -= w[z]
		climate_sum -= climate[z]
		w[z] = 0
		climate[z] = 0
	var ti := out.find(B.TEMPERATE)
	if ti > 0:                       # slot 0 draws with the shared base art, which is temperate's
		out.remove_at(ti)
		out.insert(0, B.TEMPERATE)
	return out

# --- The map ---------------------------------------------------------------------------------------------------------

static func isin(dir: int) -> int:
	dir &= DIRS - 1
	var q := dir & 63
	match dir >> 6:
		0:
			return QUARTER[q]
		1:
			return QUARTER[64 - q]
		2:
			return -QUARTER[q]
	return -QUARTER[64 - q]

static func isqrt(n: int) -> int:
	var r := 0
	while (r + 1) * (r + 1) <= n:
		r += 1
	return r

func radius() -> int:
	return RADIUS_UNIT * isqrt(size)

func system_pos(sys: int) -> Vector2i:
	if _pos.is_empty():
		_place()
	return _pos[sys] if has_system(sys) else Vector2i.ZERO

## Two loose spiral arms and a scatter between them, the home system halfway out. Each star takes the first of its
## 24 tries that keeps MIN_GAP to the ones before it, else the try with the most room.
func _place() -> void:
	var rad := radius()
	var out: Array[Vector2i] = []
	for i in size:
		var h := mix(mix(_g, 5000 + i), size)
		var best := Vector2i.ZERO
		var best_d := -1
		for a in 24:
			var r := maxi(mix(h, a * 4) % rad, mix(h, a * 4 + 1) % rad)
			if i == 0:
				r = rad * 45 / 100
			var q := mix(h, a * 4 + 2)
			var dir := (q >> 8) % DIRS
			if q % 100 < 72:         # on an arm: they trail by 0.6 of a turn from the middle to the rim
				dir = (q >> 8) % 2 * 128 + r * 154 / rad + (q >> 10) % 23 + (q >> 16) % 23 - 22
			var j := mix(h, a * 4 + 3)
			var at := Vector2i(r * isin(dir + 64) / 4096 + j % 301 - 150, r * isin(dir) / 4096 + (j >> 10) % 301 - 150)
			var near := M31
			for o in out:
				var d := o - at
				near = mini(near, d.x * d.x + d.y * d.y)
			if near > best_d:
				best = at
				best_d = near
			if near >= MIN_GAP * MIN_GAP:
				break
		out.append(best)
	_pos = out

# --- Names -----------------------------------------------------------------------------------------------------------

## The star's name: no other system in this galaxy has it, nor the home planet.
func system_name(sys: int) -> String:
	if _names.is_empty():
		var used := {Names.planet_name(world_seed): true}
		var out := PackedStringArray()
		for i in size:
			var v := 0
			var n := Names.planet_name(mix(_g, 9000 + i), v)
			while used.has(n):
				v += 1
				n = Names.planet_name(mix(_g, 9000 + i), v)
			used[n] = true
			out.append(n)
		_names = out
	return _names[sys] if has_system(sys) else ""

## "Veyra IV", its second moon "Veyra IV b". The home planet has its own name (`home_name` when the player chose one).
func body_name(id: int, home_name: String = "") -> String:
	var d := body(id)
	if d.is_empty():
		return ""
	if d.parent >= 0:
		return body_name(d.parent, home_name) + " " + "abcdefgh"[d.moon]
	if id == HOME:
		return home_name if home_name != "" else Names.planet_name(world_seed)
	return system_name(d.system) + " " + numeral(int(d.orbit) + 1)

static func numeral(n: int) -> String:
	return ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII"][n]

# --- Proof -----------------------------------------------------------------------------------------------------------

const DIGEST_KEYS := ["id", "kind", "size", "orbit", "parent", "moon", "moons", "rings", "temp", "seed"]
const DIGEST_PARAMS := ["sky", "flora", "warmth", "moist", "water", "mods"]

## One number over every body (the home planet's biomes are Climate's own, so they stay out).
func digest() -> int:
	var a := Names.hash32(0x47414c)
	for sys in size:
		for id in body_ids(sys):
			var d := body(id)
			for k in DIGEST_KEYS:
				a = _fold(a, d[k])
			for k in DIGEST_PARAMS:
				a = _fold(a, d.params[k])
			if id != HOME:
				a = _fold(a, d.params.biomes.size())
				for v in d.params.biomes:
					a = _fold(a, v)
				for v in d.params.pal:
					a = _fold(a, v)
	return a

## One number over the map: every position and system name.
func map_digest() -> int:
	var a := Names.hash32(0x4d4150)
	for sys in size:
		var p := system_pos(sys)
		a = _fold(_fold(a, p.x), p.y)
		for c in system_name(sys).to_utf8_buffer():
			a = _fold(a, c)
	return a

static func _fold(a: int, v: int) -> int:
	return Names.hash32(a ^ Names.hash32((v & M32) + 0x9e37))
