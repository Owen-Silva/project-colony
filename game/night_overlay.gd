extends CanvasLayer
## The ONE full-screen colour pass over the world (layer 1: above the world, under every HUD layer):
## the Stardew-style warm grade, the day/dusk/night/dawn tint, night darkness with warm flickering
## lights cutting through it (campfires, lit windows of houses/shelters/stone houses, the hero's lamp),
## a soft vignette, and storm rain. game/art/grade.gdshader does it all in one fragment pass over the
## screen texture. Visual only: reads the sim, never writes it. Hidden under the map view and the title.
## (Phase 2 merged the old night.gdshader mask and the art sample's grade layer; the --lights=2d
## PointLight2D comparison path was retired with it.)
## Stage 3 (lane s3b-view): smelter + coal generator lights (Industry.LIGHTS, merged into LIT) shine only while
## colony_view.industry says they work; their `.glow` sprites (emissive pixels) are drawn OVER the grade at
## night by `_glow_root` (pooled sprites in world space, same canvas transform); burning buildings light up
## like campfires; a lightning strike flashes the screen (industry.flash).

const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const P = preload("res://game/art/palette.gd")
const Grade = preload("res://game/art/grade.gd")
const Art = preload("res://game/art/art.gd")
const Industry = preload("res://game/art/recipes/industry.gd")
const MeView = preload("res://game/me_view.gd")
const WeatherView = preload("res://game/weather_view.gd")   # lane sun-l5: rain / snow / fog / wind / edge haze
const MAX_LIGHTS := 32
const MAX_DARK := 0.65              # grade darkness at full night (lane sun-l5 LK7: was 0.78, the art sample's; lifted by looking)
const NIGHT_LIFT := 0.15            # lane sun-l5 LK7: deep-night tint brightened this much (hue kept; dusk untouched)
## planet-look: the four skies of PlanetParams.sky (Clear, Soft, Deep, Hazy): what the day / night tint is multiplied by,
## and grade.gdshader's night colour. Clear = the shader's own default, so the home planet's picture is unchanged. Kept
## small on purpose: people and resources must read as well as at home.
const SKY_TINT := [Color(1, 1, 1), Color(1.0, 0.965, 0.955), Color(0.92, 0.97, 1.0), Color(1.0, 0.985, 0.90)]
const SKY_NIGHT := [Color(0.29, 0.35, 0.60), Color(0.34, 0.34, 0.58), Color(0.27, 0.36, 0.66), Color(0.33, 0.35, 0.54)]
## With the real sun on (sim.sun_on; off for new worlds) Biomes.Mod SUNS (one, twin, red) also colours the day and
## MOONS (none, one or two, many, rings) lifts the night a little: how much of MAX_DARK is left.
const SUN_TINT := [Color(1, 1, 1), Color(1.0, 1.0, 0.97), Color(1.0, 0.90, 0.82), Color(1, 1, 1)]
const MOON_DARK := [1.0, 0.95, 0.90, 0.93]
const HERO_LIGHT_TILES := 3.5
const FIRE_FLICKER := 0.10
## Lit buildings: kind -> [radius tiles, strength, flicker, light point in tiles from the footprint's top-left].
## Houses light a warm pool on the ground in front of the door (the point sits on the footprint's front
## edge), their window glass glows on its own (MAX_WINDOWS boxes, art.windows); the campfire stays the
## biggest, strongest light. Kinds other than campfire must match buildings.gd LIT_KINDS.
const LIT := {
	"campfire":    [Defs.LIGHT_RADIUS + 0.5, 1.0, FIRE_FLICKER, Vector2(0.5, 0.55)],
	"shelter":     [2.4, 0.80, 0.03, Vector2(1.0, 2.05)],
	"house":       [2.7, 0.85, 0.03, Vector2(1.0, 2.05)],
	"stone_house": [3.3, 0.90, 0.03, Vector2(1.5, 3.05)],
	"bakery":      [2.5, 0.80, 0.05, Vector2(1.0, 2.05)],
	"outpost":     [2.4, 0.80, 0.05, Vector2(1.0, 2.05)],   # v023-outart: gate lanterns / the depot's street lamp
	"smelter":        Industry.LIGHTS["smelter"],          # stage 3: only while working (colony_view.industry.lit)
	"coal_generator": Industry.LIGHTS["coal_generator"],   # stage 3: only while fuelled
	# v0.2.3 modern industry (lane v023-art-ind values, registered by v023-art-civ): shine whenever the building is
	# done (not gated by industry_view.lit(); kept OUT of Industry.LIGHTS on purpose).
	"steel_mill": Industry.LIGHTS_MODERN["steel_mill"],
	"refinery": Industry.LIGHTS_MODERN["refinery"],
	"machine_shop": Industry.LIGHTS_MODERN["machine_shop"],
	"engine_works": Industry.LIGHTS_MODERN["engine_works"],
	"arms_factory": Industry.LIGHTS_MODERN["arms_factory"],
	"vehicle_factory": Industry.LIGHTS_MODERN["vehicle_factory"],
	"vehicle_depot": Industry.LIGHTS_MODERN["vehicle_depot"],
}
## A burning building: [radius tiles added to half its size, strength, flicker]; light point = footprint centre.
const FIRE_LIGHT := [2.0, 0.95, 0.16]
const FLASH_ALPHA := 0.45           # lightning: white over the whole screen at the strike, fading fast
const MAX_WINDOWS := 24
const TILES_X := 16                 # grade.gdshader's night tiles (the same numbers there, tests/test_night_tiles.gd)
const TILES_Y := 9
const PLAIN_LIGHTS := 8             # up to this many lights and no lit window (by day): no tiles, a plain loop is faster
## Past MAX_WINDOWS (a dense district) a box further out joins the kept box it grows least, if that adds at most
## WINDOW_JOIN times its own area (row and column neighbours; a far or diagonal one stays dark). See _join.
const WINDOW_JOIN := 4.0
## v023-outart: a kept box may also grow by WINDOW_JOIN_BIG times its own first area per join, so a small house
## beside a big block (whose box it can't join for its own small area) glows too (the v023-art-civ night gap).
const WINDOW_JOIN_BIG := 0.5
## v0.2.3 transport (lane v023-art-tr): port lamps (dock / harbour lanterns, the airport floodlight) are light pools
## after the fires, at most PORT_LIGHTS of them, nearest the centre first, never into the hero's slot; their lit
## panes, runway lights and the tower beacon are glow sprites (colony_view.port_views). The beacon blinks:
## on for BEACON_ON s every BEACON_PERIOD s.
const PORT_LIGHTS := 6
const SPACE_LIGHTS := 8  # SPACE: launch pads' lamps, their own budget after the ships'; each pad's main lamp first
const SHIP_LIGHTS := 6   # LK7: ships' lamps, their own budget after the ports'
const PORT_GLOW_MARGIN := 160.0     # px (world, x zoom) a port glow's host may sit off screen and still show
const BEACON_PERIOD := 1.4
const BEACON_ON := 0.25

