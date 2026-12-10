extends CanvasLayer
## Lane landing-laws (plan section 4 "Landing laws", question C: Owen yes, Balanced the default): the card shown once
## when a NEW citizens world lands (main._on_new_world; never on a load, never with citizens off, never in a sandbox
## or a shared world). Three code-drawn cards, one per gov_screen PRESETS row (Common camp / Balanced / Free families),
## each with one plain line built from the preset's law values (GovScreen.preset_line). One click (or 1-3, or Enter on
## the lit card) picks; Balanced is lit at open. Esc or closing = Balanced = the sim's defaults: nothing is sent.
## A pick goes out as ordinary cit_law commands (GovScreen.preset_commands: only the laws that differ from the sim's)
## through `command` -> main._enqueue_ui_command, stamped with the current tick, so lockstep and saves see a command
## like any other. Main runs the landing tick just before opening it (the party and crate are down behind the card),
## then does not advance the sim at all while it is open (main.gd `frozen`): the pick applies at the next step, and
## nothing about the card is game state.
## hud._place_toast keeps toasts off it: `root` stops clicks and `panel` is the card (hud.open_screen_rects).
## Lane land-card: the card docks to the right edge (to the bottom when the window is too narrow for a useful strip
## beside it, centred when neither leaves room) and main moves the view by `camera_shift` so the landed camp (the
## crate, colony.home, with the party round it) sits in the middle of the part of the screen the card leaves free.
## The dim is light so the camp reads through it. View only: no sim state.

signal command(cmd: Dictionary)
signal closed

