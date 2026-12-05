extends RefCounted
## Deterministic terrain generator. Pure function of (seed, tile x, tile y).
## Thread-safe for concurrent generate_chunk() calls (FastNoiseLite sampling is const).
##
## East-west wrap: noise is sampled in 3D on a cylinder whose circumference is
## WORLD_W tiles (angle = 2*pi*x/W, radius = W/(2*pi)). One tile = one noise unit
## everywhere, and x = W is literally the same point as x = 0, so the seam is invisible.

const Defs = preload("res://sim/defs.gd")
const T = Defs.Terrain

var seed: int
var _elev := FastNoiseLite.new()
var _river := FastNoiseLite.new()
var _moist := FastNoiseLite.new()
var _polar := FastNoiseLite.new()
var _radius: float

func _init(world_seed: int) -> void:
	seed = world_seed
	_radius = float(Defs.WORLD_W) / TAU
	_setup(_elev, 1, 1.0 / 320.0, 5)
	_setup(_river, 2, 1.0 / 260.0, 2)
	_setup(_moist, 3, 1.0 / 70.0, 3)
	_setup(_polar, 4, 1.0 / 40.0, 2)

func _setup(n: FastNoiseLite, salt: int, freq: float, octaves: int) -> void:
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.seed = _mix(seed, salt)
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves

## Derive a 31-bit noise seed from the world seed + a salt (FastNoiseLite seeds are int32).
## Hand-rolled integer hash (not Godot's hash()) so worlds never change with an engine upgrade.
static func _mix(s: int, salt: int) -> int:
	var h := (s ^ (salt * 0x9E3779B1)) & 0xffffffff
	h = ((h ^ (h >> 16)) * 0x45d9f3b) & 0xffffffff
	h = ((h ^ (h >> 16)) * 0x45d9f3b) & 0xffffffff
	h = h ^ (h >> 16)
	return h & 0x7fffffff

## Raw elevation noise at a tile (used by the seam test and the classifier).
func elevation_at(x: int, y: int) -> float:
	var a := TAU * float(posmod(x, Defs.WORLD_W)) / float(Defs.WORLD_W)
	return _elev.get_noise_3d(_radius * cos(a), _radius * sin(a), float(y))

## Same as elevation_at but with an UNwrapped x (the cylinder makes x and x+W identical).
func elevation_at_raw(x: float, y: float) -> float:
	var a := TAU * x / float(Defs.WORLD_W)
	return _elev.get_noise_3d(_radius * cos(a), _radius * sin(a), y)

func terrain_at(x: int, y: int) -> int:
	if y < 0 or y >= Defs.WORLD_H:
		return T.ICE
	var a := TAU * float(posmod(x, Defs.WORLD_W)) / float(Defs.WORLD_W)
	var px := _radius * cos(a)
	var pz := _radius * sin(a)
	return _classify(px, pz, y, _polar_depth(px, pz))

## Tiles of one chunk, row-major (index = ly * CHUNK_SIZE + lx). cx wraps; cy must be in range.
func generate_chunk(cx: int, cy: int) -> PackedByteArray:
	var n := Defs.CHUNK_SIZE
	var out := PackedByteArray()
	out.resize(n * n)
	var x0 := posmod(cx, Defs.WORLD_WIDTH_CHUNKS) * n
	var y0 := cy * n
	var pxs := PackedFloat32Array(); pxs.resize(n)
	var pzs := PackedFloat32Array(); pzs.resize(n)
	var polar := PackedInt32Array(); polar.resize(n)
	var near_pole := y0 < Defs.POLAR_BAND + 64 or y0 + n > Defs.WORLD_H - Defs.POLAR_BAND - 64
	for lx in n:
		var a := TAU * float(x0 + lx) / float(Defs.WORLD_W)
		pxs[lx] = _radius * cos(a)
		pzs[lx] = _radius * sin(a)
		polar[lx] = _polar_depth(pxs[lx], pzs[lx]) if near_pole else Defs.POLAR_BAND
	var i := 0
	for ly in n:
		var y := y0 + ly
		for lx in n:
			out[i] = _classify(pxs[lx], pzs[lx], y, polar[lx])
			i += 1
	return out

func _polar_depth(px: float, pz: float) -> int:
	return Defs.POLAR_BAND + int(_polar.get_noise_3d(px, pz, 0.0) * 48.0)

func _classify(px: float, pz: float, y: int, polar_depth: int) -> int:
	if y < polar_depth or y >= Defs.WORLD_H - polar_depth:
		return T.ICE
	var fy := float(y)
	var e := _elev.get_noise_3d(px, pz, fy)
	if e > 0.40:
		return T.MOUNTAIN
	if e < -0.36:
		return T.WATER
	if e < -0.31:
		return T.SAND
	if e < 0.30:
		var r := absf(_river.get_noise_3d(px, pz, fy))
		if r < 0.018:
			return T.WATER
		if r < 0.032:
			return T.SAND
	if e > 0.29:
		return T.ROCK
	if _moist.get_noise_3d(px, pz, fy) > 0.12:
		return T.FOREST
	return T.GRASS
