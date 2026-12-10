extends Control
## Built-in home screen ("basic"): the fallback design and the contract reference for designs/<id>/.
## A warm dusk over a slowly panning planet horizon (stars, a ringed moon, three hill layers, a tiny
## lit camp), all drawn in code: chunky shapes, bold ink outlines. Every motion is periodic, so it loops
## without a seam. Root of res://ui/home/basic_home.tscn; runs standalone (Quit closes, the others print).

signal singleplayer_pressed
signal options_pressed
signal quit_pressed
signal multiplayer_pressed            # only when show_multiplayer (the title sets it before add_child)

const GameVersion = preload("res://ui/home/game_version.gd")   # the shown version line: "v" + application/config/version
const GameTheme = preload("res://ui/game_theme.gd")

const INK := Color(0.07, 0.05, 0.07)
const SKY_TOP := Color(0.13, 0.1, 0.24)
const SKY_MID := Color(0.47, 0.25, 0.42)
const SKY_LOW := Color(0.98, 0.63, 0.37)
const MOON := Color(0.98, 0.86, 0.66)
const MOON_SHADE := Color(0.86, 0.66, 0.5)
const RING := Color(0.74, 0.5, 0.78)
const PERIOD := 2048.0                # hill pattern period in 720p px; every layer pans by a whole number of periods per loop
const LOOP_SECONDS := 160.0           # all motion repeats exactly after this long
# far -> near: colour, base height (fraction of the screen from the top), amplitude (px), pans per loop
const LAYERS := [
	[Color(0.44, 0.31, 0.47), 0.62, 38.0, 1],
	[Color(0.33, 0.47, 0.42), 0.71, 30.0, 2],
	[Color(0.42, 0.63, 0.33), 0.8, 22.0, 4],
]

var planet_name := "Veyra":
	set(v):
		planet_name = v
		if _planet_label:
			_planet_label.text = "Planet  %s" % v
var version_text := GameVersion.text():
	set(v):
		version_text = v
		if _version_label:
			_version_label.text = v

var _t := 0.0
var _stars: Array = []                # [x frac, y frac, size, phase]
var _trees: Array = []                # [x in period, scale] on the near hill
var _planet_label: Label
var _version_label: Label
var show_multiplayer := false         # true: a Multiplayer button second (read once, when the buttons are built)
var buttons: Array = []               # Singleplayer, [Multiplayer,] Options, Quit

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	GameTheme.apply(self)
	var r := RandomNumberGenerator.new()
	r.seed = 1977
	for i in 90:
		_stars.append([r.randf(), r.randf() * 0.5, 2.0 + float(r.randi() % 2) * 2.0, r.randf() * TAU])
	var x := 40.0
	while x < PERIOD - 60.0:
		if x < 900.0 or x > 1180.0:          # leave room for the camp
			_trees.append([x, 0.75 + r.randf() * 0.5])
		x += 70.0 + r.randf() * 160.0
	_build_ui()

func _build_ui() -> void:
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	center.add_child(v)
	var logo := Label.new()
	logo.name = "Logo"
	logo.text = "PROJECT COLONY"
	logo.theme_type_variation = &"TitleLogo"
	logo.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(logo)
	_planet_label = Label.new()
	_planet_label.name = "Planet"
	_planet_label.text = "Planet  %s" % planet_name
	_planet_label.add_theme_font_size_override("font_size", 22)
	_planet_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_planet_label)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 26)
	v.add_child(gap)
	var specs := [["Singleplayer", singleplayer_pressed]]
	if show_multiplayer:
		specs.append(["Multiplayer", multiplayer_pressed])
	specs.append_array([["Options", options_pressed], ["Quit", quit_pressed]])
	for spec in specs:
		var b := Button.new()
		b.name = spec[0]
		b.text = spec[0]
		b.theme_type_variation = &"GameButton"
		b.custom_minimum_size = Vector2(360, 54)
		b.add_theme_font_size_override("font_size", 22)
		b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		var sig: Signal = spec[1]
		var label: String = spec[0]
		b.pressed.connect(func(): _pressed(label, sig))
		v.add_child(b)
		buttons.append(b)
	for i in buttons.size():          # arrows wrap top <-> bottom
		var b: Button = buttons[i]
		b.focus_neighbor_top = b.get_path_to(buttons[(i + buttons.size() - 1) % buttons.size()])
		b.focus_neighbor_bottom = b.get_path_to(buttons[(i + 1) % buttons.size()])
	_version_label = Label.new()
	_version_label.name = "Version"
	_version_label.text = version_text
	_version_label.add_theme_font_size_override("font_size", 14)
	_version_label.modulate = Color(1, 1, 1, 0.8)
	add_child(_version_label)
	_version_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 12)
	_version_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	if _standalone():
		buttons[0].grab_focus.call_deferred()

func _standalone() -> bool:
	return is_inside_tree() and get_tree().current_scene == self