const GovScreen = preload("res://ui/gov_screen.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const Contract = preload("res://ui/contract.gd")   # lane mp-ui-s1b: MY colony / trade / hero (player 0 in single player)
const P = preload("res://game/art/palette.gd")
const Defs = preload("res://sim/defs.gd")

const DEFAULT := "balanced"
const TILE_ART := Vector2(132, 124)   # art px of one preset card (fits 6 wrapped lines + the Default tag)
const TEXT_W := 112                   # art px wrap width inside a card
const HEAD := "Landing laws"
const INTRO := "The crate is down. Choose how the camp shares its first stores. You can change any law later " + \
	"in Government (G)."
const FOOT := "Click a card or press 1-3. Esc keeps Balanced."
const DOCK_MARGIN := 8                # art px between the docked card and the window edge
const FREE_MIN := Vector2(96, 72)     # art px: the smallest strip beside / above the card worth docking for
const DIM_ALPHA := 0.25               # the world behind the card stays readable (the landed camp is the point)
const SHIFT_EASE := 8.0               # 1/s: the view glides back to the hero after the card closes

enum Dock { CENTER, RIGHT, BOTTOM }

var sim_getter: Callable              # () -> the Sim (main.sim)
var root: Control
var panel: PanelContainer
var tiles := {}                       # preset id -> Tile (Button)
var order: Array = []                 # preset ids in card order
var selected := DEFAULT
var result := ""                      # the last outcome: a preset id ("" = never closed yet); Esc = DEFAULT
var sent: Array = []                  # commands emitted (tests read it)
var _open := false
var dock := Dock.CENTER               # where the card sits now (_layout)
var free_rect := Rect2()              # screen px the card leaves free (the camp's area); empty = centred, no room
var _shift := Vector2.ZERO            # world px the view is moved by now (camera_shift)

func _init() -> void:
	layer = 9                         # above the full screens (8), under the HUD's pause menu and toasts (10)
	name = "LandingLaws"
	root = Control.new()
	root.name = "LandingRoot"
	GameTheme.apply(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	root.visible = false
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(P.INK, DIM_ALPHA)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)
	panel = PanelContainer.new()
	panel.name = "LandingPanel"
	panel.theme_type_variation = &"GamePanel"
	root.add_child(panel)
	root.resized.connect(_layout)
	panel.minimum_size_changed.connect(_layout)
	var col := EUI.vbox(panel, 4)
	var head := EUI.heading(col, HEAD)
	head.name = "LandingHead"
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var intro := EUI.label(col, INTRO)
	intro.name = "LandingIntro"
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	GameTheme.set_min(intro, Vector2(TILE_ART.x * 3 + 12, 0))
	var row := EUI.hbox(col, 6)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	var i := 0
	for p in GovScreen.PRESETS:
		i += 1
		var id := String(p[0])
		var t := Tile.new()
		t.name = "Landing_" + id
		t.setup(id, i, String(p[1]), GovScreen.preset_line(p[2]), id == DEFAULT, TEXT_W)
		GameTheme.set_min(t, TILE_ART)
		t.pressed.connect(func(): pick(id))
		t.mouse_entered.connect(func(): _select(id))
		row.add_child(t)
		tiles[id] = t
		order.append(id)
	var foot := EUI.note(col, FOOT)
	foot.name = "LandingFoot"
	foot.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

func is_open() -> bool:
	return _open

## Show the card for the sim's world (citizens on only; anything else does nothing and returns false).
func open() -> bool:
	if not UiApi.on(_sim()):
		return false
	_open = true
	result = ""
	_select(DEFAULT)
	root.visible = true
	_layout()
	return true

## Esc / closing: Balanced, the sim's defaults, so nothing is sent.
func close() -> void:
	if not _open:
		return
	_finish(DEFAULT)

## Hide without a pick (main: another world was attached under it). Sends nothing.
func dismiss() -> void:
	if _open:
		_open = false
		root.visible = false
		_shift = Vector2.ZERO

## Pick a preset: send the cit_law commands for the laws that differ from the sim's, then close.
func pick(id: String) -> void:
	if not _open:
		return
	var p: Array = GovScreen.preset(id)
	var s = _sim()
	if not p.is_empty() and UiApi.on(s):
		for cmd: Dictionary in GovScreen.preset_commands(p[2], UiApi.laws(s)):
			cmd["tick"] = int(s.tick)
			sent.append(cmd)
			command.emit(cmd)
	_finish(id)

## A key while open (main._screen_key, Esc handled by main.escape): 1-3 pick, Left/Right move, Enter picks the lit
## card. Every other key is swallowed so nothing reaches the world under the card.
func key(k: Key) -> bool:
	var n: int = order.size()
	if k >= KEY_1 and k < KEY_1 + n:
		pick(String(order[k - KEY_1]))
	elif k == KEY_LEFT or k == KEY_A or k == KEY_RIGHT or k == KEY_D:
		var d := -1 if (k == KEY_LEFT or k == KEY_A) else 1
		_select(String(order[clampi(order.find(selected) + d, 0, n - 1)]))
	elif k == KEY_ENTER or k == KEY_KP_ENTER or k == KEY_SPACE:
		pick(selected)
	return true

func _finish(id: String) -> void:
	_open = false
	result = id
	root.visible = false
	closed.emit()

## Place the card: right edge, vertically centred, when the strip left of it is at least FREE_MIN.x art px wide; else
## bottom centre when the band above it is at least FREE_MIN.y tall; else centred (free_rect empty). Screen px.
func _layout() -> void:
	layout_for(root.size)

## _layout for a window of vp screen px (tests call it with other sizes).
func layout_for(vp: Vector2) -> void:
	if vp.x <= 0.0 or vp.y <= 0.0:
		return
	var k := float(GameTheme.ui_scale)
	var m := DOCK_MARGIN * k
	var ps: Vector2 = panel.get_combined_minimum_size()
	panel.size = ps
	if vp.x - ps.x - 2.0 * m >= FREE_MIN.x * k:
		dock = Dock.RIGHT
		panel.position = Vector2(vp.x - ps.x - m, floorf((vp.y - ps.y) * 0.5))
		free_rect = Rect2(0, 0, panel.position.x, vp.y)
	elif vp.y - ps.y - 2.0 * m >= FREE_MIN.y * k:
		dock = Dock.BOTTOM
		panel.position = Vector2(floorf((vp.x - ps.x) * 0.5), vp.y - ps.y - m)
		free_rect = Rect2(0, 0, vp.x, panel.position.y)
	else:
		dock = Dock.CENTER
		panel.position = ((vp - ps) * 0.5).floor()
		free_rect = Rect2()

## Main, every frame: world px to add to the camera target (main._process). Open: the landing crate's tile centre is
## put at the middle of free_rect (zero when centred); closed: eases back to zero. zoom = main.zoom; hero_px = the
## camera's own target (the hero, unwrapped world px). Reads the sim only.
func camera_shift(delta: float, zoom: float, hero_px: Vector2) -> Vector2:
	var target := Vector2.ZERO
	var s = _sim()
	var col = Contract.colony(s) if s != null else null
	if _open and free_rect.has_area() and col != null and zoom > 0.0:
		var home: Vector2i = col.home
		var tp := float(Defs.TILE_PX)
		var hx := fposmod(hero_px.x, float(Defs.WORLD_W) * tp)
		var dx := fposmod((home.x + 0.5) * tp - hx + Defs.WORLD_W * tp * 0.5, Defs.WORLD_W * tp) - Defs.WORLD_W * tp * 0.5
		var to_home := Vector2(dx, (home.y + 0.5) * tp - hero_px.y)
		target = to_home - (free_rect.get_center() - root.size * 0.5) / zoom
	if _open:
		_shift = target   # open: straight there (the world was just made; nothing to glide from)
	else:
		_shift = _shift.lerp(Vector2.ZERO, 1.0 - exp(-SHIFT_EASE * delta))
		if _shift.length_squared() < 0.25:
			_shift = Vector2.ZERO
	return _shift

func _select(id: String) -> void:
	selected = id
	for tid in tiles:
		(tiles[tid] as Button).set_pressed_no_signal(tid == id)
		(tiles[tid] as Control).queue_redraw()

func _sim():
	return sim_getter.call() if sim_getter.is_valid() else null

## One preset card: a code-drawn parchment plate in a carved wood frame (brass ring when lit), the preset's emblem,
## its name and its one line. A flat toggle Button underneath, so hover, click and the pressed signal are Godot's.
class Tile extends Button:
	const GT = preload("res://ui/game_theme.gd")
	const EU = preload("res://ui/econ/econ_ui.gd")
	const PL = preload("res://game/art/palette.gd")
	var id := ""
	var emblem: Emblem
	var name_label: Label
	var line_label: Label

	func setup(p_id: String, n: int, title: String, line: String, is_default: bool, text_w: int) -> void:
		id = p_id
		flat = true
		toggle_mode = true
		focus_mode = Control.FOCUS_NONE
		text = ""
		tooltip_text = line
		var box := VBoxContainer.new()
		box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.alignment = BoxContainer.ALIGNMENT_BEGIN
		GT.set_sep(box, 2)
		add_child(box)
		var pad := Control.new()
		pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
		GT.set_min(pad, Vector2(0, 4))
		box.add_child(pad)
		emblem = Emblem.new()
		emblem.kind = p_id
		emblem.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		GT.set_min(emblem, Vector2(Emblem.ART, Emblem.ART))
		box.add_child(emblem)
		name_label = EU.label(box, "%d  %s" % [n, title])
		name_label.name = "Name"
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_label.add_theme_color_override(&"font_color", PL.WOOD[0])
		line_label = EU.label(box, line)
		line_label.name = "Line"
		line_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		line_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		line_label.add_theme_color_override(&"font_color", PL.INK_SOFT)
		line_label.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		GT.set_min(line_label, Vector2(text_w, 0))
		if is_default:
			var tag := EU.label(box, "Default")
			tag.name = "DefaultTag"
			tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			tag.add_theme_color_override(&"font_color", PL.BRASS[1])

	func _draw() -> void:
		var k := float(GT.ui_scale)
		var r := Rect2(Vector2.ZERO, size)
		var lit := button_pressed
		var hot := is_hovered()
		# Drop shadow, ink outline, carved wood frame (lit top edge, shaded bottom), parchment plate.
		draw_rect(Rect2(r.position + Vector2(k, 2 * k), r.size), PL.SHADOW)
		draw_rect(r, PL.INK)
		var wood := r.grow(-k)
		draw_rect(wood, PL.WOOD[2] if not lit else PL.WOOD[3])
		draw_rect(Rect2(wood.position, Vector2(wood.size.x, k)), PL.WOOD[4])
		draw_rect(Rect2(wood.position + Vector2(0, wood.size.y - k), Vector2(wood.size.x, k)), PL.WOOD[1])
		var plate := wood.grow(-2 * k)
		draw_rect(plate, PL.INK_SOFT)
		var inner := plate.grow(-k)
		draw_rect(inner, PL.PARCHMENT[3] if (lit or hot) else PL.PARCHMENT[2])
		draw_rect(Rect2(inner.position, Vector2(inner.size.x, k)), Color(PL.WHITE, 0.6))
		if lit:
			_ring(inner.grow(-k), PL.BRASS[3], k)
			_ring(inner, PL.BRASS[1], k)
		# Brass nails in the frame's corners.
		for c: Vector2 in [wood.position, Vector2(wood.end.x - k, wood.position.y), Vector2(wood.position.x,
				wood.end.y - k), wood.end - Vector2(k, k)]:
			draw_rect(Rect2(c, Vector2(k, k)), PL.BRASS[3])

	func _ring(r: Rect2, c: Color, k: float) -> void:
		draw_rect(Rect2(r.position, Vector2(r.size.x, k)), c)
		draw_rect(Rect2(r.position + Vector2(0, r.size.y - k), Vector2(r.size.x, k)), c)
		draw_rect(Rect2(r.position, Vector2(k, r.size.y)), c)
		draw_rect(Rect2(r.position + Vector2(r.size.x - k, 0), Vector2(k, r.size.y)), c)

## A preset's emblem, pixel art drawn in code on a round wood medallion: Common camp = the shared stew pot over a
## fire, Balanced = a scale weighing berries against a log, Free families = a family's own house.
class Emblem extends Control:
	const GT = preload("res://ui/game_theme.gd")
	const PL = preload("res://game/art/palette.gd")
	const ART := 28
	var kind := ""

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _px(x: int, y: int, w: int, h: int, c: Color) -> void:
		var k := float(GT.ui_scale)
		draw_rect(Rect2(x * k, y * k, w * k, h * k), c)

	## A filled shape with a 1 px ink outline round it.
	func _blk(x: int, y: int, w: int, h: int, c: Color) -> void:
		_px(x - 1, y - 1, w + 2, h + 2, PL.INK)
		_px(x, y, w, h, c)

	func _draw() -> void:
		# Medallion: ink disc, wood ring, warm inner field (rows of a circle, radius 13 / 11 art px).
		for y in ART:
			var dy := float(y) + 0.5 - ART * 0.5
			for ring in [[13.5, PL.INK], [12.5, PL.WOOD[1]], [11.0, PL.THATCH[4]]]:
				var rr: float = ring[0]
				if absf(dy) < rr:
					var hw := int(round(sqrt(rr * rr - dy * dy)))
					_px(ART / 2 - hw, y, hw * 2, 1, ring[1])
		match kind:
			"common": _pot()
			"balanced": _scale()
			"free": _house()

	func _pot() -> void:
		# Steam, the pot (rim, belly, stew), legs of the fire, flames.
		_px(11, 4, 1, 2, PL.WHITE); _px(13, 3, 1, 3, PL.WHITE); _px(15, 4, 1, 2, PL.WHITE)
		_blk(7, 8, 14, 2, PL.METAL[3])
		_blk(8, 10, 12, 7, PL.METAL[1])
		_px(9, 10, 10, 1, PL.BERRY[2])
		_px(9, 11, 2, 4, PL.METAL[2])
		_blk(8, 21, 12, 1, PL.WOOD[2])
		_px(10, 17, 8, 4, PL.FIRE[1]); _px(11, 18, 6, 3, PL.FIRE[2]); _px(13, 19, 2, 2, PL.FIRE[4])

	func _scale() -> void:
		_blk(13, 6, 2, 15, PL.PLANK[2])          # post
		_blk(9, 21, 10, 2, PL.PLANK[1])          # foot
		_blk(4, 6, 20, 1, PL.PLANK[3])           # beam
		_px(13, 4, 2, 2, PL.BRASS[3])            # pivot
		_px(5, 7, 1, 6, PL.ROPE[1]); _px(22, 7, 1, 6, PL.ROPE[1])
		_blk(3, 13, 5, 1, PL.METAL[2]); _blk(20, 13, 5, 1, PL.METAL[2])
		_px(4, 11, 1, 2, PL.BERRY[2]); _px(6, 11, 1, 2, PL.BERRY[3]); _px(5, 12, 1, 1, PL.BERRY[1])
		_px(20, 11, 5, 2, PL.WOOD[3]); _px(24, 11, 1, 2, PL.WOOD[4])

	func _house() -> void:
		_blk(18, 5, 2, 4, PL.STONE[2])           # chimney (under the roof's edge)
		_blk(8, 13, 12, 9, PL.PLANK[3])          # walls
		for i in 8:                              # roof, one row wider each step
			_px(14 - i - 2, 5 + i, 4 + i * 2, 1, PL.INK)
		for i in 7:
			_px(14 - i - 1, 6 + i, 2 + i * 2, 1, PL.ROOF[2] if i < 6 else PL.ROOF[1])
		_px(13, 6, 2, 1, PL.ROOF[3])
		_blk(13, 17, 3, 5, PL.WOOD[1])           # door
		_px(15, 19, 1, 1, PL.BRASS[3])
		_blk(9, 15, 2, 2, PL.GLOW)               # lit window