var mode := "grade"
var me := 0                       # MP: whose hero carries the lamp (main sets it; never derived here)
var _sky_of := 0                  # planet-look: instance id of the world whose sky is set (0 none yet)
var _sky_sun := false             # sim.sun_on when it was read ("/sun on" can turn it on in a running world)
var _sky_plain := true            # Clear and an ordinary sun: the tint is left alone
var _sky_tint := Color.WHITE
var _sun_tint := Color.WHITE
var _max_dark := MAX_DARK
var rect: ColorRect
var mat: ShaderMaterial
var darkness := 0.0               # 0 day .. 1 night (gameplay curve, darkness_at)
var local_t := 0                  # lane sun-l5: the time of day the view shows (the camera tile's local time; sun off = day_time)
var sun_edge := false             # lane sun-l5: the screen's edges differ (the shader blends left / centre / right)
var rain := 0.0
var weather = WeatherView.new()   # lane sun-l5 (ambience reads it too)
var light_count := 0              # lights drawn last frame (debug/bench)
var window_count := 0             # lit window boxes sent last frame (debug/tests)
var glow_count := 0               # stage 3 glow sprites drawn last frame (debug/tests)
var _t := 0.0
var _glow_root: Node2D            # world-space glow sprites over the grade (canvas transform copied per frame)
var _glows: Array = []            # pooled Sprite2D
var _port_found: Array[Vector4] = []   # pooled: the port lamps in view this frame (v0.2.3 transport)
var _space_main: Array[Vector4] = []   # SPACE: pooled: the main lamp of each launch pad in view, then its others
var _space_more: Array[Vector4] = []
var _ship_found: Array[Vector4] = []   # pooled: the ships' lamps in view (LK7: own budget)
var _port_centre := Vector2.ZERO       # the screen centre _nearer_centre sorts by
var _flash: ColorRect
var _spans := PackedInt32Array()       # the tiles each light and box reaches, as last sent (_send_tiles)
var _tiles_on := -1                    # tiles_on as last sent
var tile_sends := 0                    # times the night tiles were sent (debug/tests)

