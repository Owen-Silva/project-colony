extends CanvasLayer
## SPACE: my hero is on board. Two looks at the same flight, both worked out from the ship's row:
## - the big one: the rocket between the stars, its old planet behind it and the new one ahead, opened once per flight
## - a small card over the bottom bar, so I can look after my towns meanwhile: where to, how long, "See the flight".
## Looks only: "Pick a place" is the one thing to do here, and game/space_ui.gd answers it.

const GT = preload("res://ui/game_theme.gd")
const Map = preload("res://ui/space_map.gd")
const Picker = preload("res://ui/landing_picker.gd")
const Art = preload("res://ui/space_map_art.gd")
const SpaceArt = preload("res://game/art/space_art.gd")
const SpaceView = preload("res://game/space_view.gd")
const ShipView = preload("res://game/ship_view.gd")
const Ships = preload("res://sim/space/ship.gd")

signal pick_pressed(ship: int)
signal run_pressed(ship: int)           # past the ships that block its way
signal back_pressed(ship: int)          # back to where it came from

const CARD_W := 170
const BIG_R := 44                       # the planets of the big look, art px
const SMALL_R := 7
const VEIL_S := 1.0

var root: Control
var scene: Control                      # the big look
var line: Label
var time: Label
var strip: Control
var towns_btn: Button
var pick_btn: Button
var block_lbl: Label                    # another player's ships block the way: what running through costs
var turn_btn: Button
var wait_btn: Button
var run_btn: Button
var blocked_fn := Callable()            # (ship id) -> ui/orbit_view.gd blockade(), {} = the way is free
var goals_fn := Callable()              # () -> where the goal cards stand (the colony HUD does not know it)
var held := false                      # dark, and it stays dark: the view turns to the other planet under it
var veil: ColorRect                    # the sky goes away: my hero is down on a planet I did not see yet
var card: PanelContainer
var card_line: Label
var card_time: Label
var card_strip: Control
var see_btn: Button
var card_pick: Button
var ship := {}                          # Universe.ship() of the flight, {} = my hero is not on board
var _gal
var _hud
var _panel: PanelContainer
var _shown := 0                         # the flight the big look opened for by itself
var _t := 0.0
var _p := 0.0                           # how far, 0 to 1

func setup(hud) -> void:
	_hud = hud
	layer = 8
	name = "FlightScreen"
	root = Control.new()
	root.name = "FlightRoot"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	root.visible = false
	add_child(root)
	GT.apply(root).rescaled.connect(func(_s: int) -> void: _fit())
	scene = Control.new()
	scene.name = "FlightScene"
	scene.set_anchors_preset(Control.PRESET_FULL_RECT)
	scene.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scene.clip_contents = true
	scene.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	scene.draw.connect(_draw_scene)
	root.add_child(scene)
	var foot := VBoxContainer.new()
	foot.set_anchors_preset(Control.PRESET_FULL_RECT)
	foot.alignment = BoxContainer.ALIGNMENT_END
	foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(foot)
	var p := PanelContainer.new()
	_panel = p
	p.name = "FlightPanel"
	p.theme_type_variation = &"GamePanel"
	p.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	foot.add_child(p)
	var gap := Control.new()
	GT.set_min(gap, Vector2(0, 14))
	foot.add_child(gap)
	var v := VBoxContainer.new()
	GT.set_sep(v, 3)
	p.add_child(v)
	line = _label(v, "FlightLine", 2)
	time = _label(v, "FlightTime", 1)
	block_lbl = _label(v, "FlightBlocked", 1)
	block_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	block_lbl.visible = false
	strip = _strip(v, 260)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	GT.set_sep(row, 4)
	v.add_child(row)
	pick_btn = _button(row, "FlightPick", "Pick a place to land")
	pick_btn.pressed.connect(func(): pick_pressed.emit(int(ship.get("id", 0))))
	towns_btn = _button(row, "FlightTowns", "Look after my towns")
	towns_btn.tooltip_text = "The flight goes on. (Esc)"
	towns_btn.pressed.connect(close)
	turn_btn = _button(row, "FlightTurn", "Turn back")
	turn_btn.pressed.connect(func(): back_pressed.emit(int(ship.get("id", 0))))
	wait_btn = _button(row, "FlightWait", "Wait")
	wait_btn.pressed.connect(close)
	run_btn = _button(row, "FlightRun", "Run through")
	run_btn.pressed.connect(func(): run_pressed.emit(int(ship.get("id", 0))))

	veil = ColorRect.new()
	veil.name = "FlightVeil"
	veil.color = Map.SPACE
	veil.set_anchors_preset(Control.PRESET_FULL_RECT)
	veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	veil.visible = false
	add_child(veil)

	card = PanelContainer.new()
	card.name = "FlightCard"
	card.theme_type_variation = &"GamePanel"
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.visible = false
	hud.root.add_child(card)
	var c := VBoxContainer.new()
	GT.set_sep(c, 2)
	card.add_child(c)
	card_line = _label(c, "FlightCardLine", 1)
	card_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GT.set_min(card_line, Vector2(CARD_W, 0))
	card_strip = _strip(c, CARD_W)
	var h := HBoxContainer.new()
	GT.set_sep(h, 3)
	c.add_child(h)
	card_time = _label(h, "FlightCardTime", 1)
	card_time.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	card_time.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card_pick = _button(h, "FlightCardPick", "Pick a place")
	card_pick.pressed.connect(func(): pick_pressed.emit(int(ship.get("id", 0))))
	see_btn = _button(h, "FlightSee", "See the flight")
	see_btn.pressed.connect(open)
	root.resized.connect(_fit)
	_fit()

