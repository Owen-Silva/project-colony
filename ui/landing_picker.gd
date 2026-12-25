extends CanvasLayer
## Where to land: up to five good places on the left, the ground round the picked one on the right. A click in the list
## or on the ground picks a tile; the line under the ground says whether a ship may land there, and why not.
##   open({"to": body, "planet": its name, "ship": ship id (0 = still on the pad), "at": the tile picked before
##         (Vector2i(-1, -1) = none)}, search, explore, check, mine)
##   search   game/landing_search.gd: that planet's ground (read only) and at most five good places, best first. The
##            window opens at once, both come in while it looks. game/drop_search.gd has its own words too: line(at)
##   explore  my sim/explore.gd there, or null: only what somebody has seen is shown, plus the ground round the spots
##   check    (x, y) -> "" or the reason why not (Universe.landing)
##   mine     the middles of my towns there (Vector2i)
## Nothing here changes the world, nor what the screen behind it draws. The ground has the colours that planet's own map
## has (MapView.planet_row), one chunk of tiles per step.

const Defs = preload("res://sim/defs.gd")
const Landing = preload("res://sim/space/landing.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const MapView = preload("res://game/map_view.gd")
const BiomeBake = preload("res://game/art/biome_bake.gd")
const GT = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Inventory = preload("res://ui/inventory.gd")
const Art = preload("res://ui/space_map_art.gd")
const P = preload("res://game/art/palette.gd")

signal chosen(body: int, spot: Vector2i, line: String, ship: int)
signal closed
signal found_world(world)             # the ground is there: game/space_ui.gd has it painted ahead

const VIEW := Vector2i(330, 214)      # the ground's size, art px
const TILE := 3                       # art px per tile
const LIST_W := 144
const SEEN_R := 26                    # tiles shown round a suggested place
const N := Defs.CHUNK_SIZE
const BUDGET_USEC := 3000             # a frame's share for drawing ground
const FOG := Color("#8d7a62")
const RED := Color(0.62, 0.12, 0.08)
const GREEN := Color(0.12, 0.36, 0.14)
const HAND := Vector2i(-1, -1)
const GOOD := "A ship can land here."
const NARROW := 500                   # art px: below this the list stands over the ground
const PHONE_W := 480                   # screen px: a narrower window is a phone's
const THUMB := 28                     # and a button in it at least this big
const LOOKING := "Looking for good places..."
const NONE := "No good place was found from here. Pick one on the ground yourself."

var root: Control
var panel: PanelContainer
var title: Label
var list: VBoxContainer
var none_lbl: Label
var ground: Control
var line_lbl: Label
var ok_btn: Button
var close_btn: Button

var spot := HAND                      # the picked tile
var why := ""                         # "" = a ship may land on `spot`
var spots: Array = []
var lines: Array = []                 # one plain line per spot ("" = not looked at yet)
var view := VIEW                      # the ground's size here: smaller where VIEW has no room
var centre := Vector2.ZERO            # the tile in the middle of the view

var _to := -1
var _ship := 0
var _search = null
var _done := false                    # all its places are in the list
var _want := HAND                     # the tile picked before
var _world = null
var _explore = null
var _check := Callable()
var _mine: Array = []
var _open := false
var done := Callable()                # an order from orbit (ui/orbit_view.gd): it takes the tile, `chosen` stays quiet
var _good := GOOD                     # the line for a tile that will do
var _mid: BoxContainer
var _side: VBoxContainer
var _tip: Label
var _tex := {}                        # Vector2i chunk (x unwrapped) -> ImageTexture
var _stale := {}                      # chunks of _tex in the planet's fallback colours: drawn again, shown until then
var _look = null                      # the planet's BiomeBake.plan_for: its colours, not those of the planet on the screen
var _pal: Image = null                # MapView.palette_of(_look)
var _known := false                   # _pal is measured from the planet's own ground
var _work: Array = []                 # MapView.measure_ahead's
var _press := Vector2.INF
var _dragged := false
var _rows: Array[Button] = []

func _init() -> void:
	layer = 9                                   # over the travel map
	name = "LandingPicker"
	root = Control.new()
	root.name = "LandingRoot"
	GT.apply(root).rescaled.connect(func(_s): _fit())
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.03, 0.06, 0.5)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)
	panel = PanelContainer.new()
	panel.name = "LandingPanel"
	panel.theme_type_variation = &"GamePanel"
	center.add_child(panel)
	var col := VBoxContainer.new()
	GT.set_sep(col, 5)
	panel.add_child(col)
	var top := HBoxContainer.new()
	GT.set_sep(top, 6)
	col.add_child(top)
	title = _label(top, "LandingTitle")
	title.theme_type_variation = &"PanelTitle"
	GT.set_font(title, 2)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	close_btn = _button(top, "Back", "LandingBack")
	close_btn.pressed.connect(close)
	var mid := BoxContainer.new()
	_mid = mid
	GT.set_sep(mid, 6)
	col.add_child(mid)
	var side := VBoxContainer.new()
	_side = side
	GT.set_min(side, Vector2(LIST_W, 0))
	GT.set_sep(side, 4)
	mid.add_child(side)
	var head := _label(side, "LandingHead")
	head.text = "Good places"
	head.add_theme_color_override("font_color", Inventory.HEADING)
	list = VBoxContainer.new()
	list.name = "PlaceList"
	GT.set_sep(list, 4)
	side.add_child(list)
	none_lbl = _label(side, "NoPlaces")        # under the list: a place that comes in moves no other
	_wrap(none_lbl, LIST_W)
	ground = Control.new()
	ground.name = "Ground"
	ground.clip_contents = true
	ground.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ground.mouse_filter = Control.MOUSE_FILTER_STOP
	ground.mouse_default_cursor_shape = Control.CURSOR_CROSS
	GT.set_min(ground, Vector2(VIEW))
	ground.draw.connect(_draw_ground)
	ground.gui_input.connect(_ground_input)
	mid.add_child(ground)
	line_lbl = _label(col, "LandingLine")
	_wrap(line_lbl, VIEW.x)
	var foot := HBoxContainer.new()
	GT.set_sep(foot, 6)
	col.add_child(foot)
	ok_btn = _button(foot, "", "LandHere")
	GT.set_font(ok_btn, 2)
	GT.set_min(ok_btn, Vector2(150, 22))
	ok_btn.pressed.connect(_choose)
	var tip := _label(foot, "LandingHint")
	tip.modulate = Color(1, 1, 1, 0.75)
	_tip = tip
	root.visible = false
	set_process(false)

