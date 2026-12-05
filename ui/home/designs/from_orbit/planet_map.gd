extends RefCounted
## From Orbit: the planet's surface as an equirectangular colour map, made from the game's REAL world
## generator (sim/world_gen.gd: same seed, same seeded noise fields, same terrain thresholds) and
## coloured from the art palette (game/art/palette.gd), plus a matching cloud-cover map.
##
## Scale: the real world is 20480 tiles round, so its lakes and mountains (elevation noise ~320 tiles)
## would be 1-2 px specks on a globe. The globe wraps the generator's noise on a PREVIEW cylinder of
## PREVIEW_TILES tiles instead (the same cylinder trick that makes the real world wrap E-W), so x = 0
## and x = W are the same point and the globe turns without a seam. Ice caps use the generator's own
## polar band depth + jitter noise.
##
## Speed: _class() is WorldGen._classify() inlined (one elevation sample per texel instead of two) and
## the per-column cylinder/polar values are cached; test_home_from_orbit.gd checks _class() against
## the generator's own _classify() so the two cannot drift apart. Rows are independent, so the design
## fills them on WorkerThreadPool (FastNoiseLite sampling is const / thread-safe).
## Pure and deterministic: the same seed gives the same bytes on every run.

const WorldGen = preload("res://sim/world_gen.gd")
const Defs = preload("res://sim/defs.gd")
const P = preload("res://game/art/palette.gd")
const T = Defs.Terrain

const PREVIEW_TILES := 2048            # circumference of the preview cylinder, in generator tiles
const CLOUD_DIV := 2                   # cloud map is (w / 2) x (h / 2): chunkier, cheaper clouds

var seed: int
var w: int
var h: int
var color := PackedByteArray()         # RGBA8, w * h
var cloud := PackedByteArray()         # RGBA8, (w / CLOUD_DIV) * (h / CLOUD_DIV): R = cover 0..255
var gen: WorldGen
var _cloud_n := FastNoiseLite.new()
var _wisp_n := FastNoiseLite.new()
var _radius: float
var _px := PackedFloat32Array()        # per column: cylinder x, z
var _pz := PackedFloat32Array()
var _polar := PackedInt32Array()       # per column: ice band depth (generator tiles)

func _init(world_seed: int, width: int = 512, height: int = 256) -> void:
	seed = world_seed
	w = width
	h = height
	gen = WorldGen.new(seed)
	_radius = float(PREVIEW_TILES) / TAU
	color.resize(w * h * 4)
	cloud.resize(cw() * ch() * 4)
	_px.resize(w); _pz.resize(w); _polar.resize(w)
	for i in w:
		var a := TAU * (float(i) + 0.5) / float(w)
		_px[i] = _radius * cos(a)
		_pz[i] = _radius * sin(a)
		_polar[i] = gen._polar_depth(_px[i], _pz[i])
	_cloud_n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_cloud_n.seed = WorldGen._mix(seed, 41)
	_cloud_n.frequency = 1.0 / 210.0
	_cloud_n.fractal_type = FastNoiseLite.FRACTAL_FBM
	_cloud_n.fractal_octaves = 4
	_wisp_n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_wisp_n.seed = WorldGen._mix(seed, 42)
	_wisp_n.frequency = 1.0 / 70.0
	_wisp_n.fractal_type = FastNoiseLite.FRACTAL_FBM
	_wisp_n.fractal_octaves = 2

func cw() -> int:
	return w / CLOUD_DIV

func ch() -> int:
	return h / CLOUD_DIV

## Work items for a group task: rows 0..h-1 are surface rows, h..h+ch()-1 are cloud rows.
func task_count() -> int:
	return h + ch()

func run_item(n: int) -> void:
	if n < h:
		_row(n)
	else:
		_cloud_row(n - h)

## Fill both maps on the calling thread (tools / tests; the design uses WorkerThreadPool).
func build() -> void:
	for n in task_count():
		run_item(n)

func color_image() -> Image:
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, color)

func cloud_image() -> Image:
	return Image.create_from_data(cw(), ch(), false, Image.FORMAT_RGBA8, cloud)

## Generator tile row for a map row.
func tile_y(j: int) -> int:
	return int((float(j) + 0.5) / float(h) * float(PREVIEW_TILES) * 0.5)

