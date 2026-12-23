extends Node
## lane sun-l5: the sun and the weather on the map screen (game/map_view.gd makes one with setup(its two map
## materials) and calls update() from update_frame).
##   sun:     the night side, the dusk and dawn bands, all from the same darkness_at / tint_at as the world view, so
##            the terminator on the map is the one you walk into. Only with sim.sun_on (sun off = the map as it was).
##   weather: the env table (80 x 40 cells of 256 x 256 tiles) as soft coloured washes, under the night. Only while
##            the colony's weather is on; rebaked once a second while the map is open.
## lane draw-speed: this draws nothing itself any more (it was two full screen blends over the finished map). It owns
## the LUT, the weather picture and the numbers, and map.gdshader does the same wash and tint as it paints each pixel.
## No weather in view = none is read. Where the day's colours run straight across the view (most of the day, at the
## zooms near home) the shader gets the line instead of the LUT. A uniform is sent only when its value changed.
## Nothing runs while the map is closed (map_view hides, update_frame stops).

const Defs = preload("res://sim/defs.gd")
const Night = preload("res://game/night_overlay.gd")
const Weather = preload("res://sim/weather.gd")
const WeatherView = preload("res://game/weather_view.gd")

const LUT_N := 256
const MAP_SOFT := 0.25        # the map's night tint, eased toward white (the map must stay readable at night)
const MAP_DARK := 0.38        # how much the map's night side darkens (the world's MAX_DARK is for close up)
const WX_W := 80              # env table cells (WD.TAB_W x WD.TAB_H, one byte per 256 x 256 tiles, row-major)
const WX_H := 40
const WX_EVERY := 1.0         # s between weather rebakes while the map is open
const SUN_TEX := 1            # map.gdshader env bits: the sun from its LUT,
const WX_ON := 2              # weather somewhere in view,
const SUN_LINE := 4           # the sun as a straight line of colour across the view (no texture read)
const LINE_MAX := 48          # LUT texels a line may cover: wider views read the LUT
const LINE_TOL := 1.0 / 255.0 # how far the line may sit from the LUT's own colours (one step of the screen)
const WX_COLS := {            # kind -> wash colour (alpha = base + per level)
	1: Color(0.30, 0.37, 0.52, 0.22),   # RAIN
	2: Color(0.96, 0.98, 1.00, 0.26),   # SNOW
	3: Color(0.84, 0.86, 0.88, 0.26),   # FOG
	4: Color(0.24, 0.28, 0.40, 0.28),   # GALE
	5: Color(1.00, 0.74, 0.42, 0.10),   # HEAT
	6: Color(0.86, 0.74, 0.52, 0.26),   # SAND (sun-l3)
}

var env := 0                       # what the materials were told (tests)
var wx_in_view := false            # weather on and some of it on screen
var _mats: Array = []              # the ShaderMaterials of map.gdshader to feed
var _sent := {}                    # uniform -> the value they have
var _line_key := Vector2i(-1, -1)  # first LUT texel and how many: what _line_ok was worked out for
var _line_ok := false
var _wx_img: Image
var _wx_key := []                  # sim, table stamp and bytes of the last bake
var _wx_tex: ImageTexture
var _wx_wet := PackedByteArray()   # 1 = this cell has a wash (row-major)
var _wx_cells := Rect2i()          # the cells wx_in_view was worked out for
var _wx_stale := true              # the table was baked again since
var _wx_t := 0.0
static var _lut: ImageTexture      # baked once (it depends only on the day curves)
static var _lut_col := PackedColorArray()   # its colours before and after the rounding to 8 bits
static var _lut_px := PackedColorArray()

func setup(mats: Array) -> void:
	_mats = mats
	_send(&"sun_lut", lut())

func _send(k: StringName, v: Variant) -> void:
	if _sent.has(k) and _sent[k] == v:
		return
	_sent[k] = v
	for m: ShaderMaterial in _mats:
		m.set_shader_parameter(k, v)

