extends Control
## Pixel-style line chart for the economy screens. Draws the series into a 1x Image at its art-px size
## (1 px lines with a 1 px ink drop, an optional tinted area under series 0, a dotted zero line and event
## markers), uploads it once as an ImageTexture and shows it nearest-scaled by the UI scale. It redraws only
## when set_data() gets different data (`redraws` counts real redraws; tests check it).
## Hover shows the value under the cursor (fmt + x_label). Pure view: no sim access.
##   var ch = EconChart.new(); ch.art_size = Vector2i(200, 60); parent.add_child(ch)
##   ch.set_data([gdp_hist], [EconChart.LINE_BRASS], {"fill": true, "fmt": func(v): return EUI.short(v)})

const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")

const LINE_BRASS := Color("#a3632a")
const LINE_TEAL := Color("#245f6e")
const LINE_RED := Color("#b5443e")
const LINE_GREEN := Color("#2f7a3f")
const LINE_PLUM := Color("#5d3a6e")
const BG := Color("#ecd9ac")          # PARCHMENT[2] well
const BG_EDGE := Color("#d3b885")     # PARCHMENT[1] grid
const INK := Color("#1d1728")

var art_size := Vector2i(200, 60):
	set(v):
		art_size = v
		GameTheme.set_min(self, Vector2(v))
## Lane phone-tables: in a window held upright the line starts right of its two numbers, and the chart is high enough for
## both. Off (a desktop window) the numbers lie over the line's start, as they always have.
var gutter := false:
	set(v):
		if v == gutter:
			return
		gutter = v
		_fit_gutter()
var _left := 0                  # art px kept free for the numbers
var redraws := 0
var series: Array = []          # Array of Array[int]
var colors: Array = []
var opts: Dictionary = {}
var _key := 0
var _tex: ImageTexture
var _rect: TextureRect
var _hi: Label
var _lo: Label
var _lo_v := 0
var _hi_v := 0

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	tooltip_text = " "          # non-empty so _get_tooltip runs
	_rect = TextureRect.new()
	_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_rect)
	_hi = _corner_label()
	_hi.name = "AxisHi"
	_lo = _corner_label()
	_lo.name = "AxisLo"
	_lo.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_place_labels()
	GameTheme.set_min(self, Vector2(art_size))

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_place_labels()
		if gutter:
			_fit_gutter()

## Room for the numbers beside the line, in the picture's own px (the picture is stretched to the chart's width).
func _numbers_w() -> int:
	if not gutter or not _hi.visible or size.x < 1.0:
		return 0
	var room := maxf(_hi.get_combined_minimum_size().x, _lo.get_combined_minimum_size().x) + 3.0 * GameTheme.ui_scale
	return mini(ceili(room * float(maxi(art_size.x, 8)) / size.x), maxi(art_size.x, 8) / 2)

func _fit_gutter() -> void:
	var high := float(art_size.y * GameTheme.ui_scale)
	if gutter and _hi.visible:
		high = maxf(high, _hi.get_combined_minimum_size().y + _lo.get_combined_minimum_size().y + 6.0 * GameTheme.ui_scale)
	if custom_minimum_size.y != high:
		custom_minimum_size.y = high
	if _tex != null and _numbers_w() != _left:
		_redraw()

## v021-fixup: the y-axis labels sit inside the 1 art px frame (2 art px in), on a parchment chip, so they never
## draw over the border and a line under them stays readable. On create / resize only (the UI scale resizes us).
func _place_labels() -> void:
	if _hi == null or _lo == null:
		return
	var m := 2 * GameTheme.ui_scale
	_hi.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE, m)
	_lo.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, m)
	_lo.grow_vertical = Control.GROW_DIRECTION_BEGIN

func _corner_label() -> Label:
	var l := Label.new()
	GameTheme.set_font(l, 1)
	l.add_theme_color_override(&"font_color", Color("#6e5a4a"))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var chip := StyleBoxFlat.new()
	chip.bg_color = Color(BG, 0.85)
	chip.content_margin_left = 1
	chip.content_margin_right = 1
	l.add_theme_stylebox_override(&"normal", chip)
	add_child(l)
	return l

## New data. Redraws only if series / colours / opts differ from the last call.
## opts: fill (bool, area under series 0), zero (bool, dotted zero line), markers (Array of indexes),
## lo / hi (int, fixed range), fmt (Callable int -> String for the corner labels and hover),
## x_label (Callable index -> String for hover), labels (bool, default true).
func set_data(p_series: Array, p_colors: Array, p_opts: Dictionary = {}) -> void:
	var k := hash([p_series, p_colors, _opt_key(p_opts), art_size])
	if k == _key and _tex != null:
		return
	_key = k
	series = p_series
	colors = p_colors
	opts = p_opts
	_redraw()

func _opt_key(o: Dictionary) -> Array:
	return [o.get("fill", false), o.get("zero", false), o.get("markers", []), o.get("lo", null), o.get("hi", null),
		o.get("labels", true)]