func _label(parent: Control, nm: String) -> Label:
	var l := Label.new()
	l.name = nm
	GT.set_font(l, 1)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _wrap(l: Label, w: int) -> void:
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GT.set_min(l, Vector2(w, 0))

func _button(parent: Control, text: String, nm: String) -> Button:
	var b := Button.new()
	b.name = nm
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GT.set_font(b, 1)
	parent.add_child(b)
	return b

## The least size of a button for a finger, art px; 0 where a mouse does it.
static func thumb(c: Control) -> int:
	return ceili(float(THUMB) / GT.ui_scale) if c.is_inside_tree() and c.get_viewport_rect().size.x < PHONE_W else 0

## How much ground there is room for, art px: `room` = the window without the panel's edge.
static func view_in(room: int, narrow: bool) -> Vector2i:
	return Vector2i(mini(VIEW.x, room if narrow else room - LIST_W - 6), VIEW.y)      # 6 = the gap between list and ground

func _fit() -> void:
	if root == null or not root.is_inside_tree():
		return
	root.offset_bottom = -GameMenuBar.reserve_px(root.get_viewport().get_visible_rect().size)
	var narrow := root.get_viewport().get_visible_rect().size.x / GT.ui_scale < NARROW
	_mid.vertical = narrow
	var edge := panel.get_theme_stylebox(&"panel").get_minimum_size().x + 4.0 * GT.ui_scale
	view = view_in(floori((root.get_viewport().get_visible_rect().size.x - edge) / GT.ui_scale), narrow)
	GT.set_min(ground, Vector2(view))
	GT.set_min(line_lbl, Vector2(view.x, 0))
	var t := thumb(root)
	_tip.text = "Tap: pick a tile   Drag: move the view" if t > 0 else "Click: pick a tile   Drag: move the view   Esc: back"
	GT.set_min(ok_btn, Vector2(150, maxi(22, t)))
	GT.set_min(close_btn, Vector2(0, t))
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if narrow else TextServer.AUTOWRAP_OFF
	_tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if narrow else TextServer.AUTOWRAP_OFF
	_tip.size_flags_horizontal = Control.SIZE_EXPAND_FILL if narrow else Control.SIZE_FILL
	ground.queue_redraw()