func setup(_world_root: Node2D, _mode: String = "") -> void:
	layer = 1
	rect = ColorRect.new()
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	mat = ShaderMaterial.new()
	mat.shader = load("res://game/art/grade.gdshader")
	mat.set_shader_parameter("light_col", P.GLOW)
	mat.set_shader_parameter("win_key0", P.FIRE[2])
	mat.set_shader_parameter("win_key1", P.FIRE[3])
	mat.set_shader_parameter("win_key2", P.FIRE[4])
	Grade.set_keys(mat)                # v0.2.4 LV-E: the level art's KEYED colours glow anywhere at night
	rect.material = mat
	add_child(rect)
	for a: String in OS.get_cmdline_user_args():   # lane sun-l5: --wx=rain|snow|fog|gale|edge forces the view's weather
		if a.begins_with("--wx="):
			WeatherView.force = a.trim_prefix("--wx=")
	_glow_root = Node2D.new()
	add_child(_glow_root)
	_flash = ColorRect.new()
	_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	_flash.color = Color(0.9, 0.95, 1.0, 0.0)
	_flash.visible = false
	add_child(_flash)

## How dark it is (0 day .. 1 night) at a time of day: dusk fades in from 40 s before nightfall,
## dawn fades out over the last 25 s of night and the first 15 s of day.
static func darkness_at(t: int) -> float:
	var n := Defs.NIGHT_START
	var d := Defs.DAY_TICKS
	var dusk0 := n - 30 * 40
	var dusk1 := n + 30 * 10
	var dawn0 := d - 30 * 25
	if t < 30 * 15:
		return 0.35 * (1.0 - t / (30.0 * 15.0))
	if t < dusk0:
		return 0.0
	if t < dusk1:
		return smoothstep(0.0, 1.0, float(t - dusk0) / (dusk1 - dusk0))
	if t < dawn0:
		return 1.0
	return lerpf(1.0, 0.35, float(t - dawn0) / (d - dawn0))

## Colour tint at a time of day: day -> dusk orange -> night blue -> dawn peach -> day, following the
## darkness curve (evening side vs morning side), eased toward white in full daylight.
static func tint_at(t: int) -> Color:
	var d := darkness_at(t)
	var c: Color
	if t >= Defs.NIGHT_START - 30 * 40 and t < Defs.DAY_TICKS - 30 * 25:
		c = P.TINT_DAY.lerp(P.TINT_DUSK, clampf(d * 2.0, 0.0, 1.0)) if d < 0.5 else P.TINT_DUSK.lerp(P.TINT_NIGHT, (d - 0.5) * 2.0)
	elif t >= Defs.DAY_TICKS - 30 * 25:
		c = P.TINT_NIGHT.lerp(P.TINT_DAWN, clampf((1.0 - d) / 0.65, 0.0, 1.0))
	else:
		c = P.TINT_DAWN.lerp(P.TINT_DAY, clampf(1.0 - d / 0.35, 0.0, 1.0)) if d > 0.0 else P.TINT_DAY
	c = c.lerp(Color.WHITE, 0.55 * (1.0 - smoothstep(0.1, 0.4, d)))
	var k := 1.0 + NIGHT_LIFT * smoothstep(0.6, 1.0, d)
	return Color(c.r * k, c.g * k, c.b * k)

## planet-look: the sky of the world on screen, read once per world (main swaps worlds under us on a planet switch).
func _set_sky(sim) -> void:
	_sky_of = sim.world.get_instance_id()
	_sky_sun = sim.sun_on
	var sky := clampi(sim.world.planet_sky(), 0, SKY_TINT.size() - 1)
	var mods: int = sim.world.planet_mods() if _sky_sun else 0
	_sky_tint = SKY_TINT[sky]
	_sun_tint = SUN_TINT[Biomes.mod_get(mods, Biomes.Mod.SUNS)]
	_max_dark = MAX_DARK * MOON_DARK[Biomes.mod_get(mods, Biomes.Mod.MOONS)]
	_sky_plain = _sky_tint == Color.WHITE and _sun_tint == Color.WHITE
	mat.set_shader_parameter("night_col", SKY_NIGHT[sky])

