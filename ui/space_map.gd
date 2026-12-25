extends CanvasLayer
## Space map: one screen, two levels. View only: it never touches the sim and sends no command.
##   Galaxy level: every star of the galaxy as a dot (stars are always visible), the home star marked.
##   System level: the sun at the left, one orbit per planet, moons under their planet.
## Click selects a star or a world and the card on the right tells what is known about it. Double-click a star (or
## "Open system") goes in; Esc, right-click and Back go out one level, and close the screen from the galaxy level.
## Wheel zooms round the cursor, dragging moves the view.
##
## What the player knows is a plain argument, never worked out here:
##   known = {"systems": {system id: true}, "bodies": {body id: true}}
## A charted system shows its star class and how many worlds it has; each world stays "Not scanned yet" (one plain
## grey disc, the same size for all) until its own id is in `bodies`. The home planet and the home star's name are
## always known. Every text on the card comes from system_card() / body_card(): static, so a test can ask them too.
##
##   var m = preload("res://ui/space_map.gd").new(); add_child(m); m.open(galaxy, known, "My planet")
##
## Travel (game/space_ui.gd): open_travel() starts in the home system on the planet a rocket can reach, shows the ships on
## their way with the time left, and has one button for that planet. `travel` is again a plain argument, see below.
## Laid out on the 640x360 art-px HUD canvas (GameTheme: 1280x720 = 2x, 1920x1080 = 3x).

signal closed
signal place_pressed(body: int)      # travel, opened from a pad: "Choose a place to land"
signal visit_pressed(body: int)      # travel: "Look at this planet" (a town of mine is there)
signal orbit_pressed(body: int)      # travel: "Show orbit", the ships over the picked planet
signal ship_pressed(id: int)         # travel, a ship's button: "Pick a place", "Send it back", "Change place" or "Show ship"

const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const P = preload("res://game/art/palette.gd")
const Galaxy = preload("res://sim/space/galaxy.gd")
const Params = preload("res://sim/space/planet_params.gd")
const Art = preload("res://ui/space_map_art.gd")
const Picker = preload("res://ui/landing_picker.gd")

const NOT_SCANNED := "Not scanned yet"
const UNKNOWN_STAR := "Unknown star"
const UNKNOWN_PLANET := "Unknown planet"
const UNKNOWN_MOON := "Unknown moon"
## Surface lines that say nothing about a world you cannot land on.
const NOT_FOR_GAS := ["Biome", "Biomes", "Plants", "Rain", "Open water", "Air", "Deposits"]
## "Second tint" tells a player nothing.
const NOT_SHOWN := ["Colours"]
## The home planet plays with the sky it always had, so its own moon is not in it: the Moons line says it better.
const NOT_FOR_HOME := ["In the sky"]

const ZOOMS := [1.0, 1.5, 2.0, 3.0, 4.0]
const MARGIN := 4                    # art px between the panel and the screen edge
const CARD_W := 176
const LABEL_W := 58
const NARROW := 480                  # art px: in a window under this (a phone) the card is under the map
const THUMB := 28                    # art px: the least height of a button for a finger
const GAL_EDGE := 16
const TILT := 0.62                   # the galaxy disc is seen at a slant
const DRAG := 3.0                    # art px the mouse moves before a press counts as a drag
const PICK := 7.0                    # smallest click radius, art px
const SUN_R := [24, 30, 34, 28]
const UNKNOWN_SUN_R := 28
const PLANET_R := [4, 6, 8, 11, 15]
const MOON_R := [2, 3, 3, 3, 3]
const UNKNOWN_R := 6
const UNKNOWN_MOON_R := 2
const FAR := 60                      # art px: the furthest a name goes from its world or ship in a crowd
const LANES := [-12, 46, -54, 18, 62, -32, 38, -64, 6, 54, -42, 26]   # planet heights, so neighbours keep clear

const SPACE := Color("#1b2038")
const DISC := [Color("#222946"), Color("#2b3455"), Color("#374268")]
const ORBIT := Color("#5a668c")
const TEXT := Color("#fff8ea")
const ROUTE := Color("#e0b050")        # the line of a ship that flies a route
const TEXT_DIM := Color("#a9b3d3")

var root: Control
var panel: PanelContainer
var title: Label
var place: Label
var back_btn: Button
var map: Control
var card: VBoxContainer
var card_scroll: ScrollContainer
var card_pic: TextureRect
var card_title: Label
var card_sub: Label
var card_grid: GridContainer
var card_note: Label
var open_btn: Button
var hint: Label
var orbit_btn: Button                # travel: the ships in orbit over the picked planet
var go_btn: Button                   # travel: the one thing to do with the picked planet
var ship_list: VBoxContainer         # travel: my ships and how long they still need
var halves: BoxContainer              # the map and the card, side by side or one under the other
var side_col: VBoxContainer
var narrow := false

var gal: Galaxy = null
var known := {}
var home_name := ""
var level_system := -1               # -1 = galaxy level, else the open system
var selected := -1                   # a system id on the galaxy level, a body id on the system level
var hovered := -1
var zoom_step := 0
var pan := Vector2.ZERO              # art px
var label_boxes: Array[Rect2] = []   # the names drawn last frame, art px (checked by the qa: they never overlap)

## Travel: {} = the plain map, else {"target": the body a rocket can reach (-1 = none), "pad": opened from a pad, "ships":
## Universe.ships() rows, "mine": bodies I have a town on, "here": the body on my screen, "tick": the game's tick, "trip":
## ticks of the trip to the target, "place": the line of the place picked there ("" = none)}
var travel := {}

var _items: Array = []               # what the open level shows: {id, pos (art px from the middle), r, parent}
var _open := false
var _press := Vector2.INF
var _dragged := false
var _gal_view := {}                  # zoom and pan of the galaxy level, kept while a system is open

# ---------------------------------------------------------------- what the player knows

static func star_known(k: Dictionary, sys: int) -> bool:
	return sys == Galaxy.HOME or Dictionary(k.get("systems", {})).has(sys)

static func charted(k: Dictionary, sys: int) -> bool:
	return Dictionary(k.get("systems", {})).has(sys)

static func body_known(k: Dictionary, id: int) -> bool:
	return id == Galaxy.HOME or Dictionary(k.get("bodies", {})).has(id)

## A star's name is earned with the star, or with any world of it (a world's name holds its star's name).
static func name_known(g: Galaxy, k: Dictionary, sys: int) -> bool:
	return star_known(k, sys) or not known_bodies(g, k, sys).is_empty()