func _ready() -> void:
	get_viewport().size_changed.connect(_fit)
	_fit()

# ---------------------------------------------------------------- opening

func is_open() -> bool:
	return _open

## `what`: to, planet, ship, at; for an order from orbit also title, ok and good (its words), centre (the tile to look at
## first), no_list (no good places to offer) and done (takes the tile).
func open(what: Dictionary, search, explore, check: Callable, mine: Array) -> void:
	_to = int(what.to)
	_ship = int(what.get("ship", 0))
	_search = search
	_done = false
	_want = what.get("at", HAND)
	_world = null
	_explore = explore
	_check = check
	_mine = mine
	spots = []
	lines = []
	_tex = {}
	_stale = {}
	_look = null
	_pal = null
	_known = false
	_work = []
	_press = Vector2.INF
	_open = true
	done = what.get("done", Callable())
	_good = String(what.get("good", GOOD))
	_side.visible = not what.get("no_list", false)
	ground.size_flags_horizontal = Control.SIZE_FILL if _side.visible else Control.SIZE_EXPAND | Control.SIZE_SHRINK_CENTER
	title.text = String(what.get("title", "Pick a place to land on %s" % String(what.planet)))
	ok_btn.text = String(what.get("ok", "Land here" if _ship > 0 else "Choose this place"))
	_make_rows()
	centre = Vector2(_want if _want != HAND else (_mine[0] if not _mine.is_empty() else Vector2i(Defs.WORLD_W / 2, Defs.WORLD_H / 2)))
	centre = Vector2(what.get("centre", centre))
	root.visible = true
	_fit()
	pick(HAND)
	_look_on()
	set_process(true)

## Places may still come in.
func looking() -> bool:
	return _open and not _done

## A step of the search, and what it brought. The tile picked before, else the first place, is picked for him as long as
## he has picked nothing himself.
func _look_on() -> void:
	if _done:
		return
	# The colours of the ground need the biomes' drawing scripts. Asked for before they are loaded they stop the game for a
	# second (the first window after a start without the title screen), so the ground and the places wait for them here.
	var ready := _world != null or BiomeBake.recipes_step()
	if _world != null or _search.world == null:
		_search.step()
	if _search.world != null and not ready:
		return
	if _world == null and _search.world != null:
		if _look == null:
			_look = BiomeBake.plan_for(_search.world)
		if not MapView.palette_ahead(_look):   # one landscape a frame
			return
		_world = _search.world
		_pal = MapView.palette_of(_look)
		found_world.emit(_world)
	_done = _search.done
	var had := spots.size()
	for at: Vector2i in _search.spots.slice(had):
		spots.append(at)
		lines.append("")
		for c: Vector2i in _tex.keys():        # its surroundings may be shown now: drawn again
			if tile_dist(c * N + Vector2i(N, N) / 2, at) <= SEEN_R + N:
				_tex.erase(c)
	none_lbl.text = NONE if _done else LOOKING
	none_lbl.visible = spots.is_empty() or not _done
	if spots.size() > had:
		_make_rows()
		ground.queue_redraw()
	if _world != null and spot == HAND:
		var at: Vector2i = _want if _want != HAND or spots.is_empty() else spots[0]
		if at != HAND and (_done or shown(at.x, at.y)):
			centre = Vector2(at)
			pick(at)
	elif spots.size() > had:
		pick(spot)

