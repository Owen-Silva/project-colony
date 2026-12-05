extends RefCounted
## Time-lapse script: one spot in the valley, a colony growing in fast-forward, then a quick rewind.
## Everything on screen is a pure function of the loop time t (0 <= t < LOOP), so the loop has no seam
## and any moment can be rendered on demand (tests, screenshots).
##   g(t)      "growth clock": = t while growing, runs back to 0 during the rewind (R0..R1), 0 after.
##   fade(t)   colony opacity: 1 while growing, eases to 0 over the rewind, 0 after (an empty clearing).
##   Every colony item's own opacity is a function of g and is 0 at g = 0, so t = LOOP and t = 0 match.
##   day_time(t) runs forward the whole loop; LOOP is a whole number of days so the sky never jumps.
## Coordinates are in art px (32 per tile); building tiles are footprint top-left tiles.

const LOOP := 54.0           # seconds per loop
const DAY := 6.0             # seconds per in-game day (9 days per loop)
const DAYLIGHT := 0.7        # share of each day spent dawn..dusk (nights flash by faster)
const R0 := 48.5             # rewind starts
const R1 := 51.8             # rewind ends: empty clearing at night, then dawn = t 0
const G_MAX := 50.0          # g range stored in the ground-wear texture (R8 / G_MAX)
const TILE := 32

## [id, kind, tile x, tile y, tiles w, tiles h, build start g, build done g]
## kind "tent" is drawn by extra_art.gd; the rest are the game's own building sprites.
const BUILDINGS := [
	["crate", "crate", 11, 8, 1, 1, 0.25, 0.25],
	["tent", "tent", 12, 8, 1, 1, 0.55, 0.55],
	["fire1", "campfire", 11, 10, 1, 1, 0.9, 0.9],
	["shelter1", "shelter", 8, 6, 2, 2, 2.0, 5.2],
	["woodcutter", "woodcutter", 4, 8, 2, 2, 6.6, 9.6],
	["storage", "storage", 13, 6, 2, 2, 11.0, 14.2],
	["farm", "farm", 5, 11, 2, 2, 15.2, 18.2],
	["quarry", "quarry", 5, 4, 2, 2, 20.4, 23.6],
	["forager", "forager", 17, 11, 2, 2, 24.6, 27.6],
	["sawmill", "sawmill", 15, 9, 2, 2, 28.6, 31.8],
	["shelter2", "shelter", 17, 6, 2, 2, 32.6, 35.8],
	["fire2", "campfire", 14, 12, 1, 1, 37.0, 38.2],
]
const TENT_GONE := 36.4      # everyone sleeps under a roof: the camp tent is packed away

## Worn paths: [waypoints (px), wear start g, wear end g, half width px]. Centre wears first, then widens.
const PATHS := [
	[[Vector2(370, 318), Vector2(332, 300), Vector2(300, 276), Vector2(288, 262)], 3.0, 10.0, 6.5],
	[[Vector2(366, 326), Vector2(304, 334), Vector2(236, 338), Vector2(164, 330)], 8.0, 16.0, 6.5],
	[[Vector2(378, 316), Vector2(414, 296), Vector2(440, 276), Vector2(448, 262)], 12.0, 18.0, 6.0],
	[[Vector2(358, 334), Vector2(322, 346), Vector2(290, 354)], 17.0, 22.0, 5.5],
	[[Vector2(196, 424), Vector2(218, 400), Vector2(222, 372), Vector2(196, 360), Vector2(170, 336)], 18.5, 24.0, 4.5],
	[[Vector2(164, 326), Vector2(170, 280), Vector2(182, 236), Vector2(192, 200)], 21.0, 28.0, 5.0],
	[[Vector2(384, 330), Vector2(440, 352), Vector2(500, 384), Vector2(548, 404), Vector2(576, 424)], 25.0, 32.0, 5.5],
	[[Vector2(440, 352), Vector2(486, 362), Vector2(512, 360)], 28.6, 34.0, 5.0],
	[[Vector2(448, 268), Vector2(496, 280), Vector2(548, 276), Vector2(576, 262)], 33.0, 39.0, 5.0],
	[[Vector2(460, 412), Vector2(470, 392), Vector2(474, 370)], 37.0, 42.0, 4.0],
]
## The plaza round the crate and the fire: [centre, radius x, radius y, wear start, wear end].
const PLAZA := [Vector2(374, 320), 34.0, 26.0, 4.0, 30.0]

## Field tiles: tilled one by one, then green -> gold -> harvested, staggered across the field.
const FIELD_RECT := Rect2i(7, 11, 4, 3)        # tiles
const FIELD_TILL := 18.6                        # first tile tilled
const FIELD_TILL_STEP := 0.22                   # per tile
const CROP_CYCLE := 9.0                         # g seconds per sow -> ripe -> harvest
const CROP_STAGGER := 0.12                      # per tile