static func known_bodies(g: Galaxy, k: Dictionary, sys: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	for id in g.body_ids(sys):
		if body_known(k, id):
			out.append(id)
	return out

## The worlds the system level shows, id order. Charted: every planet, and a moon once it or its planet is scanned.
## Not charted: only the worlds scanned already, so nothing tells how many more there are.
static func shown_bodies(g: Galaxy, k: Dictionary, sys: int) -> PackedInt32Array:
	if not charted(k, sys):
		return known_bodies(g, k, sys)
	var out := PackedInt32Array()
	for id in g.body_ids(sys):
		var parent: int = g.body(id).parent
		if parent < 0 or body_known(k, id) or body_known(k, parent):
			out.append(id)
	return out

# ---------------------------------------------------------------- the card's words

static func galaxy_card(g: Galaxy, k: Dictionary) -> Dictionary:
	var stars := 0
	var worlds := 0
	for sys in g.size:
		stars += 1 if charted(k, sys) else 0
		worlds += known_bodies(g, k, sys).size()
	return {"title": "Galaxy", "sub": "%d stars" % g.size, "lines": [
		["Charted", "%d of %d" % [stars, g.size]], ["Worlds", "%d scanned" % worlds]],
		"note": "Pick a star to see what is known about it."}

static func system_card(g: Galaxy, k: Dictionary, sys: int) -> Dictionary:
	var out := {"title": g.system_name(sys) if name_known(g, k, sys) else UNKNOWN_STAR, "sub": NOT_SCANNED, "lines": [], "note": ""}
	var here := known_bodies(g, k, sys).size()
	if star_known(k, sys):
		out.sub = Galaxy.STAR_TEXT[g.system(sys).star]
	if sys == Galaxy.HOME:
		out.lines.append(["Home", "Your home star"])
	if charted(k, sys):
		out.lines.append(["Planets", str(g.system(sys).planets)])
		out.lines.append(["Worlds", "%d scanned" % here])      # no total: it would give the moons away
	else:
		if star_known(k, sys):
			out.lines.append(["Planets", NOT_SCANNED])
		if here > 0:
			out.lines.append(["Worlds", "%d scanned" % here])
		else:
			out.note = "Nothing is known about this star but where it is."
	return out

static func body_card(g: Galaxy, k: Dictionary, id: int, home: String = "") -> Dictionary:
	var b := g.body(id)
	if not body_known(k, id):
		return {"title": UNKNOWN_PLANET if int(b.parent) < 0 else UNKNOWN_MOON, "sub": NOT_SCANNED, "lines": [],
			"note": "Scan this world to learn what it is."}
	var lines := []
	if id == Galaxy.HOME:
		lines.append(["Home", "Your home planet"])
	lines.append(["Size", Galaxy.SIZE_TEXT[b.size]])
	if int(b.parent) >= 0:
		lines.append(["Moon of", g.body_name(b.parent, home) if body_known(k, b.parent) else UNKNOWN_PLANET])
	else:
		lines.append(["Moons", str(b.moons) if int(b.moons) > 0 else "None"])
		if int(b.rings) == 1:
			lines.append(["Rings", "Yes"])
	for l in Params.lines(b.params):
		if NOT_SHOWN.has(l[0]) or (int(b.kind) == Galaxy.Kind.GAS and NOT_FOR_GAS.has(l[0])):
			continue
		if id == Galaxy.HOME and NOT_FOR_HOME.has(l[0]):
			continue
		lines.append(l)
	return {"title": g.body_name(id, home), "sub": Galaxy.KIND_TEXT[b.kind], "lines": lines,
		"note": "" if b.landable else "No ground to land on."}

# ---------------------------------------------------------------- travel: words

const NO_WAY := "Not reachable yet"
const TICKS_S := 30

## "3 min 20 s", "45 s": what is left of a trip.
static func time_text(ticks: int) -> String:
	var sec := ceili(maxi(0, ticks) / float(TICKS_S))
	if sec >= 60:
		return "%d min" % (sec / 60) if sec % 60 == 0 else "%d min %d s" % [sec / 60, sec % 60]
	return "%d s" % sec

## About how long a whole trip takes: "about 3 min".
static func trip_text(ticks: int) -> String:
	return "about %d min" % maxi(1, roundi(ticks / float(TICKS_S) / 60.0))

## How far a ship on its way has come, 0 to 1.
static func progress(ship: Dictionary, tick: int) -> float:
	var span := int(ship.end) - int(ship.start)
	return 1.0 if span <= 0 else clampf((tick - int(ship.start)) / float(span), 0.0, 1.0)

## One line for the list: "Star Hopper to Oru: 3 min 20 s left".
static func ship_line(ship: Dictionary, to_name: String, tick: int) -> String:
	if ship.has("words"):   # it flies a route: what the ship itself goes by (sim/space/routes.gd)
		return "%s, route: %s" % [ship.name, ship.words]
	match int(ship.phase):
		5:
			return "%s is in orbit over %s." % [ship.name, to_name]
		1:   # on the way (Ships.PH_NAME)
			return "%s to %s: %s left" % [ship.name, to_name, time_text(int(ship.end) - tick)]
		2:   # waiting for a place
			if ship.get("blocked", "") != "":
				return "%s waits over %s. %s" % [ship.name, to_name, ship.blocked]
			if ship.get("held", 0) > 0:
				return "%s lands on %s in %s. Until then it can be shot at." % [ship.name, to_name, time_text(ship.held)]
			if ship.get("full", false):
				return "%s waits over %s because the town there is full. It lands as soon as there is room." % [ship.name, to_name]
			if ship.get("no_town", false):
				return "%s waits over %s. Your town there is gone and nobody aboard can build a new one." % [ship.name, to_name]
			return "%s is above %s. Pick a place to land." % [ship.name, to_name]
	return "%s stands on %s." % [ship.name, to_name]

## What I can do about a ship from here ("" = nothing).
static func ship_do(ship: Dictionary) -> String:
	if int(ship.phase) == 5 or ship.get("blocked", "") != "":
		return "Show orbit"
	if ship.has("words"):
		return "Show route"
	if int(ship.phase) == 2:
		if ship.get("held", 0) > 0:
			return "Change place"
		if not ship.get("full", false) and not ship.get("no_town", false):
			return "Pick a place"
		return "Send it back" if ship.get("can_go", false) else ""
	if int(ship.phase) == 1:
		return "Change place"
	return "Show ship" if int(ship.phase) == 0 and int(ship.pad) < 0 else ""

## The planet a ship's line names: where it goes, or where it stands.
static func ship_body(ship: Dictionary) -> int:
	return int(ship.to) if int(ship.phase) in [1, 2, 5] else int(ship["from"])

# ---------------------------------------------------------------- where things sit (art px from the map's middle)

static func galaxy_layout(g: Galaxy, area: Vector2) -> Array:
	var rx := minf(area.x * 0.5 - GAL_EDGE, (area.y * 0.5 - GAL_EDGE) / TILT)
	var out := []
	for sys in g.size:
		out.append({"id": sys, "pos": (Vector2(g.system_pos(sys)) * rx / g.radius() * Vector2(1.0, TILT)).round(), "r": 3 if g.size <= Galaxy.NORMAL else 2, "parent": -1})
	return out

## Planets left to right on their orbits, each at its own height; moons in a row under their planet.
static func system_layout(g: Galaxy, k: Dictionary, sys: int, area: Vector2) -> Array:
	var out := []
	var at := {}                         # planet id -> index in `out`
	var shown := shown_bodies(g, k, sys)
	var columns := 0
	for id in shown:
		if g.body(id).parent < 0 or not shown.has(g.body(id).parent):
			columns += 1
	var sun := sun_pos(area)
	var first := 34.0 + 34.0
	var step := minf(64.0, (area.x - first - 38.0) / maxf(columns - 1, 1.0))
	var n := 0
	for id in shown:
		var b := g.body(id)
		if int(b.parent) >= 0 and shown.has(b.parent):
			continue
		var y := roundf(LANES[n % LANES.size()] * area.y / 250.0)
		var orbit := first + step * n
		var r: int = UNKNOWN_R
		if int(b.parent) >= 0:
			r = MOON_R[b.size] + 1
		elif body_known(k, id):
			r = PLANET_R[b.size]
		at[id] = out.size()
		out.append({"id": id, "pos": Vector2(roundf(sun.x + sqrt(maxf(orbit * orbit - y * y, 0.0))), y), "r": r, "parent": -1, "orbit": orbit, "moons": 0})
		n += 1
	for id in shown:
		var b := g.body(id)
		if at.has(id):
			continue
		var host: Dictionary = out[at[b.parent]]
		host.moons += 1
		out.append({"id": id, "pos": Vector2.ZERO, "r": MOON_R[b.size] if body_known(k, id) else UNKNOWN_MOON_R, "parent": b.parent, "nth": host.moons - 1})
	for it in out:
		if it.parent >= 0:
			var host: Dictionary = out[at[it.parent]]
			it.pos = host.pos + Vector2(it.nth * 9.0 - (host.moons - 1) * 4.5, host.r + 8.0).round()
	return out

static func sun_pos(area: Vector2) -> Vector2:
	return Vector2(-area.x * 0.5 + 6.0, 0.0).round()

# ---------------------------------------------------------------- building the screen

func _init() -> void:
	layer = 8
	root = Control.new()
	root.name = "SpaceMapRoot"
	var scaler := GameTheme.apply(root)
	scaler.rescaled.connect(func(_s): _fit())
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
	panel.name = "SpaceMapPanel"
	panel.theme_type_variation = &"GamePanel"
	center.add_child(panel)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 4)
	panel.add_child(col)

	var top := HBoxContainer.new()
	GameTheme.set_sep(top, 6)
	col.add_child(top)
	title = Label.new()
	title.name = "Title"
	title.text = "Space map"
	title.theme_type_variation = &"PanelTitle"
	top.add_child(title)
	place = _label(top, "")
	place.name = "Place"
	place.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	place.clip_text = true
	place.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	back_btn = _button(top, "Close")
	back_btn.name = "Back"
	back_btn.pressed.connect(back)

	halves = BoxContainer.new()
	halves.size_flags_vertical = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(halves, 6)
	col.add_child(halves)
	map = Control.new()
	map.name = "Map"
	map.clip_contents = true
	map.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	map.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map.size_flags_vertical = Control.SIZE_EXPAND_FILL
	map.mouse_filter = Control.MOUSE_FILTER_STOP
	map.draw.connect(_draw_map)
	map.gui_input.connect(_map_input)
	map.resized.connect(_relayout)
	map.mouse_exited.connect(_hover.bind(-1))
	halves.add_child(map)

	side_col = VBoxContainer.new()
	side_col.name = "Card"
	GameTheme.set_min(side_col, Vector2(CARD_W, 0))
	GameTheme.set_sep(side_col, 4)
	halves.add_child(side_col)
	card_scroll = ScrollContainer.new()
	card_scroll.name = "CardScroll"
	card_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	card_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side_col.add_child(card_scroll)
	card = VBoxContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_sep(card, 2)
	card_scroll.add_child(card)
	card_pic = TextureRect.new()
	card_pic.name = "Picture"
	card_pic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	card_pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	card_pic.stretch_mode = TextureRect.STRETCH_SCALE
	card_pic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	card_pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(card_pic)
	card_title = _label(card, "")
	card_title.name = "CardTitle"
	card_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	card_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card_sub = _label(card, "")
	card_sub.name = "CardSub"
	card_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	card_sub.modulate = Color(1, 1, 1, 0.8)
	card_grid = GridContainer.new()
	card_grid.name = "CardLines"
	card_grid.columns = 2
	card_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(card_grid, 1)
	card.add_child(card_grid)
	card_note = _label(card, "")
	card_note.name = "CardNote"
	card_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card_note.modulate = Color(1, 1, 1, 0.8)
	open_btn = _button(side_col, "Open system")
	open_btn.name = "OpenSystem"
	open_btn.pressed.connect(func(): open_system(selected))
	go_btn = _button(side_col, "")
	go_btn.name = "TravelGo"
	go_btn.visible = false
	go_btn.pressed.connect(_go)
	orbit_btn = _button(side_col, "Show orbit")
	orbit_btn.name = "TravelOrbit"
	orbit_btn.visible = false
	orbit_btn.pressed.connect(func(): orbit_pressed.emit(selected))
	ship_list = VBoxContainer.new()
	ship_list.name = "ShipList"
	ship_list.visible = false
	ship_list.minimum_size_changed.connect(func(): _fit_ships.call_deferred())     # a line that wraps makes it higher after it was filled
	GameTheme.set_sep(ship_list, 2)
	side_col.add_child(ship_list)

	hint = _label(col, "")
	hint.name = "Hint"
	hint.modulate = Color(1, 1, 1, 0.75)
	root.visible = false