func close() -> void:
	if not _open:
		return
	_open = false
	set_process(false)
	root.visible = false
	_search = null
	_world = null
	_explore = null
	_check = Callable()
	done = Callable()
	_tex = {}
	_stale = {}
	_look = null
	_pal = null
	_work = []
	closed.emit()

func _make_rows() -> void:
	while _rows.size() < spots.size():
		var i := _rows.size()
		var b := _button(list, "", "Place%d" % (i + 1))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		GT.set_min(b, Vector2(LIST_W, 30))
		b.toggle_mode = true
		b.pressed.connect(func():
			centre = Vector2(spots[i])
			pick(spots[i]))
		_rows.append(b)
	for i in _rows.size():
		_rows[i].visible = i < spots.size()
		if i < spots.size():
			_rows[i].text = "%d. %s" % [i + 1, "Looking..." if lines[i] == "" else lines[i]]

# ---------------------------------------------------------------- picking

## Picks a tile and says at once whether a ship may land there. (-1, -1) = nothing picked.
func pick(at: Vector2i) -> void:
	spot = HAND if at == HAND or _world == null else Vector2i(posmod(at.x, Defs.WORLD_W), at.y)
	why = "Pick a place to land."
	if spot != HAND:
		why = "Nobody has seen this ground yet. Pick a place you can see." if not shown(spot.x, spot.y) else String(_check.call(spot.x, spot.y))
	_say()
	ground.queue_redraw()

func _say() -> void:
	var i := spots.find(spot)
	var t := why
	if why == "":
		var about: String = lines[i] if i >= 0 else (_search.line(spot) if _search.has_method("line") else "")
		t = _good + ("" if about == "" else " " + about)
	if line_lbl.text != t:
		line_lbl.text = t
	line_lbl.add_theme_color_override("font_color", GREEN if why == "" else RED)
	ok_btn.disabled = why != ""
	ok_btn.tooltip_text = why
	for k in spots.size():
		_rows[k].set_pressed_no_signal(k == i)

func _choose() -> void:
	if spot == HAND or why != "":
		return
	why = String(_check.call(spot.x, spot.y))     # somebody may have built there meanwhile
	if why != "":
		_say()
		return
	if done.is_valid():
		var take := done
		var at := spot
		close()
		take.call(at)
		return
	var i := spots.find(spot)
	var words: String = "place %d. %s" % [i + 1, lines[i]] if i >= 0 else "a place you picked yourself."
	chosen.emit(_to, spot, words.strip_edges(), _ship)
	close()

## One plain line about a place: water, wood, how hard the land is, my town nearby.
static func place_line(world, at: Vector2i, towns: Array = []) -> String:
	var parts: Array = []
	var w: Vector3i = Landing._walk(world, at.x, at.y, Landing.ROOM)
	if w.y < 0:
		parts.append("no water in reach")
	elif w.y <= 16:
		parts.append("water near")
	else:
		parts.append("water %d steps away" % w.y)
	parts.append("wood near" if Landing._wood(world, at.x, at.y) >= Landing.WOOD else "few trees")
	if Biomes.COLD_GRACE.has(world.biome(at.x, at.y)):
		parts.append("cold nights")
	elif world.gen_ver >= 2 and Landing.harshness(world.gen, at.x, at.y) >= Landing.HARSH_FROM:
		parts.append("harsh land")
	for t: Vector2i in towns:
		if tile_dist(at, t) <= 96:
			parts.append("close to your town")
			break
	var s := ", ".join(parts)
	return s.left(1).to_upper() + s.substr(1) + "."

static func tile_dist(a: Vector2i, b: Vector2i) -> int:
	var dx := absi(a.x - b.x) % Defs.WORLD_W
	return maxi(mini(dx, Defs.WORLD_W - dx), absi(a.y - b.y))

# ---------------------------------------------------------------- the ground