func _label(box: Control, n: String, font: int) -> Label:
	var l := Label.new()
	l.name = n
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if font == 2:
		l.theme_type_variation = &"PanelTitle"
	GT.set_font(l, font)
	box.add_child(l)
	return l

func _button(box: Control, n: String, text: String) -> Button:
	var b := Button.new()
	b.name = n
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GT.set_font(b, 1)
	box.add_child(b)
	return b

func _strip(box: Control, w: int) -> Control:
	var s := Control.new()
	s.name = "FlightStrip"
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	s.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	GT.set_min(s, Vector2(w, SMALL_R * 2 + 4))
	s.draw.connect(_draw_strip.bind(s))
	box.add_child(s)
	return s

func _fit() -> void:
	for b: Button in [pick_btn, towns_btn, turn_btn, wait_btn, run_btn, card_pick, see_btn]:
		GT.set_min(b, Vector2(0, Picker.thumb(root)))
	_shape(Picker.thumb(root) > 0)
	scene.queue_redraw()

## On a phone the card is as wide as the window and its large line wraps, or a long name pushes it off the edge.
func _shape(phone: bool) -> void:
	_panel.size_flags_horizontal = Control.SIZE_FILL if phone else Control.SIZE_SHRINK_CENTER
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if phone else TextServer.AUTOWRAP_OFF
	line.update_minimum_size()           # the engine keeps the old width when only the wrapping changes

func is_open() -> bool:
	return root.visible

func open() -> void:
	if not ship.is_empty():
		root.visible = true

func close() -> void:
	root.visible = false

## Nothing of the ground shows: the flight fills the window, or the dark after it does.
func covers() -> bool:
	return root.visible or held

## The flight is over: dark until arrive().
func hold() -> void:
	arrive()
	held = true

## He is down: the picture of the flight fades into the ground under him.
func arrive() -> void:
	held = false
	root.visible = false
	card.visible = false
	_dark()

func _dark() -> void:
	veil.visible = true
	veil.modulate.a = 1.0

## Another game or the title: nothing stays.
func reset() -> void:
	ship = {}
	_shown = 0
	root.visible = false
	card.visible = false
	veil.visible = false
	held = false