## tint_at under this planet's sky; its sun only colours the light part of the day.
func _tint(t: int, dark: float) -> Color:
	var c := tint_at(t)
	if _sky_plain:
		return c
	return c * _sky_tint * _sun_tint.lerp(Color.WHITE, dark)

## main: for tile_to_screen / zoom / screen_center. visible = false hides it (map view, title).
func update_frame(sim, main, delta: float, visible_now: bool) -> void:
	_t += delta
	if sim.world.get_instance_id() != _sky_of or sim.sun_on != _sky_sun:
		_set_sky(sim)
	# lane sun-l5 (LK7 camera lag): main moved the camera this frame, but Camera2D pushes its scroll to the viewport only
	# in its own internal process, after this call. Flush it now so the windows, port lamps and glows below read this
	# frame's canvas transform (the light pools no longer trail the world by one frame while the camera moves).
	var cam = main.get("camera")
	if cam is Camera2D and visible_now and cam.is_inside_tree():
		cam.force_update_scroll()
	# lane sun-l5: the real sun. Sun on: the dark and tint are the camera tile's LOCAL time, and the screen's left and
	# right edges get their own (the shader blends across), so a dusk line can cross the view. Sun off: the one clock.
	var lt: int = sim.day_time
	var t_l := lt
	var t_r := lt
	var ct = null                                     # the camera's tile (only looked up when the sun or weather needs it)
	var vh := Vector2.ZERO
	if main.has_method("screen_to_tile") and (sim.sun_on or WeatherView.force != "" or WeatherView.weather_on(sim)):
		vh = main.get_viewport().get_visible_rect().size
		ct = main.screen_to_tile(vh * 0.5)
	if sim.sun_on and ct != null:
		lt = sim.local_time_at(ct.x)
		t_l = sim.local_time_at(main.screen_to_tile(Vector2(0.0, vh.y * 0.5)).x)
		t_r = sim.local_time_at(main.screen_to_tile(Vector2(vh.x, vh.y * 0.5)).x)
	local_t = lt
	darkness = darkness_at(lt)
	weather.update(sim, ct, delta)                    # lane sun-l5: weather off = today's storm rain (same ~2 s fade)
	rain = weather.rain
	rect.visible = visible_now
	var iv = _industry(main)
	_update_glows(main, iv, visible_now)
	var fl: float = iv.flash * FLASH_ALPHA if iv != null and visible_now else 0.0
	if _flash.visible != (fl > 0.0):
		_flash.visible = fl > 0.0
	if fl > 0.0:
		_flash.color.a = fl
	if not visible_now:
		light_count = 0
		return
	var vs: Vector2 = main.get_viewport().get_visible_rect().size
	var lights := _collect(sim, main, vs, iv)
	light_count = lights.size()
	var arr := PackedVector4Array()
	arr.resize(MAX_LIGHTS)
	for i in lights.size():
		arr[i] = lights[i]
	mat.set_shader_parameter("lights", arr)
	mat.set_shader_parameter("light_count", lights.size())
	mat.set_shader_parameter("darkness", darkness * _max_dark)
	var dl := darkness_at(t_l)
	var dr := darkness_at(t_r)
	var dark_any := maxf(darkness, maxf(dl, dr))      # wave-b: glass and keyed colours glow at a dark edge while the centre is still day
	var wins := _windows(main, vs) if dark_any > 0.01 else []
	window_count = wins.size()
	var wa := PackedVector4Array()
	wa.resize(MAX_WINDOWS)
	for i in wins.size():
		wa[i] = wins[i]
	mat.set_shader_parameter("windows", wa)
	mat.set_shader_parameter("window_count", wins.size())
	var reach := 4.0 * float(main.zoom)
	_send_tiles(lights, wins, reach, vs)
	mat.set_shader_parameter("win_tol", 0.07 if main.zoom >= 1.0 else 0.12)
	mat.set_shader_parameter("win_px", float(main.zoom))
	var lv = main.colony_view.levels_view if main.colony_view != null and "levels_view" in main.colony_view else null
	mat.set_shader_parameter("keyed_on", 1 if dark_any > 0.01 and lv != null and lv.lit_any() else 0)
	mat.set_shader_parameter("key_exact", 1.0 if main.zoom >= 1.0 else 0.0)
	var tc := _tint(lt, darkness)
	mat.set_shader_parameter("tint", tc)
	var tlc := _tint(t_l, dl)
	var trc := _tint(t_r, dr)
	sun_edge = absf(dl - darkness) + absf(dr - darkness) > 0.002 or not tlc.is_equal_approx(tc) or not trc.is_equal_approx(tc)
	mat.set_shader_parameter("sun_edge", 1.0 if sun_edge else 0.0)
	if sun_edge:
		mat.set_shader_parameter("darkness_lr", Vector2(dl, dr) * _max_dark)
		mat.set_shader_parameter("tint_l", tlc)
		mat.set_shader_parameter("tint_r", trc)
	mat.set_shader_parameter("view_size", vs)
	mat.set_shader_parameter("rain", rain)
	mat.set_shader_parameter("wind_tilt", weather.wind_tilt)
	mat.set_shader_parameter("snow", weather.snow)
	mat.set_shader_parameter("fog", weather.fog)
	if weather.fog > 0.0:
		mat.set_shader_parameter("fog_col", weather.fog_col)
	mat.set_shader_parameter("edge_amt", weather.edge_amt)
	if weather.edge_amt > 0.0:
		mat.set_shader_parameter("edge_dir", weather.edge_dir)
	mat.set_shader_parameter("rain_scale", maxf(1.0, floorf(vs.y / 720.0 * 2.0) / 2.0))

