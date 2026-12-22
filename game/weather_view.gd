extends RefCounted
## Lane sun-l5: the weather on screen. VIEW-ONLY: reads the sim, never writes it. Owned by game/night_overlay.gd, which
## feeds these values to grade.gdshader each frame (rain streaks, snow flakes, a fog veil, the wind's slant, and a haze
## on the screen edge a storm is coming from); game/audio/ambience.gd asks kind_here() for its beds.
## Weather off (the colony has no local weather yet): today's storm rain exactly (sim.storm_t, the 0.35 slant).
## TODO(sun-l3 API): wired to the stub names in sim/weather.gd (cell_at, eta). When sun-l3 lands, edge haze can use
## Weather.incoming(sim, x, y) (one call, the real nearest system) instead of the eight upwind samples in _edge().

const Defs = preload("res://sim/defs.gd")
const Weather = preload("res://sim/weather.gd")

const TILT := 0.35                 # today's rain slant (x per y, falling left): weather off, and calm local rain
const FADE := 0.5                  # per second: ~2 s fade in / out, like today's rain
const EDGE_EVERY := 0.5            # s between upwind looks for the edge haze
const EDGE_R := [256, 512]         # tiles out: one and two weather cells (sun-l3's table is 256 x 256 tiles a byte)
## sun-l3's wind dirs (where the weather moves TO): 0 E, 1 SE, 2 S, 3 SW, 4 W, 5 NW, 6 N, 7 NE. Screen: +x east, +y south.
const DIRS := [Vector2(1, 0), Vector2(0.7071, 0.7071), Vector2(0, 1), Vector2(-0.7071, 0.7071), Vector2(-1, 0),
	Vector2(-0.7071, -0.7071), Vector2(0, -1), Vector2(0.7071, -0.7071)]
const SAND := 6                    # sun-l3's extra kind (a dust veil): drawn like fog in sand colour

## View-only override for shots and the look bench: "", "rain", "snow", "fog", "gale", "edge" (main arg --wx=).
static var force := ""

var rain := 0.0
var snow := 0.0
var fog := 0.0
var wind_tilt := TILT
var fog_col := Color(0.86, 0.88, 0.90)
var edge_dir := Vector2.ZERO       # screen direction (unit) of the edge a storm is coming from
var edge_amt := 0.0
var kind := Weather.CLEAR          # the weather at the camera (tests, HUD)
var level := 0
var _edge_t := 0.0
var _edge_want := 0.0

## Is local weather running for this world? sun-l3 sets the colony field wx_on (absent on the stub: today's rain).
static func weather_on(sim) -> bool:
	var c = sim.get("colony") if sim != null else null
	return c != null and c.get("wx_on") == true

## The weather kind and level at a tile, for the view and the ambience: weather off = today's storm as heavy rain.
static func here(sim, tx: int, ty: int) -> Vector2i:
	if force != "":
		return Vector2i(_forced_kind(), 2)
	if not weather_on(sim):
		return Vector2i(Weather.RAIN, 3) if sim != null and sim.storm_t > 0 else Vector2i(Weather.CLEAR, 0)
	var c: int = Weather.cell_at(sim, tx, clampi(ty, 0, Defs.WORLD_H - 1))
	return Vector2i(c & 7, (c >> 3) & 3)

static func _forced_kind() -> int:
	match force:
		"rain":
			return Weather.RAIN
		"snow":
			return Weather.SNOW
		"fog":
			return Weather.FOG
		"gale":
			return Weather.GALE
	return Weather.CLEAR

## One frame. at = the camera's tile (null: no camera, e.g. a test's fake main: weather-off values only).
func update(sim, at, delta: float) -> void:
	var wr := 0.0
	var ws := 0.0
	var wf := 0.0
	var tilt := TILT
	var fc := Color(0.86, 0.88, 0.90)
	if force == "" and not weather_on(sim):
		kind = Weather.RAIN if sim.storm_t > 0 else Weather.CLEAR
		level = 3 if kind == Weather.RAIN else 0
		wr = 1.0 if kind == Weather.RAIN else 0.0
		_edge_want = 0.0
	else:
		var dir := 0
		if force != "":
			kind = _forced_kind()
			level = 2
			dir = 4                                  # west, like today's slant
		elif at != null:
			var c: int = Weather.cell_at(sim, at.x, clampi(at.y, 0, Defs.WORLD_H - 1))
			kind = c & 7
			level = (c >> 3) & 3
			dir = (c >> 5) & 7
		else:
			kind = Weather.CLEAR
			level = 0
		var amt := 0.4 + 0.2 * level                 # level 0 light .. 3 severe
		var dx: float = DIRS[dir].x
		if kind == Weather.RAIN:
			wr = amt
			tilt = -dx * (0.25 + 0.1 * level) if absf(dx) > 0.1 else 0.12
		elif kind == Weather.GALE:
			wr = 0.35 + 0.15 * level
			tilt = -dx * 0.9 if absf(dx) > 0.1 else 0.5
		elif kind == Weather.SNOW:
			ws = amt
			tilt = -dx * (0.2 + 0.15 * level)
		elif kind == Weather.FOG:
			wf = amt
		elif kind == SAND:
			wf = amt
			fc = Color(0.86, 0.74, 0.52)
		_edge_t -= delta
		if force == "edge":
			edge_dir = Vector2(-1, 0)
			_edge_want = 0.8
		elif _edge_t <= 0.0:
			_edge_t = EDGE_EVERY
			_edge(sim, at)
	rain = move_toward(rain, wr, delta * FADE)
	snow = move_toward(snow, ws, delta * FADE)
	fog = move_toward(fog, wf, delta * FADE)
	edge_amt = move_toward(edge_amt, _edge_want, delta * FADE * 0.5)
	wind_tilt = move_toward(wind_tilt, tilt, delta * 0.4)
	fog_col = fc

## The nearest storm upwind that moves toward the camera: its screen direction and strength (0 when the camera is
## already in it, or none comes). Eight looks a ring, two rings, twice a second.
func _edge(sim, at) -> void:
	_edge_want = 0.0
	if at == null or kind != Weather.CLEAR:
		return
	for r: int in EDGE_R:
		for i in 8:
			var d: Vector2 = DIRS[i]
			var c: int = Weather.cell_at(sim, at.x + roundi(d.x * r), clampi(at.y + roundi(d.y * r), 0, Defs.WORLD_H - 1))
			var k := c & 7
			if k == Weather.CLEAR or k == Weather.HEAT:
				continue
			var mv: Vector2 = DIRS[(c >> 5) & 7]
			if mv.dot(-d) < 0.5:
				continue                             # moving past or away
			var a := (0.45 + 0.15 * ((c >> 3) & 3)) * (1.0 if r == EDGE_R[0] else 0.6)
			if a > _edge_want:
				_edge_want = a
				edge_dir = d
		if _edge_want > 0.0:
			return