func _pressed(label: String, sig: Signal) -> void:
	sig.emit()
	if _standalone():
		if label == "Quit":
			get_tree().quit()
		else:
			print("basic_home: %s pressed (the real menu opens its page here)" % label)

## Keyboard focus on Singleplayer (the title menu calls this when the home page shows).
func focus_first() -> void:
	if not buttons.is_empty():
		buttons[0].grab_focus()

func _process(delta: float) -> void:
	_t = fmod(_t + delta, LOOP_SECONDS)
	queue_redraw()

# --- Background ------------------------------------------------------------------

func _draw() -> void:
	var s := size
	var u := s.y / 720.0
	var horizon := s.y * 0.62
	# Sky: plum -> rose -> amber at the horizon.
	_grad(Rect2(0, 0, s.x, horizon * 0.55), SKY_TOP, SKY_MID)
	_grad(Rect2(0, horizon * 0.55, s.x, s.y - horizon * 0.55), SKY_MID, SKY_LOW)
	# Sun glow sitting on the far hills.
	var sun := Vector2(s.x * 0.3, horizon + 6.0 * u)
	for i in 4:
		draw_circle(sun, (150.0 - i * 32.0) * u, Color(1.0, 0.78, 0.45, 0.10 + i * 0.07))
	draw_circle(sun, 30.0 * u, Color(1.0, 0.9, 0.62))
	# Stars: chunky squares, twinkling, drifting with the pan (one width per loop).
	var drift := _t / LOOP_SECONDS
	for st in _stars:
		var a := 0.45 + 0.4 * sin(_t * TAU / LOOP_SECONDS * 8.0 + st[3])
		var p := Vector2(fposmod(float(st[0]) - drift, 1.0) * s.x, float(st[1]) * s.y)
		var fade := clampf(1.0 - p.y / (horizon * 0.8), 0.0, 1.0)
		draw_rect(Rect2(p, Vector2(st[2], st[2]) * u), Color(1, 0.95, 0.85, a * fade))
	_moon(Vector2(s.x * 0.8, s.y * 0.2 + sin(_t * TAU / LOOP_SECONDS * 2.0) * 6.0 * u), 62.0 * u, u)
	# Hills, far to near.
	for i in LAYERS.size():
		var L: Array = LAYERS[i]
		var off: float = _t / LOOP_SECONDS * PERIOD * float(L[3])
		_hill(s, u, L[0], s.y * float(L[1]), float(L[2]) * u, off * u, i)
	_camp(s, u)

func _grad(r: Rect2, top: Color, bottom: Color) -> void:
	var pts := PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])
	draw_polygon(pts, PackedColorArray([top, top, bottom, bottom]))

func _moon(c: Vector2, r: float, u: float) -> void:
	# Back half of the ring, the moon, then the front half (ink outlines under the colour).
	_ring(c, r, u, PI, TAU)
	draw_circle(c, r + 4.0 * u, INK)
	draw_circle(c, r, MOON)
	draw_circle(c + Vector2(r * 0.28, r * 0.22), r * 0.74, MOON_SHADE)
	draw_circle(c + Vector2(-r * 0.1, -r * 0.12), r * 0.72, MOON)
	for k in [[-0.35, -0.2, 0.16], [0.2, -0.42, 0.1], [0.05, 0.25, 0.13]]:
		var cp := c + Vector2(k[0], k[1]) * r
		draw_circle(cp, r * float(k[2]) + 2.0 * u, Color(INK, 0.55))
		draw_circle(cp, r * float(k[2]), MOON_SHADE)
	_ring(c, r, u, 0.0, PI)

func _ring(c: Vector2, r: float, u: float, a0: float, a1: float) -> void:
	var pts := PackedVector2Array()
	for i in 25:
		var a := lerpf(a0, a1, i / 24.0)
		pts.append(c + Vector2(cos(a) * r * 1.75, sin(a) * r * 0.42).rotated(-0.32))
	draw_polyline(pts, INK, 9.0 * u)
	draw_polyline(pts, RING, 4.0 * u)

## Height of hill layer i at world x (px at 720p), periodic in PERIOD.
static func _h(x: float, amp: float, i: int) -> float:
	var k := TAU / PERIOD
	return amp * (sin(x * k * (2 + i) + i * 1.7) * 0.6 + sin(x * k * (5 + i * 2) + i) * 0.3 + sin(x * k * 11.0 + i * 2.3) * 0.15)

func _hill(s: Vector2, u: float, col: Color, base: float, amp: float, off: float, i: int) -> void:
	var step := 16.0 * u
	var top := PackedVector2Array()
	var x := -step
	while x <= s.x + step:
		top.append(Vector2(x, base - _h((x + off) / u, amp, i)))
		x += step
	var poly := top.duplicate()
	poly.append(Vector2(s.x + step, s.y + 10.0))
	poly.append(Vector2(-step, s.y + 10.0))
	draw_colored_polygon(poly, col)
	# A lighter lip under the outline, then the bold ink edge.
	var lip := PackedVector2Array()
	for p in top:
		lip.append(p + Vector2(0, 5.0 * u))
	draw_polyline(lip, col.lightened(0.18), 5.0 * u)
	draw_polyline(top, INK, 4.0 * u)
	if i == LAYERS.size() - 1:
		_trees_on(s, u, base, amp, off, i)