## Tells the shader which lights and boxes reach which tile, only when that changed: a flickering light nearly always
## reaches the same tiles, so a still camera sends nothing.
func _send_tiles(lights: Array, wins: Array, reach: float, vs: Vector2) -> void:
	var on := 1 if not wins.is_empty() or lights.size() > PLAIN_LIGHTS else 0
	if on != _tiles_on:
		_tiles_on = on
		mat.set_shader_parameter("tiles_on", on)
	if on == 0:
		return
	var sp := tile_spans(lights, wins, reach, vs)
	if sp == _spans and tile_sends > 0:
		return
	_spans = sp
	tile_sends += 1
	mat.set_shader_parameter("tile_mask", tile_masks(sp))

## The first and last tile column and row each light, then each box, can reach (x0, y0, x1, y1; x1 < x0 = none),
## and last how many of them are lights.
## 1 px of slack each way: rounding can only add a tile, never lose one.
static func tile_spans(lights: Array, wins: Array, reach: float, vs: Vector2) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize((lights.size() + wins.size()) * 4 + 1)
	out[out.size() - 1] = lights.size()
	var kx := TILES_X / maxf(vs.x, 1.0)
	var ky := TILES_Y / maxf(vs.y, 1.0)
	var j := 0
	for l: Vector4 in lights:
		var r := l.z + 1.0
		out[j] = maxi(floori((l.x - r) * kx), 0)
		out[j + 1] = maxi(floori((l.y - r) * ky), 0)
		out[j + 2] = mini(floori((l.x + r) * kx), TILES_X - 1)
		out[j + 3] = mini(floori((l.y + r) * ky), TILES_Y - 1)
		j += 4
	var g := reach + 1.0
	for w: Vector4 in wins:
		out[j] = maxi(floori((w.x - g) * kx), 0)
		out[j + 1] = maxi(floori((w.y - g) * ky), 0)
		out[j + 2] = mini(floori((w.z + g) * kx), TILES_X - 1)
		out[j + 3] = mini(floori((w.w + g) * ky), TILES_Y - 1)
		j += 4
	return out