## May tile (x, y) be shown: somebody of mine has seen it, or it lies round a suggested place.
func shown(x: int, y: int) -> bool:
	if y < 0 or y >= Defs.WORLD_H:
		return false
	for s: Vector2i in spots:
		var dx := posmod(x - s.x + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
		var dy := y - s.y
		if dx * dx + dy * dy <= SEEN_R * SEEN_R:
			return true
	return _explore != null and _explore.is_explored(posmod(x, Defs.WORLD_W), y)

func _k() -> float:
	return float(GT.ui_scale)

## Tile -> art px in the view, the tile's top left corner.
func _art(t: Vector2) -> Vector2:
	return ((t - centre) * TILE + Vector2(view) * 0.5).floor()

## Screen px in the view -> the tile there.
func tile_at(p: Vector2) -> Vector2i:
	return Vector2i(((p / _k() - Vector2(view) * 0.5) / TILE + centre).floor())

## Where a tile's middle is on the screen (the qa clicks there).
func screen_pos(t: Vector2i) -> Vector2:
	var d := Vector2(t) - centre
	d.x = fposmod(d.x + Defs.WORLD_W * 0.5, Defs.WORLD_W) - Defs.WORLD_W * 0.5
	return ground.global_position + ((d + Vector2(0.5, 0.5)) * TILE + Vector2(view) * 0.5) * _k()

func _chunks_in_view() -> Array:
	var half := Vector2(view) * 0.5 / TILE
	var a := Vector2i(((centre - half) / N).floor())
	var b := Vector2i(((centre + half) / N).floor())
	var out: Array = []
	for cy in range(a.y, b.y + 1):
		for cx in range(a.x, b.x + 1):
			out.append(Vector2i(cx, cy))
	var mid := centre / N - Vector2(0.5, 0.5)
	out.sort_custom(func(p, q): return Vector2(p).distance_squared_to(mid) < Vector2(q).distance_squared_to(mid))
	return out

## Only an open window looks for places: Godot runs this for a window that was never opened too, and that one has no search.
func _process(_delta: float) -> void:
	if not _open:
		return
	_look_on()
	if _world == null:
		return
	var t0 := Time.get_ticks_usec()
	if not _known and MapView.measure_ahead(_look, _work):
		_known = true
		_pal = MapView.palette_of(_look)
		for c: Vector2i in _tex:
			_stale[c] = true
	for c: Vector2i in _chunks_in_view():
		if _tex.has(c) and not _stale.has(c):
			continue
		_stale.erase(c)
		_tex[c] = ImageTexture.create_from_image(_chunk(c))
		ground.queue_redraw()
		if Time.get_ticks_usec() - t0 > BUDGET_USEC:
			return
	var i := lines.find("")
	if i >= 0:
		lines[i] = _search.line(spots[i]) if _search.has_method("line") else place_line(_world, spots[i], _mine)
		_rows[i].text = "%d. %s" % [i + 1, lines[i]]
		_say()

## One chunk of ground as a picture, one px per tile: the colours of this planet's own map where it may be shown,
## fog elsewhere.
func _chunk(c: Vector2i) -> Image:
	var im := Image.create_empty(N, N, false, Image.FORMAT_RGB8)
	im.fill(FOG)
	var deep := PackedByteArray()
	for y in N:
		for x in N:
			var tx := c.x * N + x
			var ty := c.y * N + y
			if not shown(tx, ty):
				continue
			var wx := posmod(tx, Defs.WORLD_W)
			var t: int = _world.tile(wx, ty)
			if t == Defs.Terrain.WATER:
				if deep.is_empty():
					deep = _world.gen.ocean_deep_rect(posmod(c.x * N, Defs.WORLD_W), c.y * N, N, N)
				if deep[y * N + x] != 0:
					t = MapView.OCEAN_DEEP
			im.set_pixel(x, y, _pal.get_pixel(t, clampi(_world.biome(wx, ty), 0, MapView.PAL_ROWS - 1)))
	return im

func _draw_ground() -> void:
	var k := _k()
	ground.draw_rect(Rect2(Vector2.ZERO, ground.size), FOG)
	if _world == null:
		return
	ground.draw_set_transform(Vector2.ZERO, 0.0, Vector2(k, k))
	for c: Vector2i in _tex:
		ground.draw_texture_rect(_tex[c], Rect2(_art(Vector2(c * N)), Vector2(N, N) * TILE), false)
	for t: Vector2i in _mine:
		var tex := Art.house()
		ground.draw_texture(tex, _near(t) - Vector2(4, 4))
	for i in spots.size():
		if spots[i] != spot:
			_pin(_near(spots[i]), str(i + 1), P.PARCHMENT[3], P.INK)
	if spot != HAND:
		_mark(_near(spot), Color("#e8ffd0") if why == "" else Color("#ff8a86"))
		var i := spots.find(spot)
		if i >= 0:
			_pin(_near(spot) - Vector2(0, 16), str(i + 1), P.BRASS[3], P.INK)
	ground.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	for i in spots.size():
		var at := _near(spots[i]) - (Vector2(0, 16) if spots[i] == spot else Vector2.ZERO)
		var s := str(i + 1)
		ground.draw_string(PixelFont.get_font(), ((at + Vector2(-PixelFont.text_width(s) * 0.5, -PixelFont.SIZE * 0.5 + PixelFont.ASCENT)).floor()) * k,
			s, HORIZONTAL_ALIGNMENT_LEFT, -1, PixelFont.size_for(int(k)), P.INK)

## The middle of a tile in the view, the short way round the planet.
func _near(t: Vector2i) -> Vector2:
	var x := centre.x + fposmod(t.x - centre.x + Defs.WORLD_W * 0.5, Defs.WORLD_W) - Defs.WORLD_W * 0.5
	return _art(Vector2(x, t.y)) + Vector2(1, 1)

func _pin(at: Vector2, _s: String, back: Color, edge: Color) -> void:
	ground.draw_rect(Rect2(at - Vector2(6, 6), Vector2(12, 12)), edge)
	ground.draw_rect(Rect2(at - Vector2(5, 5), Vector2(10, 10)), back)

## The five by five tiles a landing needs: brackets with an ink edge, so they read on any ground.
func _mark(at: Vector2, col: Color) -> void:
	var r := Rect2(at - Vector2(1, 1) - Vector2(2, 2) * TILE, Vector2(5, 5) * TILE).grow(1)
	ground.draw_rect(Rect2(r.position, r.size), Color(col, 0.28))
	for pass_i in 2:
		var w := 3.0 if pass_i == 0 else 1.0
		var g := 1.0 if pass_i == 0 else 0.0
		var c: Color = P.INK if pass_i == 0 else col
		var len := 6.0
		for sx in [0, 1]:
			for sy in [0, 1]:
				var p := Vector2(r.position.x if sx == 0 else r.end.x - 1, r.position.y if sy == 0 else r.end.y - 1)
				var dx := len if sx == 0 else -len
				var dy := len if sy == 0 else -len
				ground.draw_rect(Rect2(p + Vector2(minf(0, dx) - g, -g), Vector2(absf(dx) + 1, w)), c)
				ground.draw_rect(Rect2(p + Vector2(-g, minf(0, dy) - g), Vector2(w, absf(dy) + 1)), c)

func _ground_input(e: InputEvent) -> void:
	if e is InputEventMouseMotion and _press != Vector2.INF:
		if _dragged or e.position.distance_to(_press) > 3.0 * _k():
			_dragged = true
			centre -= e.relative / _k() / TILE
			centre.x = fposmod(centre.x, Defs.WORLD_W)
			centre.y = clampf(centre.y, 0.0, Defs.WORLD_H - 1.0)
			_forget_far()
			ground.queue_redraw()
	elif e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		ground.accept_event()
		if e.pressed:
			_press = e.position
			_dragged = false
		elif _press != Vector2.INF:
			_press = Vector2.INF
			if not _dragged:
				pick(tile_at(e.position))

## Dragging far must not keep every chunk ever seen.
func _forget_far() -> void:
	if _tex.size() < 160:
		return
	var keep := {}
	for c in _chunks_in_view():
		if _tex.has(c):
			keep[c] = _tex[c]
	_tex = keep

## Esc and right-click go back, before the map under this screen sees them.
func _input(event: InputEvent) -> void:
	if not _open:
		return
	var esc: bool = event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE
	var right: bool = event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT
	if esc or right:
		get_viewport().set_input_as_handled()
		close()