## Loose trees chopped as the colony needs room/wood: [tile x, tile y, chop g]. Forest trees are
## generated from the terrain; these are extra.
const CHOPS := [
	[9, 6, 1.6], [8, 7, 2.2], [5, 9, 6.0], [4, 8, 6.4], [14, 7, 10.6], [6, 12, 14.6], [8, 12, 15.4],
	[10, 13, 16.2], [16, 10, 27.8], [18, 7, 31.6], [15, 12, 36.0],
]
## Forest-edge trees the woodcutter takes over time (the forest recedes): [tile x, tile y, chop g].
const EDGE_CHOPS := [[3, 7, 11.0], [3, 9, 13.5], [3, 10, 17.0], [2, 8, 21.0], [3, 6, 24.5],
	[3, 11, 29.0], [2, 9, 33.5], [2, 10, 38.0]]

## Lantern posts along the main paths: [px, appear g].
const LANTERNS := [[Vector2(338, 296), 38.6], [Vector2(244, 346), 39.4], [Vector2(424, 292), 40.0],
	[Vector2(470, 364), 40.6], [Vector2(530, 288), 41.2]]

## Walkers: [path index (or -1 = plaza loop), appear g, speed px/s, phase 0..1, anim, cloth tint]
const WALKERS := [
	[0, 1.2, 70.0, 0.0, "walk", 0], [1, 7.0, 64.0, 0.4, "carry", 1], [2, 12.0, 76.0, 0.2, "walk", 2],
	[3, 18.0, 58.0, 0.7, "carry", 0], [5, 22.0, 66.0, 0.5, "carry", 1], [6, 26.0, 72.0, 0.1, "walk", 2],
	[7, 30.0, 60.0, 0.6, "carry", 0], [8, 34.0, 70.0, 0.3, "walk", 1], [-1, 36.0, 40.0, 0.8, "walk", 2],
]
## Workers standing at a job: [px, appear g, anim, flip]
const WORKERS := [[Vector2(116, 262), 10.0, "chop", true], [Vector2(122, 312), 14.0, "chop", true],
	[Vector2(250, 400), 21.0, "idle", false], [Vector2(164, 168), 24.0, "chop", false]]
## Sheep grazing by the forager: [home px, appear g]
const SHEEP := [[Vector2(616, 396), 27.0], [Vector2(588, 452), 28.0], [Vector2(640, 438), 29.5]]

static func smooth(x: float) -> float:
	x = clampf(x, 0.0, 1.0)
	return x * x * (3.0 - 2.0 * x)

static func wrapt(t: float) -> float:
	return fposmod(t, LOOP)

static func g(t: float) -> float:
	t = wrapt(t)
	if t < R0:
		return t
	if t < R1:
		return R0 * (1.0 - smooth((t - R0) / (R1 - R0)))
	return 0.0

static func fade(t: float) -> float:
	t = wrapt(t)
	if t < R0:
		return 1.0
	if t < R1:
		return 1.0 - smooth((t - R0) / ((R1 - R0) * 0.9))
	return 0.0

static func rewinding(t: float) -> bool:
	t = wrapt(t)
	return t >= R0 and t < R1

## Day fraction for the grade curve (0 = midnight, 0.5 = noon). Starts at first light (0.25).
static func day_time(t: float) -> float:
	var u := fposmod(t, DAY) / DAY
	var d: float
	if u < DAYLIGHT:
		d = lerpf(0.25, 0.76, u / DAYLIGHT)
	else:
		d = lerpf(0.76, 1.25, (u - DAYLIGHT) / (1.0 - DAYLIGHT))
	return fposmod(d, 1.0)

static func day_number(t: float) -> int:
	var gt := g(t)
	return int(floor(gt / DAY)) + 1

## Sun progress across the daylight part of the day, -1 at night (shadow swing, logo dial).
static func sun(t: float) -> float:
	var u := fposmod(t, DAY) / DAY
	return u / DAYLIGHT if u < DAYLIGHT else -1.0

## Build progress 0..1 of a building entry at growth clock gt.
## Progress 0..1 through the night part of the day (0 by day).
static func night_u(t: float) -> float:
	var u := fposmod(t, DAY) / DAY
	return (u - DAYLIGHT) / (1.0 - DAYLIGHT) if u >= DAYLIGHT else 0.0

static func build_progress(b: Array, gt: float) -> float:
	var s: float = b[6]
	var e: float = b[7]
	if e <= s:
		return 1.0 if gt >= s else 0.0
	return clampf((gt - s) / (e - s), 0.0, 1.0)

## Ripe/young/bare shares of field tile i at growth clock gt: [till alpha, young, ripe].
static func crop_state(i: int, gt: float) -> Array:
	var till := FIELD_TILL + i * FIELD_TILL_STEP
	var tilled := smooth((gt - till) / 0.4)
	var c := gt - (till + 1.2) - i * CROP_STAGGER
	if c < 0.0:
		return [tilled, 0.0, 0.0]
	var u := fposmod(c, CROP_CYCLE) / CROP_CYCLE
	var young := 0.0
	var ripe := 0.0
	if u < 0.1:
		young = smooth(u / 0.1)
	elif u < 0.45:
		young = 1.0
	elif u < 0.6:
		var k := smooth((u - 0.45) / 0.15)
		young = 1.0 - k
		ripe = k
	elif u < 0.86:
		ripe = 1.0
	else:
		ripe = 1.0 - smooth((u - 0.86) / 0.06)
	return [tilled, young, ripe]

static func foot(b: Array) -> Vector2:
	return Vector2(b[2] * TILE + b[4] * TILE / 2, (b[3] + b[5]) * TILE - 1)