## 4 times a second: `r` = the ship my hero is on ({} = on none), `free` = nothing else is open, the big look may come.
## Until `wait_s` seconds after the start and from the turn to the landing place on, the ship itself is the thing to see.
func show_flight(uni, r: Dictionary, free: bool, wait_s: float, landing := false) -> void:
	ship = r
	if r.is_empty() or not int(r.phase) in [1, 2]:
		root.visible = false
		card.visible = false
		return
	_gal = uni.gal()
	var to: String = uni.body_name(int(r.to))
	var there := int(r.phase) == 2
	var left := maxi(0, int(r.end) - int(uni.tick))
	_p = 1.0 if there else clampf(1.0 - left / float(maxi(1, int(r.end) - int(r.start))), 0.0, 1.0)
	_write(line, "%s is above %s" % [r.name, to] if there else "%s flies to %s" % [r.name, to])
	_write(card_line, line.text + ".")
	var held := int(r.get("held", 0)) if there else 0
	var t := "It lands in %s. Until then it can be shot at." % Map.time_text(held) if held > 0 else \
		("Pick a place to land." if there else "%s left" % Map.time_text(left))
	_write(time, t)
	_write(card_time, "" if there else t)
	var stop: Dictionary = blocked_fn.call(int(r.id)) if there and blocked_fn.is_valid() else {}
	_blocked(stop)
	pick_btn.visible = there and stop.is_empty()
	card_pick.visible = pick_btn.visible
	var starts := not there and int(uni.tick) - int(r.start) < int(wait_s * 30.0)
	if starts:                           # both planets are painted before the sky opens, one worker at a time: another
		for i in 4:                      # one makes the new planet now
			if not Art.ahead(_gal.body(int(r["from"] if i < 2 else r.to)), BIG_R if i % 2 == 0 else SMALL_R):
				break
	if int(r.id) != _shown and free and not landing and not starts:
		_shown = int(r.id)
		open()
		_dark()                          # the ground goes dark and the stars come out
	card.visible = not root.visible and not starts and not (int(r.phase) == 1 and (landing or left == 0))
	if card.visible:
		_place()
		card_strip.queue_redraw()

## Other ships stand in the way ({} = none): turn back, wait or run through, and what that costs. A grey button says why.
func _blocked(stop: Dictionary) -> void:
	var on := not stop.is_empty()
	for c: Control in [block_lbl, turn_btn, wait_btn, run_btn]:
		c.visible = on
	towns_btn.visible = not on
	if not on:
		return
	_write(time, stop.line)
	_write(card_line, "%s. %s" % [line.text, stop.line])
	_write(card_time, "")
	turn_btn.disabled = stop.turn_why != ""
	run_btn.disabled = stop.run_why != ""
	var words: String = stop.run_why if run_btn.disabled else stop.cost
	if turn_btn.disabled and stop.turn_why != words:
		words += "\n" + String(stop.turn_why)
	_write(block_lbl, words)

func landed() -> void:
	_shown = 0

func _write(l: Label, t: String) -> void:
	if l.text != t:
		l.text = t

func _place() -> void:
	var sz := card.get_combined_minimum_size()
	var b: Rect2 = _hud.bottom_rect()
	var foot: float = b.position.y if b.size.y > 0.0 else _hud.root.size.y
	card.size = sz
	var gap := 4.0 * GT.ui_scale
	var at := Vector2(roundf((_hud.root.size.x - sz.x) * 0.5), foot - sz.y - gap)
	var goals: Rect2 = goals_fn.call() if goals_fn.is_valid() else Rect2()
	if goals.has_area() and goals.intersects(Rect2(at, sz)) and goals.end.x + sz.x + gap * 2.0 <= _hud.root.size.x:
		at.x = goals.end.x + gap         # they lie over it: beside them, or its left end is hidden
	card.position = at

func _exit_tree() -> void:
	Art.settle()

func _process(delta: float) -> void:
	if veil != null and veil.visible and not held:
		veil.modulate.a -= minf(delta, 0.05) / VEIL_S
		veil.visible = veil.modulate.a > 0.0
	if root != null and root.visible:
		_t += delta
		scene.queue_redraw()
		strip.queue_redraw()

# ---------------------------------------------------------------- pictures

static func _rnd(i: int, k: int) -> float:
	return float(hash(i * 7919 + k * 104729) & 0xffff) / 65536.0