func _redraw() -> void:
	redraws += 1
	var w := maxi(art_size.x, 8)
	var h := maxi(art_size.y, 8)
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(BG)
	# frame + quarter grid
	for x in w:
		img.set_pixel(x, 0, INK)
		img.set_pixel(x, h - 1, INK)
	for y in h:
		img.set_pixel(0, y, INK)
		img.set_pixel(w - 1, y, INK)
	for q in [1, 2, 3]:
		var gy: int = 1 + (h - 2) * int(q) / 4
		for x in range(2, w - 2, 2):
			img.set_pixel(x, gy, BG_EDGE)
	# range
	var lo := 0
	var hi := 1
	var first := true
	for s in series:
		for v in s:
			if first:
				lo = int(v)
				hi = int(v)
				first = false
			lo = mini(lo, int(v))
			hi = maxi(hi, int(v))
	if opts.has("lo"):
		lo = int(opts.lo)
	if opts.has("hi"):
		hi = int(opts.hi)
	if bool(opts.get("zero", false)):
		lo = mini(lo, 0)
		hi = maxi(hi, 0)
	if hi <= lo:
		hi = lo + 1
	var pad := maxi(1, (hi - lo) / 12)
	if not opts.has("lo") and not (lo == 0 and bool(opts.get("zero", false))):   # look-fix: never below 0 when no figure is
		lo -= pad
	if not opts.has("hi"):
		hi += pad
	_lo_v = lo
	_hi_v = hi
	var vis := bool(opts.get("labels", true)) and not first
	_hi.visible = vis
	_lo.visible = vis
	if vis:
		_hi.text = _fmt(hi)
		_lo.text = _fmt(lo)
	_left = _numbers_w()
	var x0 := _line_x0()
	var span := _line_w()
	var top := 3
	var bot := h - 4
	var ys := func(v: int) -> int:
		return bot - int(round(float(v - lo) * float(bot - top) / float(hi - lo)))
	if bool(opts.get("zero", false)) and lo < 0 and hi > 0:
		var zy: int = ys.call(0)
		for x in range(x0, w - 2, 3):
			img.set_pixel(x, zy, MUTED_INK)
	# markers
	for m in opts.get("markers", []):
		var n := _len()
		if n > 1:
			var mx := x0 + int(m) * span / (n - 1)
			for y in range(2, h - 2, 2):
				img.set_pixel(clampi(mx, 1, w - 2), y, LINE_RED)
	# series (last first so series 0 is on top)
	for si in range(series.size() - 1, -1, -1):
		var s: Array = series[si]
		var c: Color = colors[si] if si < colors.size() else LINE_BRASS
		var n := s.size()
		if n == 0:
			continue
		var pts: Array = []
		for i in n:
			var x := x0 + (i * span / maxi(1, n - 1) if n > 1 else (span + 1) / 2)
			pts.append(Vector2i(x, clampi(ys.call(int(s[i])), 2, h - 3)))
		if si == 0 and bool(opts.get("fill", false)):
			var fc := Color(c, 0.22)
			for i in pts.size() - 1:
				var a: Vector2i = pts[i]
				var b: Vector2i = pts[i + 1]
				for x in range(a.x, b.x + 1):
					var t := 0.0 if b.x == a.x else float(x - a.x) / float(b.x - a.x)
					var y := int(round(lerpf(a.y, b.y, t)))
					for yy in range(y + 1, h - 1):
						img.set_pixel(x, yy, img.get_pixel(x, yy).blend(fc))
		for i in pts.size() - 1:
			_line(img, pts[i] + Vector2i(0, 1), pts[i + 1] + Vector2i(0, 1), Color(INK, 0.55))
		for i in pts.size() - 1:
			_line(img, pts[i], pts[i + 1], c)
		if n == 1:
			img.set_pixel(pts[0].x, pts[0].y, c)
		# last-point dot
		var lp: Vector2i = pts[pts.size() - 1]
		for d in [Vector2i(0, 0), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(-1, -1)]:
			var q: Vector2i = lp + d
			if q.x > 0 and q.y > 0 and q.x < w - 1 and q.y < h - 1:
				img.set_pixel(q.x, q.y, c.darkened(0.25))
	if _tex == null or _tex.get_size() != Vector2(w, h):
		_tex = ImageTexture.create_from_image(img)
	else:
		_tex.update(img)
	_rect.texture = _tex

const MUTED_INK := Color("#8a7458")

func _fmt(v: int) -> String:
	var f = opts.get("fmt", null)
	if f is Callable and (f as Callable).is_valid():
		return String(f.call(v))
	return str(v)

func _len() -> int:
	var n := 0
	for s in series:
		n = maxi(n, (s as Array).size())
	return n

## Bresenham, 1 art px.
static func _line(img: Image, a: Vector2i, b: Vector2i, c: Color) -> void:
	var w := img.get_width()
	var h := img.get_height()
	var dx := absi(b.x - a.x)
	var dy := -absi(b.y - a.y)
	var sx := 1 if a.x < b.x else -1
	var sy := 1 if a.y < b.y else -1
	var err := dx + dy
	var x := a.x
	var y := a.y
	while true:
		if x >= 1 and y >= 1 and x < w - 1 and y < h - 1:
			img.set_pixel(x, y, c)
		if x == b.x and y == b.y:
			break
		var e2 := 2 * err
		if e2 >= dy:
			err += dy
			x += sx
		if e2 <= dx:
			err += dx
			y += sy

## Where the line begins and how wide it runs, art px: the drawing and the hover use the same.
func _line_x0() -> int:
	return 2 + _left

func _line_w() -> int:
	return maxi(art_size.x, 8) - 5 - _left

func _get_tooltip(at: Vector2) -> String:
	var n := _len()
	if n == 0 or size.x <= 0:
		return ""
	# phone-hud: from the first drawn point to the last (_redraw's x0 and span): over the last one it said "1 day ago"
	var w := maxi(art_size.x, 8)
	var i := clampi(roundi((at.x / size.x * w - 0.5 - _line_x0()) / float(maxi(1, _line_w())) * float(n - 1)), 0, n - 1)
	var parts: Array = []
	for si in series.size():
		var s: Array = series[si]
		if i < s.size():
			parts.append(_fmt(int(s[i])))
	var xl = opts.get("x_label", null)
	var head := String(xl.call(i)) if xl is Callable and (xl as Callable).is_valid() else "#%d" % (i + 1)
	return head + ": " + " / ".join(parts)