## Terrain id at a map texel (tests).
func terrain(i: int, j: int) -> int:
	i = posmod(i, w)
	var y := tile_y(j)
	if _icy(i, y):
		return T.ICE
	return _class(_px[i], _pz[i], y, gen._elev.get_noise_3d(_px[i], _pz[i], float(y)))

func _icy(i: int, y: int) -> bool:
	return y < _polar[i] or y >= PREVIEW_TILES / 2 - _polar[i]

## WorldGen._classify() below the ice test, with the elevation sample passed in (keep in sync: the
## test compares the two on thousands of points).
func _class(px: float, pz: float, y: int, e: float) -> int:
	var fy := float(y)
	if e > 0.40:
		return T.MOUNTAIN
	if e < -0.36:
		return T.WATER
	if e < -0.31:
		return T.SAND
	if e < 0.30:
		var r := absf(gen._river.get_noise_3d(px, pz, fy))
		if r < 0.018:
			return T.WATER
		if r < 0.032:
			return T.SAND
	if e > 0.29:
		return T.ROCK
	if gen._moist.get_noise_3d(px, pz, fy) > 0.12:
		return T.FOREST
	return T.GRASS

func _row(j: int) -> void:
	var y := tile_y(j)
	var fy := float(y)
	var k := j * w * 4
	for i in w:
		var col: Color
		if _icy(i, y):
			var edge := y < _polar[i] - 6 or y >= PREVIEW_TILES / 2 - _polar[i] + 6
			col = P.ICE[3] if edge else P.ICE[2]
		else:
			var e := gen._elev.get_noise_3d(_px[i], _pz[i], fy)
			col = _tone(_class(_px[i], _pz[i], y, e), e)
		color[k] = col.r8; color[k + 1] = col.g8; color[k + 2] = col.b8; color[k + 3] = 255
		k += 4

## Clouds: FBM on the same cylinder (seamless E-W), banded by latitude (two storm belts and the
## equator) with fine wisps; stored as cover 0..255, the globe shader cuts it into cel tones.
func _cloud_row(j: int) -> void:
	var cwv := cw()
	var y := (float(j) + 0.5) / float(ch()) * float(PREVIEW_TILES) * 0.5
	var lat := (float(j) + 0.5) / float(ch()) * 2.0 - 1.0     # -1 north .. 1 south
	var belt := 0.55 * exp(-pow((absf(lat) - 0.42) / 0.16, 2.0)) + 0.35 * exp(-pow(lat / 0.12, 2.0))
	var k := j * cwv * 4
	for i in cwv:
		var a := TAU * (float(i) + 0.5) / float(cwv)
		var px := _radius * cos(a)
		var pz := _radius * sin(a)
		var n := _cloud_n.get_noise_3d(px, pz, y * 1.6) * 0.5 + 0.5
		var wisp := _wisp_n.get_noise_3d(px, pz * 0.6, y * 3.0) * 0.5 + 0.5
		var cov := clampf(n * 1.15 + belt * 0.5 + (wisp - 0.5) * 0.4 - 0.5, 0.0, 1.0)
		cloud[k] = int(cov * 255.0); cloud[k + 1] = 0; cloud[k + 2] = 0; cloud[k + 3] = 255
		k += 4

## Palette colour for a terrain + elevation (cel bands by height, so relief reads from orbit).
static func _tone(t: int, e: float) -> Color:
	match t:
		T.WATER:
			if e < -0.52: return P.WATER[0]
			if e < -0.43: return P.WATER[1]
			if e < -0.375: return P.WATER[2]
			return P.WATER[3]
		T.SAND:
			return P.SAND[2]
		T.MOUNTAIN:
			if e > 0.55: return P.ICE[3]          # snow on the highest peaks
			if e > 0.47: return P.MOUNTAIN[3]
			return P.MOUNTAIN[2]
		T.ROCK:
			return P.STONE[2]
		T.FOREST:
			return P.LEAF[1] if e < 0.05 else P.PINE[2]
		_:
			if e > 0.15: return P.GRASS[1]
			if e < -0.2: return P.GRASS[3]
			return P.GRASS[2]