## Old planet, dots, new planet, and the little ship between them.
func _draw_strip(s: Control) -> void:
	if ship.is_empty() or _gal == null:
		return
	var k := float(GT.ui_scale)
	s.draw_set_transform(Vector2.ZERO, 0.0, Vector2(k, k))
	var w := s.size.x / k
	var y := SMALL_R + 2
	var a := Art.planet(_gal.body(int(ship["from"])), SMALL_R)
	var b := Art.planet(_gal.body(int(ship.to)), SMALL_R)
	s.draw_texture(a, Vector2(0, y - a.get_height() / 2).round())
	s.draw_texture(b, Vector2(w - b.get_width(), y - b.get_height() / 2).round())
	var x0 := a.get_width() + 5.0
	var x1 := w - b.get_width() - 5.0
	var at := roundf(lerpf(x0 + 6, x1 - 6, _p))
	var x := x0
	while x < x1:
		if absf(x - at) > 9.0:
			s.draw_rect(Rect2(x, y - 1, 2, 2), GT.INK if x > at else Color(0.72, 0.42, 0.16))
		x += 6.0
	var kind := int(ship.get("kind", 0))
	var t := Art.craft(kind)
	s.draw_set_transform(Vector2(at, y) * k, 0.0 if kind == Ships.Kind.PLATFORM else PI * 0.5, Vector2(k, k))   # nose to the right
	s.draw_texture(t, -(t.get_size() / 2.0).floor())
	s.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

## The ship flies to the right, each kind with its own picture; stars go by, the old planet falls behind, the new one comes up ahead.
func _draw_scene() -> void:
	var k := float(GT.ui_scale)
	scene.draw_rect(Rect2(Vector2.ZERO, scene.size), Map.SPACE)
	if ship.is_empty() or _gal == null:
		return
	scene.draw_set_transform(Vector2.ZERO, 0.0, Vector2(k, k))
	var w := scene.size.x / k
	var h := scene.size.y / k
	var there := int(ship.phase) == 2
	for i in 110:
		var deep := i % 3
		var x := fposmod(_rnd(i, 1) * w - (0.0 if there else _t * [5.0, 14.0, 34.0][deep]), w)
		var c: Color = Map.TEXT if deep == 2 else (Map.TEXT_DIM if deep == 1 else Map.ORBIT)
		scene.draw_rect(Rect2(floorf(x), floorf(_rnd(i, 2) * h), (4 if deep == 2 and not there else 1), 1), c)
	var foot_y: float = _panel.position.y / k if _panel != null and _panel.position.y > 0.0 else h - 90.0
	var mid := Vector2(roundf(w * 0.5), roundf(foot_y * 0.5) + 4.0)   # the middle of the sky above the words
	var a := Art.planet(_gal.body(int(ship["from"])), BIG_R)
	var b := Art.planet(_gal.body(int(ship.to)), BIG_R)
	var ax := lerpf(w * 0.13, -90.0, smoothstep(0.0, 0.45, _p))
	var bx := w * 0.84 if there else lerpf(w + 90.0, w * 0.87, smoothstep(0.55, 1.0, _p))
	scene.draw_texture(a, (Vector2(ax, mid.y + 24) - a.get_size() * 0.5).round())
	scene.draw_texture(b, (Vector2(bx, mid.y - 18) - b.get_size() * 0.5).round())
	if SpaceView.ready():
		var bob := roundf(sin(_t * 1.3) * 2.0)
		scene.draw_set_transform(Vector2(mid.x, mid.y + bob) * k, PI * 0.5, Vector2(k, k))   # nose to the right
		var foot := Vector2(0, ShipView.middle(ship))
		var pic: String = ShipView.ship_of(ship)[0]
		if not there:
			var f: Texture2D = SpaceView._tex["flame.up%d" % (int(_t * SpaceArt.FPS) % 4)]
			var at: Vector2 = foot + Vector2(0, -8) - Vector2(SpaceView._made["flame.up0"].o)
			var part := Rect2(Vector2.ZERO, f.get_size())
			if pic != "rocket":               # one engine: the middle one of the three flames
				part = Rect2((f.get_width() - ShipView.ONE_FLAME) / 2, 0, ShipView.ONE_FLAME, f.get_height())
			scene.draw_texture_rect_region(f, Rect2(at + part.position, part.size), part)
		scene.draw_texture(SpaceView._tex[pic], foot - Vector2(SpaceView._made[pic].o))
	scene.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