func _ready() -> void:
	get_viewport().size_changed.connect(_fit)
	_fit()

func _label(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, 1)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _button(parent: Control, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"GameButton"
	b.focus_mode = Control.FOCUS_NONE
	GameTheme.set_font(b, 1)
	GameTheme.set_min(b, Vector2(0, THUMB if narrow else 17))
	parent.add_child(b)
	return b

## On a phone the card goes under the map, the ships into its list, the hint takes two lines and buttons fit a finger.
func _shape(art_w: float) -> void:
	if narrow == (art_w < NARROW):
		return
	narrow = not narrow
	halves.vertical = narrow
	GameTheme.set_min(side_col, Vector2(0 if narrow else CARD_W, 0))
	side_col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side_col.size_flags_stretch_ratio = 1.4 if narrow else 1.0
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if narrow else TextServer.AUTOWRAP_OFF
	ship_list.reparent(card if narrow else side_col, false)
	if narrow:
		card.move_child(ship_list, card_sub.get_index() + 1)
	_fit_ships.call_deferred()
	for b in panel.find_children("*", "Button", true, false):
		GameTheme.set_min(b, Vector2(0, THUMB if narrow else 17))

## Many ships would leave the card less room than the planet's picture, name and kind need: then they go into its list, as on a phone.
func _fit_ships(have := side_col.size.y) -> void:
	if narrow or not ship_list.visible:
		return
	var inside := ship_list.get_parent() == card
	var need := card_sub.position.y + card_sub.size.y + ship_list.get_combined_minimum_size().y
	for c: Control in [open_btn, go_btn, orbit_btn]:
		if c.visible:
			need += c.get_combined_minimum_size().y
	need += (4 * 4 + (8 if inside else 0)) * _k()        # the gaps; a little more to come back out, so that it never goes to and fro
	if inside != (need > have):
		ship_list.reparent(side_col if inside else card, false)
		if not inside:
			card.move_child(ship_list, card_sub.get_index() + 1)

## The panel fills the screen above the menu bar.
func _fit() -> void:
	if root == null or not root.is_inside_tree():
		return
	var vp := root.get_viewport().get_visible_rect().size
	var k := float(GameTheme.scale_for(vp))
	var reserve := GameMenuBar.reserve_px(vp)
	root.offset_bottom = -reserve
	_shape(vp.x / k)
	_say_how()
	panel.custom_minimum_size = (vp - Vector2(0, reserve) - Vector2.ONE * 2.0 * MARGIN * k).max(Vector2.ZERO)
	if _open:
		_fill_card()
	_relayout()

# ---------------------------------------------------------------- opening, going in, going back

func is_open() -> bool:
	return _open

func open(galaxy: Galaxy, what_is_known: Dictionary, home: String = "") -> void:
	travel = {}
	_show(galaxy, what_is_known, home)

## The travel map: the home system, the planet a rocket can reach picked. `what` = `travel` (see there).
func open_travel(galaxy: Galaxy, what_is_known: Dictionary, home: String, what: Dictionary) -> void:
	travel = what
	_show(galaxy, what_is_known, home)
	open_system(Galaxy.HOME)
	if int(travel.get("target", -1)) >= 0:
		select(int(travel.target))

## Travel: the ships and the clock moved on (4 times a second while it is open).
func set_travel(what: Dictionary) -> void:
	travel = what
	if _open:
		_fill_travel()
		if level_system == Galaxy.HOME and not travel.get("ships", []).is_empty():
			map.queue_redraw()

func _show(galaxy: Galaxy, what_is_known: Dictionary, home: String) -> void:
	gal = galaxy
	known = what_is_known
	home_name = home
	level_system = -1
	selected = -1
	hovered = -1
	zoom_step = 0
	pan = Vector2.ZERO
	_gal_view = {}
	_press = Vector2.INF
	_open = true
	root.visible = true
	_refresh()

func close() -> void:
	if not _open:
		return
	_open = false
	root.visible = false
	closed.emit()

## Something was scanned while the map is open.
func set_known(what_is_known: Dictionary) -> void:
	known = what_is_known
	if _open:
		_refresh()

func open_system(sys: int) -> void:
	if gal == null or level_system >= 0 or not gal.has_system(sys):
		return
	_gal_view = {"zoom": zoom_step, "pan": pan}
	level_system = sys
	selected = Galaxy.HOME if sys == Galaxy.HOME else -1
	hovered = -1
	zoom_step = 0
	pan = Vector2.ZERO
	_press = Vector2.INF
	_refresh()

## One level out: system -> galaxy (its star stays selected) -> closed.
func back() -> void:
	if level_system < 0:
		close()
		return
	selected = level_system
	level_system = -1
	hovered = -1
	zoom_step = _gal_view.get("zoom", 0)
	pan = _gal_view.get("pan", Vector2.ZERO)
	_press = Vector2.INF
	_refresh()

func select(id: int) -> void:
	selected = id
	_fill_card()
	map.queue_redraw()

## What the mouse does here, or on a phone a finger (a system opens and closes with the buttons).
func _say_how() -> void:
	var inside := level_system >= 0
	hint.text = ("Tap: select   Drag: move" if Picker.thumb(root) > 0
		else "Click: select   Wheel: zoom   Drag: move   Right-click: back to the galaxy   Esc: close" if inside and not travel.is_empty()
		else "Click: select   Wheel: zoom   Drag: move   Right-click or Esc: back to the galaxy" if inside
		else "Click: select   Double-click: open   Wheel: zoom   Drag: move   Right-click or Esc: close")

func _refresh() -> void:
	var inside := level_system >= 0
	place.text = _system_label(level_system) if inside else "All stars"
	back_btn.text = "Back" if inside else "Close"
	_say_how()
	_fill_card()
	_relayout()

func _system_label(sys: int) -> String:
	return gal.system_name(sys) if name_known(gal, known, sys) else UNKNOWN_STAR

# ---------------------------------------------------------------- the card

## What the card says now (the same words system_card / body_card give).
func card_now() -> Dictionary:
	if level_system >= 0:
		return body_card(gal, known, selected, home_name) if selected >= 0 else system_card(gal, known, level_system)
	return system_card(gal, known, selected) if selected >= 0 else galaxy_card(gal, known)

func _fill_card() -> void:
	if gal == null:
		return
	var c := card_now()
	card_title.text = c.title
	GameTheme.set_font(card_title, 2 if PixelFont.text_width(c.title) * 2 <= CARD_W - 12 else 1)
	card_sub.text = c.sub
	card_note.text = c.note
	card_note.visible = c.note != ""
	var lines: Array = c.lines
	card_grid.visible = not lines.is_empty()
	while card_grid.get_child_count() < lines.size() * 2:
		var a := _label(card_grid, "")
		a.modulate = Color(1, 1, 1, 0.7)
		a.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		a.size_flags_vertical = Control.SIZE_FILL
		GameTheme.set_min(a, Vector2(LABEL_W, 0))
		var v := _label(card_grid, "")
		v.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		v.size_flags_vertical = Control.SIZE_FILL
		v.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in card_grid.get_child_count():
		var l: Label = card_grid.get_child(i)
		l.visible = i < lines.size() * 2
		if l.visible:
			l.text = lines[i >> 1][i & 1]
	_fill_travel()
	open_btn.visible = level_system < 0
	open_btn.disabled = selected < 0
	card_scroll.scroll_vertical = 0
	var tex := _card_picture()
	card_pic.visible = tex != null
	if tex != null:
		card_pic.texture = tex
		GameTheme.set_min(card_pic, tex.get_size())

## What the button for the picked planet says and does: [words, can be pressed, what it does, a line for the card].
func travel_offer() -> Array:
	var none := ["", false, "", ""]
	if travel.is_empty() or level_system < 0 or selected < 0:
		return none
	var mine: bool = selected in travel.get("mine", [])
	var to := int(travel.get("target", -1))
	if bool(travel.get("pad", false)):
		if selected == int(travel.get("here", Galaxy.HOME)):
			return ["Your rocket stands here", false, "", ""]
		if selected != to:
			return [NO_WAY, false, "", ""]
		var line := "The trip takes %s." % trip_text(int(travel.get("trip", 0)))
		if String(travel.get("place", "")) != "":
			return ["Choose another place", true, "place", line + " Landing place: " + String(travel.place)]
		return ["Choose a place to land", true, "place", line]
	if mine and selected != int(travel.get("here", Galaxy.HOME)):
		return ["Look at this planet", true, "visit", "You have a town here."]
	if mine:
		return ["You are looking at it", false, "", ""]
	if selected == to:
		return ["No town here yet", false, "", "A rocket can fly here in %s." % trip_text(int(travel.get("trip", 0)))]
	return [NO_WAY, false, "", ""]

## Can ships of mine be over the picked planet: the one in reach, one with a town of mine, or one where a ship of mine is.
func _has_orbit() -> bool:
	if travel.is_empty() or level_system < 0 or selected < 0:
		return false
	return selected == int(travel.get("target", -1)) or selected in travel.get("mine", []) \
		or travel.get("ships", []).any(func(s): return int(s.phase) == 5 and int(s.to) == selected)

func _go() -> void:
	match String(travel_offer()[2]):
		"place":
			place_pressed.emit(selected)
		"visit":
			visit_pressed.emit(selected)

func _fill_travel() -> void:
	var o := travel_offer()
	go_btn.visible = o[0] != ""
	if go_btn.text != o[0]:
		go_btn.text = o[0]
	go_btn.disabled = not o[1]
	orbit_btn.visible = _has_orbit()
	if not travel.is_empty() and level_system >= 0 and selected >= 0:
		var note: String = card_now().note
		var words := (note + " " + String(o[3])).strip_edges() if o[1] or o[3] != "" else note
		if card_note.text != words:
			card_note.text = words
			card_note.visible = words != ""
	var rows: Array = travel.get("ships", []) if gal != null else []
	var shown := [selected] if orbit_btn.visible else []         # the planets with a "Show orbit": one is enough for each
	ship_list.visible = not rows.is_empty()
	while ship_list.get_child_count() < rows.size():
		var at := ship_list.get_child_count()
		var v := VBoxContainer.new()
		v.name = "ShipRow%d" % (at + 1)
		GameTheme.set_sep(v, 1)
		ship_list.add_child(v)
		var l := _label(v, "")
		l.name = "Ship%d" % (at + 1)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var b := _button(v, "")
		b.name = "ShipDo%d" % (at + 1)
		b.pressed.connect(func():
			var now: Array = travel.get("ships", [])
			if at < now.size():
				ship_pressed.emit(int(now[at].id)))
	for i in ship_list.get_child_count():
		var v: VBoxContainer = ship_list.get_child(i)
		v.visible = i < rows.size()
		if v.visible:
			var l: Label = v.get_child(0)
			var b: Button = v.get_child(1)
			var of := ship_body(rows[i])
			var line := ship_line(rows[i], gal.body_name(of, home_name) if of >= 0 else "", int(travel.tick))
			if l.text != line:
				l.text = line
			var act := ship_do(rows[i])
			if act == "Show orbit":
				if of in shown:
					act = ""
				shown.append(of)
			b.visible = act != ""
			if b.text != act:
				b.text = act
	_fit_ships.call_deferred()

func _card_picture() -> Texture2D:
	if level_system >= 0 and selected >= 0:
		return Art.planet(gal.body(selected), 16) if body_known(known, selected) else Art.unknown(16)
	var sys := level_system if level_system >= 0 else selected
	if sys < 0:
		return null
	return Art.sun(int(gal.system(sys).star) if star_known(known, sys) else -1, 16)

# ---------------------------------------------------------------- the view: art px, zoom, pan

func _k() -> float:
	return float(GameTheme.ui_scale)

func _area() -> Vector2:
	return (map.size / _k()).floor()

func _zoom() -> float:
	return ZOOMS[zoom_step]

func _at(p: Vector2) -> Vector2:
	return (_area() * 0.5 + p * _zoom() + pan).floor()

func _relayout() -> void:
	if gal == null or not _open:
		return
	var a := _area()
	_items = galaxy_layout(gal, a) if level_system < 0 else system_layout(gal, known, level_system, a)
	_clamp_pan()
	map.queue_redraw()

func _clamp_pan() -> void:
	var most := _area() * 0.5 * (_zoom() - 1.0)
	pan = pan.clamp(-most, most)

func _radius(it: Dictionary) -> int:
	return int(it.r) + (zoom_step >> 1) if level_system < 0 else roundi(int(it.r) * _zoom())

## Screen position of a star (galaxy level) or a world (system level); INF when the level does not show it.
func screen_pos(id: int) -> Vector2:
	for it in _items:
		if it.id == id:
			return map.get_global_rect().position + (_at(it.pos) + Vector2(0.5, 0.5)) * _k()
	return Vector2.INF

func _pick(p: Vector2) -> int:
	var best := -1
	var best_d := INF
	for it in _items:
		var d := p.distance_to(_at(it.pos))
		var reach := maxf(_radius(it) + 2.0, PICK if it.parent < 0 else 4.0)
		if d <= reach and d < best_d:
			best = it.id
			best_d = d
	return best

func _zoom_by(dir: int, about: Vector2) -> void:
	var z0 := _zoom()
	zoom_step = clampi(zoom_step + dir, 0, ZOOMS.size() - 1)
	var from := about - _area() * 0.5
	pan = from - (from - pan) * (_zoom() / z0)
	_clamp_pan()
	map.queue_redraw()

func _hover(id: int) -> void:
	if id == hovered:
		return
	hovered = id
	map.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if id >= 0 else Control.CURSOR_ARROW
	map.queue_redraw()

# ---------------------------------------------------------------- input

## Set by who puts another screen over the map (game/space_ui.gd): () -> is one there now? Then the keys are its own.
var covered := Callable()

## Esc and right-click work anywhere on the screen, so they are taken before the buttons and the map see them.
func _input(event: InputEvent) -> void:
	if not _open or (covered.is_valid() and covered.call()):
		return
	var esc: bool = event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE
	var right: bool = event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT
	if esc and not travel.is_empty():     # opened to travel: Esc goes back to the pad or the big map at once
		get_viewport().set_input_as_handled()
		close()
	elif esc or right:
		get_viewport().set_input_as_handled()
		back()

func _map_input(event: InputEvent) -> void:
	if gal == null:
		return
	if event is InputEventMouseMotion:
		var p: Vector2 = event.position / _k()
		if _press != Vector2.INF:
			if _dragged or p.distance_to(_press) > DRAG:
				_dragged = true
				pan += event.relative / _k()
				_clamp_pan()
				map.queue_redraw()
			return
		_hover(_pick(p))
	elif event is InputEventMouseButton:
		var p: Vector2 = event.position / _k()
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				if event.pressed:
					_zoom_by(1, p)
					map.accept_event()
			MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed:
					_zoom_by(-1, p)
					map.accept_event()
			MOUSE_BUTTON_LEFT:
				map.accept_event()
				if event.pressed:
					_press = p
					_dragged = false
					if event.double_click and level_system < 0 and _pick(p) >= 0:
						open_system(_pick(p))
				elif _press != Vector2.INF:
					_press = Vector2.INF
					if not _dragged:
						select(_pick(p))

# ---------------------------------------------------------------- drawing (art px; names in screen px, last)

func _draw_map() -> void:
	label_boxes.clear()
	if gal == null:
		return
	var k := _k()
	map.draw_set_transform(Vector2.ZERO, 0.0, Vector2(k, k))
	map.draw_rect(Rect2(Vector2.ZERO, _area() + Vector2.ONE), SPACE)
	if level_system < 0:
		_draw_galaxy()
	else:
		_draw_system()

func _draw_galaxy() -> void:
	var a := _area()
	var rx := minf(a.x * 0.5 - GAL_EDGE, (a.y * 0.5 - GAL_EDGE) / TILT) + 9.0
	for i in DISC.size():
		_fill_ellipse(Vector2.ZERO, rx * [1.0, 0.72, 0.36][i], DISC[i])
	var marks := []
	var dots: Array[Rect2] = []
	for it in _items:
		var at := _at(it.pos)
		var r := _radius(it)
		var star: int = gal.system(it.id).star if star_known(known, it.id) else -1
		var tex := Art.dot(star, r if star >= 0 else maxi(r - 1, 1))
		var spot := Rect2(at - Vector2(tex.get_height() >> 1, tex.get_height() >> 1), tex.get_size())
		map.draw_texture(tex, spot.position)
		var under := r + 3
		if it.id == selected or it.id == hovered:
			_corners(at, r + 4, TEXT if it.id == selected else TEXT_DIM)
			under = r + 6
			spot = spot.merge(Rect2(at - Vector2(r + 4, r + 4), Vector2(2 * r + 9, 2 * r + 9)))
		if it.id == Galaxy.HOME:
			map.draw_texture(Art.house(), at - Vector2(4, r + 11))
			spot = spot.merge(Rect2(at - Vector2(4, r + 11), Art.house().get_size()))
		dots.append(spot)
		var named: bool = name_known(gal, known, it.id) and (zoom_step >= 1 or charted(known, it.id))
		if it.id == Galaxy.HOME or it.id == selected or it.id == hovered or named:
			var rank := 0 if it.id == selected else (1 if it.id == hovered else (2 if it.id == Galaxy.HOME else 3))
			marks.append([rank, it.id, at + Vector2(0, under), _system_label(it.id), spot])
	_write(_name_places(marks, dots))

func _draw_system() -> void:
	var z := _zoom()
	var sun := sun_pos(_area())
	for it in _items:
		if it.has("orbit"):
			_orbit(sun, it.orbit * z)
	var star: int = gal.system(level_system).star if star_known(known, level_system) else -1
	var sr := UNKNOWN_SUN_R if star < 0 else int(SUN_R[star])
	var big := Art.sun(star, roundi(sr * z))
	map.draw_texture(big, _at(sun) - Vector2(big.get_size() / 2.0).floor())
	if star == Galaxy.Star.BINARY:
		var small := Art.sun(Galaxy.Star.RED, roundi(13 * z))
		map.draw_texture(small, _at(sun + Vector2(18, 26)) - Vector2(small.get_size() / 2.0).floor())
	for s in _ships():
		_draw_ship(s)
	for it in _items:
		var at := _at(it.pos)
		var r := _radius(it)
		var tex := Art.planet(gal.body(it.id), r) if body_known(known, it.id) else Art.unknown(r)
		map.draw_texture(tex, at - Vector2(tex.get_size() / 2.0).floor())
		if it.id == Galaxy.HOME:
			map.draw_texture(Art.house(), at - Vector2(4, r + 11))
		if it.id == selected or it.id == hovered:
			_corners(at, r + 3, TEXT if it.id == selected else TEXT_DIM)
	_write(_system_names())

## The names and the times of the open system, each with its place (see _name_places). Every one keeps clear of the ships,
## and one that finds no room under its world or ship keeps clear of the worlds and the sun as well.
func _system_names() -> Array:
	var marks := []
	var ships: Array[Rect2] = []
	for s in _ships():
		var way := _way(s)
		if way.is_empty():
			continue
		var at := _ship_at(s, way)
		var box := _ship_box(s, at)
		ships.append(box)
		if int(s.phase) == 1:
			marks.append([0, -1000 - int(s.id), at + Vector2(0, 9), time_text(int(s.end) - int(travel.tick)), box])
	var z := _zoom()
	var star: int = gal.system(level_system).star if star_known(known, level_system) else -1
	var sr := (UNKNOWN_SUN_R if star < 0 else int(SUN_R[star])) * z
	var worlds: Array[Rect2] = [Rect2(_at(sun_pos(_area())) - Vector2(sr, sr), Vector2(sr, sr) * 2.0)]
	for it in _items:
		var at := _at(it.pos)
		var r := _radius(it)
		var sure := body_known(known, it.id)
		var rx := r * Art.RING_OUT if sure and int(gal.body(it.id).rings) == 1 else float(r)
		worlds.append(Rect2(at - Vector2(rx, r), Vector2(rx, r) * 2.0 + Vector2.ONE))
		var own := Rect2(at - Vector2(r + 3, r + 3), Vector2(2 * r + 7, 2 * r + 7))
		if it.id == Galaxy.HOME:
			worlds.append(Rect2(at - Vector2(4, r + 11), Art.house().get_size()))
			own = own.merge(worlds.back())
		var picked: bool = it.id == selected or it.id == hovered
		if it.parent >= 0 and not picked:
			continue
		var text := ""
		if picked:
			text = body_card(gal, known, it.id, home_name).title
		elif sure:
			text = gal.body_name(it.id, home_name)
		if text != "":
			var under := r + 4.0
			if it.parent < 0 and int(it.get("moons", 0)) > 0:
				under = r + 13.0 * z
			marks.append([0 if it.id == selected else (1 if it.id == hovered else 2), it.id, at + Vector2(0, under), text, own])
	return _name_places(marks, ships, worlds)

## The ships the open system shows: only over my own sun, and only on the travel map.
func _ships() -> Array:
	return travel.get("ships", []) if level_system == Galaxy.HOME else []

func _item(id: int) -> Dictionary:
	for it in _items:
		if it.id == id:
			return it
	return {}

## A ship goes round on its route here. Up in orbit no route goes on: it is over its planet, like every other.
static func _on_loop(s: Dictionary) -> bool:
	return s.has("route_to") and int(s.phase) != 5

## The way of a ship: the two worlds it lies between and the bow of its line, [] = it is not on this map. A route goes
## from home to its other town, bowed a little more for each ship so that no two lie on each other.
func _way(s: Dictionary) -> Array:
	var loop := _on_loop(s)
	if not loop and int(s.phase) == 0:
		return []
	var from := _item(Galaxy.HOME if loop else int(s.from))
	var to := _item(int(s.route_to) if loop else int(s.to))
	if from.is_empty() or to.is_empty():
		return []
	var bow := Vector2.ZERO
	if loop:
		var nth := 0
		for o in _ships():
			if o.has("route_to") and int(o.id) < int(s.id):
				nth += 1
		bow = (_at(to.pos) - _at(from.pos)).orthogonal().normalized() * (14.0 + 9.0 * (nth / 2)) * (1.0 if nth % 2 == 0 else -1.0)
	return [from, to, bow]

## Where a ship is on its way: the middle of its picture. On a route also while it stands, beside the planet.
func _ship_at(s: Dictionary, way: Array) -> Vector2:
	var a := _at(way[0].pos)
	var b := _at(way[1].pos)
	var f := progress(s, int(travel.tick))
	if not _on_loop(s):
		if int(s.phase) == 2:
			return b + Vector2(0, -20)
		if int(s.phase) == 5:              # in orbit: a few side by side
			return b + Vector2((int(s.id) % 3 - 1) * 12, -20)
		return a.lerp(b, clampf(f, 0.06, 1.0)).floor()
	var span := maxf(1.0, a.distance_to(b))
	var near := clampf((_radius(way[0]) + 9.0) / span, 0.0, 0.45)
	var far := 1.0 - clampf((_radius(way[1]) + 9.0) / span, 0.0, 0.45)
	if int(s.phase) == 0:
		f = near if int(s["from"]) == Galaxy.HOME else far
	else:
		f = f if int(s.phase) == 1 else 1.0
		f = clampf(f if int(s.to) == int(s.route_to) else 1.0 - f, near, far)
	return _on_route(a, b, way[2], f).floor()

static func _craft(s: Dictionary) -> Texture2D:
	return Art.craft(int(s.get("kind", 0)))

static func _ship_box(s: Dictionary, at: Vector2) -> Rect2:
	var size := _craft(s).get_size()
	return Rect2(at - (size / 2.0).floor(), size)

## A ship and its line: a route is thin and bowed, any other way dotted, bright where the ship has been.
func _draw_ship(s: Dictionary) -> void:
	var way := _way(s)
	if way.is_empty():
		return
	var a := _at(way[0].pos)
	var b := _at(way[1].pos)
	if _on_loop(s):
		var on := int(s.route.on) == 1
		var n := maxi(1, int(a.distance_to(b) / 2.0))
		for i in range(1, n):
			map.draw_rect(Rect2(_on_route(a, b, way[2], i / float(n)).floor(), Vector2.ONE), ROUTE if on else ORBIT)
	elif int(s.phase) != 5:
		var t := progress(s, int(travel.tick))
		var n := maxi(1, int(a.distance_to(b) / 5.0))
		for i in range(1, n):
			var f := i / float(n)
			map.draw_rect(Rect2(a.lerp(b, f).floor(), Vector2(2, 1)), TEXT if f <= t else ORBIT)
	map.draw_texture(_craft(s), _ship_box(s, _ship_at(s, way)).position)

static func _on_route(a: Vector2, b: Vector2, bow: Vector2, f: float) -> Vector2:
	return a.lerp(b, f) + bow * 4.0 * f * (1.0 - f)

## A place for every name: [mark, box], most wanted first, under its mark. A mark that brings its own box (a star, a world,
## a ship) may have its name above or beside it instead. No name covers anything in `dots` or another name, and one that
## leaves its first place nothing in `worlds`; one with no free place is left out (the brackets, the house and the card
## still tell which it is, and zooming in makes room).
func _name_places(marks: Array, dots: Array[Rect2], worlds: Array[Rect2] = []) -> Array:
	marks.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var a := _area()
	var out := []
	var names: Array[Rect2] = []
	for m in marks:
		if m[2].x < 0.0 or m[2].x > a.x or m[2].y < 0.0 or m[2].y > a.y:
			continue
		var w := float(PixelFont.text_width(m[3]))
		var first: Vector2 = m[2] - Vector2(w * 0.5, 0)
		var found := _free([first], w, names, dots + worlds if m[1] < 0 else dots)   # a time keeps off the moons at once
		if not found.has_area() and m.size() > 4:
			var reach: Rect2 = m[4].grow_individual(w + 12, 34, w + 12, 34)
			var close := (dots + worlds).filter(func(d: Rect2) -> bool: return d.intersects(reach))
			found = _free(_other_places(m, first, w), w, names, close)
			if not found.has_area() and m[0] < 3:
				found = _nearest(m[4], w, names, dots + worlds)
		if found.has_area():
			names.append(found)
			out.append([m, found])
	return out

static func _other_places(m: Array, first: Vector2, w: float) -> Array:
	var own: Rect2 = m[4]
	var side: float = own.end.y - (own.end.y - own.position.y + PixelFont.SIZE) * 0.5
	var over := own.position.y - PixelFont.SIZE - 3
	var places := [Vector2(first.x, over), Vector2(own.end.x + 4, side), Vector2(own.position.x - w - 4, side)]
	if m[0] < 3:                       # picked, hovered, home: slide along the star, then a little further off
		for dy: int in [0, 1, 2, -2, -4, -6, -8, -10]:
			for step in range(0, int(w * 0.5) + 1, 2):
				for y: float in [first.y - mini(dy, 2), over + dy]:
					places.append(Vector2(first.x - step, y))
					places.append(Vector2(first.x + step, y))
		for dy: int in [0, -2, 2, -4, 4, -6, 6, -8, 8]:
			places.append(Vector2(own.end.x + 2, side + dy))
			places.append(Vector2(own.position.x - w - 2, side + dy))
	return places

## In a crowd on a small map: the free place nearest to the thing itself, looked for in rings round its box, each ring from
## the middle of its sides outwards.
func _nearest(own: Rect2, w: float, names: Array[Rect2], dots: Array) -> Rect2:
	var mid := own.get_center() - Vector2(w, PixelFont.SIZE) * 0.5
	for d in range(2, FAR, 3):
		var most := (own.size + Vector2(w, PixelFont.SIZE)) * 0.5 + Vector2(d, d)
		var ring := []
		for x in range(0, int(most.x) + 1, 3):
			for at: Vector2 in [Vector2(x, -most.y), Vector2(-x, -most.y), Vector2(x, most.y), Vector2(-x, most.y)]:
				ring.append(mid + at)
		for y in range(0, int(most.y) + 1, 3):
			for at: Vector2 in [Vector2(most.x, y), Vector2(-most.x, y), Vector2(most.x, -y), Vector2(-most.x, -y)]:
				ring.append(mid + at)
		var found := _free(ring, w, names, dots)
		if found.has_area():
			return found
	return Rect2()

## The first of the places where a text of this width lies free, as its box; no area = none.
func _free(places: Array, w: float, names: Array[Rect2], dots: Array) -> Rect2:
	var most := (_area() - Vector2(w + 2, PixelFont.SIZE + 2)).max(Vector2(2, 2))
	for place: Vector2 in places:
		var box := Rect2(place.floor().clamp(Vector2(2, 2), most) - Vector2.ONE, Vector2(w + 2, PixelFont.SIZE + 1))
		if not _touches(box.grow_individual(3, 0, 3, 0), names) and not _touches(box, dots):
			return box
	return Rect2()

func _write(names: Array) -> void:
	var k := _k()
	map.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var font := PixelFont.get_font_outlined()
	for n in names:
		label_boxes.append(n[1])
		map.draw_string(font, (n[1].position + Vector2(1, 1 + PixelFont.ASCENT)) * k, n[0][3], HORIZONTAL_ALIGNMENT_LEFT, -1,
			PixelFont.size_for(int(k)), TEXT if n[0][0] < 3 else TEXT_DIM)

static func _touches(box: Rect2, others: Array) -> bool:
	for other: Rect2 in others:
		if other.intersects(box):
			return true
	return false

## A flat ellipse in whole art px rows, zoomed and panned like everything else.
func _fill_ellipse(mid: Vector2, rx: float, col: Color) -> void:
	var c := _at(mid)
	var a := _area()
	var x := rx * _zoom()
	var y := x * TILT
	for row in range(maxi(int(c.y - y), 0), mini(int(c.y + y) + 1, int(a.y) + 1)):
		var t := (row - c.y) / y
		var half := floorf(x * sqrt(maxf(1.0 - t * t, 0.0)))
		var left := maxf(c.x - half, 0.0)
		var right := minf(c.x + half, a.x + 1.0)
		if right > left:
			map.draw_rect(Rect2(left, row, right - left, 1), col)

## A dotted orbit: one art px every third row of the part inside the map.
func _orbit(sun: Vector2, r: float) -> void:
	var c := _at(sun)
	var a := _area()
	for i in ceili(r * PI / 3.5):
		var ang := -PI * 0.5 + i * 3.5 / r
		var p := (c + Vector2(cos(ang), sin(ang)) * r).floor()
		if p.x >= 0.0 and p.y >= 0.0 and p.x <= a.x and p.y <= a.y:
			map.draw_rect(Rect2(p, Vector2.ONE), ORBIT)

## Four corner marks round a picked thing.
func _corners(at: Vector2, r: int, col: Color) -> void:
	for sx in [-1, 1]:
		for sy in [-1, 1]:
			var p := at + Vector2(sx * r, sy * r)
			map.draw_rect(Rect2(p, Vector2.ONE), col)
			map.draw_rect(Rect2(p - Vector2(sx, 0), Vector2.ONE), col)
			map.draw_rect(Rect2(p - Vector2(sx * 2, 0), Vector2.ONE), col)
			map.draw_rect(Rect2(p - Vector2(0, sy), Vector2.ONE), col)
			map.draw_rect(Rect2(p - Vector2(0, sy * 2), Vector2.ONE), col)
