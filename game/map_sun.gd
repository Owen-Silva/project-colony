extends Control
## lane sun-l5: the sun and the weather on the map screen (game/map_view.gd adds one between its fog and its
## overlay, and calls update() from update_frame).
##   sun:     a blend_mul ColorRect (game/map_sun.gdshader): the night side, the dusk and dawn bands, all from the
##            same darkness_at / tint_at as the world view, so the terminator on the map is the one you walk into.
##            Shown only with sim.sun_on (sun off = the map as it was).
##   weather: the env table (80 x 40 cells of 256 x 256 tiles) as soft coloured washes, under the night. Shown
##            only while the colony's weather is on; rebaked once a second while the map is open.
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
const WX_COLS := {            # kind -> wash colour (alpha = base + per level)
	1: Color(0.30, 0.37, 0.52, 0.22),   # RAIN
	2: Color(0.96, 0.98, 1.00, 0.26),   # SNOW
	3: Color(0.84, 0.86, 0.88, 0.26),   # FOG
	4: Color(0.24, 0.28, 0.40, 0.28),   # GALE
	5: Color(1.00, 0.74, 0.42, 0.10),   # HEAT
	6: Color(0.86, 0.74, 0.52, 0.26),   # SAND (sun-l3)
}

var _sun: ColorRect
var _mat: ShaderMaterial
var _t0 := NAN
var _span := NAN
var _wx: Control
var _wx_img: Image
var _wx_key := []                  # sim, table stamp and bytes of the last bake
var _wx_tex: ImageTexture
var _wx_t := 0.0
var _wx_rect := Rect2()       # the world (0, 0) .. (WORLD_W, WORLD_H) in screen px, before the east-west repeats
var _wx_w := 0.0              # the world's width in screen px
var _wx_size := Vector2.ZERO
static var _lut: ImageTexture # baked once (it depends only on the day curves)

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wx = Control.new()
	_wx.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_wx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wx.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_wx.visible = false
	_wx.draw.connect(_draw_wx)
	add_child(_wx)
	_sun = ColorRect.new()
	_sun.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_sun.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mat = ShaderMaterial.new()
	_mat.shader = load("res://game/map_sun.gdshader")
	_mat.set_shader_parameter(&"lut", lut())
	_sun.material = _mat
	_sun.visible = false
	add_child(_sun)

## The day as 256 colours (phase 0..1 of DAY_TICKS): the world's tint, softened, darkened by its darkness.
static func lut_color(t: int) -> Color:
	var c := Night.tint_at(t).lerp(Color.WHITE, MAP_SOFT) * (1.0 - MAP_DARK * Night.darkness_at(t))
	c.a = 1.0
	return c

static func lut() -> ImageTexture:
	if _lut == null:
		var img := Image.create(LUT_N, 1, false, Image.FORMAT_RGBA8)
		for i in LUT_N:
			img.set_pixel(i, 0, lut_color(int((i + 0.5) * Defs.DAY_TICKS / LUT_N)))
		_lut = ImageTexture.create_from_image(img)
	return _lut

## Local day phase (0..1) at unwrapped world tile column x (float), from the sim's own local_time_at.
static func phase_at(sim, x: float) -> float:
	var xi := floori(x)
	var lt := float(sim.local_time_at(posmod(xi, Defs.WORLD_W))) + (x - xi) * Defs.DAY_TICKS / Defs.WORLD_W
	return fposmod(lt / Defs.DAY_TICKS, 1.0)

## map_view.update_frame: cx, cy = the map centre (unwrapped tiles), ppt = screen px per tile, sz = the view.
func update(sim, cx: float, cy: float, ppt: float, sz: Vector2, delta: float) -> void:
	var sun_on: bool = sim != null and sim.get("sun_on") == true and ppt > 0.0
	_sun.visible = sun_on
	if sun_on:
		var t0 := phase_at(sim, cx - sz.x * 0.5 / ppt)
		var span := sz.x / ppt / Defs.WORLD_W
		if t0 != _t0:
			_t0 = t0
			_mat.set_shader_parameter(&"t0", t0)
		if span != _span:
			_span = span
			_mat.set_shader_parameter(&"span", span)
	var wx_on: bool = sim != null and ppt > 0.0 and WeatherView.weather_on(sim)
	_wx.visible = wx_on
	if not wx_on:
		_wx_t = 0.0
		return
	_wx_t -= delta
	if _wx_tex == null or _wx_t <= 0.0:
		_wx_t = WX_EVERY
		bake_wx(sim)
	var rect := Rect2(Vector2(sz.x * 0.5 - cx * ppt, sz.y * 0.5 - cy * ppt), Vector2(Defs.WORLD_W, Defs.WORLD_H) * ppt)
	var w := Defs.WORLD_W * ppt
	if rect != _wx_rect or w != _wx_w or sz != _wx_size:
		_wx_rect = rect
		_wx_w = w
		_wx_size = sz
		_wx.queue_redraw()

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
	for i in WX_W * WX_H:
		_wx_img.set_pixel(i % WX_W, i / WX_W, wx_color(tab[i]) if full else Color(0, 0, 0, 0))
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

func _draw_wx() -> void:
	if _wx_tex == null or _wx_w <= 0.0:
		return
	var w := _wx.size.x
	# the world repeats east-west: draw the copies that touch the screen
	var x := fposmod(_wx_rect.position.x, _wx_w) - _wx_w
	while x < w:
		if x + _wx_w > 0.0:
			_wx.draw_texture_rect(_wx_tex, Rect2(Vector2(x, _wx_rect.position.y), _wx_rect.size), false)
		x += _wx_w