func _trees_on(s: Vector2, u: float, base: float, amp: float, off: float, i: int) -> void:
	var p := PERIOD * u
	for tr in _trees:
		var wx: float = fposmod(float(tr[0]) * u - off, p)
		for rep in 2:
			var sx := wx + rep * p
			if sx < -60.0 * u or sx > s.x + 60.0 * u:
				continue
			var gy := base - _h((sx + off) / u, amp, i)
			_tree(Vector2(sx, gy + 4.0 * u), float(tr[1]) * u)

func _tree(b: Vector2, k: float) -> void:
	draw_rect(Rect2(b + Vector2(-5, -18) * k, Vector2(10, 20) * k), INK)
	draw_rect(Rect2(b + Vector2(-2, -16) * k, Vector2(4, 16) * k), Color(0.45, 0.3, 0.2))
	for j in 2:
		var y0 := -14.0 - j * 22.0
		var w := 26.0 - j * 6.0
		var tri := PackedVector2Array([b + Vector2(-w, y0) * k, b + Vector2(w, y0) * k, b + Vector2(0, y0 - 40.0) * k])
		var o := PackedVector2Array([b + Vector2(-w - 5, y0 + 3) * k, b + Vector2(w + 5, y0 + 3) * k, b + Vector2(0, y0 - 46.0) * k])
		draw_colored_polygon(o, INK)
		draw_colored_polygon(tri, Color(0.2, 0.42, 0.25).lightened(0.08 * j))

## A tiny camp on the near hill: two huts with lit windows and a flickering fire.
func _camp(s: Vector2, u: float) -> void:
	var L: Array = LAYERS[LAYERS.size() - 1]
	var off: float = _t / LOOP_SECONDS * PERIOD * float(L[3]) * u
	var p := PERIOD * u
	var base: float = s.y * float(L[1])
	var amp: float = float(L[2]) * u
	var cx := fposmod(1040.0 * u - off, p)
	for rep in 2:
		var x := cx + rep * p
		if x < -200.0 * u or x > s.x + 200.0 * u:
			continue
		for h in [[-70.0, 1.0], [60.0, 0.8]]:
			var hx: float = x + float(h[0]) * u
			var gy := base - _h((hx + off) / u, amp, LAYERS.size() - 1) + 6.0 * u
			_hut(Vector2(hx, gy), float(h[1]) * u)
		var fy := base - _h((x + off) / u, amp, LAYERS.size() - 1) + 4.0 * u
		var fl := 0.8 + 0.2 * sin(_t * TAU / LOOP_SECONDS * 90.0) + 0.1 * sin(_t * TAU / LOOP_SECONDS * 143.0)
		draw_circle(Vector2(x, fy - 10.0 * u), 46.0 * u * fl, Color(1.0, 0.7, 0.3, 0.16))
		draw_colored_polygon(PackedVector2Array([Vector2(x - 12 * u, fy), Vector2(x + 12 * u, fy), Vector2(x, fy - 27.0 * u * fl)]), INK)
		draw_colored_polygon(PackedVector2Array([Vector2(x - 8 * u, fy - 2 * u), Vector2(x + 8 * u, fy - 2 * u), Vector2(x, fy - 22.0 * u * fl)]), Color(1.0, 0.62, 0.2))
		draw_colored_polygon(PackedVector2Array([Vector2(x - 4 * u, fy - 3 * u), Vector2(x + 4 * u, fy - 3 * u), Vector2(x, fy - 12.0 * u * fl)]), Color(1.0, 0.92, 0.5))

func _hut(b: Vector2, k: float) -> void:
	draw_rect(Rect2(b + Vector2(-27, -36) * k, Vector2(54, 38) * k), INK)
	draw_rect(Rect2(b + Vector2(-23, -32) * k, Vector2(46, 32) * k), Color(0.62, 0.42, 0.28))
	draw_colored_polygon(PackedVector2Array([b + Vector2(-36, -30) * k, b + Vector2(36, -30) * k, b + Vector2(0, -66) * k]), INK)
	draw_colored_polygon(PackedVector2Array([b + Vector2(-29, -34) * k, b + Vector2(29, -34) * k, b + Vector2(0, -60) * k]), Color(0.78, 0.33, 0.26))
	draw_rect(Rect2(b + Vector2(-8, -22) * k, Vector2(16, 13) * k), INK)
	draw_rect(Rect2(b + Vector2(-5, -19) * k, Vector2(10, 8) * k), Color(1.0, 0.84, 0.42))