## tile_spans as the shader's tile_mask: two ints a tile, a bit per light and a bit per box.
static func tile_masks(spans: PackedInt32Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(TILES_X * TILES_Y * 2)
	var n_lights := spans[spans.size() - 1]
	for i in spans.size() / 4:
		var k := 0 if i < n_lights else 1
		var bit := 1 << (i - n_lights * k)
		for y in range(spans[i * 4 + 1], spans[i * 4 + 3] + 1):
			for x in range(spans[i * 4], spans[i * 4 + 2] + 1):
				out[(y * TILES_X + x) * 2 + k] |= bit
	return out

## Window-glass boxes of lit buildings in viewport px (x0, y0, x1, y1), on screen, nearest the centre
## first, at most MAX_WINDOWS (more on screen: _join). Glass is lit only while it's dark (the shader also
## scales by darkness).
func _windows(main, size: Vector2) -> Array:
	var cv = main.colony_view
	if cv == null or not cv.has_method("lit_windows"):
		return []
	var xf: Transform2D = main.get_viewport().get_canvas_transform()
	var screen := Rect2(Vector2.ZERO, size)
	var centre := size * 0.5
	var found: Array = []
	for w in cv.lit_windows():
		var r: Rect2 = w[1]
		var a: Vector2 = xf * r.position
		var b: Vector2 = xf * r.end
		var sr := Rect2(a, b - a).abs()
		if screen.intersects(sr):
			found.append(Vector4(sr.position.x, sr.position.y, sr.end.x, sr.end.y))
	found.sort_custom(func(p: Vector4, q: Vector4): return _mid(p).distance_squared_to(centre) < _mid(q).distance_squared_to(centre))
	return found if found.size() <= MAX_WINDOWS else _join(found)

## More lit buildings on screen than MAX_WINDOWS: the nearest MAX_WINDOWS keep a box each and every one further
## out (nearest first) widens the kept box that grows least, so a dense district's outer houses glow too instead
## of going dark. The shader lights only glass-coloured pixels inside a box, so the gap a joined box spans stays
## dark bar anything fire-coloured in it (the cost: gap pixels run the halo taps too). A join that would add more
## than WINDOW_JOIN times the box's own area plus WINDOW_JOIN_BIG times the kept box's first area is skipped (that
## house stays dark). Only runs past the cap:
## (n - MAX_WINDOWS) x MAX_WINDOWS area checks.
static func _join(found: Array) -> Array:
	var keep: Array = found.slice(0, MAX_WINDOWS)
	var big := PackedFloat32Array()
	big.resize(MAX_WINDOWS)
	for i in MAX_WINDOWS:
		var k: Vector4 = keep[i]
		big[i] = (k.z - k.x) * (k.w - k.y) * WINDOW_JOIN_BIG
	for j in range(MAX_WINDOWS, found.size()):
		var w: Vector4 = found[j]
		var aw := (w.z - w.x) * (w.w - w.y)
		var best := -1
		var grow := INF
		var own := aw * WINDOW_JOIN
		for i in MAX_WINDOWS:
			var k: Vector4 = keep[i]
			var g := (maxf(k.z, w.z) - minf(k.x, w.x)) * (maxf(k.w, w.w) - minf(k.y, w.y)) - (k.z - k.x) * (k.w - k.y) - aw
			if g <= own + big[i] and g <= grow:
				grow = g
				best = i
		if best >= 0:
			var kb: Vector4 = keep[best]
			keep[best] = Vector4(minf(kb.x, w.x), minf(kb.y, w.y), maxf(kb.z, w.z), maxf(kb.w, w.w))
	return keep

static func _mid(r: Vector4) -> Vector2:
	return Vector2(r.x + r.z, r.y + r.w) * 0.5

## Lights in viewport px: (x, y, radius px, strength), flickering. Campfires first (they matter most),
## then lit windows, then the hero; nearest the screen centre first when over MAX_LIGHTS.
func _collect(sim, main, size: Vector2, iv = null) -> Array:
	var out: Array = []
	var z: float = main.zoom
	var tpx := Defs.TILE_PX * z
	var margin := (Defs.LIGHT_RADIUS + 1) * tpx
	var view := Rect2(Vector2(-margin, -margin), size + Vector2(margin, margin) * 2.0)
	var centre := size * 0.5
	var i := 0
	var np: int = sim.players.size() if MeView.is_mp(sim) else 1   # MP: every colony's lights; N=1: sim.colony only
	var ex = MeView.explore(sim, me) if np > 1 else null   # PvP fog: a rival's lights only on tiles I explored
	var fme: int = me if me >= 0 and me < np else 0
	# v023-art-civ: one pass over the buildings, bucketed by LIT kind (was one full pass per LIT kind; the 7 modern
	# industry kinds would have made that 14 passes a frame). Same lights, same order (LIT order, then distance).
	var by_kind := {}
	for kind in LIT:
		by_kind[kind] = []
	for pid in np:
		var mine: bool = np == 1 or pid == me
		var fog: bool = np > 1 and pid != fme
		var pc = sim.colony if np == 1 else sim.players[pid].colony
		if pc == null:
			continue                     # no colony, no lights
		for b in pc.buildings:
			if not b.done:
				continue
			var kind = b.kind
			var bucket = by_kind.get(kind)
			if bucket == null:
				continue
			if Industry.LIGHTS.has(kind) and (iv != null and not iv.lit(b.id) if mine else true):
				continue     # works lights: only my colony's industry view knows (ids are per colony)
			var tl: Vector2 = main.tile_to_screen(Vector2i(b.x, b.y)) - Vector2(0.5, 0.5) * tpx
			var p: Vector2 = tl + (LIT[kind][3] as Vector2) * tpx
			if view.has_point(p) and not (fog and not MeView.sees_built(ex, b.x + b.w / 2, b.y + b.h / 2)):
				bucket.append(p)
	for kind in LIT:
		var spec: Array = LIT[kind]
		var found: Array = by_kind[kind]
		found.sort_custom(func(a, b): return a.distance_squared_to(centre) < b.distance_squared_to(centre))
		for p: Vector2 in found:
			if out.size() >= MAX_LIGHTS - 1:
				break
			var fl: float = spec[2] * (sin(_t * 11.0 + i * 3.1) * 0.5 + sin(_t * 17.3 + i) * 0.5)
			# windows only glow when it's dark; a fire glows a little by day too
			var str_: float = spec[1] if kind == "campfire" else spec[1] * smoothstep(0.05, 0.5, darkness)
			if str_ <= 0.001:
				continue
			out.append(Vector4(p.x, p.y, spec[0] * tpx * (1.0 + fl * 0.5), clampf(str_ * (1.0 + fl), 0.0, 1.0)))
			i += 1
	for pid in np:
		var fog: bool = np > 1 and pid != fme
		var pc = sim.colony if np == 1 else sim.players[pid].colony
		if pc == null:
			continue                     # no colony, no lights
		for b in pc.buildings:   # fires: a light per burning building, by day a little too
			if out.size() >= MAX_LIGHTS - 1:
				break
			if int(b.get("fire", 0)) <= 0:
				continue
			var c: Vector2 = main.tile_to_screen(Vector2i(b.x, b.y)) + (Vector2(b.w, b.h) * 0.5 - Vector2(0.5, 0.75)) * tpx
			if not view.has_point(c) or fog and not MeView.sees_built(ex, b.x + b.w / 2, b.y + b.h / 2):
				continue
			var ff: float = FIRE_LIGHT[2] * (sin(_t * 13.0 + b.id * 1.7) * 0.5 + sin(_t * 19.1 + b.id) * 0.5)
			var rad: float = (maxf(b.w, b.h) * 0.5 + FIRE_LIGHT[0]) * tpx
			out.append(Vector4(c.x, c.y, rad * (1.0 + ff * 0.5), clampf(FIRE_LIGHT[1] * (1.0 + ff), 0.0, 1.0)))
	_port_lights(main, out, view, centre, tpx)
	if not MeView.away() and (sim.hero_down if np == 1 else MeView.hero_down(sim, me)) == 0:
		var hp: Vector2 = main.screen_center() + Vector2(0, -14) * z
		out.append(Vector4(hp.x, hp.y, HERO_LIGHT_TILES * tpx, 0.55 * darkness))
	return out

## v0.2.3 transport: the ports' lamp pools into `out` (viewport px), nearest the centre first, at most PORT_LIGHTS,
## never past MAX_LIGHTS - 1 (the hero's slot). Lamps light only while it's dark, like lit windows.
## LK7: ships' lamps (army_view's "army_ships" entry, a String key) get their own SHIP_LIGHTS budget after the
## ports, so a fleet in harbour no longer puts the quay lamps out.
func _port_lights(main, out: Array, view: Rect2, centre: Vector2, tpx: float) -> void:
	var pv = _ports(main)
	var dk := smoothstep(0.05, 0.5, darkness)
	if pv == null or pv.is_empty() or dk <= 0.001 or out.size() >= MAX_LIGHTS - 1:
		return
	var xf: Transform2D = main.get_viewport().get_canvas_transform()
	# pooled lists; on-screen test before the tree walk (is_visible_in_tree); sort only when more lamps than slots
	_port_found.clear()
	_ship_found.clear()
	_space_main.clear()
	_space_more.clear()
	for id in pv:
		var into: Array[Vector4] = _ship_found if id is String else _port_found
		var space: bool = id is String and pv[id].has("space")
		if space:
			into = _space_main
		for l: Array in pv[id].lamps:
			var host = l[0]
			if not is_instance_valid(host):
				continue
			var p: Vector2 = xf * (host.global_position + (l[1] as Vector2))
			if view.has_point(p) and host.is_visible_in_tree():
				into.append(Vector4(p.x, p.y, float(l[2]) * tpx, float(l[3]) * dk))
			if space:
				into = _space_more
	_port_centre = centre
	_lamps_into(out, _port_found, PORT_LIGHTS, 0)
	_lamps_into(out, _ship_found, SHIP_LIGHTS, PORT_LIGHTS)
	if not _space_main.is_empty() or not _space_more.is_empty():
		_lamps_into(out, _space_main, SPACE_LIGHTS, PORT_LIGHTS + SHIP_LIGHTS)
		_lamps_into(out, _space_more, SPACE_LIGHTS - mini(SPACE_LIGHTS, _space_main.size()), PORT_LIGHTS + SHIP_LIGHTS + 1)

func _lamps_into(out: Array, found: Array[Vector4], budget: int, k0: int) -> void:
	if found.size() > mini(budget, MAX_LIGHTS - 1 - out.size()):
		found.sort_custom(_nearer_centre)
	var k := 0
	for l: Vector4 in found:
		if k >= budget or out.size() >= MAX_LIGHTS - 1:
			break
		var fl := 0.04 * sin(_t * 7.0 + (k + k0) * 2.3)
		out.append(Vector4(l.x, l.y, l.z * (1.0 + fl), clampf(l.w * (1.0 + fl), 0.0, 1.0)))
		k += 1

func _nearer_centre(a: Vector4, b: Vector4) -> bool:
	return Vector2(a.x, a.y).distance_squared_to(_port_centre) < Vector2(b.x, b.y).distance_squared_to(_port_centre)

## colony_view's finished ports (port_views: id -> {"glows", "lamps"}) or null (no colony view: art sample, tools).
static func _ports(main):
	var cv = main.get("colony_view")
	return cv.get("port_views") if cv != null else null

## colony_view's stage 3 view (game/industry_view.gd) or null (no colony view: art sample, tools).
static func _industry(main):
	var cv = main.get("colony_view")
	return cv.get("industry") if cv != null else null

## Glow sprites (building/<kind>.glow: emissive pixels only) over the grade on working smelters and fuelled
## generators, and (v0.2.3 transport) on the ports in view: lit panes, lanterns, runway and taxi lights, the blinking
## tower beacon. They fade in with the dark like lit windows. Pooled; nothing allocates once warm.
func _update_glows(main, iv, visible_now: bool) -> void:
	var n := 0
	var a := smoothstep(0.05, 0.5, darkness)
	var ind: bool = iv != null and iv.glow_n > 0
	var pv = _ports(main)
	var ports: bool = pv != null and not pv.is_empty()
	if visible_now and a > 0.001 and (ind or ports):
		var art = Art.get_set()
		var xf: Transform2D = main.get_viewport().get_canvas_transform()
		_glow_root.transform = xf
		var filt := CanvasItem.TEXTURE_FILTER_NEAREST if float(main.zoom) >= 1.0 else CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		if _glow_root.texture_filter != filt:
			_glow_root.texture_filter = filt
		if ind:
			for i in iv.glow_n:
				var host = iv.glow_hosts[i]
				if not is_instance_valid(host) or not host.is_inside_tree():
					continue
				n = _glow_at(n, art, host.global_position, iv.glow_names[i], a)
		if ports:
			var m := PORT_GLOW_MARGIN * float(main.zoom)
			var view := Rect2(Vector2(-m, -m), main.get_viewport().get_visible_rect().size + Vector2(m, m) * 2.0)
			var blink_on := fmod(_t, BEACON_PERIOD) < BEACON_ON
			for id in pv:
				for g: Array in pv[id].glows:
					var host = g[0]
					if bool(g[2]) and not blink_on:
						continue
					if not is_instance_valid(host):
						continue
					var gp: Vector2 = host.global_position
					if view.has_point(xf * gp) and host.is_visible_in_tree():
						n = _glow_at(n, art, gp, g[1], a)
	for j in range(n, _glows.size()):
		_glows[j].visible = false
	glow_count = n

## Pooled glow sprite n showing art `name` at world position p with alpha a; returns n + 1.
func _glow_at(n: int, art, p: Vector2, name: String, a: float) -> int:
	if n == _glows.size():
		var sp := Sprite2D.new()
		sp.centered = false
		_glow_root.add_child(sp)
		_glows.append(sp)
	var s: Sprite2D = _glows[n]
	if s.get_meta("g", "") != name:
		s.set_meta("g", name)
		s.texture = art.tex(name)
		s.offset = -Vector2(art.origin(name))
	s.position = p
	if s.modulate.a != a:
		s.modulate = Color(1, 1, 1, a)
	s.visible = true
	return n + 1