## The day as 256 colours (phase 0..1 of DAY_TICKS): the world's tint, softened, darkened by its darkness.
static func lut_color(t: int) -> Color:
	var c := Night.tint_at(t).lerp(Color.WHITE, MAP_SOFT) * (1.0 - MAP_DARK * Night.darkness_at(t))
	c.a = 1.0
	return c

static func lut() -> ImageTexture:
	if _lut == null:
		var img := Image.create(LUT_N, 1, false, Image.FORMAT_RGBA8)
		for i in LUT_N:
			var c := lut_color(int((i + 0.5) * Defs.DAY_TICKS / LUT_N))
			img.set_pixel(i, 0, c)
			_lut_col.append(c)
			_lut_px.append(img.get_pixel(i, 0))
		_lut = ImageTexture.create_from_image(img)
	return _lut

## May the n LUT texels after texel i (wrapping) be drawn as one straight line from texel i to texel i + n?
static func line_fits(i: int, n: int) -> bool:
	lut()
	if n < 1 or n > LINE_MAX:
		return false
	var a := _lut_col[posmod(i, LUT_N)]
	var b := _lut_col[posmod(i + n, LUT_N)]
	for j in n + 1:
		var d := a.lerp(b, float(j) / n) - _lut_px[posmod(i + j, LUT_N)]
		if maxf(absf(d.r), maxf(absf(d.g), absf(d.b))) > LINE_TOL:
			return false
	return true

## Local day phase (0..1) at unwrapped world tile column x (float), from the sim's own local_time_at.
static func phase_at(sim, x: float) -> float:
	var xi := floori(x)
	var lt := float(sim.local_time_at(posmod(xi, Defs.WORLD_W))) + (x - xi) * Defs.DAY_TICKS / Defs.WORLD_W
	return fposmod(lt / Defs.DAY_TICKS, 1.0)

## map_view.update_frame: cx, cy = the map centre (unwrapped tiles), ppt = screen px per tile, sz = the view,
## xf = the map layers' place on their canvas (the shader works in canvas px).
func update(sim, cx: float, cy: float, ppt: float, sz: Vector2, delta: float, xf := Transform2D.IDENTITY) -> void:
	var e := 0
	var sc := xf.get_scale()
	var ok: bool = sim != null and ppt > 0.0 and sc.x > 0.0 and sc.y > 0.0
	if ok and sim.get("sun_on") == true:
		e = _sun(phase_at(sim, cx - sz.x * 0.5 / ppt), sz.x / ppt / Defs.WORLD_W, xf.origin.x, sz.x * sc.x)
	if ok and WeatherView.weather_on(sim):
		_wx_t -= delta
		if _wx_tex == null or _wx_t <= 0.0:
			_wx_t = WX_EVERY
			bake_wx(sim)
		var cells := wx_cells(cx, cy, ppt, sz)
		if _wx_stale or cells != _wx_cells:
			_wx_stale = false
			_wx_cells = cells
			wx_in_view = any_wet(_wx_wet, cells)
	else:
		_wx_t = 0.0
		_wx_stale = true
		wx_in_view = false
	if wx_in_view:
		e |= WX_ON
		var per := Vector2(1.0 / (Defs.WORLD_W * ppt * sc.x), 1.0 / (Defs.WORLD_H * ppt * sc.y))
		var u0 := fposmod((cx - sz.x * 0.5 / ppt) / Defs.WORLD_W, 1.0) - xf.origin.x * per.x
		var v0 := (cy - sz.y * 0.5 / ppt) / Defs.WORLD_H - xf.origin.y * per.y
		_send(&"wx_tex", _wx_tex)
		_send(&"wx_uv", Vector4(u0, v0, per.x, per.y))
	env = e
	_send(&"env", e)

## The sun's uniforms: t0 = day phase at the view's left edge, span = phase across it, x0 and w = the view on the
## canvas (px). Returns the env bit: a line of colour where the LUT is straight enough, else the LUT itself.
func _sun(t0: float, span: float, x0: float, w: float) -> int:
	var i0 := floori(t0 * LUT_N - 0.5)
	var n := maxi(1, ceili((t0 + span) * LUT_N - 0.5) - i0)
	if Vector2i(i0, n) != _line_key:
		_line_key = Vector2i(i0, n)
		_line_ok = line_fits(i0, n)
	if not _line_ok:
		_send(&"sun_x", Vector2(t0 - x0 * span / w, span / w))
		return SUN_TEX
	var a := _lut_col[posmod(i0, LUT_N)]
	var b := _lut_col[posmod(i0 + n, LUT_N)]
	var va := Vector3(a.r, a.g, a.b)
	var per_texel := (Vector3(b.r, b.g, b.b) - va) / n
	var d := per_texel * (span * LUT_N / w)
	_send(&"sun_d", d)
	_send(&"sun_c", va + per_texel * (t0 * LUT_N - 0.5 - i0) - d * x0)
	return SUN_LINE

## The table cells a view can show: the picture is filtered LINEAR, so half a cell past each edge counts too. Columns
## are unwrapped (any_wet wraps them), rows stop at the world's top and bottom.
static func wx_cells(cx: float, cy: float, ppt: float, sz: Vector2) -> Rect2i:
	var h := sz * 0.5 / ppt
	var x0 := floori((cx - h.x) * WX_W / Defs.WORLD_W - 0.5)
	var x1 := floori((cx + h.x) * WX_W / Defs.WORLD_W - 0.5) + 1
	var y0 := clampi(floori((cy - h.y) * WX_H / Defs.WORLD_H - 0.5), 0, WX_H - 1)
	var y1 := clampi(floori((cy + h.y) * WX_H / Defs.WORLD_H - 0.5) + 1, 0, WX_H - 1)
	return Rect2i(x0, y0, mini(x1 - x0 + 1, WX_W), y1 - y0 + 1)

static func any_wet(wet: PackedByteArray, cells: Rect2i) -> bool:
	if wet.size() != WX_W * WX_H or not wet.has(1):
		return false
	for y in range(cells.position.y, cells.end.y):
		for x in range(cells.position.x, cells.end.x):
			if wet[y * WX_W + posmod(x, WX_W)] != 0:
				return true
	return false

## The env table as an 80 x 40 RGBA image (cleared cells transparent), filtered LINEAR when drawn: soft washes.
## One read of Weather.table(sim) (row-major WX_W x WX_H, each byte kind | level << 3 | dir << 5; empty = weather off).
## Skipped while the table's stamp is the one already baked.
func bake_wx(sim) -> void:
	var tab: PackedByteArray = Weather.table(sim)
	var key := [sim.get_instance_id(), Weather.table_tick(sim), hash(tab)]
	if _wx_tex != null and key == _wx_key:
		return
	_wx_key = key
	if _wx_img == null:
		_wx_img = Image.create(WX_W, WX_H, false, Image.FORMAT_RGBA8)
	var full := tab.size() == WX_W * WX_H
	_wx_wet.resize(WX_W * WX_H)
	for i in WX_W * WX_H:
		var c := wx_color(tab[i]) if full else Color(0, 0, 0, 0)
		_wx_img.set_pixel(i % WX_W, i / WX_W, c)
		_wx_wet[i] = int(c.a > 0.0)
	_wx_stale = true
	if _wx_tex == null:
		_wx_tex = ImageTexture.create_from_image(_wx_img)
	else:
		_wx_tex.update(_wx_img)

## One env byte -> its wash colour (transparent when clear).
static func wx_color(b: int) -> Color:
	var kind := b & 7
	if not WX_COLS.has(kind):
		return Color(0, 0, 0, 0)
	var c: Color = WX_COLS[kind]
	c.a = clampf(c.a + 0.09 * ((b >> 3) & 3), 0.0, 0.6)
	return c
